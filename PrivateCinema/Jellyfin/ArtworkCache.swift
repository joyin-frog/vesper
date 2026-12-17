import AppKit
import CryptoKit
import Foundation

final class ArtworkCache: @unchecked Sendable {
    static let shared = ArtworkCache()

    private let memory = NSCache<NSString, NSImage>()
    private let disk: DiskStore

    init(directory: URL? = nil, maxDiskBytes: Int = 500 * 1024 * 1024, maxMemoryBytes: Int = 192 * 1024 * 1024) {
        memory.countLimit = 500
        memory.totalCostLimit = maxMemoryBytes
        let root = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Vesper/Artwork", isDirectory: true)
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("Vesper/Artwork", isDirectory: true)
        disk = DiskStore(directory: root, maxBytes: maxDiskBytes)
    }

    func cachedImage(for url: URL) -> NSImage? {
        memory.object(forKey: url.absoluteString as NSString)
    }

    /// Reads an image from memory or disk cache without issuing any network request.
    func cachedImageFromDiskOrMemory(for url: URL) async -> NSImage? {
        if let hit = cachedImage(for: url) { return hit }
        let key = Self.key(for: url)
        guard let data = await disk.readCached(key: key),
              let image = NSImage(data: data) else { return nil }
        storeInMemory(image, for: url)
        return image
    }

    /// Downloads artwork into the disk cache only if missing, without decoding into RAM.
    func prefetch(url: URL, fetcher: @escaping @Sendable (URL) async throws -> Data) async {
        if cachedImage(for: url) != nil { return }
        let key = Self.key(for: url)
        await disk.prefetch(url: url, key: key, fetcher: fetcher)
    }

    func prefetch(url: URL, client: JellyfinClient) async {
        await prefetch(url: url) { target in
            try await client.artwork(at: target)
        }
    }

    func diskUsageBytes() async -> Int {
        await disk.diskUsageBytes()
    }

    func image(for url: URL, fetcher: @escaping @Sendable (URL) async throws -> Data) async -> NSImage? {
        if let hit = cachedImage(for: url) { return hit }
        let key = Self.key(for: url)
        guard let data = await disk.load(url: url, key: key, fetcher: fetcher),
              let image = NSImage(data: data) else { return nil }
        storeInMemory(image, for: url)
        return image
    }

    func image(for url: URL, client: JellyfinClient) async -> NSImage? {
        await image(for: url) { target in
            try await client.artwork(at: target)
        }
    }

    /// Loads an HTTPS external artwork URL (e.g. `image.tmdb.org`) through Vesper's unified
    /// memory + disk cache, allowing TMDB fallback posters/backdrops to work seamlessly offline.
    func image(forExternalURL url: URL) async -> NSImage? {
        guard url.scheme?.lowercased() == "https" else { return nil }
        return await image(for: url) { target in
            var request = URLRequest(url: target, timeoutInterval: 15)
            request.setValue("Vesper/1.1", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            return data
        }
    }

    func prefetchExternal(url: URL) async {
        guard url.scheme?.lowercased() == "https" else { return }
        await prefetch(url: url) { target in
            var request = URLRequest(url: target, timeoutInterval: 15)
            request.setValue("Vesper/1.1", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            return data
        }
    }

    func clear() {
        memory.removeAllObjects()
        let store = disk
        Task.detached(priority: .utility) {
            await store.clear()
        }
    }

    func clearSync() async {
        memory.removeAllObjects()
        await disk.clear()
    }

    private func storeInMemory(_ image: NSImage, for url: URL) {
        let rep = image.representations.first
        let width = max(rep?.pixelsWide ?? Int(image.size.width), 1)
        let height = max(rep?.pixelsHigh ?? Int(image.size.height), 1)
        memory.setObject(image, forKey: url.absoluteString as NSString, cost: width * height * 4)
    }

    private static func key(for url: URL) -> String {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

private actor DiskStore {
    private let directory: URL
    private let maxBytes: Int
    private var inFlight: [String: Task<Data?, Never>] = [:]
    private var writesSincePrune = 0

    init(directory: URL, maxBytes: Int) {
        self.directory = directory
        self.maxBytes = maxBytes
    }

    func load(url: URL, key: String, fetcher: @escaping @Sendable (URL) async throws -> Data) async -> Data? {
        if let existing = inFlight[key] {
            return await existing.value
        }
        if let cached = read(key: key) {
            return cached
        }
        let task = Task<Data?, Never> {
            guard let data = try? await fetcher(url), !data.isEmpty else { return nil }
            return data
        }
        inFlight[key] = task
        let data = await task.value
        if let data {
            write(data, key: key)
        }
        inFlight.removeValue(forKey: key)
        return data
    }

    func readCached(key: String) -> Data? {
        read(key: key)
    }

    func prefetch(url: URL, key: String, fetcher: @escaping @Sendable (URL) async throws -> Data) async {
        let file = directory.appendingPathComponent(key)
        if FileManager.default.fileExists(atPath: file.path) {
            return
        }
        _ = await load(url: url, key: key, fetcher: fetcher)
    }

    func diskUsageBytes() -> Int {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: .skipsHiddenFiles
        ) else { return 0 }
        var total = 0
        for file in files {
            if let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += size
            }
        }
        return total
    }

    private func read(key: String) -> Data? {
        let file = directory.appendingPathComponent(key)
        guard let data = try? Data(contentsOf: file) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        return data
    }

    func clear() {
        for task in inFlight.values { task.cancel() }
        inFlight.removeAll()
        try? FileManager.default.removeItem(at: directory)
    }

    private func write(_ data: Data, key: String) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) {
            try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let file = directory.appendingPathComponent(key)
        try? data.write(to: file, options: .atomic)
        writesSincePrune += 1
        if writesSincePrune >= 20 {
            writesSincePrune = 0
            prune()
        }
    }

    private func prune() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: .skipsHiddenFiles
        ) else { return }

        struct Entry {
            let url: URL
            let date: Date
            let size: Int
        }
        var entries: [Entry] = []
        var total = 0
        for file in files {
            guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                  let size = values.fileSize else { continue }
            total += size
            entries.append(Entry(url: file, date: values.contentModificationDate ?? .distantPast, size: size))
        }
        guard total > maxBytes else { return }
        let target = Int(Double(maxBytes) * 0.8)
        for entry in entries.sorted(by: { $0.date < $1.date }) {
            guard total > target else { break }
            try? fm.removeItem(at: entry.url)
            total -= entry.size
        }
    }
}

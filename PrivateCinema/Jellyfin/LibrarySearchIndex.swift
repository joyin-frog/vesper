import CryptoKit
import Foundation

/// Account-isolated disk-backed local index of all Movies and Series in the user's Jellyfin server.
/// Precomputes simplified Chinese and Pinyin keys off the main thread so `⌘K` search,
/// "今晚看什么" random picking, and filter facets respond with zero latency.
actor LibrarySearchIndex {
    static let shared = LibrarySearchIndex()

    static let freshTTL: TimeInterval = 6 * 60 * 60

    struct Snapshot: Codable, Equatable, Sendable {
        let records: [LocalSearch.PrecomputedRecord]
        let updatedAt: Date
    }

    private let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Vesper/SearchIndex", isDirectory: true)
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("Vesper/SearchIndex", isDirectory: true)
    }

    @discardableResult
    func save(items: [JellyfinItem], serverID: String, userID: String, now: Date = Date()) -> Snapshot {
        let snapshot = Snapshot(records: LocalSearch.index(items), updatedAt: now)
        persist(snapshot, serverID: serverID, userID: userID)
        return snapshot
    }

    func load(serverID: String, userID: String) -> Snapshot? {
        let file = fileURL(serverID: serverID, userID: userID)
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }

    @discardableResult
    func updateItem(_ item: JellyfinItem, serverID: String, userID: String) -> Snapshot? {
        guard var snapshot = load(serverID: serverID, userID: userID) else { return nil }
        var records = snapshot.records
        if let idx = records.firstIndex(where: { $0.item.id == item.id }) {
            records[idx] = LocalSearch.PrecomputedRecord(item: item)
            snapshot = Snapshot(records: records, updatedAt: snapshot.updatedAt)
            persist(snapshot, serverID: serverID, userID: userID)
            return snapshot
        }
        return nil
    }

    func clear(serverID: String, userID: String) {
        try? FileManager.default.removeItem(at: fileURL(serverID: serverID, userID: userID))
    }

    func clearAll() {
        try? FileManager.default.removeItem(at: directory)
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

    /// Politely paginates all Movies and Series from Jellyfin while respecting playback pause.
    static func syncAllItems(
        client: JellyfinClient,
        pauseFlag: WarmingPauseFlag,
        pageSize: Int = 200,
        maxItems: Int = 6000
    ) async throws -> [JellyfinItem] {
        var collected: [JellyfinItem] = []
        var start = 0
        var expectedTotal: Int?

        while !Task.isCancelled && collected.count < maxItems {
            while pauseFlag.isPaused && !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
            }
            try Task.checkCancellation()

            let page = try await client.indexItems(start: start, limit: pageSize)
            if expectedTotal == nil {
                expectedTotal = page.totalRecordCount
            }
            if page.items.isEmpty { break }
            collected.append(contentsOf: page.items)
            start += page.items.count
            if let total = expectedTotal, start >= total { break }
            if page.items.count < pageSize { break }
            try? await Task.sleep(for: .milliseconds(90))
        }
        return collected
    }

    private func persist(_ snapshot: Snapshot, serverID: String, userID: String) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) {
            try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: fileURL(serverID: serverID, userID: userID), options: .atomic)
    }

    private func fileURL(serverID: String, userID: String) -> URL {
        let accountKey = "\(serverID.utf8.count):\(serverID)\(userID)"
        let digest = SHA256.hash(data: Data(accountKey.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined() + ".json"
        return directory.appendingPathComponent(name)
    }
}

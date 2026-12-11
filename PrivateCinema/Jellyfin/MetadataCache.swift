import CryptoKit
import Foundation

/// Account-isolated two-level (memory + disk) cache for item details, cast/people,
/// similar items, series episodes, and catalog first pages.
actor MetadataCache {
    static let shared = MetadataCache()

    static let detailTTL: TimeInterval = 15 * 60
    static let episodesTTL: TimeInterval = 15 * 60
    static let personTTL: TimeInterval = 30 * 60
    static let catalogTTL: TimeInterval = 5 * 60

    struct ItemDetailEntry: Codable, Equatable, Sendable {
        let item: JellyfinItem
        let similar: [JellyfinItem]
        let seasons: [JellyfinItem]
        let nextUp: JellyfinItem?
        let cachedAt: Date
    }

    struct SeasonEpisodesEntry: Codable, Equatable, Sendable {
        let episodes: [JellyfinItem]
        let cachedAt: Date
    }

    struct PersonEntry: Codable, Equatable, Sendable {
        let bio: String?
        let items: [JellyfinItem]
        let cachedAt: Date
    }

    struct CatalogPageEntry: Codable, Equatable, Sendable {
        let items: [JellyfinItem]
        let total: Int
        let cachedAt: Date
    }

    private let directory: URL
    private let maxDiskBytes: Int
    private let maxMemoryEntries: Int
    private var memoryData: [String: Data] = [:]
    private var memoryOrder: [String] = []
    private var writesSincePrune = 0

    init(
        directory: URL? = nil,
        maxDiskBytes: Int = 32 * 1024 * 1024,
        maxMemoryEntries: Int = 256
    ) {
        self.directory = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Vesper/Metadata", isDirectory: true)
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("Vesper/Metadata", isDirectory: true)
        self.maxDiskBytes = maxDiskBytes
        self.maxMemoryEntries = maxMemoryEntries
    }

    static func isFresh(_ cachedAt: Date, ttl: TimeInterval, now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince(cachedAt)
        return age >= -60 && age < ttl
    }

    // MARK: - Item Detail

    func loadDetail(itemID: String, serverID: String, userID: String) -> ItemDetailEntry? {
        load(ItemDetailEntry.self, kind: "detail", key: itemID, serverID: serverID, userID: userID)
    }

    func saveDetail(_ entry: ItemDetailEntry, itemID: String, serverID: String, userID: String) {
        save(entry, kind: "detail", key: itemID, serverID: serverID, userID: userID)
    }

    // MARK: - Season Episodes

    func loadEpisodes(seriesID: String, seasonID: String, serverID: String, userID: String) -> SeasonEpisodesEntry? {
        load(SeasonEpisodesEntry.self, kind: "episodes", key: "\(seriesID)/\(seasonID)", serverID: serverID, userID: userID)
    }

    func saveEpisodes(_ entry: SeasonEpisodesEntry, seriesID: String, seasonID: String, serverID: String, userID: String) {
        save(entry, kind: "episodes", key: "\(seriesID)/\(seasonID)", serverID: serverID, userID: userID)
    }

    // MARK: - Person

    func loadPerson(personID: String, serverID: String, userID: String) -> PersonEntry? {
        load(PersonEntry.self, kind: "person", key: personID, serverID: serverID, userID: userID)
    }

    func savePerson(_ entry: PersonEntry, personID: String, serverID: String, userID: String) {
        save(entry, kind: "person", key: personID, serverID: serverID, userID: userID)
    }

    // MARK: - Catalog First Pages

    func loadCatalog(key: String, serverID: String, userID: String) -> CatalogPageEntry? {
        load(CatalogPageEntry.self, kind: "catalog", key: key, serverID: serverID, userID: userID)
    }

    func saveCatalog(_ entry: CatalogPageEntry, key: String, serverID: String, userID: String) {
        save(entry, kind: "catalog", key: key, serverID: serverID, userID: userID)
    }

    // MARK: - Maintenance

    func clear(serverID: String, userID: String) {
        let accountDirName = accountHash(serverID: serverID, userID: userID)
        let prefix = "\(accountDirName)/"
        memoryData = memoryData.filter { !$0.key.hasPrefix(prefix) }
        memoryOrder.removeAll { $0.hasPrefix(prefix) }
        let accountDir = directory.appendingPathComponent(accountDirName, isDirectory: true)
        try? FileManager.default.removeItem(at: accountDir)
    }

    func clearAll() {
        memoryData.removeAll()
        memoryOrder.removeAll()
        try? FileManager.default.removeItem(at: directory)
    }

    func diskUsageBytes() -> Int {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true,
                  let size = values.fileSize else { continue }
            total += size
        }
        return total
    }

    // MARK: - Storage Internals

    private func load<T: Decodable>(
        _ type: T.Type,
        kind: String,
        key: String,
        serverID: String,
        userID: String
    ) -> T? {
        let cacheKey = memoryKey(kind: kind, key: key, serverID: serverID, userID: userID)
        if let raw = memoryData[cacheKey], let decoded = try? JSONDecoder().decode(type, from: raw) {
            return decoded
        }
        let file = fileURL(kind: kind, key: key, serverID: serverID, userID: userID)
        guard let raw = try? Data(contentsOf: file),
              let decoded = try? JSONDecoder().decode(type, from: raw) else {
            return nil
        }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        remember(raw, forKey: cacheKey)
        return decoded
    }

    private func save<T: Encodable>(
        _ value: T,
        kind: String,
        key: String,
        serverID: String,
        userID: String
    ) {
        guard let raw = try? JSONEncoder().encode(value) else { return }
        let cacheKey = memoryKey(kind: kind, key: key, serverID: serverID, userID: userID)
        remember(raw, forKey: cacheKey)

        let file = fileURL(kind: kind, key: key, serverID: serverID, userID: userID)
        let parent = file.deletingLastPathComponent()
        let fm = FileManager.default
        if !fm.fileExists(atPath: parent.path) {
            try? fm.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        try? raw.write(to: file, options: .atomic)
        writesSincePrune += 1
        if writesSincePrune >= 40 {
            writesSincePrune = 0
            pruneDisk()
        }
    }

    private func remember(_ data: Data, forKey key: String) {
        if memoryData[key] == nil {
            memoryOrder.append(key)
        }
        memoryData[key] = data
        while memoryOrder.count > maxMemoryEntries {
            let evicted = memoryOrder.removeFirst()
            memoryData.removeValue(forKey: evicted)
        }
    }

    private func pruneDisk() {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        struct Entry {
            let url: URL
            let date: Date
            let size: Int
        }
        var entries: [Entry] = []
        var total = 0
        for case let file as URL in enumerator {
            guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]),
                  values.isRegularFile == true,
                  let size = values.fileSize else { continue }
            total += size
            entries.append(Entry(url: file, date: values.contentModificationDate ?? .distantPast, size: size))
        }
        guard total > maxDiskBytes else { return }
        let target = Int(Double(maxDiskBytes) * 0.8)
        for entry in entries.sorted(by: { $0.date < $1.date }) {
            guard total > target else { break }
            try? fm.removeItem(at: entry.url)
            total -= entry.size
        }
    }

    private func accountHash(serverID: String, userID: String) -> String {
        let identity = "\(serverID.utf8.count):\(serverID)\(userID)"
        return sha256(identity)
    }

    private func memoryKey(kind: String, key: String, serverID: String, userID: String) -> String {
        "\(accountHash(serverID: serverID, userID: userID))/\(kind)-\(sha256(key))"
    }

    private func fileURL(kind: String, key: String, serverID: String, userID: String) -> URL {
        let accountDir = directory.appendingPathComponent(accountHash(serverID: serverID, userID: userID), isDirectory: true)
        return accountDir.appendingPathComponent("\(kind)-\(sha256(key)).json")
    }

    private func sha256(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

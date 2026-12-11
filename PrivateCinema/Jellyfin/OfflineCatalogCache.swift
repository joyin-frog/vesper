import CryptoKit
import Foundation

actor OfflineCatalogCache {
    static let shared = OfflineCatalogCache()

    struct Snapshot: Codable, Equatable, Sendable {
        let libraries: [JellyfinItem]
        let continueWatching: [JellyfinItem]
        let shelves: [VesperStore.Shelf]
        let collections: [JellyfinItem]
        let cachedAt: Date
    }

    private let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Vesper/Catalog", isDirectory: true)
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("Vesper/Catalog", isDirectory: true)
    }

    func save(_ snapshot: Snapshot, serverID: String, userID: String) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) {
            try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: fileURL(serverID: serverID, userID: userID), options: .atomic)
    }

    func load(serverID: String, userID: String) -> Snapshot? {
        let file = fileURL(serverID: serverID, userID: userID)
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }

    func cachedDate(serverID: String, userID: String) -> Date? {
        load(serverID: serverID, userID: userID)?.cachedAt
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

    private func fileURL(serverID: String, userID: String) -> URL {
        let accountKey = "\(serverID)/\(userID)"
        let digest = SHA256.hash(data: Data(accountKey.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined() + ".json"
        return directory.appendingPathComponent(name)
    }
}

import CryptoKit
import Foundation

/// Account-isolated local persistence for TMDB fallback artwork & metadata plus negative-match cache.
/// Never touches or modifies Jellyfin server state.
actor MetadataEnrichmentCache {
    static let shared = MetadataEnrichmentCache()
    static let negativeTTL: TimeInterval = 7 * 24 * 60 * 60

    struct StorePayload: Codable, Equatable, Sendable {
        var records: [String: EnrichedMedia] = [:]
        var notFound: [String: Date] = [:]
    }

    private let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Vesper/TMDBEnrichment", isDirectory: true)
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("Vesper/TMDBEnrichment", isDirectory: true)
    }

    func load(serverID: String, userID: String) -> StorePayload {
        let file = fileURL(serverID: serverID, userID: userID)
        guard let data = try? Data(contentsOf: file),
              let decoded = try? JSONDecoder().decode(StorePayload.self, from: data) else {
            return StorePayload()
        }
        return decoded
    }

    func save(_ payload: StorePayload, serverID: String, userID: String) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) {
            try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        guard let data = try? JSONEncoder().encode(payload) else { return }
        try? data.write(to: fileURL(serverID: serverID, userID: userID), options: .atomic)
    }

    func upsert(_ media: EnrichedMedia, for itemID: String, serverID: String, userID: String) -> StorePayload {
        var payload = load(serverID: serverID, userID: userID)
        payload.records[itemID] = media
        payload.notFound.removeValue(forKey: itemID)
        save(payload, serverID: serverID, userID: userID)
        return payload
    }

    func markNotFound(itemID: String, serverID: String, userID: String, now: Date = Date()) -> StorePayload {
        var payload = load(serverID: serverID, userID: userID)
        payload.notFound[itemID] = now
        save(payload, serverID: serverID, userID: userID)
        return payload
    }

    func clearNotFound(serverID: String, userID: String) -> StorePayload {
        var payload = load(serverID: serverID, userID: userID)
        payload.notFound.removeAll()
        save(payload, serverID: serverID, userID: userID)
        return payload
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

    static func isFreshNegative(_ date: Date?, now: Date = Date()) -> Bool {
        guard let date else { return false }
        return now.timeIntervalSince(date) < negativeTTL
    }

    private func fileURL(serverID: String, userID: String) -> URL {
        let key = "\(serverID.utf8.count):\(serverID)\(userID)"
        let digest = SHA256.hash(data: Data(key.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined() + ".json"
        return directory.appendingPathComponent(name)
    }
}

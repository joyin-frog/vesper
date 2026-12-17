import CryptoKit
import Foundation

/// Account-isolated cache for MDBList multi-platform external ratings.
actor ExternalRatingsCache {
    static let shared = ExternalRatingsCache()
    static let hitTTL: TimeInterval = 7 * 24 * 60 * 60
    static let negativeTTL: TimeInterval = 3 * 24 * 60 * 60

    static let currentCacheVersion = 3

    struct StorePayload: Codable, Equatable, Sendable {
        var version: Int = ExternalRatingsCache.currentCacheVersion
        var records: [String: ExternalMediaRatings] = [:]
        var notFound: [String: Date] = [:]
    }

    private let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Vesper/ExternalRatings", isDirectory: true)
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("Vesper/ExternalRatings", isDirectory: true)
    }

    func load(serverID: String, userID: String) -> StorePayload {
        let file = fileURL(serverID: serverID, userID: userID)
        guard let data = try? Data(contentsOf: file),
              let decoded = try? JSONDecoder().decode(StorePayload.self, from: data),
              decoded.version == Self.currentCacheVersion else {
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

    func clear(serverID: String, userID: String) {
        try? FileManager.default.removeItem(at: fileURL(serverID: serverID, userID: userID))
    }

    func clearAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    static func isFreshHit(_ ratings: ExternalMediaRatings?, now: Date = Date()) -> Bool {
        guard let ratings else { return false }
        return now.timeIntervalSince(ratings.fetchedAt) < hitTTL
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

/// On-demand and polite background batch coordinator for multi-platform external ratings
/// (IMDb / Rotten Tomatoes / Trakt / etc.).
@MainActor
final class ExternalRatingsCoordinator: ObservableObject {
    static let shared = ExternalRatingsCoordinator()
    static let batchChunkSize = 100

    enum Status: Equatable {
        case idle
        case scanning
        case pausedForPlayback
        case missingCredential
        case rateLimited
        case failed(String)
    }

    @Published private(set) var records: [String: ExternalMediaRatings] = [:]
    @Published private(set) var status: Status = .idle
    @Published private(set) var scannedCount = 0
    @Published private(set) var totalPendingCount = 0
    @Published private(set) var isEnabled = false
    @Published private(set) var hasCredential = false

    private let cache: ExternalRatingsCache
    private var activeServerID: String?
    private var activeUserID: String?
    private var notFoundDates: [String: Date] = [:]
    private var inFlightIDs: Set<String> = []
    private var scanTask: Task<Void, Never>?
    private var generation = UUID()

    init(cache: ExternalRatingsCache = .shared) {
        self.cache = cache
    }

    var cachedCount: Int {
        records.count
    }

    func ratings(for itemID: String) -> ExternalMediaRatings? {
        guard isEnabled else { return nil }
        return records[itemID]
    }

    func configure(enabled: Bool, hasCredential: Bool) {
        self.isEnabled = enabled
        self.hasCredential = hasCredential
        if !enabled {
            cancelScan()
            status = .idle
        } else if !hasCredential {
            cancelScan()
            status = .missingCredential
        } else if status == .missingCredential {
            status = .idle
        }
    }

    func hydrate(serverID: String, userID: String) async {
        cancelScan()
        activeServerID = serverID
        activeUserID = userID
        generation = UUID()
        inFlightIDs.removeAll()
        let payload = await cache.load(serverID: serverID, userID: userID)
        records = payload.records
        notFoundDates = payload.notFound
        scannedCount = 0
        totalPendingCount = 0
        status = (isEnabled && !hasCredential) ? .missingCredential : .idle
    }

    func resetSession() {
        cancelScan()
        activeServerID = nil
        activeUserID = nil
        generation = UUID()
        inFlightIDs.removeAll()
        records = [:]
        notFoundDates = [:]
        scannedCount = 0
        totalPendingCount = 0
        status = .idle
    }

    func clearCacheForActiveAccount() async {
        cancelScan()
        records = [:]
        notFoundDates = [:]
        inFlightIDs.removeAll()
        scannedCount = 0
        totalPendingCount = 0
        if let serverID = activeServerID, let userID = activeUserID {
            await cache.clear(serverID: serverID, userID: userID)
        }
        status = (isEnabled && !hasCredential) ? .missingCredential : .idle
    }

    func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        if status == .scanning || status == .pausedForPlayback {
            status = .idle
        }
    }

    /// Politely pre-fetches multi-platform ratings for the library in batches of up to 100 items
    /// per POST request, pausing automatically during active video playback.
    func startBackgroundScan(
        items: [JellyfinItem],
        pauseFlag: WarmingPauseFlag,
        forceRetryNotFound: Bool = false
    ) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        guard isEnabled, let serverID = activeServerID, let userID = activeUserID else { return }
        if forceRetryNotFound {
            notFoundDates.removeAll()
        }

        // Deduplicate and collect items needing fresh external ratings.
        var seen: Set<String> = []
        struct Target {
            let itemID: String
            let provider: MDBListClient.BatchProvider
            let mediaType: String
            let externalID: String
        }
        var targets: [Target] = []
        for item in items {
            guard seen.insert(item.id).inserted else { continue }
            guard item.type != "Episode", item.type != "Season", item.type != "BoxSet" else { continue }
            guard !item.id.hasPrefix("demo-") else { continue }
            if ExternalRatingsCache.isFreshHit(records[item.id]) { continue }
            if !forceRetryNotFound, ExternalRatingsCache.isFreshNegative(notFoundDates[item.id]) { continue }

            let mediaType = item.isSeries ? "show" : "movie"
            if let imdb = Self.providerID("imdb", in: item), imdb.lowercased().hasPrefix("tt") {
                targets.append(Target(itemID: item.id, provider: .imdb, mediaType: mediaType, externalID: imdb.lowercased()))
            } else if let tmdb = Self.providerID("tmdb", in: item), tmdb.allSatisfy(\.isNumber) {
                targets.append(Target(itemID: item.id, provider: .tmdb, mediaType: mediaType, externalID: tmdb))
            }
        }

        guard !targets.isEmpty else {
            totalPendingCount = 0
            scannedCount = 0
            if status == .scanning { status = .idle }
            return
        }

        cancelScan()
        let currentGen = generation
        totalPendingCount = targets.count
        scannedCount = 0
        status = .scanning

        // Group into 4 buckets by (provider, mediaType) for compact batch POSTs.
        struct BucketKey: Hashable {
            let provider: MDBListClient.BatchProvider
            let mediaType: String
        }
        let grouped = Dictionary(grouping: targets) { BucketKey(provider: $0.provider, mediaType: $0.mediaType) }

        scanTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            guard let apiKey = await MDBListCredentials.readCredential(), !apiKey.isEmpty else {
                if self.generation == currentGen {
                    self.hasCredential = false
                    self.status = .missingCredential
                }
                return
            }
            self.hasCredential = true

            for (bucket, bucketTargets) in grouped {
                var offset = 0
                while offset < bucketTargets.count {
                    guard !Task.isCancelled, self.generation == currentGen else { return }
                    while pauseFlag.isPaused {
                        if self.generation == currentGen {
                            self.status = .pausedForPlayback
                        }
                        try? await Task.sleep(for: .milliseconds(500))
                        guard !Task.isCancelled, self.generation == currentGen else { return }
                    }
                    if self.generation == currentGen {
                        self.status = .scanning
                    }

                    let end = min(offset + Self.batchChunkSize, bucketTargets.count)
                    let chunk = Array(bucketTargets[offset..<end])
                    offset = end

                    let uniqueExternalIDs = Array(Set(chunk.map(\.externalID)))
                    do {
                        let batchMap = try await MDBListClient.fetchBatchRatings(
                            provider: bucket.provider,
                            mediaType: bucket.mediaType,
                            ids: uniqueExternalIDs,
                            apiKey: apiKey
                        )
                        guard !Task.isCancelled, self.generation == currentGen else { return }
                        let now = Date()
                        for target in chunk {
                            if let fetched = batchMap[target.externalID], !fetched.isEmpty {
                                self.records[target.itemID] = fetched
                                self.notFoundDates.removeValue(forKey: target.itemID)
                            } else {
                                self.notFoundDates[target.itemID] = now
                            }
                        }
                        self.scannedCount += chunk.count
                        let payload = ExternalRatingsCache.StorePayload(
                            records: self.records,
                            notFound: self.notFoundDates
                        )
                        await self.cache.save(payload, serverID: serverID, userID: userID)
                    } catch MDBListClient.ClientError.invalidKey {
                        if self.generation == currentGen {
                            self.status = .missingCredential
                        }
                        return
                    } catch MDBListClient.ClientError.rateLimited {
                        if self.generation == currentGen {
                            self.status = .rateLimited
                        }
                        return
                    } catch {
                        DiagnosticLog.log(.warning, .network, "MDBList batch scan failed: \(error)")
                        if self.generation == currentGen {
                            self.status = .failed("网络异常，稍后重试")
                        }
                        return
                    }

                    try? await Task.sleep(for: .milliseconds(450))
                }
            }

            if self.generation == currentGen {
                self.status = .idle
            }
        }
    }

    private static func providerID(_ name: String, in item: JellyfinItem) -> String? {
        guard let raw = item.providerIds?.first(where: { $0.key.lowercased() == name })?.value else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func fetchIfNeeded(for item: JellyfinItem) async {
        guard isEnabled else { return }
        guard item.type != "Episode", item.type != "Season", item.type != "BoxSet" else { return }
        guard !item.id.hasPrefix("demo-") else { return }
        guard !inFlightIDs.contains(item.id) else { return }
        if ExternalRatingsCache.isFreshHit(records[item.id]) { return }
        if ExternalRatingsCache.isFreshNegative(notFoundDates[item.id]) { return }

        guard let apiKey = await MDBListCredentials.readCredential(), !apiKey.isEmpty else {
            hasCredential = false
            return
        }
        hasCredential = true

        let currentGeneration = generation
        let serverID = activeServerID
        let userID = activeUserID
        inFlightIDs.insert(item.id)
        defer { inFlightIDs.remove(item.id) }

        do {
            let fetched = try await MDBListClient.fetchRatings(for: item, apiKey: apiKey)
            guard generation == currentGeneration else { return }
            if fetched.isEmpty {
                notFoundDates[item.id] = Date()
            } else {
                records[item.id] = fetched
                notFoundDates.removeValue(forKey: item.id)
            }
            if let serverID, let userID {
                let payload = ExternalRatingsCache.StorePayload(records: records, notFound: notFoundDates)
                await cache.save(payload, serverID: serverID, userID: userID)
            }
        } catch MDBListClient.ClientError.notFound {
            guard generation == currentGeneration else { return }
            notFoundDates[item.id] = Date()
            if let serverID, let userID {
                let payload = ExternalRatingsCache.StorePayload(records: records, notFound: notFoundDates)
                await cache.save(payload, serverID: serverID, userID: userID)
            }
        } catch {
            DiagnosticLog.log(.warning, .network, "MDBList fetch failed for \(item.title): \(error)")
        }
    }
}

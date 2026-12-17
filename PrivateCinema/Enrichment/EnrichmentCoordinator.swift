import Foundation
import SwiftUI

/// Coordinates on-demand and polite background TMDB enrichment for missing artwork & metadata.
/// Strictly fills missing fields only — never overwrites existing Jellyfin data or writes back to Jellyfin.
@MainActor
final class EnrichmentCoordinator: ObservableObject {
    static let shared = EnrichmentCoordinator()

    enum Status: Equatable {
        case idle
        case scanning
        case pausedForPlayback
        case missingCredential
        case rateLimited
        case failed(String)
    }

    @Published private(set) var records: [String: EnrichedMedia] = [:]
    @Published private(set) var status: Status = .idle
    @Published private(set) var scannedCount = 0
    @Published private(set) var totalMissingCount = 0
    @Published private(set) var enrichedCount = 0
    @Published private(set) var isEnabled = false
    @Published private(set) var hasCredential = false

    private let cache: MetadataEnrichmentCache
    private let artworkCache: ArtworkCache
    private var activeServerID: String?
    private var activeUserID: String?
    private var notFoundDates: [String: Date] = [:]
    private var inFlightIDs: Set<String> = []
    private var scanTask: Task<Void, Never>?
    private var generation = UUID()

    init(cache: MetadataEnrichmentCache = .shared, artworkCache: ArtworkCache = .shared) {
        self.cache = cache
        self.artworkCache = artworkCache
    }

    // MARK: - Lookup & Non-Destructive Merging

    func enriched(for itemID: String) -> EnrichedMedia? {
        records[itemID]
    }

    func fallbackArtworkURL(for item: JellyfinItem, wide: Bool) -> URL? {
        guard let media = records[item.id] else { return nil }
        if wide {
            return media.backdropURL ?? media.posterURL
        }
        return media.posterURL ?? media.backdropURL
    }

    func fallbackLogoURL(for item: JellyfinItem) -> URL? {
        records[item.id]?.logoURL
    }

    func fallbackPersonAvatarURL(for person: JellyfinItem.Person, in itemID: String) -> URL? {
        records[itemID]?.personAvatarURL(for: person.name)
    }

    /// Merges ONLY missing text fields from TMDB enrichment into a JellyfinItem.
    /// Existing non-empty Jellyfin values are strictly preserved.
    nonisolated static func mergeMissingFields(into item: JellyfinItem, using enriched: EnrichedMedia?) -> JellyfinItem {
        guard let enriched else { return item }
        var merged = item
        if merged.overview?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true,
           let overview = enriched.overview, !overview.isEmpty {
            merged.overview = overview
        }
        if (merged.genres ?? []).isEmpty, !enriched.genres.isEmpty {
            merged.genres = enriched.genres
        }
        if merged.communityRating == nil, let rating = enriched.rating, rating > 0 {
            merged.communityRating = rating
        }
        return merged
    }

    nonisolated static func needsEnrichment(_ item: JellyfinItem) -> Bool {
        guard item.type == "Movie" || item.type == "Series" else { return false }
        guard !item.id.hasPrefix("demo-") else { return false }
        let missingPrimary = item.imageTags?["Primary"] == nil
        let missingBackdrop = (item.backdropImageTags ?? []).isEmpty
        let missingOverview = item.overview?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
        return missingPrimary || missingBackdrop || missingOverview
    }

    // MARK: - Session & Configuration Lifecycle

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
        generation = UUID()
        activeServerID = serverID
        activeUserID = userID
        let payload = await cache.load(serverID: serverID, userID: userID)
        records = payload.records
        notFoundDates = payload.notFound
        enrichedCount = payload.records.count
        scannedCount = 0
        totalMissingCount = 0
        status = (isEnabled && !hasCredential) ? .missingCredential : .idle
    }

    func resetSession() {
        cancelScan()
        generation = UUID()
        activeServerID = nil
        activeUserID = nil
        records = [:]
        notFoundDates = [:]
        inFlightIDs.removeAll()
        scannedCount = 0
        totalMissingCount = 0
        enrichedCount = 0
        status = .idle
    }

    func clearCacheForActiveAccount() async {
        cancelScan()
        if let serverID = activeServerID, let userID = activeUserID {
            await cache.clear(serverID: serverID, userID: userID)
        } else {
            await cache.clearAll()
        }
        records = [:]
        notFoundDates = [:]
        inFlightIDs.removeAll()
        scannedCount = 0
        totalMissingCount = 0
        enrichedCount = 0
        status = (isEnabled && !hasCredential) ? .missingCredential : .idle
    }

    func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        if status == .scanning || status == .pausedForPlayback {
            status = .idle
        }
    }

    // MARK: - Foreground On-Demand & Background Library Scan

    func enrichOnDemandIfNeeded(_ item: JellyfinItem) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        guard isEnabled, hasCredential,
              let serverID = activeServerID, let userID = activeUserID,
              Self.needsEnrichment(item),
              records[item.id] == nil,
              !MetadataEnrichmentCache.isFreshNegative(notFoundDates[item.id]),
              !inFlightIDs.contains(item.id) else { return }

        inFlightIDs.insert(item.id)
        let currentGen = generation
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            let credential = await TMDBCredentials.readCredential() ?? ""
            guard let client = try? TMDBClient(credential: credential) else {
                await MainActor.run {
                    self.inFlightIDs.remove(item.id)
                    if self.generation == currentGen { self.status = .missingCredential }
                }
                return
            }
            await self.fetchAndStore(item: item, client: client, serverID: serverID, userID: userID, generation: currentGen, prefetchArt: true)
            await MainActor.run {
                _ = self.inFlightIDs.remove(item.id)
            }
        }
    }

    func startBackgroundScan(
        items: [JellyfinItem],
        pauseFlag: WarmingPauseFlag,
        forceRetryNotFound: Bool = false
    ) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        guard isEnabled, let serverID = activeServerID, let userID = activeUserID else { return }
        guard hasCredential else {
            status = .missingCredential
            return
        }

        scanTask?.cancel()
        let currentGen = generation

        scanTask = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            let credential = await TMDBCredentials.readCredential() ?? ""
            guard let client = try? TMDBClient(credential: credential) else {
                await MainActor.run {
                    guard self.generation == currentGen else { return }
                    self.status = .missingCredential
                }
                return
            }

            if forceRetryNotFound {
                let cleared = await self.cache.clearNotFound(serverID: serverID, userID: userID)
                await MainActor.run {
                    guard self.generation == currentGen else { return }
                    self.notFoundDates = cleared.notFound
                }
            }

            let pending: [JellyfinItem] = await MainActor.run {
                items.filter { item in
                    Self.needsEnrichment(item)
                        && self.records[item.id] == nil
                        && (forceRetryNotFound || !MetadataEnrichmentCache.isFreshNegative(self.notFoundDates[item.id]))
                }
            }

            await MainActor.run {
                guard self.generation == currentGen else { return }
                self.totalMissingCount = pending.count
                self.scannedCount = 0
                self.status = pending.isEmpty ? .idle : .scanning
            }
            guard !pending.isEmpty else { return }

            var hitRateLimit = false
            for item in pending {
                guard !Task.isCancelled else { break }
                while pauseFlag.isPaused && !Task.isCancelled {
                    await MainActor.run {
                        if self.generation == currentGen { self.status = .pausedForPlayback }
                    }
                    try? await Task.sleep(for: .seconds(1))
                }
                guard !Task.isCancelled else { break }
                await MainActor.run {
                    if self.generation == currentGen && self.status == .pausedForPlayback {
                        self.status = .scanning
                    }
                }

                let outcome = await self.fetchAndStore(
                    item: item,
                    client: client,
                    serverID: serverID,
                    userID: userID,
                    generation: currentGen,
                    prefetchArt: true
                )
                await MainActor.run {
                    guard self.generation == currentGen else { return }
                    self.scannedCount += 1
                }
                if case .rateLimited = outcome {
                    hitRateLimit = true
                    break
                }
                if case .authFailed(let msg) = outcome {
                    await MainActor.run {
                        guard self.generation == currentGen else { return }
                        self.status = .failed(msg)
                    }
                    return
                }
                // Polite pacing (~120ms) stays far below TMDB's rate limits.
                try? await Task.sleep(for: .milliseconds(120))
            }

            await MainActor.run {
                guard self.generation == currentGen else { return }
                if hitRateLimit {
                    self.status = .rateLimited
                } else if self.status == .scanning || self.status == .pausedForPlayback {
                    self.status = .idle
                }
            }
        }
    }

    private enum FetchOutcome {
        case enriched
        case notFound
        case rateLimited
        case authFailed(String)
        case transientError
    }

    @discardableResult
    private func fetchAndStore(
        item: JellyfinItem,
        client: TMDBClient,
        serverID: String,
        userID: String,
        generation expectedGen: UUID,
        prefetchArt: Bool
    ) async -> FetchOutcome {
        do {
            if let enriched = try await client.enrich(item: item) {
                let payload = await cache.upsert(enriched, for: item.id, serverID: serverID, userID: userID)
                if prefetchArt {
                    if let poster = enriched.posterURL {
                        await artworkCache.prefetchExternal(url: poster)
                    }
                    if let backdrop = enriched.backdropURL {
                        await artworkCache.prefetchExternal(url: backdrop)
                    }
                }
                await MainActor.run {
                    guard self.generation == expectedGen else { return }
                    self.records = payload.records
                    self.notFoundDates = payload.notFound
                    self.enrichedCount = payload.records.count
                }
                return .enriched
            } else {
                let payload = await cache.markNotFound(itemID: item.id, serverID: serverID, userID: userID)
                await MainActor.run {
                    guard self.generation == expectedGen else { return }
                    self.notFoundDates = payload.notFound
                }
                return .notFound
            }
        } catch TMDBError.rateLimited {
            return .rateLimited
        } catch TMDBError.authentication {
            return .authFailed(TMDBError.authentication.localizedDescription)
        } catch {
            DiagnosticLog.log(.warning, .network, "TMDB enrich skipped for \(item.id): \(error.localizedDescription)")
            return .transientError
        }
    }
}

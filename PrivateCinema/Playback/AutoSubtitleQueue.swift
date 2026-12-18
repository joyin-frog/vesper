import CryptoKit
import Foundation
import SwiftUI

/// Dual-source (OpenSubtitles + Assrt) full-library automatic subtitle queue.
///
/// Priority order: `currentlyPlaying` > `continueWatching` > `recent` > `library`.
/// - Checks Jellyfin `MediaStreams` and local `SubtitleCache` first — zero external calls when preferred language exists.
/// - Per-provider quota cooldown (406/429): seamlessly fails over to the other configured provider; sleeps until next day when all configured providers hit quota.
/// - Negative-match cache (14-day TTL) prevents wasting quota on unmatchable clips.
@MainActor
final class AutoSubtitleQueue: ObservableObject {
    static let shared = AutoSubtitleQueue()
    nonisolated static let negativeTTL: TimeInterval = 14 * 24 * 60 * 60

    enum QueueState: Equatable {
        case idle
        case running
        case pausedForPlayback
        case missingCredentials
        case quotaCooldown(until: Date)
    }

    enum Priority: Int, Comparable {
        case playing = 0
        case continueWatching = 1
        case recent = 2
        case library = 3

        static func < (lhs: Priority, rhs: Priority) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    @Published private(set) var state: QueueState = .idle
    @Published private(set) var scannedCount = 0
    @Published private(set) var totalQueuedCount = 0
    @Published private(set) var downloadedCount = 0
    @Published private(set) var skippedCount = 0
    @Published private(set) var stats = SubtitleScanStats()
    @Published private(set) var lastMessage: String?
    @Published private(set) var openSubtitlesCooldownUntil: Date?
    @Published private(set) var assrtCooldownUntil: Date?
    @Published private(set) var builtinPublicCooldownUntil: Date?

    private let defaults: UserDefaults
    private let subtitleCache: SubtitleCache
    private let negativeStore: AutoSubtitleNegativeStore
    private let aggregator: SubtitleAggregator
    private var enabled = false
    private var preferredLanguage = "chi"
    private var hasOpenSubtitlesKey = false
    private var hasAssrtToken = false
    private var builtinPublicEnabled = false
    private var activeServerID: String?
    private var activeUserID: String?
    private var workerTask: Task<Void, Never>?
    private var playingTask: Task<Void, Never>?
    private var cooldownTimerTask: Task<Void, Never>?
    private var generation = UUID()

    init(
        defaults: UserDefaults = .standard,
        subtitleCache: SubtitleCache = .shared,
        negativeDirectory: URL? = nil,
        aggregator: SubtitleAggregator = .shared
    ) {
        self.defaults = defaults
        self.subtitleCache = subtitleCache
        self.negativeStore = AutoSubtitleNegativeStore(directory: negativeDirectory)
        self.aggregator = aggregator
        loadCooldowns()
    }

    // MARK: - Configuration & Session Lifecycle

    func configure(
        enabled: Bool,
        preferredLanguage: String,
        hasOpenSubtitlesKey: Bool,
        hasAssrtToken: Bool,
        builtinPublicEnabled: Bool = false
    ) {
        self.enabled = enabled
        self.preferredLanguage = preferredLanguage
        self.hasOpenSubtitlesKey = hasOpenSubtitlesKey
        self.hasAssrtToken = hasAssrtToken
        self.builtinPublicEnabled = builtinPublicEnabled

        let hasAnyProvider = hasOpenSubtitlesKey || hasAssrtToken || builtinPublicEnabled
        if !enabled {
            cancelAll()
            state = .idle
        } else if !hasAnyProvider {
            cancelAll()
            state = .missingCredentials
        } else if state == .missingCredentials {
            state = .idle
        }
    }

    func setActiveAccount(serverID: String?, userID: String?) {
        cancelAll()
        generation = UUID()
        activeServerID = serverID
        activeUserID = userID
        scannedCount = 0
        totalQueuedCount = 0
        downloadedCount = 0
        skippedCount = 0
        stats.reset()
        lastMessage = nil
        let hasAnyProvider = hasOpenSubtitlesKey || hasAssrtToken || builtinPublicEnabled
        state = (enabled && !hasAnyProvider) ? .missingCredentials : .idle
    }

    func cancelAll() {
        workerTask?.cancel()
        workerTask = nil
        playingTask?.cancel()
        playingTask = nil
        cooldownTimerTask?.cancel()
        cooldownTimerTask = nil
        if state == .running || state == .pausedForPlayback {
            state = .idle
        }
    }

    func resetCooldownsAndNegativeCache() async {
        openSubtitlesCooldownUntil = nil
        assrtCooldownUntil = nil
        builtinPublicCooldownUntil = nil
        defaults.removeObject(forKey: "autoSubCooldown.openSubtitles")
        defaults.removeObject(forKey: "autoSubCooldown.assrt")
        defaults.removeObject(forKey: "autoSubCooldown.builtinPublic")
        await aggregator.clearCooldowns()
        await aggregator.resetStats()
        stats.reset()
        if let serverID = activeServerID, let userID = activeUserID {
            await negativeStore.clear(serverID: serverID, userID: userID)
        }
        if case .quotaCooldown = state {
            state = .idle
        }
    }

    // MARK: - Priority Ordering & Cooldown Logic (Testable Pure Helpers)

    nonisolated static func buildPrioritizedItems(
        continueWatching: [JellyfinItem],
        recent: [JellyfinItem],
        library: [JellyfinItem]
    ) -> [JellyfinItem] {
        var seen: Set<String> = []
        var ordered: [JellyfinItem] = []
        let appendEligible: ([JellyfinItem]) -> Void = { list in
            for item in list {
                guard (item.type == "Movie" || item.type == "Episode"),
                      !item.id.hasPrefix("demo-"),
                      seen.insert(item.id).inserted else { continue }
                ordered.append(item)
            }
        }
        appendEligible(continueWatching)
        appendEligible(recent)
        appendEligible(library)
        return ordered
    }

    nonisolated static func nextQuotaResetDate(from now: Date = Date()) -> Date {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        if let tomorrowStart = utc.nextDate(
            after: now,
            matching: DateComponents(hour: 0, minute: 5, second: 0),
            matchingPolicy: .nextTime
        ), tomorrowStart.timeIntervalSince(now) >= 1800 {
            return tomorrowStart
        }
        return now.addingTimeInterval(6 * 60 * 60)
    }

    func availableProviders(now: Date = Date()) -> [SubtitleProviderKind] {
        var list: [SubtitleProviderKind] = []
        if hasAssrtToken && !isInCooldown(.assrt, now: now) {
            // For Chinese preferences, Assrt has higher Chinese drama/movie hit rate; try first and fall back to OpenSubtitles.
            if preferredLanguage.lowercased().contains("zh") || preferredLanguage.lowercased().contains("chi") || preferredLanguage.isEmpty {
                list.append(.assrt)
            }
        }
        if hasOpenSubtitlesKey && !isInCooldown(.openSubtitles, now: now) {
            list.append(.openSubtitles)
        }
        if hasAssrtToken && !isInCooldown(.assrt, now: now) && !list.contains(.assrt) {
            list.append(.assrt)
        }
        if builtinPublicEnabled && !isInCooldown(.builtinPublic, now: now) {
            list.append(.builtinPublic)
        }
        return list
    }

    func isInCooldown(_ provider: SubtitleProviderKind, now: Date = Date()) -> Bool {
        let until: Date? = switch provider {
        case .openSubtitles: openSubtitlesCooldownUntil
        case .assrt: assrtCooldownUntil
        case .builtinPublic: builtinPublicCooldownUntil
        }
        guard let until else { return false }
        return until > now
    }

    func recordQuotaCooldown(for provider: SubtitleProviderKind, now: Date = Date()) {
        let until = Self.nextQuotaResetDate(from: now)
        switch provider {
        case .openSubtitles:
            openSubtitlesCooldownUntil = until
            defaults.set(until.timeIntervalSince1970, forKey: "autoSubCooldown.openSubtitles")
        case .assrt:
            assrtCooldownUntil = until
            defaults.set(until.timeIntervalSince1970, forKey: "autoSubCooldown.assrt")
        case .builtinPublic:
            builtinPublicCooldownUntil = until
            defaults.set(until.timeIntervalSince1970, forKey: "autoSubCooldown.builtinPublic")
        }
    }

    private func earliestActiveCooldown(now: Date = Date()) -> Date? {
        let dates = [
            hasOpenSubtitlesKey ? openSubtitlesCooldownUntil : nil,
            hasAssrtToken ? assrtCooldownUntil : nil,
            builtinPublicEnabled ? builtinPublicCooldownUntil : nil
        ].compactMap { $0 }.filter { $0 > now }
        return dates.min()
    }

    private var configuredProviderKinds: Set<SubtitleProviderKind> {
        var kinds: Set<SubtitleProviderKind> = []
        if hasAssrtToken { kinds.insert(.assrt) }
        if hasOpenSubtitlesKey { kinds.insert(.openSubtitles) }
        if builtinPublicEnabled { kinds.insert(.builtinPublic) }
        return kinds
    }

    private func syncCooldownsFromAggregator() async {
        openSubtitlesCooldownUntil = await aggregator.cooldownUntil(for: .openSubtitles)
        assrtCooldownUntil = await aggregator.cooldownUntil(for: .assrt)
        builtinPublicCooldownUntil = await aggregator.cooldownUntil(for: .builtinPublic)
        stats = await aggregator.currentStats()
    }

    // MARK: - Immediate Priority for Currently Playing Item

    /// Jumps a currently-playing item to the head of the queue; if it lacks preferred-language subtitles,
    /// downloads from the best available provider and invokes `onDownloaded` so PlaybackSession mounts it live.
    func prioritizePlayingItem(
        _ item: JellyfinItem,
        source: MediaSource?,
        client: JellyfinClient,
        serverID: String,
        userID: String,
        onDownloaded: @escaping @MainActor (SubtitleCache.Cached) -> Void
    ) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        guard enabled, (hasOpenSubtitlesKey || hasAssrtToken || builtinPublicEnabled) else { return }
        guard item.type == "Movie" || item.type == "Episode" else { return }

        if let source, SubtitleLanguageMatcher.hasPreferredSubtitle(mediaSources: [source], preferredLanguage: preferredLanguage) {
            return
        }
        // Decision #3: When a remote Jellyfin source already has a frame-accurate embedded PGS/bitmap
        // Chinese track, only auto-upgrade to an online text track when the release fingerprint strongly matches.
        let hasBitmapChineseFallback = source.map {
            SubtitleLanguageMatcher.hasPreferredSubtitle(mediaSources: [$0], preferredLanguage: preferredLanguage, requireText: false)
        } ?? false

        playingTask?.cancel()
        let currentGen = generation
        let lang = preferredLanguage
        let cache = subtitleCache
        let scope = SubtitleCacheScope.remote(server: serverID, user: userID, item: item.id)

        playingTask = Task { [weak self] in
            guard let self else { return }
            let existing = await cache.all(scope: scope)
            if SubtitleLanguageMatcher.hasPreferredCachedSubtitle(existing, preferredLanguage: lang) {
                return
            }
            guard !Task.isCancelled, self.generation == currentGen else { return }

            let result = await self.resolveAndDownload(
                item: item,
                releaseHint: SubtitleCandidateScorer.ReleaseHint.detect(from: source),
                client: client,
                scope: scope,
                serverID: serverID,
                userID: userID,
                preferredLanguage: lang,
                requireStrongReleaseMatch: hasBitmapChineseFallback
            )
            guard !Task.isCancelled, self.generation == currentGen else { return }
            if case .downloaded(let cached, let provider) = result {
                self.downloadedCount += 1
                self.lastMessage = "已通过 \(provider.displayName) 自动匹配「\(item.title)」字幕"
                onDownloaded(cached)
            }
        }
    }

    // MARK: - Background Full-Library Queue

    func startBackgroundQueue(
        continueWatching: [JellyfinItem],
        recent: [JellyfinItem],
        library: [JellyfinItem],
        client: JellyfinClient,
        pauseFlag: WarmingPauseFlag,
        forceResetNegative: Bool = false
    ) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        guard enabled, let serverID = activeServerID, let userID = activeUserID else { return }
        guard hasOpenSubtitlesKey || hasAssrtToken || builtinPublicEnabled else {
            state = .missingCredentials
            return
        }

        workerTask?.cancel()
        cooldownTimerTask?.cancel()
        let currentGen = generation
        let lang = preferredLanguage
        let prioritized = Self.buildPrioritizedItems(
            continueWatching: continueWatching,
            recent: recent,
            library: library
        )

        workerTask = Task { [weak self] in
            guard let self else { return }
            if forceResetNegative {
                await self.resetCooldownsAndNegativeCache()
            }

            if self.availableProviders().isEmpty, let until = self.earliestActiveCooldown() {
                self.enterCooldown(until: until, resumeHandler: {
                    self.startBackgroundQueue(
                        continueWatching: continueWatching,
                        recent: recent,
                        library: library,
                        client: client,
                        pauseFlag: pauseFlag
                    )
                })
                return
            }

            self.totalQueuedCount = prioritized.count
            self.scannedCount = 0
            self.skippedCount = 0
            self.state = prioritized.isEmpty ? .idle : .running
            guard !prioritized.isEmpty else { return }

            for item in prioritized {
                guard !Task.isCancelled, self.generation == currentGen else { break }
                while pauseFlag.isPaused && !Task.isCancelled {
                    self.state = .pausedForPlayback
                    try? await Task.sleep(for: .seconds(1))
                }
                guard !Task.isCancelled, self.generation == currentGen else { break }
                if self.state == .pausedForPlayback { self.state = .running }

                if self.availableProviders().isEmpty, let until = self.earliestActiveCooldown() {
                    self.enterCooldown(until: until, resumeHandler: {
                        self.startBackgroundQueue(
                            continueWatching: continueWatching,
                            recent: recent,
                            library: library,
                            client: client,
                            pauseFlag: pauseFlag
                        )
                    })
                    return
                }

                let scope = SubtitleCacheScope.remote(server: serverID, user: userID, item: item.id)
                let cached = await self.subtitleCache.all(scope: scope)
                if SubtitleLanguageMatcher.hasPreferredCachedSubtitle(cached, preferredLanguage: lang) {
                    self.skippedCount += 1
                    self.scannedCount += 1
                    continue
                }
                if await self.negativeStore.isFreshNegative(itemID: item.id, serverID: serverID, userID: userID) {
                    self.skippedCount += 1
                    self.scannedCount += 1
                    continue
                }

                // Check Jellyfin MediaStreams via PlaybackInfo (cached) before touching external subtitle APIs.
                let playback = try? await client.playbackInfo(item: item.id, policy: .direct)
                guard !Task.isCancelled, self.generation == currentGen else { break }
                if SubtitleLanguageMatcher.hasPreferredSubtitle(mediaSources: playback?.mediaSources, preferredLanguage: lang) {
                    self.skippedCount += 1
                    self.scannedCount += 1
                    continue
                }
                let detailed = (try? await client.item(id: item.id)) ?? item
                guard !Task.isCancelled, self.generation == currentGen else { break }

                let outcome = await self.resolveAndDownload(
                    item: detailed,
                    releaseHint: SubtitleCandidateScorer.ReleaseHint.detect(from: playback?.mediaSources?.first),
                    client: client,
                    scope: scope,
                    serverID: serverID,
                    userID: userID,
                    preferredLanguage: lang
                )
                guard !Task.isCancelled, self.generation == currentGen else { break }
                self.scannedCount += 1
                switch outcome {
                case .downloaded(_, let provider):
                    self.downloadedCount += 1
                    self.lastMessage = "已通过 \(provider.displayName) 为「\(detailed.title)」补齐字幕"
                case .notFound:
                    await self.negativeStore.markNotFound(itemID: detailed.id, serverID: serverID, userID: userID)
                case .allQuotaExhausted:
                    if let until = self.earliestActiveCooldown() {
                        self.enterCooldown(until: until, resumeHandler: {
                            self.startBackgroundQueue(
                                continueWatching: continueWatching,
                                recent: recent,
                                library: library,
                                client: client,
                                pauseFlag: pauseFlag
                            )
                        })
                        return
                    }
                case .transientError:
                    break
                }
                // Polite background interval (~1.2s) protects external APIs and NAS I/O.
                try? await Task.sleep(for: .milliseconds(1200))
            }

            if self.generation == currentGen && (self.state == .running || self.state == .pausedForPlayback) {
                self.state = .idle
            }
        }
    }

    // MARK: - Dual-Source Resolution & Failover

    private enum DownloadOutcome {
        case downloaded(SubtitleCache.Cached, SubtitleProviderKind)
        case notFound
        case allQuotaExhausted
        case transientError
    }

    private func resolveAndDownload(
        item: JellyfinItem,
        releaseHint: SubtitleCandidateScorer.ReleaseHint?,
        client: JellyfinClient,
        scope: SubtitleCacheScope,
        serverID: String,
        userID: String,
        preferredLanguage: String,
        requireStrongReleaseMatch: Bool = false
    ) async -> DownloadOutcome {
        var seriesItem: JellyfinItem? = nil
        if item.type == "Episode", let seriesID = item.seriesId {
            seriesItem = try? await client.item(id: seriesID)
        }

        let request = SubtitleSearchRequest(
            item: item,
            series: seriesItem,
            languages: SubtitleLanguageMatcher.openSubtitlesLanguages(for: preferredLanguage),
            preferredLanguage: preferredLanguage,
            releaseHint: releaseHint,
            requireStrongReleaseMatch: requireStrongReleaseMatch,
            englishCompanionOnly: false
        )

        let outcome = await aggregator.resolveBestAndDownload(
            request: request,
            configuredKinds: configuredProviderKinds,
            recordStats: true
        )
        await syncCooldownsFromAggregator()

        switch outcome {
        case .downloaded(let payload):
            do {
                let saved = try await subtitleCache.save(
                    payload.data,
                    extension: payload.fileExtension,
                    title: payload.title,
                    language: payload.language,
                    remoteID: payload.remoteID,
                    scope: scope
                )
                return .downloaded(saved, payload.providerKind)
            } catch {
                DiagnosticLog.log(.warning, .network, "Failed caching subtitle for \(item.id): \(error.localizedDescription)")
                return .transientError
            }
        case .notFound:
            return .notFound
        case .allRateLimited:
            return .allQuotaExhausted
        case .failed(let error):
            DiagnosticLog.log(.warning, .network, "SubtitleAggregator failed for \(item.id): \(error.localizedDescription)")
            return .transientError
        }
    }

    private func enterCooldown(until: Date, resumeHandler: @escaping @MainActor () -> Void) {
        state = .quotaCooldown(until: until)
        lastMessage = "字幕源已达当日配额，将在冷却结束后自动续跑"
        cooldownTimerTask?.cancel()
        let currentGen = generation
        cooldownTimerTask = Task { [weak self] in
            let waitSeconds = max(until.timeIntervalSinceNow, 5)
            try? await Task.sleep(for: .seconds(min(waitSeconds, 24 * 60 * 60)))
            guard !Task.isCancelled, let self, self.generation == currentGen, self.enabled else { return }
            resumeHandler()
        }
    }

    private func loadCooldowns() {
        let now = Date()
        let osTs = defaults.double(forKey: "autoSubCooldown.openSubtitles")
        if osTs > now.timeIntervalSince1970 {
            openSubtitlesCooldownUntil = Date(timeIntervalSince1970: osTs)
        }
        let assrtTs = defaults.double(forKey: "autoSubCooldown.assrt")
        if assrtTs > now.timeIntervalSince1970 {
            assrtCooldownUntil = Date(timeIntervalSince1970: assrtTs)
        }
    }
}

private actor AutoSubtitleNegativeStore {
    private let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Vesper/AutoSubtitleState", isDirectory: true)
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("Vesper/AutoSubtitleState", isDirectory: true)
    }

    func isFreshNegative(itemID: String, serverID: String, userID: String, now: Date = Date()) -> Bool {
        let map = load(serverID: serverID, userID: userID)
        guard let date = map[itemID] else { return false }
        return now.timeIntervalSince(date) < AutoSubtitleQueue.negativeTTL
    }

    func markNotFound(itemID: String, serverID: String, userID: String, now: Date = Date()) {
        var map = load(serverID: serverID, userID: userID)
        map[itemID] = now
        save(map, serverID: serverID, userID: userID)
    }

    func clear(serverID: String, userID: String) {
        try? FileManager.default.removeItem(at: fileURL(serverID: serverID, userID: userID))
    }

    private func load(serverID: String, userID: String) -> [String: Date] {
        guard let data = try? Data(contentsOf: fileURL(serverID: serverID, userID: userID)),
              let decoded = try? JSONDecoder().decode([String: Date].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func save(_ map: [String: Date], serverID: String, userID: String) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) {
            try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        guard let data = try? JSONEncoder().encode(map) else { return }
        try? data.write(to: fileURL(serverID: serverID, userID: userID), options: .atomic)
    }

    private func fileURL(serverID: String, userID: String) -> URL {
        let key = "\(serverID.utf8.count):\(serverID)\(userID)"
        let digest = SHA256.hash(data: Data(key.utf8))
        return directory.appendingPathComponent(digest.map { String(format: "%02x", $0) }.joined() + ".json")
    }
}

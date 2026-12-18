import CryptoKit
import Foundation
import Security
import SwiftUI

@MainActor
final class VesperStore: ObservableObject {
    @Published var settingsTab: SettingsTab = .general
    @Published var session: ServerSession?
    @Published var connected = false
    @Published var libraries: [JellyfinItem] = []
    @Published var shelves: [Shelf] = []
    @Published var continueWatching: [JellyfinItem] = []
    @Published var collections: [JellyfinItem] = []
    @Published var hiddenContinueWatchingIDs: Set<String> = []
    @Published var searchHistory: [String] = []
    @Published var showingOfflineCache = false
    @Published var cachedAt: Date?
    @Published var cacheSizeBytes = 0
    @Published var warmingCache = false
    @Published var indexedLibraryRecords: [LocalSearch.PrecomputedRecord] = []
    @Published var indexingLibrary = false
    var libraryIndexUpdatedAt: Date?
    var libraryIndexTask: Task<Void, Never>?
    var lastSyncedAt: Date?
    private var silentSyncing = false
    @Published var loading = false
    @Published var restoring = false
    @Published var restoreAttempted = false
    @Published var demo = false
    @Published var alert: String?
    @Published var credentialNotice: String?
    @Published var policy: PlaybackPolicy {
        didSet { defaults.set(policy.rawValue, forKey: "playbackPolicy") }
    }
    @Published var appearanceMode: AppearanceMode {
        didSet { defaults.set(appearanceMode.rawValue, forKey: "appearanceMode") }
    }
    @Published var useVibrancy: Bool {
        didSet { defaults.set(useVibrancy, forKey: "useVibrancy") }
    }
    @Published var backgroundCacheEnabled: Bool {
        didSet {
            defaults.set(backgroundCacheEnabled, forKey: "backgroundCacheEnabled")
            if backgroundCacheEnabled {
                scheduleBackgroundWarming()
                scheduleLibraryIndexSync()
            } else {
                cancelBackgroundWarming()
            }
        }
    }
    @Published var onlineSubtitleSearchEnabled: Bool {
        didSet {
            defaults.set(onlineSubtitleSearchEnabled, forKey: "onlineSubtitleSearchEnabled")
            if onlineSubtitleSearchEnabled {
                Task { await refreshOpenSubtitlesKeyStatus() }
            }
        }
    }
    @Published var hasOpenSubtitlesAPIKey = false
    @Published var tmdbAutoEnrichmentEnabled: Bool {
        didSet {
            defaults.set(tmdbAutoEnrichmentEnabled, forKey: "tmdbAutoEnrichmentEnabled")
            syncAutomationCoordinators()
            if tmdbAutoEnrichmentEnabled {
                Task {
                    await refreshTMDBCredentialStatus()
                    scheduleAutoEnrichment()
                }
            }
        }
    }
    @Published var hasTMDBCredential = false
    @Published var externalRatingsEnabled: Bool {
        didSet {
            defaults.set(externalRatingsEnabled, forKey: "externalRatingsEnabled")
            syncAutomationCoordinators()
            if externalRatingsEnabled {
                Task {
                    await refreshMDBListCredentialStatus()
                    scheduleExternalRatingsScan()
                }
            }
        }
    }
    @Published var hasMDBListAPIKey = false
    @Published var autoDownloadSubtitlesEnabled: Bool {
        didSet {
            defaults.set(autoDownloadSubtitlesEnabled, forKey: "autoDownloadSubtitlesEnabled")
            syncAutomationCoordinators()
            if autoDownloadSubtitlesEnabled {
                Task {
                    await refreshSubtitleProviderCredentials()
                    scheduleAutoSubtitleQueue()
                }
            }
        }
    }
    @Published var hasAssrtToken = false
    @Published var builtinPublicSubtitleEnabled: Bool {
        didSet {
            defaults.set(builtinPublicSubtitleEnabled, forKey: "builtinPublicSubtitleEnabled")
            syncSubtitleAggregatorConfiguration()
            syncAutomationCoordinators()
        }
    }
    @Published var subtitleProviderOrder: [SubtitleProviderKind] {
        didSet { persistSubtitleProviderOrder(subtitleProviderOrder) }
    }
    @Published var aiTranslationSettings: AITranslationSettings {
        didSet { aiTranslationSettings.save(to: defaults) }
    }
    @Published var hasAITranslationAPIKey = false
    @Published var aiTranslationCacheBytes = 0
    let capabilities: PlatformCapabilities

    func refreshOpenSubtitlesKeyStatus() async {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        hasOpenSubtitlesAPIKey = !(await OpenSubtitlesCredentials.readAPIKey() ?? "").isEmpty
        syncAutomationCoordinators()
    }

    func refreshTMDBCredentialStatus() async {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        hasTMDBCredential = !(await TMDBCredentials.readCredential() ?? "").isEmpty
        syncAutomationCoordinators()
    }

    func refreshMDBListCredentialStatus() async {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        hasMDBListAPIKey = !(await MDBListCredentials.readCredential() ?? "").isEmpty
        syncAutomationCoordinators()
    }

    func refreshAssrtTokenStatus() async {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        hasAssrtToken = !(await AssrtCredentials.readToken() ?? "").isEmpty
        syncAutomationCoordinators()
    }

    func refreshSubtitleProviderCredentials() async {
        await refreshOpenSubtitlesKeyStatus()
        await refreshAssrtTokenStatus()
    }

    func syncAutomationCoordinators() {
        EnrichmentCoordinator.shared.configure(
            enabled: tmdbAutoEnrichmentEnabled,
            hasCredential: hasTMDBCredential
        )
        ExternalRatingsCoordinator.shared.configure(
            enabled: externalRatingsEnabled,
            hasCredential: hasMDBListAPIKey
        )
        AutoSubtitleQueue.shared.configure(
            enabled: autoDownloadSubtitlesEnabled,
            preferredLanguage: defaults.string(forKey: "subtitleLanguage") ?? "chi",
            hasOpenSubtitlesKey: hasOpenSubtitlesAPIKey,
            hasAssrtToken: hasAssrtToken,
            builtinPublicEnabled: builtinPublicSubtitleEnabled
        )
    }

    struct Shelf: Identifiable, Codable, Equatable, Sendable {
        let title: String
        let libraryID: String
        let items: [JellyfinItem]
        var id: String { libraryID }
    }

    let defaults: UserDefaults
    let catalogCache: OfflineCatalogCache
    let metadataCache: MetadataCache
    let artworkCache: ArtworkCache
    let searchIndex: LibrarySearchIndex
    let device: String
    var connection: JellyfinClient?
    let keychainService = "local.privatecinema.macos.jellyfin"
    var generation = UUID()
    var backgroundWarmTask: Task<Void, Never>?
    var detailPrefetchTask: Task<Void, Never>?
    let warmingPause = WarmingPauseFlag()

    init(defaults: UserDefaults = .standard, catalogCache: OfflineCatalogCache = .shared,
         artworkCache: ArtworkCache = .shared, metadataCache: MetadataCache = .shared,
         searchIndex: LibrarySearchIndex = .shared) {
        self.defaults = defaults
        self.catalogCache = catalogCache
        self.metadataCache = metadataCache
        self.artworkCache = artworkCache
        self.searchIndex = searchIndex
        let device = defaults.string(forKey: "deviceID") ?? UUID().uuidString
        self.device = device
        defaults.set(device, forKey: "deviceID")
        policy = PlaybackPolicy(rawValue: defaults.string(forKey: "playbackPolicy") ?? "") ?? .direct
        appearanceMode = AppearanceMode(rawValue: defaults.string(forKey: "appearanceMode") ?? "") ?? .dark
        useVibrancy = defaults.object(forKey: "useVibrancy") as? Bool ?? true
        backgroundCacheEnabled = defaults.object(forKey: "backgroundCacheEnabled") as? Bool ?? true
        onlineSubtitleSearchEnabled = defaults.bool(forKey: "onlineSubtitleSearchEnabled")
        tmdbAutoEnrichmentEnabled = defaults.bool(forKey: "tmdbAutoEnrichmentEnabled")
        externalRatingsEnabled = defaults.bool(forKey: "externalRatingsEnabled")
        autoDownloadSubtitlesEnabled = defaults.bool(forKey: "autoDownloadSubtitlesEnabled")
        builtinPublicSubtitleEnabled = defaults.bool(forKey: "builtinPublicSubtitleEnabled")
        subtitleProviderOrder = Self.loadSubtitleProviderOrder(from: defaults)
        aiTranslationSettings = AITranslationSettings.load(from: defaults)
        capabilities = Self.defaultPlatformCapabilities
        syncSubtitleAggregatorConfiguration()
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            Task { @MainActor [weak self] in
                await self?.refreshSubtitleProviderCredentials()
                await self?.refreshTMDBCredentialStatus()
                await self?.refreshMDBListCredentialStatus()
                await self?.refreshAITranslationCredentialStatus()
            }
        }
        // Legacy global records have no reliable account owner. Do not assign them
        // to whichever account happens to be signed in during an upgrade.
        defaults.removeObject(forKey: "hiddenContinueWatchingIDs")
        defaults.removeObject(forKey: "searchHistory")
        if let data = defaults.data(forKey: "serverSession") {
            session = try? JSONDecoder().decode(ServerSession.self, from: data)
        }
        if let session, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            PersonalRatingStore.shared.hydrate(serverID: session.serverID, userID: session.userID)
        }
        loadBrowsingPreferences()
    }

    var client: JellyfinClient? { connected ? connection : nil }

    var cacheServerAddress: URL? { demo ? nil : session?.address }

    var hasCachedHomeContent: Bool {
        !libraries.isEmpty || !shelves.isEmpty || !continueWatching.isEmpty
    }

    var hasPendingSessionRestore: Bool {
        !demo && !connected && !showingOfflineCache && session != nil && (restoring || !restoreAttempted)
    }

    func restore(reportFailure: Bool = true) async {
        guard !restoring else { return }
        guard let session, !demo else {
            restoreAttempted = true
            return
        }
        restoring = true
        defer {
            restoring = false
            restoreAttempted = true
        }
        let generation = generation
        // Hydrate cached home catalog immediately on cold start so the UI paints
        // right away while server reachability and fresh data resolve in parallel.
        if !hasCachedHomeContent {
            _ = await loadOfflineSnapshotIfAvailable(for: session, generation: generation, markOffline: false)
        }
        if indexedLibraryRecords.isEmpty {
            await hydrateSearchIndexIfAvailable(for: session, generation: generation)
        }
        let token: String?
        if let existing = connection?.token {
            token = existing
        } else {
            token = await credential(for: session)
        }
        guard self.generation == generation, !demo else { return }
        guard let token else {
            await loadOfflineSnapshotIfAvailable(for: session, generation: generation, markOffline: true)
            return
        }
        var candidates = [session.address]
        if let alternate = session.alternateAddress { candidates.append(alternate) }
        for address in candidates {
            let publicClient = JellyfinClient(address: address, deviceID: device)
            if (try? await publicClient.serverInfo().id) == session.serverID, self.generation == generation {
                connection = JellyfinClient(address: address, token: token, deviceID: device, userID: session.userID)
                connected = true
                showingOfflineCache = false
                await reload()
                return
            }
        }
        if self.generation == generation {
            connected = false
            let loadedCache = await loadOfflineSnapshotIfAvailable(for: session, generation: generation, markOffline: true)
            if !loadedCache && reportFailure {
                alert = "无法连接到已保存的 Jellyfin 服务器。"
            }
        }
    }

    @discardableResult
    func loadOfflineSnapshotIfAvailable(
        for session: ServerSession,
        generation: UUID,
        markOffline: Bool = true
    ) async -> Bool {
        let snapshot = await catalogCache.load(serverID: session.serverID, userID: session.userID)
        guard self.generation == generation else { return false }
        if let snapshot {
            libraries = snapshot.libraries
            continueWatching = snapshot.continueWatching.filter { !hiddenContinueWatchingIDs.contains($0.seriesId ?? $0.id) }
            shelves = snapshot.shelves
            collections = snapshot.collections
            cachedAt = snapshot.cachedAt
            if markOffline {
                showingOfflineCache = true
            }
            return true
        }
        if markOffline {
            showingOfflineCache = false
            cachedAt = nil
        }
        return false
    }

    func keepConnectionAvailable() async {
        guard let session, !demo else { return }
        let generation = generation
        if let address = client?.address {
            let probe = JellyfinClient(address: address, deviceID: device)
            if (try? await probe.serverInfo().id) == session.serverID { return }
        }
        guard !Task.isCancelled, generation == self.generation else { return }
        connected = false
        await restore(reportFailure: false)
    }

    func publicClient(address: String) throws -> JellyfinClient {
        JellyfinClient(address: try JellyfinClient.parseAddress(address), deviceID: device)
    }

    func probeLatency(for address: URL) async -> Int? {
        let probe = JellyfinClient(address: address, deviceID: device)
        let started = ContinuousClock.now
        guard (try? await probe.serverInfo()) != nil else { return nil }
        let elapsed = started.duration(to: .now)
        return max(Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000), 1)
    }

    func signIn(address: String, alternate: String, username: String, password: String) async throws {
        let primary = try publicClient(address: address)
        let info = try await primary.serverInfo()
        let second = try await verifyAlternate(alternate, serverID: info.id)
        let result = try await primary.login(name: username, password: password)
        try await establish(primary, alternate: second, info: info, result: result)
    }

    func finishQuickConnect(client: JellyfinClient, alternate: String, secret: String) async throws {
        let info = try await client.serverInfo()
        let second = try await verifyAlternate(alternate, serverID: info.id)
        let result = try await client.finishQuickConnect(secret: secret)
        try await establish(client, alternate: second, info: info, result: result)
    }

    func verifyAlternate(_ value: String, serverID: String) async throws -> URL? {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let client = try publicClient(address: value)
        guard try await client.serverInfo().id == serverID else { throw JellyfinError.wrongServer }
        return client.address
    }

    func establish(_ client: JellyfinClient, alternate: URL?, info: ServerInfo,
                           result: JellyfinClient.LoginResult) async throws {
        let newSession = ServerSession(address: client.address, alternateAddress: alternate, serverID: info.id,
                                       userID: result.user.id, userName: result.user.name, serverName: info.serverName.isEmpty ? "Jellyfin" : info.serverName)
        try Task.checkCancellation()
        let serialized = try JSONEncoder().encode(newSession)
        let status = await saveCredential(result.accessToken, for: newSession)
        if status == errSecSuccess {
            if let old = session, account(old) != account(newSession) {
                deleteCredential(for: old)
            }
            defaults.set(serialized, forKey: "serverSession")
            credentialNotice = nil
        } else {
            // Keep the authenticated session usable without writing its token outside Keychain.
            defaults.removeObject(forKey: "serverSession")
            let reason = SecCopyErrorMessageString(status, nil) as String?
            let detail = reason.map { " \($0)" } ?? ""
            credentialNotice = "本次已登录。系统钥匙串未能保存登录凭证（\(status)）。\(detail) 退出应用后需重新登录。"
        }
        generation = UUID()
        cancelBackgroundWarming()
        cancelLibraryIndexSync()
        loading = false
        session = newSession
        demo = false
        indexedLibraryRecords = []
        libraryIndexUpdatedAt = nil
        loadBrowsingPreferences()
        libraries = []
        shelves = []
        continueWatching = []
        collections = []
        indexedLibraryRecords = []
        libraryIndexUpdatedAt = nil
        showingOfflineCache = false
        cachedAt = nil
        lastSyncedAt = nil
        connection = JellyfinClient(address: client.address, token: result.accessToken, deviceID: device, userID: result.user.id)
        connected = true
        restoreAttempted = true
        await reload()
    }

    func signOut() {
        generation = UUID()
        cancelBackgroundWarming()
        cancelLibraryIndexSync()
        if let session {
            defaults.removeObject(forKey: browsingKey("searchHistory", for: session))
            defaults.removeObject(forKey: browsingKey("hiddenContinueWatchingIDs", for: session))
            defaults.removeObject(forKey: browsingKey("catalogPreferences", for: session))
            deleteCredential(for: session)
            let cache = catalogCache
            let meta = metadataCache
            let idx = searchIndex
            let serverID = session.serverID
            let userID = session.userID
            Task.detached(priority: .utility) {
                await cache.clear(serverID: serverID, userID: userID)
                await meta.clear(serverID: serverID, userID: userID)
                await idx.clear(serverID: serverID, userID: userID)
                await MetadataEnrichmentCache.shared.clear(serverID: serverID, userID: userID)
                await ExternalRatingsCache.shared.clear(serverID: serverID, userID: userID)
            }
        }
        EnrichmentCoordinator.shared.resetSession()
        ExternalRatingsCoordinator.shared.resetSession()
        PersonalRatingStore.shared.resetActiveSession()
        AutoSubtitleQueue.shared.setActiveAccount(serverID: nil, userID: nil)
        defaults.removeObject(forKey: "serverSession")
        artworkCache.clear()
        Task.detached(priority: .utility) {
            await PlaybackInfoCache.shared.invalidateAll()
        }
        credentialNotice = nil
        session = nil
        connection = nil
        connected = false
        loading = false
        restoreAttempted = true
        demo = false
        loadBrowsingPreferences()
        libraries = []
        shelves = []
        continueWatching = []
        collections = []
        indexedLibraryRecords = []
        libraryIndexUpdatedAt = nil
        showingOfflineCache = false
        cachedAt = nil
        lastSyncedAt = nil
        cacheSizeBytes = 0
    }

    @discardableResult
    func syncIfStale(minInterval: TimeInterval = 30) async -> Bool {
        guard connected, !demo, !loading, !silentSyncing else { return false }
        if let lastSyncedAt, Date().timeIntervalSince(lastSyncedAt) < minInterval {
            return false
        }
        return await reload(forceIndexSync: false, silent: true)
    }

    @discardableResult
    func reload(forceIndexSync: Bool = false, silent: Bool = false) async -> Bool {
        guard !loading, !silentSyncing, let client else { return false }
        let generation = generation
        let previousLibraryIDs = libraries.map(\.id)
        let previousShelfItemIDs = shelves.map { $0.items.map(\.id) }
        let previousContinueIDs = continueWatching.map(\.id)
        let hadLoadedContent = !libraries.isEmpty || !shelves.isEmpty
        if silent {
            silentSyncing = true
        } else {
            loading = true
        }
        defer {
            if silent {
                silentSyncing = false
            } else if self.generation == generation {
                loading = false
            }
        }
        do {
            let libraries = try await client.libraries()
            guard self.generation == generation else { return false }
            self.libraries = libraries
            async let resumed = try? client.resume()
            async let upcoming = try? client.nextUp()
            async let fetchedCollections = try? client.collections()
            let shelves = try await withThrowingTaskGroup(of: (Int, Shelf).self) { group in
                for (index, library) in libraries.enumerated() {
                    group.addTask {
                        let items = try await client.recent(library: library.id)
                        return (index, Shelf(title: "最近添加 · \(library.name)", libraryID: library.id, items: items))
                    }
                }
                var output: [(Int, Shelf)] = []
                for try await shelf in group { output.append(shelf) }
                return output.sorted { $0.0 < $1.0 }.map(\.1)
            }
            let (resumable, nextEpisodes, boxSets) = await (resumed, upcoming, fetchedCollections)
            let combined = (resumable ?? []) + (nextEpisodes ?? [])
            var seen: Set<String> = []
            guard self.generation == generation else { return false }
            let deduplicatedResume = combined.filter { seen.insert($0.seriesId ?? $0.id).inserted }
            let visibleResume = deduplicatedResume.filter { !hiddenContinueWatchingIDs.contains($0.seriesId ?? $0.id) }
            let catalogChanged = hadLoadedContent && (
                libraries.map(\.id) != previousLibraryIDs ||
                shelves.map { $0.items.map(\.id) } != previousShelfItemIDs
            )
            let contentChanged = catalogChanged || (hadLoadedContent && visibleResume.map(\.id) != previousContinueIDs)
            continueWatching = visibleResume
            self.shelves = shelves
            collections = boxSets ?? []
            showingOfflineCache = false
            let now = Date()
            cachedAt = now
            lastSyncedAt = now
            if let session {
                let snapshot = OfflineCatalogCache.Snapshot(
                    libraries: libraries,
                    continueWatching: deduplicatedResume,
                    shelves: shelves,
                    collections: collections,
                    cachedAt: now
                )
                await catalogCache.save(snapshot, serverID: session.serverID, userID: session.userID)
            }
            if let session {
                await EnrichmentCoordinator.shared.hydrate(serverID: session.serverID, userID: session.userID)
                await ExternalRatingsCoordinator.shared.hydrate(serverID: session.serverID, userID: session.userID)
                PersonalRatingStore.shared.hydrate(serverID: session.serverID, userID: session.userID)
                AutoSubtitleQueue.shared.setActiveAccount(serverID: session.serverID, userID: session.userID)
                syncAutomationCoordinators()
            }
            scheduleBackgroundWarming()
            scheduleLibraryIndexSync(force: forceIndexSync || catalogChanged)
            scheduleAutoEnrichment()
            scheduleExternalRatingsScan()
            scheduleAutoSubtitleQueue()
            return contentChanged
        } catch {
            guard self.generation == generation, !Task.isCancelled else { return false }
            if case JellyfinError.response(401) = error {
                connected = false
                connection = nil
                credentialNotice = "登录状态已失效（HTTP 401），请重新登录。"
            }
            if !silent {
                alert = "无法刷新媒体库。\(error.localizedDescription)"
            }
            return false
        }
    }

    func refreshCacheMetadata() async {
        if cachedAt == nil, let session {
            cachedAt = await catalogCache.cachedDate(serverID: session.serverID, userID: session.userID)
        }
        async let artBytes = artworkCache.diskUsageBytes()
        async let catalogBytes = catalogCache.diskUsageBytes()
        async let metaBytes = metadataCache.diskUsageBytes()
        async let indexBytes = searchIndex.diskUsageBytes()
        async let subtitleBytes = SubtitleCache.shared.diskUsageBytes()
        async let extractedSubtitleBytes = ExtractedSubtitleCache.shared.diskUsageBytes()
        async let enrichmentBytes = MetadataEnrichmentCache.shared.diskUsageBytes()
        async let aiTranslationBytes = AITranslationCache.shared.totalBytes()
        let aiBytes = await aiTranslationBytes
        aiTranslationCacheBytes = aiBytes
        cacheSizeBytes = await (artBytes + catalogBytes + metaBytes + indexBytes + subtitleBytes + extractedSubtitleBytes + enrichmentBytes) + aiBytes
    }

    func clearCaches() async {
        cancelBackgroundWarming()
        cancelLibraryIndexSync()
        await EnrichmentCoordinator.shared.clearCacheForActiveAccount()
        await ExternalRatingsCoordinator.shared.clearCacheForActiveAccount()
        AutoSubtitleQueue.shared.cancelAll()
        await artworkCache.clearSync()
        await catalogCache.clearAll()
        await metadataCache.clearAll()
        await searchIndex.clearAll()
        await SubtitleCache.shared.clear()
        await ExtractedSubtitleCache.shared.clear()
        await AITranslationCache.shared.clearAll()
        aiTranslationCacheBytes = 0
        indexedLibraryRecords = []
        libraryIndexUpdatedAt = nil
        cachedAt = nil
        cacheSizeBytes = 0
        if !connected && showingOfflineCache {
            showingOfflineCache = false
            libraries = []
            shelves = []
            continueWatching = []
            collections = []
        }
    }

    func setBackgroundWarmingPaused(_ paused: Bool) {
        warmingPause.setPaused(paused)
    }

    // MARK: - Metadata Cache Accessors (Account-Isolated)

    func cachedDetail(itemID: String) async -> MetadataCache.ItemDetailEntry? {
        guard !demo, let session else { return nil }
        return await metadataCache.loadDetail(itemID: itemID, serverID: session.serverID, userID: session.userID)
    }

    func saveCachedDetail(_ entry: MetadataCache.ItemDetailEntry, itemID: String) async {
        guard !demo, let session else { return }
        await metadataCache.saveDetail(entry, itemID: itemID, serverID: session.serverID, userID: session.userID)
    }

    func cachedEpisodes(seriesID: String, seasonID: String) async -> MetadataCache.SeasonEpisodesEntry? {
        guard !demo, let session else { return nil }
        return await metadataCache.loadEpisodes(seriesID: seriesID, seasonID: seasonID, serverID: session.serverID, userID: session.userID)
    }

    func saveCachedEpisodes(_ episodes: [JellyfinItem], seriesID: String, seasonID: String) async {
        guard !demo, let session else { return }
        let entry = MetadataCache.SeasonEpisodesEntry(episodes: episodes, cachedAt: Date())
        await metadataCache.saveEpisodes(entry, seriesID: seriesID, seasonID: seasonID, serverID: session.serverID, userID: session.userID)
    }

    func cachedPerson(personID: String) async -> MetadataCache.PersonEntry? {
        guard !demo, let session else { return nil }
        return await metadataCache.loadPerson(personID: personID, serverID: session.serverID, userID: session.userID)
    }

    func saveCachedPerson(bio: String?, items: [JellyfinItem], personID: String) async {
        guard !demo, let session else { return }
        let entry = MetadataCache.PersonEntry(bio: bio, items: items, cachedAt: Date())
        await metadataCache.savePerson(entry, personID: personID, serverID: session.serverID, userID: session.userID)
    }

    func cachedCatalog(key: String) async -> MetadataCache.CatalogPageEntry? {
        guard !demo, let session else { return nil }
        return await metadataCache.loadCatalog(key: key, serverID: session.serverID, userID: session.userID)
    }

    func saveCachedCatalog(items: [JellyfinItem], total: Int, key: String) async {
        guard !demo, let session else { return }
        let entry = MetadataCache.CatalogPageEntry(items: items, total: total, cachedAt: Date())
        await metadataCache.saveCatalog(entry, key: key, serverID: session.serverID, userID: session.userID)
    }

    func prefetchDetailArtwork(item: JellyfinItem, similar: [JellyfinItem]) {
        guard !demo, backgroundCacheEnabled, let client else { return }
        detailPrefetchTask?.cancel()
        let cache = artworkCache
        var urls: [URL] = []
        if let people = item.people {
            for person in people.prefix(16) {
                if let tag = person.primaryImageTag, !tag.isEmpty {
                    urls.append(client.imageURL(item: person.id, type: "Primary", tag: tag, width: 200))
                }
            }
        }
        for rec in similar.prefix(12) {
            if let tag = rec.imageTags?["Primary"] {
                urls.append(client.imageURL(item: rec.id, type: "Primary", tag: tag, width: 360))
            }
        }
        guard !urls.isEmpty else { return }
        detailPrefetchTask = Task.detached(priority: .utility) {
            for url in urls {
                guard !Task.isCancelled else { return }
                await cache.prefetch(url: url, client: client)
            }
        }
    }

    // Background warming & library index sync live in VesperStore+Index.swift.

    func setDemo(_ enabled: Bool) {
        generation = UUID()
        cancelBackgroundWarming()
        cancelLibraryIndexSync()
        loading = false
        demo = enabled
        indexedLibraryRecords = []
        libraryIndexUpdatedAt = nil
        loadBrowsingPreferences()
        libraries = []
        shelves = []
        continueWatching = []
        collections = []
        indexedLibraryRecords = []
        libraryIndexUpdatedAt = nil
        showingOfflineCache = false
        cachedAt = nil
        if enabled {
            connected = false
            libraries = VesperDemo.libraries
            shelves = [Shelf(title: "最近添加", libraryID: "demo-library", items: VesperDemo.items)]
            continueWatching = VesperDemo.items.filter { $0.position > 0 }
        }
    }

    func mark(_ item: JellyfinItem, favorite: Bool? = nil, watched: Bool? = nil) async -> JellyfinItem? {
        var changed = item
        if demo {
            changed.userData = .init(playbackPositionTicks: item.userData?.playbackPositionTicks,
                                     playedPercentage: item.userData?.playedPercentage, played: watched ?? item.userData?.played,
                                     isFavorite: favorite ?? item.userData?.isFavorite)
        } else {
            guard let client else { return nil }
            do {
                try await client.mark(item.id, favorite: favorite, watched: watched)
                changed = try await client.item(id: item.id)
            } catch {
                alert = error.localizedDescription
                return nil
            }
        }
        shelves = shelves.map { shelf in
            Shelf(title: shelf.title, libraryID: shelf.libraryID, items: shelf.items.map { $0.id == item.id ? changed : $0 })
        }
        continueWatching = continueWatching.map { $0.id == item.id ? changed : $0 }
        collections = collections.map { $0.id == item.id ? changed : $0 }
        updateIndexedItem(changed)
        if !demo, let session {
            let meta = metadataCache
            let updated = changed
            Task {
                if let existing = await meta.loadDetail(itemID: updated.id, serverID: session.serverID, userID: session.userID) {
                    await meta.saveDetail(
                        MetadataCache.ItemDetailEntry(
                            item: updated,
                            similar: existing.similar,
                            seasons: existing.seasons,
                            nextUp: existing.nextUp,
                            cachedAt: Date()
                        ),
                        itemID: updated.id,
                        serverID: session.serverID,
                        userID: session.userID
                    )
                }
            }
        }
        return changed
    }

    func hideFromContinueWatching(_ item: JellyfinItem) {
        let key = item.seriesId ?? item.id
        hiddenContinueWatchingIDs.insert(key)
        persistBrowsingPreference(Array(hiddenContinueWatchingIDs), name: "hiddenContinueWatchingIDs")
        continueWatching.removeAll { ($0.seriesId ?? $0.id) == key }
        if let client, !demo {
            let itemID = item.id
            Task { await client.hideFromResume(item: itemID, hide: true) }
        }
    }

    func unhideFromContinueWatching(_ item: JellyfinItem) {
        let key = item.seriesId ?? item.id
        guard hiddenContinueWatchingIDs.contains(key) else { return }
        hiddenContinueWatchingIDs.remove(key)
        persistBrowsingPreference(Array(hiddenContinueWatchingIDs), name: "hiddenContinueWatchingIDs")
        if let client, !demo {
            let itemID = item.id
            Task { await client.hideFromResume(item: itemID, hide: false) }
        }
    }

    func restoreHiddenContinueWatching() async {
        hiddenContinueWatchingIDs.removeAll()
        persistBrowsingPreference([], name: "hiddenContinueWatchingIDs")
        if connected {
            await reload()
        }
    }

    func recordSearchHistory(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var updated = searchHistory.filter { $0.caseInsensitiveCompare(trimmed) != .orderedSame }
        updated.insert(trimmed, at: 0)
        searchHistory = Array(updated.prefix(10))
        persistBrowsingPreference(searchHistory, name: "searchHistory")
    }

    func removeSearchHistory(_ entry: String) {
        searchHistory.removeAll { $0 == entry }
        persistBrowsingPreference(searchHistory, name: "searchHistory")
    }

    func clearSearchHistory() {
        searchHistory.removeAll()
        persistBrowsingPreference([], name: "searchHistory")
    }

}

import CryptoKit
import Foundation
import Security
import SwiftUI

@MainActor
final class VesperStore: ObservableObject {
    @Published private(set) var session: ServerSession?
    @Published private(set) var connected = false
    @Published private(set) var libraries: [JellyfinItem] = []
    @Published private(set) var shelves: [Shelf] = []
    @Published private(set) var continueWatching: [JellyfinItem] = []
    @Published private(set) var collections: [JellyfinItem] = []
    @Published private(set) var hiddenContinueWatchingIDs: Set<String> = []
    @Published private(set) var searchHistory: [String] = []
    @Published private(set) var showingOfflineCache = false
    @Published private(set) var cachedAt: Date?
    @Published private(set) var cacheSizeBytes = 0
    @Published private(set) var warmingCache = false
    @Published private(set) var loading = false
    @Published private(set) var restoring = false
    @Published private(set) var restoreAttempted = false
    @Published private(set) var demo = false
    @Published var alert: String?
    @Published private(set) var credentialNotice: String?
    @Published var policy: PlaybackPolicy {
        didSet { defaults.set(policy.rawValue, forKey: "playbackPolicy") }
    }
    @Published var useVibrancy: Bool {
        didSet { defaults.set(useVibrancy, forKey: "useVibrancy") }
    }
    @Published var backgroundCacheEnabled: Bool {
        didSet {
            defaults.set(backgroundCacheEnabled, forKey: "backgroundCacheEnabled")
            if backgroundCacheEnabled {
                scheduleBackgroundWarming()
            } else {
                cancelBackgroundWarming()
            }
        }
    }

    struct Shelf: Identifiable, Codable, Equatable, Sendable {
        let title: String
        let libraryID: String
        let items: [JellyfinItem]
        var id: String { libraryID }
    }

    private let defaults: UserDefaults
    private let catalogCache: OfflineCatalogCache
    private let metadataCache: MetadataCache
    private let artworkCache: ArtworkCache
    private let device: String
    private var connection: JellyfinClient?
    private let keychainService = "local.privatecinema.macos.jellyfin"
    private var generation = UUID()
    private var backgroundWarmTask: Task<Void, Never>?
    private var detailPrefetchTask: Task<Void, Never>?
    private let warmingPause = WarmingPauseFlag()

    init(defaults: UserDefaults = .standard, catalogCache: OfflineCatalogCache = .shared,
         artworkCache: ArtworkCache = .shared, metadataCache: MetadataCache = .shared) {
        self.defaults = defaults
        self.catalogCache = catalogCache
        self.metadataCache = metadataCache
        self.artworkCache = artworkCache
        let device = defaults.string(forKey: "deviceID") ?? UUID().uuidString
        self.device = device
        defaults.set(device, forKey: "deviceID")
        policy = PlaybackPolicy(rawValue: defaults.string(forKey: "playbackPolicy") ?? "") ?? .direct
        useVibrancy = defaults.bool(forKey: "useVibrancy")
        backgroundCacheEnabled = defaults.object(forKey: "backgroundCacheEnabled") as? Bool ?? true
        // Legacy global records have no reliable account owner. Do not assign them
        // to whichever account happens to be signed in during an upgrade.
        defaults.removeObject(forKey: "hiddenContinueWatchingIDs")
        defaults.removeObject(forKey: "searchHistory")
        if let data = defaults.data(forKey: "serverSession") {
            session = try? JSONDecoder().decode(ServerSession.self, from: data)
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
    private func loadOfflineSnapshotIfAvailable(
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

    private func verifyAlternate(_ value: String, serverID: String) async throws -> URL? {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let client = try publicClient(address: value)
        guard try await client.serverInfo().id == serverID else { throw JellyfinError.wrongServer }
        return client.address
    }

    private func establish(_ client: JellyfinClient, alternate: URL?, info: ServerInfo,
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
        loading = false
        session = newSession
        demo = false
        loadBrowsingPreferences()
        libraries = []
        shelves = []
        continueWatching = []
        collections = []
        showingOfflineCache = false
        cachedAt = nil
        connection = JellyfinClient(address: client.address, token: result.accessToken, deviceID: device, userID: result.user.id)
        connected = true
        restoreAttempted = true
        await reload()
    }

    func signOut() {
        generation = UUID()
        cancelBackgroundWarming()
        if let session {
            defaults.removeObject(forKey: browsingKey("searchHistory", for: session))
            defaults.removeObject(forKey: browsingKey("hiddenContinueWatchingIDs", for: session))
            deleteCredential(for: session)
            let cache = catalogCache
            let meta = metadataCache
            let serverID = session.serverID
            let userID = session.userID
            Task.detached(priority: .utility) {
                await cache.clear(serverID: serverID, userID: userID)
                await meta.clear(serverID: serverID, userID: userID)
            }
        }
        defaults.removeObject(forKey: "serverSession")
        artworkCache.clear()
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
        showingOfflineCache = false
        cachedAt = nil
        cacheSizeBytes = 0
    }

    func reload() async {
        guard !loading, let client else { return }
        let generation = generation
        loading = true
        defer { if self.generation == generation { loading = false } }
        do {
            let libraries = try await client.libraries()
            guard self.generation == generation else { return }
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
            guard self.generation == generation else { return }
            let deduplicatedResume = combined.filter { seen.insert($0.seriesId ?? $0.id).inserted }
            continueWatching = deduplicatedResume.filter { !hiddenContinueWatchingIDs.contains($0.seriesId ?? $0.id) }
            self.shelves = shelves
            collections = boxSets ?? []
            showingOfflineCache = false
            let now = Date()
            cachedAt = now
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
            scheduleBackgroundWarming()
        } catch {
            guard self.generation == generation, !Task.isCancelled else { return }
            if case JellyfinError.response(401) = error {
                connected = false
                connection = nil
                credentialNotice = "登录状态已失效（HTTP 401），请重新登录。"
            }
            alert = "无法刷新媒体库。\(error.localizedDescription)"
        }
    }

    func refreshCacheMetadata() async {
        if cachedAt == nil, let session {
            cachedAt = await catalogCache.cachedDate(serverID: session.serverID, userID: session.userID)
        }
        async let artBytes = artworkCache.diskUsageBytes()
        async let catalogBytes = catalogCache.diskUsageBytes()
        async let metaBytes = metadataCache.diskUsageBytes()
        cacheSizeBytes = await (artBytes + catalogBytes + metaBytes)
    }

    func clearCaches() async {
        cancelBackgroundWarming()
        await artworkCache.clearSync()
        await catalogCache.clearAll()
        await metadataCache.clearAll()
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

    // MARK: - Polite Background Pre-Caching

    private func cancelBackgroundWarming() {
        backgroundWarmTask?.cancel()
        backgroundWarmTask = nil
        detailPrefetchTask?.cancel()
        detailPrefetchTask = nil
        warmingCache = false
    }

    private func scheduleBackgroundWarming() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        guard backgroundCacheEnabled, connected, !demo, let client, let session else { return }

        backgroundWarmTask?.cancel()
        let currentGeneration = generation
        let homeResume = Array(continueWatching.prefix(8))
        let homeShelves = shelves
        let currentLibraries = libraries
        let meta = metadataCache
        let art = artworkCache

        let pauseFlag = warmingPause
        warmingCache = true
        backgroundWarmTask = Task.detached(priority: .background) { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    guard let self, self.generation == currentGeneration else { return }
                    self.warmingCache = false
                    await self.refreshCacheMetadata()
                }
            }

            // Brief settle delay after initial home load so foreground rendering stays silky smooth.
            try? await Task.sleep(for: .seconds(1))

            @Sendable func waitUntilUnpaused() async -> Bool {
                while !Task.isCancelled {
                    if !pauseFlag.isPaused { return true }
                    try? await Task.sleep(for: .seconds(1))
                }
                return false
            }

            // Phase 1: Prefetch home stage backdrops & shelf posters to disk.
            var homeArtworkURLs: [URL] = []
            for item in homeResume {
                if let tag = item.backdropImageTags?.first {
                    homeArtworkURLs.append(client.imageURL(item: item.id, type: "Backdrop", tag: tag, width: 1400))
                } else if let tag = item.imageTags?["Primary"] {
                    homeArtworkURLs.append(client.imageURL(item: item.id, type: "Primary", tag: tag, width: 1400))
                }
            }
            for shelf in homeShelves {
                for item in shelf.items.prefix(16) {
                    if let tag = item.imageTags?["Primary"] {
                        homeArtworkURLs.append(client.imageURL(item: item.id, type: "Primary", tag: tag, width: 360))
                    }
                }
            }
            for url in homeArtworkURLs {
                guard await waitUntilUnpaused() else { return }
                await art.prefetch(url: url, client: client)
                try? await Task.sleep(for: .milliseconds(40))
            }

            // Phase 2: Warm first page of each library (default DateCreated desc) & their posters.
            for library in currentLibraries.prefix(6) {
                guard await waitUntilUnpaused() else { return }
                let catalogKey = "library:\(library.id):\(CatalogSort.defaultKey)"
                let existing = await meta.loadCatalog(key: catalogKey, serverID: session.serverID, userID: session.userID)
                let items: [JellyfinItem]
                if let existing, MetadataCache.isFresh(existing.cachedAt, ttl: MetadataCache.catalogTTL) {
                    items = existing.items
                } else if let page = try? await client.items(
                    parent: library.id,
                    sort: CatalogSort.defaultKey,
                    order: CatalogSort.sortOrder(for: CatalogSort.defaultKey),
                    start: 0,
                    limit: 60
                ) {
                    let total = page.items.isEmpty ? 0 : (page.totalRecordCount ?? page.items.count)
                    await meta.saveCatalog(
                        MetadataCache.CatalogPageEntry(items: page.items, total: total, cachedAt: Date()),
                        key: catalogKey,
                        serverID: session.serverID,
                        userID: session.userID
                    )
                    items = page.items
                } else {
                    continue
                }

                for item in items.prefix(24) {
                    guard await waitUntilUnpaused() else { return }
                    if let tag = item.imageTags?["Primary"] {
                        let url = client.imageURL(item: item.id, type: "Primary", tag: tag, width: 360)
                        await art.prefetch(url: url, client: client)
                        try? await Task.sleep(for: .milliseconds(45))
                    }
                }
            }

            // Phase 3: Warm item details (overview, cast, similar, seasons/episodes) & cast avatars
            // for Continue Watching + top recent items across shelves.
            var seenTargets: Set<String> = []
            var detailTargets: [JellyfinItem] = []
            for item in homeResume + homeShelves.flatMap({ $0.items.prefix(8) }) {
                let targetID = (item.type == "Episode" ? item.seriesId : nil) ?? item.id
                if seenTargets.insert(targetID).inserted {
                    detailTargets.append(item)
                }
                if detailTargets.count >= 24 { break }
            }

            for candidate in detailTargets {
                guard await waitUntilUnpaused() else { return }
                let targetID = (candidate.type == "Episode" ? candidate.seriesId : nil) ?? candidate.id
                let existing = await meta.loadDetail(itemID: targetID, serverID: session.serverID, userID: session.userID)
                let resolvedDetail: JellyfinItem
                if let existing, MetadataCache.isFresh(existing.cachedAt, ttl: MetadataCache.detailTTL) {
                    resolvedDetail = existing.item
                } else {
                    do {
                        async let itemTask = client.item(id: targetID)
                        async let similarTask = try? client.similar(item: targetID)
                        let (fresh, similarItems) = (try await itemTask, await similarTask ?? [])
                        var seasons: [JellyfinItem] = []
                        var nextUp: JellyfinItem?
                        if fresh.isSeries {
                            async let seasonsTask = try? client.seasons(series: fresh.id)
                            async let nextUpTask = try? client.nextUp(series: fresh.id).first
                            seasons = await seasonsTask ?? []
                            nextUp = await nextUpTask
                            if let preferredSeason = DetailPage.preferredSeasonID(seasons: seasons, nextUp: nextUp),
                               let episodes = try? await client.episodes(series: fresh.id, season: preferredSeason) {
                                await meta.saveEpisodes(
                                    MetadataCache.SeasonEpisodesEntry(episodes: episodes, cachedAt: Date()),
                                    seriesID: fresh.id,
                                    seasonID: preferredSeason,
                                    serverID: session.serverID,
                                    userID: session.userID
                                )
                            }
                        }
                        await meta.saveDetail(
                            MetadataCache.ItemDetailEntry(
                                item: fresh,
                                similar: similarItems,
                                seasons: seasons,
                                nextUp: nextUp,
                                cachedAt: Date()
                            ),
                            itemID: targetID,
                            serverID: session.serverID,
                            userID: session.userID
                        )
                        resolvedDetail = fresh
                    } catch {
                        continue
                    }
                }

                // Prefetch hero backdrop, logo, and top cast portraits to disk.
                if let backdrop = resolvedDetail.backdropImageTags?.first {
                    let url = client.imageURL(item: resolvedDetail.id, type: "Backdrop", tag: backdrop, width: 1400)
                    await art.prefetch(url: url, client: client)
                }
                if let logoTag = resolvedDetail.imageTags?["Logo"] {
                    let url = client.imageURL(item: resolvedDetail.id, type: "Logo", tag: logoTag, width: 640)
                    await art.prefetch(url: url, client: client)
                }
                for person in (resolvedDetail.people ?? []).prefix(10) {
                    guard await waitUntilUnpaused() else { return }
                    if let tag = person.primaryImageTag, !tag.isEmpty {
                        let url = client.imageURL(item: person.id, type: "Primary", tag: tag, width: 200)
                        await art.prefetch(url: url, client: client)
                    }
                }
                try? await Task.sleep(for: .milliseconds(160))
            }
        }
    }

    func setDemo(_ enabled: Bool) {
        generation = UUID()
        cancelBackgroundWarming()
        loading = false
        demo = enabled
        loadBrowsingPreferences()
        libraries = []
        shelves = []
        continueWatching = []
        collections = []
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

    private func browsingKey(_ name: String, for session: ServerSession) -> String {
        // A length prefix prevents collisions between server/user pairs containing
        // separators. Hashing keeps identifiers out of UserDefaults key names.
        let identity = "\(session.serverID.utf8.count):\(session.serverID)\(session.userID)"
        let digest = SHA256.hash(data: Data(identity.utf8))
            .map { String(format: "%02x", $0) }.joined()
        return "browsing.v1.\(digest).\(name)"
    }

    private func loadBrowsingPreferences() {
        guard let session, !demo else {
            searchHistory = []
            hiddenContinueWatchingIDs = []
            return
        }
        searchHistory = defaults.stringArray(forKey: browsingKey("searchHistory", for: session)) ?? []
        hiddenContinueWatchingIDs = Set(defaults.stringArray(forKey: browsingKey("hiddenContinueWatchingIDs", for: session)) ?? [])
    }

    private func persistBrowsingPreference(_ values: [String], name: String) {
        // Guest and preview activity lasts only for the current in-memory scope.
        guard let session, !demo else { return }
        let key = browsingKey(name, for: session)
        if values.isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(values, forKey: key)
        }
    }

    func localSearch(_ query: String, limit: Int = 15) -> [JellyfinItem] {
        var seen: Set<String> = []
        let pool = (continueWatching + shelves.flatMap(\.items) + collections)
            .filter { seen.insert($0.id).inserted }
        return LocalSearch.filter(pool, query: query, limit: limit)
    }

    private func account(_ session: ServerSession) -> String { "\(session.serverID)/\(session.userID)" }

    private nonisolated static func keychainQuery(service: String, account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    private func credential(for session: ServerSession) async -> String? {
        let service = keychainService
        let account = account(session)
        return await Task.detached(priority: .userInitiated) {
            var query = Self.keychainQuery(service: service, account: account)
            query[kSecReturnData as String] = true
            var result: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
                  let data = result as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        }.value
    }

    private func saveCredential(_ token: String, for session: ServerSession) async -> OSStatus {
        let service = keychainService
        let account = account(session)
        return await Task.detached(priority: .userInitiated) {
            let query = Self.keychainQuery(service: service, account: account)
            let payload = [kSecValueData as String: Data(token.utf8)]
            var status = SecItemUpdate(query as CFDictionary, payload as CFDictionary)
            if status == errSecItemNotFound {
                let item = query.merging(payload) { _, value in value }
                status = SecItemAdd(item as CFDictionary, nil)
                if status == errSecDuplicateItem {
                    status = SecItemUpdate(query as CFDictionary, payload as CFDictionary)
                }
            }
            return status
        }.value
    }

    private func deleteCredential(for session: ServerSession) {
        let service = keychainService
        let account = account(session)
        Task.detached(priority: .utility) {
            let query = Self.keychainQuery(service: service, account: account)
            SecItemDelete(query as CFDictionary)
        }
    }
}

private final class WarmingPauseFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var paused = false

    func setPaused(_ value: Bool) {
        lock.lock()
        paused = value
        lock.unlock()
    }

    var isPaused: Bool {
        lock.lock()
        defer { lock.unlock() }
        return paused
    }
}

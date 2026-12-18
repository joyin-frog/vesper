import Foundation

extension VesperStore {
    var indexedLibraryItems: [JellyfinItem] {
        if demo {
            return VesperDemo.items
        }
        if !indexedLibraryRecords.isEmpty {
            return indexedLibraryRecords.map(\.item)
        }
        var seen: Set<String> = []
        return (continueWatching + shelves.flatMap(\.items))
            .filter { ($0.type == "Movie" || $0.type == "Series") && seen.insert($0.id).inserted }
    }

    var availableGenresFromIndex: [String] {
        var counts: [String: Int] = [:]
        for item in indexedLibraryItems {
            for genre in item.genres ?? [] where !genre.isEmpty {
                counts[genre, default: 0] += 1
            }
        }
        return counts.keys.sorted { lhs, rhs in
            let lCount = counts[lhs] ?? 0
            let rCount = counts[rhs] ?? 0
            if lCount != rCount { return lCount > rCount }
            return lhs.localizedCompare(rhs) == .orderedAscending
        }
    }

    func hydrateSearchIndexIfAvailable(for session: ServerSession, generation: UUID) async {
        let snapshot = await searchIndex.load(serverID: session.serverID, userID: session.userID)
        guard self.generation == generation, !demo else { return }
        if let snapshot {
            indexedLibraryRecords = snapshot.records
            libraryIndexUpdatedAt = snapshot.updatedAt
        }
    }

    func cancelLibraryIndexSync() {
        libraryIndexTask?.cancel()
        libraryIndexTask = nil
        indexingLibrary = false
    }

    func scheduleLibraryIndexSync(force: Bool = false) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        guard connected, !demo, let client, let session else { return }

        if !force, let updatedAt = libraryIndexUpdatedAt,
           !indexedLibraryRecords.isEmpty,
           MetadataCache.isFresh(updatedAt, ttl: LibrarySearchIndex.freshTTL) {
            return
        }

        libraryIndexTask?.cancel()
        let currentGeneration = generation
        let indexStore = searchIndex
        let pauseFlag = warmingPause
        indexingLibrary = true

        libraryIndexTask = Task.detached(priority: .utility) { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    guard let self, self.generation == currentGeneration else { return }
                    self.indexingLibrary = false
                }
            }

            if !force {
                try? await Task.sleep(for: .milliseconds(650))
            }
            guard !Task.isCancelled else { return }

            do {
                let items = try await LibrarySearchIndex.syncAllItems(client: client, pauseFlag: pauseFlag)
                guard !Task.isCancelled else { return }
                let snapshot = await indexStore.save(
                    items: items,
                    serverID: session.serverID,
                    userID: session.userID
                )
                await MainActor.run { [weak self] in
                    guard let self, self.generation == currentGeneration, !self.demo else { return }
                    self.indexedLibraryRecords = snapshot.records
                    self.libraryIndexUpdatedAt = snapshot.updatedAt
                    self.scheduleAutoEnrichment()
                    self.scheduleExternalRatingsScan()
                    self.scheduleAutoSubtitleQueue()
                }
                await self?.refreshCacheMetadata()
            } catch {
                if !Task.isCancelled {
                    DiagnosticLog.log(.warning, .network, "Full-library search index sync skipped: \(error.localizedDescription)")
                }
            }
        }
    }

    func updateIndexedItem(_ updated: JellyfinItem) {
        if let idx = indexedLibraryRecords.firstIndex(where: { $0.item.id == updated.id }) {
            indexedLibraryRecords[idx] = LocalSearch.PrecomputedRecord(item: updated)
        }
        guard !demo, let session else { return }
        let indexStore = searchIndex
        Task.detached(priority: .utility) {
            _ = await indexStore.updateItem(updated, serverID: session.serverID, userID: session.userID)
        }
    }

    // MARK: - Polite Background Pre-Caching

    func cancelBackgroundWarming() {
        backgroundWarmTask?.cancel()
        backgroundWarmTask = nil
        detailPrefetchTask?.cancel()
        detailPrefetchTask = nil
        warmingCache = false
    }

    func scheduleBackgroundWarming() {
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
                            if let preferredSeason = DetailLogic.preferredSeasonID(seasons: seasons, nextUp: nextUp),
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

    // MARK: - v1.1 TMDB Auto-Enrichment & Dual-Source Auto-Subtitles

    func scheduleAutoEnrichment(forceRetryNotFound: Bool = false) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        guard tmdbAutoEnrichmentEnabled, connected, !demo else { return }
        syncAutomationCoordinators()
        EnrichmentCoordinator.shared.startBackgroundScan(
            items: indexedLibraryItems,
            pauseFlag: warmingPause,
            forceRetryNotFound: forceRetryNotFound
        )
    }

    func scheduleExternalRatingsScan(forceRetryNotFound: Bool = false) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        guard externalRatingsEnabled, connected, !demo else { return }
        syncAutomationCoordinators()
        let candidates = shelves.flatMap(\.items) + indexedLibraryItems
        ExternalRatingsCoordinator.shared.startBackgroundScan(
            items: candidates,
            pauseFlag: warmingPause,
            forceRetryNotFound: forceRetryNotFound
        )
    }

    func scheduleAutoSubtitleQueue(forceResetNegative: Bool = false) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        guard autoDownloadSubtitlesEnabled, connected, !demo, let client else { return }
        syncAutomationCoordinators()
        AutoSubtitleQueue.shared.startBackgroundQueue(
            continueWatching: continueWatching,
            recent: shelves.flatMap(\.items),
            library: indexedLibraryItems,
            client: client,
            pauseFlag: warmingPause,
            forceResetNegative: forceResetNegative
        )
    }
}

import AppKit
import Foundation
import XCTest
@testable import Vesper

final class CatalogV2Tests: XCTestCase {

    // MARK: - OfflineCatalogCache

    func testOfflineCatalogCacheSaveAndLoadRoundTrip() async {
        let tempDir = makeTempDirectory(label: "roundtrip")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let savedAt = Date(timeIntervalSince1970: 1_760_000_123)
        let library = JellyfinItem(id: "lib-movies", name: "电影", type: "CollectionFolder", collectionType: "movies")
        let resumeItem = JellyfinItem(
            id: "movie-1",
            name: "沙丘 2",
            type: "Movie",
            productionYear: 2024,
            runTimeTicks: 96_000_000_000,
            userData: .init(playbackPositionTicks: 40_000_000_000, played: false, isFavorite: true),
            officialRating: "PG-13"
        )
        let collection = JellyfinItem(id: "box-scifi", name: "科幻典藏", type: "BoxSet")
        let snapshot = OfflineCatalogCache.Snapshot(
            libraries: [library],
            continueWatching: [resumeItem],
            shelves: [VesperStore.Shelf(title: "最近添加 · 电影", libraryID: "lib-movies", items: [resumeItem])],
            collections: [collection],
            cachedAt: savedAt
        )

        let writer = OfflineCatalogCache(directory: tempDir)
        await writer.save(snapshot, serverID: "server-1", userID: "user-a")

        let reader = OfflineCatalogCache(directory: tempDir)
        let loaded = await reader.load(serverID: "server-1", userID: "user-a")
        XCTAssertEqual(loaded, snapshot)
        let loadedDate = await reader.cachedDate(serverID: "server-1", userID: "user-a")
        XCTAssertEqual(loadedDate, savedAt)
    }

    func testOfflineCatalogCacheIsolatesAccounts() async {
        let tempDir = makeTempDirectory(label: "isolation")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cache = OfflineCatalogCache(directory: tempDir)
        let snapshotA = OfflineCatalogCache.Snapshot(
            libraries: [JellyfinItem(id: "lib-a", name: "Account A Movies")],
            continueWatching: [],
            shelves: [],
            collections: [JellyfinItem(id: "col-a", name: "A BoxSet", type: "BoxSet")],
            cachedAt: Date(timeIntervalSince1970: 1_760_000_001)
        )
        let snapshotB = OfflineCatalogCache.Snapshot(
            libraries: [JellyfinItem(id: "lib-b", name: "Account B Shows")],
            continueWatching: [],
            shelves: [],
            collections: [],
            cachedAt: Date(timeIntervalSince1970: 1_760_000_002)
        )

        await cache.save(snapshotA, serverID: "server-alpha", userID: "user-alice")

        // Different server or different user must not see Account A's cache
        let differentServer = await cache.load(serverID: "server-beta", userID: "user-alice")
        XCTAssertNil(differentServer)
        let differentUser = await cache.load(serverID: "server-alpha", userID: "user-bob")
        XCTAssertNil(differentUser)

        // Saving Account B does not overwrite Account A
        await cache.save(snapshotB, serverID: "server-alpha", userID: "user-bob")
        let loadedA = await cache.load(serverID: "server-alpha", userID: "user-alice")
        let loadedB = await cache.load(serverID: "server-alpha", userID: "user-bob")
        XCTAssertEqual(loadedA, snapshotA)
        XCTAssertEqual(loadedB, snapshotB)
    }

    func testOfflineCatalogCacheClearAndClearAll() async {
        let tempDir = makeTempDirectory(label: "clear")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cache = OfflineCatalogCache(directory: tempDir)
        let snapA = OfflineCatalogCache.Snapshot(
            libraries: [JellyfinItem(id: "lib-a", name: "A")],
            continueWatching: [],
            shelves: [],
            collections: [],
            cachedAt: Date(timeIntervalSince1970: 1_760_000_100)
        )
        let snapB = OfflineCatalogCache.Snapshot(
            libraries: [JellyfinItem(id: "lib-b", name: "B")],
            continueWatching: [],
            shelves: [],
            collections: [],
            cachedAt: Date(timeIntervalSince1970: 1_760_000_200)
        )

        await cache.save(snapA, serverID: "server-1", userID: "user-a")
        await cache.save(snapB, serverID: "server-1", userID: "user-b")

        // Clearing only user-a leaves user-b intact
        await cache.clear(serverID: "server-1", userID: "user-a")
        let afterSingleClearA = await cache.load(serverID: "server-1", userID: "user-a")
        let afterSingleClearB = await cache.load(serverID: "server-1", userID: "user-b")
        XCTAssertNil(afterSingleClearA)
        XCTAssertEqual(afterSingleClearB, snapB)

        // clearAll removes everything
        await cache.clearAll()
        let afterClearAllB = await cache.load(serverID: "server-1", userID: "user-b")
        XCTAssertNil(afterClearAllB)
    }

    // MARK: - JellyfinItem PascalCase Decoding

    func testJellyfinItemDecodesPeopleTaglinesAndOfficialRating() throws {
        let json = """
        {
          "Id": "item-dune-2",
          "Name": "沙丘 2",
          "OriginalTitle": "Dune: Part Two",
          "Type": "Movie",
          "Overview": "保罗·厄崔迪与弗雷曼人携手踏上复仇征途。",
          "ProductionYear": 2024,
          "RunTimeTicks": 99600000000,
          "CommunityRating": 8.6,
          "OfficialRating": "PG-13",
          "Genres": ["科幻", "冒险"],
          "Taglines": ["Long live the fighters.", "万岁，战士们。"],
          "People": [
            {
              "Id": "person-1",
              "Name": "Timothée Chalamet",
              "Role": "Paul Atreides",
              "Type": "Actor",
              "PrimaryImageTag": "tag-timothee"
            },
            {
              "Id": "person-2",
              "Name": "Denis Villeneuve",
              "Type": "Director"
            }
          ],
          "UserData": {
            "PlaybackPositionTicks": 12000000000,
            "Played": false,
            "IsFavorite": true
          }
        }
        """

        let item = try JellyfinClient.makeDecoder().decode(JellyfinItem.self, from: Data(json.utf8))
        XCTAssertEqual(item.id, "item-dune-2")
        XCTAssertEqual(item.name, "沙丘 2")
        XCTAssertEqual(item.originalTitle, "Dune: Part Two")
        XCTAssertEqual(item.officialRating, "PG-13")
        XCTAssertEqual(item.taglines, ["Long live the fighters.", "万岁，战士们。"])
        XCTAssertEqual(item.people?.count, 2)

        let lead = try XCTUnwrap(item.people?.first)
        XCTAssertEqual(lead.id, "person-1")
        XCTAssertEqual(lead.name, "Timothée Chalamet")
        XCTAssertEqual(lead.role, "Paul Atreides")
        XCTAssertEqual(lead.type, "Actor")
        XCTAssertEqual(lead.primaryImageTag, "tag-timothee")

        let director = try XCTUnwrap(item.people?.last)
        XCTAssertEqual(director.id, "person-2")
        XCTAssertEqual(director.name, "Denis Villeneuve")
        XCTAssertNil(director.role)
        XCTAssertEqual(director.type, "Director")
        XCTAssertNil(director.primaryImageTag)
        XCTAssertEqual(item.userData?.isFavorite, true)
    }

    func testJellyfinItemDecodesWhenOptionalV2FieldsAreOmitted() throws {
        let json = """
        {
          "Id": "item-minimal",
          "Name": "降临",
          "Type": "Movie"
        }
        """

        let item = try JellyfinClient.makeDecoder().decode(JellyfinItem.self, from: Data(json.utf8))
        XCTAssertEqual(item.id, "item-minimal")
        XCTAssertEqual(item.name, "降临")
        XCTAssertNil(item.people)
        XCTAssertNil(item.taglines)
        XCTAssertNil(item.officialRating)

        // Verify legacy memberwise init without new fields still compiles
        let legacy = JellyfinItem(id: "legacy-1", name: "星际穿越", type: "Movie", productionYear: 2014)
        XCTAssertNil(legacy.people)
        XCTAssertNil(legacy.taglines)
        XCTAssertNil(legacy.officialRating)
    }

    // MARK: - Configuration Auto-Play Next Episode

    func testConfigurationRoundTripsAutoPlayNextEpisodeAndDefaultsForLegacyV1() throws {
        let config = VesperConfiguration(
            version: VesperConfiguration.currentVersion,
            policy: .direct,
            pauseOnAudioOutputChange: true,
            autoPlayNextEpisode: false
        )
        let encoded = try JSONEncoder().encode(config)
        let decoded = try VesperConfiguration.decode(from: encoded)
        XCTAssertEqual(decoded, config)
        XCTAssertFalse(decoded.autoPlayNextEpisode)

        let legacyV1 = Data("{\"version\": 1, \"policy\": \"remux\", \"pauseOnAudioOutputChange\": false}".utf8)
        let legacyDecoded = try VesperConfiguration.decode(from: legacyV1)
        XCTAssertEqual(legacyDecoded.policy, .remux)
        XCTAssertFalse(legacyDecoded.pauseOnAudioOutputChange)
        XCTAssertTrue(legacyDecoded.autoPlayNextEpisode)
    }

    @MainActor
    func testPendingSessionRestorePreventsOnboardingFlash() throws {
        let suiteName = "vesper.test.restore.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let savedSession = ServerSession(
            address: URL(string: "https://media.example.test")!,
            alternateAddress: nil,
            serverID: "srv-restore",
            userID: "usr-restore",
            userName: "tester",
            serverName: "TestMedia"
        )
        defaults.set(try JSONEncoder().encode(savedSession), forKey: "serverSession")

        let cache = OfflineCatalogCache(directory: makeTempDirectory(label: "restore"))
        let store = VesperStore(defaults: defaults, catalogCache: cache)
        XCTAssertTrue(store.hasPendingSessionRestore)

        store.signOut()
        XCTAssertFalse(store.hasPendingSessionRestore)
    }

    // MARK: - Default Catalog Sorting (DateCreated Descending)

    @MainActor
    func testCatalogDefaultSortIsDateCreatedDescendingAndSortsNewestFirst() throws {
        let model = CatalogModel()
        XCTAssertEqual(model.sort, "DateCreated")
        XCTAssertEqual(CatalogSort.sortOrder(for: model.sort), "Descending")
        XCTAssertEqual(CatalogSort.sortOrder(for: "SortName"), "Ascending")

        let json = """
        [
          { "Id": "old", "Name": "A Old Movie", "Type": "Movie", "ProductionYear": 2020, "DateCreated": "2024-01-10T08:00:00Z" },
          { "Id": "new", "Name": "Z New Movie", "Type": "Movie", "ProductionYear": 2019, "DateCreated": "2026-06-15T12:30:00.5000000Z" },
          { "Id": "mid", "Name": "M Mid Movie", "Type": "Movie", "ProductionYear": 2025, "DateCreated": "2025-03-01T00:00:00Z" },
          { "Id": "nodate", "Name": "B No Date", "Type": "Movie", "ProductionYear": 2026 }
        ]
        """
        let items = try JellyfinClient.makeDecoder().decode([JellyfinItem].self, from: Data(json.utf8))
        XCTAssertEqual(CatalogSort.sorted(items, by: "DateCreated").map(\.id), ["new", "mid", "old", "nodate"])
        XCTAssertEqual(CatalogSort.sorted(items, by: "SortName").map(\.id), ["old", "nodate", "mid", "new"])
    }

    // MARK: - MetadataCache & ArtworkCache Prefetch

    func testMetadataCacheRoundTripAccountIsolationAndFreshness() async {
        let tempDir = makeTempDirectory(label: "metadata")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let now = Date(timeIntervalSince1970: 1_760_000_500)
        let cache = MetadataCache(directory: tempDir)
        let cast = JellyfinItem.Person(id: "p1", name: "Timothée Chalamet", role: "Paul", type: "Actor", primaryImageTag: "t1")
        let movie = JellyfinItem(id: "m1", name: "沙丘 2", type: "Movie", productionYear: 2024, people: [cast])
        let detail = MetadataCache.ItemDetailEntry(
            item: movie,
            similar: [JellyfinItem(id: "m2", name: "降临", type: "Movie")],
            seasons: [],
            nextUp: nil,
            cachedAt: now
        )
        let episodes = MetadataCache.SeasonEpisodesEntry(
            episodes: [JellyfinItem(id: "ep1", name: "第一集", type: "Episode")],
            cachedAt: now
        )
        let person = MetadataCache.PersonEntry(bio: "美国演员", items: [movie], cachedAt: now)
        let catalog = MetadataCache.CatalogPageEntry(items: [movie], total: 42, cachedAt: now)

        await cache.saveDetail(detail, itemID: "m1", serverID: "srv-a", userID: "alice")
        await cache.saveEpisodes(episodes, seriesID: "s1", seasonID: "sea1", serverID: "srv-a", userID: "alice")
        await cache.savePerson(person, personID: "p1", serverID: "srv-a", userID: "alice")
        await cache.saveCatalog(catalog, key: "library:lib1:DateCreated", serverID: "srv-a", userID: "alice")

        // Same account reads back cleanly even from a fresh instance (disk persistence)
        let reader = MetadataCache(directory: tempDir)
        let loadedDetail = await reader.loadDetail(itemID: "m1", serverID: "srv-a", userID: "alice")
        let loadedEpisodes = await reader.loadEpisodes(seriesID: "s1", seasonID: "sea1", serverID: "srv-a", userID: "alice")
        let loadedPerson = await reader.loadPerson(personID: "p1", serverID: "srv-a", userID: "alice")
        let loadedCatalog = await reader.loadCatalog(key: "library:lib1:DateCreated", serverID: "srv-a", userID: "alice")
        XCTAssertEqual(loadedDetail, detail)
        XCTAssertEqual(loadedEpisodes, episodes)
        XCTAssertEqual(loadedPerson, person)
        XCTAssertEqual(loadedCatalog, catalog)

        // Different user or server is strictly isolated
        let bobDetail = await reader.loadDetail(itemID: "m1", serverID: "srv-a", userID: "bob")
        let otherServerDetail = await reader.loadDetail(itemID: "m1", serverID: "srv-b", userID: "alice")
        XCTAssertNil(bobDetail)
        XCTAssertNil(otherServerDetail)

        // Disk usage reports positive bytes and clears per-account
        let bytesBefore = await reader.diskUsageBytes()
        XCTAssertGreaterThan(bytesBefore, 0)
        await reader.saveDetail(detail, itemID: "m1", serverID: "srv-a", userID: "bob")
        await reader.clear(serverID: "srv-a", userID: "alice")
        let clearedAlice = await reader.loadDetail(itemID: "m1", serverID: "srv-a", userID: "alice")
        let keptBob = await reader.loadDetail(itemID: "m1", serverID: "srv-a", userID: "bob")
        XCTAssertNil(clearedAlice)
        XCTAssertEqual(keptBob, detail)

        await reader.clearAll()
        let bytesAfter = await reader.diskUsageBytes()
        XCTAssertEqual(bytesAfter, 0)

        // TTL freshness check
        XCTAssertTrue(MetadataCache.isFresh(now, ttl: 600, now: now.addingTimeInterval(300)))
        XCTAssertFalse(MetadataCache.isFresh(now, ttl: 600, now: now.addingTimeInterval(601)))
    }

    func testArtworkCachePrefetchStoresToDiskWithoutRAMAndReadsOffline() async throws {
        let tempDir = makeTempDirectory(label: "artwork-prefetch")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let image = NSImage(size: CGSize(width: 16, height: 16))
        image.lockFocus()
        NSColor.white.setFill()
        NSBezierPath.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        image.unlockFocus()
        let pngData = try XCTUnwrap(image.tiffRepresentation)

        let cache = ArtworkCache(directory: tempDir)
        let url = URL(string: "https://media.example.test/Items/1/Images/Primary?tag=abc")!
        let counter = FetchCounter()

        await cache.prefetch(url: url) { _ in
            await counter.increment()
            return pngData
        }
        let firstCount = await counter.count
        XCTAssertEqual(firstCount, 1)
        // Prefetch must keep RAM lean (not inserted into memory NSCache)
        XCTAssertNil(cache.cachedImage(for: url))

        // Second prefetch skips network because disk already has it
        await cache.prefetch(url: url) { _ in
            await counter.increment()
            return pngData
        }
        let secondCount = await counter.count
        XCTAssertEqual(secondCount, 1)

        // Offline disk read succeeds without any fetcher
        let offline = await cache.cachedImageFromDiskOrMemory(for: url)
        XCTAssertNotNil(offline)
        let usage = await cache.diskUsageBytes()
        XCTAssertGreaterThan(usage, 0)
    }

    // MARK: - Helpers

    private actor FetchCounter {
        private(set) var count = 0
        func increment() { count += 1 }
    }

    private func makeTempDirectory(label: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("VesperTests-CatalogV2-\(label)-\(UUID().uuidString)", isDirectory: true)
    }
}

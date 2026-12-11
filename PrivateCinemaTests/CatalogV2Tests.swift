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

    // MARK: - Helpers

    private func makeTempDirectory(label: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("VesperTests-CatalogV2-\(label)-\(UUID().uuidString)", isDirectory: true)
    }
}

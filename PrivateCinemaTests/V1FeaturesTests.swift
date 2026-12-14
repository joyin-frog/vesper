import Foundation
import XCTest
@testable import Vesper

final class V1FeaturesTests: XCTestCase {
    private func makeTempDir(_ name: String) -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vesper-v1-tests-\(name)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - 1. Full-Library Local Search Index & Hybrid Merge

    func testPrecomputedSearchIndexMatchesPinyinYearAndMergesWithoutDuplicates() {
        let dune = JellyfinItem(
            id: "m1",
            name: "沙丘 2",
            type: "Movie",
            originalTitle: "Dune: Part Two",
            productionYear: 2024,
            genres: ["科幻", "冒险"],
            width: 3840,
            height: 2160
        )
        let severance = JellyfinItem(
            id: "s1",
            name: "人生切割术",
            type: "Series",
            originalTitle: "Severance",
            productionYear: 2022,
            genres: ["悬疑", "科幻"]
        )
        let episodeRemote = JellyfinItem(
            id: "e1",
            name: "第 1 集",
            type: "Episode",
            seriesName: "人生切割术",
            seriesId: "s1",
            indexNumber: 1,
            parentIndexNumber: 1
        )
        var fresherDune = dune
        fresherDune.communityRating = 8.9

        let records = LocalSearch.index([dune, severance])
        XCTAssertEqual(LocalSearch.filter(indexed: records, query: "sq2").map(\.id), ["m1"])
        XCTAssertEqual(LocalSearch.filter(indexed: records, query: "rsqgs").map(\.id), ["s1"])
        XCTAssertEqual(LocalSearch.filter(indexed: records, query: "2024").map(\.id), ["m1"])
        XCTAssertEqual(LocalSearch.filter(indexed: records, query: "kh").count, 2)

        let merged = LocalSearch.merge(local: [dune, severance], remote: [episodeRemote, fresherDune], limit: 10)
        XCTAssertEqual(merged.map(\.id), ["m1", "s1", "e1"])
        XCTAssertEqual(merged.first?.communityRating, 8.9)
    }

    func testLibrarySearchIndexAccountIsolationAndUpdate() async {
        let dir = makeTempDir("search-index")
        defer { try? FileManager.default.removeItem(at: dir) }

        let index = LibrarySearchIndex(directory: dir)
        let movieA = JellyfinItem(id: "a1", name: "星际穿越", type: "Movie", productionYear: 2014)
        let movieB = JellyfinItem(id: "b1", name: "银翼杀手 2049", type: "Movie", productionYear: 2017)

        await index.save(items: [movieA], serverID: "srv-1", userID: "user-a")
        await index.save(items: [movieB], serverID: "srv-1", userID: "user-b")

        let loadedA = await index.load(serverID: "srv-1", userID: "user-a")
        let loadedB = await index.load(serverID: "srv-1", userID: "user-b")
        XCTAssertEqual(loadedA?.records.map(\.item.id), ["a1"])
        XCTAssertEqual(loadedB?.records.map(\.item.id), ["b1"])

        var watchedA = movieA
        watchedA.userData = .init(played: true)
        await index.updateItem(watchedA, serverID: "srv-1", userID: "user-a")
        let updatedA = await index.load(serverID: "srv-1", userID: "user-a")
        XCTAssertEqual(updatedA?.records.first?.item.userData?.played, true)

        await index.clear(serverID: "srv-1", userID: "user-a")
        let clearedA = await index.load(serverID: "srv-1", userID: "user-a")
        let stillB = await index.load(serverID: "srv-1", userID: "user-b")
        XCTAssertNil(clearedA)
        XCTAssertEqual(stillB?.records.map(\.item.id), ["b1"])
    }

    // MARK: - 2. Per-Library Catalog Preferences & Filtering

    @MainActor
    func testCatalogPreferencesPersistPerLibraryAndIsolateByAccount() {
        let suiteName = "vesper.v1.catalog.prefs.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = makeTempDir("prefs-cache")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = VesperStore(
            defaults: defaults,
            catalogCache: OfflineCatalogCache(directory: tempDir.appendingPathComponent("cat")),
            artworkCache: ArtworkCache(directory: tempDir.appendingPathComponent("art")),
            metadataCache: MetadataCache(directory: tempDir.appendingPathComponent("meta")),
            searchIndex: LibrarySearchIndex(directory: tempDir.appendingPathComponent("idx"))
        )
        store.session = ServerSession(
            address: URL(string: "http://127.0.0.1:8096")!,
            alternateAddress: nil,
            serverID: "server-1",
            userID: "user-1",
            userName: "alice",
            serverName: "NAS"
        )

        let moviesRoute = BrowseRoute.library("lib-movies", "电影")
        let favRoute = BrowseRoute.favorites

        var moviesPref = CatalogPreference(
            sort: "CommunityRating",
            filter: "IsUnplayed",
            genre: "科幻",
            yearFilter: .decade(2020),
            only4K: true
        )
        XCTAssertEqual(moviesPref.advancedFilterCount, 3)
        XCTAssertEqual(moviesPref.activeFilterCount, 4)

        let favPref = CatalogPreference(sort: "SortName", filter: "IsUnplayed")
        store.saveCatalogPreference(moviesPref, for: moviesRoute)
        store.saveCatalogPreference(favPref, for: favRoute)

        XCTAssertEqual(store.catalogPreference(for: moviesRoute), moviesPref)
        XCTAssertEqual(store.catalogPreference(for: favRoute), favPref)

        moviesPref.resetAdvancedFilters()
        XCTAssertEqual(moviesPref.advancedFilterCount, 0)
        XCTAssertEqual(moviesPref.activeFilterCount, 1)
        XCTAssertEqual(moviesPref.filter, "IsUnplayed")

        moviesPref.resetAllFilters()
        XCTAssertEqual(moviesPref.activeFilterCount, 0)
        XCTAssertEqual(moviesPref.filter, "")

        store.signOut()
        store.session = ServerSession(
            address: URL(string: "http://127.0.0.1:8096")!,
            alternateAddress: nil,
            serverID: "server-1",
            userID: "user-1",
            userName: "alice",
            serverName: "NAS"
        )
        XCTAssertEqual(store.catalogPreference(for: moviesRoute), CatalogPreference())
    }

    func testYearFilterAndLocalCatalogFiltering() {
        XCTAssertEqual(CatalogYearFilter.year(2024).queryYears(referenceYear: 2026), [2024])
        XCTAssertEqual(CatalogYearFilter.decade(2010).queryYears(referenceYear: 2026), Array(2010...2019))
        XCTAssertTrue(CatalogYearFilter.before(1990).matches(productionYear: 1982))
        XCTAssertFalse(CatalogYearFilter.before(1990).matches(productionYear: 1990))

        let uhdSciFi = JellyfinItem(
            id: "1", name: "A", type: "Movie", productionYear: 2023,
            genres: ["科幻"], userData: .init(played: false), width: 3840, height: 2160
        )
        let hdDrama = JellyfinItem(
            id: "2", name: "B", type: "Movie", productionYear: 2015,
            genres: ["剧情"], userData: .init(played: true), width: 1920, height: 1080
        )
        let filtered = CatalogSort.applyLocalFilters(
            [uhdSciFi, hdDrama],
            filter: "IsUnplayed",
            genre: "科幻",
            yearFilter: .decade(2020),
            only4K: true
        )
        XCTAssertEqual(filtered.map(\.id), ["1"])
    }

    // MARK: - 3. Tonight Random Picker Logic

    func testTonightPickerPrioritizesUnwatchedAndDeduplicates() {
        let items = [
            JellyfinItem(id: "m1", name: "M1", type: "Movie", genres: ["科幻"], userData: .init(played: false)),
            JellyfinItem(id: "m2", name: "M2", type: "Movie", genres: ["科幻"], userData: .init(played: false)),
            JellyfinItem(id: "m3", name: "M3", type: "Movie", genres: ["科幻"], userData: .init(played: false)),
            JellyfinItem(id: "m4", name: "M4", type: "Movie", genres: ["科幻"], userData: .init(played: true)),
            JellyfinItem(id: "s1", name: "S1", type: "Series", genres: ["悬疑"], userData: .init(played: false))
        ]

        let first = TonightPickerLogic.pick(
            from: items,
            mediaFilter: .movie,
            unwatchedOnly: true,
            genre: "科幻",
            excluding: [],
            count: 2
        )
        XCTAssertEqual(first.totalMatching, 3)
        XCTAssertEqual(first.picks.count, 2)
        XCTAssertFalse(first.picks.contains { $0.id == "m4" })

        let excluded = Set(first.picks.map(\.id))
        let second = TonightPickerLogic.pick(
            from: items,
            mediaFilter: .movie,
            unwatchedOnly: true,
            genre: "科幻",
            excluding: excluded,
            count: 2
        )
        XCTAssertEqual(second.picks.count, 2)
        // Must include the single unseen unwatched item before recycling.
        let remainingUnseen = Set(["m1", "m2", "m3"]).subtracting(excluded)
        XCTAssertTrue(remainingUnseen.isSubset(of: Set(second.picks.map(\.id))))

        let empty = TonightPickerLogic.pick(
            from: items,
            mediaFilter: .series,
            unwatchedOnly: true,
            genre: "科幻"
        )
        XCTAssertTrue(empty.picks.isEmpty)
        XCTAssertEqual(empty.totalMatching, 0)
    }

    // MARK: - 4. Trickplay Resolution & Frame Coordinates

    func testTrickplaySpecResolutionAndTileCoordinates() {
        let low = JellyfinItem.TrickplayInfo(
            width: 160, height: 90, tileWidth: 10, tileHeight: 10, thumbnailCount: 250, interval: 10_000, bandwidth: nil
        )
        let crisp = JellyfinItem.TrickplayInfo(
            width: 320, height: 180, tileWidth: 5, tileHeight: 5, thumbnailCount: 250, interval: 10_000, bandwidth: nil
        )
        // Simulate lowercased first character produced by JellyfinClient.makeDecoder()
        let dict: [String: [String: JellyfinItem.TrickplayInfo]] = [
            "aBC123": ["160": low, "320": crisp]
        ]

        let spec = TrickplaySpec.resolve(itemID: "item-1", mediaSourceID: "ABC123", trickplay: dict)
        XCTAssertEqual(spec?.width, 320)
        XCTAssertEqual(spec?.height, 180)
        XCTAssertEqual(spec?.tileWidth, 5)

        // 0s -> sheet 0, row 0, col 0
        let f0 = spec?.frameLocation(at: 0)
        XCTAssertEqual(f0?.tileIndex, 0)
        XCTAssertEqual(f0?.cropRect, CGRect(x: 0, y: 0, width: 320, height: 180))

        // 265s -> thumbnail index 26 -> 5x5=25 per sheet -> sheet 1, offset 1 -> row 0, col 1
        let f26 = spec?.frameLocation(at: 265)
        XCTAssertEqual(f26?.thumbnailIndex, 26)
        XCTAssertEqual(f26?.tileIndex, 1)
        XCTAssertEqual(f26?.cropRect, CGRect(x: 320, y: 0, width: 320, height: 180))

        // Beyond end clamps to thumbnailCount - 1 (249)
        let fEnd = spec?.frameLocation(at: 99_999)
        XCTAssertEqual(fEnd?.thumbnailIndex, 249)

        XCTAssertNil(TrickplaySpec.resolve(itemID: "item-1", mediaSourceID: nil, trickplay: nil))
    }

    // MARK: - 5. Year in Review Aggregation

    func testYearReviewAggregatesMoviesAndDeduplicatesSeriesEpisodes() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let movie2026 = JellyfinItem(
            id: "mov1", name: "沙丘 2", type: "Movie", productionYear: 2024, communityRating: 8.8,
            genres: ["科幻", "冒险"], userData: .init(played: true, lastPlayedDate: "2026-03-10T12:00:00Z")
        )
        let movie2025 = JellyfinItem(
            id: "mov2", name: "奥本海默", type: "Movie", productionYear: 2023, communityRating: 8.6,
            genres: ["剧情"], userData: .init(played: true, lastPlayedDate: "2025-11-01T12:00:00Z")
        )
        let ep1 = JellyfinItem(
            id: "ep1", name: "E1", type: "Episode", seriesName: "人生切割术", seriesId: "ser1",
            userData: .init(played: true, lastPlayedDate: "2026-04-01T12:00:00Z")
        )
        let ep2 = JellyfinItem(
            id: "ep2", name: "E2", type: "Episode", seriesName: "人生切割术", seriesId: "ser1",
            userData: .init(played: true, lastPlayedDate: "2026-04-02T12:00:00Z")
        )
        let seriesMeta = JellyfinItem(
            id: "ser1", name: "人生切割术", type: "Series", productionYear: 2022, communityRating: 9.1,
            genres: ["科幻", "悬疑"]
        )

        let years = YearReviewLogic.availableYears(
            movies: [movie2026, movie2025],
            episodes: [ep1, ep2],
            currentYear: 2026,
            calendar: calendar
        )
        XCTAssertEqual(years, [2026, 2025])

        let summary2026 = YearReviewLogic.build(
            year: 2026,
            movies: [movie2026, movie2025],
            episodes: [ep1, ep2],
            seriesLookup: ["ser1": seriesMeta],
            calendar: calendar
        )
        XCTAssertEqual(summary2026.movies.count, 1)
        XCTAssertEqual(summary2026.series.count, 1)
        XCTAssertEqual(summary2026.series.first?.watchedEpisodeCount, 2)
        XCTAssertEqual(summary2026.totalEpisodesWatched, 2)
        XCTAssertEqual(summary2026.topGenres.first?.name, "科幻")
        XCTAssertEqual(summary2026.topGenres.first?.count, 2)
        XCTAssertEqual(summary2026.topRated.first?.item.id, "ser1")

        let summaryEmpty = YearReviewLogic.build(
            year: 2020,
            movies: [movie2026],
            episodes: [ep1],
            calendar: calendar
        )
        XCTAssertTrue(summaryEmpty.isEmpty)
    }

    // MARK: - 6. Discover & Year Review Navigation Routes

    @MainActor
    func testDiscoverAndYearReviewRoutesNavigateCleanly() {
        let nav = BrowseNavigation()
        nav.go(.discover(.genre("科幻")))
        XCTAssertEqual(nav.route.title, "类型 · 科幻")
        nav.go(.discover(.year(2024)))
        XCTAssertEqual(nav.route.title, "2024 年")
        nav.go(.yearReview)
        XCTAssertEqual(nav.route.title, "年度观影回顾")
        XCTAssertTrue(nav.canGoBack)

        nav.move(-1)
        XCTAssertEqual(nav.route, .discover(.year(2024)))
        nav.move(-1)
        XCTAssertEqual(nav.route, .discover(.genre("科幻")))
        nav.move(1)
        XCTAssertEqual(nav.route, .discover(.year(2024)))
    }
}

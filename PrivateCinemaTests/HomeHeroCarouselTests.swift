import Foundation
import XCTest
@testable import Vesper

final class HomeHeroCarouselTests: XCTestCase {
    func testSelectSpotlightItemsInterleavesShelvesAndPrioritizesBackdrops() {
        let movieNoBackdrop = JellyfinItem(id: "m1", name: "无剧照电影", type: "Movie", backdropImageTags: nil)
        let movieWithBackdrop = JellyfinItem(id: "m2", name: "有剧照电影", type: "Movie", backdropImageTags: ["tag-m2"])
        let seriesWithBackdrop = JellyfinItem(id: "s1", name: "有剧照剧集", type: "Series", backdropImageTags: ["tag-s1"])
        let continueItem = JellyfinItem(id: "c1", name: "续看影片", type: "Movie", backdropImageTags: ["tag-c1"])

        let shelves = [
            VesperStore.Shelf(title: "电影", libraryID: "lib-m", items: [movieNoBackdrop, movieWithBackdrop]),
            VesperStore.Shelf(title: "剧集", libraryID: "lib-s", items: [seriesWithBackdrop, movieWithBackdrop])
        ]

        let selected = HomeHeroLogic.selectSpotlightItems(
            shelves: shelves,
            continueWatching: [continueItem],
            demo: false,
            limit: 6
        )

        // All backdrop items come before no-backdrop items, deduplicated across shelves.
        XCTAssertEqual(selected.map(\.id), ["s1", "m2", "c1", "m1"])
    }

    func testCarouselIndexWrapsSafely() {
        XCTAssertEqual(HomeHeroLogic.nextIndex(current: 0, count: 0), 0)
        XCTAssertEqual(HomeHeroLogic.nextIndex(current: 0, count: 1), 0)
        XCTAssertEqual(HomeHeroLogic.nextIndex(current: 0, count: 4), 1)
        XCTAssertEqual(HomeHeroLogic.nextIndex(current: 3, count: 4), 0)

        XCTAssertEqual(HomeHeroLogic.previousIndex(current: 0, count: 0), 0)
        XCTAssertEqual(HomeHeroLogic.previousIndex(current: 0, count: 1), 0)
        XCTAssertEqual(HomeHeroLogic.previousIndex(current: 0, count: 4), 3)
        XCTAssertEqual(HomeHeroLogic.previousIndex(current: 2, count: 4), 1)
    }
}

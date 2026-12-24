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

    func testAdaptiveHeroHeightFillsViewportWithFloor() {
        // Minimum window size (960x620) fills viewport height cleanly
        XCTAssertEqual(HomeHeroLogic.adaptiveHeroHeight(contentWidth: 750, viewportHeight: 620), 620)
        // Default 1240x820 window fills full viewport height
        XCTAssertEqual(HomeHeroLogic.adaptiveHeroHeight(contentWidth: 1030, viewportHeight: 820), 820)
        // Fullscreen MacBook (~1300x982) fills viewport without 640pt cap
        XCTAssertEqual(HomeHeroLogic.adaptiveHeroHeight(contentWidth: 1300, viewportHeight: 982), 982)
        // Ultrawide desktop scales to full height
        XCTAssertEqual(HomeHeroLogic.adaptiveHeroHeight(contentWidth: 2200, viewportHeight: 1400), 1400)
        // Very short viewport enforces 560pt floor so floating Continue Watching stays spacious
        XCTAssertEqual(HomeHeroLogic.adaptiveHeroHeight(contentWidth: 500, viewportHeight: 480), 560)
        // Zero-size fallback before first layout pass
        XCTAssertEqual(HomeHeroLogic.adaptiveHeroHeight(contentWidth: 0, viewportHeight: 0), 620)
    }
}

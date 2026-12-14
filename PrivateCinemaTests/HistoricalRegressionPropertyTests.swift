import CoreGraphics
import Foundation
import XCTest
@testable import Vesper

/// Property-based and invariant regression tests covering historical bug classes
/// across the full repository history (v0.2.2 -> v0.3 -> v0.4 -> v1.0).
final class HistoricalRegressionPropertyTests: XCTestCase {

    // MARK: - v0.2.2 / #5: BrowseNavigation History Stack & Route Invariants

    @MainActor
    func testBrowseNavigationRandomizedHistoryInvariants() {
        let nav = BrowseNavigation()
        let routes: [BrowseRoute] = [
            .home,
            .favorites,
            .collections,
            .library("lib-1", "电影"),
            .library("lib-2", "剧集"),
            .collection("col-1", "沙丘合集"),
            .discover(.genre("科幻")),
            .discover(.year(2024)),
            .yearReview,
            .settings
        ]
        var rng = SystemRandomNumberGenerator()

        for _ in 0..<200 {
            let op = Int.random(in: 0...4, using: &rng)
            switch op {
            case 0, 1, 2:
                let next = routes.randomElement(using: &rng)!
                let previousRoute = nav.route
                let previousCount = nav.history.count
                nav.go(next)
                XCTAssertEqual(nav.route, next)
                if next == previousRoute {
                    XCTAssertEqual(nav.history.count, previousCount, "Navigating to current route must not push duplicate")
                } else {
                    // Navigating to a new route must truncate forward stack.
                    XCTAssertFalse(nav.canGoForward)
                    XCTAssertEqual(nav.index, nav.history.count - 1)
                }
            case 3:
                let prevIndex = nav.index
                nav.move(-1)
                if prevIndex > 0 {
                    XCTAssertEqual(nav.index, prevIndex - 1)
                } else {
                    XCTAssertEqual(nav.index, 0)
                }
            default:
                let prevIndex = nav.index
                nav.move(1)
                if prevIndex + 1 < nav.history.count {
                    XCTAssertEqual(nav.index, prevIndex + 1)
                } else {
                    XCTAssertEqual(nav.index, prevIndex)
                }
            }
            // Invariants after every single operation
            XCTAssertTrue(nav.history.indices.contains(nav.index))
            XCTAssertEqual(nav.route, nav.history[nav.index])
            XCTAssertEqual(nav.canGoBack, nav.index > 0)
            XCTAssertEqual(nav.canGoForward, nav.index + 1 < nav.history.count)
        }

        nav.reset()
        XCTAssertEqual(nav.route, .home)
        XCTAssertEqual(nav.history, [.home])
        XCTAssertFalse(nav.canGoBack)
        XCTAssertFalse(nav.canGoForward)
    }

    // MARK: - v0.3: Stale-Frame LoadTransitionState Fuzzing (Zero Previous-Movie Leak)

    func testLoadTransitionStateNeverRevealsStalePlaylistEntryUnderRandomEvents() {
        var rng = SystemRandomNumberGenerator()
        for trial in 0..<50 {
            var state = PlaybackLogic.LoadTransitionState()
            let staleEntryID = Int64(trial + 1)
            let newEntryID = staleEntryID + 100

            state.beginLoad()

            // Bombard with stale events from the previous movie before the new entry starts:
            // none of them may ever unlock videoReady!
            for step in 0..<25 {
                let kind = Int.random(in: 0...4, using: &rng)
                switch kind {
                case 0: state.handleFileLoaded()
                case 1: state.handleVideoReconfig()
                case 2: state.handlePlaybackRestart()
                case 3:
                    // Simulate stale callbacks interleaved with seeks/pauses.
                    _ = state.evaluateVideoReady(
                        hasVideoTrack: true, voConfigured: true,
                        seeking: Bool.random(using: &rng), pausedForCache: Bool.random(using: &rng),
                        coreIdle: Bool.random(using: &rng), paused: Bool.random(using: &rng),
                        position: Double.random(in: 0...5000, using: &rng), nowSeconds: Double(step)
                    )
                default: break
                }
                XCTAssertFalse(state.videoReady, "Stale events before new start-file must never reveal previous frame")
                XCTAssertFalse(state.matchesActiveFile(playlistEntryID: staleEntryID))
            }

            // Start the new movie entry and complete normal pipeline:
            // first tick arms candidate; second tick after playback advancement or settle duration unlocks videoReady.
            state.handleStartFile(playlistEntryID: newEntryID)
            XCTAssertTrue(state.matchesActiveFile(playlistEntryID: newEntryID))
            XCTAssertFalse(state.matchesActiveFile(playlistEntryID: staleEntryID))
            state.handleFileLoaded()
            state.handleVideoReconfig()
            state.handlePlaybackRestart()
            let firstTick = state.evaluateVideoReady(
                hasVideoTrack: true, voConfigured: true,
                seeking: false, pausedForCache: false,
                coreIdle: false, paused: false,
                position: 0.05, nowSeconds: 100.0
            )
            XCTAssertFalse(firstTick, "First tick must wait for frame advancement or settle window")
            let becameReady = state.evaluateVideoReady(
                hasVideoTrack: true, voConfigured: true,
                seeking: false, pausedForCache: false,
                coreIdle: false, paused: false,
                position: 0.10, nowSeconds: 100.05
            )
            XCTAssertTrue(becameReady)
            XCTAssertTrue(state.videoReady)
        }
    }

    // MARK: - v0.3 / v1.0: Progress Bar Tooltip & Trickplay Preview Clamping Property

    func testProgressBarTooltipNeverOverflowsBoundsAcrossRandomWidthsAndFractions() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<150 {
            let barWidth = CGFloat.random(in: 120...2560, using: &rng)
            let halfTooltip = CGFloat.random(in: 16...160, using: &rng)
            let fraction = Double.random(in: -0.5...1.5, using: &rng)
            let centerX = ObsidianProgressBar.clampedTooltipCenterX(
                fraction: fraction,
                barWidth: barWidth,
                halfTooltipWidth: halfTooltip
            )
            let effectiveHalf = min(halfTooltip, barWidth * 0.5)
            XCTAssertGreaterThanOrEqual(centerX - effectiveHalf, -0.001)
            XCTAssertLessThanOrEqual(centerX + effectiveHalf, barWidth + 0.001)
        }
        XCTAssertEqual(ObsidianProgressBar.clampedTooltipCenterX(fraction: .nan, barWidth: 500, halfTooltipWidth: 40), 40)
        XCTAssertEqual(ObsidianProgressBar.clampedTooltipCenterX(fraction: 0.5, barWidth: 0, halfTooltipWidth: 40), 0)
    }

    // MARK: - v0.4: PlaybackControls State Machine Randomized Property Test

    func testPlaybackControlsRandomizedLifecycleInvariants() {
        var rng = SystemRandomNumberGenerator()
        var controls = PlaybackControls()
        let intro = PlaybackLogic.SkipSegment(kind: .intro, start: 10, end: 90)
        let outro = PlaybackLogic.SkipSegment(kind: .outro, start: 2400, end: 2520)
        var outroTriggeredForCurrentItem = false

        for _ in 0..<200 {
            let action = Int.random(in: 0...4, using: &rng)
            switch action {
            case 0:
                controls.subtitleDelay = Double.random(in: -30...30, using: &rng)
                XCTAssertTrue(controls.subtitleDelay.isFinite)
            case 1:
                let desiredAudio = Double.random(in: -5...5, using: &rng)
                controls.audioDelay = desiredAudio
                XCTAssertEqual(controls.audioDelay, desiredAudio, accuracy: 0.0001)
            case 2:
                // resetItem must ALWAYS reset subtitleDelay & intro/outro-skip memory while preserving audioDelay!
                let preservedAudio = controls.audioDelay
                controls.resetItem()
                outroTriggeredForCurrentItem = false
                XCTAssertEqual(controls.subtitleDelay, 0)
                XCTAssertEqual(controls.audioDelay, preservedAudio, accuracy: 0.0001)
                let afterReset = controls.segmentAction(
                    intro, automatic: true, autoIntro: true, outroNext: false, isEpisode: true, hasNext: true
                )
                XCTAssertEqual(afterReset, .seek(90), "Fresh episode after resetItem must allow automatic intro skip once")
                let duplicate = controls.segmentAction(
                    intro, automatic: true, autoIntro: true, outroNext: false, isEpisode: true, hasNext: true
                )
                XCTAssertEqual(duplicate, .none, "Automatic intro skip must never loop twice in the same episode")
            case 3:
                let isEp = Bool.random(using: &rng)
                let hasNext = Bool.random(using: &rng)
                let result = controls.segmentAction(
                    outro, automatic: true, autoIntro: false, outroNext: true, isEpisode: isEp, hasNext: hasNext
                )
                if isEp && hasNext && !outroTriggeredForCurrentItem {
                    XCTAssertEqual(result, .next)
                    outroTriggeredForCurrentItem = true
                } else {
                    XCTAssertEqual(result, .none, "Non-episode, final episode, or already-triggered outro must never double-advance")
                }
            default:
                break
            }
        }
    }

    // MARK: - v0.4: Screenshot Path Traversal & Collision Fuzzing

    func testScreenshotFileReserveRejectsPathTraversalAndNeverCollides() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("vesper-fuzz-shots-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let adversarialTitles = [
            "",
            "   ",
            "...",
            ".hidden-movie",
            "../../etc/passwd",
            "/tmp/evil:name/file",
            "line1\nline2\r\t\0null",
            String(repeating: "超长片名Title", count: 40),
            "沙丘: 第二部 / Dune?*"
        ]
        var seenURLs: Set<URL> = []
        for title in adversarialTitles {
            for _ in 0..<2 {
                let url = try ScreenshotFile.reserve(title: title, position: 125, directory: root)
                XCTAssertEqual(url.standardizedFileURL.deletingLastPathComponent().path, root.standardizedFileURL.path,
                               "Screenshot escaped target directory for title: \(title)")
                XCTAssertEqual(url.pathExtension, "png")
                XCTAssertFalse(url.lastPathComponent.hasPrefix("."), "Screenshot must not become a hidden Finder dotfile")
                XCTAssertFalse(url.lastPathComponent.contains("/"))
                XCTAssertFalse(url.lastPathComponent.contains(".."))
                XCTAssertTrue(seenURLs.insert(url).inserted, "Screenshot filename collided: \(url.lastPathComponent)")
            }
        }
    }

    // MARK: - v0.2.2 / v0.4: Playback Progress & Start Position Safety Bounds

    func testResolveStartPositionAndBufferedProgressAlwaysStayWithinSafeBounds() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<100 {
            let serverPos = Double.random(in: -10...7200, using: &rng)
            let restart = Bool.random(using: &rng)
            let resolved = PlaybackLogic.resolveStartPosition(
                itemID: "item",
                sourceID: "src",
                serverPosition: serverPos,
                serverPlayed: Bool.random(using: &rng),
                serverLastPlayed: nil,
                localCheckpoint: nil,
                restart: restart
            )
            if restart {
                XCTAssertEqual(resolved, 0, "restart=true must always start at 0")
            } else {
                XCTAssertGreaterThanOrEqual(resolved, 0)
            }

            let dur = Double.random(in: -10...7200, using: &rng)
            let pos = Double.random(in: -10...7200, using: &rng)
            let cacheEnd = Double.random(in: -10...7500, using: &rng)
            let buffered = PlaybackLogic.bufferedProgress(
                position: pos,
                duration: dur,
                cacheTime: cacheEnd,
                cacheDuration: nil
            )
            XCTAssertGreaterThanOrEqual(buffered, 0)
            XCTAssertLessThanOrEqual(buffered, 1)
            XCTAssertTrue(buffered.isFinite)
        }
    }

    // MARK: - v1.0: LocalSearch Merge, CatalogSort Idempotency, Trickplay Bounds & YearReview Invariants

    func testLocalSearchMergeNeverDuplicatesAndRespectsLimit() {
        var rng = SystemRandomNumberGenerator()
        let universe = (0..<30).map { i in
            JellyfinItem(id: "id-\(i)", name: "影片 \(i)", type: i % 3 == 0 ? "Series" : "Movie", productionYear: 2000 + i)
        }
        for _ in 0..<50 {
            let local = Array(universe.shuffled(using: &rng).prefix(Int.random(in: 0...12, using: &rng)))
            let remote = Array(universe.shuffled(using: &rng).prefix(Int.random(in: 0...12, using: &rng)))
            let limit = Int.random(in: 1...15, using: &rng)
            let merged = LocalSearch.merge(local: local, remote: remote, limit: limit)
            XCTAssertLessThanOrEqual(merged.count, limit)
            XCTAssertEqual(Set(merged.map(\.id)).count, merged.count, "Merged search results must have unique IDs")
        }
    }

    func testCatalogSortPreservesElementSetAndIsIdempotent() {
        var rng = SystemRandomNumberGenerator()
        let sortKeys = ["DateCreated", "SortName", "CommunityRating", "ProductionYear"]
        for _ in 0..<30 {
            let items = (0..<20).map { i in
                JellyfinItem(
                    id: "item-\(i)",
                    name: Bool.random(using: &rng) ? "片名 \(Int.random(in: 1...5, using: &rng))" : "Film \(i)",
                    type: "Movie",
                    productionYear: Bool.random(using: &rng) ? Int.random(in: 1970...2026, using: &rng) : nil,
                    communityRating: Bool.random(using: &rng) ? Double.random(in: 1...10, using: &rng) : nil,
                    dateCreated: Bool.random(using: &rng) ? "2026-0\(Int.random(in: 1...9, using: &rng))-10T00:00:00Z" : nil
                )
            }
            let expectedIDs = Set(items.map(\.id))
            for key in sortKeys {
                let once = CatalogSort.sorted(items, by: key)
                let twice = CatalogSort.sorted(once, by: key)
                XCTAssertEqual(Set(once.map(\.id)), expectedIDs)
                XCTAssertEqual(once.count, items.count)
                XCTAssertEqual(once.map(\.id), twice.map(\.id), "Sort by \(key) must be idempotent")
            }
        }
    }

    func testTrickplayCropRectAlwaysStaysInsideSpriteSheetBounds() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<150 {
            let w = [160, 240, 320, 480].randomElement(using: &rng)!
            let h = [90, 135, 180, 270].randomElement(using: &rng)!
            let tw = Int.random(in: 1...10, using: &rng)
            let th = Int.random(in: 1...10, using: &rng)
            let count = Int.random(in: 1...600, using: &rng)
            let interval = [5_000, 10_000, 15_000].randomElement(using: &rng)!
            let spec = TrickplaySpec(
                itemID: "item", mediaSourceID: "src",
                width: w, height: h, tileWidth: tw, tileHeight: th,
                thumbnailCount: count, intervalMs: interval
            )
            let t = Double.random(in: -60...36_000, using: &rng)
            guard let loc = spec.frameLocation(at: t) else {
                XCTFail("Expected valid frame location for finite timestamp \(t)")
                continue
            }
            XCTAssertGreaterThanOrEqual(loc.thumbnailIndex, 0)
            XCTAssertLessThan(loc.thumbnailIndex, count)
            XCTAssertGreaterThanOrEqual(loc.tileIndex, 0)
            let sheetRect = CGRect(x: 0, y: 0, width: tw * w, height: th * h)
            XCTAssertTrue(sheetRect.contains(loc.cropRect), "Crop rect \(loc.cropRect) overflowed sheet \(sheetRect)")
        }
    }

    func testYearReviewAccountingInvariantsAcrossRandomHistory() {
        var rng = SystemRandomNumberGenerator()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        for _ in 0..<30 {
            let movies = (0..<15).map { i -> JellyfinItem in
                let y = [2024, 2025, 2026].randomElement(using: &rng)!
                let m = Int.random(in: 1...9, using: &rng)
                let d = Int.random(in: 10...28, using: &rng)
                return JellyfinItem(
                    id: "m-\(i)", name: "M\(i)", type: "Movie", productionYear: y,
                    communityRating: Double.random(in: 5...9.5, using: &rng),
                    genres: [["科幻"], ["剧情"], ["悬疑", "科幻"]].randomElement(using: &rng)!,
                    userData: .init(played: Bool.random(using: &rng), lastPlayedDate: "\(y)-0\(m)-\(d)T12:00:00Z")
                )
            }
            let episodes = (0..<25).map { i -> JellyfinItem in
                let y = [2024, 2025, 2026].randomElement(using: &rng)!
                let m = Int.random(in: 1...9, using: &rng)
                let d = Int.random(in: 10...28, using: &rng)
                let sid = "s-\(Int.random(in: 0...4, using: &rng))"
                return JellyfinItem(
                    id: "e-\(i)", name: "E\(i)", type: "Episode",
                    seriesName: "Series \(sid)", seriesId: sid,
                    userData: .init(played: Bool.random(using: &rng), lastPlayedDate: "\(y)-0\(m)-\(d)T12:00:00Z")
                )
            }

            let summary = YearReviewLogic.build(year: 2026, movies: movies, episodes: episodes, calendar: calendar)
            XCTAssertEqual(summary.movies.count + summary.series.count, summary.allEntries.count)
            XCTAssertEqual(summary.totalEpisodesWatched, summary.series.reduce(0) { $0 + $1.watchedEpisodeCount })
            XCTAssertLessThanOrEqual(summary.topGenres.count, 3)
            XCTAssertLessThanOrEqual(summary.topRated.count, 3)

            // All entries must belong strictly to 2026 and be sorted descending by playedDate.
            for idx in summary.allEntries.indices {
                XCTAssertEqual(calendar.component(.year, from: summary.allEntries[idx].playedDate), 2026)
                if idx > 0 {
                    XCTAssertGreaterThanOrEqual(summary.allEntries[idx - 1].playedDate, summary.allEntries[idx].playedDate)
                }
            }
        }
    }
}

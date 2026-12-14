import AppKit
import Foundation
import UniformTypeIdentifiers
import XCTest
@testable import Vesper

final class PlayerV2Tests: XCTestCase {

    // MARK: - Buffered Progress Calculation

    func testBufferedProgressHandlesInvalidOrZeroDuration() {
        XCTAssertEqual(PlaybackLogic.bufferedProgress(position: 10, duration: 0, cacheTime: 25, cacheDuration: 15), 0)
        XCTAssertEqual(PlaybackLogic.bufferedProgress(position: 10, duration: -120, cacheTime: 25, cacheDuration: 15), 0)
        XCTAssertEqual(PlaybackLogic.bufferedProgress(position: 10, duration: .nan, cacheTime: 25, cacheDuration: 15), 0)
        XCTAssertEqual(PlaybackLogic.bufferedProgress(position: 10, duration: .infinity, cacheTime: 25, cacheDuration: 15), 0)
    }

    func testBufferedProgressUsesCacheTimeAndCacheDurationFallback() {
        // Direct cacheTime
        XCTAssertEqual(
            PlaybackLogic.bufferedProgress(position: 100, duration: 1000, cacheTime: 420, cacheDuration: nil),
            0.42,
            accuracy: 0.0001
        )

        // Fallback to position + cacheDuration when cacheTime is nil
        XCTAssertEqual(
            PlaybackLogic.bufferedProgress(position: 100, duration: 1000, cacheTime: nil, cacheDuration: 150),
            0.25,
            accuracy: 0.0001
        )

        // Both present: uses whichever reaches further along timeline
        XCTAssertEqual(
            PlaybackLogic.bufferedProgress(position: 100, duration: 1000, cacheTime: 350, cacheDuration: 50),
            0.35,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            PlaybackLogic.bufferedProgress(position: 100, duration: 1000, cacheTime: 0, cacheDuration: 80),
            0.18,
            accuracy: 0.0001
        )
    }

    func testBufferedProgressClampsOverflowAndHandlesNaNOrNegativeInputs() {
        // Overflow clamping > 1.0
        XCTAssertEqual(
            PlaybackLogic.bufferedProgress(position: 950, duration: 1000, cacheTime: 1300, cacheDuration: nil),
            1.0,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            PlaybackLogic.bufferedProgress(position: 950, duration: 1000, cacheTime: nil, cacheDuration: 200),
            1.0,
            accuracy: 0.0001
        )

        // Invalid cacheTime falls back to valid cacheDuration
        XCTAssertEqual(
            PlaybackLogic.bufferedProgress(position: 100, duration: 1000, cacheTime: .nan, cacheDuration: 50),
            0.15,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            PlaybackLogic.bufferedProgress(position: 100, duration: 1000, cacheTime: -30, cacheDuration: 50),
            0.15,
            accuracy: 0.0001
        )

        // Negative or NaN position clamps to 0 when adding cacheDuration
        XCTAssertEqual(
            PlaybackLogic.bufferedProgress(position: -50, duration: 1000, cacheTime: nil, cacheDuration: 120),
            0.12,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            PlaybackLogic.bufferedProgress(position: .nan, duration: 1000, cacheTime: nil, cacheDuration: 120),
            0.12,
            accuracy: 0.0001
        )

        // Both nil, negative, NaN, or infinite return 0
        XCTAssertEqual(PlaybackLogic.bufferedProgress(position: 50, duration: 1000, cacheTime: nil, cacheDuration: nil), 0)
        XCTAssertEqual(PlaybackLogic.bufferedProgress(position: 50, duration: 1000, cacheTime: -5, cacheDuration: -10), 0)
        XCTAssertEqual(PlaybackLogic.bufferedProgress(position: 50, duration: 1000, cacheTime: .nan, cacheDuration: .infinity), 0)
    }

    // MARK: - Next Episode Countdown State Machine

    func testNextEpisodeCountdownTicksDownAndTriggersAtZero() {
        var state = PlaybackLogic.NextEpisodeCountdown()
        XCTAssertNil(state.remaining)
        XCTAssertFalse(state.isActive)

        let started = state.start(seconds: 3, enabled: true, hasNextEpisode: true)
        XCTAssertTrue(started)
        XCTAssertEqual(state.remaining, 3)
        XCTAssertTrue(state.isActive)

        XCTAssertFalse(state.tick())
        XCTAssertEqual(state.remaining, 2)

        XCTAssertFalse(state.tick())
        XCTAssertEqual(state.remaining, 1)

        XCTAssertTrue(state.tick())
        XCTAssertNil(state.remaining)
        XCTAssertFalse(state.isActive)

        // Subsequent ticks do nothing
        XCTAssertFalse(state.tick())
    }

    func testNextEpisodeCountdownRespectsGuardsAndCancellation() {
        var state = PlaybackLogic.NextEpisodeCountdown()

        // Disabled or missing next episode refuses to start
        XCTAssertFalse(state.start(enabled: false, hasNextEpisode: true))
        XCTAssertNil(state.remaining)
        XCTAssertFalse(state.start(enabled: true, hasNextEpisode: false))
        XCTAssertNil(state.remaining)
        XCTAssertFalse(state.start(seconds: 0, enabled: true, hasNextEpisode: true))
        XCTAssertNil(state.remaining)

        // Default duration starts at 10s
        XCTAssertTrue(state.start(enabled: true, hasNextEpisode: true))
        XCTAssertEqual(state.remaining, 10)

        // Manual cancel suppresses restart for current episode until reset
        state.cancel()
        XCTAssertNil(state.remaining)
        XCTAssertTrue(state.cancelledForCurrentEpisode)
        XCTAssertFalse(state.start(enabled: true, hasNextEpisode: true))

        // Reset clears suppression for the next episode
        state.reset()
        XCTAssertFalse(state.cancelledForCurrentEpisode)
        XCTAssertTrue(state.start(enabled: true, hasNextEpisode: true))
        XCTAssertEqual(state.remaining, 10)
    }

    // MARK: - PlaybackSession Countdown & Defaults Integration

    @MainActor
    func testPlaybackSessionAutoPlayPreferencePersistsAndDefaultsToTrue() {
        let suiteName = "PlayerV2Tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let session1 = PlaybackSession(defaults: defaults)
        XCTAssertTrue(session1.autoPlayNextEpisode)

        session1.autoPlayNextEpisode = false
        let session2 = PlaybackSession(defaults: defaults)
        XCTAssertFalse(session2.autoPlayNextEpisode)
    }

    @MainActor
    func testPlaybackSessionCountdownTriggersAndCancelsCleanly() async {
        let suiteName = "PlayerV2Tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let session = PlaybackSession(defaults: defaults)

        // 1. Trigger flow
        let triggered = expectation(description: "Next episode countdown triggers on completion")
        session.startNextEpisodeCountdown(seconds: 2, tickInterval: .milliseconds(25)) {
            triggered.fulfill()
        }
        XCTAssertEqual(session.nextEpisodeCountdown, 2)
        await fulfillment(of: [triggered], timeout: 1.0)
        XCTAssertNil(session.nextEpisodeCountdown)

        // 2. Manual cancellation prevents trigger
        var firedAfterCancel = false
        session.startNextEpisodeCountdown(seconds: 3, tickInterval: .milliseconds(25)) {
            firedAfterCancel = true
        }
        XCTAssertEqual(session.nextEpisodeCountdown, 3)
        session.cancelNextEpisodeCountdown()
        XCTAssertNil(session.nextEpisodeCountdown)
        try? await Task.sleep(for: .milliseconds(120))
        XCTAssertFalse(firedAfterCancel)

        // 3. close() cancels active countdown and resets bufferedProgress
        var firedAfterClose = false
        session.startNextEpisodeCountdown(seconds: 3, tickInterval: .milliseconds(25)) {
            firedAfterClose = true
        }
        XCTAssertEqual(session.nextEpisodeCountdown, 3)
        session.close()
        XCTAssertNil(session.nextEpisodeCountdown)
        XCTAssertEqual(session.bufferedProgress, 0)
        try? await Task.sleep(for: .milliseconds(120))
        XCTAssertFalse(firedAfterClose)

        // 4. Disabling autoPlayNextEpisode cancels running countdown
        var firedAfterDisable = false
        session.startNextEpisodeCountdown(seconds: 3, tickInterval: .milliseconds(25)) {
            firedAfterDisable = true
        }
        XCTAssertEqual(session.nextEpisodeCountdown, 3)
        session.autoPlayNextEpisode = false
        XCTAssertNil(session.nextEpisodeCountdown)
        try? await Task.sleep(for: .milliseconds(120))
        XCTAssertFalse(firedAfterDisable)
    }

    // MARK: - Metal Video Surface Centered Aspect-Fit Geometry

    func testMetalSurfaceAlwaysCentersActiveVideoAcrossWindowRatios() {
        // 16:10 Retina backing drawable (3024x1964) with immutable logical bounds (1512x982)
        // containing a 16:9 movie (3024x1701, mt=mb=131.5).
        let logicalBounds = CGSize(width: 1512, height: 982)
        let drawable = CGSize(width: 3024, height: 1964)
        let layout16x9 = MPVMetalSurface.VideoLayout(
            drawableWidth: 3024,
            drawableHeight: 1964,
            marginLeft: 0,
            marginRight: 0,
            marginTop: 131.5,
            marginBottom: 131.5,
            aspect: 16.0 / 9.0
        )

        // 1. Tall window (800x1000): active movie fills width (800), height = 450, vertically centered
        let tall = MPVMetalSurface.computeLayerPlacement(
            containerSize: CGSize(width: 800, height: 1000),
            layerBoundsSize: logicalBounds,
            drawableSize: drawable,
            layout: layout16x9
        )
        let tallVisualW = logicalBounds.width * tall.scaleX
        let tallVisualH = logicalBounds.height * tall.scaleY
        let tallPixelScale = tallVisualW / 3024.0
        XCTAssertEqual(tall.scaleX, tall.scaleY, accuracy: 0.0001)
        XCTAssertEqual(tall.position.x, 400, accuracy: 0.5)
        XCTAssertEqual(tall.position.y, 500, accuracy: 0.5)
        XCTAssertEqual(3024.0 * tallPixelScale, 800, accuracy: 0.5)
        XCTAssertEqual(1701.0 * tallPixelScale, 450, accuracy: 0.5)
        XCTAssertEqual(tallVisualH, 1964.0 * tallPixelScale, accuracy: 0.5)

        // 2. Ultrawide window (2000x600): active movie fills height (600, ZERO windowboxing), width = 1066.67, centered
        let wide = MPVMetalSurface.computeLayerPlacement(
            containerSize: CGSize(width: 2000, height: 600),
            layerBoundsSize: logicalBounds,
            drawableSize: drawable,
            layout: layout16x9
        )
        let wideVisualW = logicalBounds.width * wide.scaleX
        let widePixelScale = wideVisualW / 3024.0
        XCTAssertEqual(wide.scaleX, wide.scaleY, accuracy: 0.0001)
        XCTAssertEqual(wide.position.x, 1000, accuracy: 0.5)
        XCTAssertEqual(wide.position.y, 300, accuracy: 0.5)
        XCTAssertEqual(1701.0 * widePixelScale, 600, accuracy: 0.5)
        XCTAssertEqual(3024.0 * widePixelScale, 1066.67, accuracy: 0.5)

        // 3. 2.39:1 Cinemascope fallback (before osd-dimensions margins populate) still centers & scales without windowboxing
        let scopeLayout = MPVMetalSurface.VideoLayout(
            drawableWidth: 3024,
            drawableHeight: 1964,
            marginLeft: 0,
            marginRight: 0,
            marginTop: 0,
            marginBottom: 0,
            aspect: 2.39
        )
        let scope = MPVMetalSurface.computeLayerPlacement(
            containerSize: CGSize(width: 1512, height: 982),
            layerBoundsSize: logicalBounds,
            drawableSize: drawable,
            layout: scopeLayout
        )
        XCTAssertEqual(scope.scaleX, 1.0, accuracy: 0.001)
        XCTAssertEqual(scope.scaleY, 1.0, accuracy: 0.001)
        XCTAssertEqual(scope.position.x, 756, accuracy: 0.5)
        XCTAssertEqual(scope.position.y, 491, accuracy: 0.5)

        // 4. VesperMetalLayer locks bounds, contentsScale, and drawableSize against external mutation
        let layer = VesperMetalLayer()
        layer.lockedBoundsSize = logicalBounds
        layer.lockedContentsScale = 2.0
        layer.lockedDrawableSize = drawable
        layer.bounds = CGRect(x: 0, y: 0, width: 640, height: 480)
        layer.contentsScale = 1.0
        layer.drawableSize = CGSize(width: 1, height: 1)
        XCTAssertEqual(layer.bounds.size, logicalBounds)
        XCTAssertEqual(layer.contentsScale, 2.0)
        XCTAssertEqual(layer.drawableSize, drawable)
    }

    func testSubtitleSizeCapabilityDetectsBitmapVsTextSubtitles() {
        XCTAssertEqual(PlaybackSession.subtitleCapability(hasSelectedSubtitle: false, codec: "subrip"), .none)
        XCTAssertEqual(PlaybackSession.subtitleCapability(hasSelectedSubtitle: true, codec: "subrip"), .adjustable)
        XCTAssertEqual(PlaybackSession.subtitleCapability(hasSelectedSubtitle: true, codec: "ass"), .adjustable)
        XCTAssertEqual(PlaybackSession.subtitleCapability(hasSelectedSubtitle: true, codec: "webvtt"), .adjustable)
        XCTAssertEqual(PlaybackSession.subtitleCapability(hasSelectedSubtitle: true, codec: nil), .adjustable)
        XCTAssertEqual(PlaybackSession.subtitleCapability(hasSelectedSubtitle: true, codec: "hdmv_pgs_subtitle"), .bitmap("PGS"))
        XCTAssertEqual(PlaybackSession.subtitleCapability(hasSelectedSubtitle: true, codec: "dvd_subtitle"), .bitmap("VobSub"))
        XCTAssertEqual(PlaybackSession.subtitleCapability(hasSelectedSubtitle: true, codec: "dvb_subtitle"), .bitmap("DVB"))
    }

    @MainActor
    func testSubtitleAppearanceSurvivesRestartAndResets() throws {
        let domain = "Vesper-Subtitle-Appearance-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let player = PlaybackSession(defaults: defaults)
        player.subtitlePosition = 72
        player.subtitleScale = 1.35
        player.subtitleFont = "Songti SC"
        player.preserveSubtitleStyle = false
        let restored = PlaybackSession(defaults: defaults)
        XCTAssertEqual(restored.subtitlePosition, 72)
        XCTAssertEqual(restored.subtitleScale, 1.35)
        XCTAssertEqual(restored.subtitleFont, "Songti SC")
        XCTAssertFalse(restored.preserveSubtitleStyle)
        restored.setSubtitleOSDShift(true)
        restored.setSubtitleOSDShift(false)
        XCTAssertEqual(restored.subtitlePosition, 72)
        restored.resetSubtitleAppearance()
        XCTAssertEqual(defaults.double(forKey: "subtitlePosition"), 100)
        XCTAssertEqual(defaults.double(forKey: "subtitleScale"), 1)
        XCTAssertEqual(defaults.string(forKey: "subtitleFont"), "PingFang SC")
        XCTAssertTrue(defaults.bool(forKey: "preserveSubtitleStyle"))
    }

    // MARK: - v0.5 Long-Press Speed Boost, Transient Seek HUD, System Media & Person Filmography

    func testSpeedBoostStateSwitchesTo2xAndRestoresOriginalSpeed() {
        var boost = PlaybackLogic.SpeedBoostState()
        XCTAssertFalse(boost.isActive)
        XCTAssertNil(boost.end())

        // Standard 1x -> 2x -> 1x
        XCTAssertEqual(boost.begin(currentSpeed: "1"), "2")
        XCTAssertTrue(boost.isActive)
        // Duplicate begin while active is a no-op
        XCTAssertNil(boost.begin(currentSpeed: "1.5"))
        XCTAssertEqual(boost.end(), "1")
        XCTAssertFalse(boost.isActive)

        // Custom 1.25x -> 2x -> 1.25x
        XCTAssertEqual(boost.begin(currentSpeed: "1.25"), "2")
        XCTAssertEqual(boost.end(), "1.25")

        // Already >= 2x keeps current rate and restores cleanly
        XCTAssertEqual(boost.begin(currentSpeed: "2.5"), "2.5")
        XCTAssertEqual(boost.end(), "2.5")

        // Reset clears active state without returning restore value
        XCTAssertEqual(boost.begin(currentSpeed: "1"), "2")
        boost.reset()
        XCTAssertFalse(boost.isActive)
        XCTAssertNil(boost.end())
    }

    func testSeekHUDAccumulatorStacksSameDirectionAndResetsOnReversal() {
        var acc = PlaybackLogic.SeekHUDAccumulator()
        XCTAssertEqual(acc.add(10), 10)
        XCTAssertEqual(acc.formattedLabel, "+10 秒")

        XCTAssertEqual(acc.add(10), 20)
        XCTAssertEqual(acc.formattedLabel, "+20 秒")

        // Reversing direction starts fresh from the new direction
        XCTAssertEqual(acc.add(-10), -10)
        XCTAssertEqual(acc.formattedLabel, "-10 秒")

        XCTAssertEqual(acc.add(-15), -25)
        XCTAssertEqual(acc.formattedLabel, "-25 秒")

        acc.reset()
        XCTAssertEqual(acc.totalSeconds, 0)
    }

    func testSystemMediaMetadataBuildsMovieEpisodeAndLocalPayloads() {
        let movie = JellyfinItem(
            id: "m1",
            name: "奥德赛",
            type: "Movie",
            productionYear: 2026,
            runTimeTicks: 7_200 * 10_000_000,
            genres: ["史诗", "冒险", "剧情"]
        )
        let movieMeta = SystemMediaMetadata.build(
            title: "奥德赛",
            item: movie,
            position: 1200,
            duration: 7200,
            paused: false,
            ended: false,
            playbackSpeed: "1.25",
            hasPrevious: false,
            hasNext: false
        )
        XCTAssertEqual(movieMeta.title, "奥德赛")
        XCTAssertEqual(movieMeta.artist, "2026 · 史诗 / 冒险")
        XCTAssertEqual(movieMeta.duration, 7200)
        XCTAssertEqual(movieMeta.elapsedTime, 1200)
        XCTAssertEqual(movieMeta.playbackRate, 1.25, accuracy: 0.001)
        XCTAssertTrue(movieMeta.isPlaying)
        XCTAssertFalse(movieMeta.canSkipPrevious)
        XCTAssertFalse(movieMeta.canSkipNext)

        let episode = JellyfinItem(
            id: "e2",
            name: "恐龙先生弄丢了",
            type: "Episode",
            seriesName: "小猪佩奇",
            indexNumber: 2,
            parentIndexNumber: 1
        )
        let pausedEpisodeMeta = SystemMediaMetadata.build(
            title: "小猪佩奇 · S1 E2 · 恐龙先生弄丢了",
            item: episode,
            position: 999,
            duration: 300,
            paused: true,
            ended: false,
            playbackSpeed: "2",
            hasPrevious: true,
            hasNext: true
        )
        XCTAssertEqual(pausedEpisodeMeta.title, "小猪佩奇 · S1E02")
        XCTAssertEqual(pausedEpisodeMeta.artist, "恐龙先生弄丢了")
        XCTAssertEqual(pausedEpisodeMeta.albumTitle, "小猪佩奇")
        XCTAssertEqual(pausedEpisodeMeta.elapsedTime, 300) // clamped to duration
        XCTAssertEqual(pausedEpisodeMeta.playbackRate, 0)
        XCTAssertFalse(pausedEpisodeMeta.isPlaying)
        XCTAssertTrue(pausedEpisodeMeta.canSkipPrevious)
        XCTAssertTrue(pausedEpisodeMeta.canSkipNext)

        let localMeta = SystemMediaMetadata.build(
            title: "DemoClip",
            item: nil,
            position: 42,
            duration: 180,
            paused: false,
            ended: false,
            playbackSpeed: "2",
            hasPrevious: false,
            hasNext: false
        )
        XCTAssertEqual(localMeta.title, "DemoClip")
        XCTAssertEqual(localMeta.artist, "本地文件")
        XCTAssertEqual(localMeta.playbackRate, 2.0, accuracy: 0.001)
    }

    func testPersonWorksFilterSeparatesMoviesSeriesAndLocalizesRoles() {
        let movie = JellyfinItem(id: "1", name: "星际穿越", type: "Movie")
        let series = JellyfinItem(id: "2", name: "风骚律师", type: "Series")
        let items = [movie, series]

        XCTAssertEqual(PersonWorksFilter.filter(items, by: .all).map(\.id), ["1", "2"])
        XCTAssertEqual(PersonWorksFilter.filter(items, by: .movies).map(\.id), ["1"])
        XCTAssertEqual(PersonWorksFilter.filter(items, by: .series).map(\.id), ["2"])

        XCTAssertEqual(PersonWorksFilter.localizedRole(type: "Director"), "导演")
        XCTAssertEqual(PersonWorksFilter.localizedRole(type: "Actor"), "演员")
        XCTAssertEqual(PersonWorksFilter.localizedRole(type: "Writer"), "编剧")
        XCTAssertEqual(PersonWorksFilter.localizedRole(type: nil, role: "配音"), "配音")
    }

    func testSystemMediaArtworkRequestHandlerExecutesSafelyOnBackgroundQueue() throws {
        let image = NSImage(size: CGSize(width: 64, height: 64))
        image.lockFocus()
        NSColor.white.setFill()
        NSBezierPath.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        image.unlockFocus()
        let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        nonisolated(unsafe) let artwork = try XCTUnwrap(
            SystemMediaController.makeNonisolatedArtwork(size: image.size, cgImage: cgImage, tiffData: image.tiffRepresentation)
        )

        let done = expectation(description: "MPMediaItemArtwork handler executes off main queue without Swift 6 isolation trap")
        DispatchQueue(label: "vesper.test.mediaplayer.accessQueue").async {
            let rendered = artwork.image(at: CGSize(width: 64, height: 64))
            XCTAssertNotNil(rendered)
            XCTAssertEqual(rendered?.size, CGSize(width: 64, height: 64))
            done.fulfill()
        }
        wait(for: [done], timeout: 2.0)
    }

    func testDroppedFileURLLoaderExecutesSafelyOffMainThread() {
        let sampleURL = URL(fileURLWithPath: "/tmp/vesper-drop-test.srt")
        let provider = NSItemProvider(item: sampleURL as NSURL, typeIdentifier: UTType.fileURL.identifier)
        let loaded = expectation(description: "NSItemProvider background callback hops cleanly to MainActor")

        PlayerView.loadDroppedFileURL(from: provider) { url in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(url.standardizedFileURL, sampleURL.standardizedFileURL)
            loaded.fulfill()
        }
        wait(for: [loaded], timeout: 2.0)
    }

    func testVesperMetalLayerEDRToggleFromBackgroundQueueCompletesWithoutDeadlock() {
        let layer = VesperMetalLayer()
        let bgFinished = expectation(description: "Background EDR setter returns immediately without blocking on main queue")
        DispatchQueue(label: "vesper.test.mpv.vo").async {
            layer.wantsExtendedDynamicRangeContent = true
            bgFinished.fulfill()
        }
        // Intentionally wait synchronously on main thread; DispatchQueue.main.sync would deadlock here!
        wait(for: [bgFinished], timeout: 2.0)

        let settled = expectation(description: "Main queue applies EDR toggle asynchronously")
        DispatchQueue.main.async {
            XCTAssertTrue(layer.wantsExtendedDynamicRangeContent)
            settled.fulfill()
        }
        wait(for: [settled], timeout: 2.0)
    }

    @MainActor
    func testUnmuteFromZeroVolumeRestoresAudibleLevel() {
        let suiteName = "vesper.test.mute.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let session = PlaybackSession(defaults: defaults)
        session.volume(0)
        session.toggleMute() // mute
        XCTAssertTrue(session.muted)

        session.toggleMute() // unmute while volumeLevel == 0
        XCTAssertFalse(session.muted)
        XCTAssertEqual(session.volumeLevel, 50, accuracy: 0.01)
    }

    func testDefaultSeekStepMatchesBottom15SecondButtons() {
        XCTAssertEqual(PlaybackLogic.defaultSeekStep, 15)
        XCTAssertEqual(PlaybackLogic.coarseSeekStep, 30)
        XCTAssertNotEqual(PlaybackLogic.SeekDirection.backward, PlaybackLogic.SeekDirection.forward)
    }

    func testLoadTransitionStateBlocksStaleMovieEventsUntilNewFrameRenders() {
        var state = PlaybackLogic.LoadTransitionState()
        state.beginLoad()

        // Stale events from previous Movie A before START_FILE must be completely ignored
        XCTAssertFalse(state.handleFileLoaded())
        XCTAssertFalse(state.handleVideoReconfig())
        XCTAssertFalse(state.handlePlaybackRestart())
        XCTAssertFalse(state.matchesActiveFile(playlistEntryID: 1))
        XCTAssertFalse(state.videoReady)

        // New Movie B begins loading with playlist_entry_id = 2
        state.handleStartFile(playlistEntryID: 2)
        XCTAssertFalse(state.matchesActiveFile(playlistEntryID: 1)) // old movie END_FILE ignored
        XCTAssertTrue(state.matchesActiveFile(playlistEntryID: 2))

        // FILE_LOADED + PLAYBACK_RESTART without VIDEO_RECONFIG is not ready yet
        XCTAssertTrue(state.handleFileLoaded())
        XCTAssertTrue(state.handlePlaybackRestart())
        XCTAssertFalse(state.evaluateVideoReady(
            hasVideoTrack: true, voConfigured: true, seeking: false,
            pausedForCache: false, coreIdle: false, position: 315.0, nowSeconds: 10.0
        ))

        // VIDEO_RECONFIG arrives, but still seeking initial resume offset -> not ready
        XCTAssertTrue(state.handleVideoReconfig())
        XCTAssertFalse(state.evaluateVideoReady(
            hasVideoTrack: true, voConfigured: true, seeking: true,
            pausedForCache: false, coreIdle: false, position: 315.0, nowSeconds: 10.05
        ))

        // First post-seek sample records baseline; still waits for real frame advance or settle
        XCTAssertFalse(state.evaluateVideoReady(
            hasVideoTrack: true, voConfigured: true, seeking: false,
            pausedForCache: false, coreIdle: false, position: 315.0, nowSeconds: 10.10
        ))
        XCTAssertFalse(state.videoReady)

        // Once position advances (proof Movie B rendered live frames), video becomes ready
        XCTAssertTrue(state.evaluateVideoReady(
            hasVideoTrack: true, voConfigured: true, seeking: false,
            pausedForCache: false, coreIdle: false, position: 315.04, nowSeconds: 10.14
        ))
        XCTAssertTrue(state.videoReady)
    }

    func testLoadTransitionStateSettleTimerUnblocksStillOrSlowStartFrames() {
        var state = PlaybackLogic.LoadTransitionState()
        state.beginLoad()
        state.handleStartFile(playlistEntryID: 5)
        state.handleFileLoaded()
        state.handleVideoReconfig()
        state.handlePlaybackRestart()

        XCTAssertFalse(state.evaluateVideoReady(
            hasVideoTrack: true, voConfigured: true, seeking: false,
            pausedForCache: false, coreIdle: false, position: 0.0, nowSeconds: 20.0
        ))
        XCTAssertFalse(state.evaluateVideoReady(
            hasVideoTrack: true, voConfigured: true, seeking: false,
            pausedForCache: false, coreIdle: false, position: 0.0, nowSeconds: 20.05
        ))
        XCTAssertTrue(state.evaluateVideoReady(
            hasVideoTrack: true, voConfigured: true, seeking: false,
            pausedForCache: false, coreIdle: false, position: 0.0, nowSeconds: 20.15
        ))
    }

    func testFormatProgressTooltipKeepsCompactTimeAndTruncatesLongChapters() {
        XCTAssertEqual(PlaybackLogic.formatProgressTooltip(timeText: "1:10:19", chapterTitle: nil), "1:10:19")
        XCTAssertEqual(PlaybackLogic.formatProgressTooltip(timeText: "1:10:19", chapterTitle: "   "), "1:10:19")
        XCTAssertEqual(PlaybackLogic.formatProgressTooltip(timeText: "1:10:19", chapterTitle: "Opening"), "1:10:19 · Opening")
        XCTAssertEqual(
            PlaybackLogic.formatProgressTooltip(timeText: "1:10:19", chapterTitle: "这是一个非常非常长的章节标题用于验证截断逻辑", maxChapterCharacters: 10),
            "1:10:19 · 这是一个非常非常长的…"
        )
    }

    func testOSDAutoHidePolicyUsesLongerIdleGraceOnControlsAndBlocksActiveInteractions() {
        XCTAssertEqual(
            PlaybackLogic.OSDAutoHidePolicy.hideDelayMs(hoveringControls: false, hoveringTopBar: false, volumePopoverVisible: false),
            PlaybackLogic.OSDAutoHidePolicy.canvasIdleDelayMs
        )
        XCTAssertEqual(
            PlaybackLogic.OSDAutoHidePolicy.hideDelayMs(hoveringControls: true, hoveringTopBar: false, volumePopoverVisible: false),
            PlaybackLogic.OSDAutoHidePolicy.controlsIdleDelayMs
        )
        XCTAssertEqual(
            PlaybackLogic.OSDAutoHidePolicy.hideDelayMs(hoveringControls: false, hoveringTopBar: true, volumePopoverVisible: false),
            PlaybackLogic.OSDAutoHidePolicy.controlsIdleDelayMs
        )
        XCTAssertGreaterThan(
            PlaybackLogic.OSDAutoHidePolicy.controlsIdleDelayMs,
            PlaybackLogic.OSDAutoHidePolicy.canvasIdleDelayMs
        )

        XCTAssertTrue(PlaybackLogic.OSDAutoHidePolicy.canAutoHide(seeking: false, volumeDragging: false, hasActivePopover: false))
        XCTAssertFalse(PlaybackLogic.OSDAutoHidePolicy.canAutoHide(seeking: true, volumeDragging: false, hasActivePopover: false))
        XCTAssertFalse(PlaybackLogic.OSDAutoHidePolicy.canAutoHide(seeking: false, volumeDragging: true, hasActivePopover: false))
        XCTAssertFalse(PlaybackLogic.OSDAutoHidePolicy.canAutoHide(seeking: false, volumeDragging: false, hasActivePopover: true))
    }
}

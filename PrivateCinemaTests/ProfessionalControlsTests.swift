import AppKit
import Foundation
import XCTest
@testable import Vesper

final class ProfessionalControlsTests: XCTestCase {
    func testIntroDoesNotLoopAfterManualSeekBackAndResetsPerEpisode() {
        var controls = PlaybackControls()
        let segment = PlaybackLogic.SkipSegment(kind: .intro, start: 5, end: 90)
        func step(_ automatic: Bool = true) -> PlaybackControls.SegmentAction {
            controls.segmentAction(segment, automatic: automatic, autoIntro: true, outroNext: false, isEpisode: true, hasNext: true)
        }
        XCTAssertEqual(step(), .seek(90))
        XCTAssertEqual(step(), .none)
        XCTAssertEqual(step(false), .seek(90))
        XCTAssertEqual(step(), .none)
        controls.resetItem()
        XCTAssertEqual(step(), .seek(90))
    }

    func testOutroOnlyContinuesEpisodesWithNextEpisode() {
        var controls = PlaybackControls()
        let segment = PlaybackLogic.SkipSegment(kind: .outro, start: 900, end: 960)
        XCTAssertEqual(controls.segmentAction(segment, automatic: true, autoIntro: false, outroNext: true, isEpisode: true, hasNext: true), .next)
        controls.resetItem()
        XCTAssertEqual(controls.segmentAction(segment, automatic: false, autoIntro: false, outroNext: false, isEpisode: true, hasNext: true), .next)
        for (episode, next) in [(false, true), (true, false), (false, false)] {
            controls.resetItem()
            XCTAssertEqual(controls.segmentAction(segment, automatic: true, autoIntro: false, outroNext: true, isEpisode: episode, hasNext: next), .none)
            XCTAssertEqual(controls.segmentAction(segment, automatic: false, autoIntro: false, outroNext: true, isEpisode: episode, hasNext: next), .seek(960))
        }
    }

    func testLifecycleMatrixPreservesAudioWithinAppAndResetsSubtitlePerItem() {
        var controls = PlaybackControls()
        controls.subtitleDelay = 2
        controls.audioDelay = 0.15
        controls.resetItem()
        XCTAssertEqual(controls.subtitleDelay, 0)
        XCTAssertEqual(controls.audioDelay, 0.15)
        XCTAssertEqual(PlaybackControls().audioDelay, 0)
    }

    @MainActor func testMinimizePreservesItemControlsWhileCloseResetsSubtitleDelay() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let player = PlaybackSession(defaults: defaults)
        defer { player.close(); player.surface.shutdown() }
        player.isPresented = true
        player.setSubtitleDelay(0.4)
        player.setAudioDelay(0.15)
        player.minimize()
        XCTAssertFalse(player.isPresented)
        XCTAssertEqual(player.controls.subtitleDelay, 0.4, accuracy: 0.001)
        XCTAssertEqual(player.controls.audioDelay, 0.15, accuracy: 0.001)
        player.close()
        XCTAssertEqual(player.controls.subtitleDelay, 0)
        XCTAssertEqual(player.controls.audioDelay, 0.15, accuracy: 0.001)
    }

    @MainActor func testIdenticalControlNoticesEmitDistinctEvents() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let player = PlaybackSession(defaults: defaults)
        defer { player.close(); player.surface.shutdown() }
        player.showControlNotice("已自动跳过片头")
        let first = try XCTUnwrap(player.controlNotice)
        player.showControlNotice("已自动跳过片头")
        let second = try XCTUnwrap(player.controlNotice)
        XCTAssertEqual(first.text, second.text)
        XCTAssertNotEqual(first, second)
    }

    @MainActor func testConfigurationPersistsNewOptInsAndExcludesCredentials() throws {
        let config = VesperConfiguration(
            policy: .direct,
            autoSkipIntro: true,
            skipOutroToNext: true,
            onlineSubtitleSearchEnabled: true
        )
        let encoded = try JSONEncoder().encode(config)
        let decoded = try VesperConfiguration.decode(from: encoded)
        XCTAssertTrue(decoded.autoSkipIntro)
        XCTAssertTrue(decoded.skipOutroToNext)
        XCTAssertTrue(decoded.onlineSubtitleSearchEnabled)
        let legacy = try VesperConfiguration.decode(from: Data("{\"version\":1,\"policy\":\"direct\"}".utf8))
        XCTAssertFalse(legacy.autoSkipIntro)
        XCTAssertFalse(legacy.skipOutroToNext)
        XCTAssertFalse(legacy.onlineSubtitleSearchEnabled)
        let json = try XCTUnwrap(String(data: encoded, encoding: .utf8)).lowercased()
        for secret in ["apikey", "api_key", "token", "password", "opensubtitles"] { XCTAssertFalse(json.contains(secret)) }
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let player = PlaybackSession(defaults: defaults)
        defer { player.close(); player.surface.shutdown() }
        XCTAssertFalse(player.autoSkipIntro)
        XCTAssertFalse(player.skipOutroToNext)
        player.autoSkipIntro = true
        player.skipOutroToNext = true
        XCTAssertTrue(defaults.bool(forKey: "autoSkipIntro"))
        XCTAssertTrue(defaults.bool(forKey: "skipOutroToNext"))
    }

    func testScreenshotNamesAreSafeUniqueAndPreservePNGExtension() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try ScreenshotFile.reserve(title: "../unsafe:/title\n", position: 3661, directory: root)
        let second = try ScreenshotFile.reserve(title: "../unsafe:/title\n", position: 3661, directory: root)
        XCTAssertEqual(first.deletingLastPathComponent().path, root.path)
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(first.lastPathComponent.contains("01-01-01"))
        XCTAssertEqual(first.pathExtension, "png")
    }

    func testPausingDuringLoadCanPresentTheDecodedStillFrame() {
        var state = PlaybackLogic.LoadTransitionState()
        state.beginLoad()
        state.handleStartFile(playlistEntryID: 1)
        state.handleFileLoaded()
        state.handleVideoReconfig()
        state.handlePlaybackRestart()
        XCTAssertFalse(state.evaluateVideoReady(hasVideoTrack: true, voConfigured: true, seeking: false,
                                                pausedForCache: false, coreIdle: true, paused: true, position: 0, nowSeconds: 10))
        XCTAssertTrue(state.evaluateVideoReady(hasVideoTrack: true, voConfigured: true, seeking: false,
                                               pausedForCache: false, coreIdle: true, paused: true, position: 0, nowSeconds: 10.2))
    }
}

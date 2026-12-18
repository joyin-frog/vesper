import Foundation
import Libmpv
import XCTest
@testable import Vesper

final class PlaybackExcellenceV101Tests: XCTestCase {

    // MARK: - Pillar 1: Fast Startup & PlaybackInfo Cache

    func testCoreInitOptionsEnablePersistentConnectionsShaderCacheAndFastProbe() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vesper-cache-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let dirs = PlaybackTuning.CacheDirectories(
            shaderCachePath: tempDir.appendingPathComponent("shaders").path,
            iccCachePath: tempDir.appendingPathComponent("icc").path
        )

        let options = Dictionary(uniqueKeysWithValues: PlaybackTuning.coreInitOptions(cacheDirs: dirs))
        XCTAssertEqual(options["gpu-shader-cache"], "yes")
        XCTAssertEqual(options["gpu-shader-cache-dir"], dirs.shaderCachePath)
        XCTAssertEqual(options["cache-pause-initial"], "no")
        XCTAssertEqual(options["demuxer-donate-buffer"], "yes")
        XCTAssertEqual(options["demuxer-mkv-subtitle-preroll"], "yes")
        XCTAssertEqual(options["demuxer-mkv-probe-start-time"], "yes")
        XCTAssertEqual(options["hr-seek"], "no")
        XCTAssertEqual(options["stream-buffer-size"], "256KiB")

        let lavf = options["stream-lavf-o"] ?? ""
        XCTAssertTrue(lavf.contains("max_redirects=0"))
        XCTAssertTrue(lavf.contains("reconnect=1"))
        XCTAssertTrue(lavf.contains("reconnect_on_http_error="))
        XCTAssertFalse(lavf.contains("multiple_requests=1"), "multiple_requests=1 breaks MKV range seeks over HTTPS CONNECT proxies")
    }

    func testPlaybackInfoCacheHitsWithinTTLAndIsolatesAccountsAndEvictsOldest() async {
        let cache = PlaybackInfoCache(maxEntries: 2)
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        let infoA = PlaybackInfo(mediaSources: nil, playSessionId: "sess-A", errorCode: nil)
        let infoB = PlaybackInfo(mediaSources: nil, playSessionId: "sess-B", errorCode: nil)
        let infoC = PlaybackInfo(mediaSources: nil, playSessionId: "sess-C", errorCode: nil)

        let keyA = PlaybackInfoCache.Key(server: "https://nas.test", userID: "u1", itemID: "m1", policy: .direct, sourceID: nil)
        let keyB = PlaybackInfoCache.Key(server: "https://nas.test", userID: "u2", itemID: "m1", policy: .direct, sourceID: nil)
        let keyC = PlaybackInfoCache.Key(server: "https://nas.test", userID: "u1", itemID: "m2", policy: .remux, sourceID: nil)

        await cache.set(infoA, for: keyA, now: now)
        await cache.set(infoB, for: keyB, now: now.addingTimeInterval(5))

        // Account isolation & valid TTL hit
        let hitA = await cache.get(keyA, now: now.addingTimeInterval(20))
        let hitB = await cache.get(keyB, now: now.addingTimeInterval(20))
        XCTAssertEqual(hitA?.playSessionId, "sess-A")
        XCTAssertEqual(hitB?.playSessionId, "sess-B")

        // Expiration past TTL
        let expiredA = await cache.get(keyA, now: now.addingTimeInterval(PlaybackInfoCache.defaultTTL + 1))
        XCTAssertNil(expiredA)

        // Eviction when exceeding maxEntries
        await cache.set(infoA, for: keyA, now: now)
        await cache.set(infoB, for: keyB, now: now.addingTimeInterval(1))
        await cache.set(infoC, for: keyC, now: now.addingTimeInterval(2))
        let evictedA = await cache.get(keyA, now: now.addingTimeInterval(3))
        let retainedC = await cache.get(keyC, now: now.addingTimeInterval(3))
        XCTAssertNil(evictedA)
        XCTAssertEqual(retainedC?.playSessionId, "sess-C")

        // Invalidate single account leaves other account untouched
        await cache.invalidate(server: "https://nas.test", userID: "u1")
        let afterInvalidateC = await cache.get(keyC, now: now.addingTimeInterval(3))
        let afterInvalidateB = await cache.get(keyB, now: now.addingTimeInterval(3))
        XCTAssertNil(afterInvalidateC)
        XCTAssertEqual(afterInvalidateB?.playSessionId, "sess-B")
    }

    // MARK: - Pillar 2: Silky-Smooth Seeking & Coalescing

    func testResolveSeekChoosesExactInCacheOrLocalAndKeyframesOutOfCacheRemote() {
        let cache = PlaybackTuning.CacheWindow(start: 100, end: 260)

        // Remote interactive seek inside RAM cache -> frame-accurate exact
        let cachedHit = PlaybackTuning.resolveSeek(
            target: 180, duration: 3600, intent: .interactive, isLocalFile: false, cacheWindow: cache
        )
        XCTAssertEqual(cachedHit.precision, .exact)
        XCTAssertTrue(cachedHit.usedCacheHit)
        XCTAssertEqual(cachedHit.target, 180)

        // Remote interactive seek outside RAM cache -> fast keyframe lock (no GOP decode freeze)
        let remoteMiss = PlaybackTuning.resolveSeek(
            target: 1800, duration: 3600, intent: .interactive, isLocalFile: false, cacheWindow: cache
        )
        XCTAssertEqual(remoteMiss.precision, .keyframes)
        XCTAssertFalse(remoteMiss.usedCacheHit)

        // Local file interactive seek -> exact
        let localSeek = PlaybackTuning.resolveSeek(
            target: 1800, duration: 3600, intent: .interactive, isLocalFile: true, cacheWindow: nil
        )
        XCTAssertEqual(localSeek.precision, .exact)

        // Structural jump (Intro/Outro/Chapter) -> always exact
        let preciseSeek = PlaybackTuning.resolveSeek(
            target: 1800, duration: 3600, intent: .precise, isLocalFile: false, cacheWindow: nil
        )
        XCTAssertEqual(preciseSeek.precision, .exact)

        // Live scrub preview -> always keyframes
        let scrub = PlaybackTuning.resolveSeek(
            target: 180, duration: 3600, intent: .scrubPreview, isLocalFile: true, cacheWindow: cache
        )
        XCTAssertEqual(scrub.precision, .keyframes)

        // Clamping out-of-range / NaN targets
        XCTAssertEqual(
            PlaybackTuning.resolveSeek(target: -20, duration: 500, intent: .interactive, isLocalFile: true, cacheWindow: nil).target,
            0
        )
        XCTAssertEqual(
            PlaybackTuning.resolveSeek(target: 999, duration: 500, intent: .interactive, isLocalFile: true, cacheWindow: nil).target,
            500
        )
        XCTAssertEqual(
            PlaybackTuning.resolveSeek(target: .nan, duration: 500, intent: .interactive, isLocalFile: true, cacheWindow: nil).target,
            0
        )
    }

    func testSeekCoalescerDropsStaleIntermediateSeeksAndDispatchesLatest() {
        var coalescer = PlaybackTuning.SeekCoalescer()

        let d1 = PlaybackTuning.SeekDecision(target: 100, precision: .keyframes, usedCacheHit: false)
        let d2 = PlaybackTuning.SeekDecision(target: 200, precision: .keyframes, usedCacheHit: false)
        let d3 = PlaybackTuning.SeekDecision(target: 350, precision: .exact, usedCacheHit: true)

        let first = coalescer.enqueue(d1)
        XCTAssertEqual(first.dispatchNow, d1)
        XCTAssertTrue(coalescer.inFlight)

        // Rapid follow-ups while d1 is in-flight must NOT dispatch immediately; latest wins.
        let second = coalescer.enqueue(d2)
        XCTAssertNil(second.dispatchNow)
        let third = coalescer.enqueue(d3)
        XCTAssertNil(third.dispatchNow)
        XCTAssertGreaterThan(third.revision, second.revision)

        // Completing d1 immediately dispatches d3 (skipping stale d2 completely)
        let next = coalescer.completeInFlight()
        XCTAssertEqual(next, d3)
        XCTAssertTrue(coalescer.inFlight)

        // Completing d3 returns nil and marks idle
        XCTAssertNil(coalescer.completeInFlight())
        XCTAssertFalse(coalescer.inFlight)
    }

    // MARK: - Pillar 3: Anti-Purple Color Pipeline & Dolby Vision Protection

    func testColorPipelineDisablesHDRHintOnSDRDisplaysAndEnablesOnEDRDisplays() {
        let sdrDisplay = ColorPipeline.DisplayCapability(potentialEDRHeadroom: 1.0, currentEDRHeadroom: 1.0)
        let xdrDisplay = ColorPipeline.DisplayCapability(potentialEDRHeadroom: 2.0, currentEDRHeadroom: 1.6)

        let onSDR = ColorPipeline.resolveEngineConfiguration(hdrPassthroughPreference: true, display: sdrDisplay)
        XCTAssertFalse(onSDR.targetColorspaceHint, "Never force target-colorspace-hint=yes on an SDR monitor")
        XCTAssertEqual(onSDR.toneMapping, "spline")
        XCTAssertEqual(onSDR.gamutMappingMode, "perceptual")
        XCTAssertEqual(onSDR.ditherDepth, "auto")
        XCTAssertEqual(onSDR.inverseToneMapping, "no")

        let onXDR = ColorPipeline.resolveEngineConfiguration(hdrPassthroughPreference: true, display: xdrDisplay)
        XCTAssertTrue(onXDR.targetColorspaceHint)
        let xdrOpts = Dictionary(uniqueKeysWithValues: onXDR.mpvOptions)
        XCTAssertEqual(xdrOpts["target-colorspace-hint-mode"], "source-dynamic")
        XCTAssertEqual(xdrOpts["target-colorspace-hint-strict"], "yes")

        let xdrDisabled = ColorPipeline.resolveEngineConfiguration(hdrPassthroughPreference: false, display: xdrDisplay)
        XCTAssertFalse(xdrDisabled.targetColorspaceHint)
    }

    func testDolbyVisionProfile5DetectionAndCopyBackProtection() throws {
        let dv5JSON = Data("""
        {
          "Id": "s1",
          "MediaStreams": [
            { "Index": 0, "Type": "Video", "Codec": "hevc", "VideoRangeType": "DOVI", "DisplayTitle": "4K HEVC Dolby Vision" }
          ]
        }
        """.utf8)
        let dv8JSON = Data("""
        {
          "Id": "s2",
          "MediaStreams": [
            { "Index": 0, "Type": "Video", "Codec": "hevc", "VideoRangeType": "DOVIWithHDR10", "DisplayTitle": "4K HEVC DV HDR10" }
          ]
        }
        """.utf8)
        let sdrJSON = Data("""
        {
          "Id": "s3",
          "MediaStreams": [
            { "Index": 0, "Type": "Video", "Codec": "h264", "VideoRangeType": "SDR" }
          ]
        }
        """.utf8)

        let decoder = JellyfinClient.makeDecoder()
        let dv5Source = try decoder.decode(MediaSource.self, from: dv5JSON)
        let dv8Source = try decoder.decode(MediaSource.self, from: dv8JSON)
        let sdrSource = try decoder.decode(MediaSource.self, from: sdrJSON)

        let dv5Hint = ColorPipeline.SourceColorHint.detect(from: dv5Source)
        XCTAssertTrue(dv5Hint.isDolbyVision)
        XCTAssertTrue(dv5Hint.isProfile5Likely)
        XCTAssertEqual(ColorPipeline.preferredHWDec(mode: .auto, sourceHint: dv5Hint), "videotoolbox-copy")
        XCTAssertEqual(ColorPipeline.preferredHWDec(mode: .zeroCopy, sourceHint: dv5Hint), "videotoolbox")

        let dv8Hint = ColorPipeline.SourceColorHint.detect(from: dv8Source)
        XCTAssertTrue(dv8Hint.isDolbyVision)
        XCTAssertFalse(dv8Hint.isProfile5Likely)
        XCTAssertEqual(ColorPipeline.preferredHWDec(mode: .auto, sourceHint: dv8Hint), "videotoolbox")
        XCTAssertEqual(ColorPipeline.preferredHWDec(mode: .safeCopy, sourceHint: dv8Hint), "videotoolbox-copy")

        let sdrHint = ColorPipeline.SourceColorHint.detect(from: sdrSource)
        XCTAssertFalse(sdrHint.isDolbyVision)
        XCTAssertEqual(ColorPipeline.preferredHWDec(mode: .safeCopy, sourceHint: sdrHint), "videotoolbox")

        // Runtime safeguard: Profile 5 switches to videotoolbox-copy, Profile 8 stays zero-copy under .auto
        XCTAssertEqual(
            ColorPipeline.runtimeHWDecOverrideIfNeeded(
                mode: .auto, currentHWDec: "videotoolbox", dolbyVisionProfile: 5, colorMatrix: "dolbyvision"
            ),
            "videotoolbox-copy"
        )
        XCTAssertNil(
            ColorPipeline.runtimeHWDecOverrideIfNeeded(
                mode: .auto, currentHWDec: "videotoolbox", dolbyVisionProfile: 8, colorMatrix: "dolbyvision"
            ),
            "Profile 8 has HDR10 compatibility and must stay zero-copy under .auto"
        )
        XCTAssertEqual(
            ColorPipeline.runtimeHWDecOverrideIfNeeded(
                mode: .safeCopy, currentHWDec: "videotoolbox", dolbyVisionProfile: 8, colorMatrix: "dolbyvision"
            ),
            "videotoolbox-copy"
        )
        XCTAssertNil(
            ColorPipeline.runtimeHWDecOverrideIfNeeded(
                mode: .auto, currentHWDec: "videotoolbox-copy", dolbyVisionProfile: 5, colorMatrix: "dolbyvision"
            )
        )
        XCTAssertNil(
            ColorPipeline.runtimeHWDecOverrideIfNeeded(
                mode: .zeroCopy, currentHWDec: "videotoolbox", dolbyVisionProfile: 5, colorMatrix: "dolbyvision"
            )
        )
    }

    // MARK: - Pillar 4: Cinema Subtitles, Presets & Configuration Compatibility

    func testSubtitlePresetsAndHDRComfortProduceValidCinemaParameters() {
        for preset in SubtitleStylePreset.allCases {
            let params = SubtitleRenderConfig.Parameters(
                font: "PingFang SC",
                scale: 1.0,
                position: 96,
                preserveASSStyle: true,
                preset: preset,
                hdrComfortWhite: true
            )
            let props = Dictionary(uniqueKeysWithValues: SubtitleRenderConfig.propertyUpdates(for: params))
            XCTAssertEqual(props["sub-hdr-peak"], "203")
            XCTAssertEqual(props["sub-ass-override"], "no")
            XCTAssertEqual(props["sub-font"], "PingFang SC")
            XCTAssertEqual(props["sub-border-style"], "outline-and-shadow")
        }

        let forced = SubtitleRenderConfig.Parameters(
            font: "Hiragino Sans GB",
            scale: 1.25,
            position: 90,
            preserveASSStyle: false,
            preset: .warmGold,
            hdrComfortWhite: false
        )
        let forcedProps = Dictionary(uniqueKeysWithValues: SubtitleRenderConfig.propertyUpdates(for: forced))
        XCTAssertEqual(forcedProps["sub-ass-override"], "force")
        XCTAssertEqual(forcedProps["sub-hdr-peak"], "1000")
        XCTAssertEqual(forcedProps["image-subs-hdr-peak"], "video")
    }

    @MainActor
    func testV101PreferencesPersistResetAndRoundTripConfiguration() throws {
        let domain = "Vesper-V101-Prefs-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }

        let session = PlaybackSession(defaults: defaults)
        XCTAssertEqual(session.dolbyVisionMode, .auto)
        XCTAssertEqual(session.subtitleStylePreset, .cinema)
        XCTAssertTrue(session.subtitleHDRComfort)

        session.dolbyVisionMode = .safeCopy
        session.subtitleStylePreset = .warmGold
        session.subtitleHDRComfort = false

        let restored = PlaybackSession(defaults: defaults)
        XCTAssertEqual(restored.dolbyVisionMode, .safeCopy)
        XCTAssertEqual(restored.subtitleStylePreset, .warmGold)
        XCTAssertFalse(restored.subtitleHDRComfort)

        restored.resetSubtitleAppearance()
        XCTAssertEqual(restored.subtitleStylePreset, .cinema)
        XCTAssertTrue(restored.subtitleHDRComfort)

        let config = VesperConfiguration(
            policy: .direct,
            dolbyVisionMode: .safeCopy,
            subtitleFont: "Hiragino Sans GB",
            subtitleStylePreset: .warmGold,
            subtitleHDRComfort: false
        )
        let encoded = try JSONEncoder().encode(config)
        let decoded = try VesperConfiguration.decode(from: encoded)
        XCTAssertEqual(decoded, config)

        // Legacy v1.0.0 payload without new keys decodes cleanly with v1.0.1 defaults
        let legacyJSON = Data(#"{"version":1,"policy":"direct"}"#.utf8)
        let legacyDecoded = try VesperConfiguration.decode(from: legacyJSON)
        XCTAssertEqual(legacyDecoded.dolbyVisionMode, .auto)
        XCTAssertEqual(legacyDecoded.subtitleStylePreset, .cinema)
        XCTAssertTrue(legacyDecoded.subtitleHDRComfort)
    }

    // MARK: - Live Bundled Libmpv 0.41.0 Option Acceptance Verification

    func testBundledLibmpvAcceptsEveryV101InitAndSubtitleOption() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vesper-mpv-verify-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cacheDirs = PlaybackTuning.CacheDirectories(
            shaderCachePath: tempDir.appendingPathComponent("shaders").path,
            iccCachePath: tempDir.appendingPathComponent("icc").path
        )

        let handle = try XCTUnwrap(mpv_create(), "mpv_create() must succeed")
        defer { mpv_terminate_destroy(handle) }

        XCTAssertGreaterThanOrEqual(mpv_set_option_string(handle, "config", "no"), 0)
        XCTAssertGreaterThanOrEqual(mpv_set_option_string(handle, "vo", "null"), 0)
        XCTAssertGreaterThanOrEqual(mpv_set_option_string(handle, "ao", "null"), 0)

        for (key, value) in PlaybackTuning.coreInitOptions(cacheDirs: cacheDirs) {
            let status = mpv_set_option_string(handle, key, value)
            XCTAssertGreaterThanOrEqual(
                status, 0,
                "Libmpv rejected coreInitOption \(key)=\(value): \(mpv_error_string(status).map { String(cString: $0) } ?? "\(status)")"
            )
        }

        let xdrConfig = ColorPipeline.resolveEngineConfiguration(
            hdrPassthroughPreference: true,
            display: ColorPipeline.DisplayCapability(potentialEDRHeadroom: 2.0, currentEDRHeadroom: 1.5)
        )
        for (key, value) in xdrConfig.mpvOptions {
            let status = mpv_set_option_string(handle, key, value)
            XCTAssertGreaterThanOrEqual(
                status, 0,
                "Libmpv rejected color option \(key)=\(value): \(mpv_error_string(status).map { String(cString: $0) } ?? "\(status)")"
            )
        }

        for (key, value) in SubtitleRenderConfig.baseInitOptions {
            let status = mpv_set_option_string(handle, key, value)
            XCTAssertGreaterThanOrEqual(
                status, 0,
                "Libmpv rejected base subtitle option \(key)=\(value): \(mpv_error_string(status).map { String(cString: $0) } ?? "\(status)")"
            )
        }

        XCTAssertGreaterThanOrEqual(mpv_initialize(handle), 0, "mpv_initialize() must succeed with all v1.0.1 options")

        // Verify live property mutation across every subtitle preset
        for preset in SubtitleStylePreset.allCases {
            let params = SubtitleRenderConfig.Parameters(
                font: "PingFang SC",
                scale: 1.0,
                position: 95,
                preserveASSStyle: true,
                preset: preset,
                hdrComfortWhite: true
            )
            for (key, value) in SubtitleRenderConfig.propertyUpdates(for: params) {
                let status = mpv_set_property_string(handle, key, value)
                XCTAssertGreaterThanOrEqual(
                    status, 0,
                    "Libmpv rejected live subtitle property \(key)=\(value) for preset \(preset.rawValue): \(mpv_error_string(status).map { String(cString: $0) } ?? "\(status)")"
                )
            }
        }
    }
}

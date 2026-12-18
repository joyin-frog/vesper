import CoreGraphics
import Foundation
import Libmpv
import XCTest
@testable import Vesper

final class BilingualAndPGSSubtitleTests: XCTestCase {

    // MARK: - 1. Default Lower Position, Safe Position Bounds & Anti-Clip Margins

    func testPresetsUseLowDefaultMarginAndSafePositionBounds() {
        XCTAssertEqual(SubtitleStylePreset.allCases, [.cinema, .warmGold])
        XCTAssertEqual(SubtitleStylePreset.fromPersistedValue("whiteGold"), .warmGold)
        XCTAssertEqual(SubtitleStylePreset.fromPersistedValue("classicAmber"), .warmGold)
        XCTAssertEqual(SubtitleStylePreset.fromPersistedValue("softShadow"), .cinema)
        XCTAssertEqual(SubtitleStylePreset.fromPersistedValue("translucentBox"), .cinema)
        XCTAssertEqual(SubtitleStylePreset.warmGold.mpvSpec.textColor, "#F2F2D37D")
        XCTAssertEqual(SubtitleStylePreset.warmGold.mpvSpec.secondaryTextColor, "#CCCED4DE")
        for preset in SubtitleStylePreset.allCases {
            XCTAssertLessThanOrEqual(preset.mpvSpec.marginY, 14, "Default marginY should sit neatly near the bottom edge")
            XCTAssertLessThanOrEqual(preset.mpvSpec.fontSize, 39, "Primary cinema font size should stay restrained")
            XCTAssertEqual(preset.mpvSpec.secondaryScaleRatio, 0.74, accuracy: 0.001)
            XCTAssertEqual(preset.mpvSpec.secondaryFontName, "Avenir Next")
            XCTAssertFalse(preset.mpvSpec.secondaryItalic, "Regular English dialogue stays upright")
        }
        // Strictly capped at 100 so subtitles never drop off-screen when OSD auto-hides.
        XCTAssertEqual(SubtitleRenderConfig.clampPosition(112), 100)
        XCTAssertEqual(SubtitleRenderConfig.clampPosition(100), 100)
        XCTAssertEqual(SubtitleRenderConfig.clampPosition(20), SubtitleRenderConfig.minPosition)
        XCTAssertEqual(SubtitleRenderConfig.formattedPositionOffset(100), "默认")
        XCTAssertEqual(SubtitleRenderConfig.formattedPositionOffset(90), "+10%")
    }

    func testAntiClipMarginSolverAdaptsToFullscreenWindowedAndFilledViewports() {
        let drawable = CGSize(width: 2880, height: 1800)
        let scopeLayout = MPVMetalSurface.VideoLayout(
            drawableWidth: 2880,
            drawableHeight: 1800,
            marginLeft: 0,
            marginRight: 0,
            marginTop: 298,
            marginBottom: 298,
            aspect: 2.39
        )

        let disabled = SubtitleRenderConfig.resolveEffectiveMarginBehavior(
            useMarginsPreference: false,
            containerSize: CGSize(width: 1440, height: 900),
            drawableSize: drawable,
            layout: scopeLayout
        )
        XCTAssertFalse(disabled.useMargins)
        XCTAssertEqual(disabled.extraMarginY, 0)
        XCTAssertEqual(disabled.maxSafePosition, 100)

        let fullscreen = SubtitleRenderConfig.resolveEffectiveMarginBehavior(
            useMarginsPreference: true,
            containerSize: CGSize(width: 1440, height: 900),
            drawableSize: drawable,
            layout: scopeLayout
        )
        XCTAssertTrue(fullscreen.useMargins)
        XCTAssertEqual(fullscreen.extraMarginY, 0)
        XCTAssertEqual(fullscreen.maxSafePosition, 100)

        let windowed16x9 = SubtitleRenderConfig.resolveEffectiveMarginBehavior(
            useMarginsPreference: true,
            containerSize: CGSize(width: 1280, height: 720),
            drawableSize: drawable,
            layout: scopeLayout
        )
        XCTAssertTrue(windowed16x9.useMargins)
        XCTAssertGreaterThan(windowed16x9.extraMarginY, 30)
        XCTAssertLessThan(windowed16x9.maxSafePosition, 96, "Must cap sub-pos so PGS and text stay above window bottom")

        let filled = SubtitleRenderConfig.resolveEffectiveMarginBehavior(
            useMarginsPreference: true,
            containerSize: CGSize(width: 844, height: 390),
            drawableSize: drawable,
            layout: scopeLayout,
            fillsViewport: true
        )
        XCTAssertFalse(filled.useMargins)

        let fullFrameLayout = MPVMetalSurface.VideoLayout(
            drawableWidth: 1920,
            drawableHeight: 1080,
            marginLeft: 0,
            marginRight: 0,
            marginTop: 0,
            marginBottom: 0,
            aspect: 16.0 / 9.0
        )
        let noBars = SubtitleRenderConfig.resolveEffectiveMarginBehavior(
            useMarginsPreference: true,
            containerSize: CGSize(width: 1280, height: 720),
            drawableSize: CGSize(width: 1920, height: 1080),
            layout: fullFrameLayout
        )
        XCTAssertFalse(noBars.useMargins)
    }

    // MARK: - 2. Position-Only OSD Shift, Subordinate PGS+Text & Live Libmpv Acceptance

    func testPositionOnlyUpdatesAndSubordinateNativeSecondaryStylingAndLibmpvAcceptance() throws {
        let handle = try XCTUnwrap(mpv_create())
        defer { mpv_terminate_destroy(handle) }
        XCTAssertGreaterThanOrEqual(mpv_set_option_string(handle, "config", "no"), 0)
        XCTAssertGreaterThanOrEqual(mpv_set_option_string(handle, "vo", "null"), 0)
        XCTAssertGreaterThanOrEqual(mpv_set_option_string(handle, "ao", "null"), 0)
        XCTAssertGreaterThanOrEqual(mpv_initialize(handle), 0)

        let subordinateParams = SubtitleRenderConfig.Parameters(
            font: "PingFang SC",
            scale: 1.0,
            position: 100,
            preserveASSStyle: true,
            preset: .cinema,
            hdrComfortWhite: true,
            useMarginsInLetterbox: true,
            effectiveUseMargins: true,
            safeExtraMarginY: 28,
            maxSafePosition: 94,
            bitmapSoften: true,
            bitmapGrayscale: true,
            bilingualLayout: .bottomStacked,
            usingMergedBilingualASS: false,
            nativeSecondaryIsSubordinateText: true
        )

        let posOnly = Dictionary(uniqueKeysWithValues: SubtitleRenderConfig.positionOnlyUpdates(for: subordinateParams))
        XCTAssertEqual(Set(posOnly.keys), ["sub-pos", "secondary-sub-pos"])
        XCTAssertEqual(posOnly["sub-pos"], "94.0")
        XCTAssertEqual(posOnly["secondary-sub-pos"], "88.5")

        let subProps = Dictionary(uniqueKeysWithValues: SubtitleRenderConfig.propertyUpdates(for: subordinateParams))
        XCTAssertEqual(subProps["sub-font"], "Avenir Next")
        XCTAssertEqual(subProps["sub-font-size"], "29")
        XCTAssertEqual(subProps["sub-bold"], "no")
        XCTAssertEqual(subProps["sub-color"], SubtitleStylePreset.cinema.mpvSpec.secondaryTextColor)

        let mergedParams = SubtitleRenderConfig.Parameters(
            font: "Songti SC",
            scale: 1.25,
            position: 94,
            preserveASSStyle: false,
            preset: .warmGold,
            hdrComfortWhite: false,
            useMarginsInLetterbox: false,
            effectiveUseMargins: false,
            safeExtraMarginY: 0,
            bitmapSoften: true,
            bitmapGrayscale: true,
            bilingualLayout: .bottomStacked,
            usingMergedBilingualASS: true
        )

        for params in [subordinateParams, mergedParams] {
            let updates = SubtitleRenderConfig.propertyUpdates(for: params)
            let dict = Dictionary(uniqueKeysWithValues: updates)
            if params.usingMergedBilingualASS {
                XCTAssertEqual(dict["sub-ass-override"], "scale")
            }
            for (key, value) in updates {
                let status = mpv_set_property_string(handle, key, value)
                XCTAssertGreaterThanOrEqual(
                    status, 0,
                    "Libmpv rejected \(key)=\(value): \(mpv_error_string(status).map { String(cString: $0) } ?? "\(status)")"
                )
            }
        }
    }

    // MARK: - 3. Bilingual ASS Parser, Positioned Screen Signs & Zero-Overlap Composer

    func testBilingualMergerParsesSRTVTTAndASSAndPreservesPositionedScreenSigns() {
        let srt = """
        \u{FEFF}1
        00:00:01,000 --> 00:00:04,000
        <i>愿你的刀锋折断。</i>

        2
        00:00:05,500 --> 00:00:07,000
        第二句中文
        """
        let vtt = """
        WEBVTT

        00:00.500 --> 00:03.000 align:middle
        May thy knife chip and shatter.

        00:06.000 --> 00:08.000
        Second English line
        """
        let ass = """
        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.00,0:00:02.50,Default,,0,0,0,,{\\an8\\pos(640,100)}路牌翻译
        Dialogue: 0,0:00:02.00,0:00:03.50,Default,,0,0,0,,普通对话\\N第二行
        Dialogue: 0,0:00:03.00,0:00:04.00,Default,,0,0,0,,{\\p1}m 0 0 l 100 100
        """

        let primaryCues = BilingualSubtitleMerger.parse(text: srt, fileExtension: "srt")
        let secondaryCues = BilingualSubtitleMerger.parse(text: vtt, fileExtension: "vtt")
        let assCues = BilingualSubtitleMerger.parse(text: ass, fileExtension: "ass")

        XCTAssertEqual(primaryCues.count, 2)
        XCTAssertEqual(primaryCues[0].text, "愿你的刀锋折断。")
        XCTAssertEqual(secondaryCues.count, 2)
        XCTAssertEqual(secondaryCues[0].startMs, 500)
        XCTAssertEqual(assCues.count, 2, "Positioned sign must be preserved and \\p1 vector drawing skipped")
        XCTAssertTrue(assCues[0].isPositionedOverlay)
        XCTAssertTrue(assCues[0].text.contains("\\pos(640,100)"))
        XCTAssertFalse(assCues[1].isPositionedOverlay)
        XCTAssertEqual(assCues[1].text, "普通对话\\N第二行")

        let composed = BilingualSubtitleMerger.composeBilingualASS(
            primary: primaryCues,
            secondary: secondaryCues,
            params: SubtitleRenderConfig.Parameters(font: "PingFang SC", scale: 1.0, preset: .cinema)
        )

        XCTAssertTrue(composed.contains("Style: Primary,PingFang SC,39,"))
        XCTAssertTrue(composed.contains("Style: Secondary,Avenir Next,29,"))
        XCTAssertTrue(composed.contains(",0,0,0,0,100,100,"), "Secondary style must be regular upright")
        let overlapLine = composed.components(separatedBy: "\n").first {
            $0.contains("0:00:01.00,0:00:03.00,Primary")
        }
        XCTAssertNotNil(overlapLine)
        if let line = overlapLine,
           let zhRange = line.range(of: "愿你的刀锋折断。"),
           let enRange = line.range(of: "May thy knife chip and shatter.") {
            XCTAssertLessThan(zhRange.lowerBound, enRange.lowerBound, "Primary must always stack above Secondary")
        }

        let composedWithSign = BilingualSubtitleMerger.composeBilingualASS(
            primary: assCues,
            secondary: secondaryCues,
            params: SubtitleRenderConfig.Parameters(font: "PingFang SC", scale: 1.0, preset: .cinema)
        )
        XCTAssertTrue(
            composedWithSign.contains("Dialogue: 1,0:00:01.00,0:00:02.50,Primary,,0,0,0,,{\\an8\\pos(640,100)}路牌翻译"),
            "Positioned ASS screen signs must pass through untouched on layer 1"
        )
        XCTAssertEqual(BilingualSubtitleMerger.mpvColorToASS("#F8F5D77F"), "&H077FD7F5")
    }

    func testMergeSubtitlesHidesSyntheticBilingualTrackAndPreservesUserSelectionBadges() {
        let mpvTracks: [PlaybackLogic.RawSubtitleTrack] = [
            .init(id: "1", title: "简体中文", language: "chi", selected: false, secondarySelected: false, codec: "subrip", externalFilename: nil),
            .init(id: "2", title: "English", language: "eng", selected: false, secondarySelected: false, codec: "subrip", externalFilename: nil),
            .init(id: "3", title: "双语字幕", language: nil, selected: true, secondarySelected: false, codec: "ass",
                  externalFilename: "/tmp/\(BilingualSubtitleMerger.mergedFilenamePrefix)abc.ass")
        ]

        let merged = PlaybackLogic.mergeSubtitles(
            mpvTracks: mpvTracks,
            externalSources: [],
            loadedExternalURLs: [:],
            overriddenPrimaryID: "1",
            overriddenSecondaryID: "2"
        )
        XCTAssertEqual(merged.count, 2, "Synthetic merged bilingual ASS file must stay hidden from user track list")
        XCTAssertTrue(merged[0].selected)
        XCTAssertFalse(merged[0].secondarySelected)
        XCTAssertFalse(merged[1].selected)
        XCTAssertTrue(merged[1].secondarySelected)
    }

    // MARK: - 4. Bilingual Auto-Pairing, Bitmap Compatibility & Series Memory

    func testSecondarySubtitleSelectorAutoPairsAndRespectsSingleTrackBilingualAndBitmapLimits() throws {
        let zhSRT = TrackSelector.SubtitleCandidate(id: "1", title: "简体中文", language: "chi", codec: "subrip", isDefault: true, isForced: false, isSDH: false, isExternal: false)
        let enSRT = TrackSelector.SubtitleCandidate(id: "2", title: "English", language: "eng", codec: "subrip", isDefault: false, isForced: false, isSDH: false, isExternal: false)
        let bilingualSRT = TrackSelector.SubtitleCandidate(id: "3", title: "简英双语", language: "chi", codec: "ass", isDefault: false, isForced: false, isSDH: false, isExternal: false)
        let zhPGS = TrackSelector.SubtitleCandidate(id: "4", title: "简体中文 PGS", language: "chi", codec: "hdmv_pgs_subtitle", isDefault: false, isForced: false, isSDH: false, isExternal: false)
        let enPGS = TrackSelector.SubtitleCandidate(id: "5", title: "English PGS", language: "eng", codec: "hdmv_pgs_subtitle", isDefault: false, isForced: false, isSDH: false, isExternal: false)

        XCTAssertEqual(
            TrackSelector.selectPreferredSecondarySubtitle(from: [zhSRT, enSRT], primary: zhSRT, autoBilingual: false, preference: nil),
            .disable
        )
        XCTAssertEqual(
            TrackSelector.selectPreferredSecondarySubtitle(from: [zhSRT, enSRT], primary: zhSRT, autoBilingual: true, preference: nil),
            .track(enSRT)
        )
        XCTAssertEqual(
            TrackSelector.selectPreferredSecondarySubtitle(from: [bilingualSRT, enSRT], primary: bilingualSRT, autoBilingual: true, preference: nil),
            .disable
        )
        XCTAssertEqual(
            TrackSelector.selectPreferredSecondarySubtitle(from: [zhPGS, enPGS], primary: zhPGS, autoBilingual: true, preference: nil),
            .disable
        )
        XCTAssertEqual(
            TrackSelector.selectPreferredSecondarySubtitle(from: [zhPGS, enSRT], primary: zhPGS, autoBilingual: true, preference: nil),
            .disable,
            "Hard guardrail: never auto-stack secondary text onto a bitmap PGS track"
        )

        let pref = TrackSelector.SeriesTrackPreference(
            subtitleLanguage: "chi",
            subtitleTitle: "简体中文",
            secondarySubtitleLanguage: "eng",
            secondarySubtitleTitle: "English",
            secondarySubtitleDisabled: false
        )
        XCTAssertEqual(
            TrackSelector.selectPreferredSecondarySubtitle(from: [zhSRT, enSRT], primary: zhSRT, autoBilingual: false, preference: pref),
            .track(enSRT)
        )

        let legacyPrefJSON = Data(#"{"subtitleLanguage":"chi","subtitleDisabled":false,"updatedAt":0}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(TrackSelector.SeriesTrackPreference.self, from: legacyPrefJSON)
        XCTAssertNil(decodedLegacy.secondarySubtitleLanguage)
        XCTAssertFalse(decodedLegacy.secondarySubtitleDisabled)
    }

    // MARK: - 5. Persistence, Configuration Round-Trip & Dual-Bitmap Guard

    @MainActor
    func testNewSubtitlePreferencesPersistResetAndGuardDualBitmapSelection() throws {
        let domain = "Vesper-Bilingual-PGS-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }

        let session = PlaybackSession(defaults: defaults)
        XCTAssertFalse(session.subtitleUseMargins)
        XCTAssertTrue(session.bitmapSubtitleSoften)
        XCTAssertFalse(session.bitmapSubtitleGrayscale)
        XCTAssertEqual(session.bilingualSubtitleLayout, .bottomStacked)
        XCTAssertFalse(session.autoBilingualSubtitles)
        session.setSubtitleOSDShift(true)
        XCTAssertEqual(session.subtitleRenderParameters.position, 100, "OSD hover must never jump subtitle position")

        session.subtitlePosition = 92
        session.subtitleUseMargins = true
        session.autoBilingualSubtitles = true

        let restored = PlaybackSession(defaults: defaults)
        XCTAssertEqual(restored.subtitlePosition, 92)
        XCTAssertTrue(restored.subtitleUseMargins)
        XCTAssertTrue(restored.autoBilingualSubtitles)
        XCTAssertEqual(restored.bilingualSubtitleLayout, .bottomStacked)

        // Legacy >100 position from earlier builds clamps cleanly back to 100
        defaults.set(112.0, forKey: "subtitlePosition")
        let migrated = PlaybackSession(defaults: defaults)
        XCTAssertEqual(migrated.subtitlePosition, 100)

        migrated.subtitles = [
            PlaybackSession.Track(id: "1", title: "中文 PGS", selected: true, secondarySelected: false, isBitmap: true),
            PlaybackSession.Track(id: "2", title: "English PGS", selected: false, secondarySelected: false, isBitmap: true),
            PlaybackSession.Track(id: "3", title: "English SRT", selected: false, secondarySelected: false, isBitmap: false)
        ]
        migrated.primarySubtitleID = "1"
        XCTAssertFalse(migrated.canSelectAsSecondary(migrated.subtitles[1]))
        XCTAssertTrue(migrated.canSelectAsSecondary(migrated.subtitles[2]))
        migrated.selectSecondarySubtitleTrack("2", rememberForSeries: false)
        XCTAssertNil(migrated.secondarySubtitleID)
        XCTAssertNotNil(migrated.subtitleNotice)

        migrated.resetSubtitleAppearance()
        XCTAssertEqual(migrated.subtitlePosition, SubtitleRenderConfig.defaultPosition)
        XCTAssertFalse(migrated.subtitleUseMargins)
        XCTAssertTrue(migrated.bitmapSubtitleSoften)
        XCTAssertFalse(migrated.bitmapSubtitleGrayscale)
        XCTAssertEqual(migrated.bilingualSubtitleLayout, .bottomStacked)

        let config = VesperConfiguration(
            policy: .direct,
            subtitlePosition: 92,
            subtitleUseMargins: true,
            autoBilingualSubtitles: true
        )
        let encoded = try JSONEncoder().encode(config)
        let decoded = try VesperConfiguration.decode(from: encoded)
        XCTAssertEqual(decoded, config)
    }

    // MARK: - 6. Route A: Bitmap-Only PGS Triggers Text Auto-Download & Release Fingerprint Scoring

    func testBitmapOnlyPGSDoesNotSatisfyTextSubtitleCheckAndReleaseHintPrioritizesMatchingCut() throws {
        let pgsOnlyJSON = """
        {
          "Id": "remux-1",
          "Name": "Dune.Part.Two.2024.2160p.UHD.BluRay.REMUX.IMAX.HEVC.DV-FraMeSToR",
          "Container": "mkv",
          "MediaStreams": [
            { "Index": 2, "Type": "Subtitle", "Language": "chi", "DisplayTitle": "简体中文 (PGS)", "Codec": "hdmv_pgs_subtitle", "IsTextSubtitleStream": false }
          ]
        }
        """
        let decoder = JellyfinClient.makeDecoder()
        let pgsSource = try decoder.decode(MediaSource.self, from: Data(pgsOnlyJSON.utf8))

        // Route A: PGS-only Blu-ray must NOT count as having a preferred text subtitle, so auto-queue fetches SRT/ASS.
        XCTAssertFalse(SubtitleLanguageMatcher.hasPreferredSubtitle(mediaSources: [pgsSource], preferredLanguage: "chi"))
        XCTAssertTrue(SubtitleLanguageMatcher.hasPreferredSubtitle(mediaSources: [pgsSource], preferredLanguage: "chi", requireText: false))

        let hint = try XCTUnwrap(SubtitleCandidateScorer.ReleaseHint.detect(from: pgsSource))
        XCTAssertEqual(hint.edition, .bluray)
        XCTAssertEqual(hint.releaseGroup, "framestor")
        XCTAssertTrue(hint.cutTokens.contains("imax"))

        let webCandidate = OpenSubtitle(
            id: 1,
            title: "Dune.Part.Two.2024.WEB-DL.DDP5.1-NTb.chs.srt",
            language: "zh-cn",
            filename: "Dune.Part.Two.2024.WEB-DL.chs.srt"
        )
        let blurayCandidate = OpenSubtitle(
            id: 2,
            title: "Dune.Part.Two.2024.UHD.BluRay.REMUX.IMAX-FraMeSToR.chs&eng.srt",
            language: "zh-cn",
            filename: "Dune.Part.Two.2024.BluRay.REMUX.chs&eng.srt"
        )
        let best = SubtitleCandidateScorer.pickBestOpenSubtitle(
            from: [webCandidate, blurayCandidate],
            preferredLanguage: "chi",
            releaseHint: hint
        )
        XCTAssertEqual(best?.id, 2, "BluRay REMUX + IMAX + release group match must rank above WEB-DL")

        let ranked = SubtitleCandidateScorer.rankOpenSubtitles(
            [webCandidate, blurayCandidate],
            preferredLanguage: "zh-cn,zh-tw,en",
            releaseHint: hint
        )
        XCTAssertEqual(ranked.first?.id, 2)
    }

    // MARK: - 7. Timestamp Anchor Auto-Alignment (Constant Shift, FPS Drift, Guard & PGS PCS)

    func testAutoAlignerRecoversConstantPositiveAndNegativeOffsetsWithJitter() throws {
        // Generate 30 realistic dialogue spans across 6 minutes with irregular pauses.
        var reference: [SubtitleTimeSpan] = []
        var cursor = 10_000
        for i in 0..<30 {
            let dur = 1_800 + (i % 5) * 450
            reference.append(SubtitleTimeSpan(startMs: cursor, endMs: cursor + dur))
            cursor += dur + 4_500 + (i % 7) * 1_900
        }

        // Case A: target SRT is 2,400ms too early (needs +2,400ms delay) with ±35ms jitter.
        let earlyCues: [BilingualSubtitleMerger.Cue] = reference.enumerated().map { idx, span in
            let jitter = ((idx % 3) - 1) * 35
            return BilingualSubtitleMerger.Cue(
                startMs: max(0, span.startMs - 2_400 + jitter),
                endMs: max(100, span.endMs - 2_400 - jitter),
                text: "台词 \(idx)"
            )
        }
        let posResult = try XCTUnwrap(SubtitleAutoAligner.align(reference: reference, target: earlyCues))
        XCTAssertTrue(posResult.isConstantShiftOnly)
        XCTAssertEqual(Double(posResult.offsetMs), 2_400, accuracy: 30)
        XCTAssertGreaterThan(posResult.confidence, 0.85)
        XCTAssertGreaterThan(posResult.matchedCueRatio, 0.9)

        // Case B: target SRT is 1,850ms too late (needs -1,850ms delay).
        let lateCues: [BilingualSubtitleMerger.Cue] = reference.enumerated().map { idx, span in
            BilingualSubtitleMerger.Cue(
                startMs: span.startMs + 1_850,
                endMs: span.endMs + 1_850,
                text: "Line \(idx)"
            )
        }
        let negResult = try XCTUnwrap(SubtitleAutoAligner.align(reference: reference, target: lateCues))
        XCTAssertTrue(negResult.isConstantShiftOnly)
        XCTAssertEqual(Double(negResult.offsetMs), -1_850, accuracy: 30)

        // Case C: already-aligned cues must return nil (no unnecessary shift).
        let syncedCues = reference.enumerated().map { idx, span in
            BilingualSubtitleMerger.Cue(startMs: span.startMs + 20, endMs: span.endMs + 20, text: "Synced \(idx)")
        }
        XCTAssertNil(SubtitleAutoAligner.align(reference: reference, target: syncedCues))

        // Case D: unrelated/random cues must be rejected by the confidence gate.
        var unrelated: [BilingualSubtitleMerger.Cue] = []
        var uCursor = 5_000
        for i in 0..<25 {
            let dur = 1_500 + (i % 4) * 300
            unrelated.append(BilingualSubtitleMerger.Cue(startMs: uCursor, endMs: uCursor + dur, text: "Noise \(i)"))
            uCursor += dur + 11_300 + (i % 3) * 6_700
        }
        XCTAssertNil(SubtitleAutoAligner.align(reference: reference, target: unrelated))
    }

    func testAutoAlignerRecoversPALToNTSCFramerateDriftAndFormatsSRT() throws {
        // 45 dialogue cues across ~18 minutes in 23.976fps Blu-ray reference time.
        var reference: [SubtitleTimeSpan] = []
        var cursor = 15_000
        for i in 0..<45 {
            let dur = 2_100 + (i % 4) * 400
            reference.append(SubtitleTimeSpan(startMs: cursor, endMs: cursor + dur))
            cursor += dur + 18_000 + (i % 6) * 3_500
        }

        // Simulate a 25fps PAL SRT played on the 23.976fps Blu-ray (timestamps compressed by 23.976/25.0)
        // plus a -1.2s intro difference.
        let compression = SubtitleAutoAligner.ntscFilmFPS / SubtitleAutoAligner.palFPS
        let palCues: [BilingualSubtitleMerger.Cue] = reference.enumerated().map { idx, span in
            let s = max(0, Int((Double(span.startMs - 1_200) * compression).rounded()))
            let e = max(s + 100, Int((Double(span.endMs - 1_200) * compression).rounded()))
            return BilingualSubtitleMerger.Cue(startMs: s, endMs: e, text: "PAL台词\\N第二行 \(idx)")
        }

        let result = try XCTUnwrap(SubtitleAutoAligner.align(reference: reference, target: palCues))
        XCTAssertFalse(result.isConstantShiftOnly, "Should detect 25 -> 23.976 fps stretch")
        XCTAssertEqual(result.speedFactor, SubtitleAutoAligner.palFPS / SubtitleAutoAligner.ntscFilmFPS, accuracy: 0.001)
        XCTAssertEqual(Double(result.offsetMs), 1_200, accuracy: 40)
        XCTAssertGreaterThan(result.confidence, 0.85)

        let aligned = SubtitleAutoAligner.apply(result, to: palCues)
        XCTAssertEqual(aligned.count, palCues.count)
        let srt = SubtitleAutoAligner.formatSRT(cues: aligned)
        XCTAssertTrue(srt.contains("-->"))
        XCTAssertTrue(srt.contains("PAL台词\n第二行 0"))
    }

    func testPGSPCSHeaderParserDetectsDisplayAndClearPacketsWithoutOCR() {
        // Matroska PGS PCS (0x16), length 11, byte 10 = num_composition_objects (1 = show, 0 = clear)
        let showPacket: [UInt8] = [0x16, 0x00, 0x0B, 0x07, 0x80, 0x04, 0x38, 0x10, 0x00, 0x01, 0x80, 0x00, 0x00, 0x01]
        let clearPacket: [UInt8] = [0x16, 0x00, 0x0B, 0x07, 0x80, 0x04, 0x38, 0x10, 0x00, 0x02, 0x00, 0x00, 0x00, 0x00]
        // `.sup` PG-framed PCS packet ('P', 'G', 4B pts, 4B dts, then 0x16...)
        let supFramedShow: [UInt8] = [0x50, 0x47, 0, 0, 0, 1, 0, 0, 0, 0] + showPacket
        // Non-PCS END segment (0x80, len 0)
        let endPacket: [UInt8] = [0x80, 0x00, 0x00]

        XCTAssertEqual(showPacket.withUnsafeBufferPointer { EmbeddedSubtitleExtractor.parsePGSPCSObjectCount(from: $0) }, 1)
        XCTAssertEqual(clearPacket.withUnsafeBufferPointer { EmbeddedSubtitleExtractor.parsePGSPCSObjectCount(from: $0) }, 0)
        XCTAssertEqual(supFramedShow.withUnsafeBufferPointer { EmbeddedSubtitleExtractor.parsePGSPCSObjectCount(from: $0) }, 1)
        XCTAssertNil(endPacket.withUnsafeBufferPointer { EmbeddedSubtitleExtractor.parsePGSPCSObjectCount(from: $0) })
    }

    // MARK: - 8. Persistent Account-Isolated Extracted Subtitle Cache & Track-Switch Delay Reset

    func testExtractedSubtitleCachePersistsIsolatesAccountsAndClears() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("vesper-extracted-cache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let cache = ExtractedSubtitleCache(directory: tempRoot)
        let sourceFile = tempRoot.appendingPathComponent("src.srt")
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        let samplePayload = Data("1\n00:00:01,000 --> 00:00:03,000\n你好世界\n".utf8)
        try samplePayload.write(to: sourceFile)

        let keyA = ExtractedSubtitleKey(serverID: "srv-1", userID: "user-A", itemID: "item-1", sourceID: "src-1", streamIndex: 3)
        let keyB = ExtractedSubtitleKey(serverID: "srv-1", userID: "user-B", itemID: "item-1", sourceID: "src-1", streamIndex: 3)

        let stored = try await cache.store(from: sourceFile, for: keyA, fileExtension: "srt")
        XCTAssertTrue(cache.owns(path: stored.path))

        let hitA = await cache.cachedFile(for: keyA, expectedExtension: "srt")
        let hitB = await cache.cachedFile(for: keyB, expectedExtension: "srt")
        XCTAssertEqual(hitA?.standardizedFileURL, stored.standardizedFileURL)
        XCTAssertNil(hitB, "Extracted subtitle cache must isolate across user accounts")
        let bytes = await cache.diskUsageBytes()
        XCTAssertGreaterThanOrEqual(bytes, samplePayload.count)

        await cache.clear()
        let afterClear = await cache.cachedFile(for: keyA, expectedExtension: "srt")
        XCTAssertNil(afterClear)
        let bytesAfterClear = await cache.diskUsageBytes()
        XCTAssertEqual(bytesAfterClear, 0)
    }

    @MainActor
    func testManualPrimarySubtitleSwitchResetsStaleDelayAndLibmpvAcceptsSecondaryDelay() throws {
        let domain = "Vesper-Delay-Reset-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }

        let session = PlaybackSession(defaults: defaults)
        session.setSubtitleDelay(1.6)
        XCTAssertEqual(session.controls.subtitleDelay, 1.6, accuracy: 0.001)

        // Switching primary subtitle track manually must zero out stale delay from previous track.
        session.selectSubtitleTrack("2", rememberForSeries: true)
        XCTAssertEqual(session.controls.subtitleDelay, 0, accuracy: 0.001)

        // Verify live libmpv accepts secondary-sub-delay property alongside sub-delay.
        let handle = try XCTUnwrap(mpv_create())
        defer { mpv_terminate_destroy(handle) }
        XCTAssertGreaterThanOrEqual(mpv_set_option_string(handle, "config", "no"), 0)
        XCTAssertGreaterThanOrEqual(mpv_set_option_string(handle, "vo", "null"), 0)
        XCTAssertGreaterThanOrEqual(mpv_set_option_string(handle, "ao", "null"), 0)
        XCTAssertGreaterThanOrEqual(mpv_initialize(handle), 0)
        XCTAssertGreaterThanOrEqual(mpv_set_property_string(handle, "sub-delay", "1.25"), 0)
        XCTAssertGreaterThanOrEqual(mpv_set_property_string(handle, "secondary-sub-delay", "1.25"), 0)
    }
}

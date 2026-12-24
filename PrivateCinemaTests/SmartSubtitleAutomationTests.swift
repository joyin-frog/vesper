import Foundation
import XCTest
@testable import Vesper

final class SmartSubtitleAutomationTests: XCTestCase {

    // MARK: - 1. Subtitle Ordering (Text Tracks Above Bitmap PGS/VobSub)

    func testSubtitleListAndAutoSelectorRankTextSubtitlesAboveBitmapPGS() {
        // Track list presentation: text subtitles bubble above PGS/VobSub while keeping relative order.
        let mpvTracks: [PlaybackLogic.RawSubtitleTrack] = [
            .init(id: "1", title: "English (PGS)", language: "eng", selected: false, codec: "hdmv_pgs_subtitle", externalFilename: nil),
            .init(id: "2", title: "简体中文 (PGS)", language: "chi", selected: false, codec: "hdmv_pgs_subtitle", externalFilename: nil),
            .init(id: "3", title: "简体中文 (SRT)", language: "chi", selected: true, codec: "subrip", externalFilename: nil)
        ]
        let externalSources: [PlaybackLogic.ExternalSubtitleSource] = [
            .init(index: 8, title: "简英双语 (ASS)", url: "https://nas.test/sub.ass", codec: "ass"),
            .init(index: 9, title: "Français (VobSub)", url: "https://nas.test/sub.idx", codec: "dvd_subtitle")
        ]
        let merged = PlaybackLogic.mergeSubtitles(
            mpvTracks: mpvTracks,
            externalSources: externalSources,
            loadedExternalURLs: [:]
        )
        XCTAssertEqual(merged.map(\.id), ["3", "server-8", "1", "2", "server-9"])

        // Auto selector: Chinese text beats Chinese PGS, even when PGS is Simplified and text is generic/Traditional.
        let chsPGS = TrackSelector.SubtitleCandidate(id: "1", title: "简体中文 (PGS)", language: "chi", codec: "hdmv_pgs_subtitle", isDefault: true, isForced: false, isSDH: false, isExternal: false)
        let genericZhSRT = TrackSelector.SubtitleCandidate(id: "2", title: "中文 (SRT)", language: "chi", codec: "subrip", isDefault: false, isForced: false, isSDH: false, isExternal: true)
        let engSRT = TrackSelector.SubtitleCandidate(id: "3", title: "English (SRT)", language: "eng", codec: "subrip", isDefault: false, isForced: false, isSDH: false, isExternal: false)

        XCTAssertEqual(TrackSelector.selectDefaultSubtitle(from: [chsPGS, genericZhSRT, engSRT])?.id, "2")
        // When no Chinese text exists, Chinese PGS still beats English text!
        XCTAssertEqual(TrackSelector.selectDefaultSubtitle(from: [chsPGS, engSRT])?.id, "1")
    }

    // MARK: - 2. Persistent Movie, Local-File & Account-Isolated Track Memory

    @MainActor
    func testMovieAndLocalFilePrimaryAndSecondarySubtitleChoicesPersistAcrossSessions() throws {
        let domain = "Vesper-Media-Track-Memory-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }

        let movie = JellyfinItem(id: "movie-42", name: "Dune Part Two", type: "Movie")
        let movieReq = PlaybackSession.Request(
            title: movie.name,
            url: URL(string: "https://nas.test/stream.mkv")!,
            item: movie,
            client: nil,
            source: nil,
            session: nil,
            method: "DirectPlay",
            serverID: "srv-1",
            start: 0
        )
        let candidates: [TrackSelector.SubtitleCandidate] = [
            .init(id: "1", title: "简体中文 (SRT)", language: "chi", codec: "subrip", isDefault: true, isForced: false, isSDH: false, isExternal: false),
            .init(id: "2", title: "简体中文 (PGS)", language: "chi", codec: "hdmv_pgs_subtitle", isDefault: false, isForced: false, isSDH: false, isExternal: false),
            .init(id: "3", title: "English (SRT)", language: "eng", codec: "subrip", isDefault: false, isForced: false, isSDH: false, isExternal: false)
        ]

        let session1 = PlaybackSession(defaults: defaults)
        session1.current = movieReq
        session1.rawMPVTracks = [
            .init(id: "1", type: "sub", title: "简体中文 (SRT)", language: "chi", codec: "subrip", channels: nil, isDefault: true, isForced: false, isSDH: false, selected: true, secondarySelected: false, externalFilename: nil),
            .init(id: "2", type: "sub", title: "简体中文 (PGS)", language: "chi", codec: "hdmv_pgs_subtitle", channels: nil, isDefault: false, isForced: false, isSDH: false, selected: false, secondarySelected: false, externalFilename: nil),
            .init(id: "3", type: "sub", title: "English (SRT)", language: "eng", codec: "subrip", channels: nil, isDefault: false, isForced: false, isSDH: false, selected: false, secondarySelected: false, externalFilename: nil)
        ]
        session1.lastSubtitleCandidates = candidates
        session1.subtitles = [
            .init(id: "1", title: "简体中文 (SRT)", selected: true, secondarySelected: false, isBitmap: false),
            .init(id: "2", title: "简体中文 (PGS)", selected: false, secondarySelected: false, isBitmap: true),
            .init(id: "3", title: "English (SRT)", selected: false, secondarySelected: false, isBitmap: false)
        ]

        // User explicitly chooses PGS Chinese primary + SRT English secondary on a Movie (seriesId == nil).
        session1.selectSubtitleTrack("2", rememberForSeries: true)
        session1.selectSecondarySubtitleTrack("3", rememberForSeries: true)

        // Fresh session simulates reopening the app after quit or rebuild.
        let session2 = PlaybackSession(defaults: defaults)
        let restoredPref = try XCTUnwrap(session2.savedTrackPreference(for: movieReq))
        XCTAssertEqual(restoredPref.subtitleTrackID, "2")
        XCTAssertEqual(restoredPref.subtitleCodec, "hdmv_pgs_subtitle")
        XCTAssertEqual(restoredPref.secondarySubtitleTrackID, "3")
        XCTAssertEqual(restoredPref.secondarySubtitleLanguage, "eng")

        let matchedPrimary = TrackSelector.selectPreferredSubtitle(
            from: candidates,
            preference: restoredPref,
            matchExactTrackID: true
        )
        XCTAssertEqual(matchedPrimary, .track(candidates[1]), "Must restore exact remembered primary track for a Movie")

        let matchedSecondary = TrackSelector.selectPreferredSecondarySubtitle(
            from: candidates,
            primary: candidates[1],
            autoBilingual: false,
            preference: restoredPref,
            matchExactTrackID: true
        )
        XCTAssertEqual(matchedSecondary, .track(candidates[2]), "Must restore exact remembered secondary track for a Movie even when autoBilingual is off")

        // Server isolation: another server must NOT inherit srv-1's movie preference.
        let otherServerReq = PlaybackSession.Request(
            title: movie.name,
            url: URL(string: "https://nas2.test/stream.mkv")!,
            item: movie,
            client: nil,
            source: nil,
            session: nil,
            method: "DirectPlay",
            serverID: "srv-2",
            start: 0
        )
        XCTAssertNil(session2.savedTrackPreference(for: otherServerReq))

        // Local file memory also persists primary + secondary tracks.
        let localReq = PlaybackSession.Request(
            title: "Sample",
            url: URL(fileURLWithPath: "/tmp/sample-movie.mkv"),
            item: nil,
            client: nil,
            source: nil,
            session: nil,
            method: nil,
            serverID: nil,
            start: 0
        )
        session1.current = localReq
        session1.selectSubtitleTrack("1", rememberForSeries: true)
        session1.selectSecondarySubtitleTrack("3", rememberForSeries: true)
        let localPref = try XCTUnwrap(session2.savedTrackPreference(for: localReq))
        XCTAssertEqual(localPref.subtitleTrackID, "1")
        XCTAssertEqual(localPref.secondarySubtitleTrackID, "3")
    }

    // MARK: - 3. Short Latin Reflow, PGS-Above-Text Position & Quiet Keyboard Skip

    func testShortLatinArtificialBreaksUnwrapWhileDialogueAndCJKPreserveBreaks() {
        let srt = """
        1
        00:00:01,000 --> 00:00:04,000
        Odysseus left his most
        loyal servant behind.

        2
        00:00:05,000 --> 00:00:08,000
        - Are you ready?
        - Always.

        3
        00:00:09,000 --> 00:00:12,000
        第一行中文
        第二行中文
        """
        let cues = BilingualSubtitleMerger.parse(text: srt, fileExtension: "srt")
        XCTAssertEqual(cues.count, 3)
        XCTAssertEqual(cues[0].text, "Odysseus left his most loyal servant behind.")
        XCTAssertEqual(cues[1].text, "- Are you ready?\\N- Always.")
        XCTAssertEqual(cues[2].text, "第一行中文\\N第二行中文")
    }

    func testNativePGSDualPositionsPrimaryAboveSecondary() {
        let pgsPrimaryParams = SubtitleRenderConfig.Parameters(
            position: 100,
            bilingualLayout: .bottomStacked,
            nativeSecondaryIsSubordinateText: true,
            nativeSecondaryBelowPrimary: true
        )
        let pos = SubtitleRenderConfig.effectivePositions(for: pgsPrimaryParams)
        XCTAssertLessThan(pos.primary, pos.secondary, "In libmpv smaller sub-pos is higher, so PGS primary must sit above text secondary")
        XCTAssertEqual(pos.primary, 93.5, accuracy: 0.01)
        XCTAssertEqual(pos.secondary, 100.0, accuracy: 0.01)
    }

    #if os(macOS)
    @MainActor
    func testKeyboardSkipDoesNotPopUpHiddenControlBar() {
        let overlay = PlayerOverlay()
        overlay.visible = false
        overlay.prepareSeek(.forward)
        XCTAssertFalse(overlay.visible, "Preparing right-arrow seek must not pop up the hidden control bar")

        overlay.triggerSeekFeedback(.forward, delta: 15)
        XCTAssertFalse(overlay.visible, "Keyboard 15s skip must keep the control bar hidden")
        XCTAssertNil(overlay.hud, "Keyboard skip must not pop up a distracting seek HUD pill")

        overlay.triggerSeekFeedback(.forward, delta: 15)
        XCTAssertFalse(overlay.visible)
        XCTAssertNil(overlay.hud)
    }
    #endif

    // MARK: - 4. Smart Content Classifier, Release Strong Match & Escape Hatch

    func testContentClassifierDetectsUntaggedBilingualEffectsASSChineseAndEnglish() {
        var bilingualLines: [String] = []
        var chineseLines: [String] = []
        var englishLines: [String] = []
        for i in 1...12 {
            let start = String(format: "00:00:%02d,000", i * 3)
            let end = String(format: "00:00:%02d,000", i * 3 + 2)
            bilingualLines.append("\(i)\n\(start) --> \(end)\n这是第\(i)句中文台词。\nThis is English line number \(i).\n")
            chineseLines.append("\(i)\n\(start) --> \(end)\n今天天气不错，我们出发吧第\(i)句。\n")
            englishLines.append("\(i)\n\(start) --> \(end)\nThe spice must flow across the desert \(i).\n")
        }

        let biProfile = SubtitleContentClassifier.classify(text: bilingualLines.joined(separator: "\n"), fileExtension: "srt")
        XCTAssertEqual(biProfile.kind, .singleTrackBilingual)
        XCTAssertTrue(biProfile.forbidsSecondaryStacking)

        let zhProfile = SubtitleContentClassifier.classify(text: chineseLines.joined(separator: "\n"), fileExtension: "srt")
        XCTAssertEqual(zhProfile.kind, .chineseText)
        XCTAssertFalse(zhProfile.forbidsSecondaryStacking)
        XCTAssertTrue(zhProfile.isValidChineseOrBilingual)

        let enProfile = SubtitleContentClassifier.classify(text: englishLines.joined(separator: "\n"), fileExtension: "srt")
        XCTAssertEqual(enProfile.kind, .englishText)
        XCTAssertFalse(enProfile.forbidsSecondaryStacking)

        let effectsASS = """
        [Script Info]
        ScriptType: v4.00+
        [V4+ Styles]
        Format: Name, Fontname, Fontsize
        Style: Default,PingFang SC,40
        Style: Sign,Songti SC,32
        Style: OP,Heiti SC,34
        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.00,0:00:03.00,Sign,,0,0,0,,{\\pos(640,120)\\fad(200,200)}厄拉科斯星
        Dialogue: 0,0:00:04.00,0:00:06.00,Default,,0,0,0,,第一句
        Dialogue: 0,0:00:07.00,0:00:09.00,Default,,0,0,0,,第二句
        Dialogue: 0,0:00:10.00,0:00:12.00,Default,,0,0,0,,第三句
        Dialogue: 0,0:00:13.00,0:00:15.00,Default,,0,0,0,,第四句
        Dialogue: 0,0:00:16.00,0:00:18.00,Default,,0,0,0,,第五句
        Dialogue: 0,0:00:19.00,0:00:21.00,Default,,0,0,0,,第六句
        Dialogue: 0,0:00:22.00,0:00:24.00,Default,,0,0,0,,第七句
        """
        let assProfile = SubtitleContentClassifier.classify(text: effectsASS, fileExtension: "ass")
        XCTAssertEqual(assProfile.kind, .styledEffectsASS)
        XCTAssertTrue(assProfile.forbidsSecondaryStacking)

        let tiny = SubtitleContentClassifier.classify(text: "1\n00:00:01,000 --> 00:00:02,000\n广告\n", fileExtension: "srt")
        XCTAssertEqual(tiny.kind, .emptyOrInvalid)
    }

    func testStrongReleaseMatchGateAndEnglishCompanionPicker() {
        let hint = SubtitleCandidateScorer.ReleaseHint.parse("Dune.Part.Two.2024.2160p.UHD.BluRay.REMUX.IMAX-FraMeSToR.mkv")
        XCTAssertTrue(hint.hasAnyStrongSignal)
        XCTAssertTrue(hint.isStrongMatch(for: "Dune.Part.Two.2024.BluRay.REMUX.chs&eng.ass"))
        XCTAssertTrue(hint.isStrongMatch(for: "Dune.Part.Two.2024-FraMeSToR.chs.srt"))
        XCTAssertFalse(hint.isStrongMatch(for: "Dune.Part.Two.2024.WEB-DL.DDP5.1-NTb.chs.srt"))
        XCTAssertFalse(hint.isStrongMatch(for: "Dune.Part.Two.2024.chs.srt"))

        let sdh = OpenSubtitle(id: 1, title: "Dune.2024.BluRay.SDH.en.srt", language: "en", filename: "Dune.2024.BluRay.SDH.srt")
        let web = OpenSubtitle(id: 2, title: "Dune.2024.WEB-DL.en.srt", language: "en", filename: "Dune.2024.WEB-DL.srt")
        let cleanBD = OpenSubtitle(id: 3, title: "Dune.2024.BluRay.REMUX-FraMeSToR.en.srt", language: "en", filename: "Dune.2024.BluRay.srt")
        let picked = SubtitleCandidateScorer.pickBestEnglishOpenSubtitle(from: [sdh, web, cleanBD], releaseHint: hint)
        XCTAssertEqual(picked?.id, 3)
    }

    @MainActor
    func testManualFallbackTrackSetsManualOverrideAndRestoreSmartReenablesAutoMode() throws {
        let domain = "Vesper-Smart-Escape-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }

        let session = PlaybackSession(defaults: defaults)
        session.autoBilingualSubtitles = true
        let movie = JellyfinItem(id: "m-99", name: "The Apartment", type: "Movie")
        session.current = PlaybackSession.Request(
            title: movie.name,
            url: URL(string: "https://nas.test/apt.mkv")!,
            item: movie,
            client: nil,
            source: nil,
            session: nil,
            method: "DirectPlay",
            serverID: "srv-1",
            start: 0
        )
        session.rawMPVTracks = [
            .init(id: "1", type: "sub", title: "简体中文 (PGS)", language: "chi", codec: "hdmv_pgs_subtitle", channels: nil, isDefault: true, isForced: false, isSDH: false, selected: true, secondarySelected: false, externalFilename: nil)
        ]
        session.lastSubtitleCandidates = [
            .init(id: "1", title: "简体中文 (PGS)", language: "chi", codec: "hdmv_pgs_subtitle", isDefault: true, isForced: false, isSDH: false, isExternal: false)
        ]
        session.subtitles = [
            .init(id: "1", title: "简体中文 (PGS)", selected: true, secondarySelected: false, isBitmap: true)
        ]

        // User taps original PGS in popover -> locks manual override cleanly.
        session.selectSubtitleTrack("1", rememberForSeries: true)
        XCTAssertEqual(session.smartSubtitleStatus, .manualOverride)
        XCTAssertNil(session.secondarySubtitleID)
        XCTAssertEqual(session.savedTrackPreference(for: session.current)?.secondarySubtitleDisabled, true)

        // User taps "恢复智能" -> clears manual lock and falls back cleanly to PGS status.
        session.restoreSmartSubtitleMode()
        XCTAssertFalse(session.manualSubtitleSelection)
        XCTAssertEqual(session.smartSubtitleStatus, .pgsFallback)
        XCTAssertEqual(session.savedTrackPreference(for: session.current)?.secondarySubtitleDisabled, false)
    }

    // MARK: - 5. Audio-Language-Aware Bilingual (Scheme 2) & Forced Foreign-Parts Gap-Fill

    func testAudioLanguageAwareBilingualRulesRespectChineseEnglishAndForeignOriginals() {
        let zhSRT = TrackSelector.SubtitleCandidate(id: "1", title: "简体中文", language: "chi", codec: "subrip", isDefault: true, isForced: false, isSDH: false, isExternal: false)
        let enSRT = TrackSelector.SubtitleCandidate(id: "2", title: "English", language: "eng", codec: "subrip", isDefault: false, isForced: false, isSDH: false, isExternal: false)
        let jaSRT = TrackSelector.SubtitleCandidate(id: "3", title: "日本語", language: "jpn", codec: "subrip", isDefault: false, isForced: false, isSDH: false, isExternal: false)

        // 1. Chinese film (Mandarin / Cantonese / untagged "国语配音"): never auto-stack English.
        XCTAssertEqual(
            TrackSelector.selectPreferredSecondarySubtitle(
                from: [zhSRT, enSRT],
                primary: zhSRT,
                autoBilingual: true,
                preference: nil,
                audioLanguage: "chi"
            ),
            .disable
        )
        let untaggedMandarin = TrackSelector.AudioCandidate(id: "a1", title: "国语配音 TrueHD", language: "und", codec: "truehd", channels: 6, isDefault: true)
        XCTAssertEqual(TrackSelector.resolvedAudioLanguage(for: untaggedMandarin), "zho")

        // 2. English original: pairs Chinese + English.
        XCTAssertEqual(
            TrackSelector.selectPreferredSecondarySubtitle(
                from: [zhSRT, enSRT],
                primary: zhSRT,
                autoBilingual: true,
                preference: nil,
                audioLanguage: "eng"
            ),
            .track(enSRT)
        )

        // 3. Japanese original WITH native Japanese text track: pairs Chinese + Japanese (NOT English!).
        XCTAssertEqual(
            TrackSelector.selectPreferredSecondarySubtitle(
                from: [zhSRT, enSRT, jaSRT],
                primary: zhSRT,
                autoBilingual: true,
                preference: nil,
                audioLanguage: "jpn"
            ),
            .track(jaSRT)
        )

        // 4. German/French original WITHOUT native German/French text track (only Chinese + English):
        //    never stack second-hand English translation.
        XCTAssertEqual(
            TrackSelector.selectPreferredSecondarySubtitle(
                from: [zhSRT, enSRT],
                primary: zhSRT,
                autoBilingual: true,
                preference: nil,
                audioLanguage: "deu"
            ),
            .disable
        )
    }

    func testForcedForeignPartsGapFillRescuesSilentGapsWithoutOverlappingPrimary() {
        let primary: [BilingualSubtitleMerger.Cue] = [
            .init(startMs: 1_000, endMs: 4_000, text: "可口可乐西柏林办事处"),
            .init(startMs: 20_000, endMs: 23_000, text: "回到办公室谈。")
        ]
        let forced: [BilingualSubtitleMerger.Cue] = [
            // Overlaps primary at 1_000...4_000 -> MUST be skipped to prevent collision.
            .init(startMs: 1_500, endMs: 3_500, text: "West Berlin office"),
            // Falls cleanly inside the silent East German dialogue gap -> MUST be rescued!
            .init(startMs: 10_000, endMs: 13_500, text: "（德语）出示你的通行证！"),
            .init(startMs: 14_000, endMs: 17_000, text: "（德语）立刻下车接受检查。")
        ]

        let filled = BilingualSubtitleMerger.fillGaps(in: primary, with: forced)
        XCTAssertEqual(filled.count, 4)
        XCTAssertEqual(filled.map(\.startMs), [1_000, 10_000, 14_000, 20_000])
        XCTAssertEqual(filled[1].text, "（德语）出示你的通行证！")
        XCTAssertEqual(filled[2].text, "（德语）立刻下车接受检查。")
    }

    func testSplitLineBilingualASSDetectedAndCompanionCacheDoesNotOverwriteActivePrimary() async throws {
        // Many real-world bilingual ASS files emit separate Chinese and English Dialogue lines per timestamp.
        var lines: [String] = [
            "[Script Info]",
            "ScriptType: v4.00+",
            "[V4+ Styles]",
            "Format: Name, Fontname, Fontsize",
            "Style: CHS,PingFang SC,38",
            "Style: ENG,Avenir Next,28",
            "[Events]",
            "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text"
        ]
        for i in 1...10 {
            let s = String(format: "0:00:%02d.00", i * 4)
            let e = String(format: "0:00:%02d.00", i * 4 + 3)
            lines.append("Dialogue: 0,\(s),\(e),CHS,,0,0,0,,第\(i)句中文对白。")
            lines.append("Dialogue: 0,\(s),\(e),ENG,,0,0,0,,English dialogue line number \(i).")
        }
        let splitProfile = SubtitleContentClassifier.classify(text: lines.joined(separator: "\n"), fileExtension: "ass")
        XCTAssertEqual(splitProfile.kind, .singleTrackBilingual, "Split-line bilingual ASS must NOT be misclassified as Chinese-only")
        XCTAssertTrue(splitProfile.forbidsSecondaryStacking)

        // Saving an auto-fetched English companion with `setAsActive: false` must NOT overwrite the active primary.
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("vesper-subcache-active-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let cache = SubtitleCache(directory: tempRoot)
        let scope = SubtitleCacheScope.remote(server: "srv-1", user: "u-1", item: "m-1")
        let primary = try await cache.save(
            Data("1\n00:00:01,000 --> 00:00:03,000\n中文字幕\n".utf8),
            extension: "srt",
            title: "中文主字幕",
            language: "chi",
            remoteID: 101,
            scope: scope
        )
        _ = try await cache.save(
            Data("1\n00:00:01,000 --> 00:00:03,000\nEnglish line\n".utf8),
            extension: "srt",
            title: "[自动英文] Companion",
            language: "en",
            remoteID: 202,
            scope: scope,
            setAsActive: false
        )
        let selected = await cache.selected(scope: scope)
        XCTAssertEqual(selected?.file, primary.file, "Companion English subtitle must never hijack active primary selection")
    }

    func testBilingualMergerSnapsJitteredBoundariesAndBridgesMidCueGaps() {
        // Case A: English starts 180ms late and ends 320ms late -> must snap into ONE single atomic event (zero jump!).
        let primary: [BilingualSubtitleMerger.Cue] = [
            .init(startMs: 1_000, endMs: 4_000, text: "奥德修斯留下了他最忠诚的仆人。")
        ]
        let jitteredSecondary: [BilingualSubtitleMerger.Cue] = [
            .init(startMs: 1_180, endMs: 4_320, text: "Odysseus left his most loyal servant behind.")
        ]
        let ass = BilingualSubtitleMerger.composeBilingualASS(
            primary: primary,
            secondary: jitteredSecondary,
            params: SubtitleRenderConfig.Parameters()
        )
        let dialogues = ass.components(separatedBy: "\n").filter { $0.hasPrefix("Dialogue: 0,") }
        XCTAssertEqual(dialogues.count, 1, "Snapped bilingual cue must emit 1 steady event instead of 3 jumping slices")
        XCTAssertTrue(dialogues[0].contains("0:00:01.00,0:00:04.00,"))

        // Case B: One 5s primary line with two consecutive English lines separated by a 120ms gap ->
        // endpoints snap and the 120ms middle gap bridges so the Chinese line never bounces vertically.
        let longPrimary: [BilingualSubtitleMerger.Cue] = [
            .init(startMs: 10_000, endMs: 15_000, text: "长中文句子覆盖两段英文。")
        ]
        let splitSecondary: [BilingualSubtitleMerger.Cue] = [
            .init(startMs: 10_150, endMs: 12_400, text: "First English part."),
            .init(startMs: 12_520, endMs: 15_200, text: "Second English part.")
        ]
        let stabilized = BilingualSubtitleMerger.stabilizeSecondaryTiming(primary: longPrimary, secondary: splitSecondary)
        XCTAssertEqual(stabilized[0].startMs, 10_000)
        XCTAssertEqual(stabilized[0].endMs, 12_520, "120ms mid-primary gap must be bridged to prevent vertical bounce")
        XCTAssertEqual(stabilized[1].startMs, 12_520)
        XCTAssertEqual(stabilized[1].endMs, 15_000)
    }
}

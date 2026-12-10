import Foundation
import XCTest
@testable import Vesper

final class PolishV05Tests: XCTestCase {
    func testLocalSearchMatchesFullPinyinInitialsAndTraditionalChinese() {
        let items = [
            JellyfinItem(id: "1", name: "沙丘 2", type: "Movie", originalTitle: "Dune: Part Two", genres: ["科幻", "冒险"]),
            JellyfinItem(id: "2", name: "人生切割术", type: "Series", originalTitle: "Severance", genres: ["惊悚"]),
            JellyfinItem(id: "3", name: "繁花", type: "Series", originalTitle: "Blossoms Shanghai", genres: ["剧情"])
        ]

        XCTAssertEqual(LocalSearch.filter(items, query: "shaqiu").first?.id, "1")
        XCTAssertEqual(LocalSearch.filter(items, query: "sq2").first?.id, "1")
        XCTAssertEqual(LocalSearch.filter(items, query: "rsqgs").first?.id, "2")
        XCTAssertEqual(LocalSearch.filter(items, query: "fh").first?.id, "3")
        XCTAssertEqual(LocalSearch.filter(items, query: "人生切割術").first?.id, "2")
        XCTAssertEqual(LocalSearch.filter(items, query: "severance").first?.id, "2")
        XCTAssertEqual(LocalSearch.filter(items, query: "kehuan").first?.id, "1")
    }

    func testSeriesTrackPreferenceMatchesSemanticallyAcrossEpisodes() {
        let ep2Audio = [
            TrackSelector.AudioCandidate(id: "1", title: "Japanese Original", language: "jpn", codec: "flac", channels: 2, isDefault: true),
            TrackSelector.AudioCandidate(id: "2", title: "国语配音", language: "zho", codec: "aac", channels: 2, isDefault: false)
        ]
        let audioPref = TrackSelector.SeriesTrackPreference(audioLanguage: "chi", audioTitle: "国语配音")
        XCTAssertEqual(TrackSelector.selectPreferredAudio(from: ep2Audio, preference: audioPref)?.id, "2")

        let ep2Subs = [
            TrackSelector.SubtitleCandidate(id: "10", title: "简英双语", language: "chi", codec: "ass", isDefault: true, isForced: false, isSDH: false, isExternal: false),
            TrackSelector.SubtitleCandidate(id: "11", title: "繁體中文", language: "zho", codec: "srt", isDefault: false, isForced: false, isSDH: false, isExternal: false),
            TrackSelector.SubtitleCandidate(id: "12", title: "English", language: "eng", codec: "srt", isDefault: false, isForced: false, isSDH: false, isExternal: false)
        ]
        let tradPref = TrackSelector.SeriesTrackPreference(subtitleLanguage: "zh-tw", subtitleTitle: "繁体中文", subtitleDisabled: false)
        XCTAssertEqual(TrackSelector.selectPreferredSubtitle(from: ep2Subs, preference: tradPref), .track(ep2Subs[1]))

        let disabledPref = TrackSelector.SeriesTrackPreference(subtitleDisabled: true)
        XCTAssertEqual(TrackSelector.selectPreferredSubtitle(from: ep2Subs, preference: disabledPref), .disable)
    }

    func testActiveSkipSegmentPrefersJellyfinSegmentsAndFallsBackToNamedChapters() {
        let segments = [
            MediaSegment(id: "s1", type: "Intro", startTicks: 30 * 10_000_000, endTicks: 120 * 10_000_000),
            MediaSegment(id: "s2", type: "Outro", startTicks: 2400 * 10_000_000, endTicks: 2520 * 10_000_000)
        ]
        let intro = PlaybackLogic.activeSkipSegment(at: 45, duration: 2600, segments: segments, chapters: [])
        XCTAssertEqual(intro, PlaybackLogic.SkipSegment(kind: .intro, start: 30, end: 120))
        XCTAssertEqual(intro?.label, "跳过片头")

        let outro = PlaybackLogic.activeSkipSegment(at: 2450, duration: 2600, segments: segments, chapters: [])
        XCTAssertEqual(outro?.kind, .outro)
        XCTAssertEqual(outro?.label, "跳过片尾")

        let chapters = [
            PlaybackLogic.Chapter(index: 0, title: "Prologue", startTime: 0),
            PlaybackLogic.Chapter(index: 1, title: "OP", startTime: 60),
            PlaybackLogic.Chapter(index: 2, title: "Part A", startTime: 150),
            PlaybackLogic.Chapter(index: 3, title: "ED", startTime: 1320)
        ]
        let chapterIntro = PlaybackLogic.activeSkipSegment(at: 80, duration: 1410, segments: [], chapters: chapters)
        XCTAssertEqual(chapterIntro, PlaybackLogic.SkipSegment(kind: .intro, start: 60, end: 150))

        let normalChapter = PlaybackLogic.activeSkipSegment(at: 300, duration: 1410, segments: [], chapters: chapters)
        XCTAssertNil(normalChapter)

        let chapterOutro = PlaybackLogic.activeSkipSegment(at: 1350, duration: 1410, segments: [], chapters: chapters)
        XCTAssertEqual(chapterOutro, PlaybackLogic.SkipSegment(kind: .outro, start: 1320, end: 1410))
    }

    func testConfigurationRoundTripsBufferAndSkipIntroWithLegacyDefaults() throws {
        let config = VesperConfiguration(
            policy: .direct,
            pauseOnAudioOutputChange: false,
            autoPlayNextEpisode: true,
            playbackBufferMB: 1024,
            skipIntroEnabled: false
        )
        let data = try JSONEncoder().encode(config)
        let decoded = try VesperConfiguration.decode(from: data)
        XCTAssertEqual(decoded.playbackBufferMB, 1024)
        XCTAssertFalse(decoded.skipIntroEnabled)

        let legacyJSON = #"{"version":1,"policy":"remux"}"#.data(using: .utf8)!
        let legacyDecoded = try VesperConfiguration.decode(from: legacyJSON)
        XCTAssertEqual(legacyDecoded.playbackBufferMB, 512)
        XCTAssertTrue(legacyDecoded.skipIntroEnabled)
    }

    @MainActor
    func testStoreSearchHistoryAndHideContinueWatching() async {
        let suiteName = "vesper.test.polish.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = VesperStore(defaults: defaults)
        store.recordSearchHistory("沙丘")
        store.recordSearchHistory("繁花")
        store.recordSearchHistory("沙丘")
        XCTAssertEqual(store.searchHistory, ["沙丘", "繁花"])

        store.removeSearchHistory("沙丘")
        XCTAssertEqual(store.searchHistory, ["繁花"])
        store.clearSearchHistory()
        XCTAssertTrue(store.searchHistory.isEmpty)

        store.setDemo(true)
        let initialCount = store.continueWatching.count
        if let first = store.continueWatching.first {
            store.hideFromContinueWatching(first)
            XCTAssertEqual(store.continueWatching.count, initialCount - 1)
            XCTAssertTrue(store.hiddenContinueWatchingIDs.contains(first.seriesId ?? first.id))
            await store.restoreHiddenContinueWatching()
            XCTAssertTrue(store.hiddenContinueWatchingIDs.isEmpty)
        }
    }
}

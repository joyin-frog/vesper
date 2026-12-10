import AppKit
import Foundation
import XCTest
@testable import Vesper

final class VesperCoreTests: XCTestCase {
    private let client = JellyfinClient(
        address: URL(string: "https://media.example.com:8920")!,
        token: "test-token",
        deviceID: "test-device",
        userID: "user-1"
    )

    // MARK: - Address Parsing

    func testParseAddressAcceptsValidHTTPAndHTTPS() throws {
        XCTAssertEqual(try JellyfinClient.parseAddress("  HTTPS://nas.local:8096  ").absoluteString, "https://nas.local:8096")
        XCTAssertEqual(try JellyfinClient.parseAddress("http://192.168.1.10:8096").absoluteString, "http://192.168.1.10:8096")
    }

    func testParseAddressRejectsInvalidOrUnsafeInputs() {
        XCTAssertThrowsError(try JellyfinClient.parseAddress("ftp://nas.local"))
        XCTAssertThrowsError(try JellyfinClient.parseAddress("https://user:pass@nas.local"))
        XCTAssertThrowsError(try JellyfinClient.parseAddress("https://nas.local?token=1"))
        XCTAssertThrowsError(try JellyfinClient.parseAddress("https://nas.local#frag"))
        XCTAssertThrowsError(try JellyfinClient.parseAddress("not a url"))
    }

    // MARK: - Playback Policy & streamURL Negotiation

    func testDirectPolicyUsesStaticOriginalStreamForLocalVideoFile() throws {
        let source = makeMediaSource(
            id: "src-1",
            protocol: "File",
            videoType: "VideoFile",
            supportsDirectPlay: false,
            supportsDirectStream: false,
            supportsTranscoding: true,
            transcodingUrl: "/Videos/item-1/master.m3u8"
        )
        let (url, method) = try client.streamURL(item: "item-1", source: source, session: "sess-1", policy: .direct)
        XCTAssertEqual(method, "DirectPlay")
        XCTAssertTrue(url.absoluteString.contains("static=true"))
        XCTAssertTrue(url.path.hasSuffix("/Videos/item-1/stream"))
    }

    func testDirectPolicyRejectsDiscOrInfiniteSources() {
        let bluray = makeMediaSource(id: "src-bd", protocol: "File", videoType: "BluRay", supportsDirectPlay: true)
        XCTAssertThrowsError(try client.streamURL(item: "item-1", source: bluray, session: nil, policy: .direct)) { error in
            guard case JellyfinError.noSource = error else { return XCTFail("Expected noSource, got \(error)") }
        }

        let live = makeMediaSource(id: "src-live", protocol: "File", videoType: "VideoFile", isInfiniteStream: true, supportsDirectPlay: true)
        XCTAssertThrowsError(try client.streamURL(item: "item-1", source: live, session: nil, policy: .direct)) { error in
            guard case JellyfinError.noSource = error else { return XCTFail("Expected noSource, got \(error)") }
        }
    }

    func testRemuxPolicyRequestsStreamCopyWithoutReencode() throws {
        let source = makeMediaSource(
            id: "src-remux",
            protocol: "Http",
            videoType: "VideoFile",
            isRemote: true,
            supportsDirectPlay: false,
            supportsDirectStream: true,
            supportsTranscoding: true
        )
        let (url, method) = try client.streamURL(item: "item-1", source: source, session: "sess-1", policy: .remux)
        XCTAssertEqual(method, "DirectStream")
        XCTAssertTrue(url.absoluteString.contains("videoCodec=copy"))
        XCTAssertTrue(url.absoluteString.contains("audioCodec=copy"))
        XCTAssertTrue(url.absoluteString.contains("static=false"))
    }

    func testCompatibleDiscTranscodeDisablesBrokenSubtitleBurnIn() throws {
        let stream = "/Videos/item-1/master.m3u8?SubtitleMethod=Encode&subtitlestreamindex=3&VideoCodec=h264&AudioStreamIndex=1"
        let disc = makeMediaSource(id: "disc", protocol: "File", videoType: "BluRay",
                                   supportsDirectPlay: false, supportsTranscoding: true, transcodingUrl: stream)
        let (url, method) = try client.streamURL(item: "item-1", source: disc, session: nil, policy: .compatible)
        let query = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(method, "Transcode")
        XCTAssertEqual(query.first { $0.name == "SubtitleStreamIndex" }?.value, "-1")
        XCTAssertFalse(query.contains { $0.name.lowercased() == "subtitlemethod" })
        XCTAssertEqual(query.first { $0.name == "AudioStreamIndex" }?.value, "1")
        XCTAssertThrowsError(try client.streamURL(item: "item-1", source: disc, session: nil, policy: .direct))

        let regular = makeMediaSource(id: "regular", protocol: "File", videoType: "VideoFile",
                                      supportsDirectPlay: false, supportsTranscoding: true, transcodingUrl: stream)
        let (regularURL, _) = try client.streamURL(item: "item-1", source: regular, session: nil, policy: .compatible)
        XCTAssertTrue(regularURL.absoluteString.contains("SubtitleMethod=Encode"))
        XCTAssertTrue(MediaSource.hasBurnedInSubtitles(in: regularURL))
        XCTAssertFalse(MediaSource.hasBurnedInSubtitles(in: url))
    }

    func testSubtitleDeliveryKeepsOriginalFormatsAndFindsDiscTracks() throws {
        let disc = try JellyfinClient.makeDecoder().decode(MediaSource.self, from: Data("""
        {"Id":"disc","VideoType":"BluRay","MediaStreams":[
          {"Index":2,"Type":"Audio","Codec":"truehd"},
          {"Index":3,"Type":"Subtitle","Codec":"pgssub","IsExternal":false,"SupportsExternalStream":false},
          {"Index":4,"Type":"Subtitle","Codec":"ass","IsExternal":true}
        ]}
        """.utf8))
        let stream = try XCTUnwrap(URL(string: "https://media.example.com:8920/Videos/item-1/master.m3u8"))
        XCTAssertEqual(disc.separatelyLoadableSubtitles(method: "Transcode", url: stream, hasEmbedded: false).map(\.index), [3, 4])
        XCTAssertEqual(disc.separatelyLoadableSubtitles(method: "DirectPlay", url: stream, hasEmbedded: true).map(\.index), [4])
        let pgs = client.subtitleURL(item: "item-1", source: "disc", index: 3, codec: "hdmv_pgs_subtitle")
        XCTAssertEqual(pgs.pathExtension, "pgssub")
        XCTAssertEqual(JellyfinClient.SubtitleFormat(codec: "hdmv_pgs_subtitle").fileExtension, "sup")
        XCTAssertEqual(JellyfinClient.SubtitleFormat(codec: "dvd_subtitle").fileExtension, "mks")
        XCTAssertEqual(JellyfinClient.SubtitleFormat(codec: "ASS").fileExtension, "ass")
        XCTAssertEqual(JellyfinClient.SubtitleFormat(codec: "subrip").fileExtension, "srt")
    }

    func testCompatiblePolicyAllowsSameOriginTranscodeAndBlocksCrossOrigin() throws {
        let safeSource = makeMediaSource(
            id: "src-trans",
            protocol: "Http",
            videoType: "VideoFile",
            isRemote: true,
            supportsDirectPlay: false,
            supportsDirectStream: false,
            supportsTranscoding: true,
            transcodingUrl: "/Videos/item-1/main.m3u8?api_key=abc"
        )
        let (url, method) = try client.streamURL(item: "item-1", source: safeSource, session: nil, policy: .compatible)
        XCTAssertEqual(method, "Transcode")
        XCTAssertEqual(url.host, "media.example.com")
        XCTAssertEqual(url.port, 8920)

        let evilSource = makeMediaSource(
            id: "src-evil",
            protocol: "Http",
            videoType: "VideoFile",
            isRemote: true,
            supportsDirectPlay: false,
            supportsDirectStream: false,
            supportsTranscoding: true,
            transcodingUrl: "https://evil.example.net/stream.m3u8"
        )
        XCTAssertThrowsError(try client.streamURL(item: "item-1", source: evilSource, session: nil, policy: .compatible)) { error in
            guard case JellyfinError.unsafeStream = error else { return XCTFail("Expected unsafeStream, got \(error)") }
        }
    }

    // MARK: - Start Position & Sync Conflict Resolution

    func testResolveStartPositionRules() {
        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = Date(timeIntervalSince1970: 1_700_000_500)

        // Normal server resume
        XCTAssertEqual(
            PlaybackLogic.resolveStartPosition(
                itemID: "abc-123",
                sourceID: "ABC123",
                serverPosition: 120,
                serverPlayed: false,
                serverLastPlayed: t1,
                localCheckpoint: nil
            ),
            120
        )

        // Explicit restart always starts at 0
        XCTAssertEqual(
            PlaybackLogic.resolveStartPosition(
                itemID: "abc-123",
                sourceID: "abc-123",
                serverPosition: 120,
                serverPlayed: false,
                serverLastPlayed: t1,
                localCheckpoint: .init(position: 200, savedAt: t2),
                restart: true
            ),
            0
        )

        // Alternate cut never inherits server position blindly
        XCTAssertEqual(
            PlaybackLogic.resolveStartPosition(
                itemID: "abc-123",
                sourceID: "alternate-cut-999",
                serverPosition: 600,
                serverPlayed: false,
                serverLastPlayed: t1,
                localCheckpoint: nil
            ),
            0
        )
        XCTAssertEqual(
            PlaybackLogic.resolveStartPosition(
                itemID: "abc-123",
                sourceID: "alternate-cut-999",
                serverPosition: 600,
                serverPlayed: false,
                serverLastPlayed: t1,
                localCheckpoint: .init(position: 85, savedAt: t2)
            ),
            85
        )

        // Newer local checkpoint beats older server position
        XCTAssertEqual(
            PlaybackLogic.resolveStartPosition(
                itemID: "abc-123",
                sourceID: "abc-123",
                serverPosition: 100,
                serverPlayed: false,
                serverLastPlayed: t1,
                localCheckpoint: .init(position: 245, savedAt: t2)
            ),
            245
        )

        // Played item on server starts from 0 when no newer local checkpoint
        XCTAssertEqual(
            PlaybackLogic.resolveStartPosition(
                itemID: "abc-123",
                sourceID: "abc-123",
                serverPosition: 500,
                serverPlayed: true,
                serverLastPlayed: t2,
                localCheckpoint: .init(position: 300, savedAt: t1)
            ),
            0
        )
    }

    func testPendingReportConflictResolution() {
        let older = Date(timeIntervalSince1970: 1_700_000_000)
        let newer = Date(timeIntervalSince1970: 1_700_000_500)

        // Never overwrite already-played item on server
        XCTAssertFalse(
            PlaybackLogic.shouldApplyPendingReport(
                remotePositionTicks: 0,
                remotePlayed: true,
                remoteLastPlayed: older,
                pendingPositionTicks: 500_000_000,
                pendingSavedAt: newer
            )
        )

        // Allow when remote is empty
        XCTAssertTrue(
            PlaybackLogic.shouldApplyPendingReport(
                remotePositionTicks: 0,
                remotePlayed: false,
                remoteLastPlayed: nil,
                pendingPositionTicks: 500_000_000,
                pendingSavedAt: newer
            )
        )

        // Refuse overwriting different remote progress without a comparable older timestamp
        XCTAssertFalse(
            PlaybackLogic.shouldApplyPendingReport(
                remotePositionTicks: 900_000_000,
                remotePlayed: false,
                remoteLastPlayed: nil,
                pendingPositionTicks: 500_000_000,
                pendingSavedAt: newer
            )
        )

        // Allow when local pending report is newer than server's lastPlayedDate
        XCTAssertTrue(
            PlaybackLogic.shouldApplyPendingReport(
                remotePositionTicks: 900_000_000,
                remotePlayed: false,
                remoteLastPlayed: older,
                pendingPositionTicks: 500_000_000,
                pendingSavedAt: newer
            )
        )
    }

    // MARK: - Subtitle Merging & Deduplication

    func testMergeSubtitlesDeduplicatesLoadedExternalSubtitle() {
        let extURL = "https://media.example.com:8920/Videos/item-1/src-1/Subtitles/3/0/Stream.ass"
        let externalSources = [
            PlaybackLogic.ExternalSubtitleSource(index: 3, title: "简英双语 ASS", url: extURL),
            PlaybackLogic.ExternalSubtitleSource(index: 4, title: "English SRT", url: "https://media.example.com:8920/Videos/item-1/src-1/Subtitles/4/0/Stream.srt")
        ]
        let mpvTracks = [
            PlaybackLogic.RawSubtitleTrack(id: "1", title: "内嵌简中", language: "chi", selected: false, externalFilename: nil),
            PlaybackLogic.RawSubtitleTrack(id: "2", title: "Stream.ass", language: nil, selected: true, externalFilename: extURL)
        ]

        let merged = PlaybackLogic.mergeSubtitles(
            mpvTracks: mpvTracks,
            externalSources: externalSources,
            loadedExternalURLs: [3: extURL]
        )

        XCTAssertEqual(merged.count, 3)
        XCTAssertEqual(merged[0], PlaybackSession.Track(id: "1", title: "内嵌简中", selected: false))
        XCTAssertEqual(merged[1], PlaybackSession.Track(id: "2", title: "简英双语 ASS", selected: true))
        XCTAssertEqual(merged[2], PlaybackSession.Track(id: "server-4", title: "English SRT", selected: false))
    }

    // MARK: - Detail Season & Episode Auto-Selection

    @MainActor
    func testPreferredSeasonSkipsSpecialsAndHonorsNextUp() {
        let specials = JellyfinItem(id: "s0", name: "特别篇", type: "Season", indexNumber: 0)
        let s1 = JellyfinItem(id: "s1", name: "第 1 季", type: "Season", indexNumber: 1)
        let s2 = JellyfinItem(id: "s2", name: "第 2 季", type: "Season", indexNumber: 2)

        XCTAssertEqual(DetailPage.preferredSeasonID(seasons: [specials, s1, s2], nextUp: nil), "s1")

        let nextUp = JellyfinItem(id: "ep203", name: "Ep 3", type: "Episode", seasonId: "s2", indexNumber: 3, parentIndexNumber: 2)
        XCTAssertEqual(DetailPage.preferredSeasonID(seasons: [specials, s1, s2], nextUp: nextUp), "s2")
    }

    @MainActor
    func testPreferredEpisodeSelectsNextUpOrFirstUnwatched() {
        let e1 = JellyfinItem(id: "e1", name: "E1", userData: .init(played: true))
        let e2 = JellyfinItem(id: "e2", name: "E2", userData: .init(played: false))
        let e3 = JellyfinItem(id: "e3", name: "E3", userData: .init(played: false))

        XCTAssertEqual(DetailPage.preferredEpisode(in: [e1, e2, e3], preferredID: "e3")?.id, "e3")
        XCTAssertEqual(DetailPage.preferredEpisode(in: [e1, e2, e3], preferredID: nil)?.id, "e2")
    }

    // MARK: - Two-Tier Artwork Cache

    func testArtworkCachePersistsToDiskAndDeduplicatesFetches() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("VesperTests-Artwork-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let pngData = try make1x1PNGData()
        let url = URL(string: "https://media.example.com/Items/1/Images/Primary?tag=v1")!
        let counter = FetchCounter()

        let cache1 = ArtworkCache(directory: tempDir)
        async let img1 = cache1.image(for: url) { _ in
            await counter.increment()
            try? await Task.sleep(for: .milliseconds(40))
            return pngData
        }
        async let img2 = cache1.image(for: url) { _ in
            await counter.increment()
            try? await Task.sleep(for: .milliseconds(40))
            return pngData
        }
        let (a, b) = await (img1, img2)
        XCTAssertNotNil(a)
        XCTAssertNotNil(b)
        let fetchCount = await counter.count
        XCTAssertEqual(fetchCount, 1)
        XCTAssertNotNil(cache1.cachedImage(for: url))

        // Fresh cache instance should hit disk without calling fetcher
        let cache2 = ArtworkCache(directory: tempDir)
        XCTAssertNil(cache2.cachedImage(for: url))
        let fromDisk = await cache2.image(for: url) { _ in
            await counter.increment()
            return pngData
        }
        XCTAssertNotNil(fromDisk)
        let countAfterDisk = await counter.count
        XCTAssertEqual(countAfterDisk, 1)

        await cache2.clearSync()
        XCTAssertNil(cache2.cachedImage(for: url))
    }

    // MARK: - Sleep Preventer & Configuration

    func testSleepPreventerTogglesCleanly() {
        let preventer = SleepPreventer()
        XCTAssertFalse(preventer.isActive)
        preventer.setActive(true)
        XCTAssertTrue(preventer.isActive)
        preventer.setActive(false)
        XCTAssertFalse(preventer.isActive)
    }

    func testConfigurationRoundTripAndVersionValidation() throws {
        let original = VesperConfiguration(version: VesperConfiguration.currentVersion, policy: .remux, pauseOnAudioOutputChange: false)
        let data = try JSONEncoder().encode(original)
        let decoded = try VesperConfiguration.decode(from: data)
        XCTAssertEqual(decoded, original)

        // Backward compatibility with v1 JSON missing pauseOnAudioOutputChange
        let legacyV1 = Data("{\"version\": 1, \"policy\": \"direct\"}".utf8)
        let legacyDecoded = try VesperConfiguration.decode(from: legacyV1)
        XCTAssertEqual(legacyDecoded.policy, .direct)
        XCTAssertTrue(legacyDecoded.pauseOnAudioOutputChange)

        let futureVersion = Data("{\"version\": 99, \"policy\": \"direct\"}".utf8)
        XCTAssertThrowsError(try VesperConfiguration.decode(from: futureVersion))

        let malformed = Data("{\"policy\": \"unknown\"}".utf8)
        XCTAssertThrowsError(try VesperConfiguration.decode(from: malformed))
    }

    // MARK: - Smart Audio & Subtitle Selection

    func testAudioSelectorPrefersOriginalHighQualityAndSkipsCommentary() {
        let tracks = [
            TrackSelector.AudioCandidate(id: "1", title: "Director's Commentary", language: "eng", codec: "ac3", channels: 2, isDefault: true),
            TrackSelector.AudioCandidate(id: "2", title: "English Stereo", language: "eng", codec: "aac", channels: 2, isDefault: false),
            TrackSelector.AudioCandidate(id: "3", title: "English TrueHD Atmos", language: "eng", codec: "truehd", channels: 8, isDefault: false),
            TrackSelector.AudioCandidate(id: "4", title: "国语配音", language: "chi", codec: "dts-hd ma", channels: 6, isDefault: false)
        ]

        let selected = TrackSelector.selectDefaultAudio(from: tracks)
        XCTAssertEqual(selected?.id, "3")

        let chinesePreferred = TrackSelector.selectDefaultAudio(from: tracks, preferredLanguage: "zh-CN")
        XCTAssertEqual(chinesePreferred?.id, "4")
    }

    func testSubtitleSelectorPrioritizesBilingualThenSimplifiedThenTraditionalThenEnglish() {
        let all = [
            TrackSelector.SubtitleCandidate(id: "1", title: "English SDH", language: "eng", codec: "srt", isDefault: true, isForced: false, isSDH: true, isExternal: false),
            TrackSelector.SubtitleCandidate(id: "2", title: "繁體中文", language: "chi", codec: "ass", isDefault: false, isForced: false, isSDH: false, isExternal: false),
            TrackSelector.SubtitleCandidate(id: "3", title: "简体中文 Forced", language: "chi", codec: "ass", isDefault: false, isForced: true, isSDH: false, isExternal: false),
            TrackSelector.SubtitleCandidate(id: "4", title: "简体中文", language: "chi", codec: "srt", isDefault: false, isForced: false, isSDH: false, isExternal: false),
            TrackSelector.SubtitleCandidate(id: "server-5", title: "简英双语特效", language: "chi", codec: "ass", isDefault: false, isForced: false, isSDH: false, isExternal: true)
        ]

        XCTAssertEqual(TrackSelector.selectDefaultSubtitle(from: all)?.id, "server-5")

        // Without bilingual -> clean Simplified beats Forced Simplified & Traditional
        let withoutBilingual = Array(all.dropLast())
        XCTAssertEqual(TrackSelector.selectDefaultSubtitle(from: withoutBilingual)?.id, "4")

        // Clean English beats SDH English
        let englishOnly = [
            TrackSelector.SubtitleCandidate(id: "1", title: "English (SDH)", language: "eng", codec: "srt", isDefault: true, isForced: false, isSDH: true, isExternal: false),
            TrackSelector.SubtitleCandidate(id: "2", title: "English", language: "eng", codec: "srt", isDefault: false, isForced: false, isSDH: false, isExternal: false)
        ]
        XCTAssertEqual(TrackSelector.selectDefaultSubtitle(from: englishOnly)?.id, "2")

        let koreanOnly = TrackSelector.SubtitleCandidate(id: "3", title: "한국어", language: "kor", codec: "srt",
                                                         isDefault: false, isForced: false, isSDH: false, isExternal: false)
        XCTAssertEqual(TrackSelector.selectDefaultSubtitle(from: [koreanOnly])?.id, "3")
        XCTAssertEqual(TrackSelector.selectPreferredSubtitle(from: [koreanOnly], preference: .init(subtitleDisabled: true)), .disable)
    }

    // MARK: - Sanitized Diagnostics Logger

    func testDiagnosticLogSanitizesCredentialsAndExports() async {
        let raw = """
        Authorization: MediaBrowser Client="Vesper", Token="topsecret123"
        URL=https://alice:hunter2@nas.local:8920/Videos/1/stream?api_key=k999&token=t888
        Body={"Username":"alice","Pw":"myPass!","AccessToken":"tok777"}
        """
        let clean = DiagnosticLog.sanitize(raw)
        XCTAssertFalse(clean.contains("topsecret123"))
        XCTAssertFalse(clean.contains("hunter2"))
        XCTAssertFalse(clean.contains("k999"))
        XCTAssertFalse(clean.contains("t888"))
        XCTAssertFalse(clean.contains("myPass!"))
        XCTAssertFalse(clean.contains("tok777"))
        XCTAssertTrue(clean.contains("<redacted>"))

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("VesperTests-Log-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let logger = DiagnosticLog(directory: tempDir)
        await logger.record(.warning, .mpv, "Request failed with api_key=secret999")
        let exported = await logger.exportText(diagnosticsSummary: PlaybackDiagnostics(playMethod: "DirectPlay").formattedReport(title: "Dune"))
        XCTAssertTrue(exported.contains("DirectPlay"))
        XCTAssertFalse(exported.contains("secret999"))
        XCTAssertTrue(exported.contains("api_key=<redacted>"))
    }

    // MARK: - Helpers

    private func makeMediaSource(
        id: String,
        protocol proto: String? = "File",
        videoType: String? = "VideoFile",
        isRemote: Bool? = false,
        requiresOpening: Bool? = false,
        isInfiniteStream: Bool? = false,
        supportsDirectPlay: Bool? = true,
        supportsDirectStream: Bool? = false,
        supportsTranscoding: Bool? = false,
        transcodingUrl: String? = nil
    ) -> MediaSource {
        MediaSource(
            id: id,
            name: id,
            container: "mkv",
            protocol: proto,
            videoType: videoType,
            isRemote: isRemote,
            requiresOpening: requiresOpening,
            isInfiniteStream: isInfiniteStream,
            supportsDirectPlay: supportsDirectPlay,
            supportsDirectStream: supportsDirectStream,
            supportsTranscoding: supportsTranscoding,
            transcodingUrl: transcodingUrl,
            mediaStreams: nil
        )
    }

    private func make1x1PNGData() throws -> Data {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 1,
            pixelsHigh: 1,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }
}

private actor FetchCounter {
    private(set) var count = 0
    func increment() { count += 1 }
}

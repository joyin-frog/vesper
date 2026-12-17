import Foundation
import XCTest
@testable import Vesper

final class AutoEnrichmentV110Tests: XCTestCase {

    // MARK: - 1. TMDB Credential Classification & Query Normalization

    func testTMDBCredentialClassificationSupportsV3KeyAndV4BearerToken() {
        XCTAssertNil(TMDBCredentials.classify("   "))
        XCTAssertEqual(
            TMDBCredentials.classify("a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4"),
            .apiKey("a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4")
        )
        let jwt = "eyJhbGciOiJIUzI1NiJ9.eyJhdWQiOiJ0ZXN0In0.signature1234567890"
        XCTAssertEqual(TMDBCredentials.classify(" \(jwt) \n"), .bearerToken(jwt))
    }

    func testTMDBQueryNormalizerCleansNoisyNASFilenames() {
        let noisy = TMDBQueryNormalizer.normalize(title: "Oppenheimer.2023.2160p.UHD.BluRay.REMUX.HEVC-GROUP")
        XCTAssertEqual(noisy.query, "Oppenheimer")
        XCTAssertEqual(noisy.year, 2023)

        let bracketed = TMDBQueryNormalizer.normalize(title: "[4K] 肖申克的救赎 (1994) 1080p")
        XCTAssertEqual(bracketed.query, "肖申克的救赎")
        XCTAssertEqual(bracketed.year, 1994)

        let hintYear = TMDBQueryNormalizer.normalize(title: "沙丘2", year: 2024)
        XCTAssertEqual(hintYear.query, "沙丘2")
        XCTAssertEqual(hintYear.year, 2024)
    }

    func testTMDBSearchAndLogoSelectionPreferExactYearAndChineseAssets() {
        let results: [TMDBClient.SearchResult] = [
            .init(id: 1, title: "Dune", name: nil, originalTitle: "Dune", originalName: nil,
                  releaseDate: "1984-12-14", firstAirDate: nil, posterPath: "/old.jpg", backdropPath: nil, popularity: 35),
            .init(id: 2, title: "沙丘", name: nil, originalTitle: "Dune", originalName: nil,
                  releaseDate: "2021-09-15", firstAirDate: nil, posterPath: "/new.jpg", backdropPath: "/bg.jpg", popularity: 80)
        ]
        let best = TMDBClient.pickBestSearchResult(results, query: "Dune", targetYear: 2021)
        XCTAssertEqual(best?.id, 2)

        let logos: [TMDBClient.ImageAsset] = [
            .init(filePath: "/fr.png", iso6391: "fr", voteAverage: 9.0),
            .init(filePath: "/en.png", iso6391: "en", voteAverage: 8.5),
            .init(filePath: "/zh.png", iso6391: "zh", voteAverage: 6.0)
        ]
        XCTAssertEqual(TMDBClient.pickBestLogo(from: logos), "/zh.png")
    }

    // MARK: - 2. Non-Destructive Merging & Account-Isolated Enrichment Cache

    func testEnrichmentMergeNeverOverwritesExistingJellyfinFields() {
        let existing = JellyfinItem(
            id: "m1",
            name: "Existing Movie",
            type: "Movie",
            overview: "Jellyfin 原有简介",
            communityRating: 8.1,
            genres: ["科幻"]
        )
        let enriched = EnrichedMedia(
            tmdbID: 99,
            mediaType: "movie",
            posterPath: "/poster.jpg",
            backdropPath: "/backdrop.jpg",
            logoPath: "/logo.png",
            overview: "TMDB 简介",
            genres: ["动作", "冒险"],
            rating: 9.0,
            personAvatars: ["denis villeneuve": "/dv.jpg"],
            fetchedAt: Date()
        )

        let mergedExisting = EnrichmentCoordinator.mergeMissingFields(into: existing, using: enriched)
        XCTAssertEqual(mergedExisting.overview, "Jellyfin 原有简介")
        XCTAssertEqual(mergedExisting.genres, ["科幻"])
        XCTAssertEqual(mergedExisting.communityRating, 8.1)

        let missing = JellyfinItem(id: "m2", name: "Missing Meta", type: "Movie")
        let mergedMissing = EnrichmentCoordinator.mergeMissingFields(into: missing, using: enriched)
        XCTAssertEqual(mergedMissing.overview, "TMDB 简介")
        XCTAssertEqual(mergedMissing.genres, ["动作", "冒险"])
        XCTAssertEqual(mergedMissing.communityRating, 9.0)
        XCTAssertEqual(
            enriched.personAvatarURL(for: "  Denis Villeneuve ")?.absoluteString,
            "https://image.tmdb.org/t/p/w300/dv.jpg"
        )
    }

    func testNeedsEnrichmentSkipsDemoAndCompleteItems() {
        let complete = JellyfinItem(
            id: "ok-1",
            name: "Complete",
            type: "Movie",
            overview: "Has overview",
            imageTags: ["Primary": "tag1"],
            backdropImageTags: ["bg1"]
        )
        XCTAssertFalse(EnrichmentCoordinator.needsEnrichment(complete))

        let demo = JellyfinItem(id: "demo-1", name: "Demo", type: "Movie")
        XCTAssertFalse(EnrichmentCoordinator.needsEnrichment(demo))

        let missingBackdrop = JellyfinItem(
            id: "m-nobg",
            name: "No Backdrop",
            type: "Movie",
            overview: "Has overview",
            imageTags: ["Primary": "tag1"]
        )
        XCTAssertTrue(EnrichmentCoordinator.needsEnrichment(missingBackdrop))
    }

    func testMetadataEnrichmentCacheIsolatesAccountsAndNegativeCache() async {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vesper-enrichment-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let cache = MetadataEnrichmentCache(directory: dir)
        let sample = EnrichedMedia(
            tmdbID: 550,
            mediaType: "movie",
            posterPath: "/p.jpg",
            backdropPath: "/b.jpg",
            logoPath: nil,
            overview: "测试简介",
            genres: ["剧情"],
            rating: 8.8,
            personAvatars: [:],
            fetchedAt: Date()
        )

        _ = await cache.markNotFound(itemID: "x1", serverID: "s1", userID: "u1")
        let negPayload = await cache.load(serverID: "s1", userID: "u1")
        XCTAssertTrue(MetadataEnrichmentCache.isFreshNegative(negPayload.notFound["x1"]))

        // Upserting clears negative entry for that item.
        _ = await cache.upsert(sample, for: "x1", serverID: "s1", userID: "u1")
        let u1Payload = await cache.load(serverID: "s1", userID: "u1")
        let u2Payload = await cache.load(serverID: "s1", userID: "u2")
        XCTAssertEqual(u1Payload.records["x1"]?.tmdbID, 550)
        XCTAssertNil(u1Payload.notFound["x1"])
        XCTAssertTrue(u2Payload.records.isEmpty, "Different user on same server must be isolated")

        let bytes = await cache.diskUsageBytes()
        XCTAssertGreaterThan(bytes, 0)
        await cache.clear(serverID: "s1", userID: "u1")
        let afterClear = await cache.load(serverID: "s1", userID: "u1")
        XCTAssertTrue(afterClear.records.isEmpty)
    }

    // MARK: - 3. Assrt Scoring, Error Mapping & Safe ZIP Subtitle Extraction

    func testAssrtScoringAndErrorStatusMapping() {
        XCTAssertEqual(AssrtError.fromHTTPStatus(401), .authentication)
        XCTAssertEqual(AssrtError.fromHTTPStatus(429), .quota)
        XCTAssertNil(AssrtError.fromAPIStatus(0))
        XCTAssertEqual(AssrtError.fromAPIStatus(20000), .authentication)
        XCTAssertEqual(AssrtError.fromAPIStatus(30900), .quota)

        let files: [AssrtSubtitle.FileEntry] = [
            .init(name: "movie.eng.srt", url: URL(string: "https://example.com/1.srt")!),
            .init(name: "movie.cht.srt", url: URL(string: "https://example.com/2.srt")!),
            .init(name: "movie.chs&eng.双语特效.ass", url: URL(string: "https://example.com/3.ass")!)
        ]
        let picked = AssrtClient.pickBestFileEntry(from: files, preferredLanguage: "chi")
        XCTAssertEqual(picked?.name, "movie.chs&eng.双语特效.ass")
    }

    func testSubtitleArchiveExtractorSafelyPicksBestChineseSubtitleFromZIP() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vesper-zip-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let engFile = dir.appendingPathComponent("movie.eng.srt")
        let chsFile = dir.appendingPathComponent("movie.chs.双语.ass")
        try "1\n00:00:01,000 --> 00:00:02,000\nHello\n".write(to: engFile, atomically: true, encoding: .utf8)
        try "[Script Info]\nTitle: Chinese\n".write(to: chsFile, atomically: true, encoding: .utf8)

        let zipURL = dir.appendingPathComponent("subs.zip")
        let zipProc = Process()
        zipProc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zipProc.currentDirectoryURL = dir
        zipProc.arguments = ["-q", zipURL.path, engFile.lastPathComponent, chsFile.lastPathComponent]
        try zipProc.run()
        zipProc.waitUntilExit()
        XCTAssertEqual(zipProc.terminationStatus, 0)

        let zipData = try Data(contentsOf: zipURL)
        XCTAssertTrue(SubtitleArchiveExtractor.isZIP(zipData))

        let extracted = try SubtitleArchiveExtractor.extractBestSubtitle(fromZIP: zipData, preferredLanguage: "chi")
        XCTAssertEqual(extracted.ext, "ass")
        XCTAssertEqual(extracted.filename, "movie.chs.双语.ass")
        XCTAssertTrue(String(decoding: extracted.data, as: UTF8.self).contains("Title: Chinese"))
    }

    // MARK: - 4. Subtitle Language Eligibility & Dual-Source Auto Queue

    func testSubtitleLanguageMatcherDetectsExistingAndMissingPreferredTracks() throws {
        let chineseJSON = #"{"id":"s1","name":"Main","container":"mkv","mediaStreams":[{"index":2,"type":"Subtitle","language":"chi","displayTitle":"简体中文 (ASS)","codec":"ass","isDefault":true,"isExternal":false,"isTextSubtitleStream":true}]}"#
        let hasChinese = try JSONDecoder().decode(MediaSource.self, from: Data(chineseJSON.utf8))
        XCTAssertTrue(SubtitleLanguageMatcher.hasPreferredSubtitle(mediaSources: [hasChinese], preferredLanguage: "chi"))

        // "Disc" contains "sc" substring — must NOT falsely match Simplified Chinese "sc" word token.
        let englishJSON = #"{"id":"s2","name":"Main","container":"mkv","mediaStreams":[{"index":2,"type":"Subtitle","language":"eng","title":"Disc Commentary","displayTitle":"English (Disc)","codec":"srt","isDefault":false,"isExternal":false,"isTextSubtitleStream":true}]}"#
        let onlyEnglish = try JSONDecoder().decode(MediaSource.self, from: Data(englishJSON.utf8))
        XCTAssertFalse(SubtitleLanguageMatcher.hasPreferredSubtitle(mediaSources: [onlyEnglish], preferredLanguage: "chi"))
        XCTAssertTrue(SubtitleLanguageMatcher.hasPreferredSubtitle(mediaSources: [onlyEnglish], preferredLanguage: "eng"))
    }

    @MainActor
    func testAutoSubtitleQueuePriorityOrderingAndDualSourceQuotaFailover() {
        let cw = [JellyfinItem(id: "cw-1", name: "Continue Movie", type: "Movie")]
        let recent = [
            JellyfinItem(id: "cw-1", name: "Continue Movie", type: "Movie"), // duplicate
            JellyfinItem(id: "rec-1", name: "Recent Ep", type: "Episode")
        ]
        let library = [
            JellyfinItem(id: "series-1", name: "Series Container", type: "Series"), // excluded
            JellyfinItem(id: "demo-1", name: "Demo", type: "Movie"), // excluded
            JellyfinItem(id: "lib-1", name: "Library Movie", type: "Movie")
        ]

        let ordered = AutoSubtitleQueue.buildPrioritizedItems(
            continueWatching: cw,
            recent: recent,
            library: library
        )
        XCTAssertEqual(ordered.map(\.id), ["cw-1", "rec-1", "lib-1"])

        let suiteName = "vesper.test.autosub.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let queue = AutoSubtitleQueue(defaults: defaults)
        queue.configure(enabled: true, preferredLanguage: "chi", hasOpenSubtitlesKey: true, hasAssrtToken: true)
        XCTAssertEqual(queue.availableProviders(), [.assrt, .openSubtitles])

        // Assrt hits quota -> fails over seamlessly to OpenSubtitles.
        queue.recordQuotaCooldown(for: .assrt)
        XCTAssertEqual(queue.availableProviders(), [.openSubtitles])

        // Both hit quota -> queue pauses until next reset.
        queue.recordQuotaCooldown(for: .openSubtitles)
        XCTAssertTrue(queue.availableProviders().isEmpty)
    }

    func testVesperConfigurationPreservesV11TogglesAndDefaultsLegacyJSONSafely() throws {
        let legacyJSON = #"{"version":1,"policy":"direct"}"#
        let decodedLegacy = try VesperConfiguration.decode(from: Data(legacyJSON.utf8))
        XCTAssertFalse(decodedLegacy.tmdbAutoEnrichmentEnabled)
        XCTAssertFalse(decodedLegacy.autoDownloadSubtitlesEnabled)

        let config = VesperConfiguration(
            policy: .direct,
            tmdbAutoEnrichmentEnabled: true,
            autoDownloadSubtitlesEnabled: true
        )
        let data = try JSONEncoder().encode(config)
        let decoded = try VesperConfiguration.decode(from: data)
        XCTAssertTrue(decoded.tmdbAutoEnrichmentEnabled)
        XCTAssertTrue(decoded.autoDownloadSubtitlesEnabled)
    }
}

import Foundation
import XCTest
@testable import Vesper

final class SubtitleAggregatorTests: XCTestCase {
    private var suiteName = ""

    override func setUp() {
        super.setUp()
        suiteName = "vesper.test.aggregator.\(UUID().uuidString)"
    }

    override func tearDown() {
        if !suiteName.isEmpty {
            UserDefaults.standard.removePersistentDomain(forName: suiteName)
        }
        super.tearDown()
    }

    // MARK: - Helpers

    private func makeChineseSRT(lines: Int = 20) -> Data {
        var out = ""
        for i in 1...lines {
            let start = i * 2
            let end = start + 1
            out += "\(i)\n00:00:\(String(format: "%02d", start)),000 --> 00:00:\(String(format: "%02d", end)),500\n这是第\(i)句测试中文字幕内容。\n\n"
        }
        return Data(out.utf8)
    }

    private func makeEnglishSRT(lines: Int = 20) -> Data {
        var out = ""
        for i in 1...lines {
            let start = i * 2
            let end = start + 1
            out += "\(i)\n00:00:\(String(format: "%02d", start)),000 --> 00:00:\(String(format: "%02d", end)),500\nThis is English test subtitle line number \(i).\n\n"
        }
        return Data(out.utf8)
    }

    private final class MockSubtitleProvider: SubtitleProvider, @unchecked Sendable {
        let meta: ProviderMeta
        let kind: SubtitleProviderKind
        private let searchHandler: @Sendable (SubtitleSearchRequest) async -> ProviderResult<[SubtitleSearchCandidate]>
        private let downloadHandler: @Sendable (SubtitleSearchCandidate, String) async -> ProviderResult<DownloadedSubtitlePayload>
        private(set) var searchCalls = 0
        private(set) var downloadCalls = 0

        init(
            kind: SubtitleProviderKind,
            search: @escaping @Sendable (SubtitleSearchRequest) async -> ProviderResult<[SubtitleSearchCandidate]>,
            download: @escaping @Sendable (SubtitleSearchCandidate, String) async -> ProviderResult<DownloadedSubtitlePayload>
        ) {
            self.kind = kind
            self.meta = ProviderMeta(
                id: kind.rawValue,
                displayName: kind.displayName,
                mode: kind == .builtinPublic ? .builtin : .byok,
                supportsChineseEffects: kind == .assrt,
                requiresCredentials: kind != .builtinPublic
            )
            self.searchHandler = search
            self.downloadHandler = download
        }

        func verify() async -> ProviderHealth { .ready }

        func search(_ request: SubtitleSearchRequest) async -> ProviderResult<[SubtitleSearchCandidate]> {
            searchCalls += 1
            return await searchHandler(request)
        }

        func download(_ candidate: SubtitleSearchCandidate, preferredLanguage: String) async -> ProviderResult<DownloadedSubtitlePayload> {
            downloadCalls += 1
            return await downloadHandler(candidate, preferredLanguage)
        }
    }

    // MARK: - Tests

    func testAssrtRateLimitFailsOverToOpenSubtitlesAndRecoversAfterCooldown() async {
        let srtData = makeChineseSRT()
        let baseNow = Date(timeIntervalSince1970: 1_800_000_000)

        let assrt = MockSubtitleProvider(
            kind: .assrt,
            search: { _ in .failure(.rateLimited(retryAfterSeconds: 600)) },
            download: { _, _ in .miss }
        )
        let osCandidate = SubtitleSearchCandidate(
            id: "opensubtitles:42",
            providerID: "opensubtitles",
            providerKind: .openSubtitles,
            remoteID: 42,
            title: "Dune.2021.BluRay.chs",
            language: "zh-cn",
            filename: "Dune.2021.BluRay.chs.srt",
            score: 90,
            isStrongReleaseMatch: true
        )
        let os = MockSubtitleProvider(
            kind: .openSubtitles,
            search: { _ in .hit([osCandidate]) },
            download: { candidate, _ in
                .hit(DownloadedSubtitlePayload(
                    data: srtData,
                    fileExtension: "srt",
                    title: candidate.title,
                    language: candidate.language,
                    remoteID: candidate.remoteID,
                    providerID: candidate.providerID,
                    providerKind: .openSubtitles
                ))
            }
        )

        let aggregator = SubtitleAggregator(
            providers: [assrt, os],
            priorityOrder: [.assrt, .openSubtitles],
            enabledKinds: [.assrt, .openSubtitles],
            defaultsSuiteName: suiteName
        )

        let request = SubtitleSearchRequest(keyword: "Dune", preferredLanguage: "chi")
        let outcome = await aggregator.resolveBestAndDownload(
            request: request,
            configuredKinds: [.assrt, .openSubtitles],
            recordStats: true,
            now: baseNow
        )

        guard case .downloaded(let payload) = outcome else {
            return XCTFail("Expected failover download from OpenSubtitles, got \(outcome)")
        }
        XCTAssertEqual(payload.providerKind, .openSubtitles)
        XCTAssertEqual(assrt.searchCalls, 1)
        XCTAssertEqual(os.searchCalls, 1)

        // Assrt must now be cooling down at baseNow + 100s
        let isCooling = await aggregator.isInCooldown(.assrt, now: baseNow.addingTimeInterval(100))
        XCTAssertTrue(isCooling)
        let healthDuringCooldown = await aggregator.health(for: .assrt, isConfigured: true, now: baseNow.addingTimeInterval(100))
        if case .coolingDown = healthDuringCooldown {
            // Expected
        } else {
            XCTFail("Expected coolingDown health, got \(healthDuringCooldown)")
        }

        // After 601 seconds cooldown expires and Assrt becomes available again
        let isCoolingAfter = await aggregator.isInCooldown(.assrt, now: baseNow.addingTimeInterval(601))
        XCTAssertFalse(isCoolingAfter)
        let stats = await aggregator.currentStats()
        XCTAssertEqual(stats.matched, 1)
        XCTAssertEqual(stats.notFound, 0)
    }

    func testStrongReleaseMatchGateBlocksWeakOrMissingReleaseHint() async {
        let srtData = makeChineseSRT()
        let weakCandidate = SubtitleSearchCandidate(
            id: "assrt:10",
            providerID: "assrt",
            providerKind: .assrt,
            remoteID: 10,
            title: "Movie.2024.WEB-DL.chs",
            language: "zh",
            filename: "Movie.2024.WEB-DL.chs.srt",
            score: 80,
            isStrongReleaseMatch: false
        )
        let assrt = MockSubtitleProvider(
            kind: .assrt,
            search: { _ in .hit([weakCandidate]) },
            download: { candidate, _ in
                .hit(DownloadedSubtitlePayload(
                    data: srtData,
                    fileExtension: "srt",
                    title: candidate.title,
                    language: "chi",
                    remoteID: candidate.remoteID,
                    providerID: "assrt",
                    providerKind: .assrt
                ))
            }
        )
        let aggregator = SubtitleAggregator(
            providers: [assrt],
            priorityOrder: [.assrt],
            enabledKinds: [.assrt],
            defaultsSuiteName: suiteName
        )

        // 1. Missing releaseHint entirely -> short-circuits with zero provider calls
        let noHintRequest = SubtitleSearchRequest(
            keyword: "Movie",
            preferredLanguage: "chi",
            releaseHint: nil,
            requireStrongReleaseMatch: true
        )
        let noHintOutcome = await aggregator.resolveBestAndDownload(
            request: noHintRequest,
            configuredKinds: [.assrt]
        )
        if case .notFound = noHintOutcome {} else { XCTFail("Expected notFound when releaseHint missing") }
        XCTAssertEqual(assrt.searchCalls, 0)

        // 2. Strong BluRay hint, but provider only returns non-strong WEB-DL -> rejected before download
        let blurayHint = SubtitleCandidateScorer.ReleaseHint.parse("Movie.2024.2160p.BluRay.REMUX-FraMeSToR.mkv")
        let strictRequest = SubtitleSearchRequest(
            keyword: "Movie",
            preferredLanguage: "chi",
            releaseHint: blurayHint,
            requireStrongReleaseMatch: true
        )
        let strictOutcome = await aggregator.resolveBestAndDownload(
            request: strictRequest,
            configuredKinds: [.assrt]
        )
        if case .notFound = strictOutcome {} else { XCTFail("Expected notFound when candidate fails strong match") }
        XCTAssertEqual(assrt.searchCalls, 1)
        XCTAssertEqual(assrt.downloadCalls, 0)

        let stats = await aggregator.currentStats()
        XCTAssertEqual(stats.notFound, 2)
        XCTAssertEqual(stats.matched, 0)
    }

    func testEnglishCompanionModePrioritizesOpenSubtitlesAndVerifiesEnglishContent() async {
        let englishData = makeEnglishSRT()
        let chineseData = makeChineseSRT()

        let assrt = MockSubtitleProvider(
            kind: .assrt,
            search: { _ in
                .hit([SubtitleSearchCandidate(
                    id: "assrt:1",
                    providerID: "assrt",
                    providerKind: .assrt,
                    remoteID: 1,
                    title: "Chinese.srt",
                    language: "zh",
                    filename: "Chinese.srt",
                    score: 99,
                    isStrongReleaseMatch: true
                )])
            },
            download: { candidate, _ in
                .hit(DownloadedSubtitlePayload(
                    data: chineseData,
                    fileExtension: "srt",
                    title: candidate.title,
                    language: "zh",
                    remoteID: 1,
                    providerID: "assrt",
                    providerKind: .assrt
                ))
            }
        )
        let os = MockSubtitleProvider(
            kind: .openSubtitles,
            search: { _ in
                .hit([SubtitleSearchCandidate(
                    id: "opensubtitles:99",
                    providerID: "opensubtitles",
                    providerKind: .openSubtitles,
                    remoteID: 99,
                    title: "Dune.2021.English",
                    language: "en",
                    filename: "Dune.2021.en.srt",
                    score: 88,
                    isStrongReleaseMatch: true
                )])
            },
            download: { candidate, _ in
                .hit(DownloadedSubtitlePayload(
                    data: englishData,
                    fileExtension: "srt",
                    title: candidate.title,
                    language: "en",
                    remoteID: 99,
                    providerID: "opensubtitles",
                    providerKind: .openSubtitles
                ))
            }
        )

        let aggregator = SubtitleAggregator(
            providers: [assrt, os],
            priorityOrder: [.assrt, .openSubtitles],
            enabledKinds: [.assrt, .openSubtitles],
            defaultsSuiteName: suiteName
        )

        let req = SubtitleSearchRequest(
            keyword: "Dune",
            languages: "en",
            preferredLanguage: "en",
            englishCompanionOnly: true
        )
        let outcome = await aggregator.resolveBestAndDownload(
            request: req,
            configuredKinds: [.assrt, .openSubtitles],
            recordStats: false
        )
        guard case .downloaded(let payload) = outcome else {
            return XCTFail("Expected English companion download")
        }
        XCTAssertEqual(payload.providerKind, .openSubtitles)
        XCTAssertEqual(assrt.searchCalls, 0)
        XCTAssertEqual(os.searchCalls, 1)
    }

    func testAllProvidersRateLimitedReportsAllRateLimitedAndIncrementsStats() async {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let assrt = MockSubtitleProvider(
            kind: .assrt,
            search: { _ in .failure(.rateLimited(retryAfterSeconds: 300)) },
            download: { _, _ in .miss }
        )
        let os = MockSubtitleProvider(
            kind: .openSubtitles,
            search: { _ in .failure(.rateLimited(retryAfterSeconds: 180)) },
            download: { _, _ in .miss }
        )

        let aggregator = SubtitleAggregator(
            providers: [assrt, os],
            priorityOrder: [.assrt, .openSubtitles],
            enabledKinds: [.assrt, .openSubtitles],
            defaultsSuiteName: suiteName
        )

        let outcome = await aggregator.resolveBestAndDownload(
            request: SubtitleSearchRequest(keyword: "Blade Runner"),
            configuredKinds: [.assrt, .openSubtitles],
            now: now
        )
        guard case .allRateLimited(let earliest) = outcome else {
            return XCTFail("Expected allRateLimited, got \(outcome)")
        }
        XCTAssertEqual(earliest, now.addingTimeInterval(180))
        let stats = await aggregator.currentStats()
        XCTAssertEqual(stats.rateLimited, 1)
    }

    func testWrapperErrorMappingsForTMDBAndMDBList() {
        XCTAssertEqual(TMDBScraperProvider.mapError(.missingCredential), .unconfigured)
        XCTAssertEqual(TMDBScraperProvider.mapError(.authentication), .authFailed)
        XCTAssertEqual(TMDBScraperProvider.mapError(.rateLimited), .rateLimited(retryAfterSeconds: nil))
        XCTAssertEqual(MDBListRatingProvider.mapError(.invalidKey), .authFailed)
        XCTAssertEqual(MDBListRatingProvider.mapError(.rateLimited), .rateLimited(retryAfterSeconds: nil))
        XCTAssertEqual(AssrtSubtitleProvider.mapError(.quota), .rateLimited(retryAfterSeconds: nil))
        XCTAssertEqual(OpenSubtitlesProvider.mapError(.quota), .rateLimited(retryAfterSeconds: nil))
    }
}

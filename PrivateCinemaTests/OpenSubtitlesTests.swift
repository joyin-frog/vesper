import Foundation
import XCTest
@testable import Vesper

final class OpenSubtitlesTests: XCTestCase {
    func testProviderIDsNormalizeIMDbEpisodeParentIDsAndCanonicalOrder() {
        func pairs(_ query: OpenSubtitlesQuery) -> [String: String] {
            Dictionary(uniqueKeysWithValues: query.parameters.map { ($0.name, $0.value ?? "") })
        }
        let movie = OpenSubtitlesQuery(imdbID: "tt0119116", tmdbID: "18")
        XCTAssertEqual(movie.parameters.map(\.name), ["imdb_id", "languages"])
        XCTAssertEqual(pairs(movie)["imdb_id"], "119116")
        XCTAssertNil(pairs(movie)["tmdb_id"])

        let episode = pairs(OpenSubtitlesQuery(parentImdbID: "tt0944947", season: 2, episode: 3))
        XCTAssertEqual(episode["parent_imdb_id"], "944947")
        XCTAssertEqual(episode["season_number"], "2")
        XCTAssertEqual(episode["episode_number"], "3")
        XCTAssertEqual(episode["languages"], "zh-cn,zh-tw,en")

        let tmdb = pairs(OpenSubtitlesQuery(tmdbID: "456"))
        XCTAssertEqual(tmdb["tmdb_id"], "456")

        let local = pairs(OpenSubtitlesQuery(movieHash: "0123456789abcdef", filename: "Local Movie"))
        XCTAssertEqual(local["moviehash"], "0123456789abcdef")
        XCTAssertEqual(local["query"], "Local Movie")

        let manual = pairs(OpenSubtitlesQuery(imdbID: "tt12345", movieHash: "hash", keyword: "  Manual title  ", languages: "en"))
        XCTAssertEqual(manual["query"], "Manual title")
        XCTAssertEqual(manual["languages"], "en")
        XCTAssertNil(manual["imdb_id"])
        XCTAssertNil(manual["moviehash"])
    }

    func testJellyfinEpisodeQueryUsesSeriesParentIDsAndSeriesFallbackName() throws {
        let seriesJSON = Data("{\"Id\":\"series\",\"Name\":\"三体\",\"OriginalTitle\":\"3 Body Problem\",\"Type\":\"Series\",\"ProviderIds\":{\"Imdb\":\"tt13016388\",\"Tmdb\":\"108545\"}}".utf8)
        let episodeJSON = Data("{\"Id\":\"episode\",\"Name\":\"第 1 集\",\"SeriesName\":\"三体\",\"Type\":\"Episode\",\"ProviderIds\":{\"Tmdb\":\"999999\"},\"ParentIndexNumber\":1,\"IndexNumber\":1}".utf8)
        let series = try JellyfinClient.makeDecoder().decode(JellyfinItem.self, from: seriesJSON)
        let episode = try JellyfinClient.makeDecoder().decode(JellyfinItem.self, from: episodeJSON)

        let withSeries = OpenSubtitlesQuery.media(item: episode, series: series, languages: "en")
        XCTAssertEqual(withSeries.parentImdbID, "tt13016388")
        XCTAssertNil(withSeries.imdbID)
        XCTAssertTrue(withSeries.parameters.contains(URLQueryItem(name: "parent_imdb_id", value: "13016388")))
        XCTAssertTrue(withSeries.parameters.contains(URLQueryItem(name: "season_number", value: "1")))
        XCTAssertTrue(withSeries.parameters.contains(URLQueryItem(name: "episode_number", value: "1")))

        let withoutSeries = OpenSubtitlesQuery.media(item: episode, series: nil, languages: "zh-cn")
        XCTAssertEqual(withoutSeries.filename, "三体")
        XCTAssertTrue(withoutSeries.parameters.contains(URLQueryItem(name: "query", value: "三体")))
    }

    func testRequestKeepsAPIKeyInHeaderAndRejectsMissingKeyBeforeNetworking() throws {
        let client = OpenSubtitlesClient(apiKey: "fixture-api-key")
        let request = try client.request("subtitles", query: OpenSubtitlesQuery(keyword: "Movie & TV").parameters)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Api-Key"), "fixture-api-key")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertTrue(request.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("Vesper v") == true)
        let url = try XCTUnwrap(request.url?.absoluteString)
        XCTAssertFalse(url.contains("fixture-api-key"))
        XCTAssertThrowsError(try OpenSubtitlesClient(apiKey: " ").request("subtitles")) {
            XCTAssertEqual($0 as? OpenSubtitlesError, .missingKey)
        }
    }

    func testQuotaAndAuthErrorsAreMappedWithoutServerResponseSecrets() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        for code in [406, 429, 401, 403, 500] {
            SubtitleProtocol.state.set { _ in (code, Data("{\"token\":\"fixture-secret\"}".utf8)) }
            do {
                _ = try await OpenSubtitlesClient(apiKey: "fixture-key", transport: session).search(OpenSubtitlesQuery())
                XCTFail("Expected status error")
            } catch {
                XCTAssertEqual(error as? OpenSubtitlesError, OpenSubtitlesError.status(code))
                XCTAssertFalse(error.localizedDescription.contains("fixture-secret"))
                if [406, 429].contains(code) { XCTAssertTrue(error.localizedDescription.contains("额度")) }
            }
        }
    }

    func testSearchParsesMultipleFilesAndDeduplicatesFileIDs() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        SubtitleProtocol.state.set { request in
            XCTAssertEqual(request.url?.path, "/api/v1/subtitles")
            return (200, Data("""
            {"data":[{"attributes":{"language":"en","release":"Movie release","files":[{"file_id":42,"file_name":"movie.en.srt"},{"file_id":43,"file_name":"movie.en.ass"}]}},{"attributes":{"files":[{"file_id":42}]}}]}
            """.utf8))
        }
        let results = try await OpenSubtitlesClient(apiKey: "fixture-key", transport: session).search(OpenSubtitlesQuery())
        XCTAssertEqual(results.map(\.id), [42, 43])
        XCTAssertEqual(results.first?.language, "en")
        XCTAssertEqual(results.first?.filename, "movie.en.srt")
    }

    func testUntrustedDownloadHostIsRejectedBeforeFetchingFile() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        SubtitleProtocol.state.set { request in
            XCTAssertEqual(request.url?.path, "/api/v1/download")
            return (200, Data("{\"link\":\"https://untrusted.invalid/subtitle.srt\"}".utf8))
        }
        do {
            _ = try await OpenSubtitlesClient(apiKey: "fixture-key", transport: session).download(
                OpenSubtitle(id: 42, title: "Fixture", language: "en", filename: "fixture.srt"))
            XCTFail("Expected untrusted host rejection")
        } catch { XCTAssertEqual(error as? OpenSubtitlesError, .invalidResponse) }
    }

    func testRedirectPolicyProtectsAuthenticatedAPIAndAllowsSubdomainDownloadRedirect() throws {
        let original = try OpenSubtitlesClient(apiKey: "fixture-key").request("subtitles")
        let target = URLRequest(url: URL(string: "https://api.opensubtitles.com/api/v1/subtitles?languages=en")!)
        let allowed = try XCTUnwrap(OpenSubtitlesRedirectPolicy.request(original: original, proposed: target))
        XCTAssertEqual(allowed.value(forHTTPHeaderField: "Api-Key"), "fixture-key")
        for address in ["http://api.opensubtitles.com/api/v1/subtitles", "https://untrusted.invalid/api/v1/subtitles",
                        "https://dl.opensubtitles.com/api/v1/subtitles", "https://api.opensubtitles.com:444/api/v1/subtitles",
                        "https://api.opensubtitles.com/unrelated", "https://user:password@api.opensubtitles.com/api/v1/subtitles"] {
            XCTAssertNil(OpenSubtitlesRedirectPolicy.request(original: original, proposed: URLRequest(url: URL(string: address)!)))
        }
        let post = try OpenSubtitlesClient(apiKey: "fixture-key").request("download", method: "POST", body: Data())
        XCTAssertNil(OpenSubtitlesRedirectPolicy.request(original: post, proposed: target))

        let downloadOriginal = URLRequest(url: URL(string: "https://www.opensubtitles.com/download/abc")!)
        let downloadRedirect = URLRequest(url: URL(string: "https://dl.opensubtitles.com/files/abc.srt")!)
        let allowedDownload = try XCTUnwrap(OpenSubtitlesRedirectPolicy.request(original: downloadOriginal, proposed: downloadRedirect))
        XCTAssertNil(allowedDownload.value(forHTTPHeaderField: "Api-Key"))
        XCTAssertNil(allowedDownload.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(OpenSubtitlesRedirectPolicy.request(
            original: downloadOriginal,
            proposed: URLRequest(url: URL(string: "https://untrusted.invalid/abc.srt")!)
        ))
    }

    @MainActor func testCancelLeavesQueryEditableAndInvalidatesPendingRequest() {
        let search = OnlineSubtitleSearch()
        search.keyword = "Fixture"
        search.busy = true
        search.downloadingID = 42
        let generation = search.generation
        search.cancel()
        XCTAssertFalse(search.busy)
        XCTAssertNil(search.downloadingID)
        XCTAssertNotEqual(search.generation, generation)
        XCTAssertEqual(search.keyword, "Fixture")
    }

    func testCredentialRedactionIncludesOpenSubtitlesHeadersAndJSON() {
        let text = """
        Api-Key: fixture-header-secret
        Authorization: Bearer fixture-token-secret
        {"api_key":"fixture-json-secret","ApiKey":"fixture-camel-secret","token":"fixture-json-token"}
        https://example.invalid/?api_key=fixture-query-secret&ApiKey=fixture-other-secret
        """
        let sanitized = DiagnosticLog.sanitize(text)
        for value in ["fixture-header-secret", "fixture-token-secret", "fixture-json-secret", "fixture-camel-secret", "fixture-json-token", "fixture-query-secret", "fixture-other-secret"] {
            XCTAssertFalse(sanitized.contains(value), sanitized)
        }
    }

    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SubtitleProtocol.self]
        return URLSession(configuration: config)
    }
}

private final class SubtitleProtocol: URLProtocol, @unchecked Sendable {
    final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var handler: (@Sendable (URLRequest) throws -> (Int, Data))?
        func set(_ value: @escaping @Sendable (URLRequest) throws -> (Int, Data)) {
            lock.withLock { handler = value }
        }
        func get() -> (@Sendable (URLRequest) throws -> (Int, Data))? { lock.withLock { handler } }
    }
    static let state = State()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            guard let handler = Self.state.get(), let url = request.url else { throw URLError(.unknown) }
            let (code, body) = try handler(request)
            let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

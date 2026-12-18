import Foundation

struct OpenSubtitle: Identifiable, Equatable, Sendable {
    let id: Int
    let title: String
    let language: String
    let filename: String
    var provider: SubtitleProviderKind = .openSubtitles
}

enum OpenSubtitlesError: LocalizedError, Equatable {
    case missingKey, quota, authentication, network, invalidResponse, noMedia
    case response(Int), transport(Int)

    static func status(_ code: Int) -> Self {
        switch code {
        case 406, 429: .quota
        case 401, 403: .authentication
        default: code == 0 ? .network : .response(code)
        }
    }

    var errorDescription: String? {
        switch self {
        case .missingKey: "请先在「设置 → 媒体」填写 OpenSubtitles API Key。"
        case .quota: "OpenSubtitles 今日下载额度已用尽或请求过于频繁（406/429），请稍后重试。"
        case .authentication: "OpenSubtitles API Key 无效，请在「设置 → 媒体」检查后重试。"
        case .network: "无法连接 OpenSubtitles，请检查网络后重试。"
        case .transport(let code): "无法连接 OpenSubtitles（网络错误 \(code)），请检查网络后重试。"
        case .response(let code): "OpenSubtitles 请求失败（HTTP \(code)），请稍后重试或尝试手动关键词。"
        case .invalidResponse: "OpenSubtitles 返回了无法读取的字幕数据，请选择其他结果。"
        case .noMedia: "请先选择具体影片或剧集再搜索字幕。"
        }
    }
}

struct OpenSubtitlesQuery: Equatable, Sendable {
    var imdbID: String?
    var tmdbID: String?
    var parentImdbID: String?
    var parentTmdbID: String?
    var season: Int?
    var episode: Int?
    var movieHash: String?
    var filename: String?
    var keyword: String = ""
    var languages: String = "zh-cn,zh-tw,en"

    static func media(
        item: JellyfinItem?,
        series: JellyfinItem? = nil,
        filename: String? = nil,
        movieHash: String? = nil,
        keyword: String = "",
        languages: String = "zh-cn,zh-tw,en"
    ) -> Self {
        func provider(_ source: JellyfinItem?, _ name: String) -> String? {
            source?.providerIds?.first { $0.key.lowercased() == name }?.value
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let isEpisode = item?.type == "Episode"
        let fallbackName: String? = {
            if isEpisode {
                if let show = series?.originalTitle ?? series?.name ?? item?.seriesName, !show.isEmpty {
                    return show
                }
            }
            return item?.originalTitle ?? item?.name ?? filename
        }()
        return Self(
            imdbID: isEpisode ? nil : provider(item, "imdb"),
            tmdbID: isEpisode ? nil : provider(item, "tmdb"),
            parentImdbID: isEpisode ? provider(series, "imdb") : nil,
            parentTmdbID: isEpisode ? provider(series, "tmdb") : nil,
            season: isEpisode ? item?.parentIndexNumber : nil,
            episode: isEpisode ? item?.indexNumber : nil,
            movieHash: movieHash,
            filename: fallbackName,
            keyword: keyword,
            languages: languages
        )
    }

    private static func normalizeIMDbID(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmed.lowercased().hasPrefix("tt") ? String(trimmed.dropFirst(2)) : trimmed
        return Int(stripped).map(String.init) ?? stripped
    }

    var parameters: [URLQueryItem] {
        var pairs: [(String, String)] = [("languages", languages.lowercased())]
        let manual = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if !manual.isEmpty {
            pairs.append(("query", manual))
        } else if let parentImdbID, !parentImdbID.isEmpty {
            pairs.append(("parent_imdb_id", Self.normalizeIMDbID(parentImdbID)))
        } else if let parentTmdbID, !parentTmdbID.isEmpty {
            pairs.append(("parent_tmdb_id", parentTmdbID))
        } else if let imdbID, !imdbID.isEmpty {
            pairs.append(("imdb_id", Self.normalizeIMDbID(imdbID)))
        } else if let tmdbID, !tmdbID.isEmpty {
            pairs.append(("tmdb_id", tmdbID))
        } else {
            if let movieHash { pairs.append(("moviehash", movieHash)) }
            if let filename, !filename.isEmpty { pairs.append(("query", filename)) }
        }
        if let season { pairs.append(("season_number", String(season))) }
        if let episode { pairs.append(("episode_number", String(episode))) }
        // Canonical alphabetical order avoids unnecessary OpenSubtitles 301 redirects.
        return pairs.sorted { $0.0 < $1.0 }.map { URLQueryItem(name: $0.0, value: $0.1) }
    }
}

struct OpenSubtitlesClient: Sendable {
    let apiKey: String
    let transport: URLSession
    private static let endpoint = URL(string: "https://api.opensubtitles.com/api/v1/")!
    private static let redirectGuard = RedirectGuard()
    static let transport: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 45
        return URLSession(configuration: config, delegate: redirectGuard, delegateQueue: nil)
    }()

    init(apiKey: String, transport: URLSession = Self.transport) {
        self.apiKey = apiKey
        self.transport = transport
    }

    /// Lightweight authenticated ping (`infos/formats`) that consumes zero download quota.
    func verify() async -> CredentialHealth {
        struct FormatsReply: Decodable {}
        do {
            let req = try request("infos/formats")
            _ = try await perform(req, as: FormatsReply.self)
            return .valid
        } catch OpenSubtitlesError.authentication, OpenSubtitlesError.missingKey {
            return .invalid
        } catch OpenSubtitlesError.quota {
            return .valid
        } catch {
            return .unreachable
        }
    }

    func request(_ path: String, method: String = "GET", query: [URLQueryItem] = [], body: Data? = nil) throws -> URLRequest {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw OpenSubtitlesError.missingKey }
        var components = URLComponents(url: Self.endpoint.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        components.queryItems = query.isEmpty ? nil : query
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.httpBody = body
        request.setValue(trimmed, forHTTPHeaderField: "Api-Key")
        request.setValue("Vesper v\(AppVersion.marketing)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return request
    }

    private func perform<T: Decodable>(_ request: URLRequest, as: T.Type) async throws -> T {
        do {
            let (data, response) = try await transport.data(for: request)
            try Task.checkCancellation()
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else { throw OpenSubtitlesError.status(status) }
            guard let value = try? JSONDecoder().decode(T.self, from: data) else { throw OpenSubtitlesError.invalidResponse }
            return value
        } catch is CancellationError { throw CancellationError() }
        catch let error as OpenSubtitlesError { throw error }
        catch {
            let code = (error as? URLError)?.code.rawValue ?? 0
            throw OpenSubtitlesError.transport(code)
        }
    }

    func search(_ query: OpenSubtitlesQuery) async throws -> [OpenSubtitle] {
        struct Response: Decodable {
            struct Entry: Decodable {
                struct Attributes: Decodable {
                    struct File: Decodable { let file_id: Int; let file_name: String? }
                    let language: String?
                    let release: String?
                    let files: [File]?
                }
                let attributes: Attributes
            }
            let data: [Entry]
        }
        let response = try await perform(request("subtitles", query: query.parameters), as: Response.self)
        var seen: Set<Int> = []
        return response.data.flatMap { entry in
            (entry.attributes.files ?? []).compactMap { file in
                guard seen.insert(file.file_id).inserted else { return nil }
                let name = file.file_name ?? entry.attributes.release ?? "在线字幕"
                return OpenSubtitle(
                    id: file.file_id,
                    title: entry.attributes.release ?? name,
                    language: entry.attributes.language ?? "und",
                    filename: name
                )
            }
        }
    }

    func download(_ subtitle: OpenSubtitle) async throws -> Data {
        struct Download: Decodable { let link: URL }
        let body = try JSONEncoder().encode(["file_id": subtitle.id])
        let response = try await perform(request("download", method: "POST", body: body), as: Download.self)
        let host = response.link.host?.lowercased() ?? ""
        guard response.link.scheme == "https", response.link.user == nil, response.link.password == nil,
              host == "opensubtitles.com" || host.hasSuffix(".opensubtitles.com") else {
            throw OpenSubtitlesError.invalidResponse
        }
        // Signed download URL is fetched without API credentials.
        do {
            let (file, reply) = try await transport.download(for: URLRequest(url: response.link))
            defer { try? FileManager.default.removeItem(at: file) }
            try Task.checkCancellation()
            let status = (reply as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { throw OpenSubtitlesError.status(status) }
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size > 0, size <= SubtitleTranscoder.maximumBytes else { throw OpenSubtitlesError.invalidResponse }
            return try Data(contentsOf: file)
        } catch is CancellationError { throw CancellationError() }
        catch let error as OpenSubtitlesError { throw error }
        catch { throw OpenSubtitlesError.network }
    }
}

private final class RedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        if let url = request.url {
            let names = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map(\.name).joined(separator: ",") ?? ""
            DiagnosticLog.log(.info, .network, "OpenSubtitles redirect HTTP \(response.statusCode) host=\(url.host ?? "") path=\(url.path) fields=\(names)")
        }
        completionHandler(OpenSubtitlesRedirectPolicy.request(original: task.originalRequest, proposed: request))
    }
}

/// Follow canonical API redirects on the exact API origin, and unauthenticated download redirects across *.opensubtitles.com.
enum OpenSubtitlesRedirectPolicy {
    static func request(original: URLRequest?, proposed: URLRequest) -> URLRequest? {
        guard let original, let source = original.url, let destination = proposed.url,
              original.httpMethod == "GET", proposed.httpMethod == "GET",
              source.scheme == "https", destination.scheme == "https",
              (source.port ?? 443) == (destination.port ?? 443),
              destination.user == nil, destination.password == nil,
              let sourceHost = source.host?.lowercased(),
              let host = destination.host?.lowercased(),
              host == "opensubtitles.com" || host.hasSuffix(".opensubtitles.com") else { return nil }
        let authenticated = original.value(forHTTPHeaderField: "Api-Key") != nil
            || original.value(forHTTPHeaderField: "Authorization") != nil
        var next = proposed
        if authenticated {
            guard sourceHost == host, host == "api.opensubtitles.com",
                  destination.path.hasPrefix("/api/v1/") else { return nil }
            for header in ["Api-Key", "User-Agent", "Accept"] {
                next.setValue(original.value(forHTTPHeaderField: header), forHTTPHeaderField: header)
            }
        } else {
            next.setValue(nil, forHTTPHeaderField: "Api-Key")
            next.setValue(nil, forHTTPHeaderField: "Authorization")
        }
        return next
    }
}

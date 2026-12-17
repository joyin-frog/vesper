import Foundation

enum TMDBError: LocalizedError, Equatable, Sendable {
    case missingCredential
    case authentication
    case rateLimited
    case notFound
    case network
    case transport(Int)
    case response(Int)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .missingCredential: "请先在「设置 → 媒体」填写 TMDB API Key。"
        case .authentication: "TMDB 凭证无效，请检查 API Key / Read Access Token 是否完整。"
        case .rateLimited: "TMDB 请求过于频繁（429），已自动放慢速度稍后重试。"
        case .notFound: "未在 TMDB 找到匹配的影视条目。"
        case .network: "无法连接 TMDB，请检查当前网络环境。"
        case .transport(let code): "无法连接 TMDB（网络错误 \(code)）。"
        case .response(let code): "TMDB 请求失败（HTTP \(code)）。"
        case .invalidResponse: "TMDB 返回了无法解析的数据。"
        }
    }

    static func status(_ code: Int) -> TMDBError {
        switch code {
        case 401, 403: .authentication
        case 404: .notFound
        case 429: .rateLimited
        default: .response(code)
        }
    }
}

/// Cleans raw NAS filenames / messy library titles into clean search titles + optional year
/// when Jellyfin has no `providerIds["Tmdb"]` or `providerIds["Imdb"]`.
enum TMDBQueryNormalizer {
    private static let noiseTokens: Set<String> = [
        "2160p", "1080p", "720p", "480p", "4k", "uhd", "hdr", "hdr10", "hdr10plus", "dv",
        "dovi", "dolby", "vision", "atmos", "truehd", "dts", "dtshd", "ddp", "dd5", "aac",
        "flac", "bluray", "bdrip", "brrip", "remux", "web", "webdl", "webrip", "hdtv",
        "x264", "x265", "h264", "h265", "hevc", "av1", "10bit", "8bit", "proper", "repack",
        "extended", "unrated", "directors", "cut", "imax", "internal", "complete"
    ]

    static func normalize(title rawTitle: String, year hintYear: Int? = nil) -> (query: String, year: Int?) {
        var text = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        // Drop bracketed release tags like [BluRay], 【4K】, (2023)
        var extractedYear = hintYear
        if let regex = try? NSRegularExpression(pattern: #"\b(19\d{2}|20\d{2})\b"#) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            if let match = regex.firstMatch(in: text, range: range),
               let swiftRange = Range(match.range(at: 1), in: text),
               let parsed = Int(text[swiftRange]) {
                if extractedYear == nil {
                    extractedYear = parsed
                }
                // Trim anything from the trailing release year onward when it's not the entire title
                if swiftRange.lowerBound > text.startIndex {
                    text = String(text[..<swiftRange.lowerBound])
                }
            }
        }
        // Strip bracketed groups
        text = text.replacingOccurrences(of: #"\[[^\]]*\]|\([^\)]*\)|【[^】]*】"#, with: " ", options: .regularExpression)
        // Replace dots/underscores/hyphens used as separators
        text = text.replacingOccurrences(of: #"[\._]+"#, with: " ", options: .regularExpression)
        let tokens = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var kept: [String] = []
        for token in tokens {
            let lower = token.lowercased().replacingOccurrences(of: "-", with: "")
            if noiseTokens.contains(lower) {
                break
            }
            kept.append(token)
        }
        let cleaned = kept.joined(separator: " ").trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        let finalQuery = cleaned.isEmpty ? rawTitle.trimmingCharacters(in: .whitespacesAndNewlines) : cleaned
        return (finalQuery, extractedYear)
    }

    static func normalizedPersonKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// Locally cached TMDB fallback data for a single Jellyfin item (never overwrites Jellyfin data).
struct EnrichedMedia: Codable, Equatable, Sendable {
    let tmdbID: Int
    let mediaType: String // "movie" or "tv"
    var posterPath: String?
    var backdropPath: String?
    var logoPath: String?
    var overview: String?
    var genres: [String]
    var rating: Double?
    var personAvatars: [String: String] // normalized person name -> TMDB profile_path
    let fetchedAt: Date

    var posterURL: URL? { Self.imageURL(path: posterPath, size: "w500") }
    var backdropURL: URL? { Self.imageURL(path: backdropPath, size: "w1280") }
    var logoURL: URL? { Self.imageURL(path: logoPath, size: "w500") }

    func personAvatarURL(for name: String) -> URL? {
        let key = TMDBQueryNormalizer.normalizedPersonKey(name)
        guard let path = personAvatars[key] else { return nil }
        return Self.imageURL(path: path, size: "w300")
    }

    static func imageURL(path: String?, size: String) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        let normalized = path.hasPrefix("/") ? path : "/\(path)"
        return URL(string: "https://image.tmdb.org/t/p/\(size)\(normalized)")
    }
}

struct TMDBClient: Sendable {
    static let defaultAPIBase = URL(string: "https://api.themoviedb.org/3")!

    let auth: TMDBCredentials.AuthMode
    let baseURL: URL
    let session: URLSession

    init(credential: String, baseURL: URL = Self.defaultAPIBase, session: URLSession = .shared) throws {
        guard let mode = TMDBCredentials.classify(credential) else {
            throw TMDBError.missingCredential
        }
        self.auth = mode
        self.baseURL = baseURL
        self.session = session
    }

    /// Lightweight authenticated ping (`/configuration`) to verify API key / bearer token health.
    func verify() async -> CredentialHealth {
        struct ConfigReply: Decodable {}
        do {
            _ = try await get(ConfigReply.self, path: "configuration", query: [:])
            return .valid
        } catch TMDBError.authentication {
            return .invalid
        } catch TMDBError.rateLimited {
            return .valid
        } catch {
            return .unreachable
        }
    }

    /// Resolves TMDB enrichment for a Jellyfin Movie or Series using:
    /// 1. Exact `providerIds["Tmdb"]`
    /// 2. Exact `providerIds["Imdb"]` via `/find`
    /// 3. Cleaned title + year search fallback
    func enrich(item: JellyfinItem) async throws -> EnrichedMedia? {
        let mediaType = item.isSeries ? "tv" : "movie"

        if let rawID = providerID(named: "tmdb", in: item), let numericID = Int(rawID.trimmingCharacters(in: .whitespacesAndNewlines)) {
            if let enriched = try await fetchDetail(id: numericID, mediaType: mediaType) {
                return enriched
            }
        }

        if let imdb = providerID(named: "imdb", in: item), !imdb.isEmpty {
            if let resolved = try await findByIMDB(imdb, preferSeries: item.isSeries) {
                return try await fetchDetail(id: resolved.id, mediaType: resolved.mediaType)
            }
        }

        let candidates: [(String, Int?)] = {
            var list: [(String, Int?)] = []
            let primary = TMDBQueryNormalizer.normalize(title: item.name, year: item.productionYear)
            if !primary.query.isEmpty { list.append(primary) }
            if let original = item.originalTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
               !original.isEmpty, original.caseInsensitiveCompare(item.name) != .orderedSame {
                let norm = TMDBQueryNormalizer.normalize(title: original, year: item.productionYear)
                if !norm.query.isEmpty { list.append(norm) }
            }
            return list
        }()

        for (query, year) in candidates {
            if let matchedID = try await searchBestID(query: query, year: year, mediaType: mediaType) {
                return try await fetchDetail(id: matchedID, mediaType: mediaType)
            }
        }
        return nil
    }

    func fetchDetail(id: Int, mediaType: String) async throws -> EnrichedMedia? {
        let path = mediaType == "tv" ? "tv/\(id)" : "movie/\(id)"
        let response: DetailResponse
        do {
            response = try await get(
                DetailResponse.self,
                path: path,
                query: [
                    "language": "zh-CN",
                    "append_to_response": "images,credits",
                    "include_image_language": "zh,en,null"
                ]
            )
        } catch TMDBError.notFound {
            return nil
        }

        let bestLogo = Self.pickBestLogo(from: response.images?.logos ?? [])
        let bestBackdrop = response.backdropPath ?? response.images?.backdrops?.first?.filePath
        let bestPoster = response.posterPath ?? response.images?.posters?.first?.filePath
        let overview = response.overview?.trimmingCharacters(in: .whitespacesAndNewlines)
        let genres = (response.genres ?? []).map(\.name).filter { !$0.isEmpty }
        let rating = (response.voteAverage ?? 0) > 0 ? response.voteAverage : nil

        var avatars: [String: String] = [:]
        for person in (response.credits?.cast ?? []).prefix(30) + (response.credits?.crew ?? []).prefix(12) {
            guard let profile = person.profilePath, !profile.isEmpty else { continue }
            let key = TMDBQueryNormalizer.normalizedPersonKey(person.name)
            if !key.isEmpty && avatars[key] == nil {
                avatars[key] = profile
            }
            if let original = person.originalName {
                let origKey = TMDBQueryNormalizer.normalizedPersonKey(original)
                if !origKey.isEmpty && avatars[origKey] == nil {
                    avatars[origKey] = profile
                }
            }
        }

        return EnrichedMedia(
            tmdbID: id,
            mediaType: mediaType,
            posterPath: bestPoster,
            backdropPath: bestBackdrop,
            logoPath: bestLogo,
            overview: (overview?.isEmpty == false) ? overview : nil,
            genres: genres,
            rating: rating,
            personAvatars: avatars,
            fetchedAt: Date()
        )
    }

    private func findByIMDB(_ imdbID: String, preferSeries: Bool) async throws -> (id: Int, mediaType: String)? {
        let clean = imdbID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let response = try await get(
            FindResponse.self,
            path: "find/\(clean)",
            query: ["external_source": "imdb_id", "language": "zh-CN"]
        )
        if preferSeries {
            if let tv = response.tvResults?.first { return (tv.id, "tv") }
            if let movie = response.movieResults?.first { return (movie.id, "movie") }
        } else {
            if let movie = response.movieResults?.first { return (movie.id, "movie") }
            if let tv = response.tvResults?.first { return (tv.id, "tv") }
        }
        return nil
    }

    private func searchBestID(query: String, year: Int?, mediaType: String) async throws -> Int? {
        var params = [
            "query": query,
            "language": "zh-CN",
            "include_adult": "false",
            "page": "1"
        ]
        if let year {
            params[mediaType == "tv" ? "first_air_date_year" : "year"] = String(year)
        }
        let path = mediaType == "tv" ? "search/tv" : "search/movie"
        var results = try await get(SearchResponse.self, path: path, query: params).results
        // Retry once without strict year filter if year metadata was slightly off by 1 year.
        if results.isEmpty, year != nil {
            params.removeValue(forKey: "year")
            params.removeValue(forKey: "first_air_date_year")
            results = try await get(SearchResponse.self, path: path, query: params).results
        }
        return Self.pickBestSearchResult(results, query: query, targetYear: year)?.id
    }

    static func pickBestSearchResult(_ results: [SearchResult], query: String, targetYear: Int?) -> SearchResult? {
        let normQuery = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return results.max { lhs, rhs in
            score(lhs, normQuery: normQuery, targetYear: targetYear) < score(rhs, normQuery: normQuery, targetYear: targetYear)
        }
    }

    private static func score(_ candidate: SearchResult, normQuery: String, targetYear: Int?) -> Double {
        var s = min(candidate.popularity ?? 0, 100) * 0.1
        let titles = [candidate.title, candidate.name, candidate.originalTitle, candidate.originalName]
            .compactMap { $0?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }
        if titles.contains(normQuery) {
            s += 100
        } else if titles.contains(where: { $0.contains(normQuery) || normQuery.contains($0) }) {
            s += 45
        }
        if let targetYear, let date = candidate.releaseDate ?? candidate.firstAirDate,
           let candidateYear = Int(date.prefix(4)) {
            let diff = abs(candidateYear - targetYear)
            if diff == 0 { s += 60 }
            else if diff == 1 { s += 25 }
            else if diff > 3 { s -= 40 }
        }
        if candidate.posterPath != nil { s += 8 }
        if candidate.backdropPath != nil { s += 5 }
        return s
    }

    static func pickBestLogo(from logos: [ImageAsset]) -> String? {
        let preferred = logos.sorted { lhs, rhs in
            let lRank = logoLanguageRank(lhs.iso6391)
            let rRank = logoLanguageRank(rhs.iso6391)
            if lRank != rRank { return lRank > rRank }
            return (lhs.voteAverage ?? 0) > (rhs.voteAverage ?? 0)
        }
        return preferred.first?.filePath
    }

    private static func logoLanguageRank(_ lang: String?) -> Int {
        switch lang?.lowercased() {
        case "zh": 3
        case "en": 2
        case nil, "": 1
        default: 0
        }
    }

    private func providerID(named name: String, in item: JellyfinItem) -> String? {
        item.providerIds?.first { $0.key.lowercased() == name }?.value
    }

    private func get<T: Decodable>(_ type: T.Type, path: String, query: [String: String]) async throws -> T {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        var items = query.keys.sorted().map { URLQueryItem(name: $0, value: query[$0]) }
        if case .apiKey(let key) = auth {
            items.append(URLQueryItem(name: "api_key", value: key))
        }
        components?.queryItems = items
        guard let url = components?.url else { throw TMDBError.invalidResponse }

        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Vesper/1.1", forHTTPHeaderField: "User-Agent")
        if case .bearerToken(let token) = auth {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw TMDBError.invalidResponse }
            guard (200..<300).contains(http.statusCode) else { throw TMDBError.status(http.statusCode) }
            guard let decoded = try? JSONDecoder().decode(T.self, from: data) else {
                throw TMDBError.invalidResponse
            }
            return decoded
        } catch let error as TMDBError {
            throw error
        } catch let error as URLError {
            throw TMDBError.transport(error.errorCode)
        } catch {
            throw TMDBError.network
        }
    }

    // MARK: - API Response Models

    struct SearchResponse: Decodable {
        let results: [SearchResult]
    }

    struct FindResponse: Decodable {
        let movieResults: [SearchResult]?
        let tvResults: [SearchResult]?

        enum CodingKeys: String, CodingKey {
            case movieResults = "movie_results"
            case tvResults = "tv_results"
        }
    }

    struct SearchResult: Decodable {
        let id: Int
        let title: String?
        let name: String?
        let originalTitle: String?
        let originalName: String?
        let releaseDate: String?
        let firstAirDate: String?
        let posterPath: String?
        let backdropPath: String?
        let popularity: Double?

        enum CodingKeys: String, CodingKey {
            case id, title, name, popularity
            case originalTitle = "original_title"
            case originalName = "original_name"
            case releaseDate = "release_date"
            case firstAirDate = "first_air_date"
            case posterPath = "poster_path"
            case backdropPath = "backdrop_path"
        }
    }

    struct ImageAsset: Decodable {
        let filePath: String
        let iso6391: String?
        let voteAverage: Double?

        enum CodingKeys: String, CodingKey {
            case filePath = "file_path"
            case iso6391 = "iso_639_1"
            case voteAverage = "vote_average"
        }
    }

    private struct DetailResponse: Decodable {
        let overview: String?
        let posterPath: String?
        let backdropPath: String?
        let voteAverage: Double?
        let genres: [Genre]?
        let images: ImagesContainer?
        let credits: CreditsContainer?

        struct Genre: Decodable { let name: String }
        struct ImagesContainer: Decodable {
            let backdrops: [ImageAsset]?
            let posters: [ImageAsset]?
            let logos: [ImageAsset]?
        }
        struct CreditsContainer: Decodable {
            let cast: [PersonAsset]?
            let crew: [PersonAsset]?
        }
        struct PersonAsset: Decodable {
            let name: String
            let originalName: String?
            let profilePath: String?

            enum CodingKeys: String, CodingKey {
                case name
                case originalName = "original_name"
                case profilePath = "profile_path"
            }
        }

        enum CodingKeys: String, CodingKey {
            case overview, genres, images, credits
            case posterPath = "poster_path"
            case backdropPath = "backdrop_path"
            case voteAverage = "vote_average"
        }
    }
}

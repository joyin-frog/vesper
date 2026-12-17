import Foundation

/// Normalized external rating source returned by MDBList.
enum ExternalRatingSource: String, Codable, CaseIterable, Hashable, Sendable {
    case imdb
    case tomatoes
    case tomatoesAudience = "tomatoesaudience"
    case trakt
    case metacritic
    case letterboxd
    case tmdb

    var displayName: String {
        switch self {
        case .imdb: "IMDb"
        case .tomatoes: "Rotten Tomatoes 影评"
        case .tomatoesAudience: "Rotten Tomatoes 观众"
        case .trakt: "Trakt"
        case .metacritic: "Metacritic"
        case .letterboxd: "Letterboxd"
        case .tmdb: "TMDB"
        }
    }

    /// Display priority in the Hero metadata strip and detail popover.
    var priority: Int {
        switch self {
        case .imdb: 0
        case .tomatoes: 1
        case .tomatoesAudience: 2
        case .trakt: 3
        case .metacritic: 4
        case .letterboxd: 5
        case .tmdb: 6
        }
    }

    /// Featured sources eligible for the compact Hero metadata row (up to 4 icons).
    var isHeroFeatured: Bool {
        switch self {
        case .imdb, .tomatoes, .tomatoesAudience, .trakt: true
        case .metacritic, .letterboxd, .tmdb: false
        }
    }
}

struct ExternalRatingEntry: Codable, Equatable, Identifiable, Sendable {
    let source: ExternalRatingSource
    /// Raw value from source (e.g., 8.5 for IMDb, 92 for Rotten Tomatoes, 4.4 for Letterboxd).
    let value: Double
    /// Normalized 0...100 score when provided by MDBList.
    let score: Int?
    let votes: Int?
    let urlString: String?

    var id: String { source.rawValue }

    var compactDisplayValue: String {
        switch source {
        case .imdb, .letterboxd:
            return String(format: "%.1f", value)
        case .tomatoes, .tomatoesAudience, .trakt:
            return "\(Int(value.rounded()))%"
        case .metacritic:
            return "\(Int(value.rounded()))"
        case .tmdb:
            if value > 10 {
                return String(format: "%.1f", value / 10.0)
            }
            return String(format: "%.1f", value)
        }
    }

    var detailedDisplayValue: String {
        switch source {
        case .imdb:
            return String(format: "%.1f / 10", value)
        case .letterboxd:
            return String(format: "%.1f / 5", value)
        case .tomatoes, .tomatoesAudience, .trakt:
            return "\(Int(value.rounded()))%"
        case .metacritic:
            return "\(Int(value.rounded()))"
        case .tmdb:
            let scaled = value > 10 ? value / 10.0 : value
            return String(format: "%.1f / 10", scaled)
        }
    }

    var formattedVotes: String? {
        guard let votes, votes > 0 else { return nil }
        if votes >= 1_000_000 {
            return String(format: "%.1fM 票", Double(votes) / 1_000_000.0)
        }
        if votes >= 1_000 {
            return String(format: "%.1fK 票", Double(votes) / 1_000.0)
        }
        return "\(votes) 票"
    }

    var destinationURL: URL? {
        guard let urlString, let url = URL(string: urlString), url.scheme == "https" else {
            return nil
        }
        return url
    }
}

struct ExternalMediaRatings: Codable, Equatable, Sendable {
    let entries: [ExternalRatingEntry]
    let fetchedAt: Date

    var heroEntries: [ExternalRatingEntry] {
        let featured = entries.filter { $0.source.isHeroFeatured }
        if !featured.isEmpty {
            return Array(featured.prefix(4))
        }
        return Array(entries.prefix(3))
    }

    var isEmpty: Bool { entries.isEmpty }
}

/// Stateless HTTPS client for MDBList API (single request returns IMDb, Rotten Tomatoes,
/// Trakt, Metacritic, Letterboxd, and TMDB scores).
enum MDBListClient {
    private static let baseHost = "api.mdblist.com"

    enum ClientError: Error, Equatable {
        case invalidKey
        case rateLimited
        case notFound
        case network
        case badResponse
    }

    private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    private static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        return URLSession(configuration: config, delegate: NoRedirectDelegate(), delegateQueue: nil)
    }

    /// Validates an MDBList API key via `/user`.
    static func validateCredential(_ apiKey: String) async -> CredentialHealth {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .invalid }
        var components = URLComponents()
        components.scheme = "https"
        components.host = baseHost
        components.path = "/user"
        components.queryItems = [URLQueryItem(name: "apikey", value: trimmed)]
        guard let url = components.url else { return .invalid }

        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let session = makeSession()
        defer { session.finishTasksAndInvalidate() }
        do {
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .unreachable }
            switch http.statusCode {
            case 200..<300: return .valid
            case 401, 403: return .invalid
            default: return .unreachable
            }
        } catch {
            return .unreachable
        }
    }

    /// Fetches normalized multi-platform ratings for a Movie or Series using IMDb ID first,
    /// falling back to TMDB ID if IMDb lookup returns 404 or empty ratings.
    static func fetchRatings(
        for item: JellyfinItem,
        apiKey: String
    ) async throws -> ExternalMediaRatings {
        let urls = lookupURLs(for: item, apiKey: apiKey)
        guard !urls.isEmpty else {
            throw ClientError.notFound
        }

        let session = makeSession()
        defer { session.finishTasksAndInvalidate() }

        var lastError: Error = ClientError.notFound
        for url in urls {
            var request = URLRequest(url: url)
            request.setValue("application/json", forHTTPHeaderField: "Accept")

            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: request)
            } catch {
                lastError = ClientError.network
                continue
            }

            guard let http = response as? HTTPURLResponse else {
                lastError = ClientError.badResponse
                continue
            }
            switch http.statusCode {
            case 200..<300:
                let decoded = try decodeRatings(from: data)
                if !decoded.isEmpty {
                    return decoded
                }
                lastError = ClientError.notFound
            case 401, 403:
                throw ClientError.invalidKey
            case 404:
                lastError = ClientError.notFound
            case 429:
                throw ClientError.rateLimited
            default:
                lastError = ClientError.badResponse
            }
        }
        throw lastError
    }

    static func lookupURL(for item: JellyfinItem, apiKey: String) -> URL? {
        lookupURLs(for: item, apiKey: apiKey).first
    }

    static func lookupURLs(for item: JellyfinItem, apiKey: String) -> [URL] {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { return [] }

        let imdbID = providerValue("imdb", in: item)
        let tmdbID = providerValue("tmdb", in: item)
        let mediaType = item.isSeries ? "show" : "movie"

        var urls: [URL] = []

        if let imdbID, imdbID.lowercased().hasPrefix("tt") {
            var components = URLComponents()
            components.scheme = "https"
            components.host = baseHost
            let encoded = imdbID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? imdbID
            components.path = "/imdb/\(mediaType)/\(encoded)"
            components.queryItems = [URLQueryItem(name: "apikey", value: trimmedKey)]
            if let url = components.url { urls.append(url) }
        }

        if let tmdbID, tmdbID.allSatisfy(\.isNumber) {
            var components = URLComponents()
            components.scheme = "https"
            components.host = baseHost
            components.path = "/tmdb/\(mediaType)/\(tmdbID)"
            components.queryItems = [URLQueryItem(name: "apikey", value: trimmedKey)]
            if let url = components.url { urls.append(url) }
        }

        return urls
    }

    enum BatchProvider: String, Sendable {
        case imdb
        case tmdb
    }

    /// Fetches ratings for up to 200 items of the same `(provider, mediaType)` in a single POST call.
    /// Returns a dictionary keyed by normalized external ID (lowercased IMDb ID or numeric TMDB ID string).
    static func fetchBatchRatings(
        provider: BatchProvider,
        mediaType: String,
        ids: [String],
        apiKey: String
    ) async throws -> [String: ExternalMediaRatings] {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty, !ids.isEmpty else { return [:] }

        var components = URLComponents()
        components.scheme = "https"
        components.host = baseHost
        components.path = "/\(provider.rawValue)/\(mediaType)"
        components.queryItems = [URLQueryItem(name: "apikey", value: trimmedKey)]
        guard let url = components.url else { throw ClientError.badResponse }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["ids": ids])

        let session = makeSession()
        defer { session.finishTasksAndInvalidate() }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw ClientError.network
        }

        guard let http = response as? HTTPURLResponse else {
            throw ClientError.badResponse
        }
        switch http.statusCode {
        case 200..<300:
            return try decodeBatchRatings(from: data, provider: provider)
        case 401, 403:
            throw ClientError.invalidKey
        case 429:
            throw ClientError.rateLimited
        default:
            throw ClientError.badResponse
        }
    }

    static func decodeBatchRatings(
        from data: Data,
        provider: BatchProvider,
        now: Date = Date()
    ) throws -> [String: ExternalMediaRatings] {
        guard let array = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw ClientError.badResponse
        }
        var results: [String: ExternalMediaRatings] = [:]
        for root in array {
            let ratings = decodeRatingsObject(root, now: now)
            guard !ratings.isEmpty else { continue }
            let idsDict = root["ids"] as? [String: Any]
            let key: String?
            switch provider {
            case .imdb:
                key = (stringValue(root["imdbid"]) ?? stringValue(idsDict?["imdb"]))?.lowercased()
            case .tmdb:
                if let tmdbInt = intValue(root["tmdbid"]) ?? intValue(idsDict?["tmdb"]) {
                    key = String(tmdbInt)
                } else {
                    key = nil
                }
            }
            if let key, !key.isEmpty {
                results[key] = ratings
            }
        }
        return results
    }

    static func decodeRatings(from data: Data, now: Date = Date()) throws -> ExternalMediaRatings {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ClientError.badResponse
        }
        return decodeRatingsObject(root, now: now)
    }

    private static func decodeRatingsObject(_ root: [String: Any], now: Date) -> ExternalMediaRatings {
        let idsDict = root["ids"] as? [String: Any]
        let imdbId = stringValue(root["imdbid"]) ?? stringValue(idsDict?["imdb"])
        let tmdbId = intValue(root["tmdbid"]) ?? intValue(idsDict?["tmdb"])
        let mediaType = stringValue(root["type"])?.lowercased()
        let rawRatings = root["ratings"] as? [[String: Any]] ?? []

        var bySource: [ExternalRatingSource: ExternalRatingEntry] = [:]
        for raw in rawRatings {
            guard let source = parseSource(stringValue(raw["source"])) else { continue }
            let rawVal = doubleValue(raw["value"])
            let rawScore = intValue(raw["score"])
            let resolvedValue: Double?
            if let rawVal, rawVal > 0 {
                resolvedValue = rawVal
            } else if let rawScore, rawScore > 0 {
                resolvedValue = Double(rawScore)
            } else {
                resolvedValue = nil
            }
            guard let finalValue = resolvedValue else { continue }

            let resolvedURL = resolveURL(
                rawURL: stringValue(raw["url"]),
                source: source,
                imdbId: imdbId,
                tmdbId: tmdbId,
                mediaType: mediaType
            )
            bySource[source] = ExternalRatingEntry(
                source: source,
                value: finalValue,
                score: rawScore,
                votes: intValue(raw["votes"]),
                urlString: resolvedURL
            )
        }

        let sorted = bySource.values.sorted { $0.source.priority < $1.source.priority }
        return ExternalMediaRatings(entries: sorted, fetchedAt: now)
    }

    private static func stringValue(_ raw: Any?) -> String? {
        if let str = raw as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return nil
    }

    private static func doubleValue(_ raw: Any?) -> Double? {
        if let num = raw as? NSNumber {
            // Avoid interpreting JSON booleans as 0/1 numbers.
            if CFGetTypeID(num) == CFBooleanGetTypeID() { return nil }
            return num.doubleValue
        }
        if let str = raw as? String {
            return Double(str.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let d = doubleValue(raw) {
            return Int(d.rounded())
        }
        return nil
    }

    private static func parseSource(_ raw: String?) -> ExternalRatingSource? {
        guard let normalized = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return nil
        }
        switch normalized {
        case "imdb":
            return .imdb
        case "tomatoes", "rotten tomatoes", "rottentomatoes":
            return .tomatoes
        case "popcorn", "tomatoesaudience", "tomatoes_audience", "audience":
            return .tomatoesAudience
        case "trakt":
            return .trakt
        case "metacritic":
            return .metacritic
        case "letterboxd":
            return .letterboxd
        case "tmdb":
            return .tmdb
        default:
            return nil
        }
    }

    private static func resolveURL(
        rawURL: String?,
        source: ExternalRatingSource,
        imdbId: String?,
        tmdbId: Int?,
        mediaType: String?
    ) -> String? {
        if let rawURL, !rawURL.isEmpty {
            if rawURL.hasPrefix("https://") {
                return rawURL
            }
            if rawURL.hasPrefix("/") {
                switch source {
                case .imdb: return "https://www.imdb.com\(rawURL)"
                case .tomatoes, .tomatoesAudience: return "https://www.rottentomatoes.com\(rawURL)"
                case .trakt: return "https://trakt.tv\(rawURL)"
                case .metacritic: return "https://www.metacritic.com\(rawURL)"
                case .letterboxd: return "https://letterboxd.com\(rawURL)"
                case .tmdb: return "https://www.themoviedb.org\(rawURL)"
                }
            }
        }
        switch source {
        case .imdb:
            if let imdbId, !imdbId.isEmpty { return "https://www.imdb.com/title/\(imdbId)/" }
        case .tmdb:
            if let tmdbId {
                let kind = (mediaType == "show" || mediaType == "series") ? "tv" : "movie"
                return "https://www.themoviedb.org/\(kind)/\(tmdbId)"
            }
        case .trakt:
            if let imdbId, !imdbId.isEmpty { return "https://trakt.tv/search/imdb/\(imdbId)" }
        default:
            break
        }
        return nil
    }

    private static func providerValue(_ name: String, in item: JellyfinItem) -> String? {
        guard let raw = item.providerIds?.first(where: { $0.key.lowercased() == name })?.value else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

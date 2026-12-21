import Foundation

/// Optional zero-key public subtitle fallback provider (`mode == .builtin`).
///
/// Design constraints:
/// - Strictly short-timeout (`<= 3s`) so it never delays playback startup or stalls scans.
/// - Any timeout, network failure, or parse mismatch degrades silently to `.miss` (never blocks).
/// - Can be toggled off independently in Provider Management; disabled by default under `XCTest` unless a custom session is injected.
struct BuiltinPublicSubtitleProvider: SubtitleProvider {
    let meta = ProviderMeta(
        id: "builtin-public",
        displayName: "内置公共源",
        mode: .builtin,
        supportsChineseEffects: false,
        requiresCredentials: false
    )
    let kind: SubtitleProviderKind = .builtinPublic

    private let endpoint: URL
    private let session: URLSession
    private let isCustomSession: Bool

    static let defaultEndpoint = URL(string: "https://rest.opensubtitles.org/search")!

    private static let sharedShortTimeoutSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 3.0
        config.timeoutIntervalForResource = 3.0
        return URLSession(configuration: config)
    }()

    init(
        endpoint: URL = Self.defaultEndpoint,
        session: URLSession? = nil
    ) {
        self.endpoint = endpoint
        self.session = session ?? Self.sharedShortTimeoutSession
        self.isCustomSession = session != nil
    }

    func verify() async -> ProviderHealth {
        .ready
    }

    func search(_ request: SubtitleSearchRequest) async -> ProviderResult<[SubtitleSearchCandidate]> {
        if !isCustomSession && ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return .miss
        }
        guard let url = buildSearchURL(for: request) else { return .miss }
        var req = URLRequest(url: url, timeoutInterval: 3.0)
        req.setValue("TemporaryUserAgent", forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else { return .miss }
            if http.statusCode == 429 || http.statusCode == 406 {
                return .failure(.rateLimited(retryAfterSeconds: nil))
            }
            guard (200..<300).contains(http.statusCode),
                  let items = try? JSONDecoder().decode([RawPublicRecord].self, from: data) else {
                return .miss
            }
            let mapped = items.compactMap { record -> SubtitleSearchCandidate? in
                guard let idInt = Int(record.idSubtitleFile ?? ""),
                      let downloadStr = record.subDownloadLink,
                      let downloadURL = URL(string: downloadStr),
                      downloadURL.scheme == "https" else {
                    return nil
                }
                let filename = record.subFileName ?? "public-\(idInt).srt"
                let title = record.movieReleaseName ?? filename
                let lang = record.iso639 ?? (request.englishCompanionOnly ? "en" : "zh")
                let combined = "\(title) \(filename)"
                let isStrong = request.releaseHint?.isStrongMatch(for: combined) ?? false
                // Encode safe download URL reference inside candidate id while keeping numeric remoteID.
                return SubtitleSearchCandidate(
                    id: "builtin:\(idInt):\(downloadStr)",
                    providerID: meta.id,
                    providerKind: .builtinPublic,
                    remoteID: idInt,
                    title: title,
                    language: lang,
                    filename: filename,
                    score: request.releaseHint?.compatibilityScore(for: combined) ?? 0,
                    isStrongReleaseMatch: isStrong
                )
            }
            .sorted { $0.score > $1.score }
            return mapped.isEmpty ? .miss : .hit(Array(mapped.prefix(10)))
        } catch {
            return .miss
        }
    }

    func download(_ candidate: SubtitleSearchCandidate, preferredLanguage: String) async -> ProviderResult<DownloadedSubtitlePayload> {
        if !isCustomSession && ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return .miss
        }
        guard let url = Self.extractDownloadURL(from: candidate.id),
              url.scheme == "https" else {
            return .miss
        }
        var req = URLRequest(url: url, timeoutInterval: 3.0)
        req.setValue("TemporaryUserAgent", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  !data.isEmpty,
                  data.count <= SubtitleTranscoder.maximumBytes else {
                return .miss
            }
            let ext = URL(fileURLWithPath: candidate.filename).pathExtension.lowercased()
            return .hit(DownloadedSubtitlePayload(
                data: data,
                fileExtension: ext.isEmpty ? "srt" : ext,
                title: "[公共] \(candidate.title)",
                language: candidate.language,
                remoteID: candidate.remoteID,
                providerID: meta.id,
                providerKind: .builtinPublic
            ))
        } catch {
            return .miss
        }
    }

    private func buildSearchURL(for request: SubtitleSearchRequest) -> URL? {
        let langCode: String = {
            if request.englishCompanionOnly { return "eng" }
            let raw = request.preferredLanguage.lowercased()
            if raw.contains("en") { return "eng" }
            if raw.contains("ja") || raw.contains("jpn") { return "jpn" }
            if raw.contains("ko") || raw.contains("kor") { return "kor" }
            return "chi"
        }()

        var segments: [String] = []
        if let imdb = request.item?.providerIds?.first(where: { $0.key.lowercased() == "imdb" })?.value {
            let digits = imdb.lowercased().replacingOccurrences(of: "tt", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !digits.isEmpty, request.item?.type != "Episode" {
                segments.append("imdbid-\(digits)")
            }
        }
        if segments.isEmpty {
            let rawQuery = !request.keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? request.keyword
                : (request.item.map { SubtitleCandidateScorer.buildSearchQuery(for: $0, series: request.series) } ?? request.filename ?? "")
            let encoded = rawQuery
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
            guard !encoded.isEmpty else { return nil }
            segments.append("query-\(encoded)")
        }
        segments.append("sublanguageid-\(langCode)")
        let suffix = segments.joined(separator: "/")
        return URL(string: "\(endpoint.absoluteString)/\(suffix)")
    }

    private static func extractDownloadURL(from candidateID: String) -> URL? {
        let parts = candidateID.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        return URL(string: String(parts[2]))
    }

    private struct RawPublicRecord: Decodable {
        let idSubtitleFile: String?
        let subFileName: String?
        let movieReleaseName: String?
        let iso639: String?
        let subDownloadLink: String?

        enum CodingKeys: String, CodingKey {
            case idSubtitleFile = "IDSubtitleFile"
            case subFileName = "SubFileName"
            case movieReleaseName = "MovieReleaseName"
            case iso639 = "ISO639"
            case subDownloadLink = "SubDownloadLink"
        }
    }
}

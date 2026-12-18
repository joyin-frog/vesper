import Foundation

/// Wraps `AssrtClient` (伪射手) behind the unified `SubtitleProvider` contract without rewriting HTTP logic.
struct AssrtSubtitleProvider: SubtitleProvider {
    let meta = ProviderMeta(
        id: "assrt",
        displayName: "伪射手（Assrt）",
        mode: .byok,
        supportsChineseEffects: true,
        requiresCredentials: true
    )
    let kind: SubtitleProviderKind = .assrt

    private let baseURL: URL
    private let session: URLSession
    private let tokenReader: @Sendable () async -> String?

    init(
        baseURL: URL = AssrtClient.defaultBaseURL,
        session: URLSession = .shared,
        tokenReader: @escaping @Sendable () async -> String? = { await AssrtCredentials.readToken() }
    ) {
        self.baseURL = baseURL
        self.session = session
        self.tokenReader = tokenReader
    }

    func verify() async -> ProviderHealth {
        guard let token = await tokenReader()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty else {
            return .unconfigured
        }
        guard let client = try? AssrtClient(token: token, baseURL: baseURL, session: session) else {
            return .failing(reason: "Token 无效")
        }
        switch await client.verify() {
        case .valid: return .ready
        case .invalid: return .failing(reason: "Token 无效")
        case .unreachable: return .failing(reason: "无法连接伪射手")
        case .unknown, .checking: return .unconfigured
        }
    }

    func search(_ request: SubtitleSearchRequest) async -> ProviderResult<[SubtitleSearchCandidate]> {
        if request.englishCompanionOnly {
            return .miss
        }
        guard let token = await tokenReader()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty else {
            return .failure(.unconfigured)
        }
        let queryText = Self.resolveQueryText(for: request)
        guard !queryText.isEmpty else { return .miss }

        do {
            let client = try AssrtClient(token: token, baseURL: baseURL, session: session)
            let raw = try await client.search(query: queryText, limit: 15)
            let ranked = SubtitleCandidateScorer.rankAssrt(
                raw,
                preferredLanguage: request.preferredLanguage,
                releaseHint: request.releaseHint
            )
            let candidates = ranked.map { sub -> SubtitleSearchCandidate in
                let score = SubtitleCandidateScorer.scoreAssrt(
                    sub,
                    preferredLanguage: request.preferredLanguage,
                    releaseHint: request.releaseHint
                )
                let isStrong = request.releaseHint?.isStrongMatch(for: sub.displayTitle) ?? false
                return SubtitleSearchCandidate(
                    id: "assrt:\(sub.id)",
                    providerID: meta.id,
                    providerKind: .assrt,
                    remoteID: sub.id,
                    title: sub.displayTitle,
                    language: sub.languages.isEmpty ? "zh" : sub.languages.joined(separator: "/"),
                    filename: sub.filename ?? sub.displayTitle,
                    score: score,
                    isStrongReleaseMatch: isStrong
                )
            }
            return candidates.isEmpty ? .miss : .hit(candidates)
        } catch let error as AssrtError {
            return .failure(Self.mapError(error))
        } catch {
            return .failure(.network(code: nil))
        }
    }

    func download(_ candidate: SubtitleSearchCandidate, preferredLanguage: String) async -> ProviderResult<DownloadedSubtitlePayload> {
        guard let token = await tokenReader()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty else {
            return .failure(.unconfigured)
        }
        do {
            let client = try AssrtClient(token: token, baseURL: baseURL, session: session)
            guard let detail = try await client.detail(id: abs(candidate.remoteID)) else {
                return .miss
            }
            let downloaded = try await client.downloadBestSubtitle(from: detail, preferredLanguage: preferredLanguage)
            return .hit(DownloadedSubtitlePayload(
                data: downloaded.data,
                fileExtension: downloaded.ext,
                title: "[伪射手] \(detail.displayTitle)",
                language: preferredLanguage,
                remoteID: -abs(detail.id),
                providerID: meta.id,
                providerKind: .assrt
            ))
        } catch let error as AssrtError {
            return .failure(Self.mapError(error))
        } catch {
            return .failure(.network(code: nil))
        }
    }

    private static func resolveQueryText(for request: SubtitleSearchRequest) -> String {
        let trimmed = request.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if let item = request.item {
            return SubtitleCandidateScorer.buildSearchQuery(for: item, series: request.series)
        }
        if let filename = request.filename, !filename.isEmpty {
            return TMDBQueryNormalizer.normalize(title: filename, year: nil).query
        }
        return ""
    }

    static func mapError(_ error: AssrtError) -> ProviderError {
        switch error {
        case .missingToken: .unconfigured
        case .authentication: .authFailed
        case .quota: .rateLimited(retryAfterSeconds: nil)
        case .network: .network(code: nil)
        case .transport(let code), .response(let code): .network(code: code)
        case .invalidResponse: .invalidOutput
        case .unsupportedArchive: .unsupported
        }
    }
}

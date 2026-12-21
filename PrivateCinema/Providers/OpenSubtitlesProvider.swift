import Foundation

/// Wraps `OpenSubtitlesClient` behind the unified `SubtitleProvider` contract without rewriting HTTP logic.
struct OpenSubtitlesProvider: SubtitleProvider {
    let meta = ProviderMeta(
        id: "opensubtitles",
        displayName: "OpenSubtitles",
        mode: .byok,
        supportsChineseEffects: false,
        requiresCredentials: true
    )
    let kind: SubtitleProviderKind = .openSubtitles

    private let transport: URLSession
    private let apiKeyReader: @Sendable () async -> String?

    init(
        transport: URLSession = OpenSubtitlesClient.transport,
        apiKeyReader: @escaping @Sendable () async -> String? = { await OpenSubtitlesCredentials.readAPIKey() }
    ) {
        self.transport = transport
        self.apiKeyReader = apiKeyReader
    }

    func verify() async -> ProviderHealth {
        guard let key = await apiKeyReader()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else {
            return .unconfigured
        }
        let client = OpenSubtitlesClient(apiKey: key, transport: transport)
        switch await client.verify() {
        case .valid: return .ready
        case .invalid: return .failing(reason: "API Key 无效")
        case .unreachable: return .failing(reason: "无法连接 OpenSubtitles")
        case .unknown, .checking: return .unconfigured
        }
    }

    func search(_ request: SubtitleSearchRequest) async -> ProviderResult<[SubtitleSearchCandidate]> {
        guard let key = await apiKeyReader()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else {
            return .failure(.unconfigured)
        }
        let client = OpenSubtitlesClient(apiKey: key, transport: transport)
        let queryLanguages = request.englishCompanionOnly
            ? "en"
            : (request.languages.isEmpty
               ? SubtitleLanguageMatcher.openSubtitlesLanguages(for: request.preferredLanguage)
               : request.languages)
        let query = OpenSubtitlesQuery.media(
            item: request.item,
            series: request.series,
            filename: request.filename,
            movieHash: request.movieHash,
            keyword: request.keyword,
            languages: queryLanguages
        )
        do {
            let found = try await client.search(query)
            if request.englishCompanionOnly {
                let englishOnly = found.filter { sub in
                    let lang = sub.language.lowercased()
                    return lang == "en" || lang == "eng" || lang.hasPrefix("en-") || lang.hasPrefix("en_")
                }
                guard !englishOnly.isEmpty else { return .miss }
                // Place the top scored English companion first while preserving alternates.
                let best = SubtitleCandidateScorer.pickBestEnglishOpenSubtitle(from: englishOnly, releaseHint: request.releaseHint)
                let ordered: [OpenSubtitle] = {
                    guard let best else { return englishOnly }
                    return [best] + englishOnly.filter { $0.id != best.id }
                }()
                let candidates = ordered.enumerated().map { idx, sub -> SubtitleSearchCandidate in
                    let combined = "\(sub.title) \(sub.filename)"
                    let isStrong = request.releaseHint?.isStrongMatch(for: combined) ?? false
                    return SubtitleSearchCandidate(
                        id: "opensubtitles:\(sub.id)",
                        providerID: meta.id,
                        providerKind: .openSubtitles,
                        remoteID: sub.id,
                        title: sub.title,
                        language: sub.language,
                        filename: sub.filename,
                        score: 100 - idx,
                        isStrongReleaseMatch: isStrong
                    )
                }
                return .hit(candidates)
            }

            let ranked = SubtitleCandidateScorer.rankOpenSubtitles(
                found,
                preferredLanguage: request.preferredLanguage,
                releaseHint: request.releaseHint
            )
            let candidates = ranked.map { sub -> SubtitleSearchCandidate in
                let combined = "\(sub.title) \(sub.filename)"
                let score = SubtitleCandidateScorer.scoreOpenSubtitle(
                    sub,
                    preferredLanguage: request.preferredLanguage,
                    releaseHint: request.releaseHint
                )
                let isStrong = request.releaseHint?.isStrongMatch(for: combined) ?? false
                return SubtitleSearchCandidate(
                    id: "opensubtitles:\(sub.id)",
                    providerID: meta.id,
                    providerKind: .openSubtitles,
                    remoteID: sub.id,
                    title: sub.title,
                    language: sub.language,
                    filename: sub.filename,
                    score: score,
                    isStrongReleaseMatch: isStrong
                )
            }
            return candidates.isEmpty ? .miss : .hit(candidates)
        } catch let error as OpenSubtitlesError {
            return .failure(Self.mapError(error))
        } catch {
            return .failure(.network(code: nil))
        }
    }

    func download(_ candidate: SubtitleSearchCandidate, preferredLanguage: String) async -> ProviderResult<DownloadedSubtitlePayload> {
        guard let key = await apiKeyReader()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else {
            return .failure(.unconfigured)
        }
        let client = OpenSubtitlesClient(apiKey: key, transport: transport)
        let target = OpenSubtitle(
            id: candidate.remoteID,
            title: candidate.title,
            language: candidate.language,
            filename: candidate.filename,
            provider: .openSubtitles
        )
        do {
            let data = try await client.download(target)
            let ext = URL(fileURLWithPath: candidate.filename).pathExtension.lowercased()
            return .hit(DownloadedSubtitlePayload(
                data: data,
                fileExtension: ext.isEmpty ? "srt" : ext,
                title: candidate.title,
                language: candidate.language,
                remoteID: candidate.remoteID,
                providerID: meta.id,
                providerKind: .openSubtitles
            ))
        } catch let error as OpenSubtitlesError {
            return .failure(Self.mapError(error))
        } catch {
            return .failure(.network(code: nil))
        }
    }

    static func mapError(_ error: OpenSubtitlesError) -> ProviderError {
        switch error {
        case .missingKey: .unconfigured
        case .authentication: .authFailed
        case .quota: .rateLimited(retryAfterSeconds: nil)
        case .network: .network(code: nil)
        case .transport(let code), .response(let code): .network(code: code)
        case .invalidResponse, .noMedia: .invalidOutput
        }
    }
}

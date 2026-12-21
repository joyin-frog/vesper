import Foundation

/// Wraps the existing `TMDBClient` and `TMDBCredentials` behind the unified `ScraperProvider` contract.
struct TMDBScraperProvider: ScraperProvider {
    let meta = ProviderMeta(
        id: "tmdb",
        displayName: "TMDB",
        mode: .byok,
        supportsChineseEffects: false,
        requiresCredentials: true
    )

    private let credentialReader: @Sendable () async -> String?
    private let session: URLSession
    private let baseURL: URL

    init(
        baseURL: URL = TMDBClient.defaultAPIBase,
        session: URLSession = .shared,
        credentialReader: @escaping @Sendable () async -> String? = { await TMDBCredentials.readCredential() }
    ) {
        self.baseURL = baseURL
        self.session = session
        self.credentialReader = credentialReader
    }

    func verify() async -> ProviderHealth {
        guard let credential = await credentialReader()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !credential.isEmpty else {
            return .unconfigured
        }
        guard let client = try? TMDBClient(credential: credential, baseURL: baseURL, session: session) else {
            return .failing(reason: "凭证格式无效")
        }
        switch await client.verify() {
        case .valid: return .ready
        case .invalid: return .failing(reason: "API Key / Token 无效")
        case .unreachable: return .failing(reason: "无法连接 TMDB")
        case .unknown, .checking: return .unconfigured
        }
    }

    func enrich(item: JellyfinItem) async -> ProviderResult<EnrichedMedia> {
        guard let credential = await credentialReader()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !credential.isEmpty else {
            return .failure(.unconfigured)
        }
        guard let client = try? TMDBClient(credential: credential, baseURL: baseURL, session: session) else {
            return .failure(.authFailed)
        }
        do {
            if let enriched = try await client.enrich(item: item) {
                return .hit(enriched)
            }
            return .miss
        } catch let error as TMDBError {
            return .failure(Self.mapError(error))
        } catch {
            return .failure(.network(code: nil))
        }
    }

    static func mapError(_ error: TMDBError) -> ProviderError {
        switch error {
        case .missingCredential: .unconfigured
        case .authentication: .authFailed
        case .rateLimited: .rateLimited(retryAfterSeconds: nil)
        case .notFound: .invalidOutput
        case .network: .network(code: nil)
        case .transport(let code), .response(let code): .network(code: code)
        case .invalidResponse: .invalidOutput
        }
    }
}

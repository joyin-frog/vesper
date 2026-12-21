import Foundation

/// Wraps the existing `MDBListClient` and `MDBListCredentials` behind the unified `RatingProvider` contract.
struct MDBListRatingProvider: RatingProvider {
    let meta = ProviderMeta(
        id: "mdblist",
        displayName: "MDBList",
        mode: .byok,
        supportsChineseEffects: false,
        requiresCredentials: true
    )

    private let credentialReader: @Sendable () async -> String?

    init(credentialReader: @escaping @Sendable () async -> String? = { await MDBListCredentials.readCredential() }) {
        self.credentialReader = credentialReader
    }

    func verify() async -> ProviderHealth {
        guard let key = await credentialReader()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else {
            return .unconfigured
        }
        switch await MDBListClient.validateCredential(key) {
        case .valid: return .ready
        case .invalid: return .failing(reason: "API Key 无效")
        case .unreachable: return .failing(reason: "无法连接 MDBList")
        case .unknown, .checking: return .unconfigured
        }
    }

    func fetchRatings(item: JellyfinItem) async -> ProviderResult<ExternalMediaRatings> {
        guard let key = await credentialReader()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else {
            return .failure(.unconfigured)
        }
        do {
            let ratings = try await MDBListClient.fetchRatings(for: item, apiKey: key)
            return ratings.isEmpty ? .miss : .hit(ratings)
        } catch let error as MDBListClient.ClientError {
            if error == .notFound { return .miss }
            return .failure(Self.mapError(error))
        } catch {
            return .failure(.network(code: nil))
        }
    }

    static func mapError(_ error: MDBListClient.ClientError) -> ProviderError {
        switch error {
        case .invalidKey: .authFailed
        case .rateLimited: .rateLimited(retryAfterSeconds: nil)
        case .notFound: .invalidOutput
        case .network: .network(code: nil)
        case .badResponse: .invalidOutput
        }
    }
}

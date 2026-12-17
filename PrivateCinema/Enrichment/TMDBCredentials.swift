import Foundation
import Security

/// Silent visual connection status for third-party API keys (rendered as green/red/amber dot).
enum CredentialHealth: Equatable, Sendable {
    case unknown
    case checking
    case valid
    case invalid
    case unreachable

    var tooltip: String {
        switch self {
        case .unknown: "已保存在钥匙串"
        case .checking: "正在校验…"
        case .valid: "校验通过"
        case .invalid: "Key 无效，请检查后重试"
        case .unreachable: "暂时连不上网络，Key 已保存"
        }
    }
}

/// TMDB API Key (v3) or Read Access Token (v4 JWT) lives exclusively in macOS Keychain —
/// never in UserDefaults, config exports, URLs in logs, or diagnostics.
enum TMDBCredentials {
    private static let service = "local.privatecinema.macos.tmdb"
    private static let apiKeyAccount = "apiKey"

    enum AuthMode: Equatable, Sendable {
        /// TMDB v4 Read Access Token (JWT Bearer token starting with `eyJ` or containing `.` segments).
        case bearerToken(String)
        /// TMDB v3 API Key (passed as `api_key` query parameter).
        case apiKey(String)
    }

    static func classify(_ raw: String) -> AuthMode? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("eyJ") || trimmed.filter({ $0 == "." }).count >= 2 || trimmed.count > 48 {
            return .bearerToken(trimmed)
        }
        return .apiKey(trimmed)
    }

    static func readCredential() async -> String? {
        await Task.detached(priority: .userInitiated) { readSync(account: apiKeyAccount) }.value
    }

    static func writeCredential(_ value: String) async throws {
        try await Task.detached(priority: .userInitiated) {
            try writeSync(value.trimmingCharacters(in: .whitespacesAndNewlines), account: apiKeyAccount)
        }.value
    }

    private static func readSync(account: String) -> String? {
        var item = query(account: account)
        item[kSecReturnData as String] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &value) == errSecSuccess,
              let data = value as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func writeSync(_ value: String, account: String) throws {
        let itemQuery = query(account: account)
        if value.isEmpty {
            let status = SecItemDelete(itemQuery as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw CredentialError() }
            return
        }
        let attributes = [kSecValueData as String: Data(value.utf8)]
        var status = SecItemUpdate(itemQuery as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = itemQuery.merging(attributes) { _, new in new }
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw CredentialError() }
    }

    private static func query(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    struct CredentialError: LocalizedError {
        var errorDescription: String? { "无法保存 TMDB 凭证到钥匙串，请检查系统钥匙串权限后重试。" }
    }
}

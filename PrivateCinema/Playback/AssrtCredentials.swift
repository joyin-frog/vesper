import Foundation
import Security

/// Assrt (伪射手) API Token lives exclusively in macOS Keychain —
/// never in UserDefaults, config exports, URLs in logs, or diagnostics.
enum AssrtCredentials {
    private static let service = "local.privatecinema.macos.assrt"
    private static let tokenAccount = "token"

    static func readToken() async -> String? {
        await Task.detached(priority: .userInitiated) { readSync(account: tokenAccount) }.value
    }

    static func writeToken(_ value: String) async throws {
        try await Task.detached(priority: .userInitiated) {
            try writeSync(value.trimmingCharacters(in: .whitespacesAndNewlines), account: tokenAccount)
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
        var errorDescription: String? { "无法保存伪射手 Token 到钥匙串，请检查系统钥匙串权限后重试。" }
    }
}

import Foundation
import Security

/// MDBList API Key lives exclusively in macOS Keychain — never in UserDefaults,
/// config exports, or diagnostic logs. Keeps an in-memory copy for the current
/// app session so opening detail pages never triggers repeated Keychain prompts.
enum MDBListCredentials {
    private static let service = "local.privatecinema.macos.mdblist"
    private static let apiKeyAccount = "apiKey"

    private actor MemoryCache {
        var loaded = false
        var value: String?

        func get() -> (loaded: Bool, value: String?) { (loaded, value) }
        func set(_ newValue: String?) {
            loaded = true
            value = newValue
        }
    }

    private static let memoryCache = MemoryCache()

    private static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    static func readCredential() async -> String? {
        guard !isRunningTests else { return nil }
        let cached = await memoryCache.get()
        if cached.loaded {
            return cached.value
        }
        let diskValue = await Task.detached(priority: .userInitiated) {
            readSync(account: apiKeyAccount)
        }.value
        await memoryCache.set(diskValue)
        return diskValue
    }

    static func writeCredential(_ value: String) async throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isRunningTests else { return }
        try await Task.detached(priority: .userInitiated) {
            try writeSync(trimmed, account: apiKeyAccount)
        }.value
        await memoryCache.set(trimmed.isEmpty ? nil : trimmed)
    }

    private static func readSync(account: String) -> String? {
        var item = query(account: account)
        item[kSecReturnData as String] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &value) == errSecSuccess,
              let data = value as? Data else { return nil }
        let decoded = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (decoded?.isEmpty == false) ? decoded : nil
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
        var errorDescription: String? { "无法保存 MDBList 凭证到钥匙串，请检查系统钥匙串权限后重试。" }
    }
}

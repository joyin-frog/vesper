import Foundation
import Security

enum AITranslationPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case deepSeek = "deepseek"
    case geminiFlash = "gemini_flash"
    case qwen = "qwen"
    case siliconFlow = "siliconflow"
    case volcEngine = "volcengine"
    case openAI = "openai"
    case ollama = "ollama"
    case custom = "custom"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .deepSeek: "DeepSeek"
        case .geminiFlash: "Gemini Flash"
        case .qwen: "通义千问"
        case .siliconFlow: "硅基流动"
        case .volcEngine: "火山方舟"
        case .openAI: "OpenAI"
        case .ollama: "本地 Ollama"
        case .custom: "自定义端点"
        }
    }

    var defaultBaseURLString: String {
        switch self {
        case .deepSeek: "https://api.deepseek.com/v1"
        case .geminiFlash: "https://generativelanguage.googleapis.com/v1beta/openai"
        case .qwen: "https://dashscope.aliyuncs.com/compatible-mode/v1"
        case .siliconFlow: "https://api.siliconflow.cn/v1"
        case .volcEngine: "https://ark.cn-beijing.volces.com/api/v3"
        case .openAI: "https://api.openai.com/v1"
        case .ollama: "http://127.0.0.1:11434/v1"
        case .custom: ""
        }
    }

    var defaultModel: String {
        switch self {
        case .deepSeek: "deepseek-chat"
        case .geminiFlash: "gemini-2.5-flash"
        case .qwen: "qwen-plus"
        case .siliconFlow: "Qwen/Qwen2.5-14B-Instruct"
        case .volcEngine: "doubao-1-5-pro-32k-250115"
        case .openAI: "gpt-4o-mini"
        case .ollama: "qwen2.5:14b"
        case .custom: "gpt-4o-mini"
        }
    }

    var requiresAPIKey: Bool {
        self != .ollama
    }

    var isLocalOnly: Bool {
        self == .ollama
    }

    var providerMode: ProviderMode {
        isLocalOnly ? .local : .byok
    }

    static func availablePresets(for capabilities: PlatformCapabilities) -> [AITranslationPreset] {
        allCases.filter { !$0.isLocalOnly || capabilities.allowsLocalProcessProviders }
    }
}

/// Non-sensitive AI translation preferences persisted in `UserDefaults` and `VesperConfiguration`.
/// API keys are strictly stored in `AITranslationCredentials` (Keychain) and never serialized here.
struct AITranslationSettings: Codable, Equatable, Sendable {
    var enabled: Bool = false
    var autoFallbackWhenMissingChinese: Bool = false
    var preset: AITranslationPreset = .deepSeek
    var customBaseURL: String = ""
    var model: String = ""
    var targetLanguage: String = "简体中文"

    var resolvedBaseURLString: String {
        let trimmedCustom = customBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if preset == .custom || !trimmedCustom.isEmpty {
            return trimmedCustom
        }
        return preset.defaultBaseURLString
    }

    var resolvedBaseURL: URL? {
        let raw = resolvedBaseURLString
        guard !raw.isEmpty, let url = URL(string: raw), let scheme = url.scheme?.lowercased() else {
            return nil
        }
        if scheme == "https" {
            return url
        }
        if scheme == "http", let host = url.host?.lowercased(),
           host == "127.0.0.1" || host == "localhost" || host == "::1" || host.hasPrefix("192.168.") || host.hasPrefix("10.") {
            return url
        }
        return nil
    }

    var resolvedModel: String {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? preset.defaultModel : trimmed
    }

    var resolvedTargetLanguage: String {
        let trimmed = targetLanguage.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "简体中文" : trimmed
    }

    var modelIdentifier: String {
        "\(preset.rawValue):\(resolvedModel)"
    }

    var summaryLabel: String {
        "\(preset.displayName) · \(resolvedModel)"
    }

    static func load(from defaults: UserDefaults = .standard) -> AITranslationSettings {
        let enabled = defaults.bool(forKey: "aiTranslation.enabled")
        let autoFallback = defaults.bool(forKey: "aiTranslation.autoFallback")
        let preset = defaults.string(forKey: "aiTranslation.preset").flatMap(AITranslationPreset.init(rawValue:)) ?? .deepSeek
        let customBaseURL = defaults.string(forKey: "aiTranslation.customBaseURL") ?? ""
        let model = defaults.string(forKey: "aiTranslation.model") ?? ""
        let targetLanguage = defaults.string(forKey: "aiTranslation.targetLanguage") ?? "简体中文"
        return AITranslationSettings(
            enabled: enabled,
            autoFallbackWhenMissingChinese: autoFallback,
            preset: preset,
            customBaseURL: customBaseURL,
            model: model,
            targetLanguage: targetLanguage
        )
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: "aiTranslation.enabled")
        defaults.set(autoFallbackWhenMissingChinese, forKey: "aiTranslation.autoFallback")
        defaults.set(preset.rawValue, forKey: "aiTranslation.preset")
        defaults.set(customBaseURL, forKey: "aiTranslation.customBaseURL")
        defaults.set(model, forKey: "aiTranslation.model")
        defaults.set(targetLanguage, forKey: "aiTranslation.targetLanguage")
    }
}

/// AI Translator API Key lives exclusively in system Keychain — never in UserDefaults, config exports, or logs.
enum AITranslationCredentials {
    private static let service = "local.privatecinema.macos.aitranslation"
    private static let apiKeyAccount = "apiKey"

    static func readAPIKey() async -> String? {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else {
            return nil
        }
        return await Task.detached(priority: .userInitiated) { readSync(account: apiKeyAccount) }.value
    }

    static func writeAPIKey(_ value: String) async throws {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else {
            return
        }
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
        var errorDescription: String? { "无法保存 AI 翻译 API Key 到钥匙串，请检查系统钥匙串权限后重试。" }
    }
}

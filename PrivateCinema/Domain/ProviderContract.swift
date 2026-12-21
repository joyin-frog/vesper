import Foundation

enum ProviderMode: String, Codable, CaseIterable, Sendable {
    /// Built-in zero-key or public fallback with short timeout and toggle-off support.
    case builtin
    /// Bring-your-own API Key / Token (default open-source workhorse).
    case byok
    /// Local machine service (e.g. Ollama / Whisper on macOS or LAN).
    case local
    /// Reserved for optional hosted cloud aggregation services.
    case cloud

    var badgeTitle: String {
        switch self {
        case .builtin: "内置兜底"
        case .byok: "自带密钥"
        case .local: "本机服务"
        case .cloud: "云端托管"
        }
    }
}

struct ProviderMeta: Equatable, Identifiable, Sendable {
    let id: String
    let displayName: String
    let mode: ProviderMode
    let supportsChineseEffects: Bool
    let requiresCredentials: Bool

    init(
        id: String,
        displayName: String,
        mode: ProviderMode,
        supportsChineseEffects: Bool = false,
        requiresCredentials: Bool = true
    ) {
        self.id = id
        self.displayName = displayName
        self.mode = mode
        self.supportsChineseEffects = supportsChineseEffects
        self.requiresCredentials = requiresCredentials
    }
}

enum ProviderHealth: Equatable, Sendable {
    case ready
    case unconfigured
    case coolingDown(until: Date)
    case failing(reason: String)

    func isAvailable(at now: Date = Date()) -> Bool {
        switch self {
        case .ready:
            return true
        case .coolingDown(let until):
            return until <= now
        case .unconfigured, .failing:
            return false
        }
    }

    var shortLabel: String {
        switch self {
        case .ready: "就绪"
        case .unconfigured: "未配置"
        case .coolingDown: "冷却中"
        case .failing: "异常"
        }
    }
}

enum ProviderError: Error, LocalizedError, Equatable, Sendable {
    case unconfigured
    case authFailed
    case rateLimited(retryAfterSeconds: Int?)
    case network(code: Int?)
    case invalidOutput
    case unsupported

    var isRateLimit: Bool {
        if case .rateLimited = self { return true }
        return false
    }

    var errorDescription: String? {
        switch self {
        case .unconfigured:
            return "该服务尚未配置凭证，请先在设置中填写后再试。"
        case .authFailed:
            return "服务凭证无效或已过期，请检查 API Key / Token。"
        case .rateLimited(let retryAfter):
            if let retryAfter, retryAfter > 0 {
                return "请求触发限流或配额上限，请约 \(retryAfter) 秒后再试。"
            }
            return "请求触发限流或当日配额上限，已自动切换/冷却等待恢复。"
        case .network(let code):
            if let code, code != 0 {
                return "网络连接失败（代码 \(code)），请检查网络后重试。"
            }
            return "无法连接到远端服务，请检查网络后重试。"
        case .invalidOutput:
            return "远端服务返回了无法解析的内容。"
        case .unsupported:
            return "当前来源不支持该操作或文件格式。"
        }
    }
}

enum ProviderResult<Value: Sendable>: Sendable {
    case hit(Value)
    case miss
    case failure(ProviderError)

    var value: Value? {
        if case .hit(let v) = self { return v }
        return nil
    }

    var error: ProviderError? {
        if case .failure(let err) = self { return err }
        return nil
    }

    var isHit: Bool {
        if case .hit = self { return true }
        return false
    }

    var isMiss: Bool {
        if case .miss = self { return true }
        return false
    }

    var isRateLimited: Bool {
        error?.isRateLimit ?? false
    }
}

/// Fine-grained automatic subtitle scan statistics shown in Settings & diagnostics.
struct SubtitleScanStats: Codable, Equatable, Sendable {
    var matched: Int = 0
    var notFound: Int = 0
    var rateLimited: Int = 0
    var failed: Int = 0

    var totalProcessed: Int {
        matched + notFound + rateLimited + failed
    }

    var compactSummary: String {
        "已命中 \(matched) · 未找到 \(notFound) · 受限 \(rateLimited)"
    }

    mutating func reset() {
        matched = 0
        notFound = 0
        rateLimited = 0
        failed = 0
    }
}

// MARK: - Subtitle Provider DTOs

struct SubtitleSearchRequest: Equatable, Sendable {
    var item: JellyfinItem?
    var series: JellyfinItem?
    var filename: String?
    var movieHash: String?
    var keyword: String = ""
    var languages: String = "zh-cn,zh-tw,en"
    var preferredLanguage: String = "chi"
    var releaseHint: SubtitleCandidateScorer.ReleaseHint?
    var requireStrongReleaseMatch: Bool = false
    var englishCompanionOnly: Bool = false
}

struct SubtitleSearchCandidate: Identifiable, Equatable, Sendable {
    let id: String
    let providerID: String
    let providerKind: SubtitleProviderKind
    let remoteID: Int
    let title: String
    let language: String
    let filename: String
    let score: Int
    let isStrongReleaseMatch: Bool

    var openSubtitleRepresentation: OpenSubtitle {
        OpenSubtitle(
            id: providerKind == .assrt ? -abs(remoteID) : remoteID,
            title: title,
            language: language,
            filename: filename,
            provider: providerKind
        )
    }
}

struct DownloadedSubtitlePayload: Equatable, Sendable {
    let data: Data
    let fileExtension: String
    let title: String
    let language: String
    let remoteID: Int
    let providerID: String
    let providerKind: SubtitleProviderKind
}

// MARK: - Translation Provider DTOs

struct TranslationCueInput: Codable, Equatable, Sendable {
    let id: Int
    let text: String
}

struct TranslationContext: Equatable, Sendable {
    let title: String
    let year: Int?
    let genres: [String]
    let sourceLanguage: String?
    let targetLanguage: String
    let glossary: [String: String]

    init(
        title: String,
        year: Int? = nil,
        genres: [String] = [],
        sourceLanguage: String? = nil,
        targetLanguage: String = "简体中文",
        glossary: [String: String] = [:]
    ) {
        self.title = title
        self.year = year
        self.genres = genres
        self.sourceLanguage = sourceLanguage
        self.targetLanguage = targetLanguage
        self.glossary = glossary
    }
}

struct TranslationBatchRequest: Equatable, Sendable {
    let cues: [TranslationCueInput]
    let contextBefore: [String]
    let context: TranslationContext
}

struct TranslationBatchResponse: Equatable, Sendable {
    let translations: [Int: String]
    let promptTokens: Int?
    let completionTokens: Int?
}

// MARK: - Core Provider Protocols

protocol ScraperProvider: Sendable {
    var meta: ProviderMeta { get }
    func verify() async -> ProviderHealth
    func enrich(item: JellyfinItem) async -> ProviderResult<EnrichedMedia>
}

protocol RatingProvider: Sendable {
    var meta: ProviderMeta { get }
    func verify() async -> ProviderHealth
    func fetchRatings(item: JellyfinItem) async -> ProviderResult<ExternalMediaRatings>
}

protocol SubtitleProvider: Sendable {
    var meta: ProviderMeta { get }
    var kind: SubtitleProviderKind { get }
    func verify() async -> ProviderHealth
    func search(_ request: SubtitleSearchRequest) async -> ProviderResult<[SubtitleSearchCandidate]>
    func download(_ candidate: SubtitleSearchCandidate, preferredLanguage: String) async -> ProviderResult<DownloadedSubtitlePayload>
}

protocol TranslatorProvider: Sendable {
    var meta: ProviderMeta { get }
    func verify() async -> ProviderHealth
    func translate(batch: TranslationBatchRequest) async -> ProviderResult<TranslationBatchResponse>
}

/// Phase 3.5 extension seam for rescuing untranslated foreign-language clips via local or cloud ASR.
protocol SpeechRecognitionProvider: Sendable {
    var meta: ProviderMeta { get }
    func transcribe(audioFileURL: URL, languageHint: String?) async -> ProviderResult<[BilingualSubtitleMerger.Cue]>
}

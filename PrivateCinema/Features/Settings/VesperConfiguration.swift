import Foundation

struct VesperConfiguration: Codable, Equatable {
    static let currentVersion = 1
    static let supportedSubtitleFonts: Set<String> = [
        "PingFang SC", "PingFang TC", "Hiragino Sans GB", "Songti SC", "Heiti SC", "Kaiti SC"
    ]
    let version: Int
    let policy: PlaybackPolicy
    let pauseOnAudioOutputChange: Bool
    let autoSkipIntro: Bool
    let skipOutroToNext: Bool
    let autoPlayNextEpisode: Bool
    let playbackBufferMB: Int
    let skipIntroEnabled: Bool
    let hdrPassthrough: Bool
    let dolbyVisionMode: ColorPipeline.DolbyVisionMode
    let subtitleScale: Double
    let subtitlePosition: Double
    let subtitleFont: String
    let preserveSubtitleStyle: Bool
    let subtitleStylePreset: SubtitleStylePreset
    let subtitleHDRComfort: Bool
    let subtitleUseMargins: Bool
    let bitmapSubtitleSoften: Bool
    let bitmapSubtitleGrayscale: Bool
    let bilingualSubtitleLayout: BilingualSubtitleLayout
    let autoBilingualSubtitles: Bool
    let appearanceMode: AppearanceMode
    let useVibrancy: Bool
    let backgroundCacheEnabled: Bool
    let onlineSubtitleSearchEnabled: Bool
    let tmdbAutoEnrichmentEnabled: Bool
    let externalRatingsEnabled: Bool
    let autoDownloadSubtitlesEnabled: Bool
    let builtinPublicSubtitleEnabled: Bool
    let subtitleProviderOrder: [SubtitleProviderKind]
    let aiTranslationSettings: AITranslationSettings

    enum CodingKeys: String, CodingKey {
        case version, policy, pauseOnAudioOutputChange, autoSkipIntro, skipOutroToNext
        case autoPlayNextEpisode, playbackBufferMB, skipIntroEnabled, hdrPassthrough, dolbyVisionMode
        case subtitleScale, subtitlePosition, subtitleFont, preserveSubtitleStyle, subtitleStylePreset
        case subtitleHDRComfort, subtitleUseMargins, bitmapSubtitleSoften, bitmapSubtitleGrayscale
        case bilingualSubtitleLayout, autoBilingualSubtitles, appearanceMode, useVibrancy
        case backgroundCacheEnabled, onlineSubtitleSearchEnabled, tmdbAutoEnrichmentEnabled
        case externalRatingsEnabled, autoDownloadSubtitlesEnabled, builtinPublicSubtitleEnabled
        case subtitleProviderOrder, aiTranslationSettings
    }

    init(
        version: Int = currentVersion,
        policy: PlaybackPolicy,
        pauseOnAudioOutputChange: Bool = true,
        autoPlayNextEpisode: Bool = true,
        autoSkipIntro: Bool = false,
        skipOutroToNext: Bool = false,
        playbackBufferMB: Int = 512,
        skipIntroEnabled: Bool = true,
        hdrPassthrough: Bool = true,
        dolbyVisionMode: ColorPipeline.DolbyVisionMode = .auto,
        subtitleScale: Double = 1.0,
        subtitlePosition: Double = 100,
        subtitleFont: String = "PingFang SC",
        preserveSubtitleStyle: Bool = true,
        subtitleStylePreset: SubtitleStylePreset = .cinema,
        subtitleHDRComfort: Bool = true,
        subtitleUseMargins: Bool = false,
        bitmapSubtitleSoften: Bool = true,
        bitmapSubtitleGrayscale: Bool = false,
        bilingualSubtitleLayout: BilingualSubtitleLayout = .bottomStacked,
        autoBilingualSubtitles: Bool = false,
        appearanceMode: AppearanceMode = .dark,
        useVibrancy: Bool = true,
        backgroundCacheEnabled: Bool = true,
        onlineSubtitleSearchEnabled: Bool = false,
        tmdbAutoEnrichmentEnabled: Bool = false,
        externalRatingsEnabled: Bool = false,
        autoDownloadSubtitlesEnabled: Bool = false,
        builtinPublicSubtitleEnabled: Bool = false,
        subtitleProviderOrder: [SubtitleProviderKind] = SubtitleProviderKind.defaultPriorityOrder,
        aiTranslationSettings: AITranslationSettings = AITranslationSettings()
    ) {
        self.version = version
        self.policy = policy
        self.pauseOnAudioOutputChange = pauseOnAudioOutputChange
        self.autoPlayNextEpisode = autoPlayNextEpisode
        self.autoSkipIntro = autoSkipIntro
        self.skipOutroToNext = skipOutroToNext
        self.playbackBufferMB = PlaybackSession.normalizeBufferMB(playbackBufferMB)
        self.skipIntroEnabled = skipIntroEnabled
        self.hdrPassthrough = hdrPassthrough
        self.dolbyVisionMode = dolbyVisionMode
        self.subtitleScale = min(max(subtitleScale, 0.6), 1.8)
        self.subtitlePosition = SubtitleRenderConfig.clampPosition(subtitlePosition)
        self.subtitleFont = Self.supportedSubtitleFonts.contains(subtitleFont) ? subtitleFont : "PingFang SC"
        self.preserveSubtitleStyle = preserveSubtitleStyle
        self.subtitleStylePreset = subtitleStylePreset
        self.subtitleHDRComfort = subtitleHDRComfort
        self.subtitleUseMargins = subtitleUseMargins
        self.bitmapSubtitleSoften = bitmapSubtitleSoften
        self.bitmapSubtitleGrayscale = bitmapSubtitleGrayscale
        self.bilingualSubtitleLayout = bilingualSubtitleLayout
        self.autoBilingualSubtitles = autoBilingualSubtitles
        self.appearanceMode = appearanceMode
        self.useVibrancy = useVibrancy
        self.backgroundCacheEnabled = backgroundCacheEnabled
        self.onlineSubtitleSearchEnabled = onlineSubtitleSearchEnabled
        self.tmdbAutoEnrichmentEnabled = tmdbAutoEnrichmentEnabled
        self.externalRatingsEnabled = externalRatingsEnabled
        self.autoDownloadSubtitlesEnabled = autoDownloadSubtitlesEnabled
        self.builtinPublicSubtitleEnabled = builtinPublicSubtitleEnabled
        self.subtitleProviderOrder = SubtitleAggregator.normalizedPriorityOrder(subtitleProviderOrder)
        self.aiTranslationSettings = aiTranslationSettings
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        policy = try container.decode(PlaybackPolicy.self, forKey: .policy)
        pauseOnAudioOutputChange = try container.decodeIfPresent(Bool.self, forKey: .pauseOnAudioOutputChange) ?? true
        autoSkipIntro = try container.decodeIfPresent(Bool.self, forKey: .autoSkipIntro) ?? false
        skipOutroToNext = try container.decodeIfPresent(Bool.self, forKey: .skipOutroToNext) ?? false
        autoPlayNextEpisode = try container.decodeIfPresent(Bool.self, forKey: .autoPlayNextEpisode) ?? true
        let decodedBuffer = try container.decodeIfPresent(Int.self, forKey: .playbackBufferMB) ?? 512
        playbackBufferMB = PlaybackSession.normalizeBufferMB(decodedBuffer)
        skipIntroEnabled = try container.decodeIfPresent(Bool.self, forKey: .skipIntroEnabled) ?? true
        hdrPassthrough = try container.decodeIfPresent(Bool.self, forKey: .hdrPassthrough) ?? true
        dolbyVisionMode = try container.decodeIfPresent(ColorPipeline.DolbyVisionMode.self, forKey: .dolbyVisionMode) ?? .auto
        let decodedScale = try container.decodeIfPresent(Double.self, forKey: .subtitleScale) ?? 1.0
        subtitleScale = decodedScale.isFinite ? min(max(decodedScale, 0.6), 1.8) : 1.0
        let decodedPosition = try container.decodeIfPresent(Double.self, forKey: .subtitlePosition) ?? SubtitleRenderConfig.defaultPosition
        subtitlePosition = SubtitleRenderConfig.clampPosition(decodedPosition)
        let decodedFont = try container.decodeIfPresent(String.self, forKey: .subtitleFont) ?? "PingFang SC"
        subtitleFont = Self.supportedSubtitleFonts.contains(decodedFont) ? decodedFont : "PingFang SC"
        preserveSubtitleStyle = try container.decodeIfPresent(Bool.self, forKey: .preserveSubtitleStyle) ?? true
        subtitleStylePreset = try container.decodeIfPresent(SubtitleStylePreset.self, forKey: .subtitleStylePreset) ?? .cinema
        subtitleHDRComfort = try container.decodeIfPresent(Bool.self, forKey: .subtitleHDRComfort) ?? true
        subtitleUseMargins = try container.decodeIfPresent(Bool.self, forKey: .subtitleUseMargins) ?? false
        bitmapSubtitleSoften = try container.decodeIfPresent(Bool.self, forKey: .bitmapSubtitleSoften) ?? true
        bitmapSubtitleGrayscale = try container.decodeIfPresent(Bool.self, forKey: .bitmapSubtitleGrayscale) ?? false
        bilingualSubtitleLayout = try container.decodeIfPresent(BilingualSubtitleLayout.self, forKey: .bilingualSubtitleLayout) ?? .bottomStacked
        autoBilingualSubtitles = try container.decodeIfPresent(Bool.self, forKey: .autoBilingualSubtitles) ?? false
        appearanceMode = try container.decodeIfPresent(AppearanceMode.self, forKey: .appearanceMode) ?? .dark
        useVibrancy = try container.decodeIfPresent(Bool.self, forKey: .useVibrancy) ?? true
        backgroundCacheEnabled = try container.decodeIfPresent(Bool.self, forKey: .backgroundCacheEnabled) ?? true
        onlineSubtitleSearchEnabled = try container.decodeIfPresent(Bool.self, forKey: .onlineSubtitleSearchEnabled) ?? false
        tmdbAutoEnrichmentEnabled = try container.decodeIfPresent(Bool.self, forKey: .tmdbAutoEnrichmentEnabled) ?? false
        externalRatingsEnabled = try container.decodeIfPresent(Bool.self, forKey: .externalRatingsEnabled) ?? false
        autoDownloadSubtitlesEnabled = try container.decodeIfPresent(Bool.self, forKey: .autoDownloadSubtitlesEnabled) ?? false
        builtinPublicSubtitleEnabled = try container.decodeIfPresent(Bool.self, forKey: .builtinPublicSubtitleEnabled) ?? false
        let decodedOrder = (try container.decodeIfPresent([String].self, forKey: .subtitleProviderOrder) ?? [])
            .compactMap(Self.decodeProviderToken)
        subtitleProviderOrder = SubtitleAggregator.normalizedPriorityOrder(
            decodedOrder.isEmpty ? SubtitleProviderKind.defaultPriorityOrder : decodedOrder
        )
        aiTranslationSettings = try container.decodeIfPresent(AITranslationSettings.self, forKey: .aiTranslationSettings) ?? AITranslationSettings()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(policy, forKey: .policy)
        try container.encode(pauseOnAudioOutputChange, forKey: .pauseOnAudioOutputChange)
        try container.encode(autoSkipIntro, forKey: .autoSkipIntro)
        try container.encode(skipOutroToNext, forKey: .skipOutroToNext)
        try container.encode(autoPlayNextEpisode, forKey: .autoPlayNextEpisode)
        try container.encode(playbackBufferMB, forKey: .playbackBufferMB)
        try container.encode(skipIntroEnabled, forKey: .skipIntroEnabled)
        try container.encode(hdrPassthrough, forKey: .hdrPassthrough)
        try container.encode(dolbyVisionMode, forKey: .dolbyVisionMode)
        try container.encode(subtitleScale, forKey: .subtitleScale)
        try container.encode(subtitlePosition, forKey: .subtitlePosition)
        try container.encode(subtitleFont, forKey: .subtitleFont)
        try container.encode(preserveSubtitleStyle, forKey: .preserveSubtitleStyle)
        try container.encode(subtitleStylePreset, forKey: .subtitleStylePreset)
        try container.encode(subtitleHDRComfort, forKey: .subtitleHDRComfort)
        try container.encode(subtitleUseMargins, forKey: .subtitleUseMargins)
        try container.encode(bitmapSubtitleSoften, forKey: .bitmapSubtitleSoften)
        try container.encode(bitmapSubtitleGrayscale, forKey: .bitmapSubtitleGrayscale)
        try container.encode(bilingualSubtitleLayout, forKey: .bilingualSubtitleLayout)
        try container.encode(autoBilingualSubtitles, forKey: .autoBilingualSubtitles)
        try container.encode(appearanceMode, forKey: .appearanceMode)
        try container.encode(useVibrancy, forKey: .useVibrancy)
        try container.encode(backgroundCacheEnabled, forKey: .backgroundCacheEnabled)
        try container.encode(onlineSubtitleSearchEnabled, forKey: .onlineSubtitleSearchEnabled)
        try container.encode(tmdbAutoEnrichmentEnabled, forKey: .tmdbAutoEnrichmentEnabled)
        try container.encode(externalRatingsEnabled, forKey: .externalRatingsEnabled)
        try container.encode(autoDownloadSubtitlesEnabled, forKey: .autoDownloadSubtitlesEnabled)
        try container.encode(builtinPublicSubtitleEnabled, forKey: .builtinPublicSubtitleEnabled)
        try container.encode(subtitleProviderOrder.map(Self.encodeProviderToken), forKey: .subtitleProviderOrder)
        try container.encode(aiTranslationSettings, forKey: .aiTranslationSettings)
    }

    private static func encodeProviderToken(_ kind: SubtitleProviderKind) -> String {
        switch kind {
        case .assrt: "assrt"
        case .openSubtitles: "os"
        case .builtinPublic: "public"
        }
    }

    private static func decodeProviderToken(_ raw: String) -> SubtitleProviderKind? {
        switch raw.lowercased() {
        case "assrt": .assrt
        case "os", "opensubtitles": .openSubtitles
        case "public", "builtinpublic": .builtinPublic
        default: nil
        }
    }

    static func decode(from data: Data) throws -> VesperConfiguration {
        let config = try JSONDecoder().decode(VesperConfiguration.self, from: data)
        guard config.version == currentVersion else {
            throw NSError(domain: "VesperConfiguration", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "此配置版本不受支持。"])
        }
        return config
    }
}

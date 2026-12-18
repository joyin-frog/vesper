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
        autoDownloadSubtitlesEnabled: Bool = false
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

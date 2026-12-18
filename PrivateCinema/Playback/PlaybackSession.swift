import Foundation
import Observation
import SwiftUI

#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

@MainActor
@Observable
final class PlaybackSession {
    var isPresented = false
    var controls = PlaybackControls()
    var controlNotice: PlaybackControls.Notice?
    var autoSkipIntro: Bool { didSet { defaults.set(autoSkipIntro, forKey: "autoSkipIntro") } }
    var skipOutroToNext: Bool { didSet { defaults.set(skipOutroToNext, forKey: "skipOutroToNext") } }
    let subtitleCache: SubtitleCache
    let extractedSubtitleCache: ExtractedSubtitleCache
    @ObservationIgnored var cachedSubtitleTask: Task<Void, Never>?
    @ObservationIgnored var subtitleAutoAlignTask: Task<Void, Never>?
    @ObservationIgnored var smartSubtitleTask: Task<Void, Never>?
    @ObservationIgnored var smartSubtitleGeneration = UUID()
    @ObservationIgnored var aiTranslationTask: Task<Void, Never>?
    @ObservationIgnored var aiTranslationGeneration = UUID()
    @ObservationIgnored let aiTranslationEngine = SubtitleTranslationEngine()
    var aiTranslationState: AITranslationState = .idle
    @ObservationIgnored var referenceSubtitleSpansCache: [String: [SubtitleTimeSpan]] = [:]
    @ObservationIgnored var manualSubtitleSelection = false
    @ObservationIgnored var localSubtitleFiles: Set<URL> = []
    var screenshotInFlight = false
    var title: String?
    var item: JellyfinItem?
    var position: Double = 0
    var duration: Double = 0
    var bufferedProgress: Double = 0
    var paused = true
    var loading = false
    var videoReady = false
    var ended = false
    var failure: String?
    var syncPending = false
    var method: String?
    var decoder: String?
    var video: String?
    enum SubtitleSizeCapability: Equatable {
        case none
        case adjustable
        case bitmap(String)
    }

    var diagnostics = PlaybackDiagnostics()
    let trickplay = TrickplayLoader()
    var previous: JellyfinItem?
    var next: JellyfinItem?
    var seriesSeasons: [JellyfinItem] = []
    var selectedEpisodeSeasonID: String?
    var seasonEpisodes: [JellyfinItem] = []
    var loadingSeasonEpisodes = false
    var audioTracks: [Track] = []
    var subtitles: [Track] = []
    var subtitleSizeCapability: SubtitleSizeCapability = .none
    var chapters: [PlaybackLogic.Chapter] = []
    var activeSkipSegment: PlaybackLogic.SkipSegment?
    var volumeLevel: Double
    var muted: Bool
    var pauseOnAudioOutputChange: Bool {
        didSet { defaults.set(pauseOnAudioOutputChange, forKey: "pauseOnAudioOutputChange") }
    }
    var autoPlayNextEpisode: Bool {
        didSet {
            defaults.set(autoPlayNextEpisode, forKey: "autoPlayNextEpisode")
            if !autoPlayNextEpisode {
                cancelNextEpisodeCountdown()
            }
        }
    }
    var skipIntroEnabled: Bool {
        didSet {
            defaults.set(skipIntroEnabled, forKey: "skipIntroEnabled")
            if !skipIntroEnabled {
                activeSkipSegment = nil
            }
        }
    }
    var playbackBufferMB: Int {
        didSet {
            let normalized = Self.normalizeBufferMB(playbackBufferMB)
            if playbackBufferMB != normalized {
                playbackBufferMB = normalized
                return
            }
            defaults.set(normalized, forKey: "playbackBufferMB")
            applyBufferSettings()
        }
    }
    var hdrPassthrough: Bool {
        didSet {
            defaults.set(hdrPassthrough, forKey: "hdrPassthrough")
            surface.setHDRPassthroughPreference(hdrPassthrough)
        }
    }
    var dolbyVisionMode: ColorPipeline.DolbyVisionMode {
        didSet {
            defaults.set(dolbyVisionMode.rawValue, forKey: "dolbyVisionMode")
            surface.setDolbyVisionMode(dolbyVisionMode)
        }
    }
    var subtitleScale: Double {
        didSet {
            defaults.set(subtitleScale, forKey: "subtitleScale")
            applySubtitleScaleSettings()
        }
    }
    var subtitlePosition: Double {
        didSet {
            let clamped = SubtitleRenderConfig.clampPosition(subtitlePosition)
            if subtitlePosition != clamped {
                subtitlePosition = clamped
                return
            }
            defaults.set(clamped, forKey: "subtitlePosition")
            applySubtitlePosition()
        }
    }
    var subtitleFont: String {
        didSet {
            defaults.set(subtitleFont, forKey: "subtitleFont")
            applySubtitleScaleSettings()
            refreshMergedBilingualASSIfNeeded()
        }
    }
    var preserveSubtitleStyle: Bool {
        didSet {
            defaults.set(preserveSubtitleStyle, forKey: "preserveSubtitleStyle")
            applySubtitleScaleSettings()
        }
    }
    var subtitleStylePreset: SubtitleStylePreset {
        didSet {
            defaults.set(subtitleStylePreset.rawValue, forKey: "subtitleStylePreset")
            applySubtitleScaleSettings()
            refreshMergedBilingualASSIfNeeded()
        }
    }
    var subtitleHDRComfort: Bool {
        didSet {
            defaults.set(subtitleHDRComfort, forKey: "subtitleHDRComfort")
            applySubtitleScaleSettings()
        }
    }
    var subtitleUseMargins: Bool {
        didSet {
            defaults.set(subtitleUseMargins, forKey: "subtitleUseMargins")
            applySubtitleScaleSettings()
            refreshMergedBilingualASSIfNeeded()
        }
    }
    var bitmapSubtitleSoften: Bool {
        didSet {
            defaults.set(bitmapSubtitleSoften, forKey: "bitmapSubtitleSoften")
            applySubtitleScaleSettings()
        }
    }
    var bitmapSubtitleGrayscale: Bool {
        didSet {
            defaults.set(bitmapSubtitleGrayscale, forKey: "bitmapSubtitleGrayscale")
            applySubtitleScaleSettings()
        }
    }
    var bilingualSubtitleLayout: BilingualSubtitleLayout {
        didSet {
            defaults.set(bilingualSubtitleLayout.rawValue, forKey: "bilingualSubtitleLayout")
            applySubtitleScaleSettings()
            syncBilingualPipeline()
        }
    }
    var autoBilingualSubtitles: Bool {
        didSet {
            defaults.set(autoBilingualSubtitles, forKey: "autoBilingualSubtitles")
            if current != nil {
                handleSmartBilingualPreferenceChanged()
            }
        }
    }

    enum SmartSubtitleStatus: Equatable {
        case idle
        case smartBilingual
        case nativeBilingual
        case effectsPreserved
        case pgsFallback
        case aiTranslated
        case manualOverride

        var badgeTitle: String? {
            switch self {
            case .idle: nil
            case .smartBilingual: "智能双语"
            case .nativeBilingual: "原轨双语"
            case .effectsPreserved: "特效原排"
            case .pgsFallback: "原盘 PGS"
            case .aiTranslated: "AI 双语"
            case .manualOverride: nil
            }
        }
    }

    var primarySubtitleID: String?
    var secondarySubtitleID: String?
    var smartSubtitleStatus: SmartSubtitleStatus = .idle
    var isBilingualActive: Bool {
        primarySubtitleID != nil && secondarySubtitleID != nil
    }
    var secondarySubtitleTitle: String? {
        subtitles.first(where: \.secondarySelected)?.title
    }

    static let subtitleFonts = [
        ("苹方简体", "PingFang SC"),
        ("苹方繁体", "PingFang TC"),
        ("冬青黑体", "Hiragino Sans GB"),
        ("黑体", "Heiti SC"),
        ("宋体", "Songti SC"),
        ("楷体", "Kaiti SC")
    ]

    var subtitleRenderParameters: SubtitleRenderConfig.Parameters {
        let marginBehavior = surface.effectiveMarginBehavior
        let nativeDualMode: (isSubordinateText: Bool, secondaryBelowPrimary: Bool) = {
            guard activeMergedBilingualPath == nil,
                  let primaryID = primarySubtitleID,
                  let secondaryID = secondarySubtitleID else { return (false, false) }
            let primaryIsBitmap = subtitles.first(where: { $0.id == primaryID })?.isBitmap
                ?? TrackSelector.isBitmapCodec(lastSubtitleCandidates.first(where: { $0.id == primaryID })?.codec)
            let secondaryIsBitmap = subtitles.first(where: { $0.id == secondaryID })?.isBitmap
                ?? TrackSelector.isBitmapCodec(lastSubtitleCandidates.first(where: { $0.id == secondaryID })?.codec)
            let subordinate = primaryIsBitmap && !secondaryIsBitmap
            // Keep Primary above Secondary in every native dual combination:
            // when secondary is PGS, mpv forces PGS into `sid` (bottom) and text primary into `secondary-sid` (top).
            let below = !(secondaryIsBitmap && !primaryIsBitmap)
            return (subordinate, below)
        }()
        return SubtitleRenderConfig.Parameters(
            font: subtitleFont,
            scale: subtitleScale,
            position: subtitlePosition,
            preserveASSStyle: preserveSubtitleStyle,
            preset: subtitleStylePreset,
            hdrComfortWhite: subtitleHDRComfort,
            useMarginsInLetterbox: subtitleUseMargins,
            effectiveUseMargins: marginBehavior.useMargins,
            safeExtraMarginY: marginBehavior.extraMarginY,
            maxSafePosition: marginBehavior.maxSafePosition,
            bitmapSoften: bitmapSubtitleSoften,
            bitmapGrayscale: bitmapSubtitleGrayscale,
            bilingualLayout: bilingualSubtitleLayout,
            usingMergedBilingualASS: activeMergedBilingualPath != nil,
            nativeSecondaryIsSubordinateText: nativeDualMode.isSubordinateText,
            nativeSecondaryBelowPrimary: nativeDualMode.secondaryBelowPrimary
        )
    }

    func resetSubtitleAppearance() {
        subtitleScale = 1
        subtitlePosition = SubtitleRenderConfig.defaultPosition
        subtitleFont = "PingFang SC"
        preserveSubtitleStyle = true
        subtitleStylePreset = .cinema
        subtitleHDRComfort = true
        subtitleUseMargins = false
        bitmapSubtitleSoften = true
        bitmapSubtitleGrayscale = false
        bilingualSubtitleLayout = .bottomStacked
    }

    func prewarmEngineIfNeeded() {
        guard !didPrewarmEngine else { return }
        didPrewarmEngine = true
        surface.prewarmEngine()
    }
    var nextEpisodeCountdown: Int?
    var playbackSpeed = "1"
    var isSpeedBoosting = false
    var sessionFinishedToken = UUID()

    nonisolated static let bufferPresetsMB = [128, 512, 1024]

    nonisolated static func normalizeBufferMB(_ value: Int) -> Int {
        if bufferPresetsMB.contains(value) { return value }
        return bufferPresetsMB.min(by: { abs($0 - value) < abs($1 - value) }) ?? 512
    }

    struct Track: Identifiable, Equatable {
        let id: String
        let title: String
        let selected: Bool
        var secondarySelected: Bool = false
        var isBitmap: Bool = false
    }

    struct CompatibleRetry {
        let item: JellyfinItem
        let sourceID: String
        let restart: Bool
        let server: ServerSession
    }

    var compatibleRetry: CompatibleRetry?
    var subtitleNotice: String?

    var hasBurnedInSubtitles: Bool {
        guard let current, current.method == "Transcode" else { return false }
        return MediaSource.hasBurnedInSubtitles(in: current.url)
    }

    func dismissCompatibleRetry() { compatibleRetry = nil }

    func playCompatibleOnce(_ retry: CompatibleRetry, store: VesperStore) async {
        guard retry.server == store.session else { return }
        _ = await open(retry.item, store: store, sourceID: retry.sourceID, restart: retry.restart,
                       policyOverride: .compatible)
    }

    struct Request {
        let title: String
        let url: URL
        let item: JellyfinItem?
        let client: JellyfinClient?
        let source: MediaSource?
        let session: String?
        let method: String?
        let serverID: String?
        var route: HTTPSRoute? = nil
        let start: Double
    }

    typealias Checkpoint = PlaybackLogic.LocalCheckpoint

    struct Pending: Codable {
        let account: String
        let savedAt: Date
        let report: PlaybackReport
    }

    let surface = MPVMetalSurface(frame: .zero)
    let sleepPreventer = SleepPreventer()
    let audioMonitor = AudioOutputMonitor()
    let systemMedia = SystemMediaController()
    #if os(iOS)
    let iosAudioSession = IOSAudioSessionController()
    @ObservationIgnored var wasPlayingBeforeInterruption = false
    @ObservationIgnored nonisolated(unsafe) var appLifecycleObservers: [NSObjectProtocol] = []
    #endif
    var current: Request?
    @ObservationIgnored var reportedStart = false
    @ObservationIgnored var appliedAutoTrackSelection = false
    @ObservationIgnored var lastLoadedState = false
    @ObservationIgnored var snapshotInFlight = false
    @ObservationIgnored var pendingSeekTarget: (seconds: Double, deadline: Date)?
    @ObservationIgnored var seekRevision: UInt64 = 0
    @ObservationIgnored var pendingSkipTask: Task<Void, Never>?
    @ObservationIgnored var lastScrubPreviewTime: ContinuousClock.Instant?
    @ObservationIgnored var didPrewarmEngine = false
    #if os(macOS)
    @ObservationIgnored nonisolated(unsafe) var sleepObservers: [NSObjectProtocol] = []
    #endif
    @ObservationIgnored var lastReport = Date.distantPast
    @ObservationIgnored var lastCheckpoint = Date.distantPast
    @ObservationIgnored var currentID = UUID()
    @ObservationIgnored var prepareID = UUID()
    @ObservationIgnored var lastAppliedTracks: [MPVMetalSurface.TrackSnapshot]?
    @ObservationIgnored var activeSubtitleDescription = "已关闭"
    @ObservationIgnored var hasActiveTextSubtitle: Bool?
    @ObservationIgnored var loadedExternalSubtitles: [Int: String] = [:] {
        didSet { lastAppliedTracks = nil }
    }
    @ObservationIgnored var subtitleLoadTask: Task<Void, Never>?
    @ObservationIgnored var subtitleSelectionID = UUID()
    @ObservationIgnored var secondarySubtitleLoadTask: Task<Void, Never>?
    @ObservationIgnored var secondarySubtitleSelectionID = UUID()
    @ObservationIgnored var bilingualMergeTask: Task<Void, Never>?
    @ObservationIgnored var bilingualMergeGeneration = UUID()
    @ObservationIgnored var activeMergedBilingualPath: String?
    @ObservationIgnored var temporaryMergedBilingualFiles: Set<URL> = []
    @ObservationIgnored var bilingualCueCache: [String: [BilingualSubtitleMerger.Cue]] = [:]
    @ObservationIgnored var rawMPVTracks: [MPVMetalSurface.TrackSnapshot] = []
    @ObservationIgnored var mediaSegments: [MediaSegment] = []
    @ObservationIgnored var dismissedSkipSegments: Set<String> = []
    @ObservationIgnored var subtitleOSDRaised = false
    @ObservationIgnored var loadedChapters = false
    @ObservationIgnored var lastAudioCandidates: [TrackSelector.AudioCandidate] = []
    @ObservationIgnored var lastSubtitleCandidates: [TrackSelector.SubtitleCandidate] = []
    @ObservationIgnored var reportQueue: Task<Void, Never>?
    @ObservationIgnored var retryTask: Task<Void, Never>?
    @ObservationIgnored var pollingTask: Task<Void, Never>?
    @ObservationIgnored var countdownTask: Task<Void, Never>?
    @ObservationIgnored var countdownState = PlaybackLogic.NextEpisodeCountdown()
    @ObservationIgnored var speedBoost = PlaybackLogic.SpeedBoostState()
    @ObservationIgnored weak var activeStore: VesperStore?
    let defaults: UserDefaults

    init(
        defaults: UserDefaults = .standard,
        subtitleCache: SubtitleCache = .shared,
        extractedSubtitleCache: ExtractedSubtitleCache = .shared
    ) {
        self.subtitleCache = subtitleCache
        self.extractedSubtitleCache = extractedSubtitleCache
        self.defaults = defaults
        self.autoSkipIntro = defaults.bool(forKey: "autoSkipIntro")
        self.skipOutroToNext = defaults.bool(forKey: "skipOutroToNext")
        let savedVolume = defaults.object(forKey: "playerVolume") as? Double
        self.volumeLevel = savedVolume.map { min(max($0, 0), 100) } ?? 100
        self.muted = defaults.bool(forKey: "playerMuted")
        if defaults.object(forKey: "pauseOnAudioOutputChange") == nil {
            self.pauseOnAudioOutputChange = true
        } else {
            self.pauseOnAudioOutputChange = defaults.bool(forKey: "pauseOnAudioOutputChange")
        }
        if defaults.object(forKey: "autoPlayNextEpisode") == nil {
            self.autoPlayNextEpisode = true
        } else {
            self.autoPlayNextEpisode = defaults.bool(forKey: "autoPlayNextEpisode")
        }
        if defaults.object(forKey: "skipIntroEnabled") == nil {
            self.skipIntroEnabled = true
        } else {
            self.skipIntroEnabled = defaults.bool(forKey: "skipIntroEnabled")
        }
        let savedBuffer = defaults.object(forKey: "playbackBufferMB") as? Int
        self.playbackBufferMB = Self.normalizeBufferMB(savedBuffer ?? 512)
        if defaults.object(forKey: "hdrPassthrough") == nil {
            self.hdrPassthrough = true
        } else {
            self.hdrPassthrough = defaults.bool(forKey: "hdrPassthrough")
        }
        let savedDVMode = defaults.string(forKey: "dolbyVisionMode")
            .flatMap(ColorPipeline.DolbyVisionMode.init(rawValue:))
        self.dolbyVisionMode = savedDVMode ?? .auto
        let savedSubScale = defaults.object(forKey: "subtitleScale") as? Double
        self.subtitleScale = savedSubScale.map { min(max($0, 0.6), 1.8) } ?? 1.0
        let savedPosition = defaults.object(forKey: "subtitlePosition") as? Double ?? SubtitleRenderConfig.defaultPosition
        self.subtitlePosition = SubtitleRenderConfig.clampPosition(savedPosition)
        let savedFont = defaults.string(forKey: "subtitleFont") ?? "PingFang SC"
        self.subtitleFont = Self.subtitleFonts.contains { $0.1 == savedFont } ? savedFont : "PingFang SC"
        self.preserveSubtitleStyle = defaults.object(forKey: "preserveSubtitleStyle") as? Bool ?? true
        let savedPreset = defaults.string(forKey: "subtitleStylePreset")
            .flatMap(SubtitleStylePreset.fromPersistedValue)
        self.subtitleStylePreset = savedPreset ?? .cinema
        self.subtitleHDRComfort = defaults.object(forKey: "subtitleHDRComfort") as? Bool ?? true
        self.subtitleUseMargins = defaults.object(forKey: "subtitleUseMargins") as? Bool ?? false
        self.bitmapSubtitleSoften = true
        self.bitmapSubtitleGrayscale = false
        self.bilingualSubtitleLayout = .bottomStacked
        self.autoBilingualSubtitles = defaults.object(forKey: "autoBilingualSubtitles") as? Bool ?? false
        surface.setVideoReadyHandler { [weak self] in
            guard let self, self.current != nil, !self.videoReady else { return }
            self.videoReady = true
            self.surface.syncMetalLayerGeometry()
            self.surface.setVideoLayerVisible(true)
            self.poll()
        }
        surface.setMarginBehaviorHandler { [weak self] _ in
            self?.refreshMergedBilingualASSIfNeeded()
        }
        surface.configureInitialPreferences(
            hdrPassthrough: self.hdrPassthrough,
            dolbyVisionMode: self.dolbyVisionMode,
            bufferMB: self.playbackBufferMB,
            volume: self.volumeLevel,
            muted: self.muted,
            subtitleParams: self.subtitleRenderParameters
        )
        audioMonitor.start { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleAudioOutputChanged()
            }
        }
        systemMedia.configure(handlers: SystemMediaController.Handlers(
            onPlay: { [weak self] in self?.setPaused(false) },
            onPause: { [weak self] in self?.setPaused(true) },
            onTogglePlayPause: { [weak self] in self?.toggle() },
            onStop: { [weak self] in self?.close() },
            onSkipForward: { [weak self] interval in self?.skip(interval) },
            onSkipBackward: { [weak self] interval in self?.skip(-interval) },
            onSeek: { [weak self] seconds in self?.seek(seconds) },
            onNextTrack: { [weak self] in
                guard let self, let store = self.activeStore else { return }
                self.playNext(store: store)
            },
            onPreviousTrack: { [weak self] in
                guard let self, let store = self.activeStore else { return }
                self.playPrevious(store: store)
            },
            onChangeRate: { [weak self] rate in
                guard let self, rate.isFinite, rate > 0 else { return }
                let formatted = rate.truncatingRemainder(dividingBy: 1) == 0
                    ? String(Int(rate))
                    : String(format: "%.2g", rate)
                self.speed(formatted)
            }
        ))
        #if os(macOS)
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        let sleepNames: [Notification.Name] = [
            NSWorkspace.willSleepNotification,
            NSWorkspace.screensDidSleepNotification
        ]
        sleepObservers = sleepNames.map { name in
            workspaceCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleSystemSleep()
                }
            }
        }
        #elseif os(iOS)
        iosAudioSession.configure(handlers: IOSAudioSessionController.Handlers(
            onInterruptionBegan: { [weak self] in
                guard let self, self.current != nil, !self.ended, self.failure == nil else { return }
                let wasPlaying = !self.paused
                self.wasPlayingBeforeInterruption = wasPlaying
                if wasPlaying {
                    self.setPaused(true)
                }
                self.checkpoint()
            },
            onInterruptionEnded: { [weak self] shouldResume in
                guard let self else { return }
                let resume = shouldResume && self.wasPlayingBeforeInterruption
                self.wasPlayingBeforeInterruption = false
                guard resume, self.current != nil, self.paused, !self.ended, self.failure == nil else { return }
                self.iosAudioSession.activateIfNeeded()
                self.setPaused(false)
            },
            onRouteOldDeviceUnavailable: { [weak self] in
                self?.handleAudioOutputChanged()
            }
        ))
        let center = NotificationCenter.default
        let resignObserver = center.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkpoint()
            }
        }
        let backgroundObserver = center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.checkpoint()
                if self.current != nil, !self.paused, !self.ended, self.failure == nil {
                    self.setPaused(true)
                }
                self.iosAudioSession.setIdleTimerDisabled(false)
            }
        }
        appLifecycleObservers = [resignObserver, backgroundObserver]
        #endif
    }

    deinit {
        #if os(macOS)
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for observer in sleepObservers {
            workspaceCenter.removeObserver(observer)
        }
        #elseif os(iOS)
        for observer in appLifecycleObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        #endif
    }

    var progress: Double { duration > 0 ? min(max(position / duration, 0), 1) : 0 }

}

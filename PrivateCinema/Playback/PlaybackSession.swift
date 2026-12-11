import AppKit
import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class PlaybackSession {
    var isPresented = false
    private(set) var title: String?
    private(set) var item: JellyfinItem?
    private(set) var position: Double = 0
    private(set) var duration: Double = 0
    private(set) var bufferedProgress: Double = 0
    private(set) var paused = true
    private(set) var loading = false
    private(set) var videoReady = false
    private(set) var ended = false
    private(set) var failure: String?
    private(set) var syncPending = false
    private(set) var method: String?
    private(set) var decoder: String?
    private(set) var video: String?
    enum SubtitleSizeCapability: Equatable {
        case none
        case adjustable
        case bitmap(String)
    }

    private(set) var diagnostics = PlaybackDiagnostics()
    private(set) var previous: JellyfinItem?
    private(set) var next: JellyfinItem?
    private(set) var seriesSeasons: [JellyfinItem] = []
    private(set) var selectedEpisodeSeasonID: String?
    private(set) var seasonEpisodes: [JellyfinItem] = []
    private(set) var loadingSeasonEpisodes = false
    private(set) var audioTracks: [Track] = []
    private(set) var subtitles: [Track] = []
    private(set) var subtitleSizeCapability: SubtitleSizeCapability = .none
    private(set) var chapters: [PlaybackLogic.Chapter] = []
    private(set) var activeSkipSegment: PlaybackLogic.SkipSegment?
    private(set) var volumeLevel: Double
    private(set) var muted: Bool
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
    var subtitleScale: Double {
        didSet {
            defaults.set(subtitleScale, forKey: "subtitleScale")
            applySubtitleScaleSettings()
        }
    }
    var subtitlePosition: Double {
        didSet {
            defaults.set(subtitlePosition, forKey: "subtitlePosition")
            applySubtitlePosition()
        }
    }
    var subtitleFont: String {
        didSet {
            defaults.set(subtitleFont, forKey: "subtitleFont")
            applySubtitleScaleSettings()
        }
    }
    var preserveSubtitleStyle: Bool {
        didSet {
            defaults.set(preserveSubtitleStyle, forKey: "preserveSubtitleStyle")
            applySubtitleScaleSettings()
        }
    }

    static let subtitleFonts = [
        ("苹方简体", "PingFang SC"), ("苹方繁体", "PingFang TC"),
        ("宋体", "Songti SC"), ("黑体", "Heiti SC")
    ]

    func resetSubtitleAppearance() {
        subtitleScale = 1
        subtitlePosition = 100
        subtitleFont = "PingFang SC"
        preserveSubtitleStyle = true
    }
    private(set) var nextEpisodeCountdown: Int?
    private(set) var playbackSpeed = "1"
    private(set) var isSpeedBoosting = false
    private(set) var sessionFinishedToken = UUID()

    nonisolated static let bufferPresetsMB = [128, 512, 1024]

    nonisolated static func normalizeBufferMB(_ value: Int) -> Int {
        if bufferPresetsMB.contains(value) { return value }
        return bufferPresetsMB.min(by: { abs($0 - value) < abs($1 - value) }) ?? 512
    }

    struct Track: Identifiable, Equatable {
        let id: String
        let title: String
        let selected: Bool
    }

    struct CompatibleRetry {
        let item: JellyfinItem
        let sourceID: String
        let restart: Bool
        let server: ServerSession
    }

    private(set) var compatibleRetry: CompatibleRetry?
    private(set) var subtitleNotice: String?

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

    private struct Request {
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

    private typealias Checkpoint = PlaybackLogic.LocalCheckpoint

    private struct Pending: Codable {
        let account: String
        let savedAt: Date
        let report: PlaybackReport
    }

    let surface = MPVMetalSurface(frame: .zero)
    private let sleepPreventer = SleepPreventer()
    private let audioMonitor = AudioOutputMonitor()
    private let systemMedia = SystemMediaController()
    private var current: Request?
    @ObservationIgnored private var reportedStart = false
    @ObservationIgnored private var appliedAutoTrackSelection = false
    @ObservationIgnored private var lastLoadedState = false
    @ObservationIgnored private var snapshotInFlight = false
    @ObservationIgnored private var pendingSeekTarget: (seconds: Double, deadline: Date)?
    @ObservationIgnored nonisolated(unsafe) private var sleepObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var lastReport = Date.distantPast
    @ObservationIgnored private var lastCheckpoint = Date.distantPast
    @ObservationIgnored private var currentID = UUID()
    @ObservationIgnored private var prepareID = UUID()
    @ObservationIgnored private var lastAppliedTracks: [MPVMetalSurface.TrackSnapshot]?
    @ObservationIgnored private var activeSubtitleDescription = "已关闭"
    @ObservationIgnored private var hasActiveTextSubtitle: Bool?
    @ObservationIgnored private var loadedExternalSubtitles: [Int: String] = [:] {
        didSet { lastAppliedTracks = nil }
    }
    @ObservationIgnored private var subtitleLoadTask: Task<Void, Never>?
    @ObservationIgnored private var subtitleSelectionID = UUID()
    @ObservationIgnored private var mediaSegments: [MediaSegment] = []
    @ObservationIgnored private var dismissedSkipSegments: Set<String> = []
    @ObservationIgnored private var subtitleOSDRaised = false
    @ObservationIgnored private var loadedChapters = false
    @ObservationIgnored private var lastAudioCandidates: [TrackSelector.AudioCandidate] = []
    @ObservationIgnored private var lastSubtitleCandidates: [TrackSelector.SubtitleCandidate] = []
    @ObservationIgnored private var reportQueue: Task<Void, Never>?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var pollingTask: Task<Void, Never>?
    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    @ObservationIgnored private var countdownState = PlaybackLogic.NextEpisodeCountdown()
    @ObservationIgnored private var speedBoost = PlaybackLogic.SpeedBoostState()
    @ObservationIgnored private weak var activeStore: VesperStore?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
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
        let savedSubScale = defaults.object(forKey: "subtitleScale") as? Double
        self.subtitleScale = savedSubScale.map { min(max($0, 0.6), 1.8) } ?? 1.0
        let savedPosition = defaults.object(forKey: "subtitlePosition") as? Double ?? 100
        self.subtitlePosition = savedPosition.isFinite ? min(max(savedPosition, 50), 100) : 100
        let savedFont = defaults.string(forKey: "subtitleFont") ?? "PingFang SC"
        self.subtitleFont = Self.subtitleFonts.contains { $0.1 == savedFont } ? savedFont : "PingFang SC"
        self.preserveSubtitleStyle = defaults.object(forKey: "preserveSubtitleStyle") as? Bool ?? true
        surface.configureInitialPreferences(
            hdrPassthrough: self.hdrPassthrough,
            bufferMB: self.playbackBufferMB,
            volume: self.volumeLevel,
            muted: self.muted,
            subtitleScale: self.subtitleScale
        )
        applySubtitleScaleSettings()
        applySubtitlePosition()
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
    }

    deinit {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for observer in sleepObservers {
            workspaceCenter.removeObserver(observer)
        }
    }

    var progress: Double { duration > 0 ? min(max(position / duration, 0), 1) : 0 }

    func openLocal(_ url: URL) {
        cancelNextEpisodeCountdown()
        activeStore = nil
        prepareID = UUID()
        let start = defaults.double(forKey: "local:" + url.standardizedFileURL.path)
        startPlayback(Request(title: url.deletingPathExtension().lastPathComponent, url: url, item: nil, client: nil,
                              source: nil, session: nil, method: nil, serverID: nil, start: start))
    }

    @discardableResult
    func open(_ item: JellyfinItem, store: VesperStore, sourceID: String? = nil, restart: Bool = false,
              policyOverride: PlaybackPolicy? = nil, presentPlayer: Bool = true) async -> Bool {
        cancelNextEpisodeCountdown()
        compatibleRetry = nil
        guard let client = store.client, let session = store.session else {
            store.alert = store.demo ? "预览片库只包含设计素材。可打开本地文件验证真实播放。" : "请先连接 Jellyfin。"
            return false
        }
        activeStore = store
        let attempt = UUID()
        prepareID = attempt
        let policy = policyOverride ?? store.policy
        do {
            let target: JellyfinItem
            if item.isSeries {
                guard let episode = try await client.nextUp(series: item.id).first else {
                    store.alert = "请在详情中选择一集播放。"
                    return false
                }
                target = episode
            } else {
                target = item
            }
            let playback = try await client.playbackInfo(item: target.id, policy: policy, source: sourceID)
            let candidates = (playback.mediaSources ?? []).filter { sourceID == nil || $0.id == sourceID }
            guard !candidates.isEmpty else { throw JellyfinError.noPlaybackSources(playback.errorCode) }
            var selected: (MediaSource, URL, String)?
            var selectionError: JellyfinError = .noSource
            for candidate in candidates {
                do {
                    let (url, method) = try client.streamURL(item: target.id, source: candidate,
                                                             session: playback.playSessionId, policy: policy)
                    selected = (candidate, url, method)
                    break
                } catch JellyfinError.unsafeStream {
                    selectionError = .unsafeStream
                } catch JellyfinError.noSource {
                    continue
                }
            }
            guard let (source, url, method) = selected else {
                if attempt == prepareID, store.session == session, policy != .compatible,
                   let disc = candidates.first(where: { $0.isOpticalDisc && !$0.id.isEmpty }) {
                    // Strict negotiation can suppress the transcode URL; obtain it only after consent.
                    compatibleRetry = CompatibleRetry(item: target, sourceID: disc.id, restart: restart, server: session)
                    store.alert = "这是蓝光或 DVD 片源，需要 Jellyfin 处理。仅本次兼容播放会使用服务端转码，并关闭字幕烧录。"
                    return false
                }
                throw selectionError
            }
            let route = await client.selectedHTTPSRoute
            guard attempt == prepareID, store.session == session else { return false }
            let key = checkpointKey(session.serverID, session.userID, target.id, source.id)
            let local = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Checkpoint.self, from: $0) }
            let remoteDate = target.userData?.lastPlayedDate.flatMap(PlaybackLogic.parseJellyfinDate)
            let start = PlaybackLogic.resolveStartPosition(
                itemID: target.id,
                sourceID: source.id,
                serverPosition: target.position,
                serverPlayed: target.userData?.played == true,
                serverLastPlayed: remoteDate,
                localCheckpoint: local,
                restart: restart
            )
            startPlayback(Request(title: target.type == "Episode" ? "\(target.title) · \(target.episodeLabel)" : target.name,
                                  url: url, item: target, client: client, source: source, session: playback.playSessionId,
                                  method: method, serverID: session.serverID, route: route, start: start),
                          presentPlayer: presentPlayer)
            store.unhideFromContinueWatching(target)
            let id = currentID
            Task { [weak self] in
                let segments = await client.mediaSegments(item: target.id)
                guard let self, self.currentID == id else { return }
                self.mediaSegments = segments
            }
            if let series = target.seriesId {
                Task { [weak self] in
                    async let seasonsTask = try? client.seasons(series: series)
                    var seasonEpisodes: [JellyfinItem] = []
                    if let season = target.seasonId {
                        seasonEpisodes = (try? await client.episodes(series: series, season: season)) ?? []
                    }
                    let seasons = (await seasonsTask) ?? []
                    let resolvedSeasonID = target.seasonId ?? seasons.first?.id
                    if seasonEpisodes.isEmpty, let resolvedSeasonID {
                        seasonEpisodes = (try? await client.episodes(series: series, season: resolvedSeasonID)) ?? []
                    }

                    var prevEpisode: JellyfinItem? = nil
                    var nextEpisode: JellyfinItem? = nil
                    if let index = seasonEpisodes.firstIndex(where: { $0.id == target.id }) {
                        if index > 0 {
                            prevEpisode = seasonEpisodes[index - 1]
                        }
                        if index + 1 < seasonEpisodes.count {
                            nextEpisode = seasonEpisodes[index + 1]
                        }
                    }
                    if nextEpisode == nil,
                       let following = try? await client.nextUp(series: series).first,
                       following.id != target.id {
                        nextEpisode = following
                    }
                    guard let self, self.currentID == id else { return }
                    self.seriesSeasons = seasons
                    self.selectedEpisodeSeasonID = resolvedSeasonID
                    self.seasonEpisodes = seasonEpisodes
                    self.previous = prevEpisode
                    self.next = nextEpisode
                    self.syncSystemMedia(force: true)
                }
            }
            return true
        } catch {
            guard attempt == prepareID else { return false }
            store.alert = error.localizedDescription
            return false
        }
    }

    private func startPlayback(_ request: Request, presentPlayer: Bool = true) {
        countdownTask?.cancel()
        countdownTask = nil
        countdownState.reset()
        nextEpisodeCountdown = nil
        pendingSeekTarget = nil
        finishCurrent()
        resetSubtitleDownloads()
        currentID = UUID()
        current = request
        title = request.title
        item = request.item
        position = request.start
        duration = request.item?.seconds ?? 0
        bufferedProgress = 0
        method = request.method
        failure = nil
        loading = true
        videoReady = false
        paused = false
        ended = false
        decoder = nil
        video = nil
        diagnostics = PlaybackDiagnostics(
            playMethod: request.method ?? "本地文件",
            verificationLevel: request.method == nil ? "本地文件" : "协商与请求已核验",
            renderBackend: surface.renderBackendDescription,
            syncPending: syncPending
        )
        previous = nil
        next = nil
        seriesSeasons = []
        selectedEpisodeSeasonID = nil
        seasonEpisodes = []
        loadingSeasonEpisodes = false
        audioTracks = []
        subtitles = []
        subtitleSizeCapability = .none
        chapters = []
        activeSkipSegment = nil
        mediaSegments = []
        dismissedSkipSegments = []
        loadedChapters = false
        lastLoadedState = false
        snapshotInFlight = false
        lastAudioCandidates = []
        lastSubtitleCandidates = []
        playbackSpeed = "1"
        isSpeedBoosting = false
        speedBoost.reset()
        reportedStart = false
        appliedAutoTrackSelection = false
        activeSubtitleDescription = "已关闭"
        hasActiveTextSubtitle = nil
        lastCheckpoint = .distantPast
        lastReport = .distantPast
        DiagnosticLog.log(.info, .playback, "Start playback title=\(request.title) method=\(request.method ?? "Local") start=\(String(format: "%.1f", request.start))s buffer=\(playbackBufferMB)MiB hdr=\(hdrPassthrough)")
        applyAudioOutputSettings()
        applyBufferSettings()
        applySubtitleScaleSettings()
        subtitleOSDRaised = false
        applySubtitlePosition()
        surface.dispatchCommand(["set", "speed", "1"])
        if presentPlayer {
            isPresented = true
        }
        surface.load(url: request.url, authorization: request.client?.authorization,
                     proxyURL: request.route?.proxyURL, position: request.start)
        updateSleepAssertion()
        syncSystemMedia(force: true)
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.poll()
                let intervalMs = (self?.videoReady == true) ? 300 : 100
                try? await Task.sleep(for: .milliseconds(intervalMs))
            }
        }
    }

    func toggle() {
        if ended || failure != nil { replay(); return }
        setPaused(!paused)
    }

    func setPaused(_ shouldPause: Bool) {
        if ended || failure != nil {
            if !shouldPause { replay() }
            return
        }
        guard current != nil else { return }
        if shouldPause && isSpeedBoosting {
            endSpeedBoost()
        }
        surface.dispatchCommand(["set", "pause", shouldPause ? "yes" : "no"])
        if paused != shouldPause {
            paused = shouldPause
        }
        updateSleepAssertion()
        syncSystemMedia(force: true)
    }
    func seek(_ seconds: Double) {
        surface.dispatchCommand(["seek", String(seconds), "absolute+exact"])
        if seconds.isFinite && seconds >= 0 {
            let clamped = duration > 0 ? min(seconds, duration) : seconds
            position = clamped
            pendingSeekTarget = (clamped, Date().addingTimeInterval(1.5))
            syncSystemMedia(force: true)
        }
    }
    func skip(_ seconds: Double) {
        surface.dispatchCommand(["seek", String(seconds), "relative+exact"])
        let estimated = max(0, position + seconds)
        let clamped = duration > 0 ? min(estimated, duration) : estimated
        position = clamped
        pendingSeekTarget = (clamped, Date().addingTimeInterval(1.5))
        syncSystemMedia(force: true)
    }
    func volume(_ volume: Double) {
        let clamped = min(max(volume, 0), 100)
        volumeLevel = clamped
        if muted && clamped > 0 {
            muted = false
            defaults.set(false, forKey: "playerMuted")
        }
        defaults.set(clamped, forKey: "playerVolume")
        applyAudioOutputSettings()
    }
    func adjustVolume(by delta: Double) { volume(volumeLevel + delta) }
    func toggleMute() {
        muted.toggle()
        if !muted && volumeLevel <= 0.1 {
            volumeLevel = 50
            defaults.set(volumeLevel, forKey: "playerVolume")
        }
        defaults.set(muted, forKey: "playerMuted")
        applyAudioOutputSettings()
    }
    func speed(_ value: String) {
        speedBoost.reset()
        isSpeedBoosting = false
        playbackSpeed = value
        surface.dispatchCommand(["set", "speed", value])
        syncSystemMedia(force: true)
    }

    func beginSpeedBoost() {
        guard current != nil, !ended, failure == nil, !paused else { return }
        guard let target = speedBoost.begin(currentSpeed: playbackSpeed) else { return }
        isSpeedBoosting = true
        playbackSpeed = target
        surface.dispatchCommand(["set", "speed", target])
        syncSystemMedia(force: true)
    }

    func endSpeedBoost() {
        guard let restored = speedBoost.end() else { return }
        isSpeedBoosting = false
        playbackSpeed = restored
        surface.dispatchCommand(["set", "speed", restored])
        syncSystemMedia(force: true)
    }
    func audio(_ id: String) {
        selectAudioTrack(id, rememberForSeries: true)
    }

    func subtitle(_ id: String) {
        selectSubtitleTrack(id, rememberForSeries: true)
    }

    func jumpToChapter(_ chapter: PlaybackLogic.Chapter) {
        seek(chapter.startTime)
    }

    var currentChapter: PlaybackLogic.Chapter? {
        PlaybackLogic.currentChapter(at: position, in: chapters)
    }

    func skipActiveSegment() {
        guard let segment = activeSkipSegment else { return }
        dismissedSkipSegments.insert(skipSegmentKey(segment))
        activeSkipSegment = nil
        seek(segment.end)
    }

    func dismissActiveSegment() {
        guard let segment = activeSkipSegment else { return }
        dismissedSkipSegments.insert(skipSegmentKey(segment))
        activeSkipSegment = nil
    }

    private func selectAudioTrack(_ id: String, rememberForSeries: Bool) {
        surface.dispatchCommand(["set", "aid", id])
        if rememberForSeries, let seriesID = current?.item?.seriesId,
           let matched = lastAudioCandidates.first(where: { $0.id == id }) {
            updateSeriesTrackPreference(for: seriesID) { pref in
                pref.audioLanguage = matched.language
                pref.audioTitle = matched.title
            }
        }
    }

    private func selectSubtitleTrack(_ id: String, rememberForSeries: Bool) {
        cancelSubtitleSelection()
        if id.hasPrefix("server-"), let request = current, let client = request.client, let item = request.item,
           let source = request.source, let index = Int(id.dropFirst(7)),
           let track = source.mediaStreams?.first(where: { $0.type == "Subtitle" && $0.index == index }) {
            let selection = subtitleSelectionID
            let candidate = lastSubtitleCandidates.first { $0.id == id }
            let display = candidate?.title ?? "字幕轨道 \(index)"
            let route = request.route
            subtitleNotice = "正在加载\(display)…"
            subtitleLoadTask = Task { [weak self] in
                do {
                    let cachedPath = self?.loadedExternalSubtitles[index]
                    let file: URL
                    if let cachedPath {
                        file = URL(fileURLWithPath: cachedPath)
                    } else {
                        file = try await client.downloadSubtitle(item: item.id, source: source.id, track: track, route: route)
                    }
                    guard let self, self.subtitleSelectionID == selection, !Task.isCancelled else {
                        if cachedPath == nil { try? FileManager.default.removeItem(at: file) }
                        return
                    }
                    self.loadedExternalSubtitles[index] = file.path
                    self.surface.selectExternalSubtitle(path: file.path, title: display, language: track.language) { [weak self] success in
                        Task { @MainActor in
                            guard let self, self.subtitleSelectionID == selection else { return }
                            if success {
                                self.subtitleNotice = nil
                                if rememberForSeries { self.rememberSubtitle(candidate, disabled: false) }
                            } else {
                                self.loadedExternalSubtitles.removeValue(forKey: index)
                                try? FileManager.default.removeItem(at: file)
                                self.subtitleNotice = "播放器无法读取这条字幕。可以重试或选择其他轨道。"
                            }
                        }
                    }
                } catch {
                    guard let self, self.subtitleSelectionID == selection, !Task.isCancelled else { return }
                    let status = (error as? URLError)?.code == .timedOut ? "（等待服务器提取超时）" : ""
                    self.subtitleNotice = "字幕加载失败\(status)。可以重试或选择其他轨道。"
                    DiagnosticLog.log(.warning, .playback, "Subtitle load failed index=\(index) \(error.localizedDescription)")
                }
            }
            return
        }
        surface.dispatchCommand(["set", "sid", id])
        if rememberForSeries {
            rememberSubtitle(lastSubtitleCandidates.first { $0.id == id }, disabled: id == "no")
        }
    }

    private func rememberSubtitle(_ candidate: TrackSelector.SubtitleCandidate?, disabled: Bool) {
        guard let seriesID = current?.item?.seriesId, disabled || candidate != nil else { return }
        updateSeriesTrackPreference(for: seriesID) { pref in
            pref.subtitleDisabled = disabled
            pref.subtitleLanguage = candidate?.language
            pref.subtitleTitle = candidate?.title
        }
    }

    private func cancelSubtitleSelection() {
        subtitleLoadTask?.cancel()
        subtitleLoadTask = nil
        subtitleSelectionID = UUID()
        subtitleNotice = nil
    }

    private func resetSubtitleDownloads() {
        cancelSubtitleSelection()
        for path in loadedExternalSubtitles.values {
            try? FileManager.default.removeItem(atPath: path)
        }
        loadedExternalSubtitles.removeAll()
    }

    private func applyBufferSettings() {
        surface.setBufferMB(Self.normalizeBufferMB(playbackBufferMB))
    }

    private func skipSegmentKey(_ segment: PlaybackLogic.SkipSegment) -> String {
        "\(segment.kind.rawValue)-\(Int(segment.start))-\(Int(segment.end))"
    }

    private func seriesTrackPreferences() -> [String: TrackSelector.SeriesTrackPreference] {
        guard let data = defaults.data(forKey: "seriesTrackPrefs") else { return [:] }
        return (try? JSONDecoder().decode([String: TrackSelector.SeriesTrackPreference].self, from: data)) ?? [:]
    }

    private func updateSeriesTrackPreference(
        for seriesID: String,
        mutate: (inout TrackSelector.SeriesTrackPreference) -> Void
    ) {
        var map = seriesTrackPreferences()
        var pref = map[seriesID] ?? TrackSelector.SeriesTrackPreference()
        mutate(&pref)
        pref.updatedAt = Date()
        map[seriesID] = pref
        if map.count > 200 {
            let keep = map.sorted { $0.value.updatedAt > $1.value.updatedAt }.prefix(200)
            map = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        if let encoded = try? JSONEncoder().encode(map) {
            defaults.set(encoded, forKey: "seriesTrackPrefs")
        }
    }
    func addSubtitle(_ url: URL) {
        cancelSubtitleSelection()
        let selection = subtitleSelectionID
        let title = url.deletingPathExtension().lastPathComponent
        surface.selectExternalSubtitle(path: url.path, title: title, language: nil) { [weak self] success in
            guard !success else { return }
            Task { @MainActor in
                guard let self, self.subtitleSelectionID == selection else { return }
                self.subtitleNotice = "无法读取这个字幕文件。"
            }
        }
    }

    func setSubtitleOSDShift(_ raised: Bool) {
        let shouldRaise = raised && subtitleSizeCapability != .none
        guard shouldRaise != subtitleOSDRaised else { return }
        subtitleOSDRaised = shouldRaise
        applySubtitlePosition()
    }

    private func applySubtitlePosition() {
        let position = subtitleOSDRaised ? min(subtitlePosition, 86) : subtitlePosition
        surface.dispatchCommand(["set", "sub-pos", String(position)])
    }

    func playPrevious(store: VesperStore) {
        guard let target = previous else { return }
        Task { _ = await open(target, store: store) }
    }

    func playNext(store: VesperStore) {
        guard let target = next else { return }
        Task { _ = await open(target, store: store) }
    }

    func playEpisode(_ episode: JellyfinItem, store: VesperStore) {
        guard episode.id != item?.id else { return }
        Task { _ = await open(episode, store: store) }
    }

    func selectEpisodeListSeason(_ seasonID: String) {
        guard seasonID != selectedEpisodeSeasonID,
              let series = item?.seriesId,
              let client = current?.client else { return }
        selectedEpisodeSeasonID = seasonID
        loadingSeasonEpisodes = true
        let token = currentID
        Task { [weak self] in
            let fetched = (try? await client.episodes(series: series, season: seasonID)) ?? []
            guard let self, self.currentID == token, self.selectedEpisodeSeasonID == seasonID else { return }
            self.seasonEpisodes = fetched
            self.loadingSeasonEpisodes = false
        }
    }

    private func applySubtitleScaleSettings() {
        surface.dispatchCommand(["set", "sub-scale", String(subtitleScale)])
        surface.dispatchCommand(["set", "sub-font", subtitleFont])
        let overrideMode = preserveSubtitleStyle ? (abs(subtitleScale - 1.0) < 0.02 ? "no" : "scale") : "force"
        surface.dispatchCommand(["set", "sub-ass-override", overrideMode])
    }

    nonisolated static func subtitleCapability(
        hasSelectedSubtitle: Bool,
        codec: String?
    ) -> SubtitleSizeCapability {
        guard hasSelectedSubtitle else { return .none }
        let normalized = (codec ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized.contains("pgs") || normalized.contains("hdmv") {
            return .bitmap("PGS")
        }
        if normalized.contains("dvd") || normalized.contains("vobsub") {
            return .bitmap("VobSub")
        }
        if normalized.contains("dvb") {
            return .bitmap("DVB")
        }
        if normalized.contains("xsub") {
            return .bitmap("XSUB")
        }
        return .adjustable
    }

    private func applyAudioOutputSettings() {
        surface.dispatchCommand(["set", "volume", String(volumeLevel)])
        surface.dispatchCommand(["set", "mute", muted ? "yes" : "no"])
    }

    private func updateSleepAssertion() {
        let playing = current != nil && !paused && !ended && failure == nil
        sleepPreventer.setActive(playing)
    }

    private func syncSystemMedia(force: Bool = false) {
        guard let current, let title else {
            systemMedia.clear()
            return
        }
        let metadata = SystemMediaMetadata.build(
            title: title,
            item: current.item,
            position: position,
            duration: duration,
            paused: paused,
            ended: ended,
            playbackSpeed: playbackSpeed,
            hasPrevious: previous != nil,
            hasNext: next != nil
        )
        systemMedia.update(metadata: metadata, item: current.item, client: current.client, force: force)
    }

    private func handleAudioOutputChanged() {
        guard pauseOnAudioOutputChange, current != nil, !paused, !ended, failure == nil else { return }
        if isSpeedBoosting {
            endSpeedBoost()
        }
        surface.dispatchCommand(["set", "pause", "yes"])
        paused = true
        updateSleepAssertion()
        syncSystemMedia(force: true)
        DiagnosticLog.log(.info, .playback, "Default audio output device changed; paused playback automatically")
    }

    private func handleSystemSleep() {
        guard current != nil, !ended, failure == nil else { return }
        if !paused {
            setPaused(true)
        }
        checkpoint()
        DiagnosticLog.log(.info, .playback, "System sleep detected; paused playback and saved checkpoint")
    }

    func diagnosticsReportText() async -> String {
        let snapshot = diagnostics.formattedReport(title: title)
        return await DiagnosticLog.shared.exportText(diagnosticsSummary: snapshot)
    }

    func startNextEpisodeCountdown(
        seconds: Int = PlaybackLogic.NextEpisodeCountdown.defaultDuration,
        tickInterval: Duration = .seconds(1),
        onTrigger: @escaping @MainActor () -> Void
    ) {
        countdownTask?.cancel()
        countdownTask = nil
        countdownState.reset()
        guard countdownState.start(seconds: seconds, enabled: autoPlayNextEpisode, hasNextEpisode: true) else {
            nextEpisodeCountdown = nil
            return
        }
        nextEpisodeCountdown = countdownState.remaining
        let token = currentID
        countdownTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: tickInterval)
                guard !Task.isCancelled, let self, self.currentID == token, self.autoPlayNextEpisode else { return }
                let shouldTrigger = self.countdownState.tick()
                self.nextEpisodeCountdown = self.countdownState.remaining
                if shouldTrigger {
                    self.countdownTask = nil
                    onTrigger()
                    return
                }
            }
        }
    }

    func cancelNextEpisodeCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdownState.cancel(suppressForCurrentEpisode: true)
        if nextEpisodeCountdown != nil {
            nextEpisodeCountdown = nil
        }
    }

    private func startAutoPlayCountdownIfNeeded() {
        guard ended, let following = next, autoPlayNextEpisode,
              !countdownState.cancelledForCurrentEpisode, countdownTask == nil else { return }
        startNextEpisodeCountdown { [weak self] in
            guard let self, self.ended, let store = self.activeStore else { return }
            let keepPresented = self.isPresented
            Task { await self.open(following, store: store, presentPlayer: keepPresented) }
        }
    }

    func replay() {
        cancelNextEpisodeCountdown()
        guard let request = current else { return }
        startPlayback(Request(title: request.title, url: request.url, item: request.item, client: request.client,
                              source: request.source, session: request.session, method: request.method,
                              serverID: request.serverID, route: request.route, start: ended ? 0 : position))
    }

    func present() {
        if title != nil {
            isPresented = true
        }
    }

    func minimize() {
        endSpeedBoost()
        isPresented = false
    }

    func close() {
        prepareID = UUID()
        isPresented = false
        speedBoost.reset()
        isSpeedBoosting = false
        cancelNextEpisodeCountdown()
        countdownState.reset()
        activeStore = nil
        finishCurrent()
        current = nil
        title = nil
        item = nil
        previous = nil
        next = nil
        seriesSeasons = []
        selectedEpisodeSeasonID = nil
        seasonEpisodes = []
        loadingSeasonEpisodes = false
        subtitleSizeCapability = .none
        subtitleOSDRaised = false
        chapters = []
        activeSkipSegment = nil
        mediaSegments = []
        dismissedSkipSegments = []
        loadedChapters = false
        lastLoadedState = false
        snapshotInFlight = false
        pendingSeekTarget = nil
        videoReady = false
        ended = false
        bufferedProgress = 0
        resetSubtitleDownloads()
        pollingTask?.cancel()
        surface.dispatchCommand(["stop"])
        updateSleepAssertion()
        systemMedia.clear()
    }

    private func poll() {
        guard current != nil, !snapshotInFlight else { return }
        snapshotInFlight = true
        let token = currentID
        surface.fetchSnapshot { [weak self] snapshot in
            Task { @MainActor [weak self] in
                guard let self, self.currentID == token, let current = self.current else { return }
                self.snapshotInFlight = false
                self.applySnapshot(snapshot, current: current)
            }
        }
    }

    private func applySnapshot(_ snapshot: MPVMetalSurface.Snapshot, current: Request) {
        for message in snapshot.logMessages {
            DiagnosticLog.log(.warning, .mpv, message)
        }
        if let error = snapshot.failure {
            if failure == nil {
                failure = error
                loading = false
                paused = true
                DiagnosticLog.log(.error, .playback, "Playback failed: \(error)")
                finishCurrent()
                updateSleepAssertion()
                syncSystemMedia(force: true)
            }
            return
        }
        lastLoadedState = snapshot.loaded
        if snapshot.videoReady && !videoReady {
            videoReady = true
            surface.syncMetalLayerGeometry()
            surface.setVideoLayerVisible(true)
        }
        guard snapshot.loaded else { return }
        if snapshot.ended {
            if !ended {
                endSpeedBoost()
                ended = true
                paused = true
                position = duration
                bufferedProgress = duration > 0 ? 1 : 0
                DiagnosticLog.log(.info, .playback, "Playback reached EOF title=\(current.title)")
                finishCurrent()
                updateSleepAssertion()
                syncSystemMedia(force: true)
                startAutoPlayCountdownIfNeeded()
                if self.next == nil, let item = current.item, let series = item.seriesId, let client = current.client {
                    let id = currentID
                    let queue = reportQueue
                    Task { [weak self] in
                        await queue?.value
                        let following = try? await client.nextUp(series: series).first
                        guard let self, self.currentID == id, self.next == nil,
                              let following, following.id != item.id else { return }
                        self.next = following
                        self.startAutoPlayCountdownIfNeeded()
                    }
                }
            }
            return
        }

        let isLoadingNow = snapshot.pausedForCache || !videoReady
        if loading != isLoadingNow { loading = isLoadingNow }
        if paused != snapshot.paused { paused = snapshot.paused }
        updateSleepAssertion()
        if let value = snapshot.position, value.isFinite {
            if let pending = pendingSeekTarget {
                if abs(value - pending.seconds) <= 2.5 || Date() >= pending.deadline {
                    pendingSeekTarget = nil
                    if position != value { position = value }
                }
            } else if position != value {
                position = value
            }
        }
        if let value = snapshot.duration, value.isFinite, duration != value { duration = value }
        let computedBuffered = PlaybackLogic.bufferedProgress(
            position: position,
            duration: duration,
            cacheTime: snapshot.cacheTime,
            cacheDuration: snapshot.cacheDuration
        )
        if abs(bufferedProgress - computedBuffered) > 0.0005 || (computedBuffered == 0 && bufferedProgress != 0) || (computedBuffered == 1 && bufferedProgress != 1) {
            bufferedProgress = computedBuffered
        }
        if lastAppliedTracks != snapshot.tracks {
            lastAppliedTracks = snapshot.tracks
            applyTracks(snapshot.tracks, current: current)
        }
        if !loadedChapters && !snapshot.chapters.isEmpty {
            loadedChapters = true
            if chapters != snapshot.chapters { chapters = snapshot.chapters }
        }

        if skipIntroEnabled {
            let candidate = PlaybackLogic.activeSkipSegment(
                at: position,
                duration: duration,
                segments: mediaSegments,
                chapters: chapters
            )
            let resolved: PlaybackLogic.SkipSegment? = candidate.flatMap {
                dismissedSkipSegments.contains(skipSegmentKey($0)) ? nil : $0
            }
            if activeSkipSegment != resolved { activeSkipSegment = resolved }
        } else if activeSkipSegment != nil {
            activeSkipSegment = nil
        }

        updateDiagnostics(current: current, snapshot: snapshot)
        syncSystemMedia(force: false)

        if !reportedStart {
            reportedStart = true
            sendReport(action: "")
        } else if Date().timeIntervalSince(lastReport) >= 10 {
            sendReport(action: "/Progress")
        }
        if Date().timeIntervalSince(lastCheckpoint) >= 5 { checkpoint() }
    }

    private func applyTracks(_ tracks: [MPVMetalSurface.TrackSnapshot], current: Request) {
        var audio: [Track] = []
        var audioCandidates: [TrackSelector.AudioCandidate] = []
        var rawSubs: [PlaybackLogic.RawSubtitleTrack] = []
        var subtitleCandidates: [TrackSelector.SubtitleCandidate] = []
        var activeSubtitleDesc = "已关闭"
        var selectedAudioID: String?
        var selectedSubID: String?
        var selectedSubCodec: String?

        for track in tracks {
            if track.type == "audio" {
                let display = track.title ?? track.language ?? "轨道 \(track.id)"
                audio.append(Track(id: track.id, title: display, selected: track.selected))
                if track.selected { selectedAudioID = track.id }
                audioCandidates.append(TrackSelector.AudioCandidate(
                    id: track.id,
                    title: track.title,
                    language: track.language,
                    codec: track.codec,
                    channels: track.channels,
                    isDefault: track.isDefault
                ))
            } else {
                rawSubs.append(PlaybackLogic.RawSubtitleTrack(
                    id: track.id,
                    title: track.title,
                    language: track.language,
                    selected: track.selected,
                    externalFilename: track.externalFilename
                ))
                subtitleCandidates.append(TrackSelector.SubtitleCandidate(
                    id: track.id,
                    title: track.title,
                    language: track.language,
                    codec: track.codec,
                    isDefault: track.isDefault,
                    isForced: track.isForced,
                    isSDH: track.isSDH,
                    isExternal: track.externalFilename != nil
                ))
                if track.selected {
                    selectedSubID = track.id
                    selectedSubCodec = track.codec
                    let label = track.title ?? track.language ?? "轨道 \(track.id)"
                    activeSubtitleDesc = track.codec.map { "\(label) (\($0))" } ?? label
                }
            }
        }
        var externalSources: [PlaybackLogic.ExternalSubtitleSource] = []
        if let client = current.client, let item = current.item, let source = current.source {
            let hasEmbeddedSubtitles = rawSubs.contains { $0.externalFilename == nil }
            let separateSubtitles = source.separatelyLoadableSubtitles(
                method: current.method, url: current.url, hasEmbedded: hasEmbeddedSubtitles
            )
            let loadedPaths = Set(rawSubs.compactMap(\.externalFilename))
            for stream in separateSubtitles {
                let subtitleURL = client.subtitleURL(item: item.id, source: source.id, index: stream.index, codec: stream.codec).absoluteString
                let display = stream.displayTitle ?? stream.title ?? stream.displayLanguage ?? "外挂字幕"
                externalSources.append(PlaybackLogic.ExternalSubtitleSource(
                    index: stream.index, title: display, url: subtitleURL
                ))
                if loadedExternalSubtitles[stream.index].map(loadedPaths.contains) != true {
                    subtitleCandidates.append(TrackSelector.SubtitleCandidate(
                        id: "server-\(stream.index)",
                        title: display,
                        language: stream.language ?? stream.displayLanguage,
                        codec: stream.codec,
                        isDefault: stream.isDefault == true,
                        isForced: stream.isForced == true,
                        isSDH: stream.isHearingImpaired == true,
                        isExternal: true
                    ))
                }
            }
        }
        let subs = PlaybackLogic.mergeSubtitles(
            mpvTracks: rawSubs,
            externalSources: externalSources,
            loadedExternalURLs: loadedExternalSubtitles
        )
        if let activeSub = subs.first(where: \.selected), activeSubtitleDesc == "已关闭" {
            activeSubtitleDesc = activeSub.title
        }
        if audioTracks != audio { audioTracks = audio }
        if subtitles != subs { subtitles = subs }
        let nextSubCapability = Self.subtitleCapability(
            hasSelectedSubtitle: subs.contains(where: \.selected),
            codec: selectedSubCodec
        )
        if subtitleSizeCapability != nextSubCapability {
            subtitleSizeCapability = nextSubCapability
            if nextSubCapability == .none && subtitleOSDRaised {
                subtitleOSDRaised = false
                applySubtitlePosition()
            }
        }
        lastAudioCandidates = audioCandidates
        lastSubtitleCandidates = subtitleCandidates
        activeSubtitleDescription = activeSubtitleDesc
        hasActiveTextSubtitle = nil

        if !appliedAutoTrackSelection && (!audioCandidates.isEmpty || !subtitleCandidates.isEmpty) {
            appliedAutoTrackSelection = true
            applyDefaultTracksIfNeeded(
                seriesID: current.item?.seriesId,
                audioCandidates: audioCandidates,
                selectedAudioID: selectedAudioID,
                subtitleCandidates: subtitleCandidates,
                selectedSubID: selectedSubID
            )
        }
    }

    private func applyDefaultTracksIfNeeded(
        seriesID: String?,
        audioCandidates: [TrackSelector.AudioCandidate],
        selectedAudioID: String?,
        subtitleCandidates: [TrackSelector.SubtitleCandidate],
        selectedSubID: String?
    ) {
        let preference = seriesID.flatMap { seriesTrackPreferences()[$0] }
        if let preferredAudio = TrackSelector.selectPreferredAudio(from: audioCandidates, preference: preference),
           preferredAudio.id != selectedAudioID {
            selectAudioTrack(preferredAudio.id, rememberForSeries: false)
            DiagnosticLog.log(.info, .playback, "Selected audio track id=\(preferredAudio.id) lang=\(preferredAudio.language ?? "unknown") remembered=\(preference?.audioLanguage != nil)")
        }
        switch TrackSelector.selectPreferredSubtitle(from: subtitleCandidates, preference: preference) {
        case .disable:
            if selectedSubID != nil {
                selectSubtitleTrack("no", rememberForSeries: false)
                DiagnosticLog.log(.info, .playback, "Disabled subtitle from series memory")
            }
        case .track(let preferredSub):
            if preferredSub.id != selectedSubID {
                selectSubtitleTrack(preferredSub.id, rememberForSeries: false)
                DiagnosticLog.log(.info, .playback, "Selected subtitle track id=\(preferredSub.id) title=\(preferredSub.title ?? preferredSub.language ?? "unknown") remembered=\(preference != nil)")
            }
        case .keepCurrent:
            break
        }
    }

    private func updateDiagnostics(current: Request, snapshot: MPVMetalSurface.Snapshot) {
        var next = diagnostics
        if let details = snapshot.diagnostics {
            updateDiagnosticDetails(details, current: current, report: &next)
            next.bufferDuration = snapshot.cacheDuration.map { String(format: "%.1f s", $0) } ?? "未知"
            hasActiveTextSubtitle = details.hasActiveTextSubtitle
        }
        let subtitle = hasActiveTextSubtitle == false
            ? activeSubtitleDescription + " · 当前时间段无字幕" : activeSubtitleDescription
        next.subtitleStatus = subtitleNotice ?? (hasBurnedInSubtitles ? "随视频显示（服务器烧录）"
            : subtitles.isEmpty ? "当前片源没有可用字幕" : subtitle)
        let decDrop = snapshot.decoderDroppedFrames ?? "未知"
        let voDrop = snapshot.voDroppedFrames ?? "未知"
        next.droppedFrames = "解码 \(decDrop) / 渲染 \(voDrop)"
        next.syncPending = syncPending
        if diagnostics != next { diagnostics = next }
    }

    private func updateDiagnosticDetails(
        _ snapshot: MPVMetalSurface.DiagnosticSnapshot,
        current: Request,
        report: inout PlaybackDiagnostics
    ) {
        let decoder = snapshot.hwdecCurrent.map { $0 == "no" ? "软件解码" : "\($0) (硬解)" }
        if self.decoder != decoder { self.decoder = decoder }
        let details = [snapshot.videoCodec, snapshot.width, snapshot.height, snapshot.gamma].compactMap { $0 }
        let video = details.isEmpty ? nil : details.joined(separator: " · ")
        if self.video != video { self.video = video }
        let videoCodec = snapshot.videoCodec ?? "未知"
        let resolution: String
        if let width = snapshot.width, let height = snapshot.height {
            resolution = "\(width)×\(height)"
        } else {
            resolution = "未知"
        }
        let fps: String
        if let c = snapshot.containerFPS, let a = snapshot.actualFPS {
            fps = String(format: "%.2f / %.2f fps", a, c)
        } else if let c = snapshot.containerFPS {
            fps = String(format: "%.2f fps", c)
        } else {
            fps = "未知"
        }
        let pixelFormat = snapshot.pixelFormat ?? "未知"
        let colorParts = [snapshot.gamma?.uppercased(), snapshot.primaries?.uppercased()].compactMap { $0 }
        let colorInput = colorParts.isEmpty ? "未知" : colorParts.joined(separator: " · ")

        let isHDRInput = (snapshot.gamma?.localizedCaseInsensitiveContains("pq") == true)
            || (snapshot.gamma?.localizedCaseInsensitiveContains("hlg") == true)
            || (snapshot.sigPeak ?? 0) > 1.05
        let potentialEDR = surface.displayPotentialEDRHeadroom
        let currentEDR = surface.displayCurrentEDRHeadroom
        let edrLayerActive = surface.isMetalEDRActive
        let hdrOutputStatus: String
        if isHDRInput {
            if edrLayerActive && potentialEDR > 1.05 {
                hdrOutputStatus = String(format: "Metal EDR 真 HDR 直出（峰值 %.1fx，当前 %.1fx）", potentialEDR, currentEDR)
            } else if potentialEDR > 1.05 {
                hdrOutputStatus = String(format: "libplacebo 色调映射→SDR（屏幕支持 EDR %.1fx，未激活直出）", potentialEDR)
            } else if potentialEDR > 0 {
                hdrOutputStatus = "libplacebo 色调映射→SDR（当前屏幕为 SDR）"
            } else {
                hdrOutputStatus = "libplacebo 色调映射→SDR（显示器 EDR 状态未知）"
            }
        } else if snapshot.gamma != nil {
            hdrOutputStatus = "SDR 源直出"
        } else {
            hdrOutputStatus = "未知"
        }

        let audioInRate = snapshot.audioInRate.flatMap(Double.init).map { String(format: "%.1f kHz", $0 / 1000) }
        let audioInParts = [snapshot.audioCodec, snapshot.audioInChannels, audioInRate].compactMap { $0 }
        let audioInput = audioInParts.isEmpty ? "未知" : audioInParts.joined(separator: " · ")

        let audioOutRate = snapshot.audioOutRate.flatMap(Double.init).map { String(format: "%.1f kHz", $0 / 1000) }
        let audioOutParts = [snapshot.audioOutputDriver, snapshot.audioOutChannels, audioOutRate].compactMap { $0 }
        let audioOutput = audioOutParts.isEmpty ? "未知" : audioOutParts.joined(separator: " · ")

        report.playMethod = current.method ?? "本地文件"
        report.verificationLevel = current.method == nil ? "本地文件" : "协商与请求已核验"
        report.renderBackend = surface.renderBackendDescription
        report.decoder = decoder ?? "未知"
        report.videoCodec = videoCodec
        report.resolution = resolution
        report.fps = fps
        report.pixelFormat = pixelFormat
        report.colorInput = colorInput
        report.hdrOutputStatus = hdrOutputStatus
        report.audioInput = audioInput
        report.audioOutput = audioOutput
        report.avSync = snapshot.avSync.map { String(format: "%+.1f ms", $0 * 1000) } ?? "未知"
    }

    private func checkpoint() {
        guard let current, lastLoadedState else { return }
        lastCheckpoint = Date()
        if current.url.isFileURL {
            defaults.set(ended ? 0 : position, forKey: "local:" + current.url.standardizedFileURL.path)
        } else if let server = current.serverID, let user = current.client?.userID, let item = current.item, let source = current.source {
            let checkpoint = Checkpoint(position: ended ? 0 : position, savedAt: Date())
            defaults.set(try? JSONEncoder().encode(checkpoint), forKey: checkpointKey(server, user, item.id, source.id))
        }
    }

    private func checkpointKey(_ server: String, _ user: String, _ item: String, _ source: String) -> String {
        "progress:\(server):\(user):\(item):\(source)"
    }

    private func finishCurrent() {
        checkpoint()
        if reportedStart {
            sendReport(action: "/Stopped", notifyWhenDone: true)
            reportedStart = false
        }
    }

    private func sendReport(action: String, notifyWhenDone: Bool = false) {
        guard let current, let client = current.client, let item = current.item, let source = current.source,
              let method = current.method, let server = current.serverID else { return }
        lastReport = Date()
        let report = PlaybackReport(itemId: item.id, mediaSourceId: source.id, playSessionId: current.session,
                                    playMethod: method, positionTicks: Int64(max(position, 0) * 10_000_000), isPaused: paused)
        let pending = Pending(account: "\(server)/\(client.userID)", savedAt: Date(), report: report)
        let key = entryKey(pending)
        if report.positionTicks > 0 {
            var outbox = pendingReports
            outbox[key] = pending
            saveReports(outbox, publish: false)
        }
        let prior = reportQueue
        reportQueue = Task {
            await prior?.value
            do {
                try await client.report(action, report)
                var outbox = pendingReports
                if outbox[key]?.savedAt ?? .distantFuture <= pending.savedAt {
                    outbox.removeValue(forKey: key)
                    saveReports(outbox)
                }
            } catch {
                var outbox = pendingReports
                if report.positionTicks > 0, outbox[key]?.savedAt ?? .distantPast <= pending.savedAt {
                    outbox[key] = pending
                    saveReports(outbox)
                }
            }
            if notifyWhenDone {
                sessionFinishedToken = UUID()
            }
        }
    }

    func retryPending(client: JellyfinClient, session: ServerSession) async {
        guard retryTask == nil else { return }
        let account = "\(session.serverID)/\(session.userID)"
        let task = Task {
            await reportQueue?.value
            for (key, pending) in pendingReports where pending.account == account {
                do {
                    let item = try await client.item(id: pending.report.itemId)
                    let remote = item.userData?.playbackPositionTicks ?? 0
                    let remoteDate = item.userData?.lastPlayedDate.flatMap(PlaybackLogic.parseJellyfinDate)
                    if PlaybackLogic.shouldApplyPendingReport(
                        remotePositionTicks: remote,
                        remotePlayed: item.userData?.played == true,
                        remoteLastPlayed: remoteDate,
                        pendingPositionTicks: pending.report.positionTicks,
                        pendingSavedAt: pending.savedAt
                    ) {
                        try await client.report("/Stopped", pending.report)
                    }
                    var updated = pendingReports
                    if updated[key]?.savedAt == pending.savedAt {
                        updated.removeValue(forKey: key)
                        saveReports(updated)
                    }
                } catch { break }
            }
        }
        retryTask = task
        await task.value
        retryTask = nil
    }

    private var pendingReports: [String: Pending] {
        guard let data = defaults.data(forKey: "pendingReports") else { return [:] }
        return (try? JSONDecoder().decode([String: Pending].self, from: data)) ?? [:]
    }
    private func entryKey(_ pending: Pending) -> String {
        "\(pending.account)/\(pending.report.itemId)/\(pending.report.mediaSourceId)"
    }
    private func saveReports(_ outbox: [String: Pending], publish: Bool = true) {
        defaults.set(try? JSONEncoder().encode(outbox), forKey: "pendingReports")
        if publish { syncPending = !outbox.isEmpty }
    }
}

struct VideoSurface: NSViewRepresentable {
    let surface: MPVMetalSurface
    let size: CGSize
    func makeNSView(context: Context) -> MPVMetalSurface { surface }
    func updateNSView(_ nsView: MPVMetalSurface, context: Context) {
        nsView.syncMetalLayerGeometry(explicitSize: size)
    }
}

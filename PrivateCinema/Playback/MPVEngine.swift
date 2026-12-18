import Foundation
import Libmpv
import QuartzCore

final class MPVEngine: @unchecked Sendable {
    static let textSubtitleCodecs: Set<String> = [
        "ass", "ssa", "subrip", "srt", "webvtt", "mov_text", "text", "sami", "microdvd", "ttml", "eia_608"
    ]
    private final class WakeupBridge: @unchecked Sendable {
        weak var engine: MPVEngine?
        init(_ engine: MPVEngine) { self.engine = engine }
    }

    enum ObservedProperty: UInt64 {
        case tracks = 1
        case layout
    }

    static let asyncSeekReplyBase: UInt64 = 0x5EED_0000_0000_0000
    private static let queueKey = DispatchSpecificKey<UUID>()
    private let queueID = UUID()
    private let queue = DispatchQueue(label: "vesper.mpv.engine", qos: .userInitiated)
    private let metalLayerRawPointer: Int64
    private let cacheDirectories: PlaybackTuning.CacheDirectories

    // All mutable fields below are accessed exclusively on `queue`
    var mpv: OpaquePointer?
    private var wakeupBridge: WakeupBridge?
    var initializedHDRHintEnabled = true
    var desiredHDRPassthrough = true
    var displayCapability = ColorPipeline.DisplayCapability(potentialEDRHeadroom: 2.0, currentEDRHeadroom: 1.0)
    var desiredDolbyVisionMode: ColorPipeline.DolbyVisionMode = .auto
    var activeSourceColorHint: ColorPipeline.SourceColorHint = .unknown
    var currentIsLocalFile = false
    var appliedRuntimeDVOverride = false
    var desiredBufferMB = 512
    var desiredVolume = 100.0
    var desiredMuted = false
    var desiredSubtitleParams = SubtitleRenderConfig.Parameters()
    private var appliedSubtitleProperties: [String: String] = [:]
    var transition = PlaybackLogic.LoadTransitionState()
    var seekCoalescer = PlaybackTuning.SeekCoalescer()
    var latestSeekRevision: UInt64 = 0
    var endedState = false
    var failureState: String?
    var logBuffer: [String] = []
    var backgroundVideoSuspended = false
    var savedVideoTrackBeforeBackground: String?

    var cachedTracks: [MPVMetalSurface.TrackSnapshot]?
    var lastDiagnosticsRead: ContinuousClock.Instant?
    var cachedChapters: [PlaybackLogic.Chapter] = []
    var chaptersLoaded = false
    var onVideoLayoutChanged: (@Sendable (MPVMetalSurface.VideoLayout?) -> Void)?
    var onVideoReadyChanged: (@Sendable () -> Void)?
    var lastReportedLayout: MPVMetalSurface.VideoLayout?
    var latestMarginBehavior = SubtitleRenderConfig.EffectiveMarginBehavior(
        useMargins: false,
        extraMarginY: 0,
        maxSafePosition: SubtitleRenderConfig.maxPosition
    )

    init(
        metalLayerPointer: Int64,
        cacheDirectories: PlaybackTuning.CacheDirectories = .defaultDirectories()
    ) {
        self.metalLayerRawPointer = metalLayerPointer
        self.cacheDirectories = cacheDirectories
        queue.setSpecific(key: Self.queueKey, value: queueID)
    }

    func setVideoLayoutHandler(_ handler: @escaping @Sendable (MPVMetalSurface.VideoLayout?) -> Void) {
        queue.async { [weak self] in
            self?.onVideoLayoutChanged = handler
        }
    }

    func setVideoReadyHandler(_ handler: @escaping @Sendable () -> Void) {
        queue.async { [weak self] in
            self?.onVideoReadyChanged = handler
        }
    }

    deinit {
        shutdown()
    }

    func prewarm(displayCapability: ColorPipeline.DisplayCapability) {
        queue.async { [weak self] in
            guard let self else { return }
            self.displayCapability = displayCapability
            _ = self.ensureMPVInitialized()
        }
    }

    func updateDisplayCapability(_ capability: ColorPipeline.DisplayCapability) {
        queue.async { [weak self] in
            self?.displayCapability = capability
        }
    }

    func configureInitialPreferences(
        hdrPassthrough: Bool,
        dolbyVisionMode: ColorPipeline.DolbyVisionMode,
        displayCapability: ColorPipeline.DisplayCapability,
        bufferMB: Int,
        volume: Double,
        muted: Bool,
        subtitleParams: SubtitleRenderConfig.Parameters
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            self.desiredHDRPassthrough = hdrPassthrough
            self.desiredDolbyVisionMode = dolbyVisionMode
            self.displayCapability = displayCapability
            self.desiredBufferMB = bufferMB
            self.desiredVolume = volume
            self.desiredMuted = muted
            self.desiredSubtitleParams = subtitleParams
            if self.mpv != nil {
                self.applyBufferOptions(bufferMB)
                self.applySubtitleProperties(subtitleParams)
            }
        }
    }

    func setHDRPassthroughPreference(_ enabled: Bool) {
        queue.async { [weak self] in
            // Per MPVKit/mpv: never mutate `target-colorspace-hint` mid-playback; apply cleanly on next mpv init.
            self?.desiredHDRPassthrough = enabled
        }
    }

    func setDolbyVisionMode(_ mode: ColorPipeline.DolbyVisionMode) {
        queue.async { [weak self] in
            guard let self else { return }
            self.desiredDolbyVisionMode = mode
            guard self.mpv != nil, self.transition.fileLoaded else { return }
            let preferred = ColorPipeline.preferredHWDec(mode: mode, sourceHint: self.activeSourceColorHint)
            self.setPropertyString("hwdec", preferred)
        }
    }

    func updateSubtitleRenderParameters(_ params: SubtitleRenderConfig.Parameters) {
        queue.async { [weak self] in
            guard let self else { return }
            var merged = params
            merged.effectiveUseMargins = self.latestMarginBehavior.useMargins
            merged.safeExtraMarginY = self.latestMarginBehavior.extraMarginY
            merged.maxSafePosition = self.latestMarginBehavior.maxSafePosition
            self.desiredSubtitleParams = merged
            if self.mpv != nil {
                self.applySubtitleProperties(merged)
            }
        }
    }

    func updateSubtitlePositionOnly(_ params: SubtitleRenderConfig.Parameters) {
        queue.async { [weak self] in
            guard let self else { return }
            var merged = self.desiredSubtitleParams
            merged.position = params.position
            merged.bilingualLayout = params.bilingualLayout
            merged.useMarginsInLetterbox = params.useMarginsInLetterbox
            merged.effectiveUseMargins = self.latestMarginBehavior.useMargins
            merged.safeExtraMarginY = self.latestMarginBehavior.extraMarginY
            merged.maxSafePosition = self.latestMarginBehavior.maxSafePosition
            self.desiredSubtitleParams = merged
            guard self.mpv != nil else { return }
            for (key, value) in SubtitleRenderConfig.positionOnlyUpdates(for: merged) {
                if self.appliedSubtitleProperties[key] != value {
                    self.setPropertyString(key, value)
                    self.appliedSubtitleProperties[key] = value
                }
            }
        }
    }

    func updateSafeMarginBehavior(_ behavior: SubtitleRenderConfig.EffectiveMarginBehavior) {
        queue.async { [weak self] in
            guard let self else { return }
            guard self.latestMarginBehavior != behavior else { return }
            self.latestMarginBehavior = behavior
            self.desiredSubtitleParams.effectiveUseMargins = behavior.useMargins
            self.desiredSubtitleParams.safeExtraMarginY = behavior.extraMarginY
            self.desiredSubtitleParams.maxSafePosition = behavior.maxSafePosition
            if self.mpv != nil {
                self.applySubtitleProperties(self.desiredSubtitleParams)
            }
        }
    }

    func load(
        url: URL,
        authorization: String?,
        proxyURL: String?,
        position: Double,
        sourceColorHint: ColorPipeline.SourceColorHint,
        displayCapability: ColorPipeline.DisplayCapability
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            self.displayCapability = displayCapability
            self.activeSourceColorHint = sourceColorHint
            self.currentIsLocalFile = url.isFileURL
            self.appliedRuntimeDVOverride = false

            let desiredConfig = ColorPipeline.resolveEngineConfiguration(
                hdrPassthroughPreference: self.desiredHDRPassthrough,
                display: displayCapability
            )
            if self.mpv != nil && self.initializedHDRHintEnabled != desiredConfig.targetColorspaceHint {
                self.teardownMPV()
            }
            guard self.ensureMPVInitialized() else { return }

            self.discardPendingEvents()
            self.transition.beginLoad()
            self.seekCoalescer.reset()
            self.endedState = false
            self.failureState = nil
            self.backgroundVideoSuspended = false
            self.savedVideoTrackBeforeBackground = nil
            self.cachedTracks = nil
            self.lastDiagnosticsRead = nil
            self.cachedChapters = []
            self.chaptersLoaded = false
            self.reportVideoLayout(nil)

            let preferredHWDec = ColorPipeline.preferredHWDec(
                mode: self.desiredDolbyVisionMode,
                sourceHint: sourceColorHint
            )
            self.setPropertyString("hwdec", preferredHWDec)
            self.setPropertyString("demuxer-mkv-subtitle-preroll", "yes")
            self.setHTTPHeaders(authorization)
            self.setPropertyString("http-proxy", proxyURL ?? "")
            self.setPropertyString("volume", String(self.desiredVolume))
            self.setPropertyString("mute", self.desiredMuted ? "yes" : "no")
            self.applySubtitleProperties(self.desiredSubtitleParams)
            self.applyBufferOptions(self.desiredBufferMB)
            self.setPropertyString("pause", "no")

            let startArg = String(format: "start=%.3f", max(position, 0))
            let location = url.isFileURL ? url.path : url.absoluteString
            let status = self.runCommand(["loadfile", location, "replace", "-1", startArg])
            if status < 0, let err = mpv_error_string(status) {
                self.transition.reset()
                self.failureState = String(cString: err)
            }
        }
    }

    func seek(
        to target: Double,
        durationHint: Double,
        intent: PlaybackTuning.SeekIntent,
        revision: UInt64
    ) {
        queue.async { [weak self] in
            guard let self, self.mpv != nil, self.transition.fileLoaded else { return }
            self.latestSeekRevision = max(self.latestSeekRevision, revision)
            let liveDuration = self.getPropertyDouble("duration") ?? durationHint
            let decision = PlaybackTuning.resolveSeek(
                target: target,
                duration: liveDuration,
                intent: intent,
                isLocalFile: self.currentIsLocalFile,
                cacheWindow: self.readCacheWindow()
            )
            let enqueued = self.seekCoalescer.enqueue(decision)
            if let dispatch = enqueued.dispatchNow {
                self.dispatchAsyncSeek(dispatch, token: enqueued.revision)
            }
        }
    }

    func screenshot(to file: URL, completion: @escaping @Sendable (Bool) -> Void) {
        queue.async { [weak self] in
            guard let self, let mpv = self.mpv else { completion(false); return }
            completion(MPVScreenshot.write(handle: mpv, to: file))
        }
    }

    func dispatchCommand(_ arguments: [String]) {
        guard !arguments.isEmpty else { return }
        queue.async { [weak self] in
            guard let self else { return }
            if arguments.count >= 3, arguments[0] == "set" {
                switch arguments[1] {
                case "volume":
                    if let val = Double(arguments[2]) { self.desiredVolume = val }
                case "mute":
                    self.desiredMuted = arguments[2] == "yes"
                case "sub-scale":
                    if let val = Double(arguments[2]) { self.desiredSubtitleParams.scale = val }
                case "sub-pos":
                    if let val = Double(arguments[2]) { self.desiredSubtitleParams.position = val }
                case "sub-font":
                    self.desiredSubtitleParams.font = arguments[2]
                default:
                    break
                }
            }
            guard self.mpv != nil else { return }
            if arguments.first == "stop" {
                self.transition.reset()
                self.seekCoalescer.reset()
                self.endedState = false
                self.backgroundVideoSuspended = false
                self.savedVideoTrackBeforeBackground = nil
                self.cachedTracks = nil
                self.lastDiagnosticsRead = nil
                self.cachedChapters = []
                self.chaptersLoaded = false
                self.reportVideoLayout(nil)
            }
            _ = self.runCommand(arguments)
        }
    }

    func setBufferMB(_ bufferMB: Int) {
        queue.async { [weak self] in
            guard let self else { return }
            self.desiredBufferMB = bufferMB
            if self.mpv != nil {
                self.applyBufferOptions(bufferMB)
            }
        }
    }

    func setBackgroundVideoSuspended(_ suspended: Bool) {
        queue.async { [weak self] in
            guard let self, self.mpv != nil else { return }
            if suspended {
                guard !self.backgroundVideoSuspended, self.transition.fileLoaded else { return }
                let currentVid = self.getPropertyString("vid")
                self.savedVideoTrackBeforeBackground = (currentVid == nil || currentVid == "no") ? "auto" : currentVid
                self.backgroundVideoSuspended = true
                self.setPropertyString("vid", "no")
            } else {
                guard self.backgroundVideoSuspended else { return }
                let restore = self.savedVideoTrackBeforeBackground ?? "auto"
                self.backgroundVideoSuspended = false
                self.savedVideoTrackBeforeBackground = nil
                if self.transition.fileLoaded {
                    self.setPropertyString("vid", restore)
                }
            }
        }
    }

    func selectExternalSubtitle(
        path: String,
        title: String,
        language: String?,
        select: Bool = true,
        completion: @escaping @Sendable (Bool) -> Void
    ) {
        queue.async { [weak self] in
            guard let self, self.mpv != nil else {
                completion(false)
                return
            }
            let count = Int(self.getPropertyInt64("track-list/count") ?? 0)
            for idx in 0..<count {
                let base = "track-list/\(idx)/"
                if self.getPropertyString(base + "type") == "sub",
                   self.getPropertyString(base + "external-filename") == path,
                   let sid = self.getPropertyString(base + "id") {
                    if select {
                        completion(self.runCommand(["set", "sid", sid]) >= 0)
                    } else {
                        completion(true)
                    }
                    return
                }
            }
            let flag = select ? "select" : "auto"
            completion(self.runCommand(["sub-add", path, flag, title, language ?? ""]) >= 0)
        }
    }

    func selectSecondaryExternalSubtitle(
        path: String,
        title: String,
        language: String?,
        completion: @escaping @Sendable (Bool) -> Void
    ) {
        queue.async { [weak self] in
            guard let self, self.mpv != nil else {
                completion(false)
                return
            }
            if let existingID = self.findExternalSubtitleID(path: path) {
                let ok = self.runCommand(["set", "secondary-sid", existingID]) >= 0
                self.cachedTracks = nil
                completion(ok)
                return
            }
            guard self.runCommand(["sub-add", path, "auto", title, language ?? ""]) >= 0,
                  let addedID = self.findExternalSubtitleID(path: path) else {
                completion(false)
                return
            }
            let ok = self.runCommand(["set", "secondary-sid", addedID]) >= 0
            self.cachedTracks = nil
            completion(ok)
        }
    }

    func mountMergedBilingualSubtitle(
        path: String,
        replacing oldPath: String?,
        title: String,
        completion: @escaping @Sendable (Bool) -> Void
    ) {
        queue.async { [weak self] in
            guard let self, self.mpv != nil else {
                completion(false)
                return
            }
            // Add & select the replacement ASS track BEFORE removing previous synthetic tracks so
            // libmpv never renders a blank frame AND never leaves two merged ASS tracks active at once.
            let ok: Bool
            if let existingID = self.findExternalSubtitleID(path: path) {
                ok = self.runCommand(["set", "sid", existingID]) >= 0
            } else {
                ok = self.runCommand(["sub-add", path, "select", title, ""]) >= 0
            }
            _ = self.runCommand(["set", "secondary-sid", "no"])
            if ok {
                let staleIDs = self.findAllStaleMergedSubtitleIDs(keepingPath: path, extraOldPath: oldPath)
                for staleID in staleIDs {
                    _ = self.runCommand(["sub-remove", staleID])
                }
            }
            self.cachedTracks = nil
            completion(ok)
        }
    }

    private func findAllStaleMergedSubtitleIDs(keepingPath: String, extraOldPath: String?) -> [String] {
        let count = Int(getPropertyInt64("track-list/count") ?? 0)
        var ids: [String] = []
        for idx in 0..<count {
            let base = "track-list/\(idx)/"
            guard getPropertyString(base + "type") == "sub",
                  let extPath = getPropertyString(base + "external-filename"),
                  extPath != keepingPath,
                  let sid = getPropertyString(base + "id") else { continue }
            if BilingualSubtitleMerger.isMergedTrackFilename(extPath) || extPath == extraOldPath {
                ids.append(sid)
            }
        }
        return ids
    }

    private func findExternalSubtitleID(path: String) -> String? {
        let count = Int(getPropertyInt64("track-list/count") ?? 0)
        for idx in 0..<count {
            let base = "track-list/\(idx)/"
            if getPropertyString(base + "type") == "sub",
               getPropertyString(base + "external-filename") == path,
               let sid = getPropertyString(base + "id") {
                return sid
            }
        }
        return nil
    }

    func removeExternalSubtitle(path: String) {
        queue.async { [weak self] in
            guard let self, self.mpv != nil else { return }
            let count = Int(self.getPropertyInt64("track-list/count") ?? 0)
            for idx in 0..<count {
                let base = "track-list/\(idx)/"
                if self.getPropertyString(base + "type") == "sub",
                   self.getPropertyString(base + "external-filename") == path,
                   let sid = self.getPropertyString(base + "id") {
                    _ = self.runCommand(["sub-remove", sid])
                    return
                }
            }
        }
    }

    func fetchSnapshot(completion: @escaping @Sendable (MPVMetalSurface.Snapshot) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            self.drainEvents()
            let logs = self.logBuffer
            self.logBuffer.removeAll(keepingCapacity: true)

            let playingFile = self.transition.fileLoaded && !self.endedState && self.failureState == nil
            let pausedForCache = playingFile && (self.getPropertyFlag("paused-for-cache") == true)
            let seeking = playingFile && ((self.getPropertyFlag("seeking") == true) || self.seekCoalescer.inFlight)
            let position = playingFile ? self.getPropertyDouble("time-pos") : nil
            if playingFile && !self.transition.videoReady {
                self.evaluateReadyStateIfNeeded(pausedForCache: pausedForCache, seeking: seeking, position: position)
            }

            var diagnostics: MPVMetalSurface.DiagnosticSnapshot?
            if playingFile {
                if self.cachedTracks == nil {
                    self.cachedTracks = self.readTracks()
                }
                if !self.chaptersLoaded {
                    self.chaptersLoaded = true
                    self.cachedChapters = self.readChapters()
                }
                let now = ContinuousClock.now
                if !seeking && (self.lastDiagnosticsRead.map({ $0.duration(to: now) >= .seconds(1) }) ?? true) {
                    diagnostics = self.readDiagnostics(pausedForCache: pausedForCache)
                    self.lastDiagnosticsRead = now
                }
            }

            let decoderDrops = playingFile ? self.getPropertyInt64("decoder-frame-drop-count").map(String.init) : nil
            let voDrops = playingFile ? self.getPropertyInt64("frame-drop-count").map(String.init) : nil

            completion(MPVMetalSurface.Snapshot(
                loaded: self.transition.fileLoaded,
                videoReady: self.transition.videoReady,
                ended: self.endedState,
                failure: self.failureState,
                paused: !playingFile || (self.getPropertyFlag("pause") == true),
                pausedForCache: pausedForCache,
                seeking: seeking,
                seekRevision: self.latestSeekRevision,
                position: position,
                duration: playingFile ? self.getPropertyDouble("duration") : nil,
                cacheTime: playingFile ? self.getPropertyDouble("demuxer-cache-time") : nil,
                cacheDuration: playingFile ? self.getPropertyDouble("demuxer-cache-duration") : nil,
                tracks: self.cachedTracks ?? [],
                chapters: self.cachedChapters,
                diagnostics: diagnostics,
                decoderDroppedFrames: decoderDrops,
                voDroppedFrames: voDrops,
                logMessages: logs
            ))
        }
    }

    func shutdown() {
        if DispatchQueue.getSpecific(key: Self.queueKey) == queueID {
            teardownMPV()
        } else {
            queue.sync {
                teardownMPV()
            }
        }
    }

    // MARK: - Engine Lifecycle

    func ensureMPVInitialized() -> Bool {
        if mpv != nil { return true }
        guard let handle = mpv_create() else {
            failureState = "无法创建 libmpv 播放引擎。"
            return false
        }

        // Bind embedded CAMetalLayer pointer as window ID (`wid`) for MoltenVK gpu-next.
        var wid = metalLayerRawPointer
        mpv_set_option(handle, "wid", MPV_FORMAT_INT64, &wid)

        // Modern Metal/MoltenVK + libplacebo + libdovi pipeline
        mpv_set_option_string(handle, "config", "no")
        mpv_set_option_string(handle, "vo", "gpu-next")
        mpv_set_option_string(handle, "gpu-api", "vulkan")
        mpv_set_option_string(handle, "gpu-context", "moltenvk")

        // Hardware decode: VideoToolbox with automatic CPU fallback (Hi10P, etc.)
        mpv_set_option_string(handle, "hwdec", "videotoolbox")
        mpv_set_option_string(handle, "hwdec-software-fallback", "yes")

        // Display-aware HDR / EDR + Dolby Vision anti-purple color pipeline (never mutated mid-playback)
        let colorConfig = ColorPipeline.resolveEngineConfiguration(
            hdrPassthroughPreference: desiredHDRPassthrough,
            display: displayCapability
        )
        initializedHDRHintEnabled = colorConfig.targetColorspaceHint
        for (option, value) in colorConfig.mpvOptions {
            mpv_set_option_string(handle, option, value)
        }

        // ProMotion 120Hz VSync stability + lock original aspect ratio + lossless audio + pitch preservation
        mpv_set_option_string(handle, "video-sync", "audio")
        mpv_set_option_string(handle, "keepaspect", "yes")
        mpv_set_option_string(handle, "panscan", "0")
        #if os(iOS)
        // MPVKit enables both avfoundation (AVSampleBufferAudioRenderer) and audiounit on iOS.
        mpv_set_option_string(handle, "ao", "avfoundation,audiounit")
        #else
        // mpv 0.41.0 can leave a CoreAudio listener registered after AO init fails (mpv#18383).
        mpv_set_option_string(handle, "ao", "avfoundation")
        #endif
        mpv_set_option_string(handle, "audio-channels", "auto-safe")
        mpv_set_option_string(handle, "audio-pitch-correction", "yes")

        // Cinema-grade subtitle baseline + live appearance properties
        for (option, value) in SubtitleRenderConfig.baseInitOptions {
            mpv_set_option_string(handle, option, value)
        }
        appliedSubtitleProperties.removeAll(keepingCapacity: true)
        for (option, value) in SubtitleRenderConfig.propertyUpdates(for: desiredSubtitleParams) {
            mpv_set_option_string(handle, option, value)
            appliedSubtitleProperties[option] = value
        }

        // Fast startup, persistent shader cache, warm RAM cache, persistent HTTP/TCP, and smooth seeking
        for (option, value) in PlaybackTuning.coreInitOptions(cacheDirs: cacheDirectories) {
            mpv_set_option_string(handle, option, value)
        }
        mpv_set_option_string(handle, "keep-open", "no")
        mpv_set_option_string(handle, "input-default-bindings", "no")
        mpv_set_option_string(handle, "osc", "no")
        mpv_set_option_string(handle, "ytdl", "no")
        mpv_set_option_string(handle, "network-timeout", "15")
        mpv_set_option_string(handle, "tls-verify", "yes")

        mpv_request_log_messages(handle, "warn")

        let initStatus = mpv_initialize(handle)
        if initStatus < 0 {
            let reason = mpv_error_string(initStatus).map { String(cString: $0) } ?? "code \(initStatus)"
            mpv_terminate_destroy(handle)
            failureState = "无法初始化 Metal 播放引擎（\(reason)）。"
            return false
        }

        let bridge = WakeupBridge(self)
        wakeupBridge = bridge
        let rawCtx = Unmanaged.passUnretained(bridge).toOpaque()
        mpv_set_wakeup_callback(handle, { ctx in
            guard let ctx else { return }
            let bridge = Unmanaged<WakeupBridge>.fromOpaque(ctx).takeUnretainedValue()
            guard let engine = bridge.engine else { return }
            engine.queue.async { [weak engine] in
                engine?.drainEvents()
            }
        }, rawCtx)

        for property in ["track-list", "aid", "sid", "secondary-sid"] {
            mpv_observe_property(handle, ObservedProperty.tracks.rawValue, property, MPV_FORMAT_NONE)
        }
        mpv_observe_property(handle, ObservedProperty.layout.rawValue, "osd-dimensions", MPV_FORMAT_NONE)

        mpv = handle
        applyBufferOptions(desiredBufferMB)
        return true
    }

    func teardownMPV() {
        guard let handle = mpv else { return }
        mpv_set_wakeup_callback(handle, nil, nil)
        mpv = nil
        mpv_terminate_destroy(handle)
        wakeupBridge = nil
        transition.reset()
        seekCoalescer.reset()
        endedState = false
        backgroundVideoSuspended = false
        savedVideoTrackBeforeBackground = nil
        cachedTracks = nil
        lastDiagnosticsRead = nil
        cachedChapters = []
        chaptersLoaded = false
        appliedSubtitleProperties.removeAll(keepingCapacity: true)
        reportVideoLayout(nil)
    }

    func applyBufferOptions(_ bufferMB: Int) {
        #if os(iOS)
        let effectiveMB = min(bufferMB, 256)
        #else
        let effectiveMB = bufferMB
        #endif
        let budget = PlaybackTuning.BufferBudget(totalMB: effectiveMB)
        setPropertyString("demuxer-max-bytes", budget.forwardBytesOption)
        setPropertyString("demuxer-max-back-bytes", budget.backwardBytesOption)
        setPropertyString("demuxer-readahead-secs", budget.readaheadSecsOption)
    }

    func applySubtitleProperties(_ params: SubtitleRenderConfig.Parameters) {
        for (key, value) in SubtitleRenderConfig.propertyUpdates(for: params) {
            guard appliedSubtitleProperties[key] != value else { continue }
            setPropertyString(key, value)
            appliedSubtitleProperties[key] = value
        }
    }
}

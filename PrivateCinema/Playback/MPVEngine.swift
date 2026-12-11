import AppKit
import Foundation
import Libmpv
import QuartzCore
final class MPVEngine: @unchecked Sendable {
    private static let textSubtitleCodecs: Set<String> = [
        "ass", "ssa", "subrip", "srt", "webvtt", "mov_text", "text", "sami", "microdvd", "ttml", "eia_608"
    ]
    private final class WakeupBridge: @unchecked Sendable {
        weak var engine: MPVEngine?
        init(_ engine: MPVEngine) { self.engine = engine }
    }

    private static let queueKey = DispatchSpecificKey<UUID>()
    private let queueID = UUID()
    private let queue = DispatchQueue(label: "vesper.mpv.engine", qos: .userInitiated)
    private let metalLayerRawPointer: Int64

    // All mutable fields below are accessed exclusively on `queue`
    private var mpv: OpaquePointer?
    private var wakeupBridge: WakeupBridge?
    private var initializedHDRPassthrough = true
    private var desiredHDRPassthrough = true
    private var desiredBufferMB = 512
    private var desiredVolume = 100.0
    private var desiredMuted = false
    private var desiredSubScale = 1.0
    private var desiredSubPosition = "100"
    private var desiredSubFont = "PingFang SC"
    private var desiredSubOverride = "no"
    private var transition = PlaybackLogic.LoadTransitionState()
    private var endedState = false
    private var failureState: String?
    private var logBuffer: [String] = []
    private enum ObservedProperty: UInt64 {
        case tracks = 1
        case layout
    }

    private var cachedTracks: [MPVMetalSurface.TrackSnapshot]?
    private var lastDiagnosticsRead: ContinuousClock.Instant?
    private var cachedChapters: [PlaybackLogic.Chapter] = []
    private var chaptersLoaded = false
    private var onVideoLayoutChanged: (@Sendable (MPVMetalSurface.VideoLayout?) -> Void)?
    private var lastReportedLayout: MPVMetalSurface.VideoLayout?

    init(metalLayerPointer: Int64) {
        self.metalLayerRawPointer = metalLayerPointer
        queue.setSpecific(key: Self.queueKey, value: queueID)
    }

    func setVideoLayoutHandler(_ handler: @escaping @Sendable (MPVMetalSurface.VideoLayout?) -> Void) {
        queue.async { [weak self] in
            self?.onVideoLayoutChanged = handler
        }
    }

    deinit {
        shutdown()
    }

    func configureInitialPreferences(
        hdrPassthrough: Bool,
        bufferMB: Int,
        volume: Double,
        muted: Bool,
        subtitleScale: Double
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            self.desiredHDRPassthrough = hdrPassthrough
            self.desiredBufferMB = bufferMB
            self.desiredVolume = volume
            self.desiredMuted = muted
            self.desiredSubScale = subtitleScale
            if self.mpv != nil {
                self.applyBufferOptions(bufferMB)
            }
        }
    }

    func setHDRPassthroughPreference(_ enabled: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            // Per MPVKit/mpv: never mutate `target-colorspace-hint` mid-playback; apply cleanly on next mpv init.
            self.desiredHDRPassthrough = enabled
        }
    }

    func load(url: URL, authorization: String?, proxyURL: String?, position: Double) {
        queue.async { [weak self] in
            guard let self else { return }
            if self.mpv != nil && self.initializedHDRPassthrough != self.desiredHDRPassthrough {
                self.teardownMPV()
            }
            guard self.ensureMPVInitialized() else { return }

            self.discardPendingEvents()
            self.transition.beginLoad()
            self.endedState = false
            self.failureState = nil
            self.cachedTracks = nil
            self.lastDiagnosticsRead = nil
            self.cachedChapters = []
            self.chaptersLoaded = false
            self.reportVideoLayout(nil)

            self.setHTTPHeaders(authorization)
            self.setPropertyString("http-proxy", proxyURL ?? "")
            self.setPropertyString("volume", String(self.desiredVolume))
            self.setPropertyString("mute", self.desiredMuted ? "yes" : "no")
            self.setPropertyString("sub-scale", String(self.desiredSubScale))
            self.setPropertyString("sub-ass-override", self.desiredSubOverride)
            self.setPropertyString("sub-pos", self.desiredSubPosition)
            self.setPropertyString("sub-font", self.desiredSubFont)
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
                    if let val = Double(arguments[2]) { self.desiredSubScale = val }
                case "sub-pos":
                    self.desiredSubPosition = arguments[2]
                case "sub-font":
                    self.desiredSubFont = arguments[2]
                case "sub-ass-override":
                    self.desiredSubOverride = arguments[2]
                default:
                    break
                }
            }
            guard self.mpv != nil else { return }
            if arguments.first == "stop" {
                self.transition.reset()
                self.endedState = false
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

    func selectExternalSubtitle(path: String, title: String, language: String?, select: Bool = true,
                                completion: @escaping @Sendable (Bool) -> Void) {
        queue.async { [weak self] in
            guard let self, self.mpv != nil else {
                completion(false)
                return
            }
            let count = Int(self.getPropertyString("track-list/count") ?? "") ?? 0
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

    func removeExternalSubtitle(path: String) {
        queue.async { [weak self] in
            guard let self, self.mpv != nil else { return }
            let count = Int(self.getPropertyString("track-list/count") ?? "") ?? 0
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
            let pausedForCache = playingFile && self.getPropertyString("paused-for-cache") == "yes"
            let position = playingFile ? self.getPropertyString("time-pos").flatMap(Double.init) : nil
            if playingFile && !self.transition.videoReady {
                let hasVideoTrack = self.getPropertyString("vid") != "no"
                    && (self.getPropertyString("current-tracks/video/id") != nil || self.getPropertyString("video-params/w") != nil)
                let voConfigured = self.getPropertyString("vo-configured") == "yes"
                let seeking = self.getPropertyString("seeking") == "yes"
                let coreIdle = self.getPropertyString("core-idle") == "yes"
                let becameReady = self.transition.evaluateVideoReady(
                    hasVideoTrack: hasVideoTrack,
                    voConfigured: voConfigured,
                    seeking: seeking,
                    pausedForCache: pausedForCache,
                    coreIdle: coreIdle,
                    paused: self.getPropertyString("pause") == "yes",
                    position: position,
                    nowSeconds: ProcessInfo.processInfo.systemUptime
                )
                if becameReady {
                    self.refreshVideoLayout()
                }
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
                if self.lastDiagnosticsRead.map({ $0.duration(to: now) >= .seconds(1) }) ?? true {
                    diagnostics = self.readDiagnostics(pausedForCache: pausedForCache)
                    self.lastDiagnosticsRead = now
                }
            }

            completion(MPVMetalSurface.Snapshot(
                loaded: self.transition.fileLoaded,
                videoReady: self.transition.videoReady,
                ended: self.endedState,
                failure: self.failureState,
                paused: !playingFile || self.getPropertyString("pause") == "yes",
                pausedForCache: pausedForCache,
                position: position,
                duration: playingFile ? self.getPropertyString("duration").flatMap(Double.init) : nil,
                cacheTime: playingFile ? self.getPropertyString("demuxer-cache-time").flatMap(Double.init) : nil,
                cacheDuration: playingFile ? self.getPropertyString("demuxer-cache-duration").flatMap(Double.init) : nil,
                tracks: self.cachedTracks ?? [],
                chapters: self.cachedChapters,
                diagnostics: diagnostics,
                decoderDroppedFrames: playingFile ? self.getPropertyString("decoder-frame-drop-count") : nil,
                voDroppedFrames: playingFile ? self.getPropertyString("frame-drop-count") : nil,
                logMessages: logs
            ))
        }
    }

    private func readTracks() -> [MPVMetalSurface.TrackSnapshot] {
        let count = Int(getPropertyString("track-list/count") ?? "") ?? 0
        var tracks: [MPVMetalSurface.TrackSnapshot] = []
        tracks.reserveCapacity(count)
        for index in 0..<count {
            let base = "track-list/\(index)/"
            guard let type = getPropertyString(base + "type"), type == "audio" || type == "sub",
                  let id = getPropertyString(base + "id") else { continue }
            tracks.append(MPVMetalSurface.TrackSnapshot(
                id: id,
                type: type,
                title: getPropertyString(base + "title"),
                language: getPropertyString(base + "lang"),
                codec: getPropertyString(base + "codec"),
                channels: getPropertyString(base + "demux-channel-count").flatMap(Int.init),
                isDefault: getPropertyString(base + "default") == "yes",
                isForced: getPropertyString(base + "forced") == "yes",
                isSDH: getPropertyString(base + "hearing-impaired") == "yes",
                selected: getPropertyString(base + "selected") == "yes",
                externalFilename: getPropertyString(base + "external-filename")
            ))
        }
        return tracks
    }

    private func readDiagnostics(pausedForCache: Bool) -> MPVMetalSurface.DiagnosticSnapshot {
        let activeCodec = cachedTracks?.first { $0.type == "sub" && $0.selected }?.codec
        let hasActiveTextSubtitle = activeCodec.map(Self.textSubtitleCodecs.contains) == true && transition.videoReady && !pausedForCache
            ? !(getPropertyString("sub-text") ?? "").isEmpty : nil
        return MPVMetalSurface.DiagnosticSnapshot(
            hwdecCurrent: getPropertyString("hwdec-current"),
            videoCodec: getPropertyString("video-codec"),
            width: getPropertyString("video-params/w"),
            height: getPropertyString("video-params/h"),
            containerFPS: getPropertyString("container-fps").flatMap(Double.init),
            actualFPS: getPropertyString("estimated-vf-fps").flatMap(Double.init),
            pixelFormat: getPropertyString("video-params/pixelformat"),
            primaries: getPropertyString("video-params/primaries"),
            gamma: getPropertyString("video-params/gamma"),
            sigPeak: getPropertyString("video-params/sig-peak").flatMap(Double.init),
            audioCodec: getPropertyString("audio-codec-name"),
            audioInChannels: getPropertyString("audio-params/channels")
                ?? getPropertyString("audio-params/channel-count").map { "\($0)ch" },
            audioInRate: getPropertyString("audio-params/samplerate"),
            audioOutputDriver: getPropertyString("current-ao"),
            audioOutChannels: getPropertyString("audio-out-params/channels")
                ?? getPropertyString("audio-out-params/channel-count").map { "\($0)ch" },
            audioOutRate: getPropertyString("audio-out-params/samplerate"),
            avSync: getPropertyString("avsync").flatMap(Double.init),
            hasActiveTextSubtitle: hasActiveTextSubtitle
        )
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

    // MARK: - Private Engine Queue Implementation

    private func ensureMPVInitialized() -> Bool {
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

        // Hardware decode: zero-copy VideoToolbox with automatic CPU fallback (Hi10P, etc.)
        mpv_set_option_string(handle, "hwdec", "videotoolbox")
        mpv_set_option_string(handle, "hwdec-software-fallback", "yes")

        // HDR / EDR + Dolby Vision reshaping (set once at init, never mutated at runtime)
        initializedHDRPassthrough = desiredHDRPassthrough
        mpv_set_option_string(handle, "target-colorspace-hint", desiredHDRPassthrough ? "yes" : "no")
        mpv_set_option_string(handle, "tone-mapping", "auto")
        mpv_set_option_string(handle, "hdr-compute-peak", "auto")

        // ProMotion 120Hz VSync stability + lock original movie aspect ratio + lossless audio + pitch preservation
        mpv_set_option_string(handle, "video-sync", "audio")
        mpv_set_option_string(handle, "keepaspect", "yes")
        mpv_set_option_string(handle, "panscan", "0")
        // mpv 0.41.0 can leave a CoreAudio listener registered after AO init fails
        // (mpv-player/mpv#18383). Use only AVFoundation until the bundled libmpv has the fix.
        mpv_set_option_string(handle, "ao", "avfoundation")
        mpv_set_option_string(handle, "audio-channels", "auto-safe")
        mpv_set_option_string(handle, "audio-pitch-correction", "yes")

        // Subtitles: preserve ASS embedded fonts & original styling + fast macOS CJK fallback.
        // Keep subtitles inside the active movie picture so aspect-fit layer centering never clips them.
        mpv_set_option_string(handle, "embeddedfonts", "yes")
        mpv_set_option_string(handle, "sub-ass-override", "no")
        mpv_set_option_string(handle, "sub-use-margins", "no")
        mpv_set_option_string(handle, "sub-ass-force-margins", "no")
        mpv_set_option_string(handle, "sub-font", "PingFang SC")
        mpv_set_option_string(handle, "sub-auto", "exact")
        mpv_set_option_string(handle, "slang", "chi,zho,zh,eng,en")

        // Smooth RAM playback buffer + accurate seeking + redirect-safe streaming
        mpv_set_option_string(handle, "cache", "yes")
        mpv_set_option_string(handle, "demuxer-readahead-secs", "60")
        mpv_set_option_string(handle, "hr-seek", "yes")
        mpv_set_option_string(handle, "hr-seek-framedrop", "yes")
        mpv_set_option_string(handle, "keep-open", "no")
        mpv_set_option_string(handle, "input-default-bindings", "no")
        mpv_set_option_string(handle, "osc", "no")
        mpv_set_option_string(handle, "ytdl", "no")
        mpv_set_option_string(handle, "network-timeout", "15")
        mpv_set_option_string(handle, "tls-verify", "yes")
        mpv_set_option_string(handle, "stream-lavf-o", "max_redirects=0,reconnect=1,reconnect_on_network_error=1,reconnect_streamed=1,reconnect_delay_max=4,reconnect_max_retries=2")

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

        for property in ["track-list", "aid", "sid"] {
            mpv_observe_property(handle, ObservedProperty.tracks.rawValue, property, MPV_FORMAT_NONE)
        }
        mpv_observe_property(handle, ObservedProperty.layout.rawValue, "osd-dimensions", MPV_FORMAT_NONE)

        mpv = handle
        applyBufferOptions(desiredBufferMB)
        return true
    }

    private func teardownMPV() {
        guard let handle = mpv else { return }
        mpv_set_wakeup_callback(handle, nil, nil)
        mpv = nil
        mpv_terminate_destroy(handle)
        wakeupBridge = nil
        transition.reset()
        endedState = false
        cachedTracks = nil
        lastDiagnosticsRead = nil
        cachedChapters = []
        chaptersLoaded = false
        reportVideoLayout(nil)
    }

    private func applyBufferOptions(_ bufferMB: Int) {
        let clamped = max(bufferMB, 64)
        let backMB = max(clamped / 4, 32)
        setPropertyString("demuxer-max-bytes", "\(clamped)MiB")
        setPropertyString("demuxer-max-back-bytes", "\(backMB)MiB")
    }

    private func setHTTPHeaders(_ authorization: String?) {
        guard let mpv else { return }
        if let authorization, !authorization.isEmpty {
            let line = "Authorization: \(authorization)"
            line.withCString { cstr in
                var entry = mpv_node()
                entry.format = MPV_FORMAT_STRING
                entry.u.string = UnsafeMutablePointer(mutating: cstr)
                withUnsafeMutablePointer(to: &entry) { entryPtr in
                    var list = mpv_node_list(num: 1, values: entryPtr, keys: nil)
                    withUnsafeMutablePointer(to: &list) { listPtr in
                        var root = mpv_node()
                        root.format = MPV_FORMAT_NODE_ARRAY
                        root.u.list = listPtr
                        mpv_set_property(mpv, "http-header-fields", MPV_FORMAT_NODE, &root)
                    }
                }
            }
        } else {
            var list = mpv_node_list(num: 0, values: nil, keys: nil)
            withUnsafeMutablePointer(to: &list) { listPtr in
                var root = mpv_node()
                root.format = MPV_FORMAT_NODE_ARRAY
                root.u.list = listPtr
                mpv_set_property(mpv, "http-header-fields", MPV_FORMAT_NODE, &root)
            }
        }
    }

    private func setPropertyString(_ name: String, _ value: String) {
        guard let mpv else { return }
        mpv_set_property_string(mpv, name, value)
    }

    private func getPropertyString(_ name: String) -> String? {
        guard let mpv, let raw = mpv_get_property_string(mpv, name) else { return nil }
        defer { mpv_free(raw) }
        return String(cString: raw)
    }

    @discardableResult
    private func runCommand(_ arguments: [String]) -> Int32 {
        guard let mpv, !arguments.isEmpty else { return 0 }
        var cStrings: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) }
        cStrings.append(nil)
        defer {
            for ptr in cStrings where ptr != nil {
                free(ptr)
            }
        }
        return cStrings.withUnsafeMutableBufferPointer { buf in
            let constPtr = UnsafeMutableRawPointer(buf.baseAddress)?.assumingMemoryBound(to: UnsafePointer<CChar>?.self)
            return mpv_command(mpv, constPtr)
        }
    }

    private func discardPendingEvents() {
        guard let mpv else { return }
        while true {
            guard let event = mpv_wait_event(mpv, 0) else { break }
            if event.pointee.event_id == MPV_EVENT_NONE { break }
            if event.pointee.event_id == MPV_EVENT_SHUTDOWN {
                teardownMPV()
                return
            }
        }
    }

    private func drainEvents() {
        guard let mpv else { return }
        while true {
            guard let event = mpv_wait_event(mpv, 0) else { break }
            let id = event.pointee.event_id
            if id == MPV_EVENT_NONE { break }
            switch id {
            case MPV_EVENT_LOG_MESSAGE:
                if let data = event.pointee.data {
                    let msg = data.assumingMemoryBound(to: mpv_event_log_message.self).pointee
                    let prefix = msg.prefix.map { String(cString: $0) } ?? "mpv"
                    let level = msg.level.map { String(cString: $0) } ?? "warn"
                    let text = (msg.text.map { String(cString: $0) } ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty && logBuffer.count < 128 {
                        logBuffer.append("[\(prefix)/\(level)] \(text)")
                    }
                }
            case MPV_EVENT_START_FILE:
                let entryID = event.pointee.data?
                    .assumingMemoryBound(to: mpv_event_start_file.self).pointee.playlist_entry_id ?? 0
                transition.handleStartFile(playlistEntryID: entryID)
            case MPV_EVENT_FILE_LOADED:
                if transition.handleFileLoaded() {
                    cachedTracks = nil
                    chaptersLoaded = false
                    lastDiagnosticsRead = nil
                    refreshVideoLayout()
                }
            case MPV_EVENT_VIDEO_RECONFIG:
                if transition.handleVideoReconfig() {
                    lastDiagnosticsRead = nil
                    refreshVideoLayout()
                }
            case MPV_EVENT_AUDIO_RECONFIG:
                if !transition.awaitingStartFile {
                    lastDiagnosticsRead = nil
                }
            case MPV_EVENT_PROPERTY_CHANGE:
                switch ObservedProperty(rawValue: event.pointee.reply_userdata) {
                case .tracks:
                    if !transition.awaitingStartFile {
                        cachedTracks = nil
                        lastDiagnosticsRead = nil
                    }
                case .layout:
                    if transition.fileLoaded { refreshVideoLayout() }
                case nil:
                    break
                }
            case MPV_EVENT_PLAYBACK_RESTART:
                if transition.handlePlaybackRestart() {
                    refreshVideoLayout()
                }
            case MPV_EVENT_END_FILE:
                if let data = event.pointee.data {
                    let end = data.assumingMemoryBound(to: mpv_event_end_file.self).pointee
                    guard transition.matchesActiveFile(playlistEntryID: end.playlist_entry_id) else { break }
                    if end.reason == MPV_END_FILE_REASON_EOF {
                        endedState = true
                    } else if end.reason == MPV_END_FILE_REASON_ERROR {
                        failureState = mpv_error_string(end.error).map { String(cString: $0) } ?? "播放失败"
                    }
                }
            case MPV_EVENT_SHUTDOWN:
                teardownMPV()
                return
            default:
                break
            }
        }
    }

    private func refreshVideoLayout() {
        guard mpv != nil else { return }
        let w = getPropertyString("osd-dimensions/w").flatMap(Double.init)
            ?? getPropertyString("osd-width").flatMap(Double.init)
            ?? 0
        let h = getPropertyString("osd-dimensions/h").flatMap(Double.init)
            ?? getPropertyString("osd-height").flatMap(Double.init)
            ?? 0
        let aspect = getPropertyString("video-out-params/aspect").flatMap(Double.init)
            ?? getPropertyString("video-params/aspect").flatMap(Double.init)
        let hasValidAspect = aspect.map { $0 > 0.1 } ?? false
        guard (w > 1 && h > 1) || hasValidAspect else {
            return
        }
        let ml = getPropertyString("osd-dimensions/ml").flatMap(Double.init) ?? 0
        let mr = getPropertyString("osd-dimensions/mr").flatMap(Double.init) ?? 0
        let mt = getPropertyString("osd-dimensions/mt").flatMap(Double.init) ?? 0
        let mb = getPropertyString("osd-dimensions/mb").flatMap(Double.init) ?? 0
        let layout = MPVMetalSurface.VideoLayout(
            drawableWidth: w,
            drawableHeight: h,
            marginLeft: ml,
            marginRight: mr,
            marginTop: mt,
            marginBottom: mb,
            aspect: aspect
        )
        reportVideoLayout(layout)
    }

    private func reportVideoLayout(_ layout: MPVMetalSurface.VideoLayout?) {
        guard layout != lastReportedLayout else { return }
        lastReportedLayout = layout
        onVideoLayoutChanged?(layout)
    }

    private func readChapters() -> [PlaybackLogic.Chapter] {
        let count = Int(getPropertyString("chapter-list/count") ?? "") ?? 0
        guard count > 0 else { return [] }
        var output: [PlaybackLogic.Chapter] = []
        output.reserveCapacity(count)
        for index in 0..<count {
            guard let start = getPropertyString("chapter-list/\(index)/time").flatMap(Double.init),
                  start.isFinite, start >= 0 else { continue }
            let rawTitle = getPropertyString("chapter-list/\(index)/title")?.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = (rawTitle.flatMap { $0.isEmpty ? nil : $0 }) ?? "章节 \(index + 1)"
            output.append(PlaybackLogic.Chapter(index: index, title: title, startTime: start))
        }
        return output
    }
}

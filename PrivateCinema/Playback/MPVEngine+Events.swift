import Foundation
import Libmpv

extension MPVEngine {
    func readCacheWindow() -> PlaybackTuning.CacheWindow? {
        guard let pos = getPropertyDouble("time-pos"), pos.isFinite else { return nil }
        let cacheEnd = getPropertyDouble("demuxer-cache-time")
            ?? getPropertyDouble("demuxer-cache-duration").map { pos + $0 }
        guard let end = cacheEnd, end.isFinite else { return nil }
        let backStart = getPropertyDouble("demuxer-cache-state/seekable-ranges/0/start")
            ?? max(pos - 15, 0)
        let safeStart = backStart.isFinite ? min(backStart, pos) : max(pos - 15, 0)
        let safeEnd = max(end, pos)
        guard safeEnd > safeStart else { return nil }
        return PlaybackTuning.CacheWindow(start: safeStart, end: safeEnd)
    }

    func dispatchAsyncSeek(_ decision: PlaybackTuning.SeekDecision, token: UInt64) {
        let targetStr = String(format: "%.3f", decision.target)
        let status = runCommandAsync(
            ["seek", targetStr, decision.precision.rawValue],
            replyUserdata: Self.asyncSeekReplyBase | (token & 0x0000_FFFF_FFFF_FFFF)
        )
        if status < 0 {
            if let next = seekCoalescer.completeInFlight() {
                dispatchAsyncSeek(next, token: seekCoalescer.revision)
            }
        }
    }

    func applyRuntimeDolbyVisionGuardIfNeeded() {
        guard !appliedRuntimeDVOverride, mpv != nil, transition.fileLoaded else { return }
        let dvProfile = getPropertyInt64("current-tracks/video/dolby-vision-profile").map(Int.init)
        let colorMatrix = getPropertyString("video-params/colormatrix")
        let hwdecCurrent = getPropertyString("hwdec-current")
        if let overrideHWDec = ColorPipeline.runtimeHWDecOverrideIfNeeded(
            mode: desiredDolbyVisionMode,
            currentHWDec: hwdecCurrent,
            dolbyVisionProfile: dvProfile,
            colorMatrix: colorMatrix
        ) {
            appliedRuntimeDVOverride = true
            setPropertyString("hwdec", overrideHWDec)
            lastDiagnosticsRead = nil
            DiagnosticLog.log(
                .info,
                .render,
                "Dolby Vision Profile \(dvProfile.map(String.init) ?? "5") detected (matrix=\(colorMatrix ?? "unknown")); switched hwdec to \(overrideHWDec) to prevent purple/green tint"
            )
        }
    }

    func evaluateReadyStateIfNeeded(pausedForCache: Bool, seeking: Bool, position: Double?) {
        guard transition.fileLoaded, !endedState, failureState == nil, !transition.videoReady else { return }
        let hasVideoTrack = getPropertyString("vid") != "no"
            && (getPropertyString("current-tracks/video/id") != nil || getPropertyInt64("video-params/w") != nil)
        let voConfigured = getPropertyFlag("vo-configured") == true
        let coreIdle = getPropertyFlag("core-idle") == true
        let paused = getPropertyFlag("pause") == true
        let becameReady = transition.evaluateVideoReady(
            hasVideoTrack: hasVideoTrack,
            voConfigured: voConfigured,
            seeking: seeking,
            pausedForCache: pausedForCache,
            coreIdle: coreIdle,
            paused: paused,
            position: position,
            nowSeconds: ProcessInfo.processInfo.systemUptime
        )
        if becameReady {
            refreshVideoLayout()
            onVideoReadyChanged?()
        }
    }

    func readTracks() -> [MPVMetalSurface.TrackSnapshot] {
        let count = Int(getPropertyInt64("track-list/count") ?? 0)
        let activeSID = getPropertyString("sid")
        let activeSecondarySID = getPropertyString("secondary-sid")
        var tracks: [MPVMetalSurface.TrackSnapshot] = []
        tracks.reserveCapacity(count)
        for index in 0..<count {
            let base = "track-list/\(index)/"
            guard let type = getPropertyString(base + "type"), type == "audio" || type == "sub",
                  let id = getPropertyString(base + "id") else { continue }
            let isSub = type == "sub"
            let rawSelected = getPropertyFlag(base + "selected") == true
            let primarySelected: Bool
            let secondarySelected: Bool
            if isSub {
                if let activeSID, activeSID != "no", activeSID != "auto" {
                    primarySelected = (id == activeSID)
                } else {
                    primarySelected = rawSelected && (id != activeSecondarySID)
                }
                secondarySelected = (activeSecondarySID != nil && activeSecondarySID != "no" && id == activeSecondarySID)
            } else {
                primarySelected = rawSelected
                secondarySelected = false
            }
            tracks.append(MPVMetalSurface.TrackSnapshot(
                id: id,
                type: type,
                title: getPropertyString(base + "title"),
                language: getPropertyString(base + "lang"),
                codec: getPropertyString(base + "codec"),
                channels: getPropertyInt64(base + "demux-channel-count").map(Int.init),
                isDefault: getPropertyFlag(base + "default") == true,
                isForced: getPropertyFlag(base + "forced") == true,
                isSDH: getPropertyFlag(base + "hearing-impaired") == true,
                selected: primarySelected,
                secondarySelected: secondarySelected,
                externalFilename: getPropertyString(base + "external-filename")
            ))
        }
        return tracks
    }

    func readDiagnostics(pausedForCache: Bool) -> MPVMetalSurface.DiagnosticSnapshot {
        let activeCodec = cachedTracks?.first { $0.type == "sub" && $0.selected }?.codec
        let hasActiveTextSubtitle = activeCodec.map(Self.textSubtitleCodecs.contains) == true
            && transition.videoReady && !pausedForCache
            ? !(getPropertyString("sub-text") ?? "").isEmpty : nil
        return MPVMetalSurface.DiagnosticSnapshot(
            hwdecCurrent: getPropertyString("hwdec-current"),
            videoCodec: getPropertyString("video-codec"),
            width: getPropertyInt64("video-params/w").map(String.init),
            height: getPropertyInt64("video-params/h").map(String.init),
            containerFPS: getPropertyDouble("container-fps"),
            actualFPS: getPropertyDouble("estimated-vf-fps"),
            pixelFormat: getPropertyString("video-params/pixelformat"),
            primaries: getPropertyString("video-params/primaries"),
            gamma: getPropertyString("video-params/gamma"),
            colorMatrix: getPropertyString("video-params/colormatrix"),
            dolbyVisionProfile: getPropertyInt64("current-tracks/video/dolby-vision-profile").map(Int.init),
            hdrHintEnabled: initializedHDRHintEnabled,
            sigPeak: getPropertyDouble("video-params/sig-peak"),
            audioCodec: getPropertyString("audio-codec-name"),
            audioInChannels: getPropertyString("audio-params/channels")
                ?? getPropertyInt64("audio-params/channel-count").map { "\($0)ch" },
            audioInRate: getPropertyInt64("audio-params/samplerate").map(String.init),
            audioOutputDriver: getPropertyString("current-ao"),
            audioOutChannels: getPropertyString("audio-out-params/channels")
                ?? getPropertyInt64("audio-out-params/channel-count").map { "\($0)ch" },
            audioOutRate: getPropertyInt64("audio-out-params/samplerate").map(String.init),
            avSync: getPropertyDouble("avsync"),
            hasActiveTextSubtitle: hasActiveTextSubtitle
        )
    }

    func setHTTPHeaders(_ authorization: String?) {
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

    func setPropertyString(_ name: String, _ value: String) {
        guard let mpv else { return }
        mpv_set_property_string(mpv, name, value)
    }

    func getPropertyString(_ name: String) -> String? {
        guard let mpv, let raw = mpv_get_property_string(mpv, name) else { return nil }
        defer { mpv_free(raw) }
        return String(cString: raw)
    }

    func getPropertyDouble(_ name: String) -> Double? {
        guard let mpv else { return nil }
        var value: Double = 0
        guard mpv_get_property(mpv, name, MPV_FORMAT_DOUBLE, &value) >= 0, value.isFinite else { return nil }
        return value
    }

    func getPropertyInt64(_ name: String) -> Int64? {
        guard let mpv else { return nil }
        var value: Int64 = 0
        guard mpv_get_property(mpv, name, MPV_FORMAT_INT64, &value) >= 0 else { return nil }
        return value
    }

    func getPropertyFlag(_ name: String) -> Bool? {
        guard let mpv else { return nil }
        var value: Int32 = 0
        guard mpv_get_property(mpv, name, MPV_FORMAT_FLAG, &value) >= 0 else { return nil }
        return value != 0
    }

    @discardableResult
    func runCommand(_ arguments: [String]) -> Int32 {
        guard let mpv, !arguments.isEmpty else { return 0 }
        var cStrings: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) }
        cStrings.append(nil)
        defer {
            for ptr in cStrings where ptr != nil { free(ptr) }
        }
        return cStrings.withUnsafeMutableBufferPointer { buf in
            let constPtr = UnsafeMutableRawPointer(buf.baseAddress)?.assumingMemoryBound(to: UnsafePointer<CChar>?.self)
            return mpv_command(mpv, constPtr)
        }
    }

    @discardableResult
    func runCommandAsync(_ arguments: [String], replyUserdata: UInt64) -> Int32 {
        guard let mpv, !arguments.isEmpty else { return 0 }
        var cStrings: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) }
        cStrings.append(nil)
        defer {
            for ptr in cStrings where ptr != nil { free(ptr) }
        }
        return cStrings.withUnsafeMutableBufferPointer { buf in
            let constPtr = UnsafeMutableRawPointer(buf.baseAddress)?.assumingMemoryBound(to: UnsafePointer<CChar>?.self)
            return mpv_command_async(mpv, replyUserdata, constPtr)
        }
    }

    func discardPendingEvents() {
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

    func drainEvents() {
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
            case MPV_EVENT_COMMAND_REPLY:
                if (event.pointee.reply_userdata & 0xFFFF_0000_0000_0000) == Self.asyncSeekReplyBase {
                    if let next = seekCoalescer.completeInFlight() {
                        dispatchAsyncSeek(next, token: seekCoalescer.revision)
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
                    applyRuntimeDolbyVisionGuardIfNeeded()
                    refreshVideoLayout()
                }
            case MPV_EVENT_VIDEO_RECONFIG:
                if transition.handleVideoReconfig() {
                    lastDiagnosticsRead = nil
                    applyRuntimeDolbyVisionGuardIfNeeded()
                    refreshVideoLayout()
                    evaluateReadyStateIfNeeded(
                        pausedForCache: getPropertyFlag("paused-for-cache") == true,
                        seeking: getPropertyFlag("seeking") == true,
                        position: getPropertyDouble("time-pos")
                    )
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
                    evaluateReadyStateIfNeeded(
                        pausedForCache: getPropertyFlag("paused-for-cache") == true,
                        seeking: getPropertyFlag("seeking") == true,
                        position: getPropertyDouble("time-pos")
                    )
                }
                if seekCoalescer.inFlight, let next = seekCoalescer.completeInFlight() {
                    dispatchAsyncSeek(next, token: seekCoalescer.revision)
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

    func refreshVideoLayout() {
        guard mpv != nil else { return }
        let w = getPropertyDouble("osd-dimensions/w") ?? getPropertyDouble("osd-width") ?? 0
        let h = getPropertyDouble("osd-dimensions/h") ?? getPropertyDouble("osd-height") ?? 0
        let aspect = getPropertyDouble("video-out-params/aspect") ?? getPropertyDouble("video-params/aspect")
        let hasValidAspect = aspect.map { $0 > 0.1 } ?? false
        guard (w > 1 && h > 1) || hasValidAspect else { return }
        let layout = MPVMetalSurface.VideoLayout(
            drawableWidth: w,
            drawableHeight: h,
            marginLeft: getPropertyDouble("osd-dimensions/ml") ?? 0,
            marginRight: getPropertyDouble("osd-dimensions/mr") ?? 0,
            marginTop: getPropertyDouble("osd-dimensions/mt") ?? 0,
            marginBottom: getPropertyDouble("osd-dimensions/mb") ?? 0,
            aspect: aspect
        )
        reportVideoLayout(layout)
    }

    func reportVideoLayout(_ layout: MPVMetalSurface.VideoLayout?) {
        guard layout != lastReportedLayout else { return }
        lastReportedLayout = layout
        onVideoLayoutChanged?(layout)
    }

    func readChapters() -> [PlaybackLogic.Chapter] {
        let count = Int(getPropertyInt64("chapter-list/count") ?? 0)
        guard count > 0 else { return [] }
        var output: [PlaybackLogic.Chapter] = []
        output.reserveCapacity(count)
        for index in 0..<count {
            guard let start = getPropertyDouble("chapter-list/\(index)/time"),
                  start.isFinite, start >= 0 else { continue }
            let rawTitle = getPropertyString("chapter-list/\(index)/title")?.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = (rawTitle.flatMap { $0.isEmpty ? nil : $0 }) ?? "章节 \(index + 1)"
            output.append(PlaybackLogic.Chapter(index: index, title: title, startTime: start))
        }
        return output
    }
}

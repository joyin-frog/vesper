import Foundation
import SwiftUI
extension PlaybackSession {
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
        #if os(iOS)
        if !shouldPause {
            wasPlayingBeforeInterruption = false
            iosAudioSession.activateIfNeeded()
        }
        #endif
        surface.dispatchCommand(["set", "pause", shouldPause ? "yes" : "no"])
        if paused != shouldPause {
            paused = shouldPause
        }
        updateSleepAssertion()
        syncSystemMedia(force: true)
    }
    func seek(_ seconds: Double, intent: PlaybackTuning.SeekIntent = .interactive) {
        pendingSkipTask?.cancel()
        pendingSkipTask = nil
        guard seconds.isFinite, seconds >= 0 else { return }
        let clamped = duration > 0 ? min(seconds, duration) : seconds
        seekRevision &+= 1
        let revision = seekRevision
        position = clamped
        pendingSeekTarget = (clamped, Date().addingTimeInterval(2.5))
        surface.seek(to: clamped, durationHint: duration, intent: intent, revision: revision)
        syncSystemMedia(force: true)
    }

    func scrubPreview(_ seconds: Double) {
        guard let request = current, request.url.isFileURL,
              seconds.isFinite, seconds >= 0 else { return }
        let now = ContinuousClock.now
        if let last = lastScrubPreviewTime,
           last.duration(to: now) < .milliseconds(Int(PlaybackTuning.liveScrubPreviewIntervalSeconds * 1000)) {
            return
        }
        lastScrubPreviewTime = now
        let clamped = duration > 0 ? min(seconds, duration) : seconds
        seekRevision &+= 1
        surface.seek(to: clamped, durationHint: duration, intent: .scrubPreview, revision: seekRevision)
    }

    func skip(_ seconds: Double) {
        guard seconds.isFinite else { return }
        let estimated = max(0, position + seconds)
        let clamped = duration > 0 ? min(estimated, duration) : estimated
        position = clamped
        seekRevision &+= 1
        let revision = seekRevision
        pendingSeekTarget = (clamped, Date().addingTimeInterval(2.5))
        syncSystemMedia(force: true)

        pendingSkipTask?.cancel()
        pendingSkipTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(PlaybackTuning.rapidSkipCoalesceMs))
            guard !Task.isCancelled, let self, self.seekRevision == revision else { return }
            self.pendingSkipTask = nil
            self.surface.seek(to: clamped, durationHint: self.duration, intent: .interactive, revision: revision)
        }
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
        seek(chapter.startTime, intent: .precise)
    }

    var currentChapter: PlaybackLogic.Chapter? {
        PlaybackLogic.currentChapter(at: position, in: chapters)
    }

    func skipActiveSegment() {
        guard let segment = activeSkipSegment else { return }
        handleSegment(segment, automatic: false)
    }

    func dismissActiveSegment() {
        guard let segment = activeSkipSegment else { return }
        dismissedSkipSegments.insert(skipSegmentKey(segment))
        activeSkipSegment = nil
    }

    func selectAudioTrack(_ id: String, rememberForSeries: Bool) {
        surface.dispatchCommand(["set", "aid", id])
        if rememberForSeries, let seriesID = current?.item?.seriesId,
           let matched = lastAudioCandidates.first(where: { $0.id == id }) {
            updateSeriesTrackPreference(for: seriesID) { pref in
                pref.audioLanguage = matched.language
                pref.audioTitle = matched.title
            }
        }
    }

    func selectSubtitleTrack(_ id: String, rememberForSeries: Bool) {
        if rememberForSeries { manualSubtitleSelection = true; cachedSubtitleTask?.cancel() }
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

    func rememberSubtitle(_ candidate: TrackSelector.SubtitleCandidate?, disabled: Bool) {
        guard let seriesID = current?.item?.seriesId, disabled || candidate != nil else { return }
        updateSeriesTrackPreference(for: seriesID) { pref in
            pref.subtitleDisabled = disabled
            pref.subtitleLanguage = candidate?.language
            pref.subtitleTitle = candidate?.title
        }
    }

    func cancelSubtitleSelection() {
        subtitleLoadTask?.cancel()
        subtitleLoadTask = nil
        subtitleSelectionID = UUID()
        subtitleNotice = nil
    }

    func resetSubtitleDownloads() {
        cancelSubtitleSelection()
        for path in loadedExternalSubtitles.values {
            try? FileManager.default.removeItem(atPath: path)
        }
        loadedExternalSubtitles.removeAll()
        for file in localSubtitleFiles { try? FileManager.default.removeItem(at: file) }
        localSubtitleFiles.removeAll()
        cachedSubtitleTask?.cancel()
    }

    func applyBufferSettings() {
        surface.setBufferMB(Self.normalizeBufferMB(playbackBufferMB))
    }

    func skipSegmentKey(_ segment: PlaybackLogic.SkipSegment) -> String {
        "\(segment.kind.rawValue)-\(Int(segment.start))-\(Int(segment.end))"
    }

    func seriesTrackPreferences() -> [String: TrackSelector.SeriesTrackPreference] {
        guard let data = defaults.data(forKey: "seriesTrackPrefs") else { return [:] }
        return (try? JSONDecoder().decode([String: TrackSelector.SeriesTrackPreference].self, from: data)) ?? [:]
    }

    func updateSeriesTrackPreference(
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
        manualSubtitleSelection = true
        cachedSubtitleTask?.cancel()
        let selection = subtitleSelectionID
        subtitleNotice = "正在读取字幕…"
        subtitleLoadTask = Task { [weak self] in
            do {
                let file = try await Task.detached(priority: .utility) { try SubtitleTranscoder.normalize(url) }.value
                guard let self, self.subtitleSelectionID == selection, !Task.isCancelled else {
                    if file != url { try? FileManager.default.removeItem(at: file) }
                    return
                }
                if file != url { self.localSubtitleFiles.insert(file) }
                self.surface.selectExternalSubtitle(path: file.path, title: url.deletingPathExtension().lastPathComponent, language: nil) { [weak self] success in
                    Task { @MainActor in
                        guard let self, self.subtitleSelectionID == selection else { return }
                        self.subtitleNotice = success ? nil : "无法读取这个字幕文件。"
                    }
                }
            } catch {
                guard let self, self.subtitleSelectionID == selection else { return }
                self.subtitleNotice = "无法读取这个字幕文件，请检查格式与权限。"
            }
        }
    }

    func setSubtitleOSDShift(_ raised: Bool) {
        let shouldRaise = raised && subtitleSizeCapability != .none
        guard shouldRaise != subtitleOSDRaised else { return }
        subtitleOSDRaised = shouldRaise
        applySubtitlePosition()
    }

    func applySubtitlePosition() {
        surface.updateSubtitleRenderParameters(subtitleRenderParameters)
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

    func applySubtitleScaleSettings() {
        surface.updateSubtitleRenderParameters(subtitleRenderParameters)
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

    func applyAudioOutputSettings() {
        surface.dispatchCommand(["set", "volume", String(volumeLevel)])
        surface.dispatchCommand(["set", "mute", muted ? "yes" : "no"])
    }

    func updateSleepAssertion() {
        let playing = current != nil && !paused && !ended && failure == nil
        sleepPreventer.setActive(playing)
        #if os(iOS)
        iosAudioSession.setIdleTimerDisabled(playing)
        #endif
    }

    func syncSystemMedia(force: Bool = false) {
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

    func handleAudioOutputChanged() {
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

    func handleSystemSleep() {
        guard current != nil, !ended, failure == nil else { return }
        if !paused {
            setPaused(true)
        }
        checkpoint()
        DiagnosticLog.log(.info, .playback, "System sleep detected; paused playback and saved checkpoint")
    }

}

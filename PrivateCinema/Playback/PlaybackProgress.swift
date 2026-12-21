import Foundation
import SwiftUI
extension PlaybackSession {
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

    func startAutoPlayCountdownIfNeeded() {
        guard ended, let following = next, autoPlayNextEpisode,
              !countdownState.cancelledForCurrentEpisode, countdownTask == nil else { return }
        if let client = current?.client, let store = activeStore {
            let policy = store.policy
            Task.detached(priority: .utility) {
                _ = try? await client.playbackInfo(item: following.id, policy: policy, useCache: true)
            }
        }
        startNextEpisodeCountdown { [weak self] in
            guard let self, self.ended, let store = self.activeStore else { return }
            let keepPresented = self.isPresented
            Task { await self.open(following, store: store, presentPlayer: keepPresented, automatic: true) }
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
        controls.resetItem()
        applyItemControls()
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
        pendingSkipTask?.cancel()
        pendingSkipTask = nil
        lastScrubPreviewTime = nil
        videoReady = false
        ended = false
        bufferedProgress = 0
        trickplay.reset()
        cancelAITranslation()
        resetSubtitleDownloads()
        pollingTask?.cancel()
        surface.dispatchCommand(["stop"])
        updateSleepAssertion()
        #if os(iOS)
        wasPlayingBeforeInterruption = false
        iosAudioSession.deactivateIfNeeded()
        #endif
        systemMedia.clear()
    }

    func poll() {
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

    func applySnapshot(_ snapshot: MPVMetalSurface.Snapshot, current: Request) {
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
                if self.next != nil {
                    startAutoPlayCountdownIfNeeded()
                } else if let item = current.item, let series = item.seriesId, let client = current.client {
                    let id = currentID
                    let queue = reportQueue
                    Task { [weak self] in
                        await queue?.value
                        let following = try? await client.nextUp(series: series).first
                        guard let self, self.currentID == id, self.ended else { return }
                        if self.next == nil, let following, following.id != item.id {
                            self.next = following
                            self.startAutoPlayCountdownIfNeeded()
                        } else if self.next == nil {
                            self.close()
                        }
                    }
                } else {
                    // Movie, local file, or standalone item with no next episode:
                    // dismiss the player & mini-player cleanly back to browsing.
                    close()
                }
            }
            return
        }

        let isLoadingNow = snapshot.pausedForCache || !videoReady
        if loading != isLoadingNow { loading = isLoadingNow }
        if paused != snapshot.paused { paused = snapshot.paused }
        updateSleepAssertion()
        if let value = snapshot.position, value.isFinite {
            let seekPendingOnEngine = snapshot.seeking || snapshot.seekRevision < seekRevision || pendingSkipTask != nil
            if seekPendingOnEngine {
                // Keep optimistic UI position rock-solid while an async seek or coalesced skip settles.
            } else if let pending = pendingSeekTarget {
                if abs(value - pending.seconds) <= 5.0 || Date() >= pending.deadline {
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

        if skipIntroEnabled || autoSkipIntro || skipOutroToNext {
            let candidate = PlaybackLogic.activeSkipSegment(
                at: position,
                duration: duration,
                segments: mediaSegments,
                chapters: chapters
            )
            if let candidate, !paused, !loading { handleSegment(candidate, automatic: true) }
            let resolved: PlaybackLogic.SkipSegment? = candidate.flatMap {
                dismissedSkipSegments.contains(skipSegmentKey($0)) ? nil : $0
            }
            let hint = skipIntroEnabled ? resolved : nil
            if activeSkipSegment != hint { activeSkipSegment = hint }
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
}

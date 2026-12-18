import Foundation
import SwiftUI
extension PlaybackSession {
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
              policyOverride: PlaybackPolicy? = nil, presentPlayer: Bool = true, automatic: Bool = false) async -> Bool {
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
            AutoSubtitleQueue.shared.prioritizePlayingItem(
                target,
                source: source,
                client: client,
                serverID: session.serverID,
                userID: session.userID
            ) { [weak self] cached in
                guard let self, self.currentID == id else { return }
                guard !self.manualSubtitleSelection else { return }
                self.mountCachedSubtitle(cached, rememberForMedia: false)
                self.showControlNotice("已自动匹配并加载字幕")
            }
            if let resolvedSpec = TrickplaySpec.resolve(
                itemID: target.id,
                mediaSourceID: source.id,
                trickplay: target.trickplay
            ) {
                trickplay.configure(spec: resolvedSpec, client: client)
            } else {
                Task { [weak self] in
                    guard let detailed = try? await client.item(id: target.id) else { return }
                    guard let self, self.currentID == id else { return }
                    if let resolvedSpec = TrickplaySpec.resolve(
                        itemID: target.id,
                        mediaSourceID: source.id,
                        trickplay: detailed.trickplay
                    ) {
                        self.trickplay.configure(spec: resolvedSpec, client: client)
                    }
                }
            }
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

    func startPlayback(_ request: Request, presentPlayer: Bool = true) {
        countdownTask?.cancel()
        countdownTask = nil
        countdownState.reset()
        nextEpisodeCountdown = nil
        pendingSeekTarget = nil
        pendingSkipTask?.cancel()
        pendingSkipTask = nil
        lastScrubPreviewTime = nil
        finishCurrent()
        trickplay.reset()
        resetSubtitleDownloads()
        controls.resetItem()
        controlNotice = nil
        manualSubtitleSelection = false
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
        primarySubtitleID = nil
        secondarySubtitleID = nil
        smartSubtitleStatus = .idle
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
        let sourceColorHint = ColorPipeline.SourceColorHint.detect(from: request.source)
        DiagnosticLog.log(.info, .playback, "Start playback title=\(request.title) method=\(request.method ?? "Local") start=\(String(format: "%.1f", request.start))s buffer=\(playbackBufferMB)MiB hdr=\(hdrPassthrough) dvMode=\(dolbyVisionMode.rawValue) range=\(sourceColorHint.rawRangeType ?? "SDR/Unknown")")
        applyAudioOutputSettings()
        applyBufferSettings()
        subtitleOSDRaised = false
        applySubtitleScaleSettings()
        surface.dispatchCommand(["set", "speed", "1"])
        if presentPlayer {
            isPresented = true
        }
        surface.load(
            url: request.url,
            authorization: request.client?.authorization,
            proxyURL: request.route?.proxyURL,
            position: request.start,
            sourceColorHint: sourceColorHint
        )
        #if os(iOS)
        wasPlayingBeforeInterruption = false
        iosAudioSession.activateIfNeeded()
        #endif
        applyItemControls()
        restoreCachedSubtitle(request)
        updateSleepAssertion()
        syncSystemMedia(force: true)
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.poll()
                let intervalMs = (self?.videoReady == true)
                    ? PlaybackTuning.steadyPollIntervalMs
                    : PlaybackTuning.startupPollIntervalMs
                try? await Task.sleep(for: .milliseconds(intervalMs))
            }
        }
    }

}

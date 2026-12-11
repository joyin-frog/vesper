import AppKit
import Foundation
import SwiftUI
extension PlaybackSession {

    func applyTracks(_ tracks: [MPVMetalSurface.TrackSnapshot], current: Request) {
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

    func applyDefaultTracksIfNeeded(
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
        guard !manualSubtitleSelection else { return }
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

    func updateDiagnostics(current: Request, snapshot: MPVMetalSurface.Snapshot) {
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

    func updateDiagnosticDetails(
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
}

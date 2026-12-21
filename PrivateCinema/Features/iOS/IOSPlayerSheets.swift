#if os(iOS)
import SwiftUI
import UIKit

struct IOSPlayerSheetRouter: View {
    let sheet: IOSPlayerOverlayState.ActiveSheet
    let player: PlaybackSession
    @ObservedObject var store: VesperStore
    @ObservedObject var overlay: IOSPlayerOverlayState
    @ObservedObject var orientation: IOSOrientationController

    var body: some View {
        Group {
            switch sheet {
            case .audio: IOSAudioTracksSheet(player: player, overlay: overlay)
            case .subtitles: IOSSubtitlesSheet(player: player, store: store, overlay: overlay)
            case .speed: IOSSpeedSheet(player: player, overlay: overlay)
            case .more: IOSPlayerMoreSheet(player: player, store: store, overlay: overlay, orientation: orientation)
            case .episodes: IOSEpisodesSheet(player: player, store: store, overlay: overlay)
            case .subtitleSearch: IOSSubtitleSearchSheet(player: player, store: store, overlay: overlay)
            }
        }
        .foregroundStyle(ObsidianPlayer.textPrimary)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(ObsidianPlayer.background.ignoresSafeArea())
        .presentationDetents(sheet == .speed ? [.medium] : [.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(ObsidianPlayer.background)
    }
}

// MARK: - 1. Audio Tracks & Delay Sheet

private struct IOSAudioTracksSheet: View {
    let player: PlaybackSession
    @ObservedObject var overlay: IOSPlayerOverlayState

    var body: some View {
        VStack(spacing: 0) {
            IOSSheetHeader(title: "音轨与音频") { overlay.activeSheet = nil }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !player.audioTracks.isEmpty {
                        VStack(spacing: 8) {
                            ForEach(player.audioTracks) { track in
                                let display = PlayerTrackFormatter.displayTrackTitle(track.title)
                                IOSSheetOptionRow(title: display, detail: track.title == display ? nil : track.title, selected: track.selected) {
                                    IOSHaptics.selection()
                                    player.audio(track.id)
                                    overlay.activeSheet = nil
                                    overlay.revealControls(autoHide: true)
                                }
                            }
                        }
                    } else {
                        Text("当前片源没有可选音轨")
                            .font(.subheadline)
                            .foregroundStyle(ObsidianPlayer.textSecondary)
                            .padding(.vertical, 12)
                    }

                    IOSDelayControlCard(title: "音频延迟", value: player.controls.audioDelay * 1000, step: 50, unit: "ms") {
                        player.setAudioDelay($0 / 1000)
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("播放器音量")
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text(player.muted ? "已静音" : "\(Int(player.volumeLevel.rounded()))%")
                                .font(.footnote.weight(.semibold).monospacedDigit())
                                .foregroundStyle(ObsidianPlayer.textSecondary)
                        }
                        HStack(spacing: 12) {
                            Button {
                                IOSHaptics.light()
                                player.toggleMute()
                            } label: {
                                Image(systemName: player.muted || player.volumeLevel <= 0.1 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(ObsidianPlayer.textPrimary)
                                    .frame(width: 44, height: 44)
                                    .background(Color.white.opacity(0.10), in: Circle())
                            }
                            .buttonStyle(IOSPressScaleStyle())
                            .accessibilityLabel(player.muted ? "取消静音" : "静音")

                            Slider(
                                value: Binding(get: { player.muted ? 0 : player.volumeLevel }, set: { player.volume($0) }),
                                in: 0...100
                            )
                            .tint(.white)
                            .accessibilityLabel("播放器音量滑块")
                        }
                    }
                    .padding(16)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 28)
            }
        }
    }
}

// MARK: - 2. Playback Speed Sheet

private struct IOSSpeedSheet: View {
    let player: PlaybackSession
    @ObservedObject var overlay: IOSPlayerOverlayState
    private let presets = ["0.5", "0.75", "1", "1.25", "1.5", "1.75", "2"]

    var body: some View {
        VStack(spacing: 0) {
            IOSSheetHeader(title: "播放倍速") { overlay.activeSheet = nil }
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(presets, id: \.self) { speed in
                        IOSSheetOptionRow(title: speed == "1" ? "1.0× · 正常" : "\(speed)×", selected: player.playbackSpeed == speed) {
                            IOSHaptics.selection()
                            player.speed(speed)
                            overlay.activeSheet = nil
                            overlay.revealControls(autoHide: true)
                        }
                        .monospacedDigit()
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 28)
            }
        }
    }
}

// MARK: - 3. More / Source / Quality / Aspect / Screenshot Sheet

private struct IOSPlayerMoreSheet: View {
    let player: PlaybackSession
    @ObservedObject var store: VesperStore
    @ObservedObject var overlay: IOSPlayerOverlayState
    @ObservedObject var orientation: IOSOrientationController

    @State private var sources: [MediaSource] = []
    @State private var loading = false
    @State private var savingScreenshot = false

    var body: some View {
        VStack(spacing: 0) {
            IOSSheetHeader(title: "画面与更多") { overlay.activeSheet = nil }
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 10) {
                        quickActionTile(icon: savingScreenshot ? "hourglass" : "camera.viewfinder", title: "保存截图") {
                            captureScreenshotToPhotos()
                        }
                        .disabled(savingScreenshot || !player.videoReady || player.loading)

                        quickActionTile(icon: "waveform.path.ecg", title: overlay.showDiagnostics ? "隐藏统计" : "技术统计") {
                            IOSHaptics.light()
                            overlay.showDiagnostics.toggle()
                            overlay.activeSheet = nil
                        }

                        quickActionTile(icon: orientation.isOrientationLocked ? "lock.rotation" : "rotate.right", title: orientation.isOrientationLocked ? "方向已锁" : "锁定方向") {
                            IOSHaptics.light()
                            orientation.toggleOrientationLock()
                            overlay.showToast(
                                icon: orientation.isOrientationLocked ? "lock.rotation" : "lock.open",
                                text: orientation.isOrientationLocked ? "已锁定当前方向" : "已解除方向锁定"
                            )
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("画面比例")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(ObsidianPlayer.textSecondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(IOSVideoAspectMode.allCases) { mode in
                                    IOSSheetPillChip(title: mode.title, selected: overlay.aspectMode == mode, accessibilityPrefix: "画面比例 ") {
                                        IOSHaptics.selection()
                                        overlay.applyAspectMode(mode, to: player)
                                    }
                                }
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }

                    if player.item != nil {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("串流策略")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(ObsidianPlayer.textSecondary)
                            ForEach(PlaybackPolicy.allCases) { policy in
                                IOSSheetOptionRow(title: policy.title, selected: store.policy == policy) {
                                    guard store.policy != policy else { return }
                                    IOSHaptics.selection()
                                    store.policy = policy
                                    if let item = player.item {
                                        let sourceID = player.current?.source?.id
                                        overlay.activeSheet = nil
                                        Task { _ = await player.open(item, store: store, sourceID: sourceID) }
                                    }
                                }
                            }
                        }
                    }

                    if !sources.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("片源版本（\(sources.count)）")
                                .font(.footnote.weight(.semibold).monospacedDigit())
                                .foregroundStyle(ObsidianPlayer.textSecondary)
                            ForEach(sources) { source in
                                let isCurrent = source.id == player.current?.source?.id
                                IOSSheetOptionRow(
                                    title: source.name ?? source.container?.uppercased() ?? "媒体版本",
                                    detail: sourceSummary(source),
                                    selected: isCurrent
                                ) {
                                    guard !isCurrent, let item = player.item else { return }
                                    IOSHaptics.selection()
                                    overlay.activeSheet = nil
                                    Task { _ = await player.open(item, store: store, sourceID: source.id) }
                                }
                            }
                        }
                    } else if loading {
                        HStack(spacing: 8) {
                            ProgressView().tint(.white).controlSize(.small)
                            Text("正在读取片源版本…").font(.footnote).foregroundStyle(ObsidianPlayer.textSecondary)
                        }
                    }

                    VStack(spacing: 0) {
                        toggleRow("自动跳过片头", isOn: Binding(get: { player.autoSkipIntro }, set: { player.autoSkipIntro = $0 }))
                        Divider().overlay(Color.white.opacity(0.08))
                        toggleRow("自动连播下一集", isOn: Binding(get: { player.autoPlayNextEpisode }, set: { player.autoPlayNextEpisode = $0 }))
                        Divider().overlay(Color.white.opacity(0.08))
                        toggleRow("HDR 直通输出", isOn: Binding(get: { player.hdrPassthrough }, set: { player.hdrPassthrough = $0 }))
                    }
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
        }
        .task {
            guard let item = player.item, let client = player.current?.client else { return }
            loading = true
            let info = try? await client.playbackInfo(item: item.id, policy: store.policy, useCache: true)
            sources = info?.mediaSources ?? (player.current?.source.map { [$0] } ?? [])
            loading = false
        }
    }

    private func captureScreenshotToPhotos() {
        savingScreenshot = true
        player.takeScreenshot { _, image in
            guard let image else {
                savingScreenshot = false
                overlay.showToast(icon: "exclamationmark.triangle", text: "截图失败，请稍后重试")
                return
            }
            IOSPhotoLibrarySaver.save(image) { error in
                savingScreenshot = false
                overlay.activeSheet = nil
                if error == nil {
                    overlay.showToast(icon: "checkmark.circle", text: "已保存截图到相册并复制")
                } else {
                    overlay.showToast(icon: "exclamationmark.triangle", text: "已复制截图，但无法写入系统相册")
                }
            }
        }
    }

    private func quickActionTile(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: icon).font(.title3.weight(.medium)).foregroundStyle(ObsidianPlayer.textPrimary)
                Text(title).font(.caption.weight(.medium)).foregroundStyle(Color.white.opacity(0.88))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 68)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
        }
        .buttonStyle(IOSPressScaleStyle())
        .accessibilityLabel(title)
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(ObsidianPlayer.textPrimary)
        }
        .tint(Color.white.opacity(0.85))
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func sourceSummary(_ source: MediaSource) -> String? {
        var parts: [String] = []
        if let container = source.container, !container.isEmpty { parts.append(container.uppercased()) }
        if let video = source.mediaStreams?.first(where: { $0.type == "Video" }) {
            if let w = video.width, let h = video.height { parts.append("\(w)×\(h)") }
            if let codec = video.codec, !codec.isEmpty { parts.append(codec.uppercased()) }
            if let range = video.videoRangeType, !range.isEmpty, range.uppercased() != "SDR" { parts.append(range) }
            if let bitRate = video.bitRate, bitRate > 0 { parts.append(String(format: "%.1f Mbps", Double(bitRate) / 1_000_000)) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

// MARK: - 4. Season Episodes Quick Switcher Sheet

private struct IOSEpisodesSheet: View {
    let player: PlaybackSession
    @ObservedObject var store: VesperStore
    @ObservedObject var overlay: IOSPlayerOverlayState

    var body: some View {
        VStack(spacing: 0) {
            IOSSheetHeader(
                title: player.item?.seriesName ?? "剧集列表",
                subtitle: player.seasonEpisodes.isEmpty ? nil : "共 \(player.seasonEpisodes.count) 集"
            ) { overlay.activeSheet = nil }

            if player.seriesSeasons.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(player.seriesSeasons) { season in
                            IOSSheetPillChip(title: season.name, selected: season.id == player.selectedEpisodeSeasonID, accessibilityPrefix: "切换到") {
                                IOSHaptics.selection()
                                player.selectEpisodeListSeason(season.id)
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 10)
            }

            if player.loadingSeasonEpisodes {
                Spacer(); ProgressView().tint(.white); Spacer()
            } else if player.seasonEpisodes.isEmpty {
                Spacer()
                Text("暂无分集列表").font(.subheadline).foregroundStyle(ObsidianPlayer.textSecondary)
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(player.seasonEpisodes) { episodeRow($0).id($0.id) }
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 28)
                    }
                    .onAppear {
                        if let currentID = player.item?.id {
                            DispatchQueue.main.async { proxy.scrollTo(currentID, anchor: .center) }
                        }
                    }
                }
            }
        }
    }

    private func episodeRow(_ episode: JellyfinItem) -> some View {
        let isCurrent = episode.id == player.item?.id
        let isWatched = episode.userData?.played == true
        let epNumber = episode.indexNumber.map { String(format: "E%02d", $0) }
        let titleLine = epNumber.map { "\($0) · \(episode.name)" } ?? episode.name
        let durationMinutes: Int? = episode.seconds > 0 ? max(Int((episode.seconds / 60).rounded()), 1) : nil

        return Button {
            IOSHaptics.medium()
            overlay.activeSheet = nil
            player.playEpisode(episode, store: store)
            overlay.revealControls(autoHide: true)
        } label: {
            HStack(spacing: 12) {
                ZStack(alignment: .bottomLeading) {
                    MediaArtwork(item: episode, client: store.client, wide: true)
                        .frame(width: 108, height: 60)
                        .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                    if isCurrent {
                        Image(systemName: "play.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(ObsidianPlayer.background)
                            .frame(width: 26, height: 26)
                            .background(Color.white.opacity(0.95), in: Circle())
                            .frame(width: 108, height: 60)
                            .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                    } else if episode.progress > 0.02 && episode.progress < 0.96 {
                        CardEdgeProgressBar(progress: episode.progress, cornerRadius: Cinema.radiusSM, barHeight: 2.5, scrimHeight: 16)
                    }
                }
                .frame(width: 108, height: 60)

                VStack(alignment: .leading, spacing: 4) {
                    Text(titleLine)
                        .font(.subheadline.weight(isCurrent ? .semibold : .medium).monospacedDigit())
                        .foregroundStyle(isCurrent ? ObsidianPlayer.textPrimary : Color.white.opacity(0.88))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if isCurrent {
                        Text("正在播放").font(.caption).foregroundStyle(Color.white.opacity(0.88))
                    } else if let mins = durationMinutes {
                        Text("\(mins) 分钟").font(.caption.monospacedDigit()).foregroundStyle(ObsidianPlayer.textSecondary)
                    }
                }
                Spacer(minLength: 4)
                if isCurrent {
                    Image(systemName: "waveform").font(.subheadline.weight(.semibold)).foregroundStyle(ObsidianPlayer.textPrimary)
                } else if isWatched {
                    Image(systemName: "checkmark").font(.caption.weight(.semibold)).foregroundStyle(Color.white.opacity(0.50))
                }
            }
            .padding(10)
            .background(isCurrent ? Color.white.opacity(0.15) : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
        }
        .buttonStyle(IOSPressScaleStyle(scale: 0.985))
        .accessibilityLabel(isCurrent ? "正在播放 \(titleLine)" : "播放 \(titleLine)")
    }
}
#endif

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
                VStack(alignment: .leading, spacing: 14) {
            if !player.audioTracks.isEmpty {
                VStack(spacing: 8) {
                    ForEach(player.audioTracks) { track in
                        let display = PlayerTrackFormatter.displayTrackTitle(track.title)
                        IOSSheetOptionRow(title: display, detail: track.title == display ? nil : track.title, selected: track.selected) {
                            player.audio(track.id)
                            overlay.activeSheet = nil
                            overlay.revealControls(autoHide: true)
                        }
                    }
                }
            } else {
                Text("当前片源没有可选音轨").font(.system(size: 13)).foregroundStyle(ObsidianPlayer.textSecondary).padding(.vertical, 12)
            }

                    IOSDelayControlCard(title: "音频延迟", value: player.controls.audioDelay * 1000, step: 50, unit: "ms") {
                        player.setAudioDelay($0 / 1000)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("播放器音量")
                                .font(.system(size: 13, weight: .medium))
                            Spacer()
                            Text(player.muted ? "已静音" : "\(Int(player.volumeLevel.rounded()))%")
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(ObsidianPlayer.textSecondary)
                        }
                        HStack(spacing: 12) {
                            Button { player.toggleMute() } label: {
                                Image(systemName: player.muted || player.volumeLevel <= 0.1 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(ObsidianPlayer.textPrimary)
                                    .frame(width: 34, height: 34)
                                    .background(Color.white.opacity(0.10), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .accessibilityLabel(player.muted ? "取消静音" : "静音")

                            Slider(
                                value: Binding(get: { player.muted ? 0 : player.volumeLevel }, set: { player.volume($0) }),
                                in: 0...100
                            )
                            .tint(.white)
                            .accessibilityLabel("播放器音量滑块")
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
                .overlayVerticalScrollBar()
            }
        }
    }
}

// Subtitles and online subtitle search sheets live in IOSPlayerSubtitleSheets.swift.

// MARK: - 4. Playback Speed Sheet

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
                            player.speed(speed); overlay.activeSheet = nil; overlay.revealControls(autoHide: true)
                        }
                        .monospacedDigit()
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 24).overlayVerticalScrollBar()
            }
        }
    }
}

// MARK: - 5. More / Source / Quality / Aspect / Screenshot Sheet

private struct IOSPlayerMoreSheet: View {
    let player: PlaybackSession
    @ObservedObject var store: VesperStore
    @ObservedObject var overlay: IOSPlayerOverlayState
    @ObservedObject var orientation: IOSOrientationController
    @StateObject private var loader = SourcesLoader()

    @MainActor final class SourcesLoader: ObservableObject {
        @Published var sources: [MediaSource] = []
        @Published var loading = false
        @Published var savingScreenshot = false
    }

    var body: some View {
        VStack(spacing: 0) {
            IOSSheetHeader(title: "画面与片源") { overlay.activeSheet = nil }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 10) {
                        quickActionTile(icon: loader.savingScreenshot ? "hourglass" : "camera.viewfinder", title: "保存截图") {
                            captureScreenshotToPhotos()
                        }
                        .disabled(loader.savingScreenshot || !player.videoReady || player.loading)

                        quickActionTile(icon: "waveform.path.ecg", title: overlay.showDiagnostics ? "隐藏统计" : "技术统计") {
                            overlay.showDiagnostics.toggle()
                            overlay.activeSheet = nil
                        }

                        quickActionTile(icon: orientation.isOrientationLocked ? "lock.rotation" : "rotate.right", title: orientation.isOrientationLocked ? "方向已锁" : "锁定方向") {
                            orientation.toggleOrientationLock()
                            overlay.showToast(
                                icon: orientation.isOrientationLocked ? "lock.rotation" : "lock.open",
                                text: orientation.isOrientationLocked ? "已锁定当前方向" : "已解除方向锁定"
                            )
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("画面比例").font(.system(size: 12, weight: .semibold)).foregroundStyle(ObsidianPlayer.textSecondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(IOSVideoAspectMode.allCases) { mode in
                                    IOSSheetPillChip(title: mode.title, selected: overlay.aspectMode == mode, accessibilityPrefix: "画面比例 ") {
                                        overlay.applyAspectMode(mode, to: player)
                                    }
                                }
                            }
                            .hideHorizontalScrollBar()
                        }
                        .scrollIndicators(.hidden)
                        .fixedSize(horizontal: false, vertical: true)
                    }

                    if player.item != nil {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("串流策略").font(.system(size: 12, weight: .semibold)).foregroundStyle(ObsidianPlayer.textSecondary)
                            ForEach(PlaybackPolicy.allCases) { policy in
                                IOSSheetOptionRow(title: policy.title, selected: store.policy == policy) {
                                    guard store.policy != policy else { return }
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

                    if !loader.sources.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("片源版本（\(loader.sources.count)）")
                                .font(.system(size: 12, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(ObsidianPlayer.textSecondary)
                            ForEach(loader.sources) { source in
                                let isCurrent = source.id == player.current?.source?.id
                                IOSSheetOptionRow(
                                    title: source.name ?? source.container?.uppercased() ?? "媒体版本",
                                    detail: sourceSummary(source),
                                    selected: isCurrent
                                ) {
                                    guard !isCurrent, let item = player.item else { return }
                                    overlay.activeSheet = nil
                                    Task { _ = await player.open(item, store: store, sourceID: source.id) }
                                }
                            }
                        }
                    } else if loader.loading {
                        HStack(spacing: 8) {
                            ProgressView().tint(.white).controlSize(.small)
                            Text("正在读取片源版本…").font(.system(size: 12)).foregroundStyle(ObsidianPlayer.textSecondary)
                        }
                    }

                    VStack(spacing: 0) {
                        toggleRow("自动跳过片头", isOn: Binding(get: { player.autoSkipIntro }, set: { player.autoSkipIntro = $0 }))
                        Divider().overlay(Color.white.opacity(0.08))
                        toggleRow("自动连播下一集", isOn: Binding(get: { player.autoPlayNextEpisode }, set: { player.autoPlayNextEpisode = $0 }))
                        Divider().overlay(Color.white.opacity(0.08))
                        toggleRow("HDR 直通输出", isOn: Binding(get: { player.hdrPassthrough }, set: { player.hdrPassthrough = $0 }))
                    }
                    .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 28)
                .overlayVerticalScrollBar()
            }
        }
        .task {
            guard let item = player.item, let client = player.current?.client else { return }
            loader.loading = true
            let info = try? await client.playbackInfo(item: item.id, policy: store.policy, useCache: true)
            loader.sources = info?.mediaSources ?? (player.current?.source.map { [$0] } ?? [])
            loader.loading = false
        }
    }

    private func captureScreenshotToPhotos() {
        loader.savingScreenshot = true
        player.takeScreenshot { _, image in
            guard let image else {
                loader.savingScreenshot = false
                overlay.showToast(icon: "exclamationmark.triangle", text: "截图失败，请稍后重试")
                return
            }
            IOSPhotoLibrarySaver.save(image) { error in
                loader.savingScreenshot = false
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
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(ObsidianPlayer.textPrimary)
                Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.white.opacity(0.84))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 62)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(title)
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(ObsidianPlayer.textPrimary)
        }
        .tint(Color.white.opacity(0.85))
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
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

// MARK: - 6. Season Episodes Quick Switcher Sheet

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
                                player.selectEpisodeListSeason(season.id)
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .hideHorizontalScrollBar()
                }
                .scrollIndicators(.hidden)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 10)
            }

            if player.loadingSeasonEpisodes {
                Spacer(); ProgressView().tint(.white); Spacer()
            } else if player.seasonEpisodes.isEmpty {
                Spacer()
                Text("暂无分集列表").font(.system(size: 13)).foregroundStyle(ObsidianPlayer.textSecondary)
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(player.seasonEpisodes) { episodeRow($0).id($0.id) }
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 28)
                        .overlayVerticalScrollBar()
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
            overlay.activeSheet = nil
            player.playEpisode(episode, store: store)
            overlay.revealControls(autoHide: true)
        } label: {
            HStack(spacing: 12) {
                ZStack(alignment: .bottomLeading) {
                    MediaArtwork(item: episode, client: store.client, wide: true)
                        .frame(width: 96, height: 54)
                        .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                    if isCurrent {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(ObsidianPlayer.background)
                            .frame(width: 24, height: 24)
                            .background(Color.white.opacity(0.95), in: Circle())
                            .frame(width: 96, height: 54)
                            .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                    } else if episode.progress > 0.02 && episode.progress < 0.96 {
                        CardEdgeProgressBar(progress: episode.progress, cornerRadius: Cinema.radiusSM, barHeight: 2, scrimHeight: 16)
                    }
                }
                .frame(width: 96, height: 54)

                VStack(alignment: .leading, spacing: 4) {
                    Text(titleLine).font(.system(size: 14, weight: isCurrent ? .semibold : .medium)).monospacedDigit().foregroundStyle(isCurrent ? ObsidianPlayer.textPrimary : Color.white.opacity(0.86)).lineLimit(2).multilineTextAlignment(.leading)
                    if isCurrent { Text("正在播放").font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.88)) }
                    else if let mins = durationMinutes { Text("\(mins) 分钟").font(.system(size: 12)).monospacedDigit().foregroundStyle(ObsidianPlayer.textSecondary) }
                }
                Spacer(minLength: 4)
                if isCurrent { Image(systemName: "waveform").font(.system(size: 13, weight: .semibold)).foregroundStyle(ObsidianPlayer.textPrimary) }
                else if isWatched { Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.white.opacity(0.45)) }
            }
            .padding(10)
            .background(isCurrent ? Color.white.opacity(0.14) : Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(isCurrent ? "正在播放 \(titleLine)" : "播放 \(titleLine)")
    }
}
#endif

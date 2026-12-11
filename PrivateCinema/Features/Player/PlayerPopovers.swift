import AppKit
import SwiftUI
import UniformTypeIdentifiers
extension PlayerView {

    @ViewBuilder
    func osdPopoverPanel(_ kind: PlayerOverlay.PopoverKind) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            switch kind {
            case .speed:
                popoverHeader("播放倍速")
                ForEach(["0.75", "1", "1.25", "1.5", "2"], id: \.self) { speed in
                    popoverOptionRow(
                        title: speed == "1" ? "1.0× · 正常" : "\(speed)×",
                        selected: player.playbackSpeed == speed
                    ) {
                        player.speed(speed)
                        overlay.activePopover = nil
                        overlay.reveal()
                    }
                }
            case .audio:
                popoverHeader("音轨")
                if player.audioTracks.isEmpty {
                    Text("无可选音轨")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.white.opacity(0.45))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(player.audioTracks) { track in
                                popoverOptionRow(title: track.title, selected: track.selected) {
                                    player.audio(track.id)
                                    overlay.activePopover = nil
                                    overlay.reveal()
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 200)
                }
                audioAdjustments
            case .subtitles:
                popoverHeader("字幕")
                if let message = player.subtitleNotice ?? (player.hasBurnedInSubtitles ? "字幕由服务器烧录，随视频显示"
                    : player.videoReady && player.subtitles.isEmpty ? "当前片源没有可用字幕" : nil) {
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.65))
                        .padding(.horizontal, 8)
                        .padding(.bottom, 4)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if !player.hasBurnedInSubtitles || !player.subtitles.isEmpty {
                            popoverOptionRow(
                                title: player.hasBurnedInSubtitles ? "关闭额外字幕" : "关闭字幕",
                                selected: !player.subtitles.contains(where: \.selected)
                            ) {
                                player.subtitle("no")
                                overlay.activePopover = nil
                                overlay.reveal()
                            }
                        }
                        ForEach(player.subtitles) { track in
                            popoverOptionRow(title: track.title, selected: track.selected) {
                                player.subtitle(track.id)
                                if !track.id.hasPrefix("server-") { overlay.activePopover = nil }
                                overlay.reveal()
                            }
                        }
                    }
                }
                .frame(maxHeight: 210)

                Divider().overlay(Color.white.opacity(0.08)).padding(.vertical, 4)
                subtitleAdjustments

                Divider().overlay(Color.white.opacity(0.08)).padding(.vertical, 4)

                Button {
                    overlay.activePopover = nil
                    if let url = FilePicker.subtitle() {
                        player.addSubtitle(url)
                        overlay.reveal()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus.circle")
                            .font(.system(size: 11, weight: .medium))
                        Text("加载本地字幕…")
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                    }
                    .foregroundStyle(Color.white.opacity(0.76))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .padding(.top, 2)

                if store.onlineSubtitleSearchEnabled && store.hasOpenSubtitlesAPIKey && player.current != nil {
                    Button {
                        overlay.activePopover = nil
                        overlay.diagnostics = false
                        overlay.subtitleSearchOpen = true
                        overlay.reveal()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11, weight: .medium))
                            Text("在线搜索字幕…")
                                .font(.system(size: 12, weight: .medium))
                            Spacer()
                        }
                        .foregroundStyle(Color.white.opacity(0.76))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .padding(.top, 2)
                }
            case .episodes:
                episodesPopoverContent
            }
        }
        .padding(10)
        .frame(width: kind == .speed ? 168 : (kind == .episodes ? 364 : 276))
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Cinema.radiusXL, style: .continuous))
        .background(ObsidianPlayer.popoverFill, in: RoundedRectangle(cornerRadius: Cinema.radiusXL, style: .continuous))
        .overlay(specularBorder(radius: Cinema.radiusXL, opacity: 0.14))
        .shadow(color: .black.opacity(0.70), radius: 26, y: 12)
    }

    @ViewBuilder
    var episodesPopoverContent: some View {
        HStack {
            Text(player.item?.seriesName ?? "剧集列表")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.60))
                .lineLimit(1)
            Spacer()
            if !player.seasonEpisodes.isEmpty {
                Text("\(player.seasonEpisodes.count) 集")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.42))
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 2)
        .padding(.bottom, 4)

        if player.seriesSeasons.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(player.seriesSeasons) { season in
                        let selected = season.id == player.selectedEpisodeSeasonID
                        Button {
                            player.selectEpisodeListSeason(season.id)
                            overlay.reveal()
                        } label: {
                            Text(season.name)
                                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? ObsidianPlayer.background : Color.white.opacity(0.76))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(selected ? Color.white : Color.white.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                    }
                }
                .padding(.horizontal, 6)
                .hideHorizontalScrollBar()
            }
            .scrollIndicators(.hidden)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 4)
        }

        if player.loadingSeasonEpisodes {
            HStack {
                Spacer()
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
                    .padding(.vertical, 24)
                Spacer()
            }
        } else if player.seasonEpisodes.isEmpty {
            Text("暂无分集列表")
                .font(.system(size: 12))
                .foregroundStyle(Color.white.opacity(0.45))
                .padding(.horizontal, 10)
                .padding(.vertical, 14)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(player.seasonEpisodes) { episode in
                            episodePopoverRow(episode)
                                .id(episode.id)
                        }
                    }
                }
                .frame(maxHeight: 300)
                .onAppear {
                    if let currentID = player.item?.id {
                        DispatchQueue.main.async {
                            proxy.scrollTo(currentID, anchor: .center)
                        }
                    }
                }
            }
        }
    }

    func episodePopoverRow(_ episode: JellyfinItem) -> some View {
        let isCurrent = episode.id == player.item?.id
        let isWatched = episode.userData?.played == true
        let epNumber = episode.indexNumber.map { String(format: "E%02d", $0) }
        let titleLine = epNumber.map { "\($0) · \(episode.name)" } ?? episode.name
        let durationMinutes: Int? = episode.seconds > 0 ? max(Int((episode.seconds / 60).rounded()), 1) : nil

        return Button {
            overlay.activePopover = nil
            player.playEpisode(episode, store: store)
            overlay.reveal()
        } label: {
            HStack(spacing: 10) {
                ZStack(alignment: .bottomLeading) {
                    MediaArtwork(item: episode, client: store.client, wide: true)
                        .frame(width: 76, height: 43)
                        .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusXS, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: Cinema.radiusXS, style: .continuous)
                                .strokeBorder(Color.white.opacity(isCurrent ? 0.45 : 0.08), lineWidth: isCurrent ? Cinema.borderWidth : Cinema.hairlineWidth)
                        }

                    if isCurrent {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(ObsidianPlayer.background)
                            .frame(width: 20, height: 20)
                            .background(Color.white.opacity(0.95), in: Circle())
                            .frame(width: 76, height: 43)
                            .background(Color.black.opacity(0.32), in: RoundedRectangle(cornerRadius: Cinema.radiusXS, style: .continuous))
                    } else if episode.progress > 0.02 && episode.progress < 0.96 {
                        GeometryReader { bar in
                            ZStack(alignment: .leading) {
                                Rectangle().fill(Color.black.opacity(0.45))
                                Rectangle()
                                    .fill(Color.white.opacity(0.92))
                                    .frame(width: bar.size.width * episode.progress)
                            }
                        }
                        .frame(height: 2.5)
                        .clipShape(Capsule())
                        .padding(.horizontal, 4)
                        .padding(.bottom, 4)
                    }
                }
                .frame(width: 76, height: 43)

                VStack(alignment: .leading, spacing: 3) {
                    Text(titleLine)
                        .font(.system(size: 12, weight: isCurrent ? .semibold : .medium))
                        .foregroundStyle(isCurrent ? ObsidianPlayer.textPrimary : Color.white.opacity(0.84))
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        if isCurrent {
                            Text("正在播放")
                                .foregroundStyle(Color.white.opacity(0.85))
                        } else if let mins = durationMinutes {
                            Text("\(mins) 分钟")
                                .foregroundStyle(Color.white.opacity(0.46))
                        }
                        if isWatched && !isCurrent {
                            Text("· 已观看")
                                .foregroundStyle(Color.white.opacity(0.38))
                        }
                    }
                    .font(.system(size: 11))
                }

                Spacer(minLength: 4)

                if isCurrent {
                    Image(systemName: "waveform")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(ObsidianPlayer.textPrimary)
                } else if isWatched {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.38))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                isCurrent ? Color.white.opacity(0.13) : Color.clear,
                in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }

    func popoverHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.45))
            .padding(.horizontal, 8)
            .padding(.top, 2)
            .padding(.bottom, 4)
    }

    func popoverOptionRow(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? ObsidianPlayer.textPrimary : Color.white.opacity(0.75))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 6)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(ObsidianPlayer.textPrimary)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                selected ? Color.white.opacity(0.13) : Color.clear,
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }

}

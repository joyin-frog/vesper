import Foundation

enum PlayerTrackFormatter {
    static func displayTrackTitle(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        switch trimmed.lowercased() {
        case "zh", "zho", "chi": return "中文"
        case "zh-cn", "zh-hans", "chs": return "简体中文"
        case "zh-tw", "zh-hant", "cht": return "繁体中文"
        case "en", "eng": return "English"
        case "ja", "jpn": return "日本語"
        case "ko", "kor": return "한국어"
        case "fr", "fre", "fra": return "Français"
        case "es", "spa": return "Español"
        case "de", "ger", "deu": return "Deutsch"
        default: return trimmed
        }
    }
}

#if os(macOS)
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
                    adaptiveTrackList(count: player.audioTracks.count) {
                        ForEach(player.audioTracks) { track in
                            popoverOptionRow(
                                title: Self.displayTrackTitle(track.title),
                                tooltip: track.title,
                                selected: track.selected
                            ) {
                                player.audio(track.id)
                                overlay.activePopover = nil
                                overlay.reveal()
                            }
                        }
                    }
                }
                audioAdjustments
            case .subtitles:
                subtitlePopoverHeader
                if let message = player.subtitleNotice ?? (player.hasBurnedInSubtitles ? "字幕由服务器烧录，随视频显示"
                    : player.videoReady && player.subtitles.isEmpty ? "当前片源没有可用字幕" : nil) {
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.62))
                        .padding(.horizontal, 8)
                        .padding(.bottom, 4)
                }
                let subtitleRowCount = player.subtitles.count + ((!player.hasBurnedInSubtitles || !player.subtitles.isEmpty) ? 1 : 0)
                adaptiveTrackList(count: subtitleRowCount) {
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
                        let badge: String? = track.secondarySelected
                            ? "双语"
                            : (track.isBitmap ? "PGS" : nil)
                        popoverOptionRow(
                            title: Self.displayTrackTitle(track.title),
                            tooltip: track.title,
                            badge: badge,
                            selected: track.selected
                        ) {
                            player.subtitle(track.id)
                            if !track.id.hasPrefix("server-") {
                                overlay.activePopover = nil
                            }
                            overlay.reveal()
                        }
                    }
                }

                Rectangle()
                    .fill(Color.white.opacity(0.08))
                    .frame(height: 1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)

                subtitleAdjustments

                Rectangle()
                    .fill(Color.white.opacity(0.08))
                    .frame(height: 1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)

                subtitleFooterActions
            case .episodes:
                episodesPopoverContent
            }
        }
        .padding(10)
        .frame(width: kind == .speed ? 168 : (kind == .episodes ? 364 : 264))
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Cinema.radiusXL, style: .continuous))
        .background(ObsidianPlayer.popoverFill, in: RoundedRectangle(cornerRadius: Cinema.radiusXL, style: .continuous))
        .overlay(specularBorder(radius: Cinema.radiusXL, opacity: 0.14))
        .shadow(color: .black.opacity(0.62), radius: 24, y: 10)
    }

    static let maxInlineTrackRows = 6

    static func shouldScrollTracks(count: Int) -> Bool {
        count > maxInlineTrackRows
    }

    @ViewBuilder
    func adaptiveTrackList<Content: View>(count: Int, @ViewBuilder content: () -> Content) -> some View {
        if Self.shouldScrollTracks(count: count) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    content()
                }
                .overlayVerticalScrollBar(knobStyle: .light)
            }
            .frame(height: 212)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                content()
            }
        }
    }

    @ViewBuilder
    var subtitleFooterActions: some View {
        let canSearchOnline = (store.hasOpenSubtitlesAPIKey || store.hasAssrtToken || store.builtinPublicSubtitleEnabled) && player.current != nil
        VStack(spacing: 6) {
            if player.canOfferAITranslation || player.aiTranslationState.isRunning {
                aiTranslationFooterButton
            }
            if canSearchOnline {
                HStack(spacing: 6) {
                    PopoverFooterButton(symbol: "folder", title: "本地字幕") {
                        overlay.activePopover = nil
                        if let url = FilePicker.subtitle() {
                            player.addSubtitle(url)
                            overlay.reveal()
                        }
                    }
                    PopoverFooterButton(symbol: "magnifyingglass", title: "在线搜索") {
                        overlay.activePopover = nil
                        overlay.diagnostics = false
                        overlay.subtitleSearchOpen = true
                        overlay.reveal()
                    }
                }
                .padding(.horizontal, 2)
            } else {
                PopoverFooterButton(symbol: "folder", title: "加载本地字幕", fullWidthLeftAligned: true) {
                    overlay.activePopover = nil
                    if let url = FilePicker.subtitle() {
                        player.addSubtitle(url)
                        overlay.reveal()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var aiTranslationFooterButton: some View {
        let running = player.aiTranslationState.isRunning
        let highlighted = player.shouldHighlightAITranslation && !running
        let title: String = {
            if let label = player.aiTranslationState.shortLabel, running {
                return "\(label)（点击取消）"
            }
            if player.aiTranslationState == .completed {
                return "重新 AI 翻译字幕"
            }
            return store.canUseAITranslation ? "AI 翻译字幕" : "AI 翻译字幕（去配置）"
        }()

        Button {
            overlay.activePopover = nil
            if running {
                player.cancelAITranslation()
                player.showControlNotice("已取消 AI 字幕翻译")
            } else if store.canUseAITranslation {
                player.startAITranslationForCurrentSubtitle(
                    settings: store.aiTranslationSettings,
                    capabilities: store.capabilities
                )
            } else {
                store.settingsTab = .servers
                player.showControlNotice("请先在「设置 → 媒体」启用并配置 AI 翻译模型")
            }
            overlay.reveal()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: running ? "stop.circle" : "sparkles")
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: highlighted ? .semibold : .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(highlighted ? ObsidianPlayer.background : Color.white.opacity(0.90))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                highlighted ? Color.white : Color.white.opacity(0.10),
                in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(title)
        .padding(.horizontal, 2)
    }

    static func displayTrackTitle(_ raw: String) -> String {
        PlayerTrackFormatter.displayTrackTitle(raw)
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
                    .overlayVerticalScrollBar(knobStyle: .light)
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
                        CardEdgeProgressBar(
                            progress: episode.progress,
                            cornerRadius: Cinema.radiusXS,
                            barHeight: 2,
                            scrimHeight: 14
                        )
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

    @ViewBuilder
    var subtitlePopoverHeader: some View {
        HStack(spacing: 6) {
            Text("字幕")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.45))
            Spacer(minLength: 4)
            if player.smartSubtitleStatus == .manualOverride && player.autoBilingualSubtitles {
                Button {
                    player.restoreSmartSubtitleMode()
                    overlay.reveal()
                } label: {
                    Text("恢复智能")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(ObsidianPlayer.background)
                        .padding(.horizontal, 8)
                        .frame(height: 18)
                        .background(Color.white.opacity(0.92), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityLabel("恢复智能字幕")
                .help("恢复自动智能匹配与双语字幕")
            } else if let badge = player.smartSubtitleStatus.badgeTitle {
                HStack(spacing: 4) {
                    if player.smartSubtitleStatus == .smartBilingual {
                        Circle()
                            .fill(Color.white.opacity(0.88))
                            .frame(width: 4, height: 4)
                    }
                    Text(badge)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.72))
                }
                .padding(.horizontal, 7)
                .frame(height: 18)
                .background(Color.white.opacity(0.08), in: Capsule())
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 1)
        .padding(.bottom, 3)
    }

    func popoverHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.45))
            .padding(.horizontal, 8)
            .padding(.top, 2)
            .padding(.bottom, 4)
    }

    func popoverOptionRow(
        title: String,
        tooltip: String? = nil,
        badge: String? = nil,
        selected: Bool,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        PopoverOptionRow(
            title: title,
            tooltip: tooltip,
            badge: badge,
            selected: selected,
            disabled: disabled,
            action: action
        )
    }

}

private struct PopoverOptionRow: View {
    let title: String
    var tooltip: String? = nil
    var badge: String? = nil
    let selected: Bool
    var disabled: Bool = false
    let action: () -> Void
    @StateObject private var hover = HoverState()

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(
                        disabled
                            ? Color.white.opacity(0.32)
                            : (selected ? ObsidianPlayer.textPrimary : Color.white.opacity(hover.active ? 0.94 : 0.78))
                    )
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 6)
                if let badge, !badge.isEmpty {
                    Text(badge)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(disabled ? 0.35 : 0.70))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.10), in: Capsule())
                }
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(ObsidianPlayer.textPrimary)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                selected
                    ? Color.white.opacity(0.14)
                    : (hover.active && !disabled ? Color.white.opacity(0.08) : Color.clear),
                in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .disabled(disabled)
        .help(tooltip ?? title)
        .accessibilityLabel(title)
        .onHover { hover.active = $0 }
    }
}

extension PlayerView {
    // MARK: - Subtitle & Audio Adjustments

    var subtitleAdjustments: some View {
        VStack(alignment: .leading, spacing: 6) {
            if case .adjustable = player.subtitleSizeCapability {
                HStack(spacing: 4) {
                    ForEach([("小", 0.85), ("标准", 1.0), ("大", 1.25)], id: \.0) { label, scale in
                        let selected = abs(player.subtitleScale - scale) < 0.05
                        Button {
                            player.subtitleScale = scale
                            overlay.reveal()
                        } label: {
                            Text(label)
                                .font(.system(size: 10, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? ObsidianPlayer.background : Color.white.opacity(0.78))
                                .padding(.horizontal, 8)
                                .frame(height: 22)
                                .background(selected ? Color.white : Color.white.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .accessibilityLabel("字幕字号 \(label)")
                    }
                    Spacer(minLength: 4)
                    Button {
                        let all = SubtitleStylePreset.allCases
                        if let idx = all.firstIndex(of: player.subtitleStylePreset) {
                            player.subtitleStylePreset = all[(idx + 1) % all.count]
                        }
                        overlay.reveal()
                    } label: {
                        Text(player.subtitleStylePreset.shortTitle)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.84))
                            .padding(.horizontal, 8)
                            .frame(height: 22)
                            .background(Color.white.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .accessibilityLabel("切换字幕样式")
                    .help("切换字幕样式（当前：\(player.subtitleStylePreset.title)）")
                }
            }

            CompactDelayRow(
                title: "字幕延迟",
                value: player.controls.subtitleDelay,
                step: 0.1,
                unit: "s",
                hint: "快捷键 Z / X",
                change: player.setSubtitleDelay
            )
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
    }

    var audioAdjustments: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 1)
                .padding(.vertical, 2)
            CompactDelayRow(
                title: "音频延迟",
                value: player.controls.audioDelay * 1000,
                step: 50,
                unit: "ms",
                hint: nil
            ) {
                player.setAudioDelay($0 / 1000)
            }
            HStack(spacing: 5) {
                Image(systemName: "speaker.wave.2")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.38))
                Text(AudioOutputMonitor.currentOutputName())
                    .font(.system(size: 10))
                    .foregroundStyle(Color.white.opacity(0.45))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 2)
    }
}

struct CompactDelayRow: View {
    let title: String
    let value: Double
    let step: Double
    let unit: String
    let hint: String?
    let change: (Double) -> Void

    private var isZero: Bool { abs(value) < (step * 0.25) }

    private var formattedValue: String {
        if isZero {
            return step < 1 ? "0.0\(unit)" : "0\(unit)"
        }
        return step < 1
            ? String(format: "%+.1f%@", value, unit)
            : String(format: "%+.0f%@", value, unit)
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.55))
                .lineLimit(1)

            if !isZero {
                Button {
                    change(0)
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.62))
                        .frame(width: 20, height: 20)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help("归零\(hint.map { " · \($0)" } ?? "")")
                .accessibilityLabel("\(title)归零")
            }

            Spacer(minLength: 4)

            HStack(spacing: 0) {
                stepperButton("chevron.left", label: "提前\(title)") {
                    change(value - step)
                }

                Button {
                    change(0)
                } label: {
                    Text(formattedValue)
                        .font(.system(size: 11, weight: isZero ? .regular : .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(isZero ? Color.white.opacity(0.58) : ObsidianPlayer.textPrimary)
                        .lineLimit(1)
                        .frame(minWidth: 50, minHeight: 22)
                        .padding(.horizontal, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .disabled(isZero)
                .help(isZero ? (hint ?? "\(title)正常") : "点击归零\(hint.map { " · \($0)" } ?? "")")
                .accessibilityLabel("\(title)当前值 \(formattedValue)")

                stepperButton("chevron.right", label: "延后\(title)") {
                    change(value + step)
                }
            }
            .padding(.horizontal, 2)
            .frame(height: 24)
            .background(Color.white.opacity(0.08), in: Capsule())
        }
    }

    private func stepperButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.78))
                .frame(width: 22, height: 22)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct PopoverFooterButton: View {
    let symbol: String
    let title: String
    var fullWidthLeftAligned: Bool = false
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .medium))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                if fullWidthLeftAligned {
                    Spacer(minLength: 0)
                }
            }
            .foregroundStyle(Color.white.opacity(hovered ? 0.96 : 0.76))
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(
                Color.white.opacity(hovered ? 0.12 : (fullWidthLeftAligned ? 0.0 : 0.05)),
                in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovered = $0 }
    }
}
#endif

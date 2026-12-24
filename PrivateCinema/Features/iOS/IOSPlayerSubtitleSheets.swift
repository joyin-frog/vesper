#if os(iOS)
import SwiftUI
import UIKit

// MARK: - 1. Unified Subtitles Sheet (Primary, Bilingual, Smart Mode, AI Translation & Search)

struct IOSSubtitlesSheet: View {
    private enum Slot { case primary, secondary }

    let player: PlaybackSession
    @ObservedObject var store: VesperStore
    @ObservedObject var overlay: IOSPlayerOverlayState
    @State private var slot: Slot = .primary

    private var canSearchOnline: Bool {
        (store.hasOpenSubtitlesAPIKey || store.hasAssrtToken || store.builtinPublicSubtitleEnabled) && player.current != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            IOSSheetHeader(
                title: "字幕",
                subtitle: player.smartSubtitleStatus.badgeTitle
            ) { overlay.activeSheet = nil }

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if player.smartSubtitleStatus == .manualOverride && player.autoBilingualSubtitles {
                        HStack(spacing: 10) {
                            Image(systemName: "sparkles")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(ObsidianPlayer.textSecondary)
                            Text("已手动覆盖智能字幕")
                                .font(.footnote)
                                .foregroundStyle(ObsidianPlayer.textSecondary)
                            Spacer()
                            Button("恢复智能") {
                                IOSHaptics.light()
                                player.restoreSmartSubtitleMode()
                                overlay.revealControls(autoHide: true)
                            }
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(ObsidianPlayer.background)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(Color.white.opacity(0.95), in: Capsule())
                            .accessibilityLabel("恢复智能字幕")
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
                    }

                    if player.subtitles.count >= 2 {
                        slotSwitcherBar
                    }

                    if let message = player.subtitleNotice ?? (player.hasBurnedInSubtitles
                        ? "字幕由服务器烧录，随视频显示"
                        : (player.videoReady && player.subtitles.isEmpty ? "当前片源没有可用字幕" : nil)) {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(ObsidianPlayer.textSecondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
                    }

                    if slot == .primary || player.subtitles.count < 2 {
                        primaryTrackList
                    } else {
                        secondaryTrackList
                    }

                    subtitleStyleSection

                    IOSDelayControlCard(title: "字幕延迟", value: player.controls.subtitleDelay, step: 0.1, unit: "s") {
                        player.setSubtitleDelay($0)
                    }

                    if player.canOfferAITranslation || player.aiTranslationState.isRunning {
                        aiTranslationButton
                    }

                    HStack(spacing: 12) {
                        Button {
                            overlay.activeSheet = nil
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                overlay.fileImporterPresented = true
                            }
                        } label: {
                            Label("导入本地字幕", systemImage: "folder")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(ObsidianPlayer.textPrimary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
                        }
                        .buttonStyle(IOSPressScaleStyle())
                        .accessibilityLabel("导入本地字幕")

                        if canSearchOnline {
                            Button {
                                IOSHaptics.light()
                                overlay.activeSheet = .subtitleSearch
                            } label: {
                                Label("在线搜索", systemImage: "magnifyingglass")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(ObsidianPlayer.background)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 48)
                                    .background(Color.white.opacity(0.95), in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
                            }
                            .buttonStyle(IOSPressScaleStyle())
                            .accessibilityLabel("在线搜索字幕")
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 28)
            }
        }
    }

    private var slotSwitcherBar: some View {
        HStack(spacing: 4) {
            slotTabButton(title: "主字幕", active: slot == .primary, hasDot: false) {
                IOSHaptics.selection()
                slot = .primary
            }
            slotTabButton(title: "副字幕（双语）", active: slot == .secondary, hasDot: player.isBilingualActive) {
                IOSHaptics.selection()
                slot = .secondary
            }
        }
        .padding(4)
        .background(Color.white.opacity(0.08), in: Capsule())
    }

    private func slotTabButton(title: String, active: Bool, hasDot: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.subheadline.weight(active ? .semibold : .medium))
                if hasDot {
                    Circle()
                        .fill(active ? ObsidianPlayer.background : Color.white.opacity(0.92))
                        .frame(width: 6, height: 6)
                }
            }
            .foregroundStyle(active ? ObsidianPlayer.background : Color.white.opacity(0.84))
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .background(active ? Color.white : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private var primaryTrackList: some View {
        VStack(spacing: 8) {
            if !player.hasBurnedInSubtitles || !player.subtitles.isEmpty {
                IOSSheetOptionRow(
                    title: player.hasBurnedInSubtitles ? "关闭额外字幕" : "关闭字幕",
                    selected: !player.subtitles.contains(where: \.selected)
                ) {
                    IOSHaptics.selection()
                    player.subtitle("no")
                    overlay.activeSheet = nil
                    overlay.revealControls(autoHide: true)
                }
            }
            ForEach(player.subtitles) { track in
                let display = PlayerTrackFormatter.displayTrackTitle(track.title)
                let baseDetail = track.title == display ? nil : track.title
                let tag: String? = track.secondarySelected ? "当前为副字幕" : (track.isBitmap ? "PGS 图片字幕" : nil)
                let detail = [baseDetail, tag].compactMap { $0 }.joined(separator: " · ")
                IOSSheetOptionRow(title: display, detail: detail.isEmpty ? nil : detail, selected: track.selected) {
                    IOSHaptics.selection()
                    player.subtitle(track.id)
                    if !track.id.hasPrefix("server-") && !player.isBilingualActive {
                        overlay.activeSheet = nil
                        overlay.revealControls(autoHide: true)
                    }
                }
            }
        }
    }

    private var secondaryTrackList: some View {
        VStack(spacing: 8) {
            IOSSheetOptionRow(
                title: "关闭副字幕",
                selected: !player.isBilingualActive
            ) {
                IOSHaptics.selection()
                player.secondarySubtitle("no")
                overlay.revealControls(autoHide: true)
            }
            ForEach(player.subtitles) { track in
                let display = PlayerTrackFormatter.displayTrackTitle(track.title)
                let compatible = player.canSelectAsSecondary(track)
                let detail: String? = {
                    if track.selected { return "当前为主字幕" }
                    if !compatible { return "暂不支持同时叠加两条图片字幕" }
                    if track.isBitmap { return "图片字幕（兼容文本主轨）" }
                    return track.title == display ? nil : track.title
                }()
                IOSSheetOptionRow(title: display, detail: detail, selected: track.secondarySelected) {
                    guard compatible else { return }
                    IOSHaptics.selection()
                    player.secondarySubtitle(track.id)
                    overlay.revealControls(autoHide: true)
                }
                .opacity(compatible ? 1.0 : 0.45)
                .disabled(!compatible)
            }
        }
    }

    @ViewBuilder
    private var subtitleStyleSection: some View {
        switch player.subtitleSizeCapability {
        case .adjustable:
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Text("字号").font(.subheadline.weight(.medium))
                    Spacer()
                    ForEach([("小", 0.85), ("标准", 1.0), ("大", 1.25)], id: \.0) { label, scale in
                        IOSSheetPillChip(title: label, selected: abs(player.subtitleScale - scale) < 0.05, accessibilityPrefix: "字幕字号") {
                            IOSHaptics.selection()
                            player.subtitleScale = scale
                        }
                    }
                }

                HStack(spacing: 8) {
                    Text("配色").font(.subheadline.weight(.medium))
                    Spacer()
                    ForEach(SubtitleStylePreset.allCases) { preset in
                        IOSSheetPillChip(title: preset.title, selected: player.subtitleStylePreset == preset, accessibilityPrefix: "字幕样式") {
                            IOSHaptics.selection()
                            player.subtitleStylePreset = preset
                        }
                    }
                }

                subtitleHeightSliderRow
            }
            .padding(16)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
        case .bitmap:
            subtitleHeightSliderRow
                .padding(16)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
        case .none:
            EmptyView()
        }
    }

    private var subtitleHeightSliderRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("字幕高度").font(.subheadline.weight(.medium))
                Spacer()
                Text(SubtitleRenderConfig.formattedPositionOffset(player.subtitlePosition))
                    .font(.footnote.weight(.semibold).monospacedDigit())
                    .foregroundStyle(ObsidianPlayer.textSecondary)
            }
            Slider(
                value: Binding(
                    get: { SubtitleRenderConfig.defaultPosition - player.subtitlePosition },
                    set: { player.subtitlePosition = SubtitleRenderConfig.clampPosition(SubtitleRenderConfig.defaultPosition - $0.rounded()) }
                ),
                in: 0...50
            )
            .tint(.white)
            .accessibilityLabel("字幕高度滑块")
        }
    }

    private var aiTranslationButton: some View {
        let running = player.aiTranslationState.isRunning
        let highlighted = player.shouldHighlightAITranslation && !running
        let title: String = {
            if let label = player.aiTranslationState.shortLabel, running {
                return "\(label)（点击取消）"
            }
            if player.aiTranslationState == .completed {
                return "重新 AI 翻译字幕"
            }
            return store.canUseAITranslation ? "AI 翻译字幕" : "AI 翻译字幕（请在设置中配置）"
        }()

        return Button {
            IOSHaptics.medium()
            overlay.activeSheet = nil
            if running {
                player.cancelAITranslation()
                overlay.showToast(icon: "stop.circle", text: "已取消 AI 字幕翻译")
            } else if store.canUseAITranslation {
                player.startAITranslationForCurrentSubtitle(
                    settings: store.aiTranslationSettings,
                    capabilities: store.capabilities
                )
            } else {
                overlay.showToast(icon: "sparkles", text: "请先在「设置 → 媒体服务」配置 AI 翻译")
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: running ? "stop.circle.fill" : "sparkles")
                    .font(.subheadline.weight(.semibold))
                Text(title)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
            }
            .foregroundStyle(highlighted ? ObsidianPlayer.background : ObsidianPlayer.textPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(
                highlighted ? Color.white.opacity(0.96) : Color.white.opacity(0.11),
                in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous)
            )
        }
        .buttonStyle(IOSPressScaleStyle())
        .accessibilityLabel(title)
    }
}

// MARK: - 2. Online Subtitle Search Sheet

struct IOSSubtitleSearchSheet: View {
    let player: PlaybackSession
    @ObservedObject var store: VesperStore
    @ObservedObject var overlay: IOSPlayerOverlayState
    @StateObject private var model = SearchModel()

    @MainActor final class SearchModel: ObservableObject {
        let search = OnlineSubtitleSearch()
        @Published var scope: SubtitleCacheScope?
        @Published var movieHash: String?
        @Published var cachedItems: [SubtitleCache.Cached] = []
        @Published var activeFile: String?
    }

    private let languageOptions = [
        ("中 / 英", "zh-cn,zh-tw,en"),
        ("简体中文", "zh-cn"),
        ("繁體中文", "zh-tw"),
        ("English", "en"),
        ("日本語", "ja")
    ]

    var body: some View {
        @Bindable var search = model.search
        return VStack(spacing: 0) {
            IOSSheetHeader(title: "在线搜索字幕", subtitle: player.title) {
                model.search.cancel()
                overlay.activeSheet = nil
            }

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.subheadline)
                            .foregroundStyle(ObsidianPlayer.textSecondary)
                        TextField("留空自动匹配，或输入片名", text: $search.keyword)
                            .font(.body)
                            .foregroundStyle(ObsidianPlayer.textPrimary)
                            .submitLabel(.search)
                            .onSubmit { triggerSearch() }
                            .accessibilityLabel("在线字幕搜索关键词")
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))

                    Button {
                        IOSHaptics.light()
                        if search.busy { model.search.cancel() } else { triggerSearch() }
                    } label: {
                        Text(search.busy ? "取消" : "搜索")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(search.busy ? ObsidianPlayer.textPrimary : ObsidianPlayer.background)
                            .padding(.horizontal, 18)
                            .frame(height: 44)
                            .background(search.busy ? Color.white.opacity(0.14) : Color.white.opacity(0.95), in: Capsule())
                    }
                    .buttonStyle(IOSPressScaleStyle())
                    .accessibilityLabel(search.busy ? "取消搜索" : "执行字幕搜索")
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(languageOptions, id: \.1) { label, code in
                            IOSSheetPillChip(title: label, selected: search.languages == code, accessibilityPrefix: "字幕语言 ") {
                                IOSHaptics.selection()
                                search.languages = code
                                triggerSearch()
                            }
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)

                if let message = search.message {
                    HStack(spacing: 8) {
                        if search.busy { ProgressView().tint(.white).controlSize(.small) }
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(search.downloadedTitle != nil ? Cinema.online : ObsidianPlayer.textSecondary)
                    }
                }

                if !model.cachedItems.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("已保存（\(model.cachedItems.count)）")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(ObsidianPlayer.textSecondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(model.cachedItems) { cachedSubtitleChip($0) }
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(search.results) { subtitleResultRow($0, search: search) }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 28)
            }
        }
        .task {
            guard let request = player.current else { return }
            if let (scope, hash) = await player.subtitleIdentity(for: request) {
                model.scope = scope
                model.movieHash = hash
                model.cachedItems = await player.subtitleCache.all(scope: scope)
                model.activeFile = await player.subtitleCache.selected(scope: scope)?.file
            }
            model.search.search(request: request, movieHash: model.movieHash)
        }
        .onDisappear { model.search.cancel() }
    }

    private func cachedSubtitleChip(_ cached: SubtitleCache.Cached) -> some View {
        let isActive = model.activeFile == cached.file
        return HStack(spacing: 6) {
            Button {
                guard let scope = model.scope else { return }
                IOSHaptics.selection()
                model.activeFile = cached.file
                player.mountCachedSubtitle(cached)
                Task { await player.subtitleCache.setActive(scope: scope, file: cached.file) }
                overlay.showToast(icon: "captions.bubble.fill", text: "已切换字幕")
            } label: {
                HStack(spacing: 4) {
                    if isActive { Image(systemName: "checkmark").font(.caption2.weight(.bold)) }
                    Text(cached.title).font(.footnote.weight(isActive ? .semibold : .medium)).lineLimit(1)
                }
                .foregroundStyle(isActive ? ObsidianPlayer.background : ObsidianPlayer.textPrimary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("切换使用已保存字幕 \(cached.title)")

            Button {
                guard let scope = model.scope else { return }
                IOSHaptics.light()
                Task {
                    await player.removeCachedSubtitle(cached, scope: scope)
                    model.cachedItems = await player.subtitleCache.all(scope: scope)
                    model.activeFile = await player.subtitleCache.selected(scope: scope)?.file
                    await store.refreshCacheMetadata()
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(isActive ? ObsidianPlayer.background.opacity(0.70) : ObsidianPlayer.textSecondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("移除已保存字幕 \(cached.title)")
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(height: 36)
        .background(isActive ? Color.white : Color.white.opacity(0.10), in: Capsule())
        .frame(minHeight: 44)
    }

    private func subtitleResultRow(_ subtitle: OpenSubtitle, search: OnlineSubtitleSearch) -> some View {
        let isDownloading = search.downloadingID == subtitle.id
        let cached = model.cachedItems.first { $0.remoteID == subtitle.id || $0.title == subtitle.title }
        return Button {
            guard let scope = model.scope else { return }
            IOSHaptics.light()
            if let cached {
                model.activeFile = cached.file
                player.mountCachedSubtitle(cached)
                Task { await player.subtitleCache.setActive(scope: scope, file: cached.file) }
                overlay.showToast(icon: "captions.bubble.fill", text: "已切换字幕")
            } else {
                model.search.download(subtitle, scope: scope, cache: player.subtitleCache) { saved in
                    Task {
                        model.cachedItems = await player.subtitleCache.all(scope: scope)
                        model.activeFile = saved.file
                        await store.refreshCacheMetadata()
                    }
                    player.mountCachedSubtitle(saved)
                    overlay.showToast(icon: "checkmark.circle", text: "已下载并加载字幕")
                }
            }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(subtitle.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(ObsidianPlayer.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 6) {
                        Text(subtitle.language.uppercased())
                            .font(.caption2.weight(.semibold).monospaced())
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: Cinema.radiusXS, style: .continuous))
                        if subtitle.filename != subtitle.title {
                            Text(subtitle.filename)
                                .font(.caption)
                                .foregroundStyle(ObsidianPlayer.textSecondary)
                                .lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 8)
                if isDownloading {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: cached != nil ? "checkmark.circle.fill" : "arrow.down.circle")
                        .font(.title3)
                        .foregroundStyle(cached != nil ? ObsidianPlayer.textPrimary : Color.white.opacity(0.76))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(minHeight: 54)
            .background(cached != nil ? Color.white.opacity(0.14) : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
        }
        .buttonStyle(IOSPressScaleStyle(scale: 0.985))
        .accessibilityLabel(cached != nil ? "使用已下载字幕 \(subtitle.title)" : "下载字幕 \(subtitle.title)")
        .disabled(search.busy || model.scope == nil)
    }

    private func triggerSearch() {
        guard let request = player.current else { return }
        model.search.search(request: request, movieHash: model.movieHash)
    }
}
#endif

#if os(iOS)
import SwiftUI
import UIKit

@MainActor
private final class IOSSubtitleSheetState: ObservableObject {
    enum Slot { case primary, secondary }
    @Published var slot: Slot = .primary
}

// MARK: - 2. Subtitles Sheet (Primary, Secondary Bilingual, Style, Position & Bitmap Tuning)

struct IOSSubtitlesSheet: View {
    let player: PlaybackSession
    @ObservedObject var store: VesperStore
    @ObservedObject var overlay: IOSPlayerOverlayState
    @StateObject private var sheetState = IOSSubtitleSheetState()

    var body: some View {
        VStack(spacing: 0) {
            IOSSheetHeader(title: "字幕") { overlay.activeSheet = nil }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if player.subtitles.count >= 2 {
                        slotSwitcherBar
                    }

                    if let message = player.subtitleNotice ?? (player.hasBurnedInSubtitles
                        ? "字幕由服务器烧录，随视频显示"
                        : (player.videoReady && player.subtitles.isEmpty ? "当前片源没有可用字幕" : nil)) {
                        Text(message)
                            .font(.system(size: 12))
                            .foregroundStyle(ObsidianPlayer.textSecondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                    }

                    if sheetState.slot == .primary || player.subtitles.count < 2 {
                        primaryTrackList
                    } else {
                        secondaryTrackList
                    }

                    if player.isBilingualActive {
                        bilingualLayoutCard
                    }

                    subtitleStyleSection

                    IOSDelayControlCard(title: "字幕延迟", value: player.controls.subtitleDelay, step: 0.1, unit: "s") {
                        player.setSubtitleDelay($0)
                    }

                    HStack(spacing: 10) {
                        Button {
                            overlay.activeSheet = nil
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                overlay.fileImporterPresented = true
                            }
                        } label: {
                            Label("导入本地字幕", systemImage: "folder")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(ObsidianPlayer.textPrimary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 42)
                                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .accessibilityLabel("导入本地字幕")

                        if player.current != nil {
                            Button { overlay.activeSheet = .subtitleSearch } label: {
                                Label("在线搜索", systemImage: "magnifyingglass")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(ObsidianPlayer.background)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 42)
                                    .background(Color.white.opacity(0.95), in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .accessibilityLabel("在线搜索字幕")
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
                .overlayVerticalScrollBar()
            }
        }
    }

    private var slotSwitcherBar: some View {
        HStack(spacing: 4) {
            slotTabButton(title: "主字幕", active: sheetState.slot == .primary, hasDot: false) {
                sheetState.slot = .primary
            }
            slotTabButton(title: "副字幕（双语）", active: sheetState.slot == .secondary, hasDot: player.isBilingualActive) {
                sheetState.slot = .secondary
            }
        }
        .padding(3)
        .background(Color.white.opacity(0.08), in: Capsule())
    }

    private func slotTabButton(title: String, active: Bool, hasDot: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 13, weight: active ? .semibold : .medium))
                if hasDot {
                    Circle()
                        .fill(active ? ObsidianPlayer.background : Color.white.opacity(0.90))
                        .frame(width: 5, height: 5)
                }
            }
            .foregroundStyle(active ? ObsidianPlayer.background : Color.white.opacity(0.80))
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .background(active ? Color.white : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(title)
    }

    private var primaryTrackList: some View {
        VStack(spacing: 8) {
            if !player.hasBurnedInSubtitles || !player.subtitles.isEmpty {
                IOSSheetOptionRow(
                    title: player.hasBurnedInSubtitles ? "关闭额外字幕" : "关闭字幕",
                    selected: !player.subtitles.contains(where: \.selected)
                ) {
                    player.subtitle("no")
                    overlay.activeSheet = nil
                    overlay.revealControls(autoHide: true)
                }
            }
            ForEach(player.subtitles) { track in
                let display = PlayerTrackFormatter.displayTrackTitle(track.title)
                let baseDetail = track.title == display ? nil : track.title
                let detail = track.secondarySelected
                    ? [baseDetail, "当前为副字幕"].compactMap { $0 }.joined(separator: " · ")
                    : baseDetail
                IOSSheetOptionRow(title: display, detail: detail, selected: track.selected) {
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
                    player.secondarySubtitle(track.id)
                    overlay.revealControls(autoHide: true)
                }
                .opacity(compatible ? 1.0 : 0.45)
                .disabled(!compatible)
            }
        }
    }

    private var bilingualLayoutCard: some View {
        HStack(spacing: 8) {
            Text("双语布局").font(.system(size: 13, weight: .medium))
            Spacer()
            ForEach(BilingualSubtitleLayout.allCases) { layout in
                IOSSheetPillChip(
                    title: layout.title,
                    selected: player.bilingualSubtitleLayout == layout,
                    accessibilityPrefix: "双语布局"
                ) {
                    player.bilingualSubtitleLayout = layout
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
    }

    @ViewBuilder
    private var subtitleStyleSection: some View {
        switch player.subtitleSizeCapability {
        case .adjustable:
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("字号").font(.system(size: 13, weight: .medium))
                    Spacer()
                    ForEach([("小", 0.85), ("标准", 1.0), ("大", 1.25)], id: \.0) { label, scale in
                        IOSSheetPillChip(title: label, selected: abs(player.subtitleScale - scale) < 0.05, accessibilityPrefix: "字幕字号") {
                            player.subtitleScale = scale
                        }
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(SubtitleStylePreset.allCases) { preset in
                            IOSSheetPillChip(title: preset.title, selected: player.subtitleStylePreset == preset, accessibilityPrefix: "字幕样式") {
                                player.subtitleStylePreset = preset
                            }
                        }
                    }
                    .hideHorizontalScrollBar()
                }
                .scrollIndicators(.hidden)
                .fixedSize(horizontal: false, vertical: true)
                subtitleHeightSliderRow
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
        case .bitmap(let kind):
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("\(kind) 图片字幕").font(.system(size: 13, weight: .medium))
                    Spacer()
                    IOSSheetPillChip(title: "柔化去锯齿", selected: player.bitmapSubtitleSoften, accessibilityPrefix: "图片字幕") {
                        player.bitmapSubtitleSoften.toggle()
                    }
                    IOSSheetPillChip(title: "灰度显示", selected: player.bitmapSubtitleGrayscale, accessibilityPrefix: "图片字幕") {
                        player.bitmapSubtitleGrayscale.toggle()
                    }
                }
                subtitleHeightSliderRow
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
        case .none:
            EmptyView()
        }
    }

    private var subtitleHeightSliderRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("字幕高度").font(.system(size: 13, weight: .medium))
                Spacer()
                Text(SubtitleRenderConfig.formattedPositionOffset(player.subtitlePosition))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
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
}

// MARK: - 3. Online Subtitle Search Sheet (OpenSubtitles + SubtitleCache)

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
                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 13))
                            .foregroundStyle(ObsidianPlayer.textSecondary)
                        TextField("留空自动匹配，或输入英文原名", text: $search.keyword)
                            .font(.system(size: 14))
                            .foregroundStyle(ObsidianPlayer.textPrimary)
                            .submitLabel(.search)
                            .onSubmit { triggerSearch() }
                            .accessibilityLabel("在线字幕搜索关键词")
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))

                    Button {
                        if search.busy { model.search.cancel() } else { triggerSearch() }
                    } label: {
                        Text(search.busy ? "取消" : "搜索")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(search.busy ? ObsidianPlayer.textPrimary : ObsidianPlayer.background)
                            .padding(.horizontal, 16)
                            .frame(height: 40)
                            .background(search.busy ? Color.white.opacity(0.12) : Color.white.opacity(0.95), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .accessibilityLabel(search.busy ? "取消搜索" : "执行字幕搜索")
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(languageOptions, id: \.1) { label, code in
                            IOSSheetPillChip(title: label, selected: search.languages == code, accessibilityPrefix: "字幕语言 ") {
                                search.languages = code
                                triggerSearch()
                            }
                        }
                    }
                    .hideHorizontalScrollBar()
                }
                .scrollIndicators(.hidden)
                .fixedSize(horizontal: false, vertical: true)

                if let message = search.message {
                    HStack(spacing: 8) {
                        if search.busy { ProgressView().tint(.white).controlSize(.small) }
                        Text(message)
                            .font(.system(size: 12))
                            .foregroundStyle(search.downloadedTitle != nil ? Cinema.online : ObsidianPlayer.textSecondary)
                    }
                }

                if !model.cachedItems.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("已保存（\(model.cachedItems.count)）")
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(ObsidianPlayer.textSecondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(model.cachedItems) { cachedSubtitleChip($0) }
                            }
                            .hideHorizontalScrollBar()
                        }
                        .scrollIndicators(.hidden)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 10)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(search.results) { subtitleResultRow($0, search: search) }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
                .overlayVerticalScrollBar()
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
                model.activeFile = cached.file
                player.mountCachedSubtitle(cached)
                Task { await player.subtitleCache.setActive(scope: scope, file: cached.file) }
                overlay.showToast(icon: "captions.bubble.fill", text: "已切换字幕")
            } label: {
                HStack(spacing: 4) {
                    if isActive { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)) }
                    Text(cached.title).font(.system(size: 12, weight: isActive ? .semibold : .medium)).lineLimit(1)
                }
                .foregroundStyle(isActive ? ObsidianPlayer.background : ObsidianPlayer.textPrimary)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityLabel("切换使用已保存字幕 \(cached.title)")

            Button {
                guard let scope = model.scope else { return }
                Task {
                    await player.removeCachedSubtitle(cached, scope: scope)
                    model.cachedItems = await player.subtitleCache.all(scope: scope)
                    model.activeFile = await player.subtitleCache.selected(scope: scope)?.file
                    await store.refreshCacheMetadata()
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isActive ? ObsidianPlayer.background.opacity(0.70) : ObsidianPlayer.textSecondary)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityLabel("移除已保存字幕 \(cached.title)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(isActive ? Color.white : Color.white.opacity(0.10), in: Capsule())
    }

    private func subtitleResultRow(_ subtitle: OpenSubtitle, search: OnlineSubtitleSearch) -> some View {
        let isDownloading = search.downloadingID == subtitle.id
        let cached = model.cachedItems.first { $0.remoteID == subtitle.id || $0.title == subtitle.title }
        return Button {
            guard let scope = model.scope else { return }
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
                VStack(alignment: .leading, spacing: 4) {
                    Text(subtitle.title).font(.system(size: 13, weight: .medium)).foregroundStyle(ObsidianPlayer.textPrimary).lineLimit(2).multilineTextAlignment(.leading)
                    HStack(spacing: 6) {
                        Text(subtitle.language.uppercased()).font(.system(size: 10, weight: .semibold, design: .monospaced)).padding(.horizontal, 6).padding(.vertical, 2).background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: Cinema.radiusXS, style: .continuous))
                        if subtitle.filename != subtitle.title {
                            Text(subtitle.filename).font(.system(size: 11)).foregroundStyle(ObsidianPlayer.textSecondary).lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 8)
                if isDownloading { ProgressView().tint(.white).controlSize(.small) } else {
                    Image(systemName: cached != nil ? "checkmark.circle.fill" : "arrow.down.circle").font(.system(size: cached != nil ? 16 : 18)).foregroundStyle(cached != nil ? ObsidianPlayer.textPrimary : Color.white.opacity(0.76))
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(cached != nil ? Color.white.opacity(0.12) : Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(cached != nil ? "使用已下载字幕 \(subtitle.title)" : "下载字幕 \(subtitle.title)")
        .disabled(search.busy || model.scope == nil)
    }

    private func triggerSearch() {
        guard let request = player.current else { return }
        model.search.search(request: request, movieHash: model.movieHash)
    }
}
#endif

import AppKit
import SwiftUI

struct HomePage: View {
    @ObservedObject var store: VesperStore
    @ObservedObject var carousel: CarouselModel
    let show: (JellyfinItem) -> Void
    let play: (JellyfinItem) -> Void
    var openLibrary: ((String, String) -> Void)? = nil
    var onAmbientImage: ((NSImage, String) -> Void)? = nil
    var onAmbientItem: ((JellyfinItem) -> Void)? = nil
    @StateObject private var stageShelfController = HorizontalShelfController()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isContinueWatchingMode: Bool { !store.continueWatching.isEmpty }

    private var stageItems: [JellyfinItem] {
        if !store.continueWatching.isEmpty {
            return Array(store.continueWatching.prefix(8))
        }
        if store.demo {
            let items = store.shelves.flatMap(\.items)
            let curated = ["demo-dune", "demo-br2049", "demo-interstellar", "demo-severance"]
                .compactMap { id in items.first { $0.id == id } }
            if !curated.isEmpty { return curated }
        }
        var seen: Set<String> = []
        return store.shelves.flatMap(\.items)
            .filter { seen.insert($0.id).inserted }
            .prefix(4)
            .map { $0 }
    }

    private var activeStageItem: JellyfinItem? {
        guard !stageItems.isEmpty else { return nil }
        return stageItems[min(max(carousel.index, 0), stageItems.count - 1)]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                if let active = activeStageItem {
                    unifiedStage(active: active, items: stageItems)
                        .id("stage")
                } else if store.loading {
                    VStack(spacing: 12) {
                        ProgressView()
                            .controlSize(.regular)
                            .tint(.white)
                        Text("正在载入媒体库…")
                            .font(.system(size: 13))
                            .foregroundStyle(Cinema.secondary)
                    }
                    .padding(.top, 140)
                    .frame(maxWidth: .infinity)
                } else {
                    ContentUnavailableView {
                        Label("媒体库暂无内容", systemImage: "film.stack")
                    } actions: {
                        if store.connected || store.showingOfflineCache {
                            Button("重新载入") {
                                Task {
                                    if store.showingOfflineCache && !store.connected {
                                        await store.restore()
                                    } else {
                                        await store.reload()
                                    }
                                }
                            }
                            .buttonStyle(CinemaButtonStyle())
                        }
                    }
                    .padding(.top, 120)
                    .frame(maxWidth: .infinity)
                }

                ForEach(store.shelves) { section in
                    if !section.items.isEmpty {
                        let libName = store.libraries.first(where: { $0.id == section.libraryID })?.name
                        HomePosterShelf(
                            title: section.title,
                            items: section.items,
                            client: store.client,
                            cacheServerAddress: store.cacheServerAddress,
                            show: show,
                            play: play,
                            mark: { item, favorite, watched in
                                Task { _ = await store.mark(item, favorite: favorite, watched: watched) }
                            },
                            onOpenAll: libName.map { name in { openLibrary?(section.libraryID, name) } }
                        )
                        .id(section.id)
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.bottom, 96)
            .background(alignment: .top) {
                BrowseScrollOffsetReader(coordinateSpaceName: "homeScroll")
            }
        }
        .scrollPosition(id: $carousel.verticalPosition)
        .coordinateSpace(name: "homeScroll")
        .scrollIndicators(.hidden)
        .onAppear {
            if let active = activeStageItem {
                onAmbientItem?(active)
            }
        }
        .onChange(of: activeStageItem?.id) { _, _ in
            if let active = activeStageItem {
                onAmbientItem?(active)
            }
        }
    }

    private func unifiedStage(active: JellyfinItem, items: [JellyfinItem]) -> some View {
        let isFav = active.userData?.isFavorite == true
        let activeIdx = min(max(carousel.index, 0), max(items.count - 1, 0))

        return ZStack(alignment: .bottomLeading) {
            // Dynamic full-bleed stage backdrop
            MediaArtwork(
                item: active,
                client: store.client,
                cacheServerAddress: store.cacheServerAddress,
                wide: true,
                onImageLoaded: { image in
                    onAmbientImage?(image, "\(active.id)-wide")
                }
            )
            .id(active.id)
            .transition(reduceMotion ? .identity : .opacity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.38), value: active.id)

            // Cinema Obsidian edge scrims
            LinearGradient(
                colors: [Cinema.background.opacity(0.95), Cinema.background.opacity(0.58), .clear],
                startPoint: .leading,
                endPoint: .trailing
            )
            LinearGradient(
                colors: [Color.black.opacity(0.28), Cinema.background.opacity(0.32), Cinema.background],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 0) {
                // Editorial hero metadata & primary actions with locked slot heights
                // so hovering across Continue Watching cards produces 0pt vertical/font jump.
                VStack(alignment: .leading, spacing: 8) {
                    Group {
                        if let overline = stageOverline(for: active) {
                            Text(overline)
                                .font(.system(size: 11, weight: .medium))
                                .tracking(active.type == "Episode" ? 0.4 : 2.0)
                                .foregroundStyle(Color.white.opacity(0.62))
                                .lineLimit(1)
                        } else {
                            Color.clear
                        }
                    }
                    .frame(height: 16, alignment: .leading)

                    Text(active.title)
                        .font(.system(size: 34, weight: .bold))
                        .foregroundStyle(Cinema.text)
                        .lineLimit(1)
                        .frame(height: 42, alignment: .leading)
                        .shadow(color: .black.opacity(0.42), radius: 12, y: 2)

                    stageMetadataRow(for: active)
                        .frame(height: 18, alignment: .leading)

                    Group {
                        if let overview = active.overview?.trimmingCharacters(in: .whitespacesAndNewlines), !overview.isEmpty {
                            Text(overview)
                                .font(.system(size: 13))
                                .lineSpacing(3)
                                .foregroundStyle(Color.white.opacity(0.72))
                                .lineLimit(2)
                        } else {
                            Color.clear
                        }
                    }
                    .frame(maxWidth: 540, minHeight: 38, maxHeight: 38, alignment: .topLeading)

                    HStack(spacing: 10) {
                        Button { play(active) } label: {
                            Label(primaryActionLabel(for: active), systemImage: "play.fill")
                        }
                        .buttonStyle(CinemaButtonStyle(primary: true))

                        Button { show(active) } label: {
                            Text(active.isSeries || active.type == "Episode" ? "详情与选集" : "详情")
                        }
                        .buttonStyle(CinemaButtonStyle())

                        Button {
                            Task { _ = await store.mark(active, favorite: !isFav) }
                        } label: {
                            Image(systemName: isFav ? "heart.fill" : "heart")
                        }
                        .buttonStyle(CinemaButtonStyle(iconOnly: true))
                        .accessibilityLabel(isFav ? "取消收藏" : "收藏")
                    }
                    .padding(.top, 4)
                }
                .padding(.top, 76)
                .padding(.horizontal, Cinema.sidePadding)

                Spacer(minLength: 24)

                // Docked 16:9 Continue Watching (or fallback highlights) filmstrip
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text(isContinueWatchingMode ? "继续观看" : "精选放映")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.84))
                        Spacer()
                    }
                    .padding(.horizontal, Cinema.sidePadding)

                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                StageFilmstripCard(
                                    item: item,
                                    client: store.client,
                                    cacheServerAddress: store.cacheServerAddress,
                                    isActive: index == activeIdx,
                                    onActivate: {
                                        if carousel.index != index {
                                            carousel.index = index
                                        }
                                    },
                                    show: { show(item) },
                                    play: { play(item) },
                                    mark: { favorite, watched in
                                        Task { _ = await store.mark(item, favorite: favorite, watched: watched) }
                                    },
                                    hideFromContinueWatching: isContinueWatchingMode ? {
                                        store.hideFromContinueWatching(item)
                                    } : nil
                                )
                                .frame(width: 224)
                            }
                        }
                        .padding(.horizontal, Cinema.sidePadding)
                        .padding(.vertical, 6)
                        .hideHorizontalScrollBar(controller: stageShelfController)
                    }
                    .scrollIndicators(.hidden)
                    .fixedSize(horizontal: false, vertical: true)
                    .shelfEdgeControls(
                        controller: stageShelfController,
                        buttonOffsetY: -11,
                        buttonSize: 38,
                        edgeInset: 14,
                        fadeColor: Cinema.background.opacity(0.90)
                    )
                }
                .padding(.bottom, 12)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 500)
        .clipped()
    }

    private func stageOverline(for item: JellyfinItem) -> String? {
        if item.type == "Episode" {
            let ep = item.episodeLabel
            if !ep.isEmpty && ep != item.title {
                return ep
            }
        }
        if let original = item.originalTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !original.isEmpty, original.caseInsensitiveCompare(item.title) != .orderedSame {
            return original.uppercased()
        }
        return nil
    }

    private func stageMetadataRow(for item: JellyfinItem) -> some View {
        var parts: [String] = []
        if let year = item.productionYear { parts.append(String(year)) }
        if let genres = item.genres?.prefix(2).joined(separator: " / "), !genres.isEmpty {
            parts.append(genres)
        }
        if let timeText = StageTimeFormatter.stageDurationText(for: item) {
            parts.append(timeText)
        }
        if let rating = item.communityRating {
            parts.append("评分 \(rating.formatted(.number.precision(.fractionLength(1))))")
        }

        return HStack(spacing: 7) {
            ForEach(Array(parts.enumerated()), id: \.offset) { idx, part in
                if idx > 0 {
                    Text("·").foregroundStyle(Color.white.opacity(0.32))
                }
                Text(part)
                    .fontWeight(idx == 0 ? .medium : .regular)
                    .foregroundStyle(idx == 0 ? Cinema.text : Color.white.opacity(0.75))
            }
        }
        .font(.system(size: 12))
        .monospacedDigit()
    }

    private func primaryActionLabel(for item: JellyfinItem) -> String {
        if item.type == "Episode", let season = item.parentIndexNumber, let ep = item.indexNumber {
            let code = String(format: "S%dE%02d", season, ep)
            return item.progress > 0 ? "续播 \(code)" : "播放 \(code)"
        }
        return item.progress > 0 ? "继续观看" : "立即播放"
    }
}

private struct HomePosterShelf: View {
    let title: String
    let items: [JellyfinItem]
    let client: JellyfinClient?
    var cacheServerAddress: URL? = nil
    let show: (JellyfinItem) -> Void
    let play: (JellyfinItem) -> Void
    let mark: (JellyfinItem, Bool?, Bool?) -> Void
    var onOpenAll: (() -> Void)? = nil

    @StateObject private var shelfController = HorizontalShelfController()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Cinema.text)
                Spacer()
                if let onOpenAll {
                    ShelfAllLink(action: onOpenAll)
                }
            }
            .padding(.horizontal, Cinema.sidePadding)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 16) {
                    ForEach(items) { item in
                        PosterCard(
                            item: item,
                            client: client,
                            cacheServerAddress: cacheServerAddress,
                            show: { show(item) },
                            play: { play(item) },
                            mark: { favorite, watched in
                                mark(item, favorite, watched)
                            }
                        )
                        .frame(width: 152)
                    }
                }
                .padding(.horizontal, Cinema.sidePadding)
                .padding(.vertical, 10)
                .hideHorizontalScrollBar(controller: shelfController)
            }
            .scrollIndicators(.hidden)
            .fixedSize(horizontal: false, vertical: true)
            .shelfEdgeControls(
                controller: shelfController,
                buttonOffsetY: -20,
                buttonSize: 40,
                edgeInset: 14
            )
        }
    }
}

private struct StageFilmstripCard: View {
    let item: JellyfinItem
    let client: JellyfinClient?
    var cacheServerAddress: URL? = nil
    let isActive: Bool
    let onActivate: () -> Void
    let show: () -> Void
    let play: () -> Void
    let mark: (Bool?, Bool?) -> Void
    var hideFromContinueWatching: (() -> Void)? = nil

    @StateObject private var hover = HoverState()
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button(action: show) {
                MediaArtwork(item: item, client: client, cacheServerAddress: cacheServerAddress, wide: true)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .background(Cinema.surface)
                    .overlay(alignment: .bottom) {
                        if item.progress > 0 {
                            LinearGradient(
                                colors: [.clear, Color.black.opacity(0.82)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .frame(height: 28)
                            .overlay(alignment: .bottom) {
                                GeometryReader { geo in
                                    Capsule()
                                        .fill(Cinema.progressTrack)
                                        .overlay(alignment: .leading) {
                                            Capsule()
                                                .fill(Cinema.progressPlayed)
                                                .frame(width: geo.size.width * item.progress)
                                        }
                                }
                                .frame(height: 3)
                                .padding(.horizontal, 10)
                                .padding(.bottom, 8)
                            }
                            .allowsHitTesting(false)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Cinema.cardRadius))
                    .overlay {
                        RoundedRectangle(cornerRadius: Cinema.cardRadius)
                            .strokeBorder(
                                isActive ? Color.white.opacity(0.75) : Cinema.specularHighlight,
                                lineWidth: isActive ? 1.5 : 1
                            )
                            .allowsHitTesting(false)
                    }
                    .opacity(isActive || hover.active ? 1.0 : 0.80)
                    .shadow(color: .black.opacity(isActive ? 0.55 : 0.35), radius: isActive ? 18 : 10, y: 8)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .focused($focused)
            .accessibilityLabel(item.title)
            .overlay {
                if hover.active {
                    ZStack {
                        RoundedRectangle(cornerRadius: Cinema.cardRadius)
                            .fill(Color.black.opacity(0.32))
                            .allowsHitTesting(false)

                        Button(action: play) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Cinema.background)
                                .offset(x: 1)
                                .frame(width: 36, height: 36)
                                .background(Color.white.opacity(0.95), in: Circle())
                                .shadow(color: .black.opacity(0.45), radius: 12, y: 4)
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .accessibilityLabel("直接续播 \(item.title)")
                        .help("直接续播")
                    }
                    .transition(reduceMotion ? .identity : .opacity)
                }
            }
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: Cinema.cardRadius + 3)
                        .strokeBorder(Cinema.focusRing, lineWidth: 2)
                        .padding(-4)
                        .allowsHitTesting(false)
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(item.title)
                    .font(.system(size: 13, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(isActive ? Cinema.text : Color.white.opacity(0.75))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let badge = StageTimeFormatter.shortSubtitle(for: item) {
                    Text(badge)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(Cinema.muted)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 2)
        }
        .offset(y: reduceMotion || !hover.active ? 0 : -3)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: hover.active)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isActive)
        .onHover { hovering in
            hover.active = hovering
            if hovering { onActivate() }
        }
        .onChange(of: focused) { _, isFocused in
            if isFocused { onActivate() }
        }
        .contextMenu {
            Button("立即播放", action: play)
            Button("查看详情", action: show)
            Divider()
            Button(item.userData?.played == true ? "标为未看" : "标为已看") {
                mark(nil, item.userData?.played != true)
            }
            Button(item.userData?.isFavorite == true ? "取消收藏" : "加入收藏") {
                mark(item.userData?.isFavorite != true, nil)
            }
            if let hideFromContinueWatching {
                Divider()
                Button("从「继续观看」隐藏", action: hideFromContinueWatching)
            }
        }
    }
}

private enum StageTimeFormatter {
    static func stageDurationText(for item: JellyfinItem) -> String? {
        if item.seconds <= 0 { return nil }
        if item.progress > 0 && item.progress < 0.99 {
            let remainingSeconds = max(item.seconds - item.position, 60)
            return "剩 \(formatMinutes(Int(remainingSeconds / 60)))"
        }
        return formatMinutes(Int(item.seconds / 60))
    }

    static func shortSubtitle(for item: JellyfinItem) -> String? {
        if item.type == "Episode", let s = item.parentIndexNumber, let e = item.indexNumber {
            return String(format: "S%dE%02d", s, e)
        }
        if item.seconds > 0 && item.progress > 0 && item.progress < 0.99 {
            let rem = max(Int((item.seconds - item.position) / 60), 1)
            return "剩 \(formatMinutes(rem))"
        }
        return item.productionYear.map(String.init)
    }

    private static func formatMinutes(_ totalMinutes: Int) -> String {
        let clamped = max(totalMinutes, 1)
        let hours = clamped / 60
        let mins = clamped % 60
        if hours > 0 && mins > 0 {
            return "\(hours) 小时 \(mins) 分"
        } else if hours > 0 {
            return "\(hours) 小时"
        } else {
            return "\(mins) 分钟"
        }
    }
}

@MainActor final class CarouselModel: ObservableObject {
    @Published var index = 0
    @Published var verticalPosition: String?
}

struct PosterCard: View {
    let item: JellyfinItem
    let client: JellyfinClient?
    var cacheServerAddress: URL? = nil
    var wide = false
    var selecting = false
    var selected = false
    let show: () -> Void
    let play: () -> Void
    let mark: (Bool?, Bool?) -> Void
    var hideFromContinueWatching: (() -> Void)? = nil
    var onCommandSelect: (() -> Void)? = nil
    var onStartSelect: (() -> Void)? = nil

    @StateObject private var hover = HoverState()
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isWatched: Bool { item.userData?.played == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button {
                if let onCommandSelect, NSEvent.modifierFlags.contains(.command) {
                    onCommandSelect()
                } else {
                    show()
                }
            } label: {
                MediaArtwork(item: item, client: client, cacheServerAddress: cacheServerAddress, wide: wide)
                    .aspectRatio(wide ? 16.0 / 9 : 2.0 / 3, contentMode: .fit)
                    .saturation(isWatched ? 0.84 : 1.0)
                    .background(Cinema.surface)
                    .clipShape(RoundedRectangle(cornerRadius: Cinema.cardRadius))
                    .overlay {
                        RoundedRectangle(cornerRadius: Cinema.cardRadius)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(hover.active ? 0.14 : 0.08),
                                        .clear,
                                        .clear
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                            .allowsHitTesting(false)
                    }
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .focused($focused)
            .accessibilityLabel(item.title)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .overlay {
                // Multi-select state overlay (distinct from keyboard focus ring)
                if selecting {
                    ZStack(alignment: .topTrailing) {
                        if selected {
                            RoundedRectangle(cornerRadius: Cinema.cardRadius)
                                .fill(Color.white.opacity(0.12))
                                .overlay {
                                    RoundedRectangle(cornerRadius: Cinema.cardRadius)
                                        .strokeBorder(Color.white, lineWidth: 2)
                                }
                        }

                        ZStack {
                            Circle()
                                .fill(selected ? Color.white : Color.black.opacity(0.50))
                                .overlay {
                                    if !selected {
                                        Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 1.25)
                                    }
                                }
                            if selected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(Cinema.background)
                            }
                        }
                        .frame(width: 20, height: 20)
                        .padding(9)
                    }
                    .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topTrailing) {
                // Restrained achromatic badges (zero colored stickers)
                if !selecting && !hover.active {
                    if isWatched {
                        ZStack {
                            Circle()
                                .fill(Color.black.opacity(0.56))
                                .overlay {
                                    Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75)
                                }
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.92))
                        }
                        .frame(width: 20, height: 20)
                        .padding(9)
                        .allowsHitTesting(false)
                        .accessibilityLabel("已观看")
                    } else if item.isSeries, let unplayed = item.userData?.unplayedItemCount, unplayed > 0 {
                        Text("\(unplayed)")
                            .font(.system(size: 10, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(Color.white.opacity(0.92))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.60), in: Capsule())
                            .overlay {
                                Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                            }
                            .padding(9)
                            .allowsHitTesting(false)
                    }
                }
            }
            .overlay {
                // Pure cinema hover overlay: centered luminous white play + stable top-right ••• menu
                if !selecting {
                    ZStack {
                        if hover.active {
                            RoundedRectangle(cornerRadius: Cinema.cardRadius)
                                .fill(
                                    LinearGradient(
                                        colors: [.clear, Color.black.opacity(0.18), Color.black.opacity(0.72)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .allowsHitTesting(false)

                            if item.type != "BoxSet" {
                                Button(action: play) {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(Cinema.background)
                                        .offset(x: 1)
                                        .frame(width: 40, height: 40)
                                        .background(Color.white.opacity(0.95), in: Circle())
                                        .shadow(color: .black.opacity(0.55), radius: 14, y: 5)
                                }
                                .buttonStyle(.plain)
                                .focusEffectDisabled()
                                .help("播放 \(item.title)")
                                .accessibilityLabel("播放 \(item.title)")
                            }
                        }

                        Menu {
                            cardMenuItems
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.92))
                                .frame(width: 28, height: 28)
                                .background(Color.black.opacity(0.58), in: Circle())
                                .overlay {
                                    Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                                }
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .padding(8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .opacity(hover.active ? 1 : 0)
                        .allowsHitTesting(hover.active)
                        .help("更多操作")
                        .accessibilityLabel("更多操作")
                    }
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hover.active)
                }
            }
            .overlay {
                // Keyboard focus ring: 2pt #D6E4FF outer ring with 3pt offset (distinct from multi-select)
                if focused {
                    RoundedRectangle(cornerRadius: Cinema.cardRadius + 3)
                        .strokeBorder(Cinema.focusRing, lineWidth: 2)
                        .padding(-4)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottom) {
                // Progress bar for partially watched items (both wide and 2:3 cards)
                if item.progress > 0 && item.userData?.played != true {
                    GeometryReader { geometry in
                        Capsule()
                            .fill(Cinema.progressTrack)
                            .overlay(alignment: .leading) {
                                Capsule()
                                    .fill(Cinema.progressPlayed)
                                    .frame(width: geometry.size.width * item.progress)
                            }
                    }
                    .frame(height: 2.5)
                    .padding(9)
                    .allowsHitTesting(false)
                }
            }
            .shadow(
                color: .black.opacity(hover.active ? 0.56 : 0.36),
                radius: hover.active ? 20 : 12,
                y: hover.active ? 10 : 6
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Cinema.text.opacity(0.92))
                    .lineLimit(1)
                Text(subtitleText)
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(Cinema.muted)
                    .lineLimit(1)
            }
            .padding(.horizontal, 2)
        }
        .scaleEffect(reduceMotion || !hover.active ? 1.0 : 1.015)
        .offset(y: reduceMotion || !hover.active ? 0 : -4)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: hover.active)
        .onHover { hover.active = $0 }
        .contextMenu { cardMenuItems }
    }

    private var subtitleText: String {
        if item.type == "BoxSet" { return "合集" }
        if item.type == "Episode" { return item.episodeLabel }
        let kind = item.isSeries ? "剧集" : "电影"
        if let year = item.productionYear { return "\(year) · \(kind)" }
        return kind
    }

    @ViewBuilder
    private var cardMenuItems: some View {
        if item.type == "BoxSet" {
            Button("打开合集", action: show)
        } else {
            Button("立即播放", action: play)
            Button("查看详情", action: show)
            Divider()
            Button(isWatched ? "标为未看" : "标记为已看") { mark(nil, !isWatched) }
            Button(item.userData?.isFavorite == true ? "取消收藏" : "加入我的收藏") {
                mark(item.userData?.isFavorite != true, nil)
            }
            if let onStartSelect {
                Divider()
                Button("批量选择…", action: onStartSelect)
            }
        }
    }
}

struct CatalogPage: View {
    @ObservedObject var store: VesperStore
    let route: BrowseRoute
    let refreshID: UUID
    @ObservedObject var model: CatalogModel
    let show: (JellyfinItem) -> Void
    let play: (JellyfinItem) -> Void
    var onOpenCollection: ((JellyfinItem) -> Void)? = nil
    var onSelectingChanged: ((Bool) -> Void)? = nil
    var onReconnect: (() -> Void)? = nil

    @FocusState private var searchFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    catalogHeader
                        .padding(.top, Cinema.toolbarHeight + 14)

                    if let error = model.error {
                        ContentUnavailableView {
                            Label("无法载入", systemImage: "exclamationmark.circle")
                        } description: {
                            Text(error)
                        } actions: {
                            HStack(spacing: 10) {
                                Button("重试") { Task { await load() } }
                                    .buttonStyle(CinemaButtonStyle())
                                if let onReconnect {
                                    Button("重新登录", action: onReconnect)
                                        .buttonStyle(CinemaButtonStyle(primary: true))
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 48)
                    } else if model.items.isEmpty {
                        if model.loading {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .padding(.top, 64)
                        } else {
                            ContentUnavailableView(
                                route == .search && model.query.isEmpty ? "查找影片" : "暂无媒体",
                                systemImage: route == .search ? "magnifyingglass" : "film.stack"
                            )
                            .frame(maxWidth: .infinity)
                            .padding(.top, 64)
                        }
                    } else {
                        if route == .search {
                            ForEach(["Movie", "Series", "Episode"], id: \.self) { type in
                                let group = model.items.filter { $0.type == type }
                                if !group.isEmpty {
                                    Text(type == "Movie" ? "电影" : type == "Series" ? "电视剧" : "单集")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(Cinema.text)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.top, 6)
                                    grid(group)
                                }
                            }
                        } else {
                            grid(model.items)
                        }

                        if model.items.count < model.total {
                            if model.loading {
                                ProgressView()
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 16)
                            } else if let pagingError = model.pagingError {
                                VStack(spacing: 8) {
                                    Text(pagingError).font(.caption).foregroundStyle(Cinema.amber)
                                    Button("重试载入更多") { Task { await load(append: true) } }
                                        .buttonStyle(CinemaButtonStyle())
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                            } else {
                                Color.clear
                                    .frame(height: 1)
                                    .onAppear { Task { await load(append: true) } }
                            }
                        }
                    }
                }
                .padding(.horizontal, Cinema.sidePadding)
                .padding(.bottom, 96)
                .background(alignment: .top) {
                    BrowseScrollOffsetReader(coordinateSpaceName: "catalogScroll")
                }
            }
            .coordinateSpace(name: "catalogScroll")
            .scrollIndicators(.hidden)
            .scrollPosition(id: $model.scrollID)

            // Floating bottom batch-action pill (only visible in multi-select mode)
            if model.selecting {
                batchActionPill
                    .padding(.bottom, 18)
                    .padding(.horizontal, 16)
                    .transition(reduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.selecting)
        .task(id: key) {
            guard model.completedKey != key else { return }
            if route == .search {
                try? await Task.sleep(for: .milliseconds(280))
                guard !Task.isCancelled else { return }
            }
            await load()
        }
        .onAppear {
            if route == .search { searchFocused = true }
            onSelectingChanged?(model.selecting)
        }
        .onDisappear {
            onSelectingChanged?(false)
        }
        .onChange(of: model.selecting) { _, selecting in
            onSelectingChanged?(selecting)
        }
    }

    @ViewBuilder
    private var catalogHeader: some View {
        if route == .search {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Cinema.secondary)
                    TextField("搜索电影、剧集或单集", text: $model.query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .focused($searchFocused)
                    if !model.query.isEmpty {
                        Button {
                            model.query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Cinema.muted)
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .accessibilityLabel("清空搜索")
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 38)
                .background(Cinema.tonalFill, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(Cinema.specularHighlight, lineWidth: 0.75)
                }

                if !store.libraries.isEmpty {
                    Picker("搜索范围", selection: $model.searchLibraryID) {
                        Text("全部片库").tag("")
                        ForEach(store.libraries) { library in
                            Text(library.name).tag(library.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .fixedSize()
                }
            }
        } else if route == .collections {
            HStack(spacing: 12) {
                Text("全部合集")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Cinema.text)
                Spacer(minLength: 8)
                if model.total > 0 {
                    Text("共 \(model.total) 个合集")
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(Cinema.muted)
                }
            }
        } else {
            HStack(spacing: 12) {
                // Monochrome Obsidian filter pills
                HStack(spacing: 6) {
                    filterPill("全部", value: "")
                    filterPill("未观看", value: "IsUnplayed")
                    filterPill("已观看", value: "IsPlayed")
                }

                Spacer(minLength: 8)

                if model.total > 0 {
                    Text("共 \(model.total) 项")
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(Cinema.muted)
                }

                Picker("排序", selection: $model.sort) {
                    Text("最近添加").tag("DateCreated")
                    Text("名称").tag("SortName")
                    Text("评分").tag("CommunityRating")
                }
                .pickerStyle(.menu)
                .fixedSize()

                Button {
                    model.selecting.toggle()
                    if !model.selecting { model.selectedIDs.removeAll() }
                } label: {
                    Label(model.selecting ? "完成" : "多选", systemImage: model.selecting ? "checkmark" : "checkmark.circle")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(CinemaButtonStyle(primary: model.selecting))
            }
        }
    }

    private func filterPill(_ title: String, value: String) -> some View {
        let active = model.filter == value
        return Button {
            model.filter = value
        } label: {
            Text(title)
                .font(.system(size: 12, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Cinema.background : Color.white.opacity(0.72))
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(active ? Color.white : Cinema.tonalFill, in: Capsule())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }

    private var batchActionPill: some View {
        let shouldUnmarkWatched = model.filter == "IsPlayed"
        let shouldRemoveFavorite = route == .favorites
        return HStack(spacing: 10) {
            HStack(spacing: 6) {
                if model.batchWorking {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.75)
                }
                Text("已选 \(model.selectedIDs.count) 项")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Cinema.text)
            }
            .padding(.leading, 4)

            Spacer(minLength: 8)

            Button(shouldUnmarkWatched ? "标为未看" : "标为已看") { batchMark(watched: !shouldUnmarkWatched) }
                .buttonStyle(BatchPillButtonStyle())
                .disabled(model.selectedIDs.isEmpty || model.batchWorking)

            Button(shouldRemoveFavorite ? "取消收藏" : "加入收藏") { batchMark(favorite: !shouldRemoveFavorite) }
                .buttonStyle(BatchPillButtonStyle())
                .disabled(model.selectedIDs.isEmpty || model.batchWorking)

            if !model.selectedIDs.isEmpty {
                Button("清空") { model.selectedIDs.removeAll() }
                    .buttonStyle(BatchPillButtonStyle())
                    .disabled(model.batchWorking)
            }

            Button("完成") {
                model.selecting = false
                model.selectedIDs.removeAll()
            }
            .buttonStyle(BatchPillButtonStyle(primary: true))
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: 540)
        .frame(height: 50)
        .background(.ultraThinMaterial, in: Capsule())
        .background(Cinema.popover, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.14), .white.opacity(0.03)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: Cinema.hairlineWidth
                )
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.55), radius: 16, y: 6)
    }

    private func grid(_ items: [JellyfinItem]) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 136, maximum: 184), spacing: 18)],
            alignment: .leading,
            spacing: 22
        ) {
            ForEach(items) { item in
                PosterCard(
                    item: item,
                    client: store.client,
                    cacheServerAddress: store.cacheServerAddress,
                    selecting: model.selecting,
                    selected: model.selectedIDs.contains(item.id),
                    show: {
                        if model.selecting {
                            toggleSelection(for: item.id)
                        } else if route == .collections || item.type == "BoxSet", let onOpenCollection {
                            onOpenCollection(item)
                        } else {
                            show(item)
                        }
                    },
                    play: { play(item) },
                    mark: { favorite, watched in
                        Task {
                            if let updated = await store.mark(item, favorite: favorite, watched: watched),
                               let index = model.items.firstIndex(where: { $0.id == item.id }) {
                                let shouldRemove =
                                    (route == .favorites && favorite == false) ||
                                    (model.filter == "IsPlayed" && watched == false) ||
                                    (model.filter == "IsUnplayed" && watched == true)
                                if shouldRemove {
                                    model.items.remove(at: index)
                                    model.total = max(model.total - 1, model.items.count)
                                } else {
                                    model.items[index] = updated
                                }
                            }
                        }
                    },
                    onCommandSelect: (route == .search || route == .collections) ? nil : {
                        if !model.selecting {
                            model.selecting = true
                            model.selectedIDs = [item.id]
                        } else {
                            toggleSelection(for: item.id)
                        }
                    },
                    onStartSelect: (route == .search || route == .collections) ? nil : {
                        model.selecting = true
                        model.selectedIDs.insert(item.id)
                    }
                )
                .onAppear { prefetchNextPageIfNeeded(currentItemID: item.id) }
            }
        }
        .scrollTargetLayout()
        .padding(.vertical, 4)
    }

    private func toggleSelection(for id: String) {
        if !model.selectedIDs.insert(id).inserted {
            model.selectedIDs.remove(id)
        }
    }

    private func prefetchNextPageIfNeeded(currentItemID: String) {
        guard model.items.count < model.total, !model.loading, model.pagingError == nil else { return }
        let thresholdIndex = max(model.items.count - 6, 0)
        if let index = model.items.firstIndex(where: { $0.id == currentItemID }), index >= thresholdIndex {
            Task { await load(append: true) }
        }
    }

    private func batchMark(favorite: Bool? = nil, watched: Bool? = nil) {
        let targets = model.items.filter { model.selectedIDs.contains($0.id) }
        model.batchWorking = true
        Task {
            defer { model.batchWorking = false }
            for item in targets {
                if let updated = await store.mark(item, favorite: favorite, watched: watched),
                   let index = model.items.firstIndex(where: { $0.id == item.id }) {
                    let shouldRemove =
                        (route == .favorites && favorite == false) ||
                        (model.filter == "IsPlayed" && watched == false) ||
                        (model.filter == "IsUnplayed" && watched == true)
                    if shouldRemove {
                        model.items.remove(at: index)
                        model.total = max(model.total - 1, model.items.count)
                    } else {
                        model.items[index] = updated
                    }
                    model.selectedIDs.remove(item.id)
                }
            }
            if model.selectedIDs.isEmpty {
                model.selecting = false
            }
        }
    }

    private var key: CatalogLoadKey {
        CatalogLoadKey(
            query: model.query,
            searchLibraryID: model.searchLibraryID,
            sort: model.sort,
            filter: model.filter,
            refresh: refreshID,
            connected: store.connected,
            demo: store.demo,
            offlineCache: store.showingOfflineCache,
            collectionsCount: store.collections.count,
            server: store.session?.serverID,
            user: store.session?.userID
        )
    }

    private var catalogCacheKey: String? {
        guard model.filter.isEmpty else { return nil }
        switch route {
        case .library(let id, _):
            return "library:\(id):\(model.sort)"
        case .favorites:
            return "favorites:\(model.sort)"
        case .collection(let id, _):
            return "collection:\(id)"
        default:
            return nil
        }
    }

    private func load(append: Bool = false) async {
        if append && model.loading { return }
        let request = UUID()
        model.request = request
        model.loading = true
        model.error = nil
        model.pagingError = nil
        let key = key
        let isRefreshOnly = !append && model.completedKey.map {
            $0.query == key.query &&
            $0.searchLibraryID == key.searchLibraryID &&
            $0.sort == key.sort &&
            $0.filter == key.filter &&
            $0.connected == key.connected &&
            $0.demo == key.demo &&
            $0.server == key.server &&
            $0.user == key.user
        } == true
        let cacheKey = !append ? catalogCacheKey : nil
        var cachedEntry: MetadataCache.CatalogPageEntry?
        if let cacheKey, !store.demo {
            cachedEntry = await store.cachedCatalog(key: cacheKey)
            guard model.request == request, !Task.isCancelled else { return }
        }
        if let cachedEntry {
            let hydrated: [JellyfinItem]
            if case .collection = route {
                hydrated = CatalogSort.sorted(cachedEntry.items, by: model.sort)
            } else {
                hydrated = cachedEntry.items
            }
            model.items = hydrated
            model.total = cachedEntry.total
            if !isRefreshOnly {
                model.scrollID = nil
                model.selectedIDs.removeAll()
            }
            if (!isRefreshOnly && MetadataCache.isFresh(cachedEntry.cachedAt, ttl: MetadataCache.catalogTTL)) || store.client == nil {
                model.completedKey = key
                model.loading = false
                return
            }
        } else if !append && !isRefreshOnly {
            model.items = []
            model.total = 0
            model.scrollID = nil
            model.selectedIDs.removeAll()
        }
        defer { if model.request == request { model.loading = false } }
        let query = model.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if route == .search && query.isEmpty { return }
        if route == .collections {
            if !store.collections.isEmpty {
                model.items = store.collections
                model.total = store.collections.count
                model.completedKey = key
                return
            }
            guard let client = store.client else {
                model.completedKey = key
                return
            }
            do {
                let collections = try await client.collections()
                guard model.request == request, !Task.isCancelled else { return }
                model.items = collections
                model.total = collections.count
                model.completedKey = key
            } catch {
                guard model.request == request, !Task.isCancelled else { return }
                model.error = error.localizedDescription
            }
            return
        }
        if case .collection(let collectionID, _) = route {
            guard let client = store.client else {
                model.error = store.showingOfflineCache ? "离线状态下无法载入合集详情。" : nil
                model.completedKey = key
                return
            }
            do {
                let rawItems = try await client.collectionItems(id: collectionID)
                guard model.request == request, !Task.isCancelled else { return }
                if let cacheKey {
                    await store.saveCachedCatalog(items: rawItems, total: rawItems.count, key: cacheKey)
                }
                var items = rawItems
                if model.filter == "IsPlayed" { items = items.filter { $0.userData?.played == true } }
                if model.filter == "IsUnplayed" { items = items.filter { $0.userData?.played != true } }
                items = CatalogSort.sorted(items, by: model.sort)
                model.items = items
                model.total = items.count
                model.completedKey = key
            } catch {
                guard model.request == request, !Task.isCancelled else { return }
                if cachedEntry == nil { model.error = error.localizedDescription }
            }
            return
        }
        if store.demo {
            var items = store.shelves.flatMap(\.items)
            if route == .favorites { items = items.filter { $0.userData?.isFavorite == true } }
            if route == .search {
                items = items.filter {
                    $0.name.localizedCaseInsensitiveContains(query) ||
                        $0.originalTitle?.localizedCaseInsensitiveContains(query) == true
                }
            }
            if model.filter == "IsPlayed" { items = items.filter { $0.userData?.played == true } }
            if model.filter == "IsUnplayed" { items = items.filter { $0.userData?.played != true } }
            items = CatalogSort.sorted(items, by: model.sort)
            model.items = items
            model.total = items.count
            model.completedKey = key
            return
        }
        guard let client = store.client else {
            if store.showingOfflineCache {
                model.error = "离线模式下仅支持浏览已缓存内容，恢复连接后可查看完整媒体库。"
                model.completedKey = key
            }
            return
        }
        var parent: String?
        if case .library(let id, _) = route { parent = id }
        else if route == .search, !model.searchLibraryID.isEmpty { parent = model.searchLibraryID }
        do {
            let result = try await client.items(
                parent: parent,
                search: route == .search ? query : nil,
                favorites: route == .favorites,
                filter: model.filter.isEmpty ? nil : model.filter,
                sort: model.sort,
                order: CatalogSort.sortOrder(for: model.sort),
                start: append ? model.items.count : 0,
                limit: append ? 60 : max(model.items.count, 60)
            )
            guard model.request == request, !Task.isCancelled else { return }
            if append {
                model.items += result.items
            } else {
                model.items = result.items
            }
            model.total = result.items.isEmpty ? model.items.count : (result.totalRecordCount ?? model.items.count)
            model.completedKey = key
            if let cacheKey {
                await store.saveCachedCatalog(items: Array(model.items.prefix(60)), total: model.total, key: cacheKey)
            }
        } catch {
            guard model.request == request, !Task.isCancelled else { return }
            if append {
                model.pagingError = error.localizedDescription
            } else if cachedEntry == nil {
                model.error = error.localizedDescription
            }
        }
    }
}

private struct BatchPillButtonStyle: ButtonStyle {
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: primary ? .semibold : .medium))
            .foregroundStyle(primary ? Cinema.background : Cinema.text)
            .padding(.horizontal, primary ? 14 : 11)
            .frame(height: 30)
            .background(
                primary
                    ? Color.white.opacity(configuration.isPressed ? 0.80 : 1.0)
                    : Color.white.opacity(configuration.isPressed ? 0.22 : 0.11),
                in: Capsule()
            )
            .focusEffectDisabled()
    }
}

enum CatalogSort {
    static let defaultKey = "DateCreated"

    static func sortOrder(for sortKey: String) -> String {
        sortKey == "SortName" ? "Ascending" : "Descending"
    }

    static func sorted(_ items: [JellyfinItem], by sortKey: String) -> [JellyfinItem] {
        switch sortKey {
        case "SortName":
            return items.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
        case "CommunityRating":
            return items.sorted { lhs, rhs in
                let lRating = lhs.communityRating ?? -1
                let rRating = rhs.communityRating ?? -1
                if lRating != rRating { return lRating > rRating }
                return lhs.name.localizedCompare(rhs.name) == .orderedAscending
            }
        default:
            return items.sorted { lhs, rhs in
                let lDate = lhs.dateCreated.flatMap(PlaybackLogic.parseJellyfinDate)
                let rDate = rhs.dateCreated.flatMap(PlaybackLogic.parseJellyfinDate)
                if let lDate, let rDate, lDate != rDate {
                    return lDate > rDate
                }
                if (lDate != nil) != (rDate != nil) {
                    return lDate != nil
                }
                let lYear = lhs.productionYear ?? 0
                let rYear = rhs.productionYear ?? 0
                if lYear != rYear { return lYear > rYear }
                return lhs.name.localizedCompare(rhs.name) == .orderedAscending
            }
        }
    }
}

struct CatalogLoadKey: Hashable {
    let query: String
    let searchLibraryID: String
    let sort: String
    let filter: String
    let refresh: UUID
    let connected: Bool
    let demo: Bool
    let offlineCache: Bool
    let collectionsCount: Int
    let server: String?
    let user: String?
}

@MainActor final class CatalogModel: ObservableObject {
    @Published var items: [JellyfinItem] = []
    @Published var total = 0
    @Published var loading = false
    @Published var error: String?
    @Published var pagingError: String?
    @Published var query = ""
    @Published var searchLibraryID = ""
    @Published var sort = CatalogSort.defaultKey
    @Published var filter = ""
    @Published var scrollID: String?
    @Published var selecting = false
    @Published var selectedIDs: Set<String> = []
    @Published var batchWorking = false
    var completedKey: CatalogLoadKey?
    var request = UUID()
}

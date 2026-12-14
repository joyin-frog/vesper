import AppKit
import SwiftUI

struct HomePage: View {
    @ObservedObject var store: VesperStore
    @ObservedObject var carousel: CarouselModel
    let show: (JellyfinItem) -> Void
    let play: (JellyfinItem) -> Void
    var openLibrary: ((String, String) -> Void)? = nil
    var openTonightPicker: (() -> Void)? = nil
    var openYearReview: (() -> Void)? = nil
    var onAmbientImage: ((NSImage, String) -> Void)? = nil
    var onAmbientItem: ((JellyfinItem) -> Void)? = nil
    @StateObject var stageShelfController = HorizontalShelfController()
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.colorScheme) var colorScheme

    var isLightMode: Bool { colorScheme == .light }

    var isContinueWatchingMode: Bool { !store.continueWatching.isEmpty }

    var stageItems: [JellyfinItem] {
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

    var activeStageItem: JellyfinItem? {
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
                            .tint(Cinema.text)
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

                if let openYearReview, store.connected || store.demo {
                    yearReviewFooterCard(action: openYearReview)
                        .padding(.horizontal, Cinema.sidePadding)
                        .padding(.top, 4)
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

    func unifiedStage(active: JellyfinItem, items: [JellyfinItem]) -> some View {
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

            // Apple TV-inspired crystal-clear backdrop: right & center artwork stays 100% sharp and vivid,
            // with localized feather-soft text protection on the left and airy shading behind Continue Watching.
            LinearGradient(
                stops: [
                    .init(color: Color.black.opacity(0.56), location: 0.0),
                    .init(color: Color.black.opacity(0.28), location: 0.30),
                    .init(color: .clear, location: 0.56)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            if isLightMode {
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.24), location: 0.0),
                        .init(color: .clear, location: 0.18),
                        .init(color: .clear, location: 0.58),
                        .init(color: Color.black.opacity(0.40), location: 0.84),
                        .init(color: Color.black.opacity(0.58), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.26), location: 0.0),
                        .init(color: .clear, location: 0.18),
                        .init(color: .clear, location: 0.56),
                        .init(color: Cinema.darkCanvas.opacity(0.72), location: 0.84),
                        .init(color: Cinema.darkCanvas, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }

            VStack(alignment: .leading, spacing: 0) {
                stageHeroContent(active: active)
                    .padding(.top, 76)
                    .padding(.horizontal, Cinema.sidePadding)

                Spacer(minLength: 24)

                continueWatchingRail(items: items, activeIdx: activeIdx)
                    .padding(.bottom, 12)
            }
            .environment(\.colorScheme, .dark)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 500)
        .clipped()
        .overlay(alignment: .bottom) {
            if isLightMode {
                Rectangle()
                    .fill(Cinema.cardBorder(0.10))
                    .frame(height: 1)
                    .allowsHitTesting(false)
            }
        }
    }

    func stageHeroContent(active: JellyfinItem) -> some View {
        let isFav = active.userData?.isFavorite == true

        // Editorial hero metadata & primary actions with locked slot heights
        // so hovering across Continue Watching cards produces 0pt vertical/font jump.
        return VStack(alignment: .leading, spacing: 8) {
            Group {
                if let overline = stageOverline(for: active) {
                    Text(overline)
                        .font(.system(size: 11, weight: .medium))
                        .tracking(active.type == "Episode" ? 0.4 : 2.0)
                        .foregroundStyle(Color.white.opacity(0.76))
                        .shadow(color: .black.opacity(0.55), radius: 6, y: 1)
                        .lineLimit(1)
                } else {
                    Color.clear
                }
            }
            .frame(height: 16, alignment: .leading)

            Text(active.title)
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .frame(height: 42, alignment: .leading)
                .shadow(color: .black.opacity(0.55), radius: 12, y: 2)

            stageMetadataRow(for: active)
                .shadow(color: .black.opacity(0.55), radius: 6, y: 1)
                .frame(height: 18, alignment: .leading)

            Group {
                if let overview = active.overview?.trimmingCharacters(in: .whitespacesAndNewlines), !overview.isEmpty {
                    Text(overview)
                        .font(.system(size: 13))
                        .lineSpacing(3)
                        .foregroundStyle(Color.white.opacity(0.86))
                        .shadow(color: .black.opacity(0.55), radius: 6, y: 1)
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
                .buttonStyle(CinemaButtonStyle(primary: true, overArtwork: true))

                Button { show(active) } label: {
                    Text("详情")
                }
                .buttonStyle(CinemaButtonStyle(overArtwork: true))

                Button {
                    Task { _ = await store.mark(active, favorite: !isFav) }
                } label: {
                    Image(systemName: isFav ? "heart.fill" : "heart")
                        .foregroundStyle(isFav ? Color.red.opacity(0.92) : Color.white)
                }
                .buttonStyle(CinemaButtonStyle(iconOnly: true, overArtwork: true))
                .help(isFav ? "取消收藏" : "收藏")
                .accessibilityLabel(isFav ? "取消收藏" : "收藏")
            }
            .padding(.top, 4)
        }
    }

    func continueWatchingRail(items: [JellyfinItem], activeIdx: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(isContinueWatchingMode ? "继续观看" : "精选放映")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.94))
                    .shadow(color: .black.opacity(0.55), radius: 6, y: 1)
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
                fadeColor: isLightMode ? Color.black.opacity(0.32) : Cinema.darkCanvas.opacity(0.85)
            )
        }
    }

    func yearReviewFooterCard(action: @escaping () -> Void) -> some View {
        let currentYear = Calendar.current.component(.year, from: Date())
        return Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles.rectangle.stack")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Cinema.ink(0.76))
                    .frame(width: 34, height: 34)
                    .background(Cinema.tonalFill, in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text("年度回顾 · \(String(currentYear))")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Cinema.text)
                    Text("按年份重温你点亮的海报墙，并导出高清长图或桌面壁纸")
                        .font(.system(size: 11))
                        .foregroundStyle(Cinema.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 12)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Cinema.muted)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .modifier(TonalPanel(radius: Cinema.radiusLG, color: Cinema.surface.opacity(0.78)))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel("打开年度观影回顾")
    }

    func stageOverline(for item: JellyfinItem) -> String? {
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

    func stageMetadataRow(for item: JellyfinItem) -> some View {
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
                    Text("·").foregroundStyle(Cinema.ink(0.32))
                }
                Text(part)
                    .fontWeight(idx == 0 ? .medium : .regular)
                    .foregroundStyle(idx == 0 ? Cinema.text : Cinema.ink(0.75))
            }
        }
        .font(.system(size: 12))
        .monospacedDigit()
    }

    func primaryActionLabel(for item: JellyfinItem) -> String {
        if item.type == "Episode", let season = item.parentIndexNumber, let ep = item.indexNumber {
            let code = String(format: "S%dE%02d", season, ep)
            return item.progress > 0 ? "续播 \(code)" : "播放 \(code)"
        }
        return item.progress > 0 ? "继续观看" : "立即播放"
    }
}

struct HomePosterShelf: View {
    let title: String
    let items: [JellyfinItem]
    let client: JellyfinClient?
    var cacheServerAddress: URL? = nil
    let show: (JellyfinItem) -> Void
    let play: (JellyfinItem) -> Void
    let mark: (JellyfinItem, Bool?, Bool?) -> Void
    var onOpenAll: (() -> Void)? = nil

    @StateObject var shelfController = HorizontalShelfController()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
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
                .padding(.top, 12)
                .padding(.bottom, 16)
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

struct StageFilmstripCard: View {
    let item: JellyfinItem
    let client: JellyfinClient?
    var cacheServerAddress: URL? = nil
    let isActive: Bool
    var onLightCanvas: Bool = false
    let onActivate: () -> Void
    let show: () -> Void
    let play: () -> Void
    let mark: (Bool?, Bool?) -> Void
    var hideFromContinueWatching: (() -> Void)? = nil

    @StateObject var hover = HoverState()
    @FocusState var focused: Bool
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        let lightShadow = Cinema.cardShadow(isLight: true, hovered: hover.active || isActive)
        let borderColor: Color = onLightCanvas
            ? (isActive ? Cinema.ink(0.72) : Cinema.cardBorder(0.12))
            : (isActive ? Color.white.opacity(0.75) : Cinema.specularHighlight)
        let shadowColor: Color = onLightCanvas ? Color.black.opacity(lightShadow.opacity) : .black.opacity(isActive ? 0.55 : 0.35)
        let shadowRadius: CGFloat = onLightCanvas ? lightShadow.radius : (isActive ? 18 : 10)
        let shadowY: CGFloat = onLightCanvas ? lightShadow.y : 8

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
                                        .fill(Color.white.opacity(0.28))
                                        .overlay(alignment: .leading) {
                                            Capsule()
                                                .fill(Color.white.opacity(0.95))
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
                            .strokeBorder(borderColor, lineWidth: isActive ? 1.5 : 1)
                            .allowsHitTesting(false)
                    }
                    .opacity(onLightCanvas ? 1.0 : (isActive || hover.active ? 1.0 : 0.88))
                    .shadow(color: shadowColor, radius: shadowRadius, y: shadowY)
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
                                .foregroundStyle(Cinema.darkCanvas)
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
                    .foregroundStyle(onLightCanvas ? Cinema.text : (isActive ? Color.white : Color.white.opacity(0.84)))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let badge = StageTimeFormatter.shortSubtitle(for: item) {
                    Text(badge)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(onLightCanvas ? Cinema.secondary : Color.white.opacity(0.68))
                        .lineLimit(1)
                }
            }
            .shadow(color: onLightCanvas ? .clear : .black.opacity(0.55), radius: 5, y: 1)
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

enum StageTimeFormatter {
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

    static func formatMinutes(_ totalMinutes: Int) -> String {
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

import SwiftUI
#if os(macOS)
import AppKit

struct HomePage: View {
    @ObservedObject var store: VesperStore
    @ObservedObject var carousel: CarouselModel
    @ObservedObject var externalRatings = ExternalRatingsCoordinator.shared
    var ambientTint: AmbientTint = .neutral
    var isPlaybackActive: Bool = false
    let show: (JellyfinItem) -> Void
    let play: (JellyfinItem) -> Void
    var openLibrary: ((String, String) -> Void)? = nil
    var openYearReview: (() -> Void)? = nil
    var onAmbientImage: ((NSImage, String) -> Void)? = nil
    var onAmbientItem: ((JellyfinItem) -> Void)? = nil
    @StateObject var stageShelfController = HorizontalShelfController()
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.colorScheme) var colorScheme

    private let homeAmbientLevel: Double = 0.22

    var isLightMode: Bool { colorScheme == .light }

    var heroItems: [JellyfinItem] {
        HomeHeroLogic.selectSpotlightItems(
            shelves: store.shelves,
            continueWatching: store.continueWatching,
            demo: store.demo
        )
    }

    var activeHeroItem: JellyfinItem? {
        guard !heroItems.isEmpty else { return nil }
        return heroItems[min(max(carousel.index, 0), heroItems.count - 1)]
    }

    var body: some View {
        GeometryReader { proxy in
            let heroHeight = HomeHeroLogic.adaptiveHeroHeight(
                contentWidth: proxy.size.width,
                viewportHeight: proxy.size.height
            )
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let active = activeHeroItem {
                        heroCarouselStage(active: active, items: heroItems, height: heroHeight)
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

                    // Scrolled media shelves: restrained ~22% darkroom ambient bleed tapering cleanly into Cinema.background
                    VStack(alignment: .leading, spacing: 34) {
                        if activeHeroItem == nil && !store.continueWatching.isEmpty {
                            continueWatchingShelf(
                                items: Array(store.continueWatching.prefix(12)),
                                floatingOnStage: false
                            )
                            .id("continueWatching")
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
                    .padding(.top, 34)
                    .padding(.bottom, 96)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(belowFoldAmbientBackground)
                }
                .scrollTargetLayout()
                .background(alignment: .top) {
                    BrowseScrollOffsetReader(coordinateSpaceName: "homeScroll")
                }
                .overlayVerticalScrollBar()
            }
            .scrollPosition(id: $carousel.verticalPosition)
            .coordinateSpace(name: "homeScroll")
        }
        .onAppear {
            if let active = activeHeroItem {
                onAmbientItem?(active)
                Task { await externalRatings.fetchIfNeeded(for: active) }
            }
        }
        .onChange(of: activeHeroItem?.id) { _, _ in
            if let active = activeHeroItem {
                onAmbientItem?(active)
                Task { await externalRatings.fetchIfNeeded(for: active) }
            }
        }
        .task(id: "\(heroItems.count)-\(carousel.interactionNonce)-\(carousel.hoveringHero)-\(isPlaybackActive)-\(reduceMotion)") {
            guard heroItems.count > 1, !reduceMotion, !carousel.hoveringHero, !isPlaybackActive else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(7))
                guard !Task.isCancelled, !carousel.hoveringHero, !isPlaybackActive, heroItems.count > 1 else { break }
                let next = HomeHeroLogic.nextIndex(current: carousel.index, count: heroItems.count)
                if reduceMotion {
                    carousel.index = next
                } else {
                    withAnimation(.easeInOut(duration: 0.42)) {
                        carousel.index = next
                    }
                }
            }
        }
    }

    private var belowFoldAmbientBackground: some View {
        let topTint = ambientTint.tintedCanvas(level: homeAmbientLevel, isLight: isLightMode)
        let midTint = ambientTint.tintedCanvas(level: homeAmbientLevel * 0.35, isLight: isLightMode)
        return VStack(spacing: 0) {
            LinearGradient(
                stops: [
                    .init(color: topTint, location: 0.0),
                    .init(color: midTint, location: 0.48),
                    .init(color: Cinema.background, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 660)
            Cinema.background
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.48), value: ambientTint)
    }

    func heroCarouselStage(active: JellyfinItem, items: [JellyfinItem], height: CGFloat) -> some View {
        let activeIdx = min(max(carousel.index, 0), max(items.count - 1, 0))
        let hasContinueWatching = !store.continueWatching.isEmpty

        return ZStack(alignment: .bottomLeading) {
            AmbientDiffractionBackdrop(
                item: active,
                client: store.client,
                cacheServerAddress: store.cacheServerAddress,
                wide: true,
                tint: ambientTint,
                sharpHeightRatio: 0.86,
                blurRadius: 68,
                bottomBlend: .attenuatedDarkroom(level: homeAmbientLevel),
                leftReadabilityScrim: true,
                onImageLoaded: { image in
                    onAmbientImage?(image, "\(active.id)-wide")
                }
            )
            .id(active.id)
            .transition(reduceMotion ? .identity : .opacity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.42), value: active.id)

            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { show(active) }

            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .bottom, spacing: 16) {
                    stageHeroContent(active: active)
                    Spacer(minLength: 16)
                    if items.count > 1 {
                        carouselIndicators(count: items.count, activeIndex: activeIdx)
                    }
                }
                .padding(.horizontal, Cinema.sidePadding)

                if hasContinueWatching {
                    continueWatchingShelf(
                        items: Array(store.continueWatching.prefix(12)),
                        floatingOnStage: true
                    )
                    .id("continueWatching")
                }
            }
            .padding(.bottom, hasContinueWatching ? 24 : 32)
            .environment(\.colorScheme, .dark)
            .frame(maxWidth: .infinity, alignment: .leading)

            if items.count > 1 && carousel.hoveringHero {
                HStack {
                    heroStepButton(symbol: "chevron.left", label: "上一张海报") {
                        stepHero(to: HomeHeroLogic.previousIndex(current: activeIdx, count: items.count))
                    }
                    Spacer()
                    heroStepButton(symbol: "chevron.right", label: "下一张海报") {
                        stepHero(to: HomeHeroLogic.nextIndex(current: activeIdx, count: items.count))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, hasContinueWatching ? 140 : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .transition(reduceMotion ? .identity : .opacity)
            }
        }
        .frame(height: height)
        .clipped()
        .onHover { hovering in
            if reduceMotion {
                carousel.hoveringHero = hovering
            } else {
                withAnimation(.easeOut(duration: 0.16)) {
                    carousel.hoveringHero = hovering
                }
            }
        }
    }

    private func stepHero(to target: Int) {
        carousel.interactionNonce &+= 1
        if reduceMotion {
            carousel.index = target
        } else {
            withAnimation(.easeInOut(duration: 0.36)) {
                carousel.index = target
            }
        }
    }

    private func heroStepButton(symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.92))
                .frame(width: 36, height: 36)
                .background(Color.black.opacity(0.46), in: Circle())
                .overlay {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: Cinema.hairlineWidth)
                        .allowsHitTesting(false)
                }
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(label)
    }

    private func carouselIndicators(count: Int, activeIndex: Int) -> some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { idx in
                let active = idx == activeIndex
                Button {
                    stepHero(to: idx)
                } label: {
                    Capsule()
                        .fill(Color.white.opacity(active ? 0.94 : 0.36))
                        .frame(width: active ? 22 : 6, height: 6)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: activeIndex)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityLabel("切换到第 \(idx + 1) 张海报")
            }
        }
        .padding(.bottom, 4)
    }

    func stageHeroContent(active: JellyfinItem) -> some View {
        let isFav = active.userData?.isFavorite == true

        return VStack(alignment: .leading, spacing: 10) {
            Button { show(active) } label: {
                MediaLogo(item: active, client: store.client, showTitleFallback: true, maxWidth: 420, maxHeight: 82, titleSize: 42)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityLabel("查看 \(active.title) 详情")

            stageMetadataRow(for: active)
                .shadow(color: .black.opacity(0.55), radius: 6, y: 1)
                .frame(height: 18, alignment: .leading)

            if let overview = active.overview?.trimmingCharacters(in: .whitespacesAndNewlines), !overview.isEmpty {
                Text(overview)
                    .font(.system(size: 13.5))
                    .foregroundStyle(Color.white.opacity(0.84))
                    .lineLimit(2)
                    .lineSpacing(3)
                    .frame(maxWidth: 480, alignment: .leading)
                    .shadow(color: .black.opacity(0.55), radius: 8, y: 1)
            }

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

    func continueWatchingShelf(items: [JellyfinItem], floatingOnStage: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("继续观看")
                    .font(.system(size: floatingOnStage ? 15 : 17, weight: .semibold))
                    .foregroundStyle(floatingOnStage ? Color.white.opacity(0.94) : Cinema.text)
                    .shadow(color: floatingOnStage ? .black.opacity(0.50) : .clear, radius: 6, y: 1)
                Spacer()
            }
            .padding(.horizontal, Cinema.sidePadding)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(items) { item in
                        StageFilmstripCard(
                            item: item,
                            client: store.client,
                            cacheServerAddress: store.cacheServerAddress,
                            isActive: false,
                            onLightCanvas: floatingOnStage ? false : isLightMode,
                            onActivate: {},
                            show: { show(item) },
                            play: { play(item) },
                            mark: { favorite, watched in
                                Task { _ = await store.mark(item, favorite: favorite, watched: watched) }
                            },
                            hideFromContinueWatching: {
                                store.hideFromContinueWatching(item)
                            }
                        )
                        .frame(width: 236)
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
                fadeColor: floatingOnStage ? Color.clear : Cinema.background
            )
        }
    }

    func stageMetadataRow(for item: JellyfinItem) -> some View {
        let fetchedRatings = externalRatings.ratings(for: item.id)
        let hasExternalRatings = fetchedRatings.map { !$0.isEmpty } ?? false

        var parts: [String] = []
        if item.type == "Episode" {
            let ep = item.episodeLabel
            if !ep.isEmpty && ep != item.title {
                parts.append(ep)
            }
        }
        if let year = item.productionYear { parts.append(String(year)) }
        if let genres = item.genres?.prefix(2).joined(separator: " / "), !genres.isEmpty {
            parts.append(genres)
        }
        if let timeText = StageTimeFormatter.stageDurationText(for: item) {
            parts.append(timeText)
        }
        if !hasExternalRatings, let rating = item.communityRating {
            parts.append(rating.formatted(.number.precision(.fractionLength(1))))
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
            if let fetched = fetchedRatings, !fetched.isEmpty {
                if !parts.isEmpty {
                    Text("·").foregroundStyle(Cinema.ink(0.32))
                }
                HStack(spacing: 9) {
                    ForEach(fetched.heroEntries) { entry in
                        HStack(spacing: 4) {
                            ExternalRatingBrandMark(source: entry.source)
                            Text(entry.compactDisplayValue)
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Cinema.ink(0.92))
                        }
                    }
                }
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
                    .clipShape(RoundedRectangle(cornerRadius: Cinema.cardRadius, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Cinema.cardRadius, style: .continuous)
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
                if item.progress > 0 {
                    CardEdgeProgressBar(progress: item.progress)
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
#endif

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

enum HomeHeroLogic {
    static func selectSpotlightItems(
        shelves: [VesperStore.Shelf],
        continueWatching: [JellyfinItem],
        demo: Bool,
        limit: Int = 6
    ) -> [JellyfinItem] {
        guard limit > 0 else { return [] }
        if demo {
            let items = shelves.flatMap(\.items)
            let curated = ["demo-dune", "demo-br2049", "demo-interstellar", "demo-severance"]
                .compactMap { id in items.first { $0.id == id } }
            if !curated.isEmpty { return Array(curated.prefix(limit)) }
        }

        // Round-robin interleave across shelves so movies and series both appear in the carousel.
        var interleaved: [JellyfinItem] = []
        var seen: Set<String> = []
        let maxShelfDepth = shelves.map(\.items.count).max() ?? 0
        for row in 0..<maxShelfDepth {
            for shelf in shelves where row < shelf.items.count {
                let item = shelf.items[row]
                if seen.insert(item.id).inserted {
                    interleaved.append(item)
                }
            }
        }
        for item in continueWatching where seen.insert(item.id).inserted {
            interleaved.append(item)
        }

        // Prefer items with widescreen backdrops so every full-bleed Hero slide stays crisp.
        let withBackdrop = interleaved.filter { !($0.backdropImageTags ?? []).isEmpty }
        let withoutBackdrop = interleaved.filter { ($0.backdropImageTags ?? []).isEmpty }
        return Array((withBackdrop + withoutBackdrop).prefix(limit))
    }

    static func nextIndex(current: Int, count: Int) -> Int {
        guard count > 1 else { return 0 }
        let clamped = min(max(current, 0), count - 1)
        return (clamped + 1) % count
    }

    static func previousIndex(current: Int, count: Int) -> Int {
        guard count > 1 else { return 0 }
        let clamped = min(max(current, 0), count - 1)
        return (clamped - 1 + count) % count
    }

    /// Computes a full-viewport Apple TV stage Hero height so the hero + floating Continue Watching
    /// shelf fill the first viewport cleanly, with a 560pt minimum floor on compact windows.
    static func adaptiveHeroHeight(contentWidth: CGFloat, viewportHeight: CGFloat) -> CGFloat {
        guard contentWidth > 0, viewportHeight > 0 else { return 620 }
        return max(viewportHeight.rounded(), 560)
    }
}

@MainActor final class CarouselModel: ObservableObject {
    @Published var index = 0
    @Published var verticalPosition: String?
    @Published var hoveringHero = false
    @Published var interactionNonce = 0
}

#if os(iOS)
import SwiftUI

@MainActor
private final class IOSHomeModel: ObservableObject {
    @Published var heroIndex = 0
    @Published var showingRandomPick = false
    @Published var randomCandidate: JellyfinItem?
    @Published var randomUnwatchedOnly = true
    @Published var loadingRandom = false
}

struct IOSHomeView: View {
    @ObservedObject var store: VesperStore
    let isPlaybackActive: Bool
    let showCompactShortcuts: Bool
    let onNavigate: (IOSDestination) -> Void
    let onPlay: (JellyfinItem) -> Void
    let onConnect: () -> Void
    var onAmbientImage: ((PlatformImage, String) -> Void)? = nil
    var onAmbientItem: ((JellyfinItem) -> Void)? = nil

    @StateObject private var model = IOSHomeModel()
    @ObservedObject private var externalRatings = ExternalRatingsCoordinator.shared
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private var isRegular: Bool { horizontalSizeClass == .regular }
    private var sidePadding: CGFloat { IOSGridLayout.sidePadding(isRegular: isRegular) }
    private var isLightMode: Bool { colorScheme == .light }

    private var heroItems: [JellyfinItem] {
        selectSpotlightItems(limit: 6)
    }

    private var activeHeroItem: JellyfinItem? {
        guard !heroItems.isEmpty else { return nil }
        return heroItems[min(max(model.heroIndex, 0), heroItems.count - 1)]
    }

    var body: some View {
        GeometryReader { proxy in
            let heroHeight = adaptiveHeroHeight(size: proxy.size)
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    if store.showingOfflineCache || store.demo {
                        statusBanner
                            .padding(.horizontal, sidePadding)
                            .padding(.top, 8)
                    }

                    if !heroItems.isEmpty {
                        heroCarousel(items: heroItems, height: heroHeight)
                    } else if store.loading {
                        VStack(spacing: 12) {
                            ProgressView()
                                .tint(Cinema.text)
                            Text("正在载入媒体库…")
                                .font(.system(size: 13))
                                .foregroundStyle(Cinema.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 110)
                    } else {
                        ContentUnavailableView {
                            Label("媒体库暂无内容", systemImage: "film.stack")
                        } actions: {
                            Button("重新载入") {
                                Task { await refreshHome() }
                            }
                            .buttonStyle(CinemaButtonStyle())
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 80)
                    }

                    quickActionsStrip

                    if !store.continueWatching.isEmpty {
                        continueWatchingShelf(items: Array(store.continueWatching.prefix(12)))
                    }

                    ForEach(store.shelves) { section in
                        if !section.items.isEmpty {
                            let libName = store.libraries.first(where: { $0.id == section.libraryID })?.name
                            recentShelf(
                                title: section.title,
                                items: section.items,
                                libraryID: section.libraryID,
                                libraryName: libName
                            )
                        }
                    }
                }
                .padding(.bottom, 108)
                .overlayVerticalScrollBar()
            }
            .refreshable {
                await refreshHome()
            }
        }
        .background(Cinema.background.ignoresSafeArea())
        .navigationTitle("首页")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            syncActiveHero()
        }
        .onChange(of: activeHeroItem?.id) { _, _ in
            syncActiveHero()
        }
        .task(id: "\(heroItems.count)-\(isPlaybackActive)-\(reduceMotion)") {
            guard heroItems.count > 1, !reduceMotion, !isPlaybackActive else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(7))
                guard !Task.isCancelled, !isPlaybackActive, heroItems.count > 1 else { break }
                let next = (model.heroIndex + 1) % heroItems.count
                withAnimation(.easeInOut(duration: 0.38)) {
                    model.heroIndex = next
                }
            }
        }
        .sheet(isPresented: $model.showingRandomPick) {
            randomPickSheet
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
    }

    // MARK: - Banners & Hero

    private var statusBanner: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(store.demo ? Cinema.secondary : Cinema.amber)
                .frame(width: 6, height: 6)
            Text(store.demo ? "预览模式 · 展示示例片库" : "离线缓存 · 仅浏览已缓存内容")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Cinema.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button(store.demo ? "连接服务器" : "重连") {
                if store.demo {
                    onConnect()
                } else {
                    Task { await store.restore() }
                }
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Cinema.text)
            .accessibilityLabel(store.demo ? "连接 Jellyfin 服务器" : "重新连接服务器")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .modifier(TonalPanel(radius: Cinema.radiusMD, color: Cinema.surface))
    }

    private func heroCarousel(items: [JellyfinItem], height: CGFloat) -> some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $model.heroIndex) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    heroSlide(item: item)
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: height)

            if items.count > 1 {
                HStack(spacing: 6) {
                    ForEach(0..<items.count, id: \.self) { idx in
                        let active = idx == model.heroIndex
                        Capsule()
                            .fill(Color.white.opacity(active ? 0.94 : 0.36)) // cinema-dark-surface
                            .frame(width: active ? 20 : 6, height: 6)
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.heroIndex)
                    }
                }
                .padding(.bottom, 10)
                .allowsHitTesting(false)
            }
        }
        .frame(height: height)
        .clipped()
    }

    private func heroSlide(item: JellyfinItem) -> some View {
        let isFav = item.userData?.isFavorite == true
        return ZStack(alignment: .bottomLeading) {
            MediaArtwork(
                item: item,
                client: store.client,
                cacheServerAddress: store.cacheServerAddress,
                wide: true,
                onImageLoaded: { image in
                    onAmbientImage?(image, "\(item.id)-wide")
                }
            )

            LinearGradient(
                stops: [
                    .init(color: Color.black.opacity(0.24), location: 0.0),
                    .init(color: .clear, location: 0.24),
                    .init(color: Color.black.opacity(0.35), location: 0.56),
                    .init(color: isLightMode ? Color.black.opacity(0.68) : Cinema.darkCanvas.opacity(0.88), location: 0.86),
                    .init(color: isLightMode ? Color.black.opacity(0.76) : Cinema.darkCanvas, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { onNavigate(IOSDestination.forItem(item)) }

            VStack(alignment: .leading, spacing: 10) {
                MediaLogo(item: item, client: store.client, showTitleFallback: true)

                heroMetadataRow(for: item)
                    .shadow(color: .black.opacity(0.55), radius: 6, y: 1)

                HStack(spacing: 10) {
                    Button {
                        onPlay(item)
                    } label: {
                        Label(primaryActionLabel(for: item), systemImage: "play.fill")
                    }
                    .buttonStyle(CinemaButtonStyle(primary: true, overArtwork: true))

                    Button {
                        onNavigate(IOSDestination.forItem(item))
                    } label: {
                        Image(systemName: "info.circle")
                            .foregroundStyle(Color.white) // cinema-dark-surface
                    }
                    .buttonStyle(CinemaButtonStyle(iconOnly: true, overArtwork: true))
                    .accessibilityLabel("查看 \(item.title) 详情")

                    Button {
                        Task { _ = await store.mark(item, favorite: !isFav) }
                    } label: {
                        Image(systemName: isFav ? "heart.fill" : "heart")
                            .foregroundStyle(isFav ? Color.red.opacity(0.92) : Color.white) // cinema-dark-surface
                    }
                    .buttonStyle(CinemaButtonStyle(iconOnly: true, overArtwork: true))
                    .accessibilityLabel(isFav ? "取消收藏" : "收藏")
                }
                .padding(.top, 2)
            }
            .padding(.horizontal, sidePadding)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.colorScheme, .dark)
        }
    }

    private func heroMetadataRow(for item: JellyfinItem) -> some View {
        let fetchedRatings = externalRatings.ratings(for: item.id)
        let hasExternal = fetchedRatings.map { !$0.isEmpty } ?? false
        var parts: [String] = []
        if item.type == "Episode", let code = IOSMediaFormatters.shortEpisodeCode(item) {
            parts.append(code)
        }
        if let year = item.productionYear { parts.append(String(year)) }
        if let genres = item.genres?.prefix(2).joined(separator: " / "), !genres.isEmpty {
            parts.append(genres)
        }
        if let duration = IOSMediaFormatters.stageDurationText(for: item) {
            parts.append(duration)
        }
        if !hasExternal, let rating = item.communityRating {
            parts.append(rating.formatted(.number.precision(.fractionLength(1))))
        }

        return HStack(spacing: 6) {
            ForEach(Array(parts.enumerated()), id: \.offset) { idx, part in
                if idx > 0 {
                    Text("·").foregroundStyle(Color.white.opacity(0.42)) // cinema-dark-surface
                }
                Text(part)
                    .foregroundStyle(Color.white.opacity(idx == 0 ? 0.94 : 0.78)) // cinema-dark-surface
                    .lineLimit(1)
            }
            if let fetched = fetchedRatings, !fetched.isEmpty {
                if !parts.isEmpty {
                    Text("·").foregroundStyle(Color.white.opacity(0.42)) // cinema-dark-surface
                }
                ForEach(fetched.heroEntries.prefix(2)) { entry in
                    HStack(spacing: 4) {
                        ExternalRatingBrandMark(source: entry.source)
                        Text(entry.compactDisplayValue)
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Color.white.opacity(0.92)) // cinema-dark-surface
                    }
                }
            }
        }
        .font(.system(size: 12).monospacedDigit())
    }

    // MARK: - Quick Actions & Shelves

    private var quickActionsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                quickPill(title: "今晚看什么", symbol: "dice") {
                    model.showingRandomPick = true
                    Task { await pickRandom() }
                }

                if showCompactShortcuts {
                    quickPill(title: "我的收藏", symbol: "heart") {
                        onNavigate(.favorites)
                    }
                    if !store.collections.isEmpty {
                        quickPill(title: "合集", symbol: "square.stack.3d.up") {
                            onNavigate(.collections)
                        }
                    }
                    quickPill(title: "年度回顾", symbol: "sparkles.rectangle.stack") {
                        onNavigate(.yearReview)
                    }
                }
            }
            .padding(.horizontal, sidePadding)
            .hideHorizontalScrollBar()
        }
        .scrollIndicators(.hidden)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func quickPill(title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                Text(title)
                    .font(.system(size: 13, weight: .medium))
            }
            .foregroundStyle(Cinema.text)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(Cinema.surface, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(Cinema.cardBorder(0.12), lineWidth: Cinema.hairlineWidth)
                    .allowsHitTesting(false)
            }
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(title)
    }

    private func continueWatchingShelf(items: [JellyfinItem]) -> some View {
        let cardWidth = IOSGridLayout.continueCardWidth(isRegular: isRegular)
        return VStack(alignment: .leading, spacing: 10) {
            Text("继续观看")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Cinema.text)
                .padding(.horizontal, sidePadding)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(items) { item in
                        IOSContinueWatchingCard(
                            item: item,
                            client: store.client,
                            cacheServerAddress: store.cacheServerAddress,
                            onSelect: { onNavigate(IOSDestination.forItem(item)) },
                            onPlay: { onPlay(item) },
                            onMark: { favorite, watched in
                                Task { _ = await store.mark(item, favorite: favorite, watched: watched) }
                            },
                            onHide: { store.hideFromContinueWatching(item) }
                        )
                        .frame(width: cardWidth)
                    }
                }
                .padding(.horizontal, sidePadding)
                .padding(.vertical, 4)
                .hideHorizontalScrollBar()
            }
            .scrollIndicators(.hidden)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func recentShelf(
        title: String,
        items: [JellyfinItem],
        libraryID: String,
        libraryName: String?
    ) -> some View {
        let cardWidth = IOSGridLayout.shelfPosterWidth(isRegular: isRegular)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Cinema.text)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let libraryName {
                    Button {
                        onNavigate(.library(id: libraryID, name: libraryName))
                    } label: {
                        HStack(spacing: 3) {
                            Text("全部")
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Cinema.secondary)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .accessibilityLabel("查看全部 \(libraryName)")
                }
            }
            .padding(.horizontal, sidePadding)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(items) { item in
                        IOSPosterCard(
                            item: item,
                            client: store.client,
                            cacheServerAddress: store.cacheServerAddress,
                            onSelect: { onNavigate(IOSDestination.forItem(item)) },
                            onPlay: { onPlay(item) },
                            onMark: { favorite, watched in
                                Task { _ = await store.mark(item, favorite: favorite, watched: watched) }
                            }
                        )
                        .frame(width: cardWidth)
                    }
                }
                .padding(.horizontal, sidePadding)
                .padding(.vertical, 4)
                .hideHorizontalScrollBar()
            }
            .scrollIndicators(.hidden)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Tonight's Random Pick Sheet

    private var randomPickSheet: some View {
        NavigationStack {
            VStack(spacing: 18) {
                if model.loadingRandom && model.randomCandidate == nil {
                    ProgressView()
                        .padding(.top, 48)
                } else if let picked = model.randomCandidate {
                    HStack(alignment: .top, spacing: 16) {
                        MediaArtwork(
                            item: picked,
                            client: store.client,
                            cacheServerAddress: store.cacheServerAddress,
                            wide: false
                        )
                        .frame(width: 104, height: 156)
                        .clipShape(RoundedRectangle(cornerRadius: Cinema.cardRadius, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: Cinema.cardRadius, style: .continuous)
                                .strokeBorder(Cinema.cardBorder(0.12), lineWidth: Cinema.hairlineWidth)
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            Text(picked.title)
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(Cinema.text)
                                .lineLimit(2)

                            HStack(spacing: 6) {
                                if let year = picked.productionYear {
                                    Text(String(year))
                                }
                                if let rating = picked.communityRating {
                                    Text("·")
                                    Text("★ \(rating.formatted(.number.precision(.fractionLength(1))))")
                                }
                            }
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(Cinema.secondary)

                            if let genres = picked.genres?.prefix(3).joined(separator: " / "), !genres.isEmpty {
                                Text(genres)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Cinema.muted)
                                    .lineLimit(1)
                            }

                            if let overview = picked.overview?.trimmingCharacters(in: .whitespacesAndNewlines), !overview.isEmpty {
                                Text(overview)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Cinema.secondary)
                                    .lineLimit(3)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    HStack(spacing: 10) {
                        Button {
                            model.showingRandomPick = false
                            onPlay(picked)
                        } label: {
                            Label("立即播放", systemImage: "play.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(CinemaButtonStyle(primary: true))

                        Button("详情") {
                            model.showingRandomPick = false
                            onNavigate(IOSDestination.forItem(picked))
                        }
                        .buttonStyle(CinemaButtonStyle())

                        Button {
                            Task { await pickRandom() }
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                        .buttonStyle(CinemaButtonStyle(iconOnly: true))
                        .accessibilityLabel("换一部推荐")
                    }
                } else {
                    ContentUnavailableView("暂无可推荐影片", systemImage: "dice")
                }

                Toggle("仅推荐未观看影片", isOn: $model.randomUnwatchedOnly)
                    .font(.system(size: 13))
                    .tint(Cinema.primaryFill)
                    .onChange(of: model.randomUnwatchedOnly) { _, _ in
                        Task { await pickRandom() }
                    }

                Spacer(minLength: 0)
            }
            .padding(20)
            .background(Cinema.background.ignoresSafeArea())
            .navigationTitle("今晚看什么")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { model.showingRandomPick = false }
                }
            }
        }
    }

    // MARK: - Helpers

    private func syncActiveHero() {
        if let active = activeHeroItem {
            onAmbientItem?(active)
            Task { await externalRatings.fetchIfNeeded(for: active) }
        }
    }

    private func refreshHome() async {
        if store.showingOfflineCache && !store.connected {
            await store.restore()
        } else if store.connected {
            await store.reload(forceIndexSync: true)
        }
    }

    private func pickRandom() async {
        model.loadingRandom = true
        defer { model.loadingRandom = false }
        let previousID = model.randomCandidate?.id
        var localPool = store.indexedLibraryItems
        if model.randomUnwatchedOnly {
            let unwatched = localPool.filter { $0.userData?.played != true }
            if !unwatched.isEmpty { localPool = unwatched }
        }
        if localPool.count > 1, let previousID {
            localPool.removeAll { $0.id == previousID }
        }
        if let chosen = localPool.randomElement() {
            model.randomCandidate = chosen
            return
        }
        guard let client = store.client else {
            model.randomCandidate = nil
            return
        }
        if let remote = try? await client.randomItems(unwatchedOnly: model.randomUnwatchedOnly, limit: 12) {
            let filtered = remote.count > 1 ? remote.filter { $0.id != previousID } : remote
            model.randomCandidate = filtered.randomElement() ?? remote.first
        }
    }

    private func adaptiveHeroHeight(size: CGSize) -> CGFloat {
        guard size.width > 0, size.height > 0 else { return 360 }
        if isRegular {
            return min(max((size.width * 9.0 / 16.0).rounded(), 360), 520)
        }
        return min(max((size.height * 0.44).rounded(), 300), 420)
    }

    private func selectSpotlightItems(limit: Int) -> [JellyfinItem] {
        if store.demo {
            let items = store.shelves.flatMap(\.items)
            let curated = ["demo-dune", "demo-br2049", "demo-interstellar", "demo-severance"]
                .compactMap { id in items.first { $0.id == id } }
            if !curated.isEmpty { return Array(curated.prefix(limit)) }
        }
        var interleaved: [JellyfinItem] = []
        var seen: Set<String> = []
        let maxDepth = store.shelves.map(\.items.count).max() ?? 0
        for row in 0..<maxDepth {
            for shelf in store.shelves where row < shelf.items.count {
                let candidate = shelf.items[row]
                if seen.insert(candidate.id).inserted {
                    interleaved.append(candidate)
                }
            }
        }
        for item in store.continueWatching where seen.insert(item.id).inserted {
            interleaved.append(item)
        }
        let withBackdrop = interleaved.filter { !($0.backdropImageTags ?? []).isEmpty }
        let withoutBackdrop = interleaved.filter { ($0.backdropImageTags ?? []).isEmpty }
        return Array((withBackdrop + withoutBackdrop).prefix(limit))
    }

    private func primaryActionLabel(for item: JellyfinItem) -> String {
        if item.type == "Episode", let code = IOSMediaFormatters.shortEpisodeCode(item) {
            return item.progress > 0 ? "续播 \(code)" : "播放 \(code)"
        }
        return item.progress > 0 ? "继续观看" : "立即播放"
    }
}
#endif

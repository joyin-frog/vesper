#if os(iOS)
import SwiftUI

struct IOSHomeView: View {
    @ObservedObject var store: VesperStore
    let isPlaybackActive: Bool
    let onNavigate: (IOSDestination) -> Void
    let onPlay: (JellyfinItem) -> Void
    let onConnect: () -> Void
    var onAmbientImage: ((PlatformImage, String) -> Void)? = nil
    var onAmbientItem: ((JellyfinItem) -> Void)? = nil

    @State private var heroIndex = 0
    @State private var scrollOffset: CGFloat = 0
    @State private var showingRandomPick = false
    @State private var randomCandidate: JellyfinItem?
    @State private var randomUnwatchedOnly = true
    @State private var loadingRandom = false

    @ObservedObject private var externalRatings = ExternalRatingsCoordinator.shared
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private var isRegular: Bool { horizontalSizeClass == .regular }
    private var sidePadding: CGFloat { IOSGridLayout.sidePadding(isRegular: isRegular) }
    private var isLightMode: Bool { colorScheme == .light }
    private var navBarVisible: Bool { heroItems.isEmpty || scrollOffset > 140 }

    private var heroItems: [JellyfinItem] {
        selectSpotlightItems(limit: 6)
    }

    private var activeHeroItem: JellyfinItem? {
        guard !heroItems.isEmpty else { return nil }
        return heroItems[min(max(heroIndex, 0), heroItems.count - 1)]
    }

    var body: some View {
        GeometryReader { proxy in
            let topInset = proxy.safeAreaInsets.top
            let heroHeight = adaptiveHeroHeight(size: proxy.size, topInset: topInset)

            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    if !heroItems.isEmpty {
                        ZStack(alignment: .top) {
                            heroCarousel(items: heroItems, height: heroHeight, topInset: topInset)

                            if store.showingOfflineCache || store.demo {
                                statusPill
                                    .padding(.top, topInset + 10)
                            }
                        }
                        .background(
                            BrowseScrollOffsetReader(coordinateSpaceName: "iosHomeScroll")
                        )
                    } else if store.loading {
                        VStack(spacing: 14) {
                            ProgressView()
                                .controlSize(.large)
                                .tint(Cinema.text)
                            Text("正在载入媒体库…")
                                .font(.subheadline)
                                .foregroundStyle(Cinema.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, topInset + 140)
                    } else {
                        ContentUnavailableView {
                            Label("媒体库暂无内容", systemImage: "film.stack")
                        } actions: {
                            Button("重新载入") {
                                Task { await refreshHome() }
                            }
                            .buttonStyle(IOSSecondaryCTAStyle())
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, topInset + 100)
                    }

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
                .padding(.bottom, 44)
            }
            .coordinateSpace(name: "iosHomeScroll")
            .onPreferenceChange(BrowseScrollOffsetKey.self) { offset in
                scrollOffset = offset
            }
            .ignoresSafeArea(edges: .top)
            .refreshable {
                await refreshHome()
            }
        }
        .background(Color.clear)
        .navigationTitle(navBarVisible ? "首页" : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(navBarVisible ? .visible : .hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    IOSHaptics.light()
                    showingRandomPick = true
                    Task { await pickRandom() }
                } label: {
                    Image(systemName: "dice")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(navBarVisible ? Cinema.text : Color.white)
                        .frame(width: 36, height: 36)
                        .background {
                            if !navBarVisible {
                                Circle()
                                    .fill(.ultraThinMaterial)
                                    .overlay(Circle().fill(Color.black.opacity(0.24)))
                            }
                        }
                }
                .accessibilityLabel("今晚看什么")
            }
        }
        .onAppear { syncActiveHero() }
        .onChange(of: activeHeroItem?.id) { _, _ in syncActiveHero() }
        .task(id: "\(heroItems.count)-\(isPlaybackActive)-\(reduceMotion)") {
            guard heroItems.count > 1, !reduceMotion, !isPlaybackActive else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(8))
                guard !Task.isCancelled, !isPlaybackActive, heroItems.count > 1 else { break }
                let next = (heroIndex + 1) % heroItems.count
                withAnimation(.easeInOut(duration: 0.42)) {
                    heroIndex = next
                }
            }
        }
        .sheet(isPresented: $showingRandomPick) {
            randomPickSheet
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
    }

    // MARK: - Full-Bleed Editorial Hero

    private var statusPill: some View {
        Button {
            if store.demo { onConnect() } else { Task { await store.restore() } }
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(store.demo ? Cinema.secondary : Cinema.amber)
                    .frame(width: 6, height: 6)
                Text(store.demo ? "预览模式 · 点击连接" : "离线缓存 · 点击重连")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.white.opacity(0.92))
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(.ultraThinMaterial, in: Capsule())
            .background(Color.black.opacity(0.35), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: Cinema.hairlineWidth))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(store.demo ? "连接 Jellyfin 服务器" : "重新连接服务器")
    }

    private func heroCarousel(items: [JellyfinItem], height: CGFloat, topInset: CGFloat) -> some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $heroIndex) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    heroSlide(item: item, topInset: topInset)
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: height)

            if items.count > 1 {
                HStack(spacing: 6) {
                    ForEach(0..<items.count, id: \.self) { idx in
                        let active = idx == heroIndex
                        Capsule()
                            .fill(isLightMode ? Cinema.text.opacity(active ? 0.85 : 0.25) : Color.white.opacity(active ? 0.94 : 0.32))
                            .frame(width: active ? 22 : 6, height: 5)
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: heroIndex)
                    }
                }
                .padding(.bottom, 6)
                .allowsHitTesting(false)
            }
        }
        .frame(height: height)
        .clipped()
    }

    private func heroSlide(item: JellyfinItem, topInset: CGFloat) -> some View {
        let isFav = item.userData?.isFavorite == true
        let useWideArtwork = isRegular || (item.imageTags?["Primary"] == nil && !item.id.hasPrefix("demo-"))

        return ZStack(alignment: isRegular ? .bottomLeading : .bottom) {
            MediaArtwork(
                item: item,
                client: store.client,
                cacheServerAddress: store.cacheServerAddress,
                wide: useWideArtwork,
                onImageLoaded: { image in
                    onAmbientImage?(image, "\(item.id)-\(useWideArtwork ? "wide" : "poster")")
                }
            )

            // Top contrast scrim for status bar & toolbar icon + seamless atmospheric bottom dissolve
            LinearGradient(
                stops: [
                    .init(color: Color.black.opacity(0.45), location: 0.0),
                    .init(color: Color.black.opacity(0.12), location: 0.16),
                    .init(color: .clear, location: 0.34),
                    .init(color: Color.black.opacity(0.32), location: 0.56),
                    .init(color: isLightMode ? Color.black.opacity(0.72) : Cinema.darkCanvas.opacity(0.86), location: 0.80),
                    .init(color: isLightMode ? Cinema.background.opacity(0.92) : Cinema.darkCanvas, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    IOSHaptics.light()
                    onNavigate(IOSDestination.forItem(item))
                }

            if isRegular {
                regularHeroContent(item: item, isFav: isFav)
            } else {
                compactHeroContent(item: item, isFav: isFav)
            }
        }
    }

    private func compactHeroContent(item: JellyfinItem, isFav: Bool) -> some View {
        VStack(spacing: 12) {
            MediaLogo(
                item: item,
                client: store.client,
                showTitleFallback: true,
                alignment: .center,
                maxWidth: 280,
                maxHeight: 68,
                titleSize: 30
            )
            .padding(.horizontal, 12)

            heroMetadataRow(for: item)
                .shadow(color: .black.opacity(0.55), radius: 6, y: 1)

            HStack(spacing: 10) {
                Button {
                    IOSHaptics.medium()
                    onPlay(item)
                } label: {
                    Label(primaryActionLabel(for: item), systemImage: "play.fill")
                }
                .buttonStyle(IOSPrimaryCTAStyle(overArtwork: true, fullWidth: true))

                Button {
                    IOSHaptics.light()
                    onNavigate(IOSDestination.forItem(item))
                } label: {
                    Image(systemName: "info")
                }
                .buttonStyle(IOSGlassCircleButtonStyle(size: 50, overArtwork: true))
                .accessibilityLabel("查看 \(item.title) 详情")

                Button {
                    IOSHaptics.light()
                    Task { _ = await store.mark(item, favorite: !isFav) }
                } label: {
                    Image(systemName: isFav ? "heart.fill" : "heart")
                        .foregroundStyle(isFav ? Color.red.opacity(0.94) : Color.white)
                }
                .buttonStyle(IOSGlassCircleButtonStyle(size: 50, overArtwork: true))
                .accessibilityLabel(isFav ? "取消收藏" : "收藏")
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, sidePadding)
        .padding(.bottom, 26)
        .frame(maxWidth: .infinity)
        .environment(\.colorScheme, .dark)
    }

    private func regularHeroContent(item: JellyfinItem, isFav: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            MediaLogo(
                item: item,
                client: store.client,
                showTitleFallback: true,
                alignment: .leading,
                maxWidth: 400,
                maxHeight: 82,
                titleSize: 38
            )

            heroMetadataRow(for: item)
                .shadow(color: .black.opacity(0.55), radius: 6, y: 1)

            if let overview = item.overview?.trimmingCharacters(in: .whitespacesAndNewlines), !overview.isEmpty {
                Text(overview)
                    .font(.callout)
                    .foregroundStyle(Color.white.opacity(0.84))
                    .lineLimit(2)
                    .lineSpacing(3)
                    .frame(maxWidth: 560, alignment: .leading)
                    .shadow(color: .black.opacity(0.55), radius: 6, y: 1)
            }

            HStack(spacing: 12) {
                Button {
                    IOSHaptics.medium()
                    onPlay(item)
                } label: {
                    Label(primaryActionLabel(for: item), systemImage: "play.fill")
                }
                .buttonStyle(IOSPrimaryCTAStyle(overArtwork: true))

                Button {
                    IOSHaptics.light()
                    onNavigate(IOSDestination.forItem(item))
                } label: {
                    Label("详情", systemImage: "info.circle")
                }
                .buttonStyle(IOSSecondaryCTAStyle(overArtwork: true))

                Button {
                    IOSHaptics.light()
                    Task { _ = await store.mark(item, favorite: !isFav) }
                } label: {
                    Image(systemName: isFav ? "heart.fill" : "heart")
                        .foregroundStyle(isFav ? Color.red.opacity(0.94) : Color.white)
                }
                .buttonStyle(IOSGlassCircleButtonStyle(size: 46, overArtwork: true))
                .accessibilityLabel(isFav ? "取消收藏" : "收藏")
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, sidePadding)
        .padding(.bottom, 32)
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.colorScheme, .dark)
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
            parts.append("★ \(rating.formatted(.number.precision(.fractionLength(1))))")
        }

        return HStack(spacing: 6) {
            ForEach(Array(parts.enumerated()), id: \.offset) { idx, part in
                if idx > 0 {
                    Text("·").foregroundStyle(Color.white.opacity(0.45))
                }
                Text(part)
                    .foregroundStyle(Color.white.opacity(idx == 0 ? 0.96 : 0.82))
                    .lineLimit(1)
            }
            if let fetched = fetchedRatings, !fetched.isEmpty {
                if !parts.isEmpty {
                    Text("·").foregroundStyle(Color.white.opacity(0.45))
                }
                ForEach(fetched.heroEntries.prefix(2)) { entry in
                    HStack(spacing: 4) {
                        ExternalRatingBrandMark(source: entry.source)
                        Text(entry.compactDisplayValue)
                            .font(.footnote.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Color.white.opacity(0.95))
                    }
                }
            }
        }
        .font(.footnote.weight(.medium).monospacedDigit())
    }

    // MARK: - Editorial Shelves

    private func continueWatchingShelf(items: [JellyfinItem]) -> some View {
        let cardWidth = IOSGridLayout.continueCardWidth(isRegular: isRegular)
        return VStack(alignment: .leading, spacing: 14) {
            Text("继续观看")
                .font(.title3.weight(.bold))
                .foregroundStyle(Cinema.text)
                .padding(.horizontal, sidePadding)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 16) {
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
                .scrollTargetLayout()
                .padding(.horizontal, sidePadding)
                .padding(.vertical, 2)
            }
            .scrollTargetBehavior(.viewAligned)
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
        return VStack(alignment: .leading, spacing: 12) {
            if let libraryName {
                Button {
                    IOSHaptics.light()
                    onNavigate(.library(id: libraryID, name: libraryName))
                } label: {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(Cinema.text)
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Cinema.muted)
                        Spacer(minLength: 8)
                    }
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, sidePadding)
                .accessibilityLabel("查看全部 \(libraryName)")
            } else {
                Text(title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Cinema.text)
                    .padding(.horizontal, sidePadding)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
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
                .scrollTargetLayout()
                .padding(.horizontal, sidePadding)
                .padding(.vertical, 2)
            }
            .scrollTargetBehavior(.viewAligned)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Tonight's Random Pick Sheet

    private var randomPickSheet: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if loadingRandom && randomCandidate == nil {
                    ProgressView()
                        .controlSize(.large)
                        .padding(.top, 56)
                } else if let picked = randomCandidate {
                    HStack(alignment: .top, spacing: 16) {
                        MediaArtwork(
                            item: picked,
                            client: store.client,
                            cacheServerAddress: store.cacheServerAddress,
                            wide: false
                        )
                        .frame(width: 112, height: 168)
                        .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous)
                                .strokeBorder(Cinema.cardBorder(0.12), lineWidth: Cinema.hairlineWidth)
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            Text(picked.title)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(Cinema.text)
                                .lineLimit(2)

                            HStack(spacing: 6) {
                                if let year = picked.productionYear { Text(String(year)) }
                                if let rating = picked.communityRating {
                                    Text("·")
                                    Text("★ \(rating.formatted(.number.precision(.fractionLength(1))))")
                                }
                            }
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(Cinema.secondary)

                            if let genres = picked.genres?.prefix(3).joined(separator: " / "), !genres.isEmpty {
                                Text(genres)
                                    .font(.caption)
                                    .foregroundStyle(Cinema.muted)
                                    .lineLimit(1)
                            }

                            if let overview = picked.overview?.trimmingCharacters(in: .whitespacesAndNewlines), !overview.isEmpty {
                                Text(overview)
                                    .font(.footnote)
                                    .foregroundStyle(Cinema.secondary)
                                    .lineLimit(4)
                                    .lineSpacing(2)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    HStack(spacing: 10) {
                        Button {
                            IOSHaptics.medium()
                            showingRandomPick = false
                            onPlay(picked)
                        } label: {
                            Label("立即播放", systemImage: "play.fill")
                        }
                        .buttonStyle(IOSPrimaryCTAStyle(fullWidth: true))

                        Button {
                            IOSHaptics.light()
                            showingRandomPick = false
                            onNavigate(IOSDestination.forItem(picked))
                        } label: {
                            Image(systemName: "info")
                        }
                        .buttonStyle(IOSGlassCircleButtonStyle(size: 50, overArtwork: false))
                        .accessibilityLabel("查看详情")

                        Button {
                            IOSHaptics.light()
                            Task { await pickRandom() }
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                        .buttonStyle(IOSGlassCircleButtonStyle(size: 50, overArtwork: false))
                        .accessibilityLabel("换一部推荐")
                    }
                } else {
                    ContentUnavailableView("暂无可推荐影片", systemImage: "dice")
                }

                Toggle("仅推荐未观看影片", isOn: $randomUnwatchedOnly)
                    .font(.subheadline)
                    .onChange(of: randomUnwatchedOnly) { _, _ in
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
                    Button("完成") { showingRandomPick = false }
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
        loadingRandom = true
        defer { loadingRandom = false }
        let previousID = randomCandidate?.id
        var localPool = store.indexedLibraryItems
        if randomUnwatchedOnly {
            let unwatched = localPool.filter { $0.userData?.played != true }
            if !unwatched.isEmpty { localPool = unwatched }
        }
        if localPool.count > 1, let previousID {
            localPool.removeAll { $0.id == previousID }
        }
        if let chosen = localPool.randomElement() {
            randomCandidate = chosen
            return
        }
        guard let client = store.client else {
            randomCandidate = nil
            return
        }
        if let remote = try? await client.randomItems(unwatchedOnly: randomUnwatchedOnly, limit: 12) {
            let filtered = remote.count > 1 ? remote.filter { $0.id != previousID } : remote
            randomCandidate = filtered.randomElement() ?? remote.first
        }
    }

    private func adaptiveHeroHeight(size: CGSize, topInset: CGFloat) -> CGFloat {
        guard size.width > 0, size.height > 0 else { return 480 }
        if isRegular {
            return min(max((size.width * 0.50).rounded(), 460), 600)
        }
        return min(max((size.height * 0.62 + topInset * 0.4).rounded(), 470), 590)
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

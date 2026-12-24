#if os(iOS)
import SwiftUI
import UIKit

// MARK: - 1. Visual Libraries Hub (iPhone Tab Root)

struct IOSLibrariesHubView: View {
    @ObservedObject var store: VesperStore
    let onNavigate: (IOSDestination) -> Void
    let onOpenLocal: () -> Void
    let onConnect: () -> Void

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var isRegular: Bool { horizontalSizeClass == .regular }
    private var sidePadding: CGFloat { IOSGridLayout.sidePadding(isRegular: isRegular) }

    private var bentoColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 14), count: isRegular ? 3 : 2)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if !store.libraries.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("媒体库")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(Cinema.text)

                        LazyVGrid(columns: bentoColumns, spacing: 14) {
                            ForEach(store.libraries) { library in
                                let sample = sampleItem(forLibraryID: library.id)
                                visualLibraryCard(
                                    title: library.name,
                                    subtitle: librarySubtitle(for: library),
                                    symbol: LibraryIconResolver.symbol(for: library),
                                    sampleItem: sample
                                ) {
                                    IOSHaptics.light()
                                    onNavigate(.library(id: library.id, name: library.name))
                                }
                            }
                        }
                    }
                } else if !store.connected && !store.demo {
                    ContentUnavailableView {
                        Label("尚未连接媒体库", systemImage: "server.rack")
                    } description: {
                        Text("连接 Jellyfin 服务器以浏览电影、剧集与合集。")
                    } actions: {
                        Button("连接服务器", action: onConnect)
                            .buttonStyle(IOSPrimaryCTAStyle())
                    }
                    .padding(.top, 48)
                }

                VStack(alignment: .leading, spacing: 14) {
                    Text("精选与工具")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Cinema.text)

                    LazyVGrid(columns: bentoColumns, spacing: 14) {
                        let favoriteSample = store.indexedLibraryItems.first(where: { $0.userData?.isFavorite == true })
                        visualLibraryCard(
                            title: "我的收藏",
                            subtitle: "随时重温挚爱影片",
                            symbol: "heart.fill",
                            sampleItem: favoriteSample
                        ) {
                            IOSHaptics.light()
                            onNavigate(.favorites)
                        }

                        if !store.collections.isEmpty {
                            visualLibraryCard(
                                title: "合集",
                                subtitle: "\(store.collections.count) 个系列专题",
                                symbol: "square.stack.3d.up.fill",
                                sampleItem: store.collections.first
                            ) {
                                IOSHaptics.light()
                                onNavigate(.collections)
                            }
                        }

                        visualLibraryCard(
                            title: "年度观影回顾",
                            subtitle: "海报墙与观影统计",
                            symbol: "sparkles.rectangle.stack",
                            sampleItem: store.shelves.first?.items.first
                        ) {
                            IOSHaptics.light()
                            onNavigate(.yearReview)
                        }

                        visualLibraryCard(
                            title: "本地视频",
                            subtitle: "直接播放设备文件",
                            symbol: "folder.fill",
                            sampleItem: nil
                        ) {
                            IOSHaptics.light()
                            onOpenLocal()
                        }
                    }
                }
            }
            .padding(.horizontal, sidePadding)
            .padding(.top, 12)
            .padding(.bottom, 44)
        }
        .background(Color.clear)
        .navigationTitle("片库")
        .navigationBarTitleDisplayMode(.large)
        .refreshable {
            if store.connected {
                await store.reload(forceIndexSync: false)
            } else if store.showingOfflineCache {
                await store.restore()
            }
        }
    }

    private func visualLibraryCard(
        title: String,
        subtitle: String,
        symbol: String,
        sampleItem: JellyfinItem?,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                if let sampleItem {
                    MediaArtwork(
                        item: sampleItem,
                        client: store.client,
                        cacheServerAddress: store.cacheServerAddress,
                        wide: true
                    )
                    .saturation(0.95)
                    .overlay(
                        LinearGradient(
                            colors: [
                                Color.black.opacity(0.22),
                                Color.black.opacity(0.54),
                                Color.black.opacity(0.86)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                } else {
                    LinearGradient(
                        colors: [Cinema.raised, Cinema.surface],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }

                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: symbol)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(sampleItem != nil ? Color.white.opacity(0.92) : Cinema.text)
                    Spacer(minLength: 8)
                    Text(title)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(sampleItem != nil ? Color.white : Cinema.text)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(sampleItem != nil ? Color.white.opacity(0.76) : Cinema.secondary)
                        .lineLimit(1)
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
            .frame(height: 124)
            .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusXL, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Cinema.radiusXL, style: .continuous)
                    .strokeBorder(sampleItem != nil ? Color.white.opacity(0.16) : Cinema.cardBorder(0.12), lineWidth: Cinema.hairlineWidth)
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.24), radius: 12, y: 5)
        }
        .buttonStyle(IOSPressScaleStyle())
        .accessibilityLabel(title)
    }

    private func sampleItem(forLibraryID id: String) -> JellyfinItem? {
        store.shelves.first(where: { $0.libraryID == id })?.items.first
    }

    private func librarySubtitle(for library: JellyfinItem) -> String {
        if let shelf = store.shelves.first(where: { $0.libraryID == library.id }), !shelf.items.isEmpty {
            return "最近更新 \(shelf.items.count)+ 部"
        }
        switch (library.collectionType ?? "").lowercased() {
        case "movies": return "电影片库"
        case "tvshows": return "剧集片库"
        default: return "媒体库"
        }
    }
}

// MARK: - 2. Favorites & Catalog Views

struct IOSFavoritesView: View {
    @ObservedObject var store: VesperStore
    var refreshID: UUID = UUID()
    let onNavigate: (IOSDestination) -> Void
    let onPlay: (JellyfinItem) -> Void
    let onConnect: () -> Void

    var body: some View {
        IOSCatalogView(
            store: store,
            route: .favorites,
            refreshID: refreshID,
            onNavigate: onNavigate,
            onPlay: onPlay,
            onConnect: onConnect
        )
    }
}

struct IOSCatalogView: View {
    @ObservedObject var store: VesperStore
    let route: BrowseRoute
    var refreshID: UUID = UUID()
    let onNavigate: (IOSDestination) -> Void
    let onPlay: (JellyfinItem) -> Void
    let onConnect: () -> Void

    @StateObject private var model = CatalogModel()
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var isRegular: Bool { horizontalSizeClass == .regular }
    private var sidePadding: CGFloat { IOSGridLayout.sidePadding(isRegular: isRegular) }
    private var isGenreDiscover: Bool { if case .discover(.genre) = route { return true }; return false }
    private var isYearDiscover: Bool { if case .discover(.year) = route { return true }; return false }

    private var effectiveGenre: String? {
        if case .discover(.genre(let name)) = route { return name }
        return model.genre.isEmpty ? nil : model.genre
    }
    private var effectiveYear: CatalogYearFilter {
        if case .discover(.year(let year)) = route { return .year(year) }
        return model.yearFilter
    }
    private var reloadTrigger: String {
        "\(route.title)-\(model.sort)-\(model.filter)-\(effectiveGenre ?? "")-\(effectiveYear.label)-\(model.only4K)-\(refreshID.uuidString)-\(store.connected)-\(store.demo)"
    }
    private var resolvedGenres: [String] {
        var list = model.availableGenres.isEmpty ? store.availableGenresFromIndex : model.availableGenres
        if !model.genre.isEmpty && !list.contains(model.genre) { list.insert(model.genre, at: 0) }
        return list
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if route != .collections { filterAndSortBar }

                if let error = model.error {
                    ContentUnavailableView {
                        Label("无法载入", systemImage: "exclamationmark.circle")
                    } description: {
                        Text(error)
                    } actions: {
                        HStack(spacing: 12) {
                            Button("重试") { Task { await load(append: false) } }
                                .buttonStyle(IOSSecondaryCTAStyle())
                            Button("重新登录", action: onConnect)
                                .buttonStyle(IOSPrimaryCTAStyle())
                        }
                    }
                    .padding(.top, 56)
                } else if model.items.isEmpty {
                    if model.loading {
                        ProgressView().controlSize(.large).frame(maxWidth: .infinity).padding(.top, 80)
                    } else {
                        ContentUnavailableView("暂无媒体", systemImage: "film.stack").padding(.top, 72)
                    }
                } else {
                    LazyVGrid(columns: IOSGridLayout.posterColumns(isRegular: isRegular), alignment: .leading, spacing: 20) {
                        ForEach(model.items) { item in
                            IOSPosterCard(
                                item: item,
                                client: store.client,
                                cacheServerAddress: store.cacheServerAddress,
                                onSelect: { onNavigate(IOSDestination.forItem(item)) },
                                onPlay: { onPlay(item) },
                                onMark: { fav, watched in Task { await markItem(item, favorite: fav, watched: watched) } }
                            )
                            .onAppear { prefetchNextIfNeeded(currentID: item.id) }
                        }
                    }
                    .padding(.horizontal, sidePadding)

                    if model.items.count < model.total {
                        if model.loading {
                            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 20)
                        } else if let pagingError = model.pagingError {
                            VStack(spacing: 10) {
                                Text(pagingError).font(.footnote).foregroundStyle(Cinema.amber)
                                Button("重试载入更多") { Task { await load(append: true) } }
                                    .buttonStyle(IOSSecondaryCTAStyle())
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 16)
                        } else {
                            Color.clear.frame(height: 1).onAppear { Task { await load(append: true) } }
                        }
                    }
                }
            }
            .padding(.top, 6)
            .padding(.bottom, 44)
        }
        .refreshable { await load(append: false, bypassFreshCache: true) }
        .background(Color.clear)
        .navigationTitle(route.title)
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            if model.total > 0 {
                ToolbarItem(placement: .topBarTrailing) {
                    Text("\(model.total) 部")
                        .font(.footnote.weight(.medium).monospacedDigit())
                        .foregroundStyle(Cinema.secondary)
                }
            }
        }
        .onAppear {
            if !model.preferencesHydrated { model.applyPreference(store.catalogPreference(for: route)) }
        }
        .task(id: reloadTrigger) {
            if !model.preferencesHydrated { model.applyPreference(store.catalogPreference(for: route)) }
            await load(append: false)
        }
        .task(id: route) { await loadGenresIfNeeded() }
    }

    private var filterAndSortBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                Menu {
                    Picker("排序", selection: $model.sort) {
                        Text("最近添加").tag("DateCreated")
                        Text("名称").tag("SortName")
                        Text("评分").tag("CommunityRating")
                        Text("出品年份").tag("ProductionYear")
                    }
                } label: { filterChip(sortTitle(model.sort), icon: "arrow.up.arrow.down", active: false) }
                .onChange(of: model.sort) { _, _ in persistPreference() }

                Menu {
                    Picker("观看状态", selection: $model.filter) {
                        Text("全部状态").tag("")
                        Text("未看").tag("IsUnplayed")
                        Text("已看").tag("IsPlayed")
                    }
                } label: {
                    filterChip(
                        model.filter == "IsUnplayed" ? "未看" : (model.filter == "IsPlayed" ? "已看" : "状态"),
                        icon: "eye",
                        active: !model.filter.isEmpty
                    )
                }
                .onChange(of: model.filter) { _, _ in persistPreference() }

                if !isGenreDiscover && !resolvedGenres.isEmpty {
                    Menu {
                        Picker("类型", selection: $model.genre) {
                            Text("全部类型").tag("")
                            ForEach(resolvedGenres, id: \.self) { Text($0).tag($0) }
                        }
                    } label: { filterChip(model.genre.isEmpty ? "类型" : model.genre, icon: "tag", active: !model.genre.isEmpty) }
                    .onChange(of: model.genre) { _, _ in persistPreference() }
                }

                if !isYearDiscover {
                    Menu {
                        Picker("年份", selection: $model.yearFilter) {
                            ForEach(CatalogYearFilter.menuOptions(), id: \.self) { Text($0.label).tag($0) }
                        }
                    } label: {
                        filterChip(model.yearFilter.isActive ? model.yearFilter.label : "年份", icon: "calendar", active: model.yearFilter.isActive)
                    }
                    .onChange(of: model.yearFilter) { _, _ in persistPreference() }
                }

                Button {
                    IOSHaptics.selection()
                    model.only4K.toggle(); persistPreference()
                } label: { filterChip("4K", icon: nil, active: model.only4K) }
                .buttonStyle(.plain)
                .accessibilityLabel("仅看 4K 影片")

                if model.preference.hasActiveFilters {
                    Button {
                        IOSHaptics.selection()
                        model.resetAllFilters(); persistPreference()
                    } label: { filterChip("重置", icon: "arrow.counterclockwise", active: false) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("重置全部筛选")
                }
            }
            .padding(.horizontal, sidePadding)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func filterChip(_ title: String, icon: String?, active: Bool) -> some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).font(.caption.weight(.semibold)) }
            Text(title).font(.subheadline.weight(active ? .semibold : .medium))
        }
        .foregroundStyle(active ? Cinema.primaryText : Cinema.text)
        .padding(.horizontal, 14)
        .frame(height: 36)
        .background(active ? Cinema.primaryFill : Cinema.surface, in: Capsule())
        .overlay {
            if !active {
                Capsule().strokeBorder(Cinema.cardBorder(0.14), lineWidth: Cinema.hairlineWidth).allowsHitTesting(false)
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func sortTitle(_ key: String) -> String {
        switch key {
        case "SortName": "名称"
        case "CommunityRating": "评分"
        case "ProductionYear": "年份"
        default: "最近添加"
        }
    }

    private func persistPreference() { store.saveCatalogPreference(model.preference, for: route) }

    private func markItem(_ item: JellyfinItem, favorite: Bool?, watched: Bool?) async {
        guard let updated = await store.mark(item, favorite: favorite, watched: watched),
              let idx = model.items.firstIndex(where: { $0.id == item.id }) else { return }
        let remove = (route == .favorites && favorite == false)
            || (model.filter == "IsPlayed" && watched == false)
            || (model.filter == "IsUnplayed" && watched == true)
        if remove {
            model.items.remove(at: idx)
            model.total = max(model.total - 1, model.items.count)
        } else {
            model.items[idx] = updated
        }
    }

    private func prefetchNextIfNeeded(currentID: String) {
        guard model.items.count < model.total, !model.loading, model.pagingError == nil else { return }
        let threshold = max(model.items.count - 6, 0)
        if let idx = model.items.firstIndex(where: { $0.id == currentID }), idx >= threshold {
            Task { await load(append: true) }
        }
    }

    private func loadGenresIfNeeded() async {
        guard !model.genresLoaded else { return }
        if store.demo {
            model.availableGenres = store.availableGenresFromIndex; model.genresLoaded = true; return
        }
        if !store.availableGenresFromIndex.isEmpty { model.availableGenres = store.availableGenresFromIndex }
        guard let client = store.client else { return }
        var parent: String?
        if case .library(let id, _) = route { parent = id }
        if let fetched = try? await client.genres(parent: parent), !fetched.isEmpty {
            model.availableGenres = fetched; model.genresLoaded = true
        }
    }

    private var catalogCacheKey: String? {
        guard model.filter.isEmpty, effectiveGenre == nil, !effectiveYear.isActive, !model.only4K else { return nil }
        switch route {
        case .library(let id, _): return "library:\(id):\(model.sort)"
        case .favorites: return "favorites:\(model.sort)"
        case .collection(let id, _): return "collection:\(id)"
        default: return nil
        }
    }

    private func load(append: Bool, bypassFreshCache: Bool = false) async {
        if append && model.loading { return }
        let req = UUID(); model.request = req
        model.loading = true; model.error = nil; model.pagingError = nil
        defer { if model.request == req { model.loading = false } }

        let cacheKey = !append ? catalogCacheKey : nil
        var cachedEntry: MetadataCache.CatalogPageEntry?
        if let cacheKey, !store.demo {
            cachedEntry = await store.cachedCatalog(key: cacheKey)
            guard model.request == req, !Task.isCancelled else { return }
            if let cachedEntry {
                model.items = cachedEntry.items; model.total = cachedEntry.total
                if (!bypassFreshCache && MetadataCache.isFresh(cachedEntry.cachedAt, ttl: MetadataCache.catalogTTL)) || store.client == nil {
                    return
                }
            }
        }

        if route == .collections {
            if !store.collections.isEmpty && !bypassFreshCache {
                model.items = store.collections; model.total = store.collections.count; return
            }
            guard let client = store.client else { return }
            do {
                let cols = try await client.collections()
                guard model.request == req, !Task.isCancelled else { return }
                model.items = cols; model.total = cols.count
            } catch {
                if model.request == req && !Task.isCancelled { model.error = error.localizedDescription }
            }
            return
        }

        if case .collection(let colID, _) = route {
            guard let client = store.client else {
                if cachedEntry == nil { model.error = "离线状态下无法载入合集详情。" }; return
            }
            do {
                let raw = try await client.collectionItems(id: colID)
                guard model.request == req, !Task.isCancelled else { return }
                if let cacheKey { await store.saveCachedCatalog(items: raw, total: raw.count, key: cacheKey) }
                let filtered = CatalogSort.applyLocalFilters(raw, filter: model.filter, genre: effectiveGenre ?? "", yearFilter: effectiveYear, only4K: model.only4K)
                model.items = CatalogSort.sorted(filtered, by: model.sort); model.total = model.items.count
            } catch {
                if model.request == req && !Task.isCancelled && cachedEntry == nil { model.error = error.localizedDescription }
            }
            return
        }

        if store.demo {
            var list = store.shelves.flatMap(\.items)
            if route == .favorites { list = list.filter { $0.userData?.isFavorite == true } }
            list = CatalogSort.applyLocalFilters(list, filter: model.filter, genre: effectiveGenre ?? "", yearFilter: effectiveYear, only4K: model.only4K)
            model.items = CatalogSort.sorted(list, by: model.sort); model.total = model.items.count
            return
        }

        guard let client = store.client else {
            if store.showingOfflineCache && cachedEntry == nil { model.error = "离线模式下仅支持浏览已缓存内容。" }
            return
        }

        var parent: String?
        if case .library(let id, _) = route { parent = id }
        do {
            let result = try await client.items(
                parent: parent,
                favorites: route == .favorites,
                filter: model.filter.isEmpty ? nil : model.filter,
                genres: effectiveGenre.map { [$0] },
                years: effectiveYear.queryYears(),
                is4K: model.only4K ? true : nil,
                sort: model.sort,
                order: CatalogSort.sortOrder(for: model.sort),
                start: append ? model.items.count : 0,
                limit: 60
            )
            guard model.request == req, !Task.isCancelled else { return }
            if append { model.items += result.items } else { model.items = result.items }
            model.total = result.items.isEmpty ? model.items.count : (result.totalRecordCount ?? model.items.count)
            if let cacheKey {
                await store.saveCachedCatalog(items: Array(model.items.prefix(60)), total: model.total, key: cacheKey)
            }
        } catch {
            guard model.request == req, !Task.isCancelled else { return }
            if append { model.pagingError = error.localizedDescription }
            else if cachedEntry == nil { model.error = error.localizedDescription }
        }
    }
}

// MARK: - 3. Person Filmography View (Editorial Header)

struct IOSPersonView: View {
    @ObservedObject var store: VesperStore
    let person: JellyfinItem.Person
    let onNavigate: (IOSDestination) -> Void
    let onPlay: (JellyfinItem) -> Void

    @State private var items: [JellyfinItem] = []
    @State private var bio: String?
    @State private var bioExpanded = false
    @State private var filter: PersonWorksFilter = .all
    @State private var loading = false
    @State private var error: String?

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var isRegular: Bool { horizontalSizeClass == .regular }
    private var sidePadding: CGFloat { IOSGridLayout.sidePadding(isRegular: isRegular) }
    private var movieCount: Int { items.filter { !$0.isSeries }.count }
    private var seriesCount: Int { items.filter { $0.isSeries }.count }
    private var filteredItems: [JellyfinItem] { PersonWorksFilter.filter(items, by: filter) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                personHeader

                if let error {
                    ContentUnavailableView {
                        Label("无法载入作品", systemImage: "exclamationmark.circle")
                    } description: { Text(error) } actions: {
                        Button("重试") { Task { await load(forceRefresh: true) } }
                            .buttonStyle(IOSSecondaryCTAStyle())
                    }
                    .padding(.top, 36)
                } else if loading && items.isEmpty {
                    ProgressView().controlSize(.large).frame(maxWidth: .infinity).padding(.top, 56)
                } else if items.isEmpty {
                    ContentUnavailableView("暂无相关作品", systemImage: "film.stack").padding(.top, 48)
                } else {
                    if movieCount > 0 && seriesCount > 0 {
                        Picker("作品筛选", selection: $filter) {
                            Text("全部 (\(items.count))").tag(PersonWorksFilter.all)
                            Text("电影 (\(movieCount))").tag(PersonWorksFilter.movies)
                            Text("剧集 (\(seriesCount))").tag(PersonWorksFilter.series)
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 360)
                    }

                    LazyVGrid(columns: IOSGridLayout.posterColumns(isRegular: isRegular), alignment: .leading, spacing: 20) {
                        ForEach(filteredItems) { item in
                            IOSPosterCard(
                                item: item,
                                client: store.client,
                                cacheServerAddress: store.cacheServerAddress,
                                onSelect: { onNavigate(IOSDestination.forItem(item)) },
                                onPlay: { onPlay(item) },
                                onMark: { fav, watched in
                                    Task {
                                        if let updated = await store.mark(item, favorite: fav, watched: watched),
                                           let idx = items.firstIndex(where: { $0.id == item.id }) {
                                            items[idx] = updated
                                            await store.saveCachedPerson(bio: bio, items: items, personID: person.id)
                                        }
                                    }
                                }
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, sidePadding)
            .padding(.top, 16)
            .padding(.bottom, 44)
        }
        .refreshable { await load(forceRefresh: true) }
        .background(Color.clear)
        .navigationTitle(person.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: person.id) { await load(forceRefresh: false) }
    }

    private var personHeader: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 18) {
                IOSPersonAvatar(person: person, client: store.client, size: 92)
                VStack(alignment: .leading, spacing: 6) {
                    Text(person.name)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(Cinema.text)
                        .lineLimit(2)
                    HStack(spacing: 8) {
                        if let role = PersonWorksFilter.localizedRole(type: person.type), !role.isEmpty {
                            Text(role)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Cinema.secondary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3)
                                .background(Cinema.tonalFill, in: Capsule())
                        }
                        if !items.isEmpty {
                            Text("\(items.count) 部作品")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(Cinema.secondary)
                        }
                    }
                }
                Spacer(minLength: 0)
            }

            if let bio, !bio.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(bio)
                        .font(.callout)
                        .foregroundStyle(Cinema.secondary)
                        .lineSpacing(4)
                        .lineLimit(bioExpanded ? nil : 4)
                    if bio.count > 110 {
                        Button(bioExpanded ? "收起" : "展开全部") {
                            withAnimation(.easeOut(duration: 0.2)) { bioExpanded.toggle() }
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Cinema.text)
                    }
                }
            }

            Divider().overlay(Cinema.cardBorder(0.10))
        }
    }

    private func load(forceRefresh: Bool) async {
        error = nil
        if store.demo {
            var seen: Set<String> = []
            items = store.shelves.flatMap(\.items).filter { item in
                guard seen.insert(item.id).inserted else { return false }
                return item.people?.contains(where: { $0.id == person.id || $0.name == person.name }) == true
            }
            return
        }
        let cached = await store.cachedPerson(personID: person.id)
        guard !Task.isCancelled else { return }
        if let cached { items = cached.items; bio = cached.bio }
        guard let client = store.client else {
            if cached == nil { error = "请先连接 Jellyfin 服务器。" }; return
        }
        if !forceRefresh, let cached, MetadataCache.isFresh(cached.cachedAt, ttl: MetadataCache.personTTL) { return }
        loading = items.isEmpty
        defer { loading = false }
        do {
            async let works = client.items(personID: person.id)
            async let detail = try? client.item(id: person.id)
            let (page, info) = (try await works, await detail)
            guard !Task.isCancelled else { return }
            items = page.items
            let text = info?.overview?.trimmingCharacters(in: .whitespacesAndNewlines)
            bio = (text?.isEmpty == false) ? text : nil
            await store.saveCachedPerson(bio: bio, items: items, personID: person.id)
        } catch {
            if !Task.isCancelled && cached == nil { self.error = error.localizedDescription }
        }
    }
}
#endif

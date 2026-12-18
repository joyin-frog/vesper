#if os(iOS)
import SwiftUI
import UIKit

// MARK: - 1. Libraries Hub (iPhone Tab Root)

struct IOSLibrariesHubView: View {
    @ObservedObject var store: VesperStore
    let onNavigate: (IOSDestination) -> Void
    let onOpenLocal: () -> Void
    let onConnect: () -> Void

    var body: some View {
        List {
            if !store.libraries.isEmpty {
                Section("媒体库") {
                    ForEach(store.libraries) { library in
                        hubRow(title: library.name, symbol: LibraryIconResolver.symbol(for: library)) {
                            onNavigate(.library(id: library.id, name: library.name))
                        }
                    }
                }
                .listRowBackground(Cinema.surface)
            }

            Section("精选与回顾") {
                hubRow(title: "我的收藏", symbol: "heart") { onNavigate(.favorites) }
                if !store.collections.isEmpty {
                    hubRow(title: "合集", symbol: "square.stack.3d.up", badge: "\(store.collections.count)") {
                        onNavigate(.collections)
                    }
                }
                hubRow(title: "年度观影回顾", symbol: "sparkles.rectangle.stack") { onNavigate(.yearReview) }
                hubRow(title: "打开本地视频", symbol: "folder", action: onOpenLocal)
            }
            .listRowBackground(Cinema.surface)

            if store.libraries.isEmpty && !store.connected && !store.demo {
                Section {
                    Button("连接 Jellyfin 服务器", action: onConnect)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Cinema.text)
                }
                .listRowBackground(Cinema.surface)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Cinema.background.ignoresSafeArea())
        .navigationTitle("片库")
        .refreshable {
            if store.connected {
                await store.reload(forceIndexSync: false)
            } else if store.showingOfflineCache {
                await store.restore()
            }
        }
    }

    private func hubRow(title: String, symbol: String, badge: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(Cinema.text)
                    .frame(width: 24)
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Cinema.text)
                Spacer()
                if let badge {
                    Text(badge)
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(Cinema.muted)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Cinema.muted)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(title)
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
            VStack(alignment: .leading, spacing: 16) {
                if route != .collections { filterAndSortBar }

                if let error = model.error {
                    ContentUnavailableView {
                        Label("无法载入", systemImage: "exclamationmark.circle")
                    } description: {
                        Text(error)
                    } actions: {
                        HStack(spacing: 10) {
                            Button("重试") { Task { await load(append: false) } }.buttonStyle(CinemaButtonStyle())
                            Button("重新登录", action: onConnect).buttonStyle(CinemaButtonStyle(primary: true))
                        }
                    }
                    .padding(.top, 48)
                } else if model.items.isEmpty {
                    if model.loading {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 72)
                    } else {
                        ContentUnavailableView("暂无媒体", systemImage: "film.stack").padding(.top, 72)
                    }
                } else {
                    LazyVGrid(columns: IOSGridLayout.posterColumns(isRegular: isRegular), alignment: .leading, spacing: 18) {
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
                            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 16)
                        } else if let pagingError = model.pagingError {
                            VStack(spacing: 8) {
                                Text(pagingError).font(.system(size: 12)).foregroundStyle(Cinema.amber)
                                Button("重试载入更多") { Task { await load(append: true) } }.buttonStyle(CinemaButtonStyle())
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 12)
                        } else {
                            Color.clear.frame(height: 1).onAppear { Task { await load(append: true) } }
                        }
                    }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 108)
            .overlayVerticalScrollBar()
        }
        .refreshable { await load(append: false, bypassFreshCache: true) }
        .background(Cinema.background.ignoresSafeArea())
        .navigationTitle(route.title)
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            if model.total > 0 {
                ToolbarItem(placement: .topBarTrailing) {
                    Text("\(model.total) 部")
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(Cinema.muted)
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
            HStack(spacing: 8) {
                Menu {
                    Picker("排序", selection: $model.sort) {
                        Text("最近添加").tag("DateCreated")
                        Text("名称").tag("SortName")
                        Text("评分").tag("CommunityRating")
                        Text("出品年份").tag("ProductionYear")
                    }
                } label: { pillLabel(sortTitle(model.sort), icon: "arrow.up.arrow.down", active: false) }
                .onChange(of: model.sort) { _, _ in persistPreference() }

                Menu {
                    Picker("观看状态", selection: $model.filter) {
                        Text("全部状态").tag("")
                        Text("未看").tag("IsUnplayed")
                        Text("已看").tag("IsPlayed")
                    }
                } label: {
                    pillLabel(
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
                    } label: { pillLabel(model.genre.isEmpty ? "类型" : model.genre, icon: "tag", active: !model.genre.isEmpty) }
                    .onChange(of: model.genre) { _, _ in persistPreference() }
                }

                if !isYearDiscover {
                    Menu {
                        Picker("年份", selection: $model.yearFilter) {
                            ForEach(CatalogYearFilter.menuOptions(), id: \.self) { Text($0.label).tag($0) }
                        }
                    } label: {
                        pillLabel(model.yearFilter.isActive ? model.yearFilter.label : "年份", icon: "calendar", active: model.yearFilter.isActive)
                    }
                    .onChange(of: model.yearFilter) { _, _ in persistPreference() }
                }

                Button {
                    model.only4K.toggle(); persistPreference()
                } label: { pillLabel("4K", icon: nil, active: model.only4K) }
                .buttonStyle(.plain).focusEffectDisabled().accessibilityLabel("仅看 4K 影片")

                if model.preference.hasActiveFilters {
                    Button {
                        model.resetAllFilters(); persistPreference()
                    } label: { pillLabel("重置", icon: "arrow.counterclockwise", active: false) }
                    .buttonStyle(.plain).focusEffectDisabled().accessibilityLabel("重置全部筛选")
                }
            }
            .padding(.horizontal, sidePadding)
            .hideHorizontalScrollBar()
        }
        .scrollIndicators(.hidden)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func pillLabel(_ title: String, icon: String?, active: Bool) -> some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).font(.system(size: 11, weight: .medium)) }
            Text(title).font(.system(size: 12, weight: active ? .semibold : .medium))
        }
        .foregroundStyle(active ? Cinema.primaryText : Cinema.ink(0.84))
        .padding(.horizontal, 12).frame(height: 32)
        .background(active ? Cinema.primaryFill : Cinema.surface, in: Capsule())
        .overlay {
            if !active {
                Capsule().strokeBorder(Cinema.cardBorder(0.12), lineWidth: Cinema.hairlineWidth).allowsHitTesting(false)
            }
        }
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

// MARK: - 3. Person Filmography View

@MainActor
private final class IOSPersonState: ObservableObject {
    @Published var items: [JellyfinItem] = []
    @Published var bio: String?
    @Published var bioExpanded = false
    @Published var filter: PersonWorksFilter = .all
    @Published var loading = false
    @Published var error: String?
}

struct IOSPersonView: View {
    @ObservedObject var store: VesperStore
    let person: JellyfinItem.Person
    let onNavigate: (IOSDestination) -> Void
    let onPlay: (JellyfinItem) -> Void

    @StateObject private var model = IOSPersonState()
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var isRegular: Bool { horizontalSizeClass == .regular }
    private var sidePadding: CGFloat { IOSGridLayout.sidePadding(isRegular: isRegular) }
    private var movieCount: Int { model.items.filter { !$0.isSeries }.count }
    private var seriesCount: Int { model.items.filter { $0.isSeries }.count }
    private var filteredItems: [JellyfinItem] { PersonWorksFilter.filter(model.items, by: model.filter) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                personHeaderCard
                if let error = model.error {
                    ContentUnavailableView {
                        Label("无法载入作品", systemImage: "exclamationmark.circle")
                    } description: { Text(error) } actions: {
                        Button("重试") { Task { await load(forceRefresh: true) } }.buttonStyle(CinemaButtonStyle())
                    }
                    .padding(.top, 36)
                } else if model.loading && model.items.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 56)
                } else if model.items.isEmpty {
                    ContentUnavailableView("暂无相关作品", systemImage: "film.stack").padding(.top, 48)
                } else {
                    if movieCount > 0 && seriesCount > 0 {
                        HStack(spacing: 8) {
                            personFilterPill(.all, count: model.items.count)
                            personFilterPill(.movies, count: movieCount)
                            personFilterPill(.series, count: seriesCount)
                        }
                    }
                    LazyVGrid(columns: IOSGridLayout.posterColumns(isRegular: isRegular), alignment: .leading, spacing: 18) {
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
                                           let idx = model.items.firstIndex(where: { $0.id == item.id }) {
                                            model.items[idx] = updated
                                            await store.saveCachedPerson(bio: model.bio, items: model.items, personID: person.id)
                                        }
                                    }
                                }
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, sidePadding)
            .padding(.top, 12)
            .padding(.bottom, 108)
            .overlayVerticalScrollBar()
        }
        .refreshable { await load(forceRefresh: true) }
        .background(Cinema.background.ignoresSafeArea())
        .navigationTitle(person.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: person.id) { await load(forceRefresh: false) }
    }

    private var personHeaderCard: some View {
        HStack(alignment: .top, spacing: 16) {
            IOSPersonAvatar(person: person, client: store.client, size: 78)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(person.name).font(.system(size: 22, weight: .bold)).foregroundStyle(Cinema.text).lineLimit(2)
                    if let role = PersonWorksFilter.localizedRole(type: person.type), !role.isEmpty {
                        Text(role)
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(Cinema.secondary)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Cinema.tonalFill, in: Capsule())
                    }
                }
                if !model.items.isEmpty {
                    Text("共 \(model.items.count) 部作品 · \(movieCount) 部电影 · \(seriesCount) 部剧集")
                        .font(.system(size: 12).monospacedDigit()).foregroundStyle(Cinema.secondary)
                }
                if let bio = model.bio, !bio.isEmpty {
                    Text(bio)
                        .font(.system(size: 12)).foregroundStyle(Cinema.secondary)
                        .lineSpacing(3).lineLimit(model.bioExpanded ? nil : 3)
                    if bio.count > 100 {
                        Button(model.bioExpanded ? "收起" : "展开全部") { model.bioExpanded.toggle() }
                            .buttonStyle(.plain).focusEffectDisabled()
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(Cinema.text)
                            .accessibilityLabel(model.bioExpanded ? "收起简介" : "展开简介")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .modifier(TonalPanel(radius: Cinema.radiusLG, color: Cinema.surface))
    }

    private func personFilterPill(_ filter: PersonWorksFilter, count: Int) -> some View {
        let active = model.filter == filter
        return Button { model.filter = filter } label: {
            Text("\(filter.title) (\(count))")
                .font(.system(size: 12, weight: active ? .semibold : .medium).monospacedDigit())
                .foregroundStyle(active ? Cinema.primaryText : Cinema.ink(0.76))
                .padding(.horizontal, 12).frame(height: 30)
                .background(active ? Cinema.primaryFill : Cinema.tonalFill, in: Capsule())
        }
        .buttonStyle(.plain).focusEffectDisabled().accessibilityLabel("\(filter.title) \(count) 部")
    }

    private func load(forceRefresh: Bool) async {
        model.error = nil
        if store.demo {
            var seen: Set<String> = []
            model.items = store.shelves.flatMap(\.items).filter { item in
                guard seen.insert(item.id).inserted else { return false }
                return item.people?.contains(where: { $0.id == person.id || $0.name == person.name }) == true
            }
            return
        }
        let cached = await store.cachedPerson(personID: person.id)
        guard !Task.isCancelled else { return }
        if let cached { model.items = cached.items; model.bio = cached.bio }
        guard let client = store.client else {
            if cached == nil { model.error = "请先连接 Jellyfin 服务器。" }; return
        }
        if !forceRefresh, let cached, MetadataCache.isFresh(cached.cachedAt, ttl: MetadataCache.personTTL) { return }
        model.loading = model.items.isEmpty
        defer { model.loading = false }
        do {
            async let works = client.items(personID: person.id)
            async let detail = try? client.item(id: person.id)
            let (page, info) = (try await works, await detail)
            guard !Task.isCancelled else { return }
            model.items = page.items
            let text = info?.overview?.trimmingCharacters(in: .whitespacesAndNewlines)
            model.bio = (text?.isEmpty == false) ? text : nil
            await store.saveCachedPerson(bio: model.bio, items: model.items, personID: person.id)
        } catch {
            if !Task.isCancelled && cached == nil { model.error = error.localizedDescription }
        }
    }
}
#endif

import AppKit
import SwiftUI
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

    @FocusState var searchFocused: Bool
    @Environment(\.accessibilityReduceMotion) var reduceMotion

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
                .overlayVerticalScrollBar()
            }
            .coordinateSpace(name: "catalogScroll")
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
            if !model.preferencesHydrated {
                model.applyPreference(store.catalogPreference(for: route))
            }
            if route == .search { searchFocused = true }
            onSelectingChanged?(model.selecting)
        }
        .task(id: route) {
            await loadAvailableGenresIfNeeded()
        }
        .onChange(of: model.sort) { _, _ in persistPreferences() }
        .onChange(of: model.filter) { _, _ in persistPreferences() }
        .onDisappear {
            onSelectingChanged?(false)
        }
        .onChange(of: model.selecting) { _, selecting in
            onSelectingChanged?(selecting)
        }
    }

    @ViewBuilder
    var catalogHeader: some View {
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
                Text("合集")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Cinema.text)
                Spacer(minLength: 8)
                if model.total > 0 {
                    Text("共 \(model.total) 个")
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(Cinema.muted)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    if model.total > 0 {
                        Text("共 \(model.total) 项")
                            .font(.system(size: 12, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(Cinema.secondary)
                    }

                    if !model.filterBarExpanded && model.activeFilterCount > 0 {
                        activeFilterChips
                    }

                    Spacer(minLength: 8)

                    filterToggleButton

                    Picker("排序", selection: $model.sort) {
                        Text("最近添加").tag("DateCreated")
                        Text("名称").tag("SortName")
                        Text("评分").tag("CommunityRating")
                        Text("出品年份").tag("ProductionYear")
                    }
                    .pickerStyle(.menu)
                    .fixedSize()

                    Button {
                        model.selecting.toggle()
                        if !model.selecting { model.selectedIDs.removeAll() }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: model.selecting ? "checkmark" : "checkmark.circle")
                                .font(.system(size: 11, weight: .semibold))
                            Text(model.selecting ? "完成" : "多选")
                                .font(.system(size: 12, weight: model.selecting ? .semibold : .medium))
                        }
                        .foregroundStyle(model.selecting ? Cinema.primaryText : Cinema.ink(0.82))
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(model.selecting ? Cinema.primaryFill : Cinema.tonalFill, in: Capsule())
                        .overlay {
                            if !model.selecting {
                                Capsule()
                                    .strokeBorder(Cinema.specularHighlight, lineWidth: Cinema.hairlineWidth)
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .accessibilityLabel(model.selecting ? "完成多选" : "多选")
                }

                if model.filterBarExpanded {
                    CatalogFilterBar(
                        model: model,
                        availableGenres: resolvedAvailableGenres,
                        showGenrePicker: !isGenreDiscoverRoute,
                        showYearPicker: !isYearDiscoverRoute,
                        onChanged: persistPreferences
                    )
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .top)))
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: model.filterBarExpanded)
        }
    }

    @ViewBuilder
    var activeFilterChips: some View {
        HStack(spacing: 6) {
            if model.filter == "IsUnplayed" {
                activeFilterChip("未看") { model.filter = ""; persistPreferences() }
            } else if model.filter == "IsPlayed" {
                activeFilterChip("已看") { model.filter = ""; persistPreferences() }
            }
            if !model.genre.isEmpty && !isGenreDiscoverRoute {
                activeFilterChip(model.genre) { model.genre = ""; persistPreferences() }
            }
            if model.yearFilter.isActive && !isYearDiscoverRoute {
                activeFilterChip(model.yearFilter.label) { model.yearFilter = .all; persistPreferences() }
            }
            if model.only4K {
                activeFilterChip("4K") { model.only4K = false; persistPreferences() }
            }
        }
    }

    func activeFilterChip(_ title: String, onRemove: @escaping () -> Void) -> some View {
        Button(action: onRemove) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Cinema.text)
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Cinema.muted)
            }
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(Cinema.tonalFill, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(Cinema.specularHighlight, lineWidth: Cinema.hairlineWidth)
                    .allowsHitTesting(false)
            }
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help("清除「\(title)」筛选")
        .accessibilityLabel("清除 \(title) 筛选")
    }

    var isGenreDiscoverRoute: Bool {
        if case .discover(.genre) = route { return true }
        return false
    }

    var isYearDiscoverRoute: Bool {
        if case .discover(.year) = route { return true }
        return false
    }

    var resolvedAvailableGenres: [String] {
        var merged = model.availableGenres.isEmpty ? store.availableGenresFromIndex : model.availableGenres
        if !model.genre.isEmpty && !merged.contains(model.genre) {
            merged.insert(model.genre, at: 0)
        }
        return merged
    }

    var filterToggleButton: some View {
        let activeCount = model.activeFilterCount
        let highlighted = model.filterBarExpanded || activeCount > 0
        return Button {
            model.filterBarExpanded.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.system(size: 11, weight: .semibold))
                Text("筛选")
                    .font(.system(size: 12, weight: highlighted ? .semibold : .medium))
                if activeCount > 0 {
                    Text("\(activeCount)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(highlighted ? Cinema.text : Cinema.primaryText)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(
                            highlighted ? Cinema.background.opacity(0.85) : Cinema.primaryFill,
                            in: Capsule()
                        )
                }
            }
            .foregroundStyle(highlighted ? Cinema.primaryText : Cinema.ink(0.82))
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(highlighted ? Cinema.primaryFill : Cinema.tonalFill, in: Capsule())
            .overlay {
                if !highlighted {
                    Capsule()
                        .strokeBorder(Cinema.specularHighlight, lineWidth: Cinema.hairlineWidth)
                        .allowsHitTesting(false)
                }
            }
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help(model.filterBarExpanded ? "收起筛选" : "展开筛选（观看状态 / 类型 / 年份 / 4K）")
        .accessibilityLabel("筛选")
    }

    func persistPreferences() {
        store.saveCatalogPreference(model.preference, for: route)
    }

    func loadAvailableGenresIfNeeded() async {
        guard !model.genresLoaded else { return }
        if store.demo {
            model.availableGenres = store.availableGenresFromIndex
            model.genresLoaded = true
            return
        }
        if !store.availableGenresFromIndex.isEmpty {
            model.availableGenres = store.availableGenresFromIndex
        }
        guard let client = store.client else { return }
        var parent: String?
        if case .library(let id, _) = route { parent = id }
        if let fetched = try? await client.genres(parent: parent), !fetched.isEmpty {
            model.availableGenres = fetched
            model.genresLoaded = true
        }
    }

    func filterPill(_ title: String, value: String) -> some View {
        let active = model.filter == value
        return Button {
            model.filter = value
        } label: {
            Text(title)
                .font(.system(size: 12, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Cinema.primaryText : Cinema.ink(0.72))
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(active ? Cinema.primaryFill : Cinema.tonalFill, in: Capsule())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }

    var batchActionPill: some View {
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
                        colors: [Cinema.cardBorder(0.14), Cinema.cardBorder(0.03)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: Cinema.hairlineWidth
                )
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.55), radius: 16, y: 6)
    }

    func grid(_ items: [JellyfinItem]) -> some View {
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

    func toggleSelection(for id: String) {
        if !model.selectedIDs.insert(id).inserted {
            model.selectedIDs.remove(id)
        }
    }

    func prefetchNextPageIfNeeded(currentItemID: String) {
        guard model.items.count < model.total, !model.loading, model.pagingError == nil else { return }
        let thresholdIndex = max(model.items.count - 6, 0)
        if let index = model.items.firstIndex(where: { $0.id == currentItemID }), index >= thresholdIndex {
            Task { await load(append: true) }
        }
    }

    func batchMark(favorite: Bool? = nil, watched: Bool? = nil) {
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

    var key: CatalogLoadKey {
        CatalogLoadKey(
            query: model.query,
            searchLibraryID: model.searchLibraryID,
            sort: model.sort,
            filter: model.filter,
            genre: effectiveGenre ?? "",
            yearFilter: effectiveYearFilter,
            only4K: model.only4K,
            refresh: refreshID,
            connected: store.connected,
            demo: store.demo,
            offlineCache: store.showingOfflineCache,
            collectionsCount: store.collections.count,
            server: store.session?.serverID,
            user: store.session?.userID
        )
    }

    var effectiveGenre: String? {
        if case .discover(.genre(let name)) = route { return name }
        return model.genre.isEmpty ? nil : model.genre
    }

    var effectiveYearFilter: CatalogYearFilter {
        if case .discover(.year(let year)) = route { return .year(year) }
        return model.yearFilter
    }

    var catalogCacheKey: String? {
        guard model.filter.isEmpty, effectiveGenre == nil, !effectiveYearFilter.isActive, !model.only4K else { return nil }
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

    func load(append: Bool = false) async {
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
            $0.genre == key.genre &&
            $0.yearFilter == key.yearFilter &&
            $0.only4K == key.only4K &&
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
                var items = CatalogSort.applyLocalFilters(
                    rawItems,
                    filter: model.filter,
                    genre: effectiveGenre ?? "",
                    yearFilter: effectiveYearFilter,
                    only4K: model.only4K
                )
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
            items = CatalogSort.applyLocalFilters(
                items,
                filter: model.filter,
                genre: effectiveGenre ?? "",
                yearFilter: effectiveYearFilter,
                only4K: model.only4K
            )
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
                genres: effectiveGenre.map { [$0] },
                years: effectiveYearFilter.queryYears(),
                is4K: model.only4K ? true : nil,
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

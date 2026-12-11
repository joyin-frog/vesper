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

    func filterPill(_ title: String, value: String) -> some View {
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
            refresh: refreshID,
            connected: store.connected,
            demo: store.demo,
            offlineCache: store.showingOfflineCache,
            collectionsCount: store.collections.count,
            server: store.session?.serverID,
            user: store.session?.userID
        )
    }

    var catalogCacheKey: String? {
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

struct BatchPillButtonStyle: ButtonStyle {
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

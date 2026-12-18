#if os(iOS)
import SwiftUI

private enum IOSSearchScope: String, CaseIterable, Identifiable {
    case all = "全部"
    case movie = "电影"
    case series = "剧集"
    case episode = "单集"
    case person = "演职员"

    var id: String { rawValue }

    func matches(_ item: JellyfinItem) -> Bool {
        switch self {
        case .all: return true
        case .movie: return item.type == "Movie"
        case .series: return item.type == "Series"
        case .episode: return item.type == "Episode"
        case .person: return item.type == "Person"
        }
    }
}

@MainActor
private final class IOSSearchModel: ObservableObject {
    @Published var query = ""
    @Published var scope: IOSSearchScope = .all
    @Published var results: [JellyfinItem] = []
    @Published var loading = false
    @Published var error: String?
    var requestID = UUID()

    func suggestions(from store: VesperStore) -> [JellyfinItem] {
        var seen: Set<String> = []
        let pool = (store.continueWatching + store.shelves.flatMap(\.items))
            .filter { seen.insert($0.id).inserted }
        return Array(pool.prefix(12))
    }
}

struct IOSSearchView: View {
    @ObservedObject var store: VesperStore
    let onNavigate: (IOSDestination) -> Void
    let onPlay: (JellyfinItem) -> Void

    @StateObject private var model = IOSSearchModel()
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var isRegular: Bool { horizontalSizeClass == .regular }
    private var sidePadding: CGFloat { IOSGridLayout.sidePadding(isRegular: isRegular) }
    private var trimmedQuery: String { model.query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var filteredResults: [JellyfinItem] {
        model.results.filter { model.scope.matches($0) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if trimmedQuery.isEmpty {
                    if !store.searchHistory.isEmpty {
                        recentHistorySection
                    }
                    suggestionsSection
                } else {
                    scopeFilterStrip

                    if let error = model.error, filteredResults.isEmpty {
                        ContentUnavailableView {
                            Label("搜索失败", systemImage: "exclamationmark.circle")
                        } description: {
                            Text(error)
                        }
                        .padding(.top, 48)
                    } else if filteredResults.isEmpty {
                        if model.loading {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("正在搜索「\(trimmedQuery)」…")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Cinema.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 56)
                        } else {
                            ContentUnavailableView.search(text: trimmedQuery)
                                .padding(.top, 48)
                        }
                    } else {
                        groupedResultsView
                    }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 108)
            .overlayVerticalScrollBar()
        }
        .background(Cinema.background.ignoresSafeArea())
        .navigationTitle("搜索")
        .searchable(
            text: $model.query,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "片名、拼音首字母、导演或类型"
        )
        .onSubmit(of: .search) {
            if !trimmedQuery.isEmpty {
                store.recordSearchHistory(trimmedQuery)
            }
        }
        .task(id: model.query) {
            await performSearch()
        }
    }

    // MARK: - Recent History & Suggestions

    private var recentHistorySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("最近搜索")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Cinema.text)
                Spacer()
                Button("清空") {
                    store.clearSearchHistory()
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Cinema.secondary)
                .accessibilityLabel("清空搜索历史")
            }
            .padding(.horizontal, sidePadding)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(store.searchHistory, id: \.self) { entry in
                        HStack(spacing: 6) {
                            Button {
                                model.query = entry
                            } label: {
                                Text(entry)
                                    .font(.system(size: 13))
                                    .foregroundStyle(Cinema.text)
                                    .lineLimit(1)
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .accessibilityLabel("搜索 \(entry)")

                            Button {
                                store.removeSearchHistory(entry)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Cinema.muted)
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .accessibilityLabel("删除历史 \(entry)")
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(Cinema.surface, in: Capsule())
                        .overlay {
                            Capsule()
                                .strokeBorder(Cinema.cardBorder(0.10), lineWidth: Cinema.hairlineWidth)
                                .allowsHitTesting(false)
                        }
                    }
                }
                .padding(.horizontal, sidePadding)
                .hideHorizontalScrollBar()
            }
            .scrollIndicators(.hidden)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var suggestionsSection: some View {
        let items = model.suggestions(from: store)
        return Group {
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("片库推荐")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Cinema.text)
                        .padding(.horizontal, sidePadding)

                    LazyVGrid(
                        columns: IOSGridLayout.posterColumns(isRegular: isRegular),
                        alignment: .leading,
                        spacing: 16
                    ) {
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
                        }
                    }
                    .padding(.horizontal, sidePadding)
                }
            }
        }
    }

    // MARK: - Scopes & Grouped Results

    private var scopeFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(IOSSearchScope.allCases) { scope in
                    let active = model.scope == scope
                    let count = model.results.filter { scope.matches($0) }.count
                    Button {
                        model.scope = scope
                    } label: {
                        HStack(spacing: 4) {
                            Text(scope.rawValue)
                            if scope != .all && count > 0 {
                                Text("\(count)")
                                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                                    .opacity(0.72)
                            }
                        }
                        .font(.system(size: 12, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? Cinema.primaryText : Cinema.ink(0.78))
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(active ? Cinema.primaryFill : Cinema.surface, in: Capsule())
                        .overlay {
                            if !active {
                                Capsule()
                                    .strokeBorder(Cinema.cardBorder(0.10), lineWidth: Cinema.hairlineWidth)
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .accessibilityLabel("筛选 \(scope.rawValue)")
                }
            }
            .padding(.horizontal, sidePadding)
            .hideHorizontalScrollBar()
        }
        .scrollIndicators(.hidden)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var groupedResultsView: some View {
        if model.scope == .all {
            let groups: [(String, [JellyfinItem])] = [
                ("电影", model.results.filter { $0.type == "Movie" }),
                ("剧集", model.results.filter { $0.type == "Series" }),
                ("单集", model.results.filter { $0.type == "Episode" }),
                ("演职员", model.results.filter { $0.type == "Person" }),
                ("其他", model.results.filter { !["Movie", "Series", "Episode", "Person"].contains($0.type ?? "") })
            ].filter { !$0.1.isEmpty }

            VStack(alignment: .leading, spacing: 18) {
                ForEach(groups, id: \.0) { title, items in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(title)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Cinema.text)
                            Spacer()
                            Text("\(items.count)")
                                .font(.system(size: 12).monospacedDigit())
                                .foregroundStyle(Cinema.muted)
                        }
                        .padding(.horizontal, sidePadding)

                        VStack(spacing: 8) {
                            ForEach(items) { item in
                                resultRow(item)
                            }
                        }
                        .padding(.horizontal, sidePadding)
                    }
                }
            }
        } else {
            LazyVStack(spacing: 8) {
                ForEach(filteredResults) { item in
                    resultRow(item)
                }
            }
            .padding(.horizontal, sidePadding)
        }
    }

    private func resultRow(_ item: JellyfinItem) -> some View {
        Button {
            commitSelection(item)
        } label: {
            HStack(spacing: 12) {
                if item.type == "Person" {
                    let person = JellyfinItem.Person(
                        id: item.id,
                        name: item.name,
                        role: nil,
                        type: nil,
                        primaryImageTag: item.imageTags?["Primary"]
                    )
                    IOSPersonAvatar(person: person, client: store.client, size: 46)
                } else {
                    MediaArtwork(
                        item: item,
                        client: store.client,
                        cacheServerAddress: store.cacheServerAddress,
                        wide: false
                    )
                    .frame(width: 42, height: 62)
                    .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusXS, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Cinema.text)
                        .lineLimit(1)

                    if let original = item.originalTitle, !original.isEmpty, original != item.title {
                        Text(original)
                            .font(.system(size: 11))
                            .foregroundStyle(Cinema.muted)
                            .lineLimit(1)
                    }

                    Text(metaLine(for: item))
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(Cinema.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(typeLabel(for: item))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Cinema.muted)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Cinema.tonalFill, in: Capsule())
            }
            .padding(10)
            .modifier(TonalPanel(radius: Cinema.radiusMD, color: Cinema.surface))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(item.title)
        .contextMenu {
            if item.type != "Person" && item.type != "BoxSet" {
                Button("立即播放", systemImage: "play.fill") { onPlay(item) }
            }
            Button("查看详情", systemImage: "info.circle") { commitSelection(item) }
        }
    }

    private func commitSelection(_ item: JellyfinItem) {
        if !trimmedQuery.isEmpty {
            store.recordSearchHistory(trimmedQuery)
        }
        onNavigate(IOSDestination.forItem(item))
    }

    private func metaLine(for item: JellyfinItem) -> String {
        var parts: [String] = []
        if item.type == "Episode", let code = IOSMediaFormatters.shortEpisodeCode(item) {
            parts.append("\(code) · \(item.name)")
        }
        if let year = item.productionYear { parts.append(String(year)) }
        if let genres = item.genres?.prefix(2).joined(separator: " / "), !genres.isEmpty {
            parts.append(genres)
        }
        if let rating = item.communityRating {
            parts.append("★ \(rating.formatted(.number.precision(.fractionLength(1))))")
        }
        return parts.isEmpty ? typeLabel(for: item) : parts.joined(separator: " · ")
    }

    private func typeLabel(for item: JellyfinItem) -> String {
        switch item.type {
        case "Series": "剧集"
        case "Episode": "单集"
        case "BoxSet": "合集"
        case "Person": "演职员"
        default: "电影"
        }
    }

    private func performSearch() async {
        let query = trimmedQuery
        model.error = nil
        if query.isEmpty {
            model.loading = false
            model.results = []
            return
        }

        let token = UUID()
        model.requestID = token
        let localHits = store.localSearch(query, limit: 20)
        model.results = localHits

        if store.demo || !store.connected {
            model.loading = false
            return
        }

        model.loading = true
        try? await Task.sleep(for: .milliseconds(220))
        guard !Task.isCancelled, model.requestID == token, let client = store.client else { return }

        do {
            let page = try await client.items(search: query, limit: 24)
            guard !Task.isCancelled, model.requestID == token else { return }
            model.results = LocalSearch.merge(local: localHits, remote: page.items, limit: 30)
            model.loading = false
        } catch {
            guard !Task.isCancelled, model.requestID == token else { return }
            model.loading = false
            if localHits.isEmpty {
                model.error = error.localizedDescription
            }
        }
    }
}
#endif

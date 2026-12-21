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

struct IOSSearchView: View {
    @ObservedObject var store: VesperStore
    let onNavigate: (IOSDestination) -> Void
    let onPlay: (JellyfinItem) -> Void

    @State private var query = ""
    @State private var scope: IOSSearchScope = .all
    @State private var results: [JellyfinItem] = []
    @State private var loading = false
    @State private var error: String?
    @State private var requestID = UUID()

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var isRegular: Bool { horizontalSizeClass == .regular }
    private var sidePadding: CGFloat { IOSGridLayout.sidePadding(isRegular: isRegular) }
    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var filteredResults: [JellyfinItem] {
        results.filter { scope.matches($0) }
    }

    private var suggestions: [JellyfinItem] {
        var seen: Set<String> = []
        let pool = (store.continueWatching + store.shelves.flatMap(\.items))
            .filter { seen.insert($0.id).inserted }
        return Array(pool.prefix(12))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if trimmedQuery.isEmpty {
                    if !store.searchHistory.isEmpty {
                        recentHistorySection
                    }
                    suggestionsSection
                } else {
                    scopeFilterStrip

                    if let error, filteredResults.isEmpty {
                        ContentUnavailableView {
                            Label("搜索失败", systemImage: "exclamationmark.circle")
                        } description: {
                            Text(error)
                        }
                        .padding(.top, 48)
                    } else if filteredResults.isEmpty {
                        if loading {
                            HStack(spacing: 12) {
                                ProgressView()
                                Text("正在搜索「\(trimmedQuery)」…")
                                    .font(.subheadline)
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
            .padding(.bottom, 44)
        }
        .background(Color.clear)
        .navigationTitle("搜索")
        .navigationBarTitleDisplayMode(.large)
        .searchable(
            text: $query,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "片名、拼音首字母、导演或类型"
        )
        .onSubmit(of: .search) {
            if !trimmedQuery.isEmpty {
                store.recordSearchHistory(trimmedQuery)
            }
        }
        .task(id: query) {
            await performSearch()
        }
    }

    // MARK: - Recent History & Suggestions

    private var recentHistorySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("最近搜索")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(Cinema.text)
                Spacer()
                Button("清空") {
                    IOSHaptics.light()
                    store.clearSearchHistory()
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Cinema.secondary)
                .frame(minHeight: 44)
                .accessibilityLabel("清空搜索历史")
            }
            .padding(.horizontal, sidePadding)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(store.searchHistory, id: \.self) { entry in
                        HStack(spacing: 6) {
                            Button {
                                IOSHaptics.selection()
                                query = entry
                            } label: {
                                Text(entry)
                                    .font(.subheadline)
                                    .foregroundStyle(Cinema.text)
                                    .lineLimit(1)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("搜索 \(entry)")

                            Button {
                                IOSHaptics.light()
                                store.removeSearchHistory(entry)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(Cinema.muted)
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("删除历史 \(entry)")
                        }
                        .padding(.leading, 14)
                        .padding(.trailing, 8)
                        .frame(height: 38)
                        .background(Cinema.surface, in: Capsule())
                        .overlay {
                            Capsule()
                                .strokeBorder(Cinema.cardBorder(0.12), lineWidth: Cinema.hairlineWidth)
                                .allowsHitTesting(false)
                        }
                        .frame(minHeight: 44)
                    }
                }
                .padding(.horizontal, sidePadding)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var suggestionsSection: some View {
        Group {
            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    Text("探索片库")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Cinema.text)
                        .padding(.horizontal, sidePadding)

                    LazyVGrid(
                        columns: IOSGridLayout.posterColumns(isRegular: isRegular),
                        alignment: .leading,
                        spacing: 20
                    ) {
                        ForEach(suggestions) { item in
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

    // MARK: - Scopes & Clean Borderless Result Rows

    private var scopeFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(IOSSearchScope.allCases) { item in
                    let active = scope == item
                    let count = results.filter { item.matches($0) }.count
                    Button {
                        IOSHaptics.selection()
                        scope = item
                    } label: {
                        HStack(spacing: 5) {
                            Text(item.rawValue)
                            if item != .all && count > 0 {
                                Text("\(count)")
                                    .font(.caption.weight(.medium).monospacedDigit())
                                    .opacity(0.75)
                            }
                        }
                        .font(.subheadline.weight(active ? .semibold : .medium))
                        .foregroundStyle(active ? Cinema.primaryText : Cinema.text)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(active ? Cinema.primaryFill : Cinema.surface, in: Capsule())
                        .overlay {
                            if !active {
                                Capsule()
                                    .strokeBorder(Cinema.cardBorder(0.12), lineWidth: Cinema.hairlineWidth)
                                    .allowsHitTesting(false)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("筛选 \(item.rawValue)")
                }
            }
            .padding(.horizontal, sidePadding)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var groupedResultsView: some View {
        if scope == .all {
            let groups: [(String, [JellyfinItem])] = [
                ("电影", results.filter { $0.type == "Movie" }),
                ("剧集", results.filter { $0.type == "Series" }),
                ("单集", results.filter { $0.type == "Episode" }),
                ("演职员", results.filter { $0.type == "Person" }),
                ("其他", results.filter { !["Movie", "Series", "Episode", "Person"].contains($0.type ?? "") })
            ].filter { !$0.1.isEmpty }

            VStack(alignment: .leading, spacing: 24) {
                ForEach(groups, id: \.0) { title, items in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(title)
                                .font(.headline.weight(.bold))
                                .foregroundStyle(Cinema.text)
                            Spacer()
                            Text("\(items.count)")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(Cinema.muted)
                        }
                        .padding(.horizontal, sidePadding)

                        VStack(spacing: 0) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                                if idx > 0 {
                                    Divider()
                                        .overlay(Cinema.cardBorder(0.08))
                                        .padding(.leading, 68)
                                }
                                resultRow(item)
                            }
                        }
                        .padding(.horizontal, sidePadding)
                    }
                }
            }
        } else {
            LazyVStack(spacing: 0) {
                ForEach(Array(filteredResults.enumerated()), id: \.element.id) { idx, item in
                    if idx > 0 {
                        Divider()
                            .overlay(Cinema.cardBorder(0.08))
                            .padding(.leading, 68)
                    }
                    resultRow(item)
                }
            }
            .padding(.horizontal, sidePadding)
        }
    }

    private func resultRow(_ item: JellyfinItem) -> some View {
        Button {
            IOSHaptics.light()
            commitSelection(item)
        } label: {
            HStack(spacing: 14) {
                if item.type == "Person" {
                    let person = JellyfinItem.Person(
                        id: item.id,
                        name: item.name,
                        role: nil,
                        type: nil,
                        primaryImageTag: item.imageTags?["Primary"]
                    )
                    IOSPersonAvatar(person: person, client: store.client, size: 54)
                } else {
                    MediaArtwork(
                        item: item,
                        client: store.client,
                        cacheServerAddress: store.cacheServerAddress,
                        wide: false
                    )
                    .frame(width: 48, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous)
                            .strokeBorder(Cinema.cardBorder(0.10), lineWidth: Cinema.hairlineWidth)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Cinema.text)
                        .lineLimit(1)

                    if let original = item.originalTitle, !original.isEmpty, original != item.title {
                        Text(original)
                            .font(.caption)
                            .foregroundStyle(Cinema.muted)
                            .lineLimit(1)
                    }

                    Text(metaLine(for: item))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(Cinema.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Cinema.muted)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(IOSPressScaleStyle(scale: 0.985))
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
        let trimmed = trimmedQuery
        error = nil
        if trimmed.isEmpty {
            loading = false
            results = []
            return
        }

        let token = UUID()
        requestID = token
        let localHits = store.localSearch(trimmed, limit: 20)
        results = localHits

        if store.demo || !store.connected {
            loading = false
            return
        }

        loading = true
        try? await Task.sleep(for: .milliseconds(220))
        guard !Task.isCancelled, requestID == token, let client = store.client else { return }

        do {
            let page = try await client.items(search: trimmed, limit: 24)
            guard !Task.isCancelled, requestID == token else { return }
            results = LocalSearch.merge(local: localHits, remote: page.items, limit: 30)
            loading = false
        } catch {
            guard !Task.isCancelled, requestID == token else { return }
            loading = false
            if localHits.isEmpty {
                self.error = error.localizedDescription
            }
        }
    }
}
#endif

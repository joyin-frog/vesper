import SwiftUI

struct CommandSearchOverlay: View {
    @ObservedObject var store: VesperStore
    let dismiss: () -> Void
    let select: (JellyfinItem) -> Void
    @StateObject private var model = CommandSearchModel()
    @FocusState private var inputFocused: Bool

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.62)
                .ignoresSafeArea()
                .onTapGesture { dismiss() }

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.75))

                    TextField("搜索片名、拼音首字母、导演或类型…", text: $model.query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .foregroundStyle(Cinema.text)
                        .focused($inputFocused)
                        .onSubmit {
                            if let target = model.selectedItem {
                                commitSelection(target)
                            }
                        }

                    if model.loading {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.8)
                    }

                    Button {
                        dismiss()
                    } label: {
                        Text("ESC")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.62))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .help("关闭搜索 (Esc)")
                    .keyboardShortcut(.escape, modifiers: [])
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background(Color.white.opacity(0.025))

                Rectangle()
                    .fill(Color.white.opacity(0.06))
                    .frame(height: 1)

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            if model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !store.searchHistory.isEmpty {
                                searchHistoryBar
                            }

                            if let error = model.error, model.results.isEmpty {
                                Text(error)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Cinema.amber)
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .padding(.vertical, 24)
                            } else if model.results.isEmpty {
                                let trimmed = model.query.trimmingCharacters(in: .whitespacesAndNewlines)
                                if model.loading && !trimmed.isEmpty {
                                    Text("正在搜索「\(trimmed)」…")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Color.white.opacity(0.48))
                                        .frame(maxWidth: .infinity, alignment: .center)
                                        .padding(.vertical, 28)
                                } else {
                                    Text(trimmed.isEmpty ? "输入关键词或拼音首字母查找影片、剧集" : "未找到匹配「\(trimmed)」的内容")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Color.white.opacity(0.45))
                                        .frame(maxWidth: .infinity, alignment: .center)
                                        .padding(.vertical, 28)
                                }
                            } else {
                                ForEach(Array(model.results.enumerated()), id: \.element.id) { index, item in
                                    resultRow(item, highlighted: index == model.selectedIndex)
                                        .id(item.id)
                                        .onHover { hovering in
                                            if hovering { model.selectedIndex = index }
                                        }
                                }
                            }
                        }
                        .padding(8)
                    }
                    .frame(maxHeight: 340)
                    .scrollIndicators(.hidden)
                    .onChange(of: model.selectedIndex) { _, newIndex in
                        guard model.results.indices.contains(newIndex) else { return }
                        proxy.scrollTo(model.results[newIndex].id, anchor: .center)
                    }
                }
            }
            .frame(maxWidth: 576)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Cinema.radiusOverlay, style: .continuous))
            .background(Cinema.popover, in: RoundedRectangle(cornerRadius: Cinema.radiusOverlay, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Cinema.radiusOverlay, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.14), .white.opacity(0.04), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: Cinema.borderWidth
                    )
                    .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusOverlay, style: .continuous))
            .shadow(color: .black.opacity(0.75), radius: 30, y: 14)
            .padding(.top, 84)
            .padding(.horizontal, 20)
        }
        .onAppear {
            inputFocused = true
            model.seedSuggestions(from: store)
        }
        .task(id: model.query) {
            await search()
        }
        .onKeyPress(.upArrow) {
            model.moveSelection(-1)
            return .handled
        }
        .onKeyPress(.downArrow) {
            model.moveSelection(1)
            return .handled
        }
        .onKeyPress(.escape) {
            dismiss()
            return .handled
        }
    }

    private var searchHistoryBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("最近搜索")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.45))
                Spacer()
                Button("清空") {
                    store.clearSearchHistory()
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .font(.system(size: 11))
                .foregroundStyle(Color.white.opacity(0.45))
            }
            .padding(.horizontal, 8)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(store.searchHistory, id: \.self) { entry in
                        HStack(spacing: 4) {
                            Button {
                                model.query = entry
                            } label: {
                                Text(entry)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.white.opacity(0.84))
                                    .lineLimit(1)
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()

                            Button {
                                store.removeSearchHistory(entry)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(Color.white.opacity(0.42))
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .accessibilityLabel("删除搜索历史 \(entry)")
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.07), in: Capsule())
                    }
                }
                .padding(.horizontal, 8)
                .hideHorizontalScrollBar()
            }
            .scrollIndicators(.hidden)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    private func commitSelection(_ item: JellyfinItem) {
        let trimmed = model.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            store.recordSearchHistory(trimmed)
        }
        select(item)
    }

    private func resultRow(_ item: JellyfinItem, highlighted: Bool) -> some View {
        Button {
            commitSelection(item)
        } label: {
            HStack(spacing: 12) {
                MediaArtwork(item: item, client: store.client, wide: false)
                    .frame(width: 32, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(item.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Cinema.text)
                            .lineLimit(1)
                        if let original = item.originalTitle, !original.isEmpty, original != item.title {
                            Text(original)
                                .font(.system(size: 11))
                                .foregroundStyle(Color.white.opacity(0.42))
                                .lineLimit(1)
                        }
                    }

                    Text(metaLine(for: item))
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Text(typeLabel(for: item))
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(0.45))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(highlighted ? Cinema.tonalFillHover : Color.clear, in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }

    private func metaLine(for item: JellyfinItem) -> String {
        var parts: [String] = []
        if item.type == "Episode" {
            parts.append(item.episodeLabel)
        }
        if let year = item.productionYear { parts.append(String(year)) }
        if let genres = item.genres?.prefix(2).joined(separator: " / "), !genres.isEmpty {
            parts.append(genres)
        }
        if let rating = item.communityRating {
            parts.append("评分 \(rating.formatted(.number.precision(.fractionLength(1))))")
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

    private func search() async {
        let trimmed = model.query.trimmingCharacters(in: .whitespacesAndNewlines)
        model.error = nil
        if trimmed.isEmpty {
            model.loading = false
            model.seedSuggestions(from: store)
            return
        }
        let token = UUID()
        model.requestID = token
        let localMatches = store.localSearch(trimmed, limit: 12)
        model.results = localMatches
        model.selectedIndex = 0
        if store.demo || !store.connected {
            model.loading = false
            return
        }
        model.loading = true
        try? await Task.sleep(for: .milliseconds(220))
        guard !Task.isCancelled, model.requestID == token, let client = store.client else { return }
        do {
            let page = try await client.items(search: trimmed, limit: 15)
            guard !Task.isCancelled, model.requestID == token else { return }
            let previousSelectedID = model.selectedItem?.id
            var seen = Set(page.items.map(\.id))
            let merged = page.items + localMatches.filter { seen.insert($0.id).inserted }
            let finalResults = Array(merged.prefix(15))
            model.results = finalResults
            if let previousSelectedID,
               let preserved = finalResults.firstIndex(where: { $0.id == previousSelectedID }) {
                model.selectedIndex = preserved
            } else {
                model.selectedIndex = 0
            }
            model.loading = false
        } catch {
            guard !Task.isCancelled, model.requestID == token else { return }
            model.loading = false
            if localMatches.isEmpty {
                model.error = error.localizedDescription
            }
        }
    }
}

@MainActor
private final class CommandSearchModel: ObservableObject {
    @Published var query = ""
    @Published var results: [JellyfinItem] = []
    @Published var selectedIndex = 0
    @Published var loading = false
    @Published var error: String?
    var requestID = UUID()

    var selectedItem: JellyfinItem? {
        guard results.indices.contains(selectedIndex) else { return results.first }
        return results[selectedIndex]
    }

    func seedSuggestions(from store: VesperStore) {
        var seen: Set<String> = []
        let pool = (store.continueWatching + store.shelves.flatMap(\.items))
            .filter { seen.insert($0.id).inserted }
        results = Array(pool.prefix(7))
        selectedIndex = 0
    }

    func moveSelection(_ delta: Int) {
        guard !results.isEmpty else { return }
        selectedIndex = (selectedIndex + delta + results.count) % results.count
    }
}

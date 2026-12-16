import SwiftUI

enum PersonWorksFilter: String, CaseIterable, Identifiable {
    case all, movies, series

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "全部"
        case .movies: "电影"
        case .series: "电视剧"
        }
    }

    static func filter(_ items: [JellyfinItem], by filter: PersonWorksFilter) -> [JellyfinItem] {
        switch filter {
        case .all:
            return items
        case .movies:
            return items.filter { !$0.isSeries }
        case .series:
            return items.filter { $0.isSeries }
        }
    }

    static func localizedRole(type: String?, role: String? = nil) -> String? {
        switch type {
        case "Director": return "导演"
        case "Writer": return "编剧"
        case "Producer": return "制片"
        case "Actor": return "演员"
        case "Composer": return "配乐"
        case "GuestStar": return "客串"
        default:
            if let role = role?.trimmingCharacters(in: .whitespacesAndNewlines), !role.isEmpty {
                return role
            }
            return type
        }
    }
}

struct PersonPage: View {
    @ObservedObject var store: VesperStore
    let person: JellyfinItem.Person
    var refreshToken: UUID = UUID()
    let show: (JellyfinItem) -> Void
    let play: (JellyfinItem) -> Void
    var onReconnect: (() -> Void)? = nil

    @StateObject private var model = PersonModel()

    private var filteredItems: [JellyfinItem] {
        PersonWorksFilter.filter(model.items, by: model.filter)
    }

    private var movieCount: Int {
        model.items.filter { !$0.isSeries }.count
    }

    private var seriesCount: Int {
        model.items.filter { $0.isSeries }.count
    }

    private var showTypeTabs: Bool {
        movieCount > 0 && seriesCount > 0
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                personHeader
                    .padding(.top, Cinema.toolbarHeight + 18)

                if let error = model.error {
                    ContentUnavailableView {
                        Label("无法载入作品", systemImage: "exclamationmark.circle")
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
                    .padding(.top, 36)
                } else if model.loading && model.items.isEmpty {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 56)
                } else if model.items.isEmpty {
                    ContentUnavailableView {
                        Label("当前媒体库暂无相关作品", systemImage: "film.stack")
                    } description: {
                        Text("未在已连接的媒体库中找到 \(person.name) 的电影或剧集。")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 48)
                } else {
                    if showTypeTabs {
                        filterBar
                    }

                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 136, maximum: 184), spacing: 18)],
                        spacing: 22
                    ) {
                        ForEach(filteredItems) { item in
                            PosterCard(
                                item: item,
                                client: store.client,
                                show: { show(item) },
                                play: { play(item) },
                                mark: { favorite, watched in
                                    Task {
                                        if let updated = await store.mark(item, favorite: favorite, watched: watched),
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
            .padding(.horizontal, Cinema.sidePadding)
            .padding(.bottom, 96)
            .background(alignment: .top) {
                BrowseScrollOffsetReader(coordinateSpaceName: "personScroll")
            }
            .overlayVerticalScrollBar()
        }
        .coordinateSpace(name: "personScroll")
        .task(id: person.id) { await load(forceRefresh: false) }
        .onChange(of: refreshToken) { _, _ in
            Task { await load(forceRefresh: true) }
        }
    }

    private var personHeader: some View {
        HStack(alignment: .top, spacing: 22) {
            PersonAvatar(person: person, client: store.client, size: 96)
                .shadow(color: .black.opacity(0.45), radius: 18, y: 8)

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(person.name)
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(Cinema.text)
                        .lineLimit(2)

                    if let roleLabel = PersonWorksFilter.localizedRole(type: person.type), !roleLabel.isEmpty {
                        Text(roleLabel)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Cinema.ink(0.76))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(Cinema.tonalFill, in: Capsule())
                            .overlay {
                                Capsule()
                                    .strokeBorder(Cinema.specularHighlight, lineWidth: Cinema.hairlineWidth)
                                    .allowsHitTesting(false)
                            }
                    }
                }

                if !model.items.isEmpty {
                    Text(workSummaryText)
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(Cinema.secondary)
                }

                if let bio = model.bio, !bio.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(bio)
                            .font(.system(size: 13))
                            .foregroundStyle(Cinema.ink(0.76))
                            .lineSpacing(4)
                            .lineLimit(model.bioExpanded ? nil : 3)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 680, alignment: .leading)

                        if bio.count > 120 {
                            Button(model.bioExpanded ? "收起简介" : "展开全部") {
                                model.bioExpanded.toggle()
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Cinema.text.opacity(0.84))
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(22)
        .modifier(TonalPanel(radius: Cinema.radiusXL, color: Cinema.surface))
    }

    private var workSummaryText: String {
        var parts: [String] = ["媒体库共 \(model.items.count) 部作品"]
        if movieCount > 0 { parts.append("\(movieCount) 部电影") }
        if seriesCount > 0 { parts.append("\(seriesCount) 部剧集") }
        return parts.joined(separator: " · ")
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            filterPill(.all, count: model.items.count)
            filterPill(.movies, count: movieCount)
            filterPill(.series, count: seriesCount)
            Spacer()
        }
    }

    private func filterPill(_ filter: PersonWorksFilter, count: Int) -> some View {
        let active = model.filter == filter
        return Button {
            model.filter = filter
        } label: {
            Text("\(filter.title) (\(count))")
                .font(.system(size: 12, weight: active ? .semibold : .medium).monospacedDigit())
                .foregroundStyle(active ? Cinema.primaryText : Cinema.ink(0.75))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(active ? Cinema.primaryFill : Cinema.tonalFill, in: Capsule())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }

    private func load(forceRefresh: Bool = false) async {
        model.error = nil

        if store.demo {
            let allDemo = store.shelves.flatMap(\.items)
            var seen: Set<String> = []
            let matched = allDemo.filter { item in
                guard seen.insert(item.id).inserted else { return false }
                return item.people?.contains(where: { $0.id == person.id || $0.name == person.name }) == true
            }
            model.items = matched
            model.loading = false
            return
        }

        let cached = await store.cachedPerson(personID: person.id)
        guard !Task.isCancelled else { return }
        if let cached {
            model.items = cached.items
            model.bio = cached.bio
        }

        guard let client = store.client else {
            if cached == nil {
                model.error = "请先连接 Jellyfin 服务器以查看演职员作品。"
            }
            model.loading = false
            return
        }

        if !forceRefresh, let cached, MetadataCache.isFresh(cached.cachedAt, ttl: MetadataCache.personTTL) {
            model.loading = false
            return
        }

        model.loading = model.items.isEmpty
        defer { model.loading = false }

        do {
            async let worksTask = client.items(personID: person.id)
            async let detailTask = try? client.item(id: person.id)
            let (page, detail) = (try await worksTask, await detailTask)
            guard !Task.isCancelled else { return }
            model.items = page.items
            let overview = detail?.overview?.trimmingCharacters(in: .whitespacesAndNewlines)
            model.bio = (overview?.isEmpty == false) ? overview : nil
            await store.saveCachedPerson(bio: model.bio, items: model.items, personID: person.id)
        } catch {
            if !Task.isCancelled && cached == nil {
                model.error = error.localizedDescription
            }
        }
    }
}

@MainActor private final class PersonModel: ObservableObject {
    @Published var items: [JellyfinItem] = []
    @Published var bio: String?
    @Published var bioExpanded = false
    @Published var filter: PersonWorksFilter = .all
    @Published var loading = false
    @Published var error: String?
}

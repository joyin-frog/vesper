import AppKit
import SwiftUI
struct MiniPlayerProgress: View {
    let player: PlaybackSession

    var body: some View {
        GeometryReader { line in
            Capsule()
                .fill(Cinema.progressTrack)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(Cinema.progressPlayed)
                        .frame(width: line.size.width * min(max(player.progress, 0), 1))
                }
        }
    }
}

struct MiniPlayerSubtitle: View {
    let player: PlaybackSession

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .monospacedDigit()
            .foregroundStyle((player.syncPending || player.failure != nil) ? Cinema.amber : Cinema.secondary)
            .lineLimit(1)
    }

    var text: String {
        if player.failure != nil { return "播放失败 · 点击展开重试" }
        if let seconds = player.nextEpisodeCountdown { return "\(seconds) 秒后自动播放下一集" }
        if player.ended { return "播放结束" }
        if player.syncPending { return "观看进度待同步" }
        if player.duration > 0 {
            let remaining = max(Int((player.duration - player.position) / 60), 0)
            if remaining >= 60 {
                return "剩 \(remaining / 60) 小时 \(remaining % 60) 分"
            } else if remaining > 0 {
                return "剩 \(remaining) 分钟"
            }
        }
        return player.method ?? "本地文件"
    }
}

enum DiscoverFacet: Hashable {
    case genre(String)
    case year(Int)

    var title: String {
        switch self {
        case .genre(let name): "类型 · \(name)"
        case .year(let year): "\(year) 年"
        }
    }
}

enum BrowseRoute: Hashable {
    case home, search, favorites, collections, library(String, String), collection(String, String), discover(DiscoverFacet), detail(JellyfinItem), person(JellyfinItem.Person), yearReview, settings

    var title: String {
        switch self {
        case .home: "首页"
        case .search: "搜索"
        case .favorites: "收藏"
        case .collections: "合集"
        case .library(_, let title): title
        case .collection(_, let title): title
        case .discover(let facet): facet.title
        case .detail(let item): item.name
        case .person(let person): person.name
        case .yearReview: "年度观影回顾"
        case .settings: "设置"
        }
    }
}

@MainActor
final class BrowseNavigation: ObservableObject {
    @Published var route: BrowseRoute = .home
    @Published var sidebarVisible = true
    @Published var isFullScreen = false
    @Published var connecting = false
    @Published var searchOpen = false
    @Published var refreshID = UUID()
    @Published var toolbarFrosted = false
    @Published var catalogSelecting = false
    @Published var tonightPickerOpen = false
    @Published var playerControlsVisible = true

    let carousel = CarouselModel()
    var catalogs: [BrowseRoute: CatalogModel] = [:]

    func catalog(for route: BrowseRoute, store: VesperStore? = nil) -> CatalogModel {
        if let existing = catalogs[route] {
            if let store, !existing.preferencesHydrated {
                existing.applyPreference(store.catalogPreference(for: route))
            }
            return existing
        }
        let catalog = CatalogModel()
        if let store {
            catalog.applyPreference(store.catalogPreference(for: route))
        }
        catalogs[route] = catalog
        return catalog
    }

    var history: [BrowseRoute] = [.home]
    var index = 0
    var canGoBack: Bool { index > 0 }
    var canGoForward: Bool { index + 1 < history.count }

    func go(_ target: BrowseRoute) {
        guard target != route else { return }
        history = Array(history.prefix(index + 1)) + [target]
        index += 1
        route = target
    }

    func move(_ offset: Int) {
        let target = index + offset
        guard history.indices.contains(target) else { return }
        index = target
        route = history[index]
    }

    func reset() {
        history = [.home]
        index = 0
        route = .home
        catalogs.removeAll()
        toolbarFrosted = false
        catalogSelecting = false
        searchOpen = false
        tonightPickerOpen = false
    }
}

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
        if player.ended {
            if let next = player.next { return "下一集 · \(next.episodeLabel)" }
            return "播放结束"
        }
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
    }
}

enum LibraryIconResolver {
    private static let rules: [(keywords: [String], symbol: String)] = [
        (["动漫", "动画", "番剧", "二次元", "anime", "animation", "cartoon", "ova"], "paintpalette"),
        (["纪录", "记录", "纪实", "科教", "自然", "探索", "documentary", "docu", "nature", "science"], "video"),
        (["综艺", "脱口秀", "真人秀", "晚会", "舞台", "戏曲", "相声", "小品", "variety", "talk show", "standup", "comedy"], "theatermasks"),
        (["演唱会", "音乐", "mv", "concert", "music", "live"], "music.note"),
        (["体育", "赛事", "足球", "篮球", "运动", "sports", "sport", "f1", "nba"], "sportscourt"),
        (["少儿", "儿童", "亲子", "绘本", "宝宝", "kids", "children", "family"], "face.smiling"),
        (["课程", "教程", "学习", "讲座", "公开课", "教学", "course", "tutorial", "lecture", "education"], "graduationcap"),
        (["短片", "预告", "剪辑", "shorts", "trailers", "clips"], "play.square.stack"),
        (["家庭", "录像", "相册", "照片", "home video", "homevideo", "photos", "photo"], "photo.on.rectangle.angled"),
        (["合集", "系列", "boxset", "collection"], "square.stack.3d.up"),
        (["4k", "uhd", "hdr", "remux", "原盘", "蓝光", "bluray", "blu-ray"], "4k.tv"),
        (["电视", "剧集", "美剧", "日剧", "韩剧", "英剧", "国产剧", "华语剧", "港剧", "台剧", "连续剧", "短剧", "tv", "series", "drama", "shows"], "play.tv"),
        (["电影", "影片", "院线", "影院", "movie", "movies", "film", "films", "cinema"], "film"),
    ]

    static func symbol(for library: JellyfinItem) -> String {
        symbol(name: library.name, collectionType: library.collectionType)
    }

    static func symbol(name: String, collectionType: String?) -> String {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !normalized.isEmpty {
            let asciiTokens = extractASCIITokens(from: normalized)
            for rule in rules {
                if matches(normalized: normalized, asciiTokens: asciiTokens, keywords: rule.keywords) {
                    return rule.symbol
                }
            }
        }
        switch collectionType?.lowercased() {
        case "movies": return "film"
        case "tvshows": return "play.tv"
        case "boxsets": return "square.stack.3d.up"
        case "music", "musicvideos": return "music.note"
        case "homevideos": return "video"
        case "photos": return "photo"
        case "books": return "book"
        case "livetv": return "antenna.radiowaves.left.and.right"
        default: return "rectangle.stack"
        }
    }

    private static func extractASCIITokens(from text: String) -> Set<String> {
        var tokens: Set<String> = []
        var current = ""
        for scalar in text.unicodeScalars {
            if (scalar.value >= 48 && scalar.value <= 57) || (scalar.value >= 97 && scalar.value <= 122) {
                current.unicodeScalars.append(scalar)
            } else if !current.isEmpty {
                tokens.insert(current)
                current = ""
            }
        }
        if !current.isEmpty {
            tokens.insert(current)
        }
        return tokens
    }

    private static func matches(normalized: String, asciiTokens: Set<String>, keywords: [String]) -> Bool {
        for keyword in keywords {
            let isPureASCIIToken = keyword.unicodeScalars.allSatisfy {
                ($0.value >= 48 && $0.value <= 57) || ($0.value >= 97 && $0.value <= 122)
            }
            if isPureASCIIToken {
                if asciiTokens.contains(keyword) { return true }
            } else if normalized.contains(keyword) {
                return true
            }
        }
        return false
    }
}

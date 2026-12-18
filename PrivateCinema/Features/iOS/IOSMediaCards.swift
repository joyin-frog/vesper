#if os(iOS)
import SwiftUI
import UIKit

enum IOSDestination: Hashable {
    case detail(JellyfinItem)
    case person(JellyfinItem.Person)
    case library(id: String, name: String)
    case favorites
    case collections
    case collection(id: String, name: String)
    case discover(DiscoverFacet)
    case yearReview

    static func forItem(_ item: JellyfinItem) -> IOSDestination {
        if item.type == "BoxSet" {
            return .collection(id: item.id, name: item.name)
        }
        if item.type == "Person" {
            let person = JellyfinItem.Person(
                id: item.id,
                name: item.name,
                role: nil,
                type: nil,
                primaryImageTag: item.imageTags?["Primary"]
            )
            return .person(person)
        }
        return .detail(item)
    }

    var browseRoute: BrowseRoute? {
        switch self {
        case .library(let id, let name): .library(id, name)
        case .favorites: .favorites
        case .collections: .collections
        case .collection(let id, let name): .collection(id, name)
        case .discover(let facet): .discover(facet)
        default: nil
        }
    }
}

/// Manages a security-scoped file URL opened from Files / `.fileImporter` so access is always
/// balanced with `stopAccessingSecurityScopedResource()` when playback ends or changes.
@MainActor
final class IOSSecurityScopedAccess {
    nonisolated(unsafe) private var activeURL: URL?

    var currentURL: URL? { activeURL }

    func activate(_ url: URL) -> Bool {
        release()
        let started = url.startAccessingSecurityScopedResource()
        if started {
            activeURL = url
        }
        return started
    }

    func release() {
        if let url = activeURL {
            url.stopAccessingSecurityScopedResource()
            activeURL = nil
        }
    }

    deinit {
        if let url = activeURL {
            url.stopAccessingSecurityScopedResource()
        }
    }
}

enum IOSGridLayout {
    static func posterColumns(isRegular: Bool) -> [GridItem] {
        if isRegular {
            return [GridItem(.adaptive(minimum: 144, maximum: 184), spacing: 16)]
        }
        return [GridItem(.adaptive(minimum: 104, maximum: 140), spacing: 12)]
    }

    static func shelfPosterWidth(isRegular: Bool) -> CGFloat {
        isRegular ? 148 : 116
    }

    static func continueCardWidth(isRegular: Bool) -> CGFloat {
        isRegular ? 248 : 212
    }

    static func sidePadding(isRegular: Bool) -> CGFloat {
        isRegular ? 24 : 16
    }
}

enum IOSMediaFormatters {
    static func posterSubtitle(for item: JellyfinItem) -> String? {
        if item.type == "BoxSet" { return "合集" }
        if item.type == "Episode" {
            if let s = item.parentIndexNumber, let e = item.indexNumber {
                return "S\(s) E\(e)"
            }
            return item.episodeLabel
        }
        return item.productionYear.map(String.init)
    }

    static func shortEpisodeCode(_ episode: JellyfinItem) -> String? {
        if let season = episode.parentIndexNumber, let number = episode.indexNumber {
            return String(format: "S%d E%d", season, number)
        }
        if let number = episode.indexNumber {
            return String(format: "E%02d", number)
        }
        return nil
    }

    static func formattedDuration(seconds: Double) -> String {
        let totalMinutes = max(Int(seconds / 60), 1)
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours > 0 && minutes > 0 {
            return "\(hours) 小时 \(minutes) 分"
        }
        if hours > 0 {
            return "\(hours) 小时"
        }
        return "\(totalMinutes) 分钟"
    }

    static func stageDurationText(for item: JellyfinItem) -> String? {
        guard item.seconds > 0 else { return nil }
        if item.progress > 0 && item.progress < 0.99 {
            let remaining = max(item.seconds - item.position, 60)
            return "剩 \(formattedDuration(seconds: remaining))"
        }
        return formattedDuration(seconds: item.seconds)
    }

    static func continueSubtitle(for item: JellyfinItem) -> String? {
        if item.type == "Episode", let code = shortEpisodeCode(item) {
            return code
        }
        if item.seconds > 0 && item.progress > 0 && item.progress < 0.99 {
            let remaining = max(item.seconds - item.position, 60)
            return "剩 \(formattedDuration(seconds: remaining))"
        }
        return item.productionYear.map(String.init)
    }

    static func preferredSeasonID(seasons: [JellyfinItem], nextUp: JellyfinItem?) -> String? {
        if let seasonID = nextUp?.seasonId, seasons.contains(where: { $0.id == seasonID }) {
            return seasonID
        }
        if let parentIndex = nextUp?.parentIndexNumber,
           let matched = seasons.first(where: { $0.indexNumber == parentIndex }) {
            return matched.id
        }
        if let firstRegular = seasons.first(where: { ($0.indexNumber ?? 1) > 0 }) {
            return firstRegular.id
        }
        return seasons.first?.id
    }

    static func preferredEpisode(in episodes: [JellyfinItem], preferredID: String?) -> JellyfinItem? {
        if let preferredID, let matched = episodes.first(where: { $0.id == preferredID }) {
            return matched
        }
        if let firstUnwatched = episodes.first(where: { $0.userData?.played != true }) {
            return firstUnwatched
        }
        return episodes.first
    }

    static func streamTypeLabel(_ type: String?) -> String {
        switch type {
        case "Video": "视频"
        case "Audio": "音轨"
        case "Subtitle": "字幕"
        default: type ?? "流"
        }
    }

    static func specSummaryTags(for source: MediaSource) -> [String] {
        var tags: [String] = []
        if let video = source.mediaStreams?.first(where: { $0.type == "Video" }) {
            let w = video.width ?? 0
            let h = video.height ?? 0
            if w >= 3200 || h >= 1600 { tags.append("4K") }
            else if w >= 1800 || h >= 900 { tags.append("1080p") }
            else if h >= 600 { tags.append("720p") }

            if let range = video.videoRangeType?.trimmingCharacters(in: .whitespacesAndNewlines), !range.isEmpty {
                let upper = range.uppercased()
                if upper.contains("DOVI") || upper.contains("DOLBY") { tags.append("DV") }
                else if upper.contains("HDR10+") || upper.contains("HDR10PLUS") { tags.append("HDR10+") }
                else if upper.contains("HDR") { tags.append("HDR") }
                else if upper.contains("HLG") { tags.append("HLG") }
            }
        }
        let audioStreams = source.mediaStreams?.filter { $0.type == "Audio" } ?? []
        if let audio = audioStreams.first(where: { $0.isDefault == true }) ?? audioStreams.first {
            let combined = [audio.displayTitle, audio.title, audio.profile].compactMap { $0 }.joined(separator: " ")
            let codec = (audio.codec ?? "").lowercased()
            if combined.localizedCaseInsensitiveContains("atmos") { tags.append("Atmos") }
            else if codec == "truehd" { tags.append("TrueHD") }
            else if codec.contains("dts") { tags.append("DTS") }
            else if codec == "eac3" { tags.append("DD+") }
            else if codec == "ac3" { tags.append("DD") }
            else if codec == "flac" { tags.append("FLAC") }
        }
        if tags.isEmpty, let container = source.container, !container.isEmpty {
            tags.append(container.uppercased())
        }
        return tags.isEmpty ? ["规格"] : tags
    }

    static func deduplicatedPeople(_ people: [JellyfinItem.Person], limit: Int) -> [JellyfinItem.Person] {
        var seen: Set<String> = []
        var output: [JellyfinItem.Person] = []
        for person in people where seen.insert(person.id).inserted {
            output.append(person)
            if output.count >= limit { break }
        }
        return output
    }

    static func personSubtitle(_ person: JellyfinItem.Person) -> String? {
        if let role = person.role?.trimmingCharacters(in: .whitespacesAndNewlines), !role.isEmpty {
            return role
        }
        return localizedPersonRole(type: person.type)
    }

    static func localizedPersonRole(type: String?) -> String? {
        switch type {
        case "Director": "导演"
        case "Writer": "编剧"
        case "Producer": "制片"
        case "Actor": "演员"
        case "Composer": "配乐"
        case "GuestStar": "客串"
        default: type
        }
    }
}

struct IOSPosterCard: View {
    let item: JellyfinItem
    let client: JellyfinClient?
    var cacheServerAddress: URL? = nil
    let onSelect: () -> Void
    let onPlay: () -> Void
    let onMark: (Bool?, Bool?) -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var isWatched: Bool { item.userData?.played == true }
    private var isFavorite: Bool { item.userData?.isFavorite == true }
    private var subtitleText: String? { IOSMediaFormatters.posterSubtitle(for: item) }

    var body: some View {
        let shadowSpec = Cinema.cardShadow(isLight: colorScheme == .light, hovered: false)
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 6) {
                MediaArtwork(
                    item: item,
                    client: client,
                    cacheServerAddress: cacheServerAddress,
                    wide: false
                )
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .saturation(isWatched ? 0.85 : 1.0)
                .background(Cinema.surface)
                .clipShape(RoundedRectangle(cornerRadius: Cinema.cardRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Cinema.cardRadius, style: .continuous)
                        .strokeBorder(Cinema.cardBorder(0.10), lineWidth: Cinema.hairlineWidth)
                        .allowsHitTesting(false)
                }
                .overlay(alignment: .topTrailing) {
                    if isWatched {
                        ZStack {
                            Circle()
                                .fill(Cinema.hud)
                                .overlay {
                                    Circle()
                                        .strokeBorder(Cinema.cardBorder(0.18), lineWidth: Cinema.hairlineWidth)
                                }
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Color.white) // cinema-dark-surface
                        }
                        .frame(width: 20, height: 20)
                        .padding(7)
                        .allowsHitTesting(false)
                    } else if item.isSeries, let unplayed = item.userData?.unplayedItemCount, unplayed > 0 {
                        Text("\(unplayed)")
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Color.white) // cinema-dark-surface
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Cinema.hud, in: Capsule())
                            .padding(7)
                            .allowsHitTesting(false)
                    }
                }
                .overlay {
                    if item.progress > 0 && !isWatched {
                        CardEdgeProgressBar(progress: item.progress)
                    }
                }
                .shadow(
                    color: .black.opacity(shadowSpec.opacity),
                    radius: shadowSpec.radius,
                    y: shadowSpec.y
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Cinema.text)
                        .lineLimit(1)
                    Text(subtitleText ?? " ")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Cinema.muted)
                        .lineLimit(1)
                        .opacity(subtitleText == nil ? 0 : 1)
                }
                .padding(.horizontal, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(item.title)
        .contextMenu {
            if item.type == "BoxSet" {
                Button("打开合集", systemImage: "square.stack.3d.up", action: onSelect)
            } else {
                Button("立即播放", systemImage: "play.fill", action: onPlay)
                Button("查看详情", systemImage: "info.circle", action: onSelect)
                Divider()
                Button(isWatched ? "标为未看" : "标为已看", systemImage: isWatched ? "eye.slash" : "checkmark") {
                    onMark(nil, !isWatched)
                }
                Button(isFavorite ? "取消收藏" : "加入收藏", systemImage: isFavorite ? "heart.slash" : "heart") {
                    onMark(!isFavorite, nil)
                }
            }
        }
    }
}

struct IOSContinueWatchingCard: View {
    let item: JellyfinItem
    let client: JellyfinClient?
    var cacheServerAddress: URL? = nil
    let onSelect: () -> Void
    let onPlay: () -> Void
    let onMark: (Bool?, Bool?) -> Void
    let onHide: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var isWatched: Bool { item.userData?.played == true }
    private var isFavorite: Bool { item.userData?.isFavorite == true }

    var body: some View {
        let shadowSpec = Cinema.cardShadow(isLight: colorScheme == .light, hovered: false)
        VStack(alignment: .leading, spacing: 7) {
            Button(action: onPlay) {
                ZStack {
                    MediaArtwork(
                        item: item,
                        client: client,
                        cacheServerAddress: cacheServerAddress,
                        wide: true
                    )
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .background(Cinema.surface)
                    .clipShape(RoundedRectangle(cornerRadius: Cinema.cardRadius, style: .continuous))

                    if item.progress > 0 {
                        CardEdgeProgressBar(progress: item.progress)
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: Cinema.cardRadius, style: .continuous)
                        .strokeBorder(Cinema.cardBorder(0.12), lineWidth: Cinema.hairlineWidth)
                        .allowsHitTesting(false)
                }
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Cinema.darkCanvas)
                        .offset(x: 1)
                        .frame(width: 28, height: 28)
                        .background(Color.white.opacity(0.92), in: Circle()) // cinema-dark-surface
                        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                        .padding(10)
                        .allowsHitTesting(false)
                }
                .shadow(
                    color: .black.opacity(shadowSpec.opacity),
                    radius: shadowSpec.radius,
                    y: shadowSpec.y
                )
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityLabel("继续播放 \(item.title)")

            Button(action: onSelect) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Cinema.text)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let badge = IOSMediaFormatters.continueSubtitle(for: item) {
                        Text(badge)
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Cinema.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityLabel("查看 \(item.title) 详情")
        }
        .contextMenu {
            Button("继续播放", systemImage: "play.fill", action: onPlay)
            Button("查看详情", systemImage: "info.circle", action: onSelect)
            Divider()
            Button(isWatched ? "标为未看" : "标为已看", systemImage: isWatched ? "eye.slash" : "checkmark") {
                onMark(nil, !isWatched)
            }
            Button(isFavorite ? "取消收藏" : "加入收藏", systemImage: isFavorite ? "heart.slash" : "heart") {
                onMark(!isFavorite, nil)
            }
            Divider()
            Button("从「继续观看」隐藏", systemImage: "eye.slash", role: .destructive, action: onHide)
        }
    }
}

struct IOSEpisodeCard: View {
    let episode: JellyfinItem
    let client: JellyfinClient?
    var cacheServerAddress: URL? = nil
    let isNextUp: Bool
    let canPlay: Bool
    let onPlay: () -> Void
    let onRestart: () -> Void
    let onToggleWatched: () -> Void

    private var isWatched: Bool { episode.userData?.played == true }
    private var isInProgress: Bool { episode.progress > 0 && !isWatched }

    var body: some View {
        Button(action: onPlay) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    MediaArtwork(
                        item: episode,
                        client: client,
                        cacheServerAddress: cacheServerAddress,
                        wide: true
                    )
                    .frame(width: 128, height: 72)
                    .background(Cinema.raised)
                    .clipShape(RoundedRectangle(cornerRadius: Cinema.episodeStillRadius, style: .continuous))

                    if isWatched {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Color.white) // cinema-dark-surface
                            .frame(width: 20, height: 20)
                            .background(Cinema.hud, in: Circle())
                            .padding(5)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    }

                    if isInProgress {
                        CardEdgeProgressBar(
                            progress: episode.progress,
                            cornerRadius: Cinema.episodeStillRadius,
                            barHeight: 2,
                            scrimHeight: 16
                        )
                    }
                }
                .frame(width: 128, height: 72)
                .overlay {
                    RoundedRectangle(cornerRadius: Cinema.episodeStillRadius, style: .continuous)
                        .strokeBorder(Cinema.cardBorder(0.10), lineWidth: Cinema.hairlineWidth)
                        .allowsHitTesting(false)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if let code = IOSMediaFormatters.shortEpisodeCode(episode) {
                            Text(code)
                                .font(.system(size: 11, weight: .semibold, design: .monospaced).monospacedDigit())
                                .foregroundStyle(Cinema.muted)
                        }
                        if isNextUp && !isInProgress {
                            Text("下一集")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Cinema.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Cinema.tonalFill, in: Capsule())
                        }
                        Spacer(minLength: 4)
                        if episode.seconds > 0 {
                            Text("\(max(Int(episode.seconds / 60), 1)) 分")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(Cinema.muted)
                        }
                    }

                    Text(episode.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Cinema.text)
                        .lineLimit(1)

                    if let overview = episode.overview?.trimmingCharacters(in: .whitespacesAndNewlines), !overview.isEmpty {
                        Text(overview)
                            .font(.system(size: 12))
                            .foregroundStyle(Cinema.secondary)
                            .lineLimit(2)
                            .lineSpacing(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
            .modifier(TonalPanel(radius: Cinema.radiusMD, color: Cinema.surface))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .disabled(!canPlay)
        .opacity(canPlay ? 1 : 0.65)
        .accessibilityLabel("播放 \(episode.name)")
        .contextMenu {
            Button("立即播放", systemImage: "play.fill", action: onPlay)
            if episode.progress > 0 {
                Button("从头播放", systemImage: "arrow.counterclockwise", action: onRestart)
            }
            Divider()
            Button(isWatched ? "标为未看" : "标为已看", systemImage: isWatched ? "eye.slash" : "checkmark", action: onToggleWatched)
        }
    }
}

struct IOSPersonAvatar: View {
    let person: JellyfinItem.Person
    let client: JellyfinClient?
    var fallbackURL: URL? = nil
    var size: CGFloat = 64

    private var loadedState = State<(URL, PlatformImage)?>(wrappedValue: nil)

    private var imageURL: URL? {
        guard let client, let tag = person.primaryImageTag, !tag.isEmpty else { return nil }
        return client.imageURL(item: person.id, type: "Primary", tag: tag, width: size > 72 ? 320 : 200)
    }

    private var monogram: String {
        let trimmed = person.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "?" }
        return String(first).uppercased()
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(Cinema.raised)
            if let url = imageURL, let client {
                let resolved = (loadedState.wrappedValue?.0 == url ? loadedState.wrappedValue?.1 : nil)
                    ?? ArtworkCache.shared.cachedImage(for: url)
                Group {
                    if let image = resolved {
                        Image(platformImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        monogramView
                    }
                }
                .task(id: url) {
                    if let cached = ArtworkCache.shared.cachedImage(for: url) {
                        loadedState.wrappedValue = (url, cached)
                        return
                    }
                    guard let image = await ArtworkCache.shared.image(for: url, client: client),
                          !Task.isCancelled else { return }
                    loadedState.wrappedValue = (url, image)
                }
            } else if let fallbackURL {
                let resolved = (loadedState.wrappedValue?.0 == fallbackURL ? loadedState.wrappedValue?.1 : nil)
                    ?? ArtworkCache.shared.cachedImage(for: fallbackURL)
                Group {
                    if let image = resolved {
                        Image(platformImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        monogramView
                    }
                }
                .task(id: fallbackURL) {
                    if let cached = ArtworkCache.shared.cachedImage(for: fallbackURL) {
                        loadedState.wrappedValue = (fallbackURL, cached)
                        return
                    }
                    let image = client != nil
                        ? await ArtworkCache.shared.image(forExternalURL: fallbackURL)
                        : await ArtworkCache.shared.cachedImageFromDiskOrMemory(for: fallbackURL)
                    guard let image, !Task.isCancelled else { return }
                    loadedState.wrappedValue = (fallbackURL, image)
                }
            } else {
                monogramView
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay {
            Circle()
                .strokeBorder(Cinema.cardBorder(0.14), lineWidth: Cinema.hairlineWidth)
                .allowsHitTesting(false)
        }
        .accessibilityHidden(true)
    }

    private var monogramView: some View {
        Text(monogram)
            .font(.system(size: size > 72 ? 26 : 18, weight: .semibold))
            .foregroundStyle(Cinema.secondary)
    }
}

struct IOSPersonCard: View {
    let person: JellyfinItem.Person
    let subtitle: String?
    let client: JellyfinClient?
    var fallbackAvatarURL: URL? = nil
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            VStack(spacing: 7) {
                IOSPersonAvatar(
                    person: person,
                    client: client,
                    fallbackURL: fallbackAvatarURL,
                    size: 64
                )
                VStack(spacing: 2) {
                    Text(person.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Cinema.text)
                        .lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(Cinema.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(width: 82)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel("查看 \(person.name) 的作品")
    }
}
#endif

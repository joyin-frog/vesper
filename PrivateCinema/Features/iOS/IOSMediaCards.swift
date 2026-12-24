#if os(iOS)
import SwiftUI
import UIKit

// MARK: - Navigation & Security Scope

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

// MARK: - Tactile Haptics & Native iOS/iPadOS Layout Metrics

@MainActor
enum IOSHaptics {
    static func light() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func medium() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    static func selection() {
        UISelectionFeedbackGenerator().selectionChanged()
    }
}

enum IOSGridLayout {
    static func posterColumns(isRegular: Bool) -> [GridItem] {
        if isRegular {
            return [GridItem(.adaptive(minimum: 152, maximum: 196), spacing: 20)]
        }
        return Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)
    }

    static func shelfPosterWidth(isRegular: Bool) -> CGFloat {
        isRegular ? 156 : 152
    }

    static func wideShelfCardWidth(isRegular: Bool) -> CGFloat {
        isRegular ? 256 : 244
    }

    static func continueCardWidth(isRegular: Bool) -> CGFloat {
        isRegular ? 216 : 224
    }

    static func sidePadding(isRegular: Bool) -> CGFloat {
        isRegular ? 28 : 20
    }
}

// MARK: - Native HIG Button Styles (≥ 44pt Touch Targets)

struct IOSPrimaryCTAStyle: ButtonStyle {
    var overArtwork: Bool = false
    var fullWidth: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        let fg = overArtwork ? Cinema.darkCanvas : Cinema.primaryText
        let bg = overArtwork ? Color.white : Cinema.primaryFill
        configuration.label
            .font(.headline.weight(.semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 24)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(minHeight: 50)
            .background(bg.opacity(configuration.isPressed ? 0.84 : 0.98), in: Capsule())
            .shadow(color: .black.opacity(colorScheme == .light ? 0.14 : 0.28), radius: 14, y: 5)
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

struct IOSSecondaryCTAStyle: ButtonStyle {
    var overArtwork: Bool = false
    var fullWidth: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        let fg = overArtwork ? Color.white : Cinema.text
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 20)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(minHeight: 46)
            .background {
                if overArtwork {
                    Capsule()
                        .fill(.ultraThinMaterial)
                        .overlay(Capsule().fill(Color.white.opacity(configuration.isPressed ? 0.24 : 0.14)))
                } else {
                    Capsule()
                        .fill(Cinema.ink(configuration.isPressed ? 0.14 : 0.08))
                }
            }
            .overlay {
                Capsule()
                    .strokeBorder(overArtwork ? Color.white.opacity(0.22) : Cinema.cardBorder(0.12), lineWidth: Cinema.hairlineWidth)
                    .allowsHitTesting(false)
            }
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

struct IOSResumeCTAStyle: ButtonStyle {
    var progress: Double
    var fullWidth: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let fill = CinemaResumeButtonStyle.normalizedFillFraction(for: progress)
        let pressed = configuration.isPressed
        let baseContent = configuration.label
            .font(.headline.weight(.semibold))
            .padding(.horizontal, 22)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(minWidth: fullWidth ? nil : 200, minHeight: 50)

        ZStack {
            baseContent
                .foregroundStyle(Color.white.opacity(pressed ? 0.85 : 0.96))
                .background {
                    Capsule()
                        .fill(Color.black.opacity(0.45))
                        .overlay(Capsule().fill(.ultraThinMaterial))
                        .overlay(Capsule().fill(Color.white.opacity(pressed ? 0.18 : 0.12)))
                }

            if fill > 0 {
                baseContent
                    .foregroundStyle(Cinema.darkCanvas)
                    .background(Capsule().fill(Color.white.opacity(pressed ? 0.84 : 0.98)))
                    .mask(alignment: .leading) {
                        GeometryReader { geo in
                            Rectangle().frame(width: max(geo.size.width * fill, 0))
                        }
                    }
                    .allowsHitTesting(false)
            }
        }
        .clipShape(Capsule())
        .overlay {
            Capsule()
                .strokeBorder(Color.white.opacity(0.26), lineWidth: Cinema.hairlineWidth)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.32), radius: 14, y: 5)
        .scaleEffect(pressed ? 0.97 : 1.0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: pressed)
    }
}

struct IOSGlassCircleButtonStyle: ButtonStyle {
    var size: CGFloat = 46
    var overArtwork: Bool = true
    var active: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        let fg: Color = {
            if active { return overArtwork ? Cinema.darkCanvas : Cinema.primaryText }
            return overArtwork ? Color.white : Cinema.text
        }()

        configuration.label
            .font(.system(size: round(size * 0.37), weight: .semibold))
            .foregroundStyle(fg)
            .frame(width: size, height: size)
            .background {
                if active {
                    Circle().fill(overArtwork ? Color.white.opacity(0.96) : Cinema.primaryFill)
                } else if overArtwork {
                    Circle()
                        .fill(.ultraThinMaterial)
                        .overlay(Circle().fill(Color.black.opacity(0.28)))
                        .overlay(Circle().fill(Color.white.opacity(configuration.isPressed ? 0.22 : 0.10)))
                } else {
                    Circle().fill(Cinema.ink(configuration.isPressed ? 0.16 : 0.08))
                }
            }
            .overlay {
                if !active {
                    Circle()
                        .strokeBorder(overArtwork ? Color.white.opacity(0.22) : Cinema.cardBorder(0.12), lineWidth: Cinema.hairlineWidth)
                        .allowsHitTesting(false)
                }
            }
            .scaleEffect(configuration.isPressed ? 0.93 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

struct IOSPressScaleStyle: ButtonStyle {
    var scale: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

// MARK: - Media Formatters

enum IOSMediaFormatters {
    static func posterSubtitle(for item: JellyfinItem) -> String? {
        if item.type == "BoxSet" { return "合集" }
        if item.type == "Episode" {
            if let s = item.parentIndexNumber, let e = item.indexNumber {
                return "S\(s) E\(e)"
            }
            return item.episodeLabel
        }
        var parts: [String] = []
        if let year = item.productionYear { parts.append(String(year)) }
        if let rating = item.communityRating, rating > 0 {
            parts.append("★ \(rating.formatted(.number.precision(.fractionLength(1))))")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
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
        if hours > 0 && minutes > 0 { return "\(hours) 小时 \(minutes) 分" }
        if hours > 0 { return "\(hours) 小时" }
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
        var parts: [String] = []
        if item.type == "Episode", let code = shortEpisodeCode(item) {
            parts.append(code)
        }
        if item.seconds > 0 && item.progress > 0 && item.progress < 0.99 {
            let remaining = max(item.seconds - item.position, 60)
            parts.append("剩 \(formattedDuration(seconds: remaining))")
        } else if parts.isEmpty, let year = item.productionYear {
            parts.append(String(year))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

// MARK: - Editorial Poster Card

struct IOSPosterCard: View {
    let item: JellyfinItem
    let client: JellyfinClient?
    var cacheServerAddress: URL? = nil
    var showSubtitle: Bool = true
    let onSelect: () -> Void
    let onPlay: () -> Void
    let onMark: (Bool?, Bool?) -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var isWatched: Bool { item.userData?.played == true }
    private var isFavorite: Bool { item.userData?.isFavorite == true }
    private var subtitleText: String? { IOSMediaFormatters.posterSubtitle(for: item) }

    var body: some View {
        let shadowSpec = Cinema.cardShadow(isLight: colorScheme == .light, hovered: false)
        Button {
            IOSHaptics.light()
            onSelect()
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                MediaArtwork(
                    item: item,
                    client: client,
                    cacheServerAddress: cacheServerAddress,
                    wide: false
                )
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .saturation(isWatched ? 0.88 : 1.0)
                .background(Cinema.surface)
                .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous)
                        .strokeBorder(Cinema.cardBorder(0.10), lineWidth: Cinema.hairlineWidth)
                        .allowsHitTesting(false)
                }
                .overlay(alignment: .topTrailing) {
                    if isWatched {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.white)
                            .frame(width: 22, height: 22)
                            .background(.ultraThinMaterial, in: Circle())
                            .background(Cinema.hud, in: Circle())
                            .padding(7)
                            .allowsHitTesting(false)
                    } else if item.isSeries, let unplayed = item.userData?.unplayedItemCount, unplayed > 0 {
                        Text("\(unplayed)")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.ultraThinMaterial, in: Capsule())
                            .background(Cinema.hud, in: Capsule())
                            .padding(7)
                            .allowsHitTesting(false)
                    }
                }
                .overlay {
                    if item.progress > 0 && !isWatched {
                        CardEdgeProgressBar(progress: item.progress, cornerRadius: Cinema.radiusMD, barHeight: 2.5)
                    }
                }
                .shadow(
                    color: .black.opacity(shadowSpec.opacity),
                    radius: shadowSpec.radius,
                    y: shadowSpec.y
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Cinema.text)
                        .lineLimit(1)
                    if showSubtitle {
                        if let subtitleText {
                            Text(subtitleText)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(Cinema.secondary)
                                .lineLimit(1)
                        } else {
                            Text(" ")
                                .font(.caption)
                                .opacity(0)
                        }
                    }
                }
                .padding(.horizontal, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(IOSPressScaleStyle())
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

struct IOSWideShelfCard: View {
    let item: JellyfinItem
    let client: JellyfinClient?
    var cacheServerAddress: URL? = nil
    let onSelect: () -> Void
    let onPlay: () -> Void
    let onMark: (Bool?, Bool?) -> Void

    @Environment(\.colorScheme) private var colorScheme
    private var isWatched: Bool { item.userData?.played == true }
    private var isFavorite: Bool { item.userData?.isFavorite == true }

    var body: some View {
        let shadowSpec = Cinema.cardShadow(isLight: colorScheme == .light, hovered: false)
        Button {
            IOSHaptics.light()
            onSelect()
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                MediaArtwork(
                    item: item,
                    client: client,
                    cacheServerAddress: cacheServerAddress,
                    wide: true
                )
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .background(Cinema.surface)
                .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous)
                        .strokeBorder(Cinema.cardBorder(0.12), lineWidth: Cinema.hairlineWidth)
                        .allowsHitTesting(false)
                }
                .overlay(alignment: .topTrailing) {
                    if item.isSeries, let unplayed = item.userData?.unplayedItemCount, unplayed > 0, !isWatched {
                        Text("\(unplayed)")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.ultraThinMaterial, in: Capsule())
                            .background(Cinema.hud, in: Capsule())
                            .padding(8)
                            .allowsHitTesting(false)
                    }
                }
                .overlay {
                    if item.progress > 0 && !isWatched {
                        CardEdgeProgressBar(progress: item.progress, cornerRadius: Cinema.radiusMD, barHeight: 2.5)
                    }
                }
                .shadow(
                    color: .black.opacity(shadowSpec.opacity),
                    radius: shadowSpec.radius,
                    y: shadowSpec.y
                )

                Text(item.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Cinema.text)
                    .lineLimit(1)
                    .padding(.horizontal, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(IOSPressScaleStyle())
        .accessibilityLabel(item.title)
        .contextMenu {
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

// MARK: - Apple TV+ Style Continue Watching Card

struct IOSContinueWatchingCard: View {
    let item: JellyfinItem
    let client: JellyfinClient?
    var cacheServerAddress: URL? = nil
    var floatingOnHero: Bool = false
    let onSelect: () -> Void
    let onPlay: () -> Void
    let onMark: (Bool?, Bool?) -> Void
    let onHide: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var isWatched: Bool { item.userData?.played == true }
    private var isFavorite: Bool { item.userData?.isFavorite == true }
    private var badgeText: String? { IOSMediaFormatters.continueSubtitle(for: item) }

    var body: some View {
        let shadowSpec = Cinema.cardShadow(isLight: colorScheme == .light, hovered: false)
        VStack(alignment: .leading, spacing: 9) {
            Button {
                IOSHaptics.medium()
                onPlay()
            } label: {
                ZStack(alignment: .bottomLeading) {
                    MediaArtwork(
                        item: item,
                        client: client,
                        cacheServerAddress: cacheServerAddress,
                        wide: true
                    )
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .background(Cinema.surface)

                    LinearGradient(
                        colors: [.clear, .clear, Color.black.opacity(0.68)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .allowsHitTesting(false)

                    HStack(alignment: .bottom, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            if let badgeText {
                                Text(badgeText)
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(Color.white.opacity(0.92))
                                    .shadow(color: .black.opacity(0.6), radius: 4, y: 1)
                                    .lineLimit(1)
                            }
                            if item.type == "Episode", let epName = item.name.nilIfEmpty, epName != item.title {
                                Text(epName)
                                    .font(.caption2)
                                    .foregroundStyle(Color.white.opacity(0.75))
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Cinema.darkCanvas)
                            .offset(x: 1)
                            .frame(width: 34, height: 34)
                            .background(Color.white.opacity(0.95), in: Circle())
                            .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                    .allowsHitTesting(false)

                    if item.progress > 0 {
                        CardEdgeProgressBar(progress: item.progress, cornerRadius: Cinema.radiusLG, barHeight: 3, scrimHeight: 16)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusLG, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Cinema.radiusLG, style: .continuous)
                        .strokeBorder(Cinema.cardBorder(0.14), lineWidth: Cinema.hairlineWidth)
                        .allowsHitTesting(false)
                }
                .shadow(
                    color: .black.opacity(shadowSpec.opacity),
                    radius: shadowSpec.radius + 2,
                    y: shadowSpec.y + 1
                )
            }
            .buttonStyle(IOSPressScaleStyle())
            .accessibilityLabel("继续播放 \(item.title)")

            Button {
                IOSHaptics.light()
                onSelect()
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(floatingOnHero ? Color.white.opacity(0.94) : Cinema.text)
                        .shadow(color: floatingOnHero ? .black.opacity(0.55) : .clear, radius: 5, y: 1)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if !floatingOnHero, let badgeText {
                        Text(badgeText)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Cinema.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 2)
                .frame(minHeight: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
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

// MARK: - Clean Borderless Episode Row (Apple TV / Infuse Style)

struct IOSEpisodeRow: View {
    let episode: JellyfinItem
    let client: JellyfinClient?
    var cacheServerAddress: URL? = nil
    let isNextUp: Bool
    let canPlay: Bool
    var isRegular: Bool = false
    let onPlay: () -> Void
    let onRestart: () -> Void
    let onToggleWatched: () -> Void

    private var isWatched: Bool { episode.userData?.played == true }
    private var isInProgress: Bool { episode.progress > 0 && !isWatched }
    private var stillWidth: CGFloat { isRegular ? 184 : 144 }
    private var stillHeight: CGFloat { isRegular ? 104 : 81 }

    var body: some View {
        Button {
            IOSHaptics.medium()
            onPlay()
        } label: {
            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    MediaArtwork(
                        item: episode,
                        client: client,
                        cacheServerAddress: cacheServerAddress,
                        wide: true
                    )
                    .frame(width: stillWidth, height: stillHeight)
                    .background(Cinema.raised)
                    .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))

                    if isWatched {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.white)
                            .frame(width: 22, height: 22)
                            .background(.ultraThinMaterial, in: Circle())
                            .background(Cinema.hud, in: Circle())
                            .padding(6)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    }

                    if isInProgress {
                        CardEdgeProgressBar(
                            progress: episode.progress,
                            cornerRadius: Cinema.radiusMD,
                            barHeight: 2.5,
                            scrimHeight: 16
                        )
                    }
                }
                .frame(width: stillWidth, height: stillHeight)
                .overlay {
                    RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous)
                        .strokeBorder(Cinema.cardBorder(0.10), lineWidth: Cinema.hairlineWidth)
                        .allowsHitTesting(false)
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        if let code = IOSMediaFormatters.shortEpisodeCode(episode) {
                            Text(code)
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(Cinema.secondary)
                        }
                        if isNextUp && !isInProgress {
                            Text("下一集")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Cinema.primaryText)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Cinema.primaryFill, in: Capsule())
                        }
                        Spacer(minLength: 4)
                        if episode.seconds > 0 {
                            Text("\(max(Int(episode.seconds / 60), 1)) 分")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(Cinema.muted)
                        }
                    }

                    Text(episode.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Cinema.text)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    if let overview = episode.overview?.trimmingCharacters(in: .whitespacesAndNewlines), !overview.isEmpty {
                        Text(overview)
                            .font(.footnote)
                            .foregroundStyle(Cinema.secondary)
                            .lineLimit(2)
                            .lineSpacing(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(IOSPressScaleStyle(scale: 0.985))
        .disabled(!canPlay)
        .opacity(canPlay ? 1 : 0.6)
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

// MARK: - Person Avatar & Card

struct IOSPersonAvatar: View {
    let person: JellyfinItem.Person
    let client: JellyfinClient?
    var fallbackURL: URL? = nil
    var size: CGFloat = 76

    @State private var loadedImage: (URL, PlatformImage)?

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
            Circle().fill(Cinema.raised)
            if let url = imageURL, let client {
                let resolved = (loadedImage?.0 == url ? loadedImage?.1 : nil)
                    ?? ArtworkCache.shared.cachedImage(for: url)
                Group {
                    if let image = resolved {
                        Image(platformImage: image).resizable().scaledToFill()
                    } else {
                        monogramView
                    }
                }
                .task(id: url) {
                    if let cached = ArtworkCache.shared.cachedImage(for: url) {
                        loadedImage = (url, cached)
                        return
                    }
                    guard let image = await ArtworkCache.shared.image(for: url, client: client),
                          !Task.isCancelled else { return }
                    loadedImage = (url, image)
                }
            } else if let fallbackURL {
                let resolved = (loadedImage?.0 == fallbackURL ? loadedImage?.1 : nil)
                    ?? ArtworkCache.shared.cachedImage(for: fallbackURL)
                Group {
                    if let image = resolved {
                        Image(platformImage: image).resizable().scaledToFill()
                    } else {
                        monogramView
                    }
                }
                .task(id: fallbackURL) {
                    if let cached = ArtworkCache.shared.cachedImage(for: fallbackURL) {
                        loadedImage = (fallbackURL, cached)
                        return
                    }
                    let image = client != nil
                        ? await ArtworkCache.shared.image(forExternalURL: fallbackURL)
                        : await ArtworkCache.shared.cachedImageFromDiskOrMemory(for: fallbackURL)
                    guard let image, !Task.isCancelled else { return }
                    loadedImage = (fallbackURL, image)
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
            .font(.system(size: round(size * 0.34), weight: .semibold))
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
        Button {
            IOSHaptics.light()
            onSelect()
        } label: {
            VStack(spacing: 8) {
                IOSPersonAvatar(
                    person: person,
                    client: client,
                    fallbackURL: fallbackAvatarURL,
                    size: 76
                )
                VStack(spacing: 2) {
                    Text(person.name)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Cinema.text)
                        .lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(Cinema.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(width: 90)
            .contentShape(Rectangle())
        }
        .buttonStyle(IOSPressScaleStyle())
        .accessibilityLabel("查看 \(person.name) 的作品")
    }
}

private extension String {
    var nilIfEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
#endif

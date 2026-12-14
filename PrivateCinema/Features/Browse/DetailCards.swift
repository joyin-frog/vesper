import AppKit
import SwiftUI

struct DetailMetadataLink: View {
    let label: String
    var emphasized: Bool = false
    let action: () -> Void
    @StateObject private var hover = HoverState()

    var body: some View {
        Button(action: action) {
            Text(label)
                .fontWeight(emphasized ? .medium : .regular)
                .foregroundStyle(
                    hover.active
                        ? Cinema.text
                        : (emphasized ? Cinema.text : Cinema.ink(0.76))
                )
                .underline(hover.active, color: Cinema.ink(0.50))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hover.active = $0 }
    }
}

// MARK: - Episode List Row (Click Row to Play Immediately, Disclosure Button for Full Synopsis/Specs)

struct EpisodeListRow: View {
    let episode: JellyfinItem
    let client: JellyfinClient?
    let isSelected: Bool
    let isExpanded: Bool
    let isNextUp: Bool
    let canPlay: Bool
    let episodeCode: String?
    let expandedSpecLine: String?
    let onPlay: () -> Void
    let onRestart: () -> Void
    let onToggleExpand: () -> Void
    let onToggleWatched: () -> Void

    @StateObject var hover = HoverState()
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var isWatched: Bool { episode.userData?.played == true }
    var isInProgress: Bool { episode.progress > 0 && !isWatched }
    var showNextUpBadge: Bool { isNextUp && !isInProgress }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Button(action: onPlay) {
                    HStack(spacing: 14) {
                        // 16:9 Episode Still with luminous hover play badge
                        ZStack {
                            MediaArtwork(item: episode, client: client, wide: true)
                                .frame(width: 128, height: 72)
                                .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusSM))

                            if hover.active && canPlay {
                                Color.black.opacity(0.38)
                                Image(systemName: "play.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Cinema.background)
                                    .offset(x: 1)
                                    .frame(width: 34, height: 34)
                                    .background(Color.white.opacity(0.95), in: Circle())
                                    .shadow(color: .black.opacity(0.45), radius: 8, y: 3)
                                    .transition(reduceMotion ? .identity : .opacity)
                            }

                            if isWatched && !hover.active {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.92))
                                    .frame(width: 20, height: 20)
                                    .background(.black.opacity(0.58), in: Circle())
                                    .overlay {
                                        Circle().strokeBorder(.white.opacity(0.14), lineWidth: Cinema.hairlineWidth)
                                    }
                                    .padding(6)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                                    .accessibilityLabel("已观看")
                            }

                            if isInProgress {
                                VStack {
                                    Spacer()
                                    ZStack(alignment: .bottom) {
                                        LinearGradient(
                                            colors: [.clear, .black.opacity(0.85)],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                        .frame(height: 20)
                                        GeometryReader { geo in
                                            Capsule()
                                                .fill(.white.opacity(0.25))
                                                .overlay(alignment: .leading) {
                                                    Capsule()
                                                        .fill(.white.opacity(0.95))
                                                        .frame(width: geo.size.width * episode.progress)
                                                }
                                        }
                                        .frame(height: 2.5)
                                        .padding(.horizontal, 6)
                                        .padding(.bottom, 6)
                                    }
                                }
                            }
                        }
                        .frame(width: 128, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusSM))
                        .overlay {
                            RoundedRectangle(cornerRadius: Cinema.radiusSM)
                                .strokeBorder(
                                    LinearGradient(colors: [.white.opacity(hover.active ? 0.18 : 0.10), .clear], startPoint: .top, endPoint: .bottom),
                                    lineWidth: Cinema.hairlineWidth
                                )
                        }

                        // Episode Metadata
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 7) {
                                if let code = episodeCode {
                                    Text(code)
                                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                                        .foregroundStyle(Cinema.muted)
                                        .fixedSize()
                                }
                                Text(episode.name)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(Cinema.text)
                                    .lineLimit(1)
                                if isInProgress {
                                    Text("正在观看 · \(Int(episode.progress * 100))%")
                                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                                        .foregroundStyle(Cinema.text)
                                        .lineLimit(1)
                                        .fixedSize()
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Cinema.ink(0.12), in: Capsule())
                                } else if showNextUpBadge {
                                    Text("下一集")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(Cinema.secondary)
                                        .lineLimit(1)
                                        .fixedSize()
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Cinema.tonalFill, in: Capsule())
                                }
                            }

                            if let overview = episode.overview, !overview.isEmpty {
                                Text(overview)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Cinema.secondary)
                                    .lineLimit(isExpanded ? nil : 2)
                                    .lineSpacing(2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .disabled(!canPlay)
                .accessibilityLabel("播放 \(episode.name)")

                // Duration + Secondary Disclosure Button for Synopsis / Specs
                HStack(spacing: 10) {
                    if episode.seconds > 0 {
                        Text("\(max(Int(episode.seconds / 60), 1)) 分钟")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Cinema.muted)
                    }
                    Button(action: onToggleExpand) {
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Cinema.ink(isExpanded ? 0.86 : 0.48))
                            .frame(width: 28, height: 28)
                            .background(Cinema.ink(isExpanded ? 0.12 : 0.05), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .help(isExpanded ? "收起简介与规格" : "展开完整简介与规格")
                    .accessibilityLabel(isExpanded ? "收起简介与规格" : "展开完整简介与规格")
                }
            }
            .padding(10)

            if isExpanded, let specLine = expandedSpecLine, !specLine.isEmpty {
                Divider()
                    .overlay(Cinema.cardBorder(0.07))
                    .padding(.horizontal, 12)
                HStack(spacing: 12) {
                    Text(specLine)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Cinema.secondary)
                        .lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }
        }
        .modifier(TonalPanel(radius: Cinema.radiusLG, color: (isSelected || hover.active) ? Cinema.raised : Cinema.surface))
        .overlay {
            if isSelected || hover.active {
                RoundedRectangle(cornerRadius: Cinema.radiusLG)
                    .strokeBorder(Cinema.cardBorder(isSelected ? 0.18 : 0.12), lineWidth: Cinema.borderWidth)
                    .allowsHitTesting(false)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hover.active)
        .onHover { hover.active = $0 }
        .contextMenu {
            Button("立即播放", action: onPlay)
            if episode.progress > 0 {
                Button("从头播放", action: onRestart)
            }
            Button(isExpanded ? "收起简介与规格" : "展开简介与规格", action: onToggleExpand)
            Divider()
            Button(isWatched ? "标为未看" : "标为已看", action: onToggleWatched)
        }
    }
}

// MARK: - Cast Portrait View

struct PersonChipCard: View {
    let person: JellyfinItem.Person
    let subtitle: String?
    let client: JellyfinClient?
    let onSelect: (() -> Void)?

    @StateObject var hover = HoverState()
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        Button {
            onSelect?()
        } label: {
            VStack(spacing: 8) {
                PersonAvatar(person: person, client: client, size: 64, highlighted: hover.active && onSelect != nil)
                VStack(spacing: 2) {
                    Text(person.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(hover.active ? Cinema.text : Cinema.ink(0.88))
                        .lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(Cinema.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(width: 88)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .disabled(onSelect == nil)
        .offset(y: reduceMotion || !hover.active || onSelect == nil ? 0 : -2)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hover.active)
        .onHover { hover.active = $0 }
        .help(onSelect != nil ? "查看 \(person.name) 的全部作品" : person.name)
        .accessibilityLabel(onSelect != nil ? "查看 \(person.name) 的作品" : person.name)
    }
}

struct PersonAvatar: View {
    let person: JellyfinItem.Person
    let client: JellyfinClient?
    var size: CGFloat = 64
    var highlighted = false

    var loaded = State<(URL, NSImage)?>(wrappedValue: nil)

    var imageURL: URL? {
        guard let client, let tag = person.primaryImageTag, !tag.isEmpty else { return nil }
        return client.imageURL(item: person.id, type: "Primary", tag: tag, width: size > 72 ? 320 : 200)
    }

    var monogram: String {
        let trimmed = person.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "?" }
        return String(first).uppercased()
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(.white.opacity(0.08))
            if let url = imageURL, let client {
                let resolved = (loaded.wrappedValue?.0 == url ? loaded.wrappedValue?.1 : nil)
                    ?? ArtworkCache.shared.cachedImage(for: url)
                Group {
                    if let image = resolved {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        monogramView
                    }
                }
                .task(id: url) {
                    if let cached = ArtworkCache.shared.cachedImage(for: url) {
                        loaded.wrappedValue = (url, cached)
                        return
                    }
                    guard let image = await ArtworkCache.shared.image(for: url, client: client),
                          !Task.isCancelled else { return }
                    loaded.wrappedValue = (url, image)
                }
            } else {
                monogramView
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay {
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(highlighted ? 0.34 : 0.14), .white.opacity(highlighted ? 0.12 : 0.03)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: highlighted ? Cinema.borderWidth : Cinema.hairlineWidth
                )
        }
        .accessibilityHidden(true)
    }

    var monogramView: some View {
        Text(monogram)
            .font(.system(size: size > 72 ? 28 : 18, weight: .semibold))
            .foregroundStyle(Cinema.ink(0.78))
    }
}

// MARK: - Similar Recommendation Card

struct SimilarPosterCard: View {
    let item: JellyfinItem
    let client: JellyfinClient?
    let onSelect: () -> Void
    let onPlay: () -> Void
    @StateObject var hover = HoverState()
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button(action: onSelect) {
                MediaArtwork(item: item, client: client)
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: Cinema.cardRadius))
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityLabel(item.title)
            .overlay(alignment: .topTrailing) {
                if item.userData?.played == true && !hover.active {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.90))
                        .frame(width: 20, height: 20)
                        .background(.black.opacity(0.55), in: Circle())
                        .overlay {
                            Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.75)
                        }
                        .padding(8)
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                if hover.active {
                    ZStack {
                        LinearGradient(
                            colors: [.black.opacity(0.70), .black.opacity(0.12), .clear],
                            startPoint: .bottom,
                            endPoint: .top
                        )
                        .clipShape(RoundedRectangle(cornerRadius: Cinema.cardRadius))
                        .allowsHitTesting(false)

                        Button(action: onPlay) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Cinema.darkCanvas)
                                .offset(x: 1)
                                .frame(width: 38, height: 38)
                                .background(.white.opacity(0.95), in: Circle())
                                .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .help("播放 \(item.title)")
                        .accessibilityLabel("播放 \(item.title)")
                    }
                    .transition(reduceMotion ? .identity : .opacity)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: Cinema.cardRadius)
                    .strokeBorder(
                        LinearGradient(colors: [Cinema.cardBorder(hover.active ? 0.16 : 0.08), .clear], startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.75
                    )
                    .allowsHitTesting(false)
            }
            .shadow(
                color: .black.opacity(Cinema.cardShadow(isLight: colorScheme == .light, hovered: hover.active).opacity),
                radius: Cinema.cardShadow(isLight: colorScheme == .light, hovered: hover.active).radius,
                y: Cinema.cardShadow(isLight: colorScheme == .light, hovered: hover.active).y
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Cinema.text.opacity(0.92))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Cinema.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 2)
        }
        .frame(width: 146)
        .offset(y: reduceMotion || !hover.active ? 0 : -4)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hover.active)
        .onHover { hover.active = $0 }
        .contextMenu {
            Button("查看详情", action: onSelect)
            Button("立即播放", action: onPlay)
        }
    }

    var subtitle: String {
        let kind = item.isSeries ? "剧集" : "电影"
        if let year = item.productionYear { return "\(year) · \(kind)" }
        return kind
    }
}

@MainActor final class DetailModel: ObservableObject {
    @Published var item: JellyfinItem?
    @Published var seasons: [JellyfinItem] = []
    @Published var episodes: [JellyfinItem] = []
    @Published var selectedEpisode: JellyfinItem?
    @Published var nextUpEpisode: JellyfinItem?
    @Published var expandedEpisodeID: String?
    @Published var seasonID = ""
    @Published var sources: [MediaSource] = []
    @Published var sourceID = ""
    @Published var similar: [JellyfinItem] = []
    @Published var loadingEpisodes = false
    @Published var showingSpecs = false
    @Published var error: String?
    var preferredEpisodeID: String?
}

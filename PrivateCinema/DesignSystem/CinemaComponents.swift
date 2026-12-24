import Foundation
import SwiftUI
struct CinemaButtonStyle: ButtonStyle {
    var primary = false
    var iconOnly = false
    var overArtwork = false
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        let isLight = colorScheme == .light
        let fg: Color = {
            if primary {
                return overArtwork ? Cinema.darkCanvas : Cinema.primaryText
            }
            return overArtwork ? Color.white : Cinema.text
        }()
        let bg: Color = {
            if primary {
                return (overArtwork ? Color.white : Cinema.primaryFill)
                    .opacity(configuration.isPressed ? 0.80 : 0.98)
            }
            if overArtwork {
                return Color.white.opacity(configuration.isPressed ? 0.26 : 0.16)
            }
            return Cinema.ink(configuration.isPressed ? 0.15 : 0.08)
        }()

        configuration.label
            .font(.system(size: 13, weight: primary ? .semibold : .medium))
            .foregroundStyle(fg)
            .padding(.horizontal, iconOnly ? 0 : 16)
            .frame(minWidth: iconOnly ? 34 : nil, minHeight: 34)
            .background {
                if !primary && overArtwork {
                    Capsule().fill(Color.black.opacity(0.32))
                } else if !primary && isLight {
                    Capsule().fill(.ultraThinMaterial)
                }
            }
            .background(bg, in: Capsule())
            .overlay {
                if !primary {
                    Capsule()
                        .strokeBorder(
                            LinearGradient(
                                colors: [overArtwork ? Color.white.opacity(0.24) : Cinema.cardBorder(isLight ? 0.14 : 0.11), .clear],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.75
                        )
                        .allowsHitTesting(false)
                }
            }
            .shadow(color: primary ? .black.opacity(isLight ? 0.14 : 0.24) : .clear, radius: isLight ? 8 : 10, y: isLight ? 3 : 4)
            .focusEffectDisabled()
    }
}

/// Progress-filled "liquid tank" capsule CTA for DetailPage's Continue Watching action.
/// Renders watched progress as a luminous white fill with inverted dark ink over a smoked
/// frosted-glass unwatched capsule with crisp white ink, preserving WCAG AAA legibility
/// even when the progress boundary bisects a glyph.
struct CinemaResumeButtonStyle: ButtonStyle {
    var progress: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func normalizedFillFraction(for progress: Double) -> Double {
        guard progress.isFinite, progress > 0 else { return 0 }
        return min(max(progress, 0.04), 0.98)
    }

    func makeBody(configuration: Configuration) -> some View {
        let fill = Self.normalizedFillFraction(for: progress)
        let pressed = configuration.isPressed
        let content = configuration.label
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 18)
            .frame(minWidth: 168, minHeight: 34)

        ZStack {
            // Unwatched layer: smoked dark frosted glass + crisp white ink
            content
                .foregroundStyle(Color.white.opacity(pressed ? 0.84 : 0.96))
                .background {
                    Capsule()
                        .fill(Color.black.opacity(0.46))
                        .overlay(Capsule().fill(.ultraThinMaterial))
                        .overlay(Capsule().fill(Color.white.opacity(pressed ? 0.16 : 0.10)))
                }

            // Watched layer: luminous white liquid fill + inverted obsidian ink
            if fill > 0 {
                content
                    .foregroundStyle(Cinema.darkCanvas)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(pressed ? 0.82 : 0.98))
                    )
                    .mask(alignment: .leading) {
                        GeometryReader { geo in
                            Rectangle()
                                .frame(width: max(geo.size.width * fill, 0))
                        }
                    }
                    .allowsHitTesting(false)
            }
        }
        .clipShape(Capsule())
        .overlay {
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.28), Color.white.opacity(0.10)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: Cinema.borderWidth
                )
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: fill)
        .focusEffectDisabled()
    }
}

struct TonalPanel: ViewModifier {
    var radius: CGFloat
    var color: Color

    func body(content: Content) -> some View {
        content
            .background(color, in: RoundedRectangle(cornerRadius: radius))
            .overlay(alignment: .top) {
                RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Cinema.specularHighlight, .clear, .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
            }
    }
}

struct MediaArtwork: View {
    let item: JellyfinItem
    var client: JellyfinClient?
    var cacheServerAddress: URL? = nil
    var wide = false
    var contentAlignment: Alignment = .center
    var onImageLoaded: ((PlatformImage) -> Void)? = nil

    @ObservedObject private var enrichment = EnrichmentCoordinator.shared

    private struct Artwork {
        let url: URL
        let image: PlatformImage
    }

    private var artwork = State<Artwork?>(wrappedValue: nil)

    var body: some View {
        GeometryReader { geometry in
            if let client, let reference = imageReference {
                let url = client.imageURL(item: item.id, type: reference.type, tag: reference.tag, width: wide ? 1400 : 360)
                let resolved = (artwork.wrappedValue?.url == url ? artwork.wrappedValue?.image : nil) ?? ArtworkCache.shared.cachedImage(for: url)
                Group {
                    if let image = resolved {
                        Image(platformImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height, alignment: contentAlignment)
                            .clipped()
                    } else {
                        placeholder
                    }
                }
                .task(id: url) {
                    if let cached = ArtworkCache.shared.cachedImage(for: url) {
                        artwork.wrappedValue = Artwork(url: url, image: cached)
                        onImageLoaded?(cached)
                        return
                    }
                    guard let image = await ArtworkCache.shared.image(for: url, client: client),
                          !Task.isCancelled else { return }
                    artwork.wrappedValue = Artwork(url: url, image: image)
                    onImageLoaded?(image)
                }
            } else if let cacheServerAddress, let reference = imageReference {
                let url = JellyfinClient(address: cacheServerAddress, deviceID: "")
                    .imageURL(item: item.id, type: reference.type, tag: reference.tag, width: wide ? 1400 : 360)
                let resolved = (artwork.wrappedValue?.url == url ? artwork.wrappedValue?.image : nil) ?? ArtworkCache.shared.cachedImage(for: url)
                Group {
                    if let image = resolved {
                        Image(platformImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height, alignment: contentAlignment)
                            .clipped()
                    } else {
                        placeholder
                    }
                }
                .task(id: url) {
                    guard let image = await ArtworkCache.shared.cachedImageFromDiskOrMemory(for: url),
                          !Task.isCancelled else { return }
                    artwork.wrappedValue = Artwork(url: url, image: image)
                    onImageLoaded?(image)
                }
            } else if let tmdbURL = enrichment.fallbackArtworkURL(for: item, wide: wide) {
                let resolved = (artwork.wrappedValue?.url == tmdbURL ? artwork.wrappedValue?.image : nil)
                    ?? ArtworkCache.shared.cachedImage(for: tmdbURL)
                Group {
                    if let image = resolved {
                        Image(platformImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height, alignment: contentAlignment)
                            .clipped()
                    } else {
                        placeholder
                    }
                }
                .task(id: tmdbURL) {
                    if let cached = ArtworkCache.shared.cachedImage(for: tmdbURL) {
                        artwork.wrappedValue = Artwork(url: tmdbURL, image: cached)
                        onImageLoaded?(cached)
                        return
                    }
                    let image: PlatformImage?
                    if client != nil {
                        image = await ArtworkCache.shared.image(forExternalURL: tmdbURL)
                    } else {
                        image = await ArtworkCache.shared.cachedImageFromDiskOrMemory(for: tmdbURL)
                    }
                    guard let image, !Task.isCancelled else { return }
                    artwork.wrappedValue = Artwork(url: tmdbURL, image: image)
                    onImageLoaded?(image)
                }
            } else if item.id.hasPrefix("demo-") {
                let assetName = "art-\(item.id)\(wide ? "-wide" : "")"
                Image(assetName)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: contentAlignment)
                    .clipped()
                    .task(id: assetName) {
                        if let onImageLoaded, let image = PlatformImage.vesperNamed(assetName) {
                            onImageLoaded(image)
                        }
                    }
            } else {
                placeholder
                    .task(id: item.id) {
                        if client != nil {
                            enrichment.enrichOnDemandIfNeeded(item)
                        }
                    }
            }
        }
        .accessibilityHidden(true)
    }

    private var imageReference: (type: String, tag: String)? {
        if wide, let backdrop = item.backdropImageTags?.first { return ("Backdrop", backdrop) }
        if let primary = item.imageTags?["Primary"] { return ("Primary", primary) }
        return nil
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(colors: [Cinema.raised, Cinema.surface], startPoint: .topTrailing, endPoint: .bottomLeading)
            Image(systemName: item.isSeries ? "tv" : "film")
                .font(.system(size: wide ? 43 : 28, weight: .light))
                .foregroundStyle(Cinema.muted)
        }
    }
}

/// Edge-to-edge luminous bottom hairline progress bar for Continue Watching & Poster cards.
/// Sits above hover scrims so pure white playback progress never dims into muddy grey on hover.
struct CardEdgeProgressBar: View {
    let progress: Double
    var cornerRadius: CGFloat = Cinema.cardRadius
    var barHeight: CGFloat = 2
    var scrimHeight: CGFloat = 24

    var body: some View {
        let clamped = progress.isFinite ? min(max(progress, 0), 1) : 0
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            ZStack(alignment: .bottomLeading) {
                LinearGradient(
                    colors: [.clear, Color.black.opacity(0.18), Color.black.opacity(0.62)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: scrimHeight)

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Rectangle()
                            .fill(Color.white.opacity(0.14))
                        Rectangle()
                            .fill(Color.white)
                            .frame(width: max(geo.size.width * clamped, clamped > 0 ? barHeight : 0))
                            .shadow(color: Color.white.opacity(0.55), radius: 4, y: 0)
                    }
                }
                .frame(height: barHeight)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .allowsHitTesting(false)
    }
}

struct MediaLogo: View {
    let item: JellyfinItem
    var client: JellyfinClient?
    var showTitleFallback: Bool = false
    var alignment: Alignment = .leading
    var maxWidth: CGFloat = 360
    var maxHeight: CGFloat = 72
    var titleSize: CGFloat = 34
    @ObservedObject private var enrichment = EnrichmentCoordinator.shared

    @State private var loaded: (URL, PlatformImage)?

    private var textAlignment: TextAlignment {
        switch alignment {
        case .center, .top, .bottom: .center
        case .trailing, .topTrailing, .bottomTrailing: .trailing
        default: .leading
        }
    }

    private var jellyfinLogoURL: URL? {
        guard let client else { return nil }
        if let tag = item.imageTags?["Logo"] {
            return client.imageURL(item: item.id, type: "Logo", tag: tag, width: 640)
        }
        if let parentID = item.parentLogoItemId, let tag = item.parentLogoImageTag {
            return client.imageURL(item: parentID, type: "Logo", tag: tag, width: 640)
        }
        return nil
    }

    var body: some View {
        if let url = jellyfinLogoURL, let client {
            logoImage(url: url) {
                await ArtworkCache.shared.image(for: url, client: client)
            }
        } else if let externalURL = enrichment.fallbackLogoURL(for: item) {
            logoImage(url: externalURL) {
                if client != nil {
                    await ArtworkCache.shared.image(forExternalURL: externalURL)
                } else {
                    await ArtworkCache.shared.cachedImageFromDiskOrMemory(for: externalURL)
                }
            }
        } else if showTitleFallback {
            titleFallback
        }
    }

    private func logoImage(url: URL, loader: @escaping () async -> PlatformImage?) -> some View {
        let resolved = (loaded?.0 == url ? loaded?.1 : nil) ?? ArtworkCache.shared.cachedImage(for: url)
        return Group {
            if let image = resolved {
                Image(platformImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: maxWidth, maxHeight: maxHeight, alignment: alignment)
            } else if showTitleFallback {
                titleFallback
            }
        }
        .task(id: url) {
            if let cached = ArtworkCache.shared.cachedImage(for: url) {
                loaded = (url, cached)
                return
            }
            guard let image = await loader(), !Task.isCancelled else { return }
            loaded = (url, image)
        }
    }

    private var titleFallback: some View {
        Text(item.title)
            .font(.system(size: titleSize, weight: .bold))
            .foregroundStyle(Color.white)
            .shadow(color: .black.opacity(0.55), radius: 12, y: 2)
            .multilineTextAlignment(textAlignment)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
    }
}

enum VesperDemo {
    static let libraries = [
        JellyfinItem(id: "demo-library", name: "电影与剧集", collectionType: "movies")
    ]

    static let items: [JellyfinItem] = {
        guard let source = Bundle.main.url(forResource: "vesper-demo", withExtension: "json"),
              let data = try? Data(contentsOf: source) else { return [] }
        return (try? JSONDecoder().decode([JellyfinItem].self, from: data)) ?? []
    }()
}

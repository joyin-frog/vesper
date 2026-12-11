import AppKit
import SwiftUI
struct CinemaButtonStyle: ButtonStyle {
    var primary = false
    var iconOnly = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: primary ? .semibold : .medium))
            .foregroundStyle(primary ? Cinema.background : Cinema.text)
            .padding(.horizontal, iconOnly ? 0 : 16)
            .frame(minWidth: iconOnly ? 34 : nil, minHeight: 34)
            .background(
                primary
                    ? Color.white.opacity(configuration.isPressed ? 0.80 : 0.98)
                    : Color.white.opacity(configuration.isPressed ? 0.16 : 0.09),
                in: Capsule()
            )
            .overlay {
                if !primary {
                    Capsule()
                        .strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(0.10), .clear],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.75
                        )
                        .allowsHitTesting(false)
                }
            }
            .shadow(color: primary ? .black.opacity(0.35) : .clear, radius: 12, y: 4)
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
    var onImageLoaded: ((NSImage) -> Void)? = nil

    private struct Artwork {
        let url: URL
        let image: NSImage
    }

    private var artwork = State<Artwork?>(wrappedValue: nil)

    var body: some View {
        GeometryReader { geometry in
            if let client, let reference = imageReference {
                let url = client.imageURL(item: item.id, type: reference.type, tag: reference.tag, width: wide ? 1400 : 360)
                let resolved = (artwork.wrappedValue?.url == url ? artwork.wrappedValue?.image : nil) ?? ArtworkCache.shared.cachedImage(for: url)
                Group {
                    if let image = resolved {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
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
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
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
            } else if item.id.hasPrefix("demo-") {
                let assetName = "art-\(item.id)\(wide ? "-wide" : "")"
                Image(assetName)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
                    .task(id: assetName) {
                        if let onImageLoaded, let image = NSImage(named: assetName) {
                            onImageLoaded(image)
                        }
                    }
            } else {
                placeholder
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

struct MediaLogo: View {
    let item: JellyfinItem
    var client: JellyfinClient?

    private var loaded = State<(URL, NSImage)?>(wrappedValue: nil)

    private var logoURL: URL? {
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
        if let url = logoURL, let client {
            let resolved = (loaded.wrappedValue?.0 == url ? loaded.wrappedValue?.1 : nil) ?? ArtworkCache.shared.cachedImage(for: url)
            Group {
                if let image = resolved {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 360, maxHeight: 72, alignment: .leading)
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
        }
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

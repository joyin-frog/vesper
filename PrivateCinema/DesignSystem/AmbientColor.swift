import CoreGraphics
import Foundation
import SwiftUI

struct AmbientTint: Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double

    static let neutral = AmbientTint(red: 0.30, green: 0.38, blue: 0.54)

    var color: Color {
        Color(red: red, green: green, blue: blue)
    }

    /// Deep atmospheric cinema tone for dark-mode washes.
    var darkTone: Color {
        Color(
            red: min(max(red * 0.68, 0.04), 0.55),
            green: min(max(green * 0.68, 0.04), 0.55),
            blue: min(max(blue * 0.68, 0.05), 0.55)
        )
    }

    /// Rich darkroom base blended toward Obsidian canvas (9, 10, 13).
    var darkDeepTone: Color {
        mix(with: (9.0 / 255.0, 10.0 / 255.0, 13.0 / 255.0), weight: 0.72)
    }

    /// Luminous low-saturation mist for light mode so artwork transitions stay clean and never muddy.
    var lightMistTone: Color {
        mix(with: (0.96, 0.965, 0.975), weight: 0.78)
    }

    /// Ultra-soft light canvas wash for lower scroll regions in light mode.
    var lightDeepTone: Color {
        mix(with: (245.0 / 255.0, 246.0 / 255.0, 248.0 / 255.0), weight: 0.88)
    }

    /// Blends the extracted dominant tint into either dark or light canvas at `level` (0...1).
    func tintedCanvas(level: Double, isLight: Bool) -> Color {
        let clamped = min(max(level, 0), 1)
        if isLight {
            let base = (245.0 / 255.0, 246.0 / 255.0, 248.0 / 255.0)
            let mistR = red * 0.32 + 0.68
            let mistG = green * 0.32 + 0.68
            let mistB = blue * 0.32 + 0.68
            return Color(
                red: base.0 * (1 - clamped) + mistR * clamped,
                green: base.1 * (1 - clamped) + mistG * clamped,
                blue: base.2 * (1 - clamped) + mistB * clamped
            )
        } else {
            let base = (9.0 / 255.0, 10.0 / 255.0, 13.0 / 255.0)
            let darkR = min(max(red * 0.72, 0.04), 0.52)
            let darkG = min(max(green * 0.72, 0.04), 0.52)
            let darkB = min(max(blue * 0.72, 0.05), 0.52)
            return Color(
                red: base.0 * (1 - clamped) + darkR * clamped,
                green: base.1 * (1 - clamped) + darkG * clamped,
                blue: base.2 * (1 - clamped) + darkB * clamped
            )
        }
    }

    private func mix(with target: (Double, Double, Double), weight: Double) -> Color {
        let w = min(max(weight, 0), 1)
        return Color(
            red: red * (1 - w) + target.0 * w,
            green: green * (1 - w) + target.1 * w,
            blue: blue * (1 - w) + target.2 * w
        )
    }
}

final class AmbientColorExtractor: @unchecked Sendable {
    static let shared = AmbientColorExtractor()

    private final class Entry: NSObject {
        let tint: AmbientTint
        init(_ tint: AmbientTint) { self.tint = tint }
    }

    private let cache = NSCache<NSString, Entry>()

    private init() {
        cache.countLimit = 120
    }

    func cachedTint(for key: String) -> AmbientTint? {
        cache.object(forKey: key as NSString)?.tint
    }

    func extract(from cgImage: CGImage, cacheKey: String) -> AmbientTint {
        if let hit = cachedTint(for: cacheKey) {
            return hit
        }
        let tint = Self.sample(cgImage: cgImage)
        cache.setObject(Entry(tint), forKey: cacheKey as NSString)
        return tint
    }

    private static func sample(cgImage: CGImage) -> AmbientTint {
        let side = 16
        let bytesPerPixel = 4
        let bytesPerRow = side * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: side * side * bytesPerPixel)

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: &pixels,
                  width: side,
                  height: side,
                  bitsPerComponent: 8,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else {
            return .neutral
        }

        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

        var weightedR = 0.0
        var weightedG = 0.0
        var weightedB = 0.0
        var totalWeight = 0.0

        for index in stride(from: 0, to: pixels.count, by: bytesPerPixel) {
            let alpha = Double(pixels[index + 3]) / 255.0
            guard alpha > 0.2 else { continue }

            let r = Double(pixels[index]) / 255.0
            let g = Double(pixels[index + 1]) / 255.0
            let b = Double(pixels[index + 2]) / 255.0

            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let brightness = maxC
            guard brightness > 0.08 && brightness < 0.94 else { continue }

            let delta = maxC - minC
            let saturation = maxC > 0 ? delta / maxC : 0
            let weight = (0.25 + saturation * 1.65) * alpha

            weightedR += r * weight
            weightedG += g * weight
            weightedB += b * weight
            totalWeight += weight
        }

        guard totalWeight > 0.01 else {
            return .neutral
        }

        let avgR = weightedR / totalWeight
        let avgG = weightedG / totalWeight
        let avgB = weightedB / totalWeight

        return normalize(red: avgR, green: avgG, blue: avgB)
    }

    private static func normalize(red: Double, green: Double, blue: Double) -> AmbientTint {
        let maxC = max(red, max(green, blue))
        let minC = min(red, min(green, blue))
        let delta = maxC - minC

        guard delta > 0.04 else {
            return .neutral
        }

        var hue = 0.0
        if maxC == red {
            hue = ((green - blue) / delta).truncatingRemainder(dividingBy: 6)
        } else if maxC == green {
            hue = ((blue - red) / delta) + 2
        } else {
            hue = ((red - green) / delta) + 4
        }
        hue /= 6.0
        if hue < 0 { hue += 1.0 }

        let rawSat = maxC > 0 ? delta / maxC : 0
        let sat = min(max(rawSat, 0.24), 0.58)
        let val = min(max(maxC, 0.42), 0.64)

        let c = val * sat
        let x = c * (1.0 - abs((hue * 6.0).truncatingRemainder(dividingBy: 2.0) - 1.0))
        let m = val - c

        let (r1, g1, b1): (Double, Double, Double)
        switch hue * 6.0 {
        case 0..<1: (r1, g1, b1) = (c, x, 0)
        case 1..<2: (r1, g1, b1) = (x, c, 0)
        case 2..<3: (r1, g1, b1) = (0, c, x)
        case 3..<4: (r1, g1, b1) = (0, x, c)
        case 4..<5: (r1, g1, b1) = (x, 0, c)
        default: (r1, g1, b1) = (c, 0, x)
        }

        return AmbientTint(red: r1 + m, green: g1 + m, blue: b1 + m)
    }
}

@MainActor
final class AmbientStageModel: ObservableObject {
    @Published private(set) var tint: AmbientTint = .neutral
    @Published private(set) var artwork: PlatformImage?
    @Published private(set) var artworkKey: String?

    private var activeKey: String?
    private var extractionTask: Task<Void, Never>?

    func update(from image: PlatformImage, key: String) {
        activeKey = key
        if artworkKey != key {
            artwork = image
            artworkKey = key
        }
        if let cached = AmbientColorExtractor.shared.cachedTint(for: key) {
            if tint != cached { tint = cached }
            return
        }
        guard let cgImage = image.vesperCGImage else {
            return
        }
        extractionTask?.cancel()
        extractionTask = Task.detached(priority: .utility) { [weak self] in
            let extracted = AmbientColorExtractor.shared.extract(from: cgImage, cacheKey: key)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.activeKey == key else { return }
                if self.tint != extracted {
                    self.tint = extracted
                }
            }
        }
    }

    func update(for item: JellyfinItem, client: JellyfinClient?, wide: Bool = true) {
        let key = "\(item.id)-\(wide ? "wide" : "poster")"
        activeKey = key
        if let cached = AmbientColorExtractor.shared.cachedTint(for: key), artworkKey == key {
            if tint != cached { tint = cached }
            return
        }
        if item.id.hasPrefix("demo-") {
            let assetName = "art-\(item.id)\(wide ? "-wide" : "")"
            if let image = PlatformImage.vesperNamed(assetName) {
                update(from: image, key: key)
            }
            return
        }
        guard let client else { return }
        let reference: (type: String, tag: String)?
        if wide, let backdrop = item.backdropImageTags?.first {
            reference = ("Backdrop", backdrop)
        } else if let primary = item.imageTags?["Primary"] {
            reference = ("Primary", primary)
        } else {
            reference = nil
        }
        guard let reference else { return }
        let url = client.imageURL(item: item.id, type: reference.type, tag: reference.tag, width: wide ? 640 : 360)
        if let cachedImage = ArtworkCache.shared.cachedImage(for: url) {
            update(from: cachedImage, key: key)
            return
        }
        extractionTask?.cancel()
        extractionTask = Task { [weak self] in
            guard let image = await ArtworkCache.shared.image(for: url, client: client),
                  !Task.isCancelled else { return }
            self?.update(from: image, key: key)
        }
    }

    func reset() {
        extractionTask?.cancel()
        activeKey = nil
        if artwork != nil { artwork = nil }
        if artworkKey != nil { artworkKey = nil }
        if tint != .neutral {
            tint = .neutral
        }
    }
}

// MARK: - Shared Dual-Layer Diffraction Hero Backdrop

enum AmbientBottomBlend: Equatable {
    /// Restrained darkroom attenuation (e.g. macOS Home: 18–22% ambient bleed tapering into `Cinema.background`).
    case attenuatedDarkroom(level: Double)
    /// Full-page dominant-color immersion (e.g. macOS Detail, iPad Home, iPhone Home, iOS Detail).
    case continuousImmersion
}

/// Apple TV / Apple Music style two-layer Hero backdrop:
/// - Underlayer: enlarged, heavily Gaussian-blurred & gently saturated artwork that carries vertical extension seamlessly.
/// - Sharp layer: crisp top-anchored artwork whose lower edge feathers smoothly into the color-diffraction underlayer.
/// - Localized readability scrims keep center/right artwork crystal clear while protecting typography and chrome.
struct AmbientDiffractionBackdrop: View {
    let item: JellyfinItem
    let client: JellyfinClient?
    var cacheServerAddress: URL? = nil
    var wide: Bool = true
    let tint: AmbientTint
    var sharpHeightRatio: CGFloat = 0.86
    var blurRadius: CGFloat = 64
    var bottomBlend: AmbientBottomBlend = .continuousImmersion
    var leftReadabilityScrim: Bool = true
    var onImageLoaded: ((PlatformImage) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isLight: Bool { colorScheme == .light }

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let h = max(geo.size.height, 1)
            let sharpH = h * min(max(sharpHeightRatio, 0.45), 1.0)

            ZStack(alignment: .top) {
                // Layer 1: Enlarged color-diffraction blur underlayer
                MediaArtwork(
                    item: item,
                    client: client,
                    cacheServerAddress: cacheServerAddress,
                    wide: wide
                )
                .frame(width: w * 1.18, height: h * 1.18)
                .saturation(isLight ? 1.45 : 1.72)
                .brightness(isLight ? 0.06 : -0.18)
                .blur(radius: blurRadius)
                .opacity(isLight ? 0.68 : 0.92)
                .frame(width: w, height: h)
                .clipped()

                // Layer 2: Crisp artwork anchored near top (avoids slicing faces) with feathered lower edge
                MediaArtwork(
                    item: item,
                    client: client,
                    cacheServerAddress: cacheServerAddress,
                    wide: wide,
                    contentAlignment: .top,
                    onImageLoaded: onImageLoaded
                )
                .frame(width: w, height: sharpH)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0.0),
                            .init(color: .black, location: 0.50),
                            .init(color: .black.opacity(0.44), location: 0.76),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                // Layer 3: Localized left readability scrim (desktop / iPad landscape left-aligned copy)
                if leftReadabilityScrim {
                    LinearGradient(
                        stops: [
                            .init(color: Color.black.opacity(0.60), location: 0.0),
                            .init(color: Color.black.opacity(0.26), location: 0.34),
                            .init(color: .clear, location: 0.60)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                }

                // Layer 4: Top toolbar contrast veil + bottom atmospheric seam
                bottomSeamGradient
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .allowsHitTesting(false)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.48), value: tint)
    }

    @ViewBuilder
    private var bottomSeamGradient: some View {
        switch bottomBlend {
        case .attenuatedDarkroom(let level):
            if isLight {
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.24), location: 0.0),
                        .init(color: .clear, location: 0.18),
                        .init(color: .clear, location: 0.50),
                        .init(color: Color.black.opacity(0.40), location: 0.76),
                        .init(color: tint.lightMistTone.opacity(0.80), location: 0.92),
                        .init(color: tint.tintedCanvas(level: level, isLight: true), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.26), location: 0.0),
                        .init(color: .clear, location: 0.18),
                        .init(color: .clear, location: 0.46),
                        .init(color: tint.darkTone.opacity(0.44), location: 0.72),
                        .init(color: tint.darkDeepTone.opacity(0.84), location: 0.92),
                        .init(color: tint.tintedCanvas(level: level, isLight: false), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }

        case .continuousImmersion:
            if isLight {
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.28), location: 0.0),
                        .init(color: .clear, location: 0.22),
                        .init(color: Color.black.opacity(0.14), location: 0.56),
                        .init(color: tint.lightMistTone.opacity(0.68), location: 0.86),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.32), location: 0.0),
                        .init(color: .clear, location: 0.22),
                        .init(color: Color.black.opacity(0.10), location: 0.54),
                        .init(color: tint.darkTone.opacity(0.52), location: 0.84),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
    }
}

// MARK: - Ambient Glow & Full-Screen Immersion Backdrop

struct AmbientGlowLayer: View {
    enum Style: Equatable {
        /// Quiet radial top highlight for standard list/search/settings pages.
        case subtleTop
        /// Full-screen blurred dominant-color immersion (macOS Detail, iPad/iPhone Home & Detail).
        case fullImmersion
    }

    let tint: AmbientTint
    var intensity: Double = 1.0
    var artwork: PlatformImage? = nil
    var style: Style = .subtleTop

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private var isLight: Bool { colorScheme == .light }

    var body: some View {
        Group {
            switch style {
            case .subtleTop:
                subtleTopGlow
            case .fullImmersion:
                fullImmersionBackdrop
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.55), value: tint)
    }

    private var subtleTopGlow: some View {
        let scale = isLight ? intensity * 0.45 : intensity
        return ZStack {
            RadialGradient(
                colors: [
                    tint.color.opacity(0.32 * scale),
                    tint.color.opacity(0.11 * scale),
                    .clear
                ],
                center: UnitPoint(x: 0.62, y: 0.05),
                startRadius: 16,
                endRadius: 560
            )
            RadialGradient(
                colors: [
                    tint.color.opacity(0.14 * scale),
                    .clear
                ],
                center: UnitPoint(x: 0.18, y: 0.02),
                startRadius: 10,
                endRadius: 420
            )
        }
    }

    private var fullImmersionBackdrop: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let h = max(geo.size.height, 1)
            ZStack {
                (isLight ? tint.lightDeepTone : tint.darkDeepTone)

                if let artwork {
                    Image(platformImage: artwork)
                        .resizable()
                        .scaledToFill()
                        .frame(width: w * 1.32, height: h * 1.32)
                        .saturation(isLight ? 1.45 : 1.80)
                        .brightness(isLight ? 0.14 : -0.26)
                        .blur(radius: isLight ? 78 : 72)
                        .opacity((isLight ? 0.56 : 0.88) * intensity)
                        .frame(width: w, height: h)
                        .clipped()
                }

                if isLight {
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(0.10), location: 0.0),
                            .init(color: tint.lightMistTone.opacity(0.66), location: 0.46),
                            .init(color: tint.lightDeepTone.opacity(0.92), location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                } else {
                    LinearGradient(
                        stops: [
                            .init(color: Color.black.opacity(0.16), location: 0.0),
                            .init(color: tint.darkTone.opacity(0.46), location: 0.46),
                            .init(color: tint.darkDeepTone.opacity(0.88), location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
            .frame(width: w, height: h)
            .clipped()
        }
    }
}

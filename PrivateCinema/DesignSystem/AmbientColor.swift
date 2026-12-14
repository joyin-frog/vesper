import AppKit
import CoreGraphics
import SwiftUI

struct AmbientTint: Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double

    static let neutral = AmbientTint(red: 0.30, green: 0.38, blue: 0.54)

    var color: Color {
        Color(red: red, green: green, blue: blue)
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

    private var activeKey: String?
    private var extractionTask: Task<Void, Never>?

    func update(from image: NSImage, key: String) {
        activeKey = key
        if let cached = AmbientColorExtractor.shared.cachedTint(for: key) {
            if tint != cached { tint = cached }
            return
        }
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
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
        if let cached = AmbientColorExtractor.shared.cachedTint(for: key) {
            if tint != cached { tint = cached }
            return
        }
        if item.id.hasPrefix("demo-") {
            let assetName = "art-\(item.id)\(wide ? "-wide" : "")"
            if let image = NSImage(named: assetName) {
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
        if tint != .neutral {
            tint = .neutral
        }
    }
}

struct AmbientGlowLayer: View {
    let tint: AmbientTint
    var intensity: Double = 1.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let scale = colorScheme == .light ? intensity * 0.45 : intensity
        ZStack {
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
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.65), value: tint)
    }
}

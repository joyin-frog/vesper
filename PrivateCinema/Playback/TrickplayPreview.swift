import CoreGraphics
import Foundation
import ImageIO
import Observation

struct TrickplaySpec: Equatable, Sendable {
    let itemID: String
    let mediaSourceID: String?
    let width: Int
    let height: Int
    let tileWidth: Int
    let tileHeight: Int
    let thumbnailCount: Int
    let intervalMs: Int

    struct FrameLocation: Equatable, Sendable {
        let thumbnailIndex: Int
        let tileIndex: Int
        let cropRect: CGRect
    }

    var aspectRatio: CGFloat {
        guard width > 0, height > 0 else { return 16.0 / 9.0 }
        return CGFloat(width) / CGFloat(height)
    }

    /// Resolves the best available Jellyfin Trickplay tile specification for a media item & source.
    static func resolve(
        itemID: String,
        mediaSourceID: String?,
        trickplay: [String: [String: JellyfinItem.TrickplayInfo]]?,
        preferredWidth: Int = 320
    ) -> TrickplaySpec? {
        guard let trickplay, !trickplay.isEmpty else { return nil }

        let matchedEntry: (key: String, value: [String: JellyfinItem.TrickplayInfo])?
        if let sourceID = mediaSourceID, !sourceID.isEmpty {
            if let exact = trickplay.first(where: { $0.key.caseInsensitiveCompare(sourceID) == .orderedSame }) {
                matchedEntry = exact
            } else if trickplay.count == 1, let only = trickplay.first {
                matchedEntry = only
            } else {
                matchedEntry = nil
            }
        } else {
            matchedEntry = trickplay.first
        }

        guard let entry = matchedEntry, !entry.value.isEmpty else { return nil }

        let valid = entry.value.values.filter {
            $0.width > 0 && $0.height > 0 && $0.tileWidth > 0 && $0.tileHeight > 0 &&
            $0.thumbnailCount > 0 && $0.interval > 0
        }
        guard !valid.isEmpty else { return nil }

        // Prefer the crispest resolution closest to preferredWidth (typically 320px).
        let chosen = valid.min { lhs, rhs in
            let lDelta = abs(lhs.width - preferredWidth)
            let rDelta = abs(rhs.width - preferredWidth)
            if lDelta != rDelta { return lDelta < rDelta }
            return lhs.width > rhs.width
        }
        guard let info = chosen else { return nil }

        return TrickplaySpec(
            itemID: itemID,
            mediaSourceID: mediaSourceID ?? entry.key,
            width: info.width,
            height: info.height,
            tileWidth: info.tileWidth,
            tileHeight: info.tileHeight,
            thumbnailCount: info.thumbnailCount,
            intervalMs: info.interval
        )
    }

    /// Maps a playback timestamp in seconds to its sprite sheet index and pixel crop rectangle.
    func frameLocation(at seconds: Double) -> FrameLocation? {
        guard seconds.isFinite, intervalMs > 0, tileWidth > 0, tileHeight > 0, thumbnailCount > 0 else {
            return nil
        }
        let clampedMs = max(0, seconds * 1000.0)
        let index = min(max(Int(clampedMs / Double(intervalMs)), 0), thumbnailCount - 1)
        let tilesPerSheet = tileWidth * tileHeight
        let tileIndex = index / tilesPerSheet
        let offset = index % tilesPerSheet
        let row = offset / tileWidth
        let col = offset % tileWidth
        let crop = CGRect(
            x: col * width,
            y: row * height,
            width: width,
            height: height
        )
        return FrameLocation(thumbnailIndex: index, tileIndex: tileIndex, cropRect: crop)
    }
}

@MainActor
@Observable
final class TrickplayLoader {
    private(set) var spec: TrickplaySpec?
    private(set) var currentImage: PlatformImage?

    @ObservationIgnored private var client: JellyfinClient?
    @ObservationIgnored private var sessionToken = UUID()
    @ObservationIgnored private var sheetCache: [Int: CGImage] = [:]
    @ObservationIgnored private var sheetOrder: [Int] = []
    @ObservationIgnored private var inFlightTiles: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored private var failedTiles: Set<Int> = []
    @ObservationIgnored private var requestedFrame: TrickplaySpec.FrameLocation?
    @ObservationIgnored private var currentThumbnailIndex: Int?
    @ObservationIgnored private let maxCachedSheets = 16

    func configure(spec: TrickplaySpec?, client: JellyfinClient?) {
        reset()
        self.spec = spec
        self.client = client
    }

    func reset() {
        sessionToken = UUID()
        for task in inFlightTiles.values {
            task.cancel()
        }
        inFlightTiles.removeAll()
        sheetCache.removeAll()
        sheetOrder.removeAll()
        failedTiles.removeAll()
        requestedFrame = nil
        currentThumbnailIndex = nil
        currentImage = nil
        spec = nil
        client = nil
    }

    func clearActivePreview() {
        requestedFrame = nil
        currentThumbnailIndex = nil
        currentImage = nil
    }

    func requestPreview(at seconds: Double) {
        guard let spec, let client, let frame = spec.frameLocation(at: seconds) else {
            clearActivePreview()
            return
        }
        requestedFrame = frame
        if currentThumbnailIndex == frame.thumbnailIndex, currentImage != nil {
            return
        }
        if let sheet = sheetCache[frame.tileIndex] {
            touchSheetOrder(frame.tileIndex)
            applyCrop(sheet: sheet, frame: frame)
            return
        }
        guard !failedTiles.contains(frame.tileIndex), inFlightTiles[frame.tileIndex] == nil else {
            return
        }
        let tileIndex = frame.tileIndex
        let token = sessionToken
        let url = client.trickplayTileURL(
            item: spec.itemID,
            width: spec.width,
            index: tileIndex,
            mediaSourceID: spec.mediaSourceID
        )
        inFlightTiles[tileIndex] = Task { [weak self] in
            let image: CGImage? = await Task.detached(priority: .userInitiated) {
                guard let data = try? await client.artwork(at: url),
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                    return nil
                }
                return cgImage
            }.value
            guard let self, self.sessionToken == token else { return }
            self.inFlightTiles.removeValue(forKey: tileIndex)
            guard let cgImage = image else {
                self.failedTiles.insert(tileIndex)
                return
            }
            self.storeSheet(cgImage, for: tileIndex)
            if let active = self.requestedFrame, active.tileIndex == tileIndex {
                self.applyCrop(sheet: cgImage, frame: active)
            }
        }
    }

    private func applyCrop(sheet: CGImage, frame: TrickplaySpec.FrameLocation) {
        let bounds = CGRect(x: 0, y: 0, width: sheet.width, height: sheet.height)
        let clamped = frame.cropRect.intersection(bounds)
        guard !clamped.isNull, clamped.width > 1, clamped.height > 1,
              let cropped = sheet.cropping(to: clamped) else {
            return
        }
        currentThumbnailIndex = frame.thumbnailIndex
        currentImage = PlatformImage.vesperImage(
            cgImage: cropped,
            size: CGSize(width: clamped.width, height: clamped.height)
        )
    }

    private func storeSheet(_ image: CGImage, for tileIndex: Int) {
        sheetCache[tileIndex] = image
        touchSheetOrder(tileIndex)
        while sheetOrder.count > maxCachedSheets {
            let evicted = sheetOrder.removeFirst()
            sheetCache.removeValue(forKey: evicted)
        }
    }

    private func touchSheetOrder(_ tileIndex: Int) {
        sheetOrder.removeAll { $0 == tileIndex }
        sheetOrder.append(tileIndex)
    }
}

import AppKit
import Compression
import CoreGraphics
import Foundation
import SwiftUI
import XCTest
@testable import Vesper

final class CrossPlatformSupportTests: XCTestCase {

    // MARK: - In-Memory Subtitle ZIP Extractor

    func testInMemoryZIPExtractorPrefersChineseSubtitleAndSkipsUnsafeEntries() throws {
        let englishSRT = Data("1\n00:00:01,000 --> 00:00:03,000\nHello world\n".utf8)
        let chineseASS = Data("[Script Info]\nTitle: 简体双语\n[Events]\nDialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,你好世界\n".utf8)
        let zipSlip = Data("1\n00:00:00,000 --> 00:00:01,000\nTraversal\n".utf8)

        let archive = Self.buildZIP(entries: [
            (name: "__MACOSX/._movie.chs.ass", payload: chineseASS, compress: false, declaredUncompressedSize: nil),
            (name: "../evil.chs.srt", payload: zipSlip, compress: false, declaredUncompressedSize: nil),
            (name: "movie.eng.srt", payload: englishSRT, compress: false, declaredUncompressedSize: nil),
            (name: "movie.chs.ass", payload: chineseASS, compress: false, declaredUncompressedSize: nil)
        ])

        XCTAssertTrue(SubtitleArchiveExtractor.isZIP(archive))
        let result = try SubtitleArchiveExtractor.extractBestSubtitleInMemory(fromZIP: archive, preferredLanguage: "zh")
        XCTAssertEqual(result.filename, "movie.chs.ass")
        XCTAssertEqual(result.ext, "ass")
        XCTAssertEqual(result.data, chineseASS)
    }

    func testInMemoryZIPExtractorDecompressesDeflateEntryAndRespectsPreferredLanguage() throws {
        let chineseSRT = Data(String(repeating: "1\n00:00:01,000 --> 00:00:03,000\n中文字幕测试内容\n\n", count: 8).utf8)
        let englishASS = Data(String(repeating: "Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,English subtitle line\n", count: 8).utf8)

        let archive = Self.buildZIP(entries: [
            (name: "subs/show.chs.srt", payload: chineseSRT, compress: true, declaredUncompressedSize: nil),
            (name: "subs/show.eng.ass", payload: englishASS, compress: true, declaredUncompressedSize: nil)
        ])

        let zhResult = try SubtitleArchiveExtractor.extractBestSubtitleInMemory(fromZIP: archive, preferredLanguage: "zh")
        XCTAssertEqual(zhResult.filename, "show.chs.srt")
        XCTAssertEqual(zhResult.ext, "srt")
        XCTAssertEqual(zhResult.data, chineseSRT)

        let enResult = try SubtitleArchiveExtractor.extractBestSubtitleInMemory(fromZIP: archive, preferredLanguage: "en")
        XCTAssertEqual(enResult.filename, "show.eng.ass")
        XCTAssertEqual(enResult.ext, "ass")
        XCTAssertEqual(enResult.data, englishASS)
    }

    func testInMemoryZIPExtractorHandlesNonZeroStartIndexSlice() throws {
        let srt = Data("1\n00:00:02,000 --> 00:00:04,500\nSliced archive test\n".utf8)
        let archive = Self.buildZIP(entries: [
            (name: "sliced.chs.srt", payload: srt, compress: true, declaredUncompressedSize: nil)
        ])

        let prefix = Data(repeating: 0xAA, count: 24)
        let combined = prefix + archive
        let slice = combined[24..<combined.endIndex]
        XCTAssertEqual(slice.startIndex, 24)

        let result = try SubtitleArchiveExtractor.extractBestSubtitleInMemory(fromZIP: slice, preferredLanguage: "zh")
        XCTAssertEqual(result.filename, "sliced.chs.srt")
        XCTAssertEqual(result.data, srt)
    }

    func testInMemoryZIPExtractorRejectsCorruptedOversizedAndUnsafeArchives() {
        // 1. Completely invalid / truncated data
        XCTAssertThrowsError(
            try SubtitleArchiveExtractor.extractBestSubtitleInMemory(fromZIP: Data("not-a-zip".utf8), preferredLanguage: "zh")
        )

        // 2. Oversized uncompressed header exceeding SubtitleTranscoder.maximumBytes
        let smallPayload = Data("1\n00:00:01,000 --> 00:00:02,000\nHi\n".utf8)
        let oversized = Self.buildZIP(entries: [
            (
                name: "bomb.chs.srt",
                payload: smallPayload,
                compress: false,
                declaredUncompressedSize: UInt32(SubtitleTranscoder.maximumBytes + 1024)
            )
        ])
        XCTAssertThrowsError(
            try SubtitleArchiveExtractor.extractBestSubtitleInMemory(fromZIP: oversized, preferredLanguage: "zh")
        )

        // 3. Path traversal / macOS metadata only
        let unsafeOnly = Self.buildZIP(entries: [
            (name: "../escape.srt", payload: smallPayload, compress: false, declaredUncompressedSize: nil),
            (name: "/etc/passwd.srt", payload: smallPayload, compress: false, declaredUncompressedSize: nil),
            (name: "__MACOSX/._sub.srt", payload: smallPayload, compress: false, declaredUncompressedSize: nil),
            (name: "readme.txt", payload: smallPayload, compress: false, declaredUncompressedSize: nil)
        ])
        XCTAssertThrowsError(
            try SubtitleArchiveExtractor.extractBestSubtitleInMemory(fromZIP: unsafeOnly, preferredLanguage: "zh")
        )

        // 4. Corrupted deflate bitstream
        let badDeflate = Self.buildZIPWithRawPayload(
            name: "broken.chs.srt",
            method: 8,
            compressedPayload: Data([0xFF, 0xFF, 0x00, 0x01, 0xDE, 0xAD]),
            uncompressedSize: 128
        )
        XCTAssertThrowsError(
            try SubtitleArchiveExtractor.extractBestSubtitleInMemory(fromZIP: badDeflate, preferredLanguage: "zh")
        )
    }

    // MARK: - MPVMetalSurface Fit / Fill & Y-Axis Placement Geometry

    func testMetalSurfaceFitVsFillAcrossLandscapeAndPortraitContainers() {
        // Backing drawable: 2532x1170 (iPhone 3x landscape, logical 844x390) containing a 16:9 movie
        // Active video inside drawable: height = 1170, width = 2080 (ml = mr = 226)
        let logicalBounds = CGSize(width: 844, height: 390)
        let drawable = CGSize(width: 2532, height: 1170)
        let layout16x9 = MPVMetalSurface.VideoLayout(
            drawableWidth: 2532,
            drawableHeight: 1170,
            marginLeft: 226,
            marginRight: 226,
            marginTop: 0,
            marginBottom: 0,
            aspect: 16.0 / 9.0
        )

        // 1. Landscape 19.5:9 container (844x390):
        // Fit: video fills height (390pt), width = 693.33pt (pillarboxed).
        let landscapeFit = MPVMetalSurface.computeLayerPlacement(
            containerSize: CGSize(width: 844, height: 390),
            layerBoundsSize: logicalBounds,
            drawableSize: drawable,
            layout: layout16x9,
            fillsContainer: false,
            yAxisFlipped: true
        )
        let fitPixelScale = (logicalBounds.width * landscapeFit.scaleX) / 2532.0
        XCTAssertEqual(landscapeFit.scaleX, landscapeFit.scaleY, accuracy: 0.0001)
        XCTAssertEqual(1170.0 * fitPixelScale, 390.0, accuracy: 0.5)
        XCTAssertEqual(2080.0 * fitPixelScale, 693.33, accuracy: 0.5)
        XCTAssertEqual(landscapeFit.position.x, 422.0, accuracy: 0.5)
        XCTAssertEqual(landscapeFit.position.y, 195.0, accuracy: 0.5)

        // Fill: video fills full width (844pt), height scales up to 474.75pt (cropped top & bottom evenly).
        let landscapeFill = MPVMetalSurface.computeLayerPlacement(
            containerSize: CGSize(width: 844, height: 390),
            layerBoundsSize: logicalBounds,
            drawableSize: drawable,
            layout: layout16x9,
            fillsContainer: true,
            yAxisFlipped: true
        )
        let fillPixelScale = (logicalBounds.width * landscapeFill.scaleX) / 2532.0
        XCTAssertEqual(landscapeFill.scaleX, landscapeFill.scaleY, accuracy: 0.0001)
        XCTAssertEqual(2080.0 * fillPixelScale, 844.0, accuracy: 0.5)
        XCTAssertEqual(1170.0 * fillPixelScale, 474.75, accuracy: 0.5)
        XCTAssertGreaterThan(landscapeFill.scaleX, landscapeFit.scaleX)
        XCTAssertEqual(landscapeFill.position.x, 422.0, accuracy: 0.5)
        XCTAssertEqual(landscapeFill.position.y, 195.0, accuracy: 0.5)

        // 2. Portrait container (390x844):
        // Fit: video fills width (390pt), height = 219.375pt.
        let portraitFit = MPVMetalSurface.computeLayerPlacement(
            containerSize: CGSize(width: 390, height: 844),
            layerBoundsSize: logicalBounds,
            drawableSize: drawable,
            layout: layout16x9,
            fillsContainer: false,
            yAxisFlipped: true
        )
        let portraitFitScale = (logicalBounds.width * portraitFit.scaleX) / 2532.0
        XCTAssertEqual(2080.0 * portraitFitScale, 390.0, accuracy: 0.5)
        XCTAssertEqual(1170.0 * portraitFitScale, 219.375, accuracy: 0.5)
        XCTAssertEqual(portraitFit.position.x, 195.0, accuracy: 0.5)
        XCTAssertEqual(portraitFit.position.y, 422.0, accuracy: 0.5)

        // Fill: video fills height (844pt), width scales proportionally.
        let portraitFill = MPVMetalSurface.computeLayerPlacement(
            containerSize: CGSize(width: 390, height: 844),
            layerBoundsSize: logicalBounds,
            drawableSize: drawable,
            layout: layout16x9,
            fillsContainer: true,
            yAxisFlipped: true
        )
        let portraitFillScale = (logicalBounds.width * portraitFill.scaleX) / 2532.0
        XCTAssertEqual(1170.0 * portraitFillScale, 844.0, accuracy: 0.5)
        XCTAssertGreaterThan(portraitFill.scaleX, portraitFit.scaleX)
    }

    func testMetalSurfaceYAxisFlippedShiftsAsymmetricMarginsOppositely() {
        let logicalBounds = CGSize(width: 1000, height: 500)
        let drawable = CGSize(width: 2000, height: 1000)
        // Video height = 600, top margin = 100, bottom margin = 300 (asymmetric vertical offset).
        let asymmetric = MPVMetalSurface.VideoLayout(
            drawableWidth: 2000,
            drawableHeight: 1000,
            marginLeft: 0,
            marginRight: 0,
            marginTop: 100,
            marginBottom: 300,
            aspect: nil
        )
        let container = CGSize(width: 1000, height: 500)

        let macPlacement = MPVMetalSurface.computeLayerPlacement(
            containerSize: container,
            layerBoundsSize: logicalBounds,
            drawableSize: drawable,
            layout: asymmetric,
            fillsContainer: false,
            yAxisFlipped: false
        )
        let iosPlacement = MPVMetalSurface.computeLayerPlacement(
            containerSize: container,
            layerBoundsSize: logicalBounds,
            drawableSize: drawable,
            layout: asymmetric,
            fillsContainer: false,
            yAxisFlipped: true
        )

        // Active video center is 100px above drawable center:
        // pixelToContainer = min(1000/2000, 500/600) = 0.5 -> 50pt vertical shift, opposite sign between AppKit & UIKit.
        XCTAssertEqual(macPlacement.position.x, 500, accuracy: 0.5)
        XCTAssertEqual(iosPlacement.position.x, 500, accuracy: 0.5)
        XCTAssertEqual(macPlacement.position.y, 200, accuracy: 0.5)
        XCTAssertEqual(iosPlacement.position.y, 300, accuracy: 0.5)
    }

    // MARK: - PlatformImage & PlatformColor Cross-Platform Helpers

    func testPlatformImageRoundTripAndPixelMetadata() throws {
        let width = 32
        let height = 16
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: 0.85, green: 0.45, blue: 0.15, alpha: 1.0))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cgImage = try XCTUnwrap(context.makeImage())

        let image = PlatformImage.vesperImage(cgImage: cgImage, size: CGSize(width: width, height: height))
        XCTAssertEqual(image.vesperPixelSize.width, width)
        XCTAssertEqual(image.vesperPixelSize.height, height)
        XCTAssertNotNil(image.vesperCGImage)

        let pngData = try XCTUnwrap(image.vesperPNGData())
        XCTAssertGreaterThan(pngData.count, 8)
        XCTAssertEqual(Array(pngData.prefix(4)), [0x89, 0x50, 0x4E, 0x47]) // PNG magic header

        let decoded = try XCTUnwrap(PlatformImage.vesperImage(data: pngData))
        XCTAssertEqual(decoded.vesperPixelSize.width, width)
        XCTAssertEqual(decoded.vesperPixelSize.height, height)
        XCTAssertNotNil(decoded.vesperCGImage)
    }

    func testPlatformColorDynamicResolvesLightAndDarkAppearances() throws {
        let lightRef = PlatformColor(srgbRed: 0.9, green: 0.2, blue: 0.1, alpha: 1.0)
        let darkRef = PlatformColor(srgbRed: 0.1, green: 0.3, blue: 0.9, alpha: 1.0)
        let dynamic = PlatformColor.vesperDynamic(light: lightRef, dark: darkRef)
        let swiftUIColor = PlatformColor.vesperDynamicColor(light: lightRef, dark: darkRef)
        XCTAssertFalse(swiftUIColor.description.isEmpty)

        let aqua = try XCTUnwrap(NSAppearance(named: .aqua))
        let darkAqua = try XCTUnwrap(NSAppearance(named: .darkAqua))

        var lightResolved: NSColor?
        aqua.performAsCurrentDrawingAppearance {
            lightResolved = dynamic.usingColorSpace(.sRGB)
        }
        var darkResolved: NSColor?
        darkAqua.performAsCurrentDrawingAppearance {
            darkResolved = dynamic.usingColorSpace(.sRGB)
        }

        let resolvedL = try XCTUnwrap(lightResolved)
        let resolvedD = try XCTUnwrap(darkResolved)
        XCTAssertEqual(resolvedL.redComponent, 0.9, accuracy: 0.02)
        XCTAssertEqual(resolvedL.blueComponent, 0.1, accuracy: 0.02)
        XCTAssertEqual(resolvedD.redComponent, 0.1, accuracy: 0.02)
        XCTAssertEqual(resolvedD.blueComponent, 0.9, accuracy: 0.02)
    }

    // MARK: - Minimal Spec-Compliant ZIP Builder for Tests

    private static func buildZIP(
        entries: [(name: String, payload: Data, compress: Bool, declaredUncompressedSize: UInt32?)]
    ) -> Data {
        var archive = Data()
        var centralDirectory = Data()

        for entry in entries {
            let nameData = Data(entry.name.utf8)
            let method: UInt16
            let body: Data
            if entry.compress, let deflated = rawDeflate(entry.payload) {
                method = 8
                body = deflated
            } else {
                method = 0
                body = entry.payload
            }
            let localOffset = UInt32(archive.count)
            let compressedSize = UInt32(body.count)
            let uncompressedSize = entry.declaredUncompressedSize ?? UInt32(entry.payload.count)

            // Local file header (30 bytes)
            appendUInt32LE(&archive, 0x0403_4b50)
            appendUInt16LE(&archive, 20)
            appendUInt16LE(&archive, 0)
            appendUInt16LE(&archive, method)
            appendUInt32LE(&archive, 0)
            appendUInt32LE(&archive, 0)
            appendUInt32LE(&archive, compressedSize)
            appendUInt32LE(&archive, uncompressedSize)
            appendUInt16LE(&archive, UInt16(nameData.count))
            appendUInt16LE(&archive, 0)
            archive.append(nameData)
            archive.append(body)

            // Central directory header (46 bytes)
            appendUInt32LE(&centralDirectory, 0x0201_4b50)
            appendUInt16LE(&centralDirectory, 20)
            appendUInt16LE(&centralDirectory, 20)
            appendUInt16LE(&centralDirectory, 0)
            appendUInt16LE(&centralDirectory, method)
            appendUInt32LE(&centralDirectory, 0)
            appendUInt32LE(&centralDirectory, 0)
            appendUInt32LE(&centralDirectory, compressedSize)
            appendUInt32LE(&centralDirectory, uncompressedSize)
            appendUInt16LE(&centralDirectory, UInt16(nameData.count))
            appendUInt16LE(&centralDirectory, 0)
            appendUInt16LE(&centralDirectory, 0)
            appendUInt16LE(&centralDirectory, 0)
            appendUInt16LE(&centralDirectory, 0)
            appendUInt32LE(&centralDirectory, 0)
            appendUInt32LE(&centralDirectory, localOffset)
            centralDirectory.append(nameData)
        }

        let cdOffset = UInt32(archive.count)
        let cdSize = UInt32(centralDirectory.count)
        archive.append(centralDirectory)

        // End of central directory (22 bytes)
        appendUInt32LE(&archive, 0x0605_4b50)
        appendUInt16LE(&archive, 0)
        appendUInt16LE(&archive, 0)
        appendUInt16LE(&archive, UInt16(entries.count))
        appendUInt16LE(&archive, UInt16(entries.count))
        appendUInt32LE(&archive, cdSize)
        appendUInt32LE(&archive, cdOffset)
        appendUInt16LE(&archive, 0)

        return archive
    }

    private static func buildZIPWithRawPayload(
        name: String,
        method: UInt16,
        compressedPayload: Data,
        uncompressedSize: UInt32
    ) -> Data {
        var archive = Data()
        let nameData = Data(name.utf8)
        let compressedSize = UInt32(compressedPayload.count)

        appendUInt32LE(&archive, 0x0403_4b50)
        appendUInt16LE(&archive, 20)
        appendUInt16LE(&archive, 0)
        appendUInt16LE(&archive, method)
        appendUInt32LE(&archive, 0)
        appendUInt32LE(&archive, 0)
        appendUInt32LE(&archive, compressedSize)
        appendUInt32LE(&archive, uncompressedSize)
        appendUInt16LE(&archive, UInt16(nameData.count))
        appendUInt16LE(&archive, 0)
        archive.append(nameData)
        archive.append(compressedPayload)

        let cdOffset = UInt32(archive.count)
        var cd = Data()
        appendUInt32LE(&cd, 0x0201_4b50)
        appendUInt16LE(&cd, 20)
        appendUInt16LE(&cd, 20)
        appendUInt16LE(&cd, 0)
        appendUInt16LE(&cd, method)
        appendUInt32LE(&cd, 0)
        appendUInt32LE(&cd, 0)
        appendUInt32LE(&cd, compressedSize)
        appendUInt32LE(&cd, uncompressedSize)
        appendUInt16LE(&cd, UInt16(nameData.count))
        appendUInt16LE(&cd, 0)
        appendUInt16LE(&cd, 0)
        appendUInt16LE(&cd, 0)
        appendUInt16LE(&cd, 0)
        appendUInt32LE(&cd, 0)
        appendUInt32LE(&cd, 0)
        cd.append(nameData)

        let cdSize = UInt32(cd.count)
        archive.append(cd)

        appendUInt32LE(&archive, 0x0605_4b50)
        appendUInt16LE(&archive, 0)
        appendUInt16LE(&archive, 0)
        appendUInt16LE(&archive, 1)
        appendUInt16LE(&archive, 1)
        appendUInt32LE(&archive, cdSize)
        appendUInt32LE(&archive, cdOffset)
        appendUInt16LE(&archive, 0)
        return archive
    }

    private static func rawDeflate(_ input: Data) -> Data? {
        let capacity = max(input.count + 64, 128)
        var output = Data(count: capacity)
        let written = output.withUnsafeMutableBytes { dstBuf -> Int in
            guard let dstPtr = dstBuf.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return input.withUnsafeBytes { srcBuf -> Int in
                guard let srcPtr = srcBuf.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_encode_buffer(dstPtr, capacity, srcPtr, input.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { return nil }
        output.count = written
        return output
    }

    private static func appendUInt16LE(_ data: inout Data, _ value: UInt16) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
    }

    private static func appendUInt32LE(_ data: inout Data, _ value: UInt32) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }
}

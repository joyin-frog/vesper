import AppKit
import AVFoundation
import CoreVideo
import SwiftUI
import XCTest
@testable import Vesper

@MainActor final class PlaybackProfessionalIntegrationTests: XCTestCase {
    func testMPVCleanScreenshotIsSourceResolutionAndExcludesLoadedSubtitles() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("fixture.mov")
        try await writeVideo(file)
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let player = PlaybackSession(defaults: defaults, subtitleCache: SubtitleCache(directory: directory.appendingPathComponent("cache")))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 620), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let store = VesperStore(defaults: defaults,
                                catalogCache: OfflineCatalogCache(directory: directory.appendingPathComponent("catalog")),
                                artworkCache: ArtworkCache(directory: directory.appendingPathComponent("artwork")),
                                metadataCache: MetadataCache(directory: directory.appendingPathComponent("metadata")))
        window.contentView = NSHostingView(rootView: PlayerView(player: player, store: store).frame(width: 960, height: 620))
        window.orderFront(nil)
        defer {
            player.close()
            player.surface.shutdown()
            window.contentView = nil
            window.close()
        }
        player.openLocal(file)
        player.setPaused(true)
        let deadline = ContinuousClock.now.advanced(by: .seconds(12))
        while !player.videoReady, player.failure == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertNil(player.failure)
        XCTAssertTrue(player.videoReady, "Video must decode through the bundled MPVKit")
        guard player.videoReady else { return }
        player.setPaused(true)
        try await Task.sleep(for: .milliseconds(300))
        let clean = directory.appendingPathComponent("clean.png")
        let firstOK = await screenshot(player, to: clean)
        XCTAssertTrue(firstOK)
        let subtitle = directory.appendingPathComponent("fixture.srt")
        try Data("1\n00:00:00,000 --> 00:00:29,000\nSUBTITLE MUST NOT APPEAR IN SCREENSHOT\n".utf8).write(to: subtitle)
        player.addSubtitle(subtitle)
        let subtitleDeadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !player.subtitles.contains(where: \.selected), ContinuousClock.now < subtitleDeadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(player.subtitles.contains(where: \.selected))
        try await Task.sleep(for: .milliseconds(200))
        let loaded = directory.appendingPathComponent("loaded.png")
        let secondOK = await screenshot(player, to: loaded)
        XCTAssertTrue(secondOK)
        let first = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: clean)))
        let second = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: loaded)))
        XCTAssertEqual(first.pixelsWide, 640)
        XCTAssertEqual(first.pixelsHigh, 360)
        XCTAssertEqual(second.pixelsWide, first.pixelsWide)
        XCTAssertEqual(second.pixelsHigh, first.pixelsHigh)
        let firstPixels = try XCTUnwrap(first.bitmapData)
        let secondPixels = try XCTUnwrap(second.bitmapData)
        XCTAssertEqual(Data(bytes: firstPixels, count: first.bytesPerRow * first.pixelsHigh),
                       Data(bytes: secondPixels, count: second.bytesPerRow * second.pixelsHigh),
                       "video screenshot must exclude even an actively selected subtitle")
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        player.takeScreenshot(directory: directory, pasteboard: pasteboard)
        let clipboardDeadline = ContinuousClock.now.advanced(by: .seconds(5))
        while player.screenshotInFlight, ContinuousClock.now < clipboardDeadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        let copied = try XCTUnwrap(pasteboard.data(forType: .png))
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let saved = try XCTUnwrap(files.first { $0.lastPathComponent.hasPrefix("fixture_") && $0.pathExtension == "png" })
        XCTAssertEqual(copied, try Data(contentsOf: saved))
        player.setSubtitleDelay(0.3)
        player.setAudioDelay(0.15)
        player.minimize()
        XCTAssertEqual(player.controls.subtitleDelay, 0.3, accuracy: 0.001)
        XCTAssertEqual(player.controls.audioDelay, 0.15, accuracy: 0.001)
        player.close()
        XCTAssertEqual(player.controls.subtitleDelay, 0)
        XCTAssertEqual(player.controls.audioDelay, 0.15, accuracy: 0.001)
    }

    private func screenshot(_ player: PlaybackSession, to file: URL) async -> Bool {
        await withCheckedContinuation { continuation in
            player.surface.screenshot(to: file) { success in continuation.resume(returning: success) }
        }
    }

    private func writeVideo(_ url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 640, AVVideoHeightKey: 360
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 360
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(kCFAllocatorDefault, 640, 360, kCVPixelFormatType_32BGRA, nil, &buffer)
        XCTAssertEqual(status, kCVReturnSuccess)
        let pixelBuffer = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        if let bytes = CVPixelBufferGetBaseAddress(pixelBuffer) {
            memset(bytes, 100, CVPixelBufferGetBytesPerRow(pixelBuffer) * 360)
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
        for frame in 0..<60 {
            while !input.isReadyForMoreMediaData {
                if let error = writer.error { throw error }
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertTrue(adaptor.append(pixelBuffer, withPresentationTime: CMTime(value: Int64(frame), timescale: 2)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, writer.error?.localizedDescription ?? "")
    }
}

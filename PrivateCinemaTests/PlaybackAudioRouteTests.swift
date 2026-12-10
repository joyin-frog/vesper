import AVFAudio
import CoreAudio
import XCTest
@testable import Vesper

final class PlaybackAudioRouteTests: XCTestCase {
    @MainActor
    func testLocalPlaybackSurvivesAudioDeviceListChanges() async throws {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var output = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout.size(ofValue: output))
        let status = AudioObjectGetPropertyData(system, &address, 0, nil, &size, &output)
        try XCTSkipUnless(status == noErr && output != kAudioObjectUnknown, "Requires a macOS audio output")

        let id = UUID().uuidString
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vesper-audio-\(id).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        try writeSilentMonoAudio(to: url)

        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        let player = PlaybackSession(defaults: defaults)
        player.openLocal(url)
        defer {
            player.close()
            player.surface.shutdown()
        }

        func waitForPlayback(after position: Double) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(8))
            while player.position <= position && player.failure == nil && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertNil(player.failure)
            XCTAssertGreaterThan(player.position, position)
            XCTAssertFalse(player.ended)
            XCTAssertTrue(player.diagnostics.audioOutput.contains("avfoundation"), player.diagnostics.audioOutput)
        }

        try await waitForPlayback(after: 0)
        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Vesper audio route test",
            kAudioAggregateDeviceUIDKey: id,
            kAudioAggregateDeviceIsPrivateKey: true
        ]
        var device = AudioDeviceID(kAudioObjectUnknown)
        let created = AudioHardwareCreateAggregateDevice(description as CFDictionary, &device)
        XCTAssertEqual(created, noErr)
        guard created == noErr else { return }
        defer {
            if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        }
        try await waitForPlayback(after: player.position)
        let destroyed = AudioHardwareDestroyAggregateDevice(device)
        XCTAssertEqual(destroyed, noErr)
        guard destroyed == noErr else { return }
        device = kAudioObjectUnknown
        try await waitForPlayback(after: player.position)
    }

    private func writeSilentMonoAudio(to url: URL) throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100))
        buffer.frameLength = buffer.frameCapacity
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        samples.update(repeating: 0, count: Int(buffer.frameLength))
        for _ in 0..<30 { try file.write(from: buffer) }
    }
}

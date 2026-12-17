import XCTest
@testable import Vesper

final class SettingsUXTests: XCTestCase {
    func testConfigurationRoundTripsSubtitleAndAppearancePreferences() throws {
        let config = VesperConfiguration(
            policy: .remux,
            pauseOnAudioOutputChange: false,
            autoPlayNextEpisode: true,
            playbackBufferMB: 1024,
            skipIntroEnabled: false,
            hdrPassthrough: false,
            subtitleScale: 1.25,
            subtitlePosition: 82,
            subtitleFont: "Songti SC",
            preserveSubtitleStyle: false,
            appearanceMode: .light,
            useVibrancy: true,
            backgroundCacheEnabled: false
        )

        let data = try JSONEncoder().encode(config)
        let decoded = try VesperConfiguration.decode(from: data)
        XCTAssertEqual(decoded, config)
        XCTAssertEqual(decoded.appearanceMode, .light)
        XCTAssertFalse(decoded.backgroundCacheEnabled)
    }

    func testConfigurationDecodesLegacyPayloadWithSafeSubtitleDefaults() throws {
        let legacyJSON = Data("""
        {
          "version": 1,
          "policy": "direct",
          "pauseOnAudioOutputChange": true,
          "autoPlayNextEpisode": true
        }
        """.utf8)

        let decoded = try VesperConfiguration.decode(from: legacyJSON)
        XCTAssertEqual(decoded.subtitleScale, 1.0, accuracy: 0.001)
        XCTAssertEqual(decoded.subtitlePosition, 100, accuracy: 0.001)
        XCTAssertEqual(decoded.subtitleFont, "PingFang SC")
        XCTAssertTrue(decoded.preserveSubtitleStyle)
        XCTAssertEqual(decoded.appearanceMode, .dark)
        XCTAssertTrue(decoded.useVibrancy)
        XCTAssertTrue(decoded.backgroundCacheEnabled)
    }

    func testSettingsIncludesDedicatedShortcutsTab() {
        XCTAssertEqual(SettingsTab.allCases.map(\.title), ["常规", "媒体", "播放", "字幕", "快捷键"])
        XCTAssertEqual(SettingsTab.shortcuts.symbol, "keyboard")
        XCTAssertEqual(SettingsTab.servers.symbol, "rectangle.stack")
        XCTAssertEqual(CredentialHealth.valid.tooltip, "校验通过")
        XCTAssertFalse(CredentialHealth.invalid.tooltip.isEmpty)
    }
}

import XCTest
@testable import Vesper

final class ProviderContractTests: XCTestCase {
    func testPlatformCapabilitiesPresetsMatchPlatformConstraints() {
        let mac = PlatformCapabilities.macOS
        XCTAssertEqual(mac.maxBackgroundConcurrency, 3)
        XCTAssertTrue(mac.allowsLocalProcessProviders)
        XCTAssertFalse(mac.enforceWiFiOnlyOption)
        XCTAssertEqual(mac.extractedCacheBudgetMB, 64)
        XCTAssertEqual(mac.translationCacheBudgetMB, 64)
        XCTAssertEqual(mac.maxPlaybackBufferMB, 1024)
        XCTAssertEqual(mac.translationCacheBudgetBytes, 64 * 1024 * 1024)

        let ios = PlatformCapabilities.iOS
        XCTAssertEqual(ios.maxBackgroundConcurrency, 1)
        XCTAssertFalse(ios.allowsLocalProcessProviders)
        XCTAssertTrue(ios.enforceWiFiOnlyOption)
        XCTAssertEqual(ios.extractedCacheBudgetMB, 32)
        XCTAssertEqual(ios.translationCacheBudgetMB, 32)
        XCTAssertEqual(ios.maxPlaybackBufferMB, 256)
    }

    func testProviderHealthAvailabilityHandlesCooldownExpiry() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertTrue(ProviderHealth.ready.isAvailable(at: now))
        XCTAssertFalse(ProviderHealth.unconfigured.isAvailable(at: now))
        XCTAssertFalse(ProviderHealth.failing(reason: "timeout").isAvailable(at: now))

        let future = now.addingTimeInterval(600)
        XCTAssertFalse(ProviderHealth.coolingDown(until: future).isAvailable(at: now))
        XCTAssertTrue(ProviderHealth.coolingDown(until: now).isAvailable(at: now))
        XCTAssertTrue(ProviderHealth.coolingDown(until: now.addingTimeInterval(-10)).isAvailable(at: now))
    }

    func testProviderResultAccessorsAndErrorClassification() {
        let hit: ProviderResult<String> = .hit("ok")
        XCTAssertTrue(hit.isHit)
        XCTAssertFalse(hit.isMiss)
        XCTAssertEqual(hit.value, "ok")
        XCTAssertNil(hit.error)

        let miss: ProviderResult<String> = .miss
        XCTAssertTrue(miss.isMiss)
        XCTAssertNil(miss.value)

        let limited: ProviderResult<String> = .failure(.rateLimited(retryAfterSeconds: 120))
        XCTAssertTrue(limited.isRateLimited)
        XCTAssertEqual(limited.error, .rateLimited(retryAfterSeconds: 120))
        XCTAssertTrue(limited.error?.errorDescription?.contains("120") == true)
    }

    func testSubtitleScanStatsAccumulationAndReset() {
        var stats = SubtitleScanStats(matched: 3, notFound: 2, rateLimited: 1, failed: 1)
        XCTAssertEqual(stats.totalProcessed, 7)
        XCTAssertEqual(stats.compactSummary, "已命中 3 · 未找到 2 · 受限 1")

        stats.reset()
        XCTAssertEqual(stats.totalProcessed, 0)
        XCTAssertEqual(stats.matched, 0)
    }
}

import Foundation

/// Runtime platform capability descriptors injected from the App Shell (`macOS` / `iOS`)
/// so `Domain/` and `Providers/` remain 100% free of `#if os(...)` conditional compilation.
struct PlatformCapabilities: Equatable, Sendable {
    let maxBackgroundConcurrency: Int
    let allowsLocalProcessProviders: Bool
    let enforceWiFiOnlyOption: Bool
    let extractedCacheBudgetMB: Int
    let translationCacheBudgetMB: Int
    let maxPlaybackBufferMB: Int

    static let macOS = PlatformCapabilities(
        maxBackgroundConcurrency: 3,
        allowsLocalProcessProviders: true,
        enforceWiFiOnlyOption: false,
        extractedCacheBudgetMB: 64,
        translationCacheBudgetMB: 64,
        maxPlaybackBufferMB: 1024
    )

    static let iOS = PlatformCapabilities(
        maxBackgroundConcurrency: 1,
        allowsLocalProcessProviders: false,
        enforceWiFiOnlyOption: true,
        extractedCacheBudgetMB: 32,
        translationCacheBudgetMB: 32,
        maxPlaybackBufferMB: 256
    )

    var extractedCacheBudgetBytes: Int64 {
        Int64(max(extractedCacheBudgetMB, 8)) * 1024 * 1024
    }

    var translationCacheBudgetBytes: Int64 {
        Int64(max(translationCacheBudgetMB, 8)) * 1024 * 1024
    }
}

import Foundation

extension VesperStore {
    /// Runtime platform capabilities injected from the App Shell so `Domain/` and `Providers/`
    /// stay 100% platform-agnostic.
    static var defaultPlatformCapabilities: PlatformCapabilities {
        #if os(macOS)
        return .macOS
        #else
        return .iOS
        #endif
    }

    var canUseAITranslation: Bool {
        guard aiTranslationSettings.enabled else { return false }
        guard aiTranslationSettings.resolvedBaseURL != nil else { return false }
        if aiTranslationSettings.preset.requiresAPIKey {
            return hasAITranslationAPIKey
        }
        return true
    }

    var aiTranslationCacheLabel: String {
        guard aiTranslationCacheBytes > 0 else { return "暂无缓存" }
        return ByteCountFormatter.string(fromByteCount: Int64(aiTranslationCacheBytes), countStyle: .file)
    }

    func refreshAITranslationCredentialStatus() async {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        let key = (await AITranslationCredentials.readAPIKey() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        hasAITranslationAPIKey = !key.isEmpty
        aiTranslationCacheBytes = await AITranslationCache.shared.totalBytes()
    }

    func clearAITranslationCache() async {
        await AITranslationCache.shared.clearAll()
        aiTranslationCacheBytes = 0
        await refreshCacheMetadata()
    }

    func syncSubtitleAggregatorConfiguration() {
        let order = subtitleProviderOrder
        let builtinEnabled = builtinPublicSubtitleEnabled
        Task {
            await SubtitleAggregator.shared.updatePriorityOrder(order)
            await SubtitleAggregator.shared.setProvider(.builtinPublic, enabled: builtinEnabled)
            await SubtitleAggregator.shared.setProvider(.assrt, enabled: true)
            await SubtitleAggregator.shared.setProvider(.openSubtitles, enabled: true)
        }
    }

    func moveSubtitleProvider(from index: Int, to destination: Int) {
        var next = subtitleProviderOrder
        guard next.indices.contains(index), destination >= 0, destination < next.count, index != destination else {
            return
        }
        let item = next.remove(at: index)
        next.insert(item, at: destination)
        subtitleProviderOrder = next
    }

    static func loadSubtitleProviderOrder(from defaults: UserDefaults) -> [SubtitleProviderKind] {
        guard let raw = defaults.stringArray(forKey: "subtitleProviderOrder"), !raw.isEmpty else {
            return SubtitleProviderKind.defaultPriorityOrder
        }
        let parsed = raw.compactMap(SubtitleProviderKind.init(rawValue:))
        return SubtitleAggregator.normalizedPriorityOrder(parsed)
    }

    func persistSubtitleProviderOrder(_ order: [SubtitleProviderKind]) {
        defaults.set(order.map(\.rawValue), forKey: "subtitleProviderOrder")
        syncSubtitleAggregatorConfiguration()
    }

    // MARK: - Browsing Preferences Helpers (Account-Isolated)

    func hideFromContinueWatching(_ item: JellyfinItem) {
        let key = item.seriesId ?? item.id
        hiddenContinueWatchingIDs.insert(key)
        persistBrowsingPreference(Array(hiddenContinueWatchingIDs), name: "hiddenContinueWatchingIDs")
        continueWatching.removeAll { ($0.seriesId ?? $0.id) == key }
        if let client, !demo {
            let itemID = item.id
            Task { await client.hideFromResume(item: itemID, hide: true) }
        }
    }

    func unhideFromContinueWatching(_ item: JellyfinItem) {
        let key = item.seriesId ?? item.id
        guard hiddenContinueWatchingIDs.contains(key) else { return }
        hiddenContinueWatchingIDs.remove(key)
        persistBrowsingPreference(Array(hiddenContinueWatchingIDs), name: "hiddenContinueWatchingIDs")
        if let client, !demo {
            let itemID = item.id
            Task { await client.hideFromResume(item: itemID, hide: false) }
        }
    }

    func restoreHiddenContinueWatching() async {
        hiddenContinueWatchingIDs.removeAll()
        persistBrowsingPreference([], name: "hiddenContinueWatchingIDs")
        if connected {
            await reload()
        }
    }

    func recordSearchHistory(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var updated = searchHistory.filter { $0.caseInsensitiveCompare(trimmed) != .orderedSame }
        updated.insert(trimmed, at: 0)
        searchHistory = Array(updated.prefix(10))
        persistBrowsingPreference(searchHistory, name: "searchHistory")
    }

    func removeSearchHistory(_ entry: String) {
        searchHistory.removeAll { $0 == entry }
        persistBrowsingPreference(searchHistory, name: "searchHistory")
    }

    func clearSearchHistory() {
        searchHistory.removeAll()
        persistBrowsingPreference([], name: "searchHistory")
    }
}

import Foundation

/// Unified subtitle scheduling actor that coordinates all `SubtitleProvider` implementations:
/// - Priority routing (`Assrt -> OpenSubtitles -> optional BuiltinPublic` for Chinese; `OpenSubtitles` first for English companions)
/// - Independent per-provider `406/429` cooldown pool with automatic failover
/// - `ReleaseHint.isStrongMatch` protection gate for remote PGS-only sources
/// - `SubtitleContentClassifier` verification before caching/mounting
/// - Fine-grained `SubtitleScanStats` (`matched / notFound / rateLimited / failed`)
actor SubtitleAggregator {
    static let shared = SubtitleAggregator()

    struct AggregatedSearchResult: Sendable {
        let candidates: [SubtitleSearchCandidate]
        let firstError: ProviderError?
        let rateLimitedKinds: [SubtitleProviderKind]
    }

    enum ResolutionOutcome: Sendable {
        case downloaded(DownloadedSubtitlePayload)
        case notFound
        case allRateLimited(earliestReset: Date?)
        case failed(ProviderError)
    }

    private var providers: [SubtitleProviderKind: any SubtitleProvider]
    private var priorityOrder: [SubtitleProviderKind]
    private var enabledKinds: Set<SubtitleProviderKind>
    private var cooldowns: [SubtitleProviderKind: Date] = [:]
    private var lastFailures: [SubtitleProviderKind: String] = [:]
    private var stats = SubtitleScanStats()
    private let defaultsSuiteName: String?

    init(
        providers: [any SubtitleProvider] = [
            AssrtSubtitleProvider(),
            OpenSubtitlesProvider(),
            BuiltinPublicSubtitleProvider()
        ],
        priorityOrder: [SubtitleProviderKind] = SubtitleProviderKind.defaultPriorityOrder,
        enabledKinds: Set<SubtitleProviderKind> = [.assrt, .openSubtitles],
        defaultsSuiteName: String? = nil
    ) {
        var map: [SubtitleProviderKind: any SubtitleProvider] = [:]
        for provider in providers {
            map[provider.kind] = provider
        }
        self.providers = map
        self.priorityOrder = Self.normalizedPriorityOrder(priorityOrder)
        self.enabledKinds = enabledKinds
        self.defaultsSuiteName = defaultsSuiteName
        self.cooldowns = Self.loadPersistedCooldowns(suiteName: defaultsSuiteName)
    }

    // MARK: - Configuration & State Inspection

    func updatePriorityOrder(_ order: [SubtitleProviderKind]) {
        priorityOrder = Self.normalizedPriorityOrder(order)
    }

    func currentPriorityOrder() -> [SubtitleProviderKind] {
        priorityOrder
    }

    func setProvider(_ kind: SubtitleProviderKind, enabled: Bool) {
        if enabled {
            enabledKinds.insert(kind)
        } else {
            enabledKinds.remove(kind)
        }
    }

    func setEnabledProviders(_ kinds: Set<SubtitleProviderKind>) {
        enabledKinds = kinds
    }

    func isProviderEnabled(_ kind: SubtitleProviderKind) -> Bool {
        enabledKinds.contains(kind)
    }

    func registerProvider(_ provider: any SubtitleProvider) {
        providers[provider.kind] = provider
    }

    func currentStats() -> SubtitleScanStats {
        stats
    }

    func resetStats() {
        stats.reset()
    }

    func cooldownUntil(for kind: SubtitleProviderKind, now: Date = Date()) -> Date? {
        guard let until = cooldowns[kind], until > now else { return nil }
        return until
    }

    func isInCooldown(_ kind: SubtitleProviderKind, now: Date = Date()) -> Bool {
        cooldownUntil(for: kind, now: now) != nil
    }

    func recordCooldown(for kind: SubtitleProviderKind, until: Date) {
        cooldowns[kind] = until
        Self.persistCooldown(until, for: kind, suiteName: defaultsSuiteName)
    }

    func clearCooldowns() {
        cooldowns.removeAll()
        lastFailures.removeAll()
        for kind in SubtitleProviderKind.allCases {
            Self.persistCooldown(nil, for: kind, suiteName: defaultsSuiteName)
        }
    }

    func earliestActiveCooldown(among kinds: [SubtitleProviderKind], now: Date = Date()) -> Date? {
        kinds.compactMap { cooldownUntil(for: $0, now: now) }.min()
    }

    func health(for kind: SubtitleProviderKind, isConfigured: Bool, now: Date = Date()) -> ProviderHealth {
        if let until = cooldownUntil(for: kind, now: now) {
            return .coolingDown(until: until)
        }
        if kind != .builtinPublic && !isConfigured {
            return .unconfigured
        }
        if let reason = lastFailures[kind], !reason.isEmpty {
            return .failing(reason: reason)
        }
        return .ready
    }

    func orderedAvailableKinds(
        for request: SubtitleSearchRequest,
        configuredKinds: Set<SubtitleProviderKind>,
        now: Date = Date()
    ) -> [SubtitleProviderKind] {
        let baseOrder: [SubtitleProviderKind]
        if request.englishCompanionOnly {
            // English companions always prefer OpenSubtitles first.
            baseOrder = [.openSubtitles, .builtinPublic]
        } else {
            let wantsChinese = Self.wantsChinese(request.preferredLanguage) || Self.wantsChinese(request.languages)
            if wantsChinese {
                baseOrder = priorityOrder
            } else {
                let nonAssrt = priorityOrder.filter { $0 != .assrt }
                baseOrder = nonAssrt + (priorityOrder.contains(.assrt) ? [.assrt] : [])
            }
        }

        return baseOrder.filter { kind in
            guard providers[kind] != nil else { return false }
            guard enabledKinds.contains(kind) else { return false }
            if kind != .builtinPublic && !configuredKinds.contains(kind) { return false }
            return !isInCooldown(kind, now: now)
        }
    }

    // MARK: - Manual Interactive Search (Concurrent Fan-Out)

    func searchAll(
        request: SubtitleSearchRequest,
        configuredKinds: Set<SubtitleProviderKind>,
        now: Date = Date()
    ) async -> AggregatedSearchResult {
        let kinds = orderedAvailableKinds(for: request, configuredKinds: configuredKinds, now: now)
        guard !kinds.isEmpty else {
            let active = configuredKinds.filter { enabledKinds.contains($0) }
            if !active.isEmpty, earliestActiveCooldown(among: Array(active), now: now) != nil {
                return AggregatedSearchResult(candidates: [], firstError: .rateLimited(retryAfterSeconds: nil), rateLimitedKinds: Array(active))
            }
            return AggregatedSearchResult(candidates: [], firstError: .unconfigured, rateLimitedKinds: [])
        }

        var bucketResults: [SubtitleProviderKind: [SubtitleSearchCandidate]] = [:]
        var firstError: ProviderError?
        var limitedKinds: [SubtitleProviderKind] = []

        await withTaskGroup(of: (SubtitleProviderKind, ProviderResult<[SubtitleSearchCandidate]>).self) { group in
            for kind in kinds {
                guard let provider = providers[kind] else { continue }
                group.addTask {
                    let result = await provider.search(request)
                    return (kind, result)
                }
            }

            for await (kind, result) in group {
                switch result {
                case .hit(let list):
                    lastFailures[kind] = nil
                    bucketResults[kind] = list
                case .miss:
                    lastFailures[kind] = nil
                case .failure(let error):
                    if case .rateLimited(let retryAfter) = error {
                        let until = Self.cooldownExpiry(from: now, retryAfterSeconds: retryAfter)
                        recordCooldown(for: kind, until: until)
                        limitedKinds.append(kind)
                    } else if error != .unconfigured {
                        lastFailures[kind] = error.localizedDescription
                    }
                    if firstError == nil {
                        firstError = error
                    }
                }
            }
        }

        let merged = kinds.flatMap { bucketResults[$0] ?? [] }
        return AggregatedSearchResult(candidates: merged, firstError: firstError, rateLimitedKinds: limitedKinds)
    }

    func downloadCandidate(
        _ candidate: SubtitleSearchCandidate,
        preferredLanguage: String,
        now: Date = Date()
    ) async -> ProviderResult<DownloadedSubtitlePayload> {
        guard let provider = providers[candidate.providerKind] else {
            return .failure(.unsupported)
        }
        let result = await provider.download(candidate, preferredLanguage: preferredLanguage)
        switch result {
        case .hit:
            lastFailures[candidate.providerKind] = nil
        case .miss:
            break
        case .failure(let error):
            if case .rateLimited(let retryAfter) = error {
                recordCooldown(for: candidate.providerKind, until: Self.cooldownExpiry(from: now, retryAfterSeconds: retryAfter))
            } else if error != .unconfigured {
                lastFailures[candidate.providerKind] = error.localizedDescription
            }
        }
        return result
    }

    // MARK: - Automatic Resolution & Failover Pipeline

    func resolveBestAndDownload(
        request: SubtitleSearchRequest,
        configuredKinds: Set<SubtitleProviderKind>,
        recordStats: Bool = true,
        now: Date = Date()
    ) async -> ResolutionOutcome {
        if request.requireStrongReleaseMatch && (request.releaseHint?.hasAnyStrongSignal != true) {
            if recordStats { stats.notFound += 1 }
            return .notFound
        }

        let kinds = orderedAvailableKinds(for: request, configuredKinds: configuredKinds, now: now)
        if kinds.isEmpty {
            let eligible = configuredKinds.filter { enabledKinds.contains($0) }
            if let earliest = earliestActiveCooldown(among: Array(eligible), now: now) {
                if recordStats { stats.rateLimited += 1 }
                return .allRateLimited(earliestReset: earliest)
            }
            if recordStats { stats.failed += 1 }
            return .failed(.unconfigured)
        }

        var sawMiss = false
        var sawRateLimit = false
        var lastError: ProviderError?

        for kind in kinds {
            guard !Task.isCancelled else { return .failed(.network(code: nil)) }
            guard let provider = providers[kind] else { continue }

            let searchResult = await provider.search(request)
            let rawCandidates: [SubtitleSearchCandidate]
            switch searchResult {
            case .hit(let list):
                lastFailures[kind] = nil
                rawCandidates = list
            case .miss:
                lastFailures[kind] = nil
                sawMiss = true
                continue
            case .failure(let error):
                if case .rateLimited(let retryAfter) = error {
                    recordCooldown(for: kind, until: Self.cooldownExpiry(from: now, retryAfterSeconds: retryAfter))
                    sawRateLimit = true
                } else {
                    if error != .unconfigured { lastFailures[kind] = error.localizedDescription }
                    lastError = error
                }
                continue
            }

            let filtered: [SubtitleSearchCandidate]
            if request.requireStrongReleaseMatch {
                filtered = rawCandidates.filter(\.isStrongReleaseMatch)
            } else {
                filtered = rawCandidates
            }

            guard let best = filtered.first else {
                sawMiss = true
                continue
            }

            let downloadResult = await provider.download(best, preferredLanguage: request.preferredLanguage)
            switch downloadResult {
            case .hit(let payload):
                lastFailures[kind] = nil
                if Self.passesContentVerification(payload: payload, request: request) {
                    if recordStats { stats.matched += 1 }
                    return .downloaded(payload)
                } else {
                    sawMiss = true
                    continue
                }
            case .miss:
                sawMiss = true
                continue
            case .failure(let error):
                if case .rateLimited(let retryAfter) = error {
                    recordCooldown(for: kind, until: Self.cooldownExpiry(from: now, retryAfterSeconds: retryAfter))
                    sawRateLimit = true
                } else if error == .unsupported {
                    sawMiss = true
                } else {
                    if error != .unconfigured { lastFailures[kind] = error.localizedDescription }
                    lastError = error
                }
                continue
            }
        }

        let remaining = orderedAvailableKinds(for: request, configuredKinds: configuredKinds, now: now)
        if remaining.isEmpty && sawRateLimit {
            let eligible = configuredKinds.filter { enabledKinds.contains($0) }
            if recordStats { stats.rateLimited += 1 }
            return .allRateLimited(earliestReset: earliestActiveCooldown(among: Array(eligible), now: now))
        }
        if sawMiss {
            if recordStats { stats.notFound += 1 }
            return .notFound
        }
        if recordStats { stats.failed += 1 }
        return .failed(lastError ?? .network(code: nil))
    }

    // MARK: - Helpers

    private static func passesContentVerification(
        payload: DownloadedSubtitlePayload,
        request: SubtitleSearchRequest
    ) -> Bool {
        let profile = SubtitleContentClassifier.classify(data: payload.data, fileExtension: payload.fileExtension)
        guard profile.cueCount >= 16 else { return false }
        if request.englishCompanionOnly {
            return profile.kind == .englishText
        }
        if request.requireStrongReleaseMatch {
            return profile.isValidChineseOrBilingual
        }
        return profile.kind != .emptyOrInvalid
    }

    private static func wantsChinese(_ raw: String) -> Bool {
        let lower = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return lower.isEmpty || lower.contains("zh") || lower.contains("chi") || lower.contains("zho") || lower.contains("中")
    }

    static func normalizedPriorityOrder(_ order: [SubtitleProviderKind]) -> [SubtitleProviderKind] {
        var result: [SubtitleProviderKind] = []
        for kind in order where !result.contains(kind) {
            result.append(kind)
        }
        for fallback in SubtitleProviderKind.defaultPriorityOrder where !result.contains(fallback) {
            result.append(fallback)
        }
        return result
    }

    static func nextQuotaResetDate(from now: Date = Date()) -> Date {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        if let tomorrowStart = utc.nextDate(
            after: now,
            matching: DateComponents(hour: 0, minute: 5, second: 0),
            matchingPolicy: .nextTime
        ), tomorrowStart.timeIntervalSince(now) >= 1800 {
            return tomorrowStart
        }
        return now.addingTimeInterval(6 * 60 * 60)
    }

    private static func cooldownExpiry(from now: Date, retryAfterSeconds: Int?) -> Date {
        if let retryAfterSeconds, retryAfterSeconds > 0 {
            return now.addingTimeInterval(TimeInterval(retryAfterSeconds))
        }
        return nextQuotaResetDate(from: now)
    }

    private static func cooldownStorageKey(for kind: SubtitleProviderKind) -> String {
        "autoSubCooldown.\(kind.rawValue)"
    }

    private static func loadPersistedCooldowns(suiteName: String?) -> [SubtitleProviderKind: Date] {
        let defaults = suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        let nowTs = Date().timeIntervalSince1970
        var map: [SubtitleProviderKind: Date] = [:]
        for kind in SubtitleProviderKind.allCases {
            let ts = defaults.double(forKey: cooldownStorageKey(for: kind))
            if ts > nowTs {
                map[kind] = Date(timeIntervalSince1970: ts)
            }
        }
        return map
    }

    private static func persistCooldown(_ date: Date?, for kind: SubtitleProviderKind, suiteName: String?) {
        let defaults = suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        let key = cooldownStorageKey(for: kind)
        if let date {
            defaults.set(date.timeIntervalSince1970, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}

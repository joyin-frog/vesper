#if os(macOS)
import SwiftUI

enum ProviderSheetSection: String, CaseIterable, Identifiable {
    case all
    case subtitles
    case aiTranslation
    case metadata

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "全部"
        case .subtitles: "字幕源"
        case .aiTranslation: "AI 翻译"
        case .metadata: "元数据与评分"
        }
    }
}

@MainActor
final class IntegrationsOverviewState: ObservableObject {
    @Published var presentingSheet = false
    @Published var initialSection: ProviderSheetSection = .all
}

/// Layer 1 of the "媒体" settings tab: 4 ultra-clean capability status cards
/// (`影片元数据` / `外部评分` / `在线与自动字幕` / `AI 字幕翻译`) plus a unified
/// `管理来源 ›` sheet trigger for credentials, health lights, priority ordering, and AI presets.
struct IntegrationsOverviewView: View {
    @ObservedObject var store: VesperStore
    @ObservedObject private var enrichment = EnrichmentCoordinator.shared
    @ObservedObject private var ratings = ExternalRatingsCoordinator.shared
    @ObservedObject private var subtitleQueue = AutoSubtitleQueue.shared
    @StateObject private var sheetState = IntegrationsOverviewState()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("扩展服务")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Cinema.secondary)
                Spacer(minLength: 0)
                manageSourcesButton(label: "管理来源", section: .all)
            }
            .padding(.horizontal, 4)
            .padding(.top, 2)

            metadataCard
            ratingsCard
            subtitlesCard
            aiTranslationCard
        }
        .sheet(isPresented: $sheetState.presentingSheet) {
            ProviderManagementSheet(
                store: store,
                initialSection: sheetState.initialSection,
                onDismiss: { sheetState.presentingSheet = false }
            )
        }
        .task {
            await store.refreshTMDBCredentialStatus()
            await store.refreshMDBListCredentialStatus()
            await store.refreshSubtitleProviderCredentials()
            await store.refreshAITranslationCredentialStatus()
        }
    }

    // MARK: - Card 1: Metadata (TMDB)

    private var metadataCard: some View {
        overviewCard {
            HStack(spacing: 10) {
                statusDot(color: metadataStatusColor, tooltip: metadataStatusTooltip)
                VStack(alignment: .leading, spacing: 2) {
                    Text("影片元数据")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Cinema.text)
                    Text(metadataSummary)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(Cinema.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 10)
                if store.tmdbAutoEnrichmentEnabled && store.hasTMDBCredential {
                    actionPill(
                        enrichment.status == .scanning ? "扫描中…" : "立即扫描",
                        disabled: enrichment.status == .scanning || !store.connected || store.demo
                    ) {
                        store.scheduleAutoEnrichment(forceRetryNotFound: true)
                    }
                } else {
                    manageSourcesButton(label: store.hasTMDBCredential ? "来源" : "配置", section: .metadata)
                }
                obsidianToggle(label: "影片元数据", isOn: $store.tmdbAutoEnrichmentEnabled)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    // MARK: - Card 2: External Ratings (MDBList)

    private var ratingsCard: some View {
        overviewCard {
            HStack(spacing: 10) {
                statusDot(color: ratingsStatusColor, tooltip: ratingsStatusTooltip)
                VStack(alignment: .leading, spacing: 2) {
                    Text("外部评分")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Cinema.text)
                    Text(ratingsSummary)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(Cinema.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 10)
                if store.externalRatingsEnabled && store.hasMDBListAPIKey {
                    actionPill(
                        ratings.status == .scanning ? "扫描中…" : "立即扫描",
                        disabled: ratings.status == .scanning || !store.connected || store.demo
                    ) {
                        store.scheduleExternalRatingsScan(forceRetryNotFound: true)
                    }
                } else {
                    manageSourcesButton(label: store.hasMDBListAPIKey ? "来源" : "配置", section: .metadata)
                }
                obsidianToggle(label: "外部评分", isOn: $store.externalRatingsEnabled)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    // MARK: - Card 3: Online & Auto Subtitles

    private var subtitlesCard: some View {
        overviewCard {
            HStack(spacing: 10) {
                statusDot(color: subtitleStatusColor, tooltip: subtitleStatusTooltip)
                VStack(alignment: .leading, spacing: 2) {
                    Text("在线与自动字幕")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Cinema.text)
                    Text(subtitleSourceSummary)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(Cinema.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 10)
                if store.autoDownloadSubtitlesEnabled && hasAnySubtitleProvider {
                    actionPill(
                        subtitleQueue.state == .running ? "扫描中…" : "立即扫描",
                        disabled: subtitleQueue.state == .running || !store.connected || store.demo
                    ) {
                        store.scheduleAutoSubtitleQueue(forceResetNegative: true)
                    }
                } else {
                    manageSourcesButton(label: hasAnySubtitleProvider ? "来源" : "配置", section: .subtitles)
                }
                obsidianToggle(label: "在线与自动字幕", isOn: $store.autoDownloadSubtitlesEnabled)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            if store.autoDownloadSubtitlesEnabled {
                dividerLine
                HStack(spacing: 8) {
                    Text(subtitleStatsLine)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(Cinema.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    manageSourcesButton(label: "管理来源", section: .subtitles)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
    }

    // MARK: - Card 4: AI Subtitle Translation

    private var aiTranslationCard: some View {
        overviewCard {
            HStack(spacing: 10) {
                statusDot(color: aiStatusColor, tooltip: aiStatusTooltip)
                VStack(alignment: .leading, spacing: 2) {
                    Text("AI 字幕翻译")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Cinema.text)
                    Text(aiSummary)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(Cinema.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 10)
                if store.aiTranslationCacheBytes > 0 {
                    actionPill("清缓存", disabled: false) {
                        Task { await store.clearAITranslationCache() }
                    }
                }
                manageSourcesButton(label: "模型", section: .aiTranslation)
                obsidianToggle(
                    label: "AI 字幕翻译",
                    isOn: Binding(
                        get: { store.aiTranslationSettings.enabled },
                        set: { store.aiTranslationSettings.enabled = $0 }
                    )
                )
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    // MARK: - Summaries & Health Colors

    private var metadataStatusColor: Color {
        if !store.hasTMDBCredential { return Cinema.muted }
        switch enrichment.status {
        case .rateLimited: return Cinema.amber
        case .failed: return .red
        default: return store.tmdbAutoEnrichmentEnabled ? Cinema.online : Cinema.secondary
        }
    }

    private var metadataStatusTooltip: String {
        store.hasTMDBCredential ? "TMDB 已配置" : "未配置 TMDB 凭证"
    }

    private var metadataSummary: String {
        guard store.hasTMDBCredential else { return "TMDB · 未配置凭证" }
        switch enrichment.status {
        case .scanning:
            return "TMDB · 补全中 \(enrichment.scannedCount)/\(max(enrichment.totalMissingCount, 1))"
        case .rateLimited:
            return "TMDB · 请求受限冷却中"
        case .failed(let reason):
            return "TMDB · \(reason)"
        default:
            return enrichment.enrichedCount > 0
                ? "TMDB · 已补全 \(enrichment.enrichedCount) 部"
                : "TMDB · 就绪"
        }
    }

    private var ratingsStatusColor: Color {
        if !store.hasMDBListAPIKey { return Cinema.muted }
        switch ratings.status {
        case .rateLimited: return Cinema.amber
        case .failed: return .red
        default: return store.externalRatingsEnabled ? Cinema.online : Cinema.secondary
        }
    }

    private var ratingsStatusTooltip: String {
        store.hasMDBListAPIKey ? "MDBList 已配置" : "未配置 MDBList API Key"
    }

    private var ratingsSummary: String {
        guard store.hasMDBListAPIKey else { return "MDBList · 未配置密钥" }
        switch ratings.status {
        case .scanning:
            return "MDBList · 同步中 \(ratings.scannedCount)/\(max(ratings.totalPendingCount, 1))"
        case .rateLimited:
            return "MDBList · 配额冷却中"
        case .failed(let reason):
            return "MDBList · \(reason)"
        default:
            return ratings.cachedCount > 0
                ? "MDBList · 已缓存 \(ratings.cachedCount) 部"
                : "MDBList · 就绪"
        }
    }

    private var hasAnySubtitleProvider: Bool {
        store.hasAssrtToken || store.hasOpenSubtitlesAPIKey || store.builtinPublicSubtitleEnabled
    }

    private var subtitleStatusColor: Color {
        if !hasAnySubtitleProvider { return Cinema.muted }
        if case .quotaCooldown = subtitleQueue.state { return Cinema.amber }
        if subtitleQueue.assrtCooldownUntil != nil || subtitleQueue.openSubtitlesCooldownUntil != nil {
            return Cinema.amber
        }
        return store.autoDownloadSubtitlesEnabled ? Cinema.online : Cinema.secondary
    }

    private var subtitleStatusTooltip: String {
        hasAnySubtitleProvider ? "字幕源已就绪" : "尚未配置字幕源"
    }

    private var subtitleSourceSummary: String {
        var active: [String] = []
        for kind in store.subtitleProviderOrder {
            switch kind {
            case .assrt where store.hasAssrtToken: active.append("伪射手")
            case .openSubtitles where store.hasOpenSubtitlesAPIKey: active.append("OpenSubtitles")
            case .builtinPublic where store.builtinPublicSubtitleEnabled: active.append("公共源")
            default: break
            }
        }
        if active.isEmpty {
            return "未配置字幕源（点击配置伪射手 / OpenSubtitles）"
        }
        return active.joined(separator: " → ")
    }

    private var subtitleStatsLine: String {
        switch subtitleQueue.state {
        case .running:
            return "扫描 \(subtitleQueue.scannedCount)/\(max(subtitleQueue.totalQueuedCount, 1)) · \(subtitleQueue.stats.compactSummary)"
        case .pausedForPlayback:
            return "播放中暂停 · \(subtitleQueue.stats.compactSummary)"
        case .quotaCooldown(let until):
            let formatted = until.formatted(date: .omitted, time: .shortened)
            return "全部受限冷却至 \(formatted) · \(subtitleQueue.stats.compactSummary)"
        case .missingCredentials:
            return "请先在「管理来源」配置字幕密钥或开启公共源"
        case .idle:
            if subtitleQueue.stats.totalProcessed > 0 {
                return subtitleQueue.stats.compactSummary
            }
            return "就绪 · 播放影片优先补齐缺失字幕"
        }
    }

    private var aiStatusColor: Color {
        let settings = store.aiTranslationSettings
        if settings.resolvedBaseURL == nil { return .red }
        if settings.preset.requiresAPIKey && !store.hasAITranslationAPIKey {
            return Cinema.muted
        }
        return settings.enabled ? Cinema.online : Cinema.secondary
    }

    private var aiStatusTooltip: String {
        store.canUseAITranslation ? "AI 翻译已就绪" : "AI 翻译未启用或未配置密钥"
    }

    private var aiSummary: String {
        let settings = store.aiTranslationSettings
        let keyNote = (settings.preset.requiresAPIKey && !store.hasAITranslationAPIKey) ? "未配置密钥" : "已就绪"
        let cacheNote = store.aiTranslationCacheBytes > 0 ? " · 缓存 \(store.aiTranslationCacheLabel)" : ""
        return "\(settings.summaryLabel) · \(keyNote)\(cacheNote)"
    }

    // MARK: - Shared Card Building Blocks

    private func overviewCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .background(Cinema.surface.opacity(0.85), in: RoundedRectangle(cornerRadius: Cinema.radiusLG, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Cinema.radiusLG, style: .continuous)
                .strokeBorder(Cinema.cardBorder(0.08), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private var dividerLine: some View {
        Rectangle()
            .fill(Cinema.cardBorder(0.06))
            .frame(height: 1)
            .padding(.horizontal, 14)
    }

    private func statusDot(color: Color, tooltip: String) -> some View {
        Circle()
            .fill(color)
            .frame(width: 6, height: 6)
            .help(tooltip)
    }

    private func manageSourcesButton(label: String, section: ProviderSheetSection) -> some View {
        Button {
            sheetState.initialSection = section
            sheetState.presentingSheet = true
        } label: {
            HStack(spacing: 3) {
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(Cinema.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Cinema.tonalFill, in: Capsule())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel("\(label)设置")
    }

    private func actionPill(_ title: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Cinema.text)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(Cinema.ink(0.08), in: Capsule())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .accessibilityLabel(title)
    }

    private func obsidianToggle(label: String, isOn: Binding<Bool>) -> some View {
        Button {
            if reduceMotion {
                isOn.wrappedValue.toggle()
            } else {
                withAnimation(.easeOut(duration: 0.16)) {
                    isOn.wrappedValue.toggle()
                }
            }
        } label: {
            Capsule()
                .fill(isOn.wrappedValue ? Cinema.primaryFill : Cinema.ink(0.16))
                .frame(width: 36, height: 20)
                .overlay(alignment: isOn.wrappedValue ? .trailing : .leading) {
                    Circle()
                        .fill(isOn.wrappedValue ? Cinema.primaryText : Cinema.surface)
                        .frame(width: 16, height: 16)
                        .padding(2)
                        .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                }
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(label)
        .accessibilityValue(isOn.wrappedValue ? "已开启" : "已关闭")
        .accessibilityAddTraits(.isButton)
    }
}
#endif

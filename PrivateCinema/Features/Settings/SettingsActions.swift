#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers
extension VesperSettings {

    func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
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

    var cardDivider: some View {
        Rectangle()
            .fill(Cinema.cardBorder(0.06))
            .frame(height: 1)
            .padding(.horizontal, 14)
    }

    func settingsRow<Trailing: View>(
        title: String,
        subtitle: String? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Cinema.text)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(Cinema.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 10)
            trailing()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, subtitle == nil ? 12 : 13)
    }

    func pillButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Cinema.text)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Cinema.ink(0.08), in: Capsule())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }

    func obsidianToggle(label: String, isOn: Binding<Bool>) -> some View {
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
                        .fill(isOn.wrappedValue ? Cinema.primaryText : Color.white)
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

    // MARK: - Actions

    func reconnectServer() {
        guard !state.reconnecting else { return }
        if store.demo {
            store.setDemo(false)
        }
        state.reconnecting = true
        state.message = nil
        Task {
            defer { state.reconnecting = false }
            await store.restore()
            if store.connected {
                state.message = "已重新连接服务器。"
            } else if store.showingOfflineCache {
                state.message = "服务器当前不可达，已保持离线缓存模式。"
            }
        }
    }

    static let cacheDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    func probeAlternate(_ address: URL) {
        state.probing = true
        state.alternateLatency = nil
        Task {
            defer { state.probing = false }
            if let ms = await store.probeLatency(for: address) {
                state.alternateLatency = ms
                state.message = "备用节点测速正常：\(ms) ms。"
            } else {
                state.message = "备用节点当前不可达。"
            }
        }
    }

    func clearOfflineAndArtworkCache() {
        guard !state.clearingCache else { return }
        state.clearingCache = true
        Task {
            defer { state.clearingCache = false }
            player.cachedSubtitleTask?.cancel()
            await store.clearCaches()
            state.message = "已清除封面、详情、演职员、离线目录与字幕缓存。"
        }
    }

    func exportConfiguration() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Vesper.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(VesperConfiguration(
                version: VesperConfiguration.currentVersion,
                policy: store.policy,
                pauseOnAudioOutputChange: player.pauseOnAudioOutputChange,
                autoPlayNextEpisode: player.autoPlayNextEpisode,
                autoSkipIntro: player.autoSkipIntro,
                skipOutroToNext: player.skipOutroToNext,
                playbackBufferMB: player.playbackBufferMB,
                skipIntroEnabled: player.skipIntroEnabled,
                hdrPassthrough: player.hdrPassthrough,
                dolbyVisionMode: player.dolbyVisionMode,
                subtitleScale: player.subtitleScale,
                subtitlePosition: player.subtitlePosition,
                subtitleFont: player.subtitleFont,
                preserveSubtitleStyle: player.preserveSubtitleStyle,
                subtitleStylePreset: player.subtitleStylePreset,
                subtitleHDRComfort: player.subtitleHDRComfort,
                subtitleUseMargins: player.subtitleUseMargins,
                bitmapSubtitleSoften: player.bitmapSubtitleSoften,
                bitmapSubtitleGrayscale: player.bitmapSubtitleGrayscale,
                bilingualSubtitleLayout: player.bilingualSubtitleLayout,
                autoBilingualSubtitles: player.autoBilingualSubtitles,
                appearanceMode: store.appearanceMode,
                useVibrancy: store.useVibrancy,
                backgroundCacheEnabled: store.backgroundCacheEnabled,
                onlineSubtitleSearchEnabled: store.onlineSubtitleSearchEnabled,
                tmdbAutoEnrichmentEnabled: store.tmdbAutoEnrichmentEnabled,
                externalRatingsEnabled: store.externalRatingsEnabled,
                autoDownloadSubtitlesEnabled: store.autoDownloadSubtitlesEnabled,
                builtinPublicSubtitleEnabled: store.builtinPublicSubtitleEnabled,
                subtitleProviderOrder: store.subtitleProviderOrder,
                aiTranslationSettings: store.aiTranslationSettings
            )).write(to: url, options: .atomic)
            state.message = "已导出配置。"
        } catch { state.message = error.localizedDescription }
    }

    func importConfiguration() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let configuration = try VesperConfiguration.decode(from: Data(contentsOf: url))
            store.policy = configuration.policy
            player.pauseOnAudioOutputChange = configuration.pauseOnAudioOutputChange
            player.autoPlayNextEpisode = configuration.autoPlayNextEpisode
            player.autoSkipIntro = configuration.autoSkipIntro
            player.skipOutroToNext = configuration.skipOutroToNext
            player.playbackBufferMB = configuration.playbackBufferMB
            player.skipIntroEnabled = configuration.skipIntroEnabled
            player.hdrPassthrough = configuration.hdrPassthrough
            player.dolbyVisionMode = configuration.dolbyVisionMode
            player.subtitleScale = configuration.subtitleScale
            player.subtitlePosition = configuration.subtitlePosition
            player.subtitleFont = configuration.subtitleFont
            player.preserveSubtitleStyle = configuration.preserveSubtitleStyle
            player.subtitleStylePreset = configuration.subtitleStylePreset
            player.subtitleHDRComfort = configuration.subtitleHDRComfort
            player.subtitleUseMargins = configuration.subtitleUseMargins
            player.bitmapSubtitleSoften = configuration.bitmapSubtitleSoften
            player.bitmapSubtitleGrayscale = configuration.bitmapSubtitleGrayscale
            player.bilingualSubtitleLayout = configuration.bilingualSubtitleLayout
            player.autoBilingualSubtitles = configuration.autoBilingualSubtitles
            store.appearanceMode = configuration.appearanceMode
            store.useVibrancy = configuration.useVibrancy
            store.backgroundCacheEnabled = configuration.backgroundCacheEnabled
            store.onlineSubtitleSearchEnabled = configuration.onlineSubtitleSearchEnabled
            store.tmdbAutoEnrichmentEnabled = configuration.tmdbAutoEnrichmentEnabled
            store.externalRatingsEnabled = configuration.externalRatingsEnabled
            store.autoDownloadSubtitlesEnabled = configuration.autoDownloadSubtitlesEnabled
            store.builtinPublicSubtitleEnabled = configuration.builtinPublicSubtitleEnabled
            store.subtitleProviderOrder = configuration.subtitleProviderOrder
            store.aiTranslationSettings = configuration.aiTranslationSettings
            state.message = "已导入配置。"
        } catch { state.message = "无法读取配置。\(error.localizedDescription)" }
    }

    func exportLogs() {
        Task {
            let text = await player.diagnosticsReportText()
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.plainText]
            panel.nameFieldStringValue = "Vesper-Diagnostics.log"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
                state.message = "已导出脱敏日志。"
            } catch { state.message = error.localizedDescription }
        }
    }
}
#endif

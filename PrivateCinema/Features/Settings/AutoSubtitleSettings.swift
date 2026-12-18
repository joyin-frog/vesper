#if os(macOS)
import SwiftUI

/// Unified subtitle services & full-library auto-download card in the "媒体" settings tab.
/// Configuring either OpenSubtitles or Assrt automatically enables in-player subtitle search.
struct AutoSubtitleSettings: View {
    @ObservedObject var store: VesperStore
    @ObservedObject private var queue = AutoSubtitleQueue.shared
    @StateObject private var openSubtitlesModel = ServiceCredentialModel(
        read: { await OpenSubtitlesCredentials.readAPIKey() },
        write: { try await OpenSubtitlesCredentials.writeAPIKey($0) },
        verify: { raw in
            await OpenSubtitlesClient(apiKey: raw).verify()
        }
    )
    @StateObject private var assrtModel = ServiceCredentialModel(
        read: { await AssrtCredentials.readToken() },
        write: { try await AssrtCredentials.writeToken($0) },
        verify: { raw in
            guard let client = try? AssrtClient(token: raw) else { return .invalid }
            return await client.verify()
        }
    )
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("自动下载缺失字幕")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Cinema.text)
                Spacer(minLength: 10)
                toggleButton
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            cardDivider

            ServiceKeyRow(
                title: "OpenSubtitles",
                placeholder: "粘贴在 OpenSubtitles 官网获取的 API Key",
                model: openSubtitlesModel
            ) { hasKey in
                store.hasOpenSubtitlesAPIKey = hasKey
                store.onlineSubtitleSearchEnabled = hasKey
                store.syncAutomationCoordinators()
                if hasKey && store.autoDownloadSubtitlesEnabled {
                    store.scheduleAutoSubtitleQueue()
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .task {
                await openSubtitlesModel.refresh()
                let hasKey = openSubtitlesModel.maskedKey != nil
                store.hasOpenSubtitlesAPIKey = hasKey
                if hasKey { store.onlineSubtitleSearchEnabled = true }
                store.syncAutomationCoordinators()
            }

            cardDivider

            ServiceKeyRow(
                title: "伪射手",
                placeholder: "粘贴在伪射手官网获取的 Token",
                model: assrtModel
            ) { hasKey in
                store.hasAssrtToken = hasKey
                store.syncAutomationCoordinators()
                if hasKey && store.autoDownloadSubtitlesEnabled {
                    store.scheduleAutoSubtitleQueue()
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .task {
                await assrtModel.refresh()
                store.hasAssrtToken = assrtModel.maskedKey != nil
                store.syncAutomationCoordinators()
            }

            if store.autoDownloadSubtitlesEnabled {
                cardDivider
                HStack(spacing: 8) {
                    Text(queueSummary)
                        .font(.system(size: 11))
                        .foregroundStyle(Cinema.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button {
                        store.scheduleAutoSubtitleQueue(forceResetNegative: true)
                    } label: {
                        Text(queue.state == .running ? "扫描中…" : "立即扫描")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Cinema.text)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(Cinema.ink(0.09), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .disabled(!hasAnyProvider || !store.connected || store.demo || queue.state == .running)
                    .opacity(!hasAnyProvider || !store.connected || store.demo ? 0.45 : 1)
                }
                .padding(14)
            }
        }
        .background(Cinema.surface.opacity(0.85), in: RoundedRectangle(cornerRadius: Cinema.radiusLG, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Cinema.radiusLG, style: .continuous)
                .strokeBorder(Cinema.cardBorder(0.08), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private var cardDivider: some View {
        Rectangle()
            .fill(Cinema.cardBorder(0.06))
            .frame(height: 1)
            .padding(.horizontal, 14)
    }

    private var hasAnyProvider: Bool {
        store.hasOpenSubtitlesAPIKey || store.hasAssrtToken
    }

    private var queueSummary: String {
        switch queue.state {
        case .running:
            return "正在补齐（\(queue.scannedCount)/\(queue.totalQueuedCount)）· 已下载 \(queue.downloadedCount) 条"
        case .pausedForPlayback:
            return "播放中已暂停后台队列 · 已下载 \(queue.downloadedCount) 条"
        case .missingCredentials:
            return "填写任意一个字幕源 Key 后自动开始"
        case .quotaCooldown(let until):
            return "已达今日配额，将在 \(until.formatted(date: .omitted, time: .shortened)) 后自动继续"
        case .idle:
            return queue.downloadedCount > 0 ? "已自动补齐 \(queue.downloadedCount) 条缺失字幕" : "就绪"
        }
    }

    private var toggleButton: some View {
        Button {
            if reduceMotion {
                store.autoDownloadSubtitlesEnabled.toggle()
            } else {
                withAnimation(.easeOut(duration: 0.16)) {
                    store.autoDownloadSubtitlesEnabled.toggle()
                }
            }
            if store.autoDownloadSubtitlesEnabled && !hasAnyProvider {
                assrtModel.beginAdding()
            }
        } label: {
            Capsule()
                .fill(store.autoDownloadSubtitlesEnabled ? Cinema.primaryFill : Cinema.ink(0.16))
                .frame(width: 36, height: 20)
                .overlay(alignment: store.autoDownloadSubtitlesEnabled ? .trailing : .leading) {
                    Circle()
                        .fill(store.autoDownloadSubtitlesEnabled ? Cinema.primaryText : Color.white)
                        .frame(width: 16, height: 16)
                        .padding(2)
                        .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                }
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel("自动下载缺失字幕")
        .accessibilityValue(store.autoDownloadSubtitlesEnabled ? "已开启" : "已关闭")
        .accessibilityAddTraits(.isButton)
    }
}
#endif

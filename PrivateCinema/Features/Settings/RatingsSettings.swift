import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ExternalRatingsSettings: View {
    @ObservedObject var store: VesperStore
    @ObservedObject private var coordinator = ExternalRatingsCoordinator.shared
    @StateObject private var keyModel = ServiceCredentialModel(
        read: { await MDBListCredentials.readCredential() },
        write: { try await MDBListCredentials.writeCredential($0) },
        verify: { raw in await MDBListClient.validateCredential(raw) }
    )
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("外部多平台评分")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Cinema.text)
                Spacer(minLength: 10)
                toggleButton
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            cardDivider

            ServiceKeyRow(
                title: "MDBList",
                placeholder: "粘贴在 MDBList 获取的 API Key",
                model: keyModel
            ) { hasKey in
                store.hasMDBListAPIKey = hasKey
                if hasKey && !store.externalRatingsEnabled {
                    store.externalRatingsEnabled = true
                }
                store.syncAutomationCoordinators()
                if hasKey && store.externalRatingsEnabled {
                    store.scheduleExternalRatingsScan()
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .task {
                await keyModel.refresh()
                store.hasMDBListAPIKey = keyModel.maskedKey != nil
                store.syncAutomationCoordinators()
            }

            if store.externalRatingsEnabled {
                cardDivider
                HStack(spacing: 8) {
                    Text(statusSummary)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Cinema.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    if coordinator.cachedCount > 0 {
                        Button {
                            Task { await coordinator.clearCacheForActiveAccount() }
                        } label: {
                            Text("清空")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Cinema.secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Cinema.ink(0.07), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .accessibilityLabel("清空外部评分缓存")
                    }
                    Button {
                        store.scheduleExternalRatingsScan(forceRetryNotFound: true)
                    } label: {
                        Text(coordinator.status == .scanning ? "扫描中…" : "立即扫描")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Cinema.text)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(Cinema.ink(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .disabled(coordinator.status == .scanning || !store.hasMDBListAPIKey)
                    .accessibilityLabel("立即扫描外部评分")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
        .modifier(TonalPanel(radius: Cinema.radiusLG, color: Cinema.surface))
    }

    private var statusSummary: String {
        switch coordinator.status {
        case .scanning:
            return "正在批量同步评分（\(coordinator.scannedCount)/\(max(coordinator.totalPendingCount, 1))）…"
        case .pausedForPlayback:
            return "播放中已暂停（已缓存 \(coordinator.cachedCount) 部）"
        case .missingCredential:
            return "填写 MDBList API Key 后即可批量同步"
        case .rateLimited:
            return "今日额度已达上限（已缓存 \(coordinator.cachedCount) 部）"
        case .failed(let msg):
            return msg
        case .idle:
            return coordinator.cachedCount > 0
                ? "已缓存 \(coordinator.cachedCount) 部影片评分"
                : "等待后台批量同步"
        }
    }

    private var cardDivider: some View {
        Rectangle()
            .fill(Cinema.sidebarDivider)
            .frame(height: 1)
            .padding(.leading, 14)
    }

    private var toggleButton: some View {
        Button {
            if reduceMotion {
                store.externalRatingsEnabled.toggle()
            } else {
                withAnimation(.easeOut(duration: 0.16)) {
                    store.externalRatingsEnabled.toggle()
                }
            }
            if store.externalRatingsEnabled && keyModel.maskedKey == nil {
                keyModel.beginAdding()
            }
        } label: {
            Capsule()
                .fill(store.externalRatingsEnabled ? Cinema.primaryFill : Cinema.ink(0.16))
                .frame(width: 34, height: 20)
                .overlay(alignment: store.externalRatingsEnabled ? .trailing : .leading) {
                    Circle()
                        .fill(store.externalRatingsEnabled ? Cinema.primaryText : Cinema.surface)
                        .frame(width: 14, height: 14)
                        .padding(3)
                        .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel("外部多平台评分")
        .accessibilityValue(store.externalRatingsEnabled ? "已开启" : "已关闭")
    }
}

struct PersonalRatingsBackupSettings: View {
    @ObservedObject private var personalRatings = PersonalRatingStore.shared
    let onMessage: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("个人评分与观影感想")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Cinema.text)
                    Text("已记录 \(personalRatings.activeRecordCount) 条 · 独立存储，清缓存不删除")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Cinema.secondary)
                }

                Spacer(minLength: 10)

                HStack(spacing: 6) {
                    actionPill("导出 JSON", label: "导出个人评分 JSON 备份") {
                        exportJSON()
                    }
                    actionPill("导出日记", label: "导出 Markdown 观影日记") {
                        exportMarkdown()
                    }
                    actionPill("导入", label: "导入个人评分 JSON 备份") {
                        importJSON()
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .modifier(TonalPanel(radius: Cinema.radiusLG, color: Cinema.surface))
    }

    private func actionPill(_ title: String, label: String, action: @escaping () -> Void) -> some View {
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
        .accessibilityLabel(label)
    }

    private func exportJSON() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "vesper-ratings-backup.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try personalRatings.exportJSON()
            try data.write(to: url, options: .atomic)
            onMessage("已导出 \(personalRatings.activeRecordCount) 条个人评分记录。")
        } catch {
            onMessage("导出失败：\(error.localizedDescription)")
        }
    }

    private func exportMarkdown() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "vesper-diary.md"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let markdown = personalRatings.exportMarkdown()
            try Data(markdown.utf8).write(to: url, options: .atomic)
            onMessage("已导出观影手记。")
        } catch {
            onMessage("导出失败：\(error.localizedDescription)")
        }
    }

    private func importJSON() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let count = try personalRatings.importJSON(Data(contentsOf: url))
            onMessage("已导入并合并 \(count) 条个人评分记录。")
        } catch {
            onMessage("无法导入评分备份：\(error.localizedDescription)")
        }
    }
}

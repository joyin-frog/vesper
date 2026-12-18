#if os(macOS)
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
#endif

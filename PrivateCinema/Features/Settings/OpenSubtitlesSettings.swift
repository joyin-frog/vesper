import SwiftUI

struct OpenSubtitlesSettings: View {
    @ObservedObject var store: VesperStore
    @StateObject private var form = OpenSubtitlesForm()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("OpenSubtitles 在线字幕搜索")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Cinema.text)
                    Text("开启并填写 OpenSubtitles.com 免费 API Key 后，播放栏字幕弹窗将显示「在线搜索字幕…」入口")
                        .font(.system(size: 11))
                        .foregroundStyle(Cinema.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 10)
                toggleButton
            }
            .padding(14)

            if store.onlineSubtitleSearchEnabled {
                Rectangle()
                    .fill(Cinema.cardBorder(0.06))
                    .frame(height: 1)
                    .padding(.horizontal, 14)

                VStack(alignment: .leading, spacing: 10) {
                    if let maskedKey = form.maskedKey {
                        HStack(spacing: 8) {
                            HStack(spacing: 8) {
                                Image(systemName: "key.fill")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Cinema.online)
                                Text(maskedKey)
                                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                                    .foregroundStyle(Cinema.text)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text("钥匙串")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(Cinema.secondary)
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(Cinema.tonalFill, in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous)
                                    .strokeBorder(Cinema.cardBorder(0.08), lineWidth: Cinema.hairlineWidth)
                                    .allowsHitTesting(false)
                            }

                            Button {
                                Task {
                                    await form.clear()
                                    store.hasOpenSubtitlesAPIKey = form.maskedKey != nil
                                }
                            } label: {
                                Image(systemName: "minus")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Cinema.ink(0.82))
                                    .frame(width: 30, height: 30)
                                    .background(Cinema.ink(0.08), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .disabled(form.busy)
                            .help("移除 API Key")
                            .accessibilityLabel("移除 OpenSubtitles API Key")
                        }
                    } else if form.adding {
                        HStack(spacing: 8) {
                            SecureField("输入个人 OpenSubtitles API Key", text: $form.apiKey)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(Cinema.text)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .background(Cinema.tonalFill, in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous)
                                        .strokeBorder(Cinema.cardBorder(0.14), lineWidth: Cinema.hairlineWidth)
                                        .allowsHitTesting(false)
                                }
                                .accessibilityLabel("OpenSubtitles API Key")
                                .onSubmit {
                                    if !form.trimmedInput.isEmpty {
                                        Task {
                                            await form.saveKey()
                                            store.hasOpenSubtitlesAPIKey = form.maskedKey != nil
                                        }
                                    }
                                }

                            Button {
                                Task {
                                    await form.saveKey()
                                    store.hasOpenSubtitlesAPIKey = form.maskedKey != nil
                                }
                            } label: {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(Cinema.primaryText)
                                    .frame(width: 30, height: 30)
                                    .background(Cinema.primaryFill, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .opacity(form.trimmedInput.isEmpty || form.busy ? 0.35 : 1)
                            .disabled(form.trimmedInput.isEmpty || form.busy)
                            .help("保存 API Key")
                            .accessibilityLabel("保存 API Key")

                            Button {
                                form.cancelAdding()
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Cinema.ink(0.75))
                                    .frame(width: 30, height: 30)
                                    .background(Cinema.ink(0.08), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .help("取消")
                            .accessibilityLabel("取消添加 API Key")
                        }
                    } else {
                        HStack(spacing: 10) {
                            Text("尚未配置 OpenSubtitles.com API Key（凭证仅保存在系统钥匙串）")
                                .font(.system(size: 11))
                                .foregroundStyle(Cinema.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            if let portalURL = URL(string: "https://www.opensubtitles.com/consumers") {
                                Link("申请 Key ↗", destination: portalURL)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Cinema.secondary)
                                    .help("打开 OpenSubtitles.com API Key 申请页面")
                            }
                            Button {
                                form.beginAdding()
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Cinema.primaryText)
                                    .frame(width: 30, height: 30)
                                    .background(Cinema.primaryFill, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .disabled(form.busy)
                            .help("添加 API Key")
                            .accessibilityLabel("添加 OpenSubtitles API Key")
                        }
                    }

                    if form.busy || form.message != nil {
                        HStack(spacing: 6) {
                            if form.busy { ProgressView().controlSize(.small) }
                            if let message = form.message {
                                Text(message)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Cinema.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(14)
                .task {
                    await form.refresh()
                    store.hasOpenSubtitlesAPIKey = form.maskedKey != nil
                }
            }
        }
        .background(Cinema.surface.opacity(0.85), in: RoundedRectangle(cornerRadius: Cinema.radiusLG, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Cinema.radiusLG, style: .continuous)
                .strokeBorder(Cinema.cardBorder(0.08), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .onDisappear { form.clearInput() }
    }

    private var toggleButton: some View {
        Button {
            if reduceMotion {
                store.onlineSubtitleSearchEnabled.toggle()
            } else {
                withAnimation(.easeOut(duration: 0.16)) {
                    store.onlineSubtitleSearchEnabled.toggle()
                }
            }
        } label: {
            Capsule()
                .fill(store.onlineSubtitleSearchEnabled ? Cinema.primaryFill : Cinema.ink(0.16))
                .frame(width: 36, height: 20)
                .overlay(alignment: store.onlineSubtitleSearchEnabled ? .trailing : .leading) {
                    Circle()
                        .fill(store.onlineSubtitleSearchEnabled ? Cinema.primaryText : Color.white)
                        .frame(width: 16, height: 16)
                        .padding(2)
                        .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                }
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel("开启在线字幕搜索")
        .accessibilityValue(store.onlineSubtitleSearchEnabled ? "已开启" : "已关闭")
        .accessibilityAddTraits(.isButton)
    }
}

@MainActor final class OpenSubtitlesForm: ObservableObject {
    @Published var apiKey = ""
    @Published var maskedKey: String?
    @Published var adding = false
    @Published var busy = false
    @Published var message: String?

    var trimmedInput: String { apiKey.trimmingCharacters(in: .whitespacesAndNewlines) }

    nonisolated static func mask(_ key: String) -> String {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 10 else { return "••••••••••••" }
        return "\(trimmed.prefix(4))••••••••\(trimmed.suffix(4))"
    }

    func refresh() async {
        if let raw = await OpenSubtitlesCredentials.readAPIKey(), !raw.isEmpty {
            maskedKey = Self.mask(raw)
            adding = false
        } else {
            maskedKey = nil
        }
    }

    func beginAdding() {
        message = nil
        apiKey = ""
        adding = true
    }

    func cancelAdding() {
        apiKey = ""
        adding = false
    }

    func saveKey() async {
        guard !busy, !trimmedInput.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            try await OpenSubtitlesCredentials.writeAPIKey(trimmedInput)
            apiKey = ""
            adding = false
            await refresh()
            message = "已保存到钥匙串。"
        } catch {
            message = error.localizedDescription
        }
    }

    func clear() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await OpenSubtitlesCredentials.writeAPIKey("")
            apiKey = ""
            adding = false
            maskedKey = nil
            message = "已移除 API Key。"
        } catch {
            message = error.localizedDescription
        }
    }

    func clearInput() {
        apiKey = ""
        adding = false
    }
}

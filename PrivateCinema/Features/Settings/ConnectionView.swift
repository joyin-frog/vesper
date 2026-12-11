import AppKit
import SwiftUI

struct ConnectionView: View {
    @ObservedObject var store: VesperStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var form = ConnectionForm()

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                Image("BrandMark")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("连接 Jellyfin")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Cinema.text)
                    Text("连接后可浏览你的片库和观看记录。")
                        .font(.system(size: 12))
                        .foregroundStyle(Cinema.secondary)
                }
                Spacer()
            }

            VStack(spacing: 12) {
                obsidianField("服务器地址", placeholder: "https://jellyfin.example.com", text: $form.address)
                obsidianField("备用地址", placeholder: "可选，必须指向同一服务器", text: $form.alternate)
                obsidianField("用户名", placeholder: "Jellyfin 用户名", text: $form.username)
                obsidianSecureField("密码", placeholder: "密码（可留空）", text: $form.password)
            }
            .disabled(form.loading)
            .opacity(form.loading ? 0.6 : 1)

            if let code = form.code {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Text("Quick Connect · \(code)")
                            .font(.system(size: 18, weight: .bold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(Cinema.text)
                            .textSelection(.enabled)
                        Spacer()
                        Button(form.copiedCode ? "已复制" : "复制") {
                            copyQuickConnectCode(code)
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Cinema.text)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.10), in: Capsule())

                        Button("取消等待") {
                            cancelQuickConnect()
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Cinema.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.06), in: Capsule())
                    }
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.75)
                        Text("在已登录的 Jellyfin 客户端输入此代码完成授权，正在等待确认…")
                            .font(.system(size: 11))
                            .foregroundStyle(Cinema.secondary)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(TonalPanel(radius: Cinema.radiusMD, color: Cinema.tonalFill))
            }

            if let error = form.error {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(Cinema.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                Button("取消") { dismiss() }
                    .buttonStyle(CinemaButtonStyle())
                    .focusEffectDisabled()
                    .keyboardShortcut(.cancelAction)

                Spacer()

                if form.loading {
                    ProgressView()
                        .controlSize(.small)
                }

                Button("Quick Connect") { startQuickConnect() }
                    .buttonStyle(CinemaButtonStyle())
                    .focusEffectDisabled()
                    .disabled(form.loading || form.address.isEmpty)
                    .opacity(form.loading || form.address.isEmpty ? 0.40 : 1)

                Button("登录") { signIn() }
                    .buttonStyle(CinemaButtonStyle(primary: true))
                    .focusEffectDisabled()
                    .keyboardShortcut(.defaultAction)
                    .disabled(form.loading || form.address.isEmpty || form.username.isEmpty)
                    .opacity(form.loading || form.address.isEmpty || form.username.isEmpty ? 0.40 : 1)
            }
            .padding(.top, 2)
        }
        .padding(24)
        .frame(width: 490)
        .foregroundStyle(Cinema.text)
        .background(Cinema.popover)
        .onAppear {
            if let session = store.session {
                form.address = session.address.absoluteString
                form.alternate = session.alternateAddress?.absoluteString ?? ""
                form.username = session.userName
            }
        }
        .onDisappear { form.task?.cancel() }
    }

    private func obsidianField(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Cinema.secondary)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(Cinema.text)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Cinema.tonalFill, in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous)
                        .strokeBorder(Cinema.specularHighlight, lineWidth: Cinema.hairlineWidth)
                        .allowsHitTesting(false)
                }
        }
    }

    private func obsidianSecureField(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Cinema.secondary)
            SecureField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(Cinema.text)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Cinema.tonalFill, in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous)
                        .strokeBorder(Cinema.specularHighlight, lineWidth: Cinema.hairlineWidth)
                        .allowsHitTesting(false)
                }
        }
    }

    private func signIn() {
        form.loading = true
        form.error = nil
        form.code = nil
        form.task = Task {
            defer { form.loading = false }
            do {
                try await store.signIn(address: form.address, alternate: form.alternate, username: form.username, password: form.password)
                form.password = ""
                dismiss()
            } catch {
                if !Task.isCancelled { form.error = error.localizedDescription }
            }
        }
    }

    private func copyQuickConnectCode(_ code: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code, forType: .string)
        form.copiedCode = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            form.copiedCode = false
        }
    }

    private func cancelQuickConnect() {
        form.task?.cancel()
        form.task = nil
        form.code = nil
        form.loading = false
    }

    private func startQuickConnect() {
        form.loading = true
        form.error = nil
        form.copiedCode = false
        form.task = Task {
            defer { form.loading = false; form.code = nil }
            do {
                let trimmedAlternate = form.alternate.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedAlternate.isEmpty {
                    _ = try JellyfinClient.parseAddress(trimmedAlternate)
                }
                let client = try store.publicClient(address: form.address)
                _ = try await client.serverInfo()
                let quick = try await client.initiateQuickConnect()
                form.code = quick.code
                for _ in 0..<60 {
                    try await Task.sleep(for: .seconds(2))
                    if try await client.quickConnectStatus(secret: quick.secret).authenticated == true {
                        try await store.finishQuickConnect(client: client, alternate: form.alternate, secret: quick.secret)
                        dismiss()
                        return
                    }
                }
                form.error = "授权等待超时，请重新发起 Quick Connect。"
            } catch {
                if !Task.isCancelled { form.error = error.localizedDescription }
            }
        }
    }
}

@MainActor private final class ConnectionForm: ObservableObject {
    @Published var address = ""
    @Published var alternate = ""
    @Published var username = ""
    @Published var password = ""
    @Published var code: String?
    @Published var copiedCode = false
    @Published var error: String?
    @Published var loading = false
    var task: Task<Void, Never>?
}

import SwiftUI

#if os(macOS)
/// Reusable Keychain credential row with silent green / red / amber health indicator.
/// Zero outbound URLs and zero noisy status banners.
struct ServiceKeyRow: View {
    let title: String
    let placeholder: String
    @ObservedObject var model: ServiceCredentialModel
    let onChanged: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let masked = model.maskedKey {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Cinema.text)
                    Spacer(minLength: 10)
                    HStack(spacing: 7) {
                        statusIndicator
                        Text(masked)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(Cinema.text)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Cinema.tonalFill, in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(Cinema.cardBorder(0.08), lineWidth: Cinema.hairlineWidth)
                            .allowsHitTesting(false)
                    }
                    .help(model.health.tooltip)

                    Button {
                        Task {
                            await model.clear()
                            onChanged(model.maskedKey != nil)
                        }
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Cinema.ink(0.78))
                            .frame(width: 28, height: 28)
                            .background(Cinema.ink(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .disabled(model.busy)
                    .help("移除 \(title)")
                    .accessibilityLabel("移除 \(title)")
                }
            } else if model.adding {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Cinema.text)
                    SecureField(placeholder, text: $model.rawInput)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Cinema.text)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(Cinema.tonalFill, in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous)
                                .strokeBorder(Cinema.cardBorder(0.14), lineWidth: Cinema.hairlineWidth)
                                .allowsHitTesting(false)
                        }
                        .accessibilityLabel(title)
                        .onSubmit {
                            if !model.trimmedInput.isEmpty { saveKey() }
                        }

                    Button(action: saveKey) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Cinema.primaryText)
                            .frame(width: 28, height: 28)
                            .background(Cinema.primaryFill, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .opacity(model.trimmedInput.isEmpty || model.busy ? 0.35 : 1)
                    .disabled(model.trimmedInput.isEmpty || model.busy)
                    .help("保存")
                    .accessibilityLabel("保存 \(title)")

                    Button {
                        model.cancelAdding()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Cinema.ink(0.75))
                            .frame(width: 28, height: 28)
                            .background(Cinema.ink(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .help("取消")
                    .accessibilityLabel("取消输入 \(title)")
                }
            } else {
                HStack(spacing: 10) {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Cinema.text)
                    Spacer(minLength: 10)
                    Button {
                        model.beginAdding()
                    } label: {
                        Text("配置")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Cinema.text)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(Cinema.ink(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .disabled(model.busy)
                    .accessibilityLabel("配置 \(title)")
                }
            }
        }
    }

    @ViewBuilder
    private var statusIndicator: some View {
        switch model.health {
        case .checking:
            ProgressView()
                .controlSize(.mini)
                .frame(width: 8, height: 8)
        case .valid:
            Circle()
                .fill(Cinema.online)
                .frame(width: 7, height: 7)
        case .invalid:
            Circle()
                .fill(Color.red.opacity(0.88))
                .frame(width: 7, height: 7)
        case .unreachable:
            Circle()
                .fill(Cinema.amber)
                .frame(width: 7, height: 7)
        case .unknown:
            Circle()
                .fill(Cinema.muted)
                .frame(width: 7, height: 7)
        }
    }

    private func saveKey() {
        Task {
            await model.saveAndVerify()
            onChanged(model.maskedKey != nil)
        }
    }
}
#endif

@MainActor final class ServiceCredentialModel: ObservableObject {
    @Published var rawInput = ""
    @Published var maskedKey: String?
    @Published var health: CredentialHealth = .unknown
    @Published var adding = false
    @Published var busy = false

    private let readKey: @Sendable () async -> String?
    private let writeKey: @Sendable (String) async throws -> Void
    private let verifyKey: @Sendable (String) async -> CredentialHealth

    init(
        read: @escaping @Sendable () async -> String?,
        write: @escaping @Sendable (String) async throws -> Void,
        verify: @escaping @Sendable (String) async -> CredentialHealth
    ) {
        self.readKey = read
        self.writeKey = write
        self.verifyKey = verify
    }

    var trimmedInput: String {
        rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func refresh(shouldVerify: Bool = true) async {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        if let raw = await readKey(), !raw.isEmpty {
            maskedKey = Self.mask(raw)
            adding = false
            if shouldVerify && health == .unknown {
                health = .checking
                health = await verifyKey(raw)
            }
        } else {
            maskedKey = nil
            health = .unknown
        }
    }

    func beginAdding() {
        rawInput = ""
        adding = true
    }

    func cancelAdding() {
        rawInput = ""
        adding = false
    }

    func saveAndVerify() async {
        let value = trimmedInput
        guard !value.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            try await writeKey(value)
            maskedKey = Self.mask(value)
            rawInput = ""
            adding = false
            health = .checking
            health = await verifyKey(value)
        } catch {
            health = .invalid
        }
    }

    func clear() async {
        busy = true
        defer { busy = false }
        try? await writeKey("")
        maskedKey = nil
        rawInput = ""
        adding = false
        health = .unknown
    }

    static func mask(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 8 else { return String(repeating: "•", count: max(trimmed.count, 4)) }
        return "\(trimmed.prefix(4))••••\(trimmed.suffix(4))"
    }
}

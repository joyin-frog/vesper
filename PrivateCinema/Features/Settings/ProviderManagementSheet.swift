#if os(macOS)
import SwiftUI

@MainActor
final class ProviderManagementSheetState: ObservableObject {
    @Published var selectedSection: ProviderSheetSection
    @Published var verifyingAI = false
    @Published var aiVerifyMessage: String?
    @Published var aiVerifySuccess: Bool?

    init(initialSection: ProviderSheetSection) {
        self.selectedSection = initialSection
    }
}

/// Layer 2 management sheet: unified provider health lights, Keychain credential rows,
/// subtitle source priority ordering, optional zero-key public fallback toggle, and AI model preset editor.
struct ProviderManagementSheet: View {
    @ObservedObject var store: VesperStore
    let onDismiss: () -> Void

    @StateObject private var sheetState: ProviderManagementSheetState
    @ObservedObject private var subtitleQueue = AutoSubtitleQueue.shared

    @StateObject private var tmdbModel = ServiceCredentialModel(
        read: { await TMDBCredentials.readCredential() },
        write: { try await TMDBCredentials.writeCredential($0) },
        verify: { raw in
            guard let client = try? TMDBClient(credential: raw) else { return .invalid }
            return await client.verify()
        }
    )
    @StateObject private var mdblistModel = ServiceCredentialModel(
        read: { await MDBListCredentials.readCredential() },
        write: { try await MDBListCredentials.writeCredential($0) },
        verify: { raw in await MDBListClient.validateCredential(raw) }
    )
    @StateObject private var assrtModel = ServiceCredentialModel(
        read: { await AssrtCredentials.readToken() },
        write: { try await AssrtCredentials.writeToken($0) },
        verify: { raw in
            guard let client = try? AssrtClient(token: raw) else { return .invalid }
            return await client.verify()
        }
    )
    @StateObject private var openSubtitlesModel = ServiceCredentialModel(
        read: { await OpenSubtitlesCredentials.readAPIKey() },
        write: { try await OpenSubtitlesCredentials.writeAPIKey($0) },
        verify: { raw in await OpenSubtitlesClient(apiKey: raw).verify() }
    )
    @StateObject private var aiKeyModel = ServiceCredentialModel(
        read: { await AITranslationCredentials.readAPIKey() },
        write: { try await AITranslationCredentials.writeAPIKey($0) },
        verify: { _ in .unknown }
    )

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(store: VesperStore, initialSection: ProviderSheetSection = .all, onDismiss: @escaping () -> Void) {
        self.store = store
        self.onDismiss = onDismiss
        _sheetState = StateObject(wrappedValue: ProviderManagementSheetState(initialSection: initialSection))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            sheetHeader
            Rectangle()
                .fill(Cinema.cardBorder(0.08))
                .frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if sheetState.selectedSection == .all || sheetState.selectedSection == .subtitles {
                        subtitleProvidersSection
                    }
                    if sheetState.selectedSection == .all || sheetState.selectedSection == .aiTranslation {
                        aiTranslationSection
                    }
                    if sheetState.selectedSection == .all || sheetState.selectedSection == .metadata {
                        metadataAndRatingsSection
                    }
                }
                .padding(18)
                .overlayVerticalScrollBar()
            }
        }
        .frame(width: 560, height: 540)
        .background(Cinema.background)
        .foregroundStyle(Cinema.text)
        .task {
            await tmdbModel.refresh()
            await mdblistModel.refresh()
            await assrtModel.refresh()
            await openSubtitlesModel.refresh()
            await aiKeyModel.refresh()
        }
    }

    // MARK: - Header

    private var sheetHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("管理扩展来源")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Cinema.text)
                Spacer()
                Button {
                    onDismiss()
                } label: {
                    Text("完成")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Cinema.primaryText)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Cinema.primaryFill, in: Capsule())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("完成管理来源")
            }

            HStack(spacing: 6) {
                ForEach(ProviderSheetSection.allCases) { section in
                    let active = sheetState.selectedSection == section
                    Button {
                        sheetState.selectedSection = section
                    } label: {
                        Text(section.title)
                            .font(.system(size: 11, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? Cinema.primaryText : Cinema.ink(0.74))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(active ? Cinema.primaryFill : Cinema.tonalFill, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .accessibilityLabel("筛选 \(section.title)")
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    // MARK: - Section 1: Subtitle Providers & Priority

    private var subtitleProvidersSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("字幕源与优先级")

            sheetCard {
                ForEach(Array(store.subtitleProviderOrder.enumerated()), id: \.element.id) { index, kind in
                    if index > 0 { cardDivider }
                    HStack(spacing: 10) {
                        Circle()
                            .fill(providerDotColor(for: kind))
                            .frame(width: 6, height: 6)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(index + 1). \(kind.displayName)")
                                .font(.system(size: 12, weight: .medium))
                                .monospacedDigit()
                            if let cooldownText = cooldownLabel(for: kind) {
                                Text(cooldownText)
                                    .font(.system(size: 10))
                                    .monospacedDigit()
                                    .foregroundStyle(Cinema.amber)
                            }
                        }
                        Spacer(minLength: 8)

                        if kind == .builtinPublic {
                            compactToggle(label: "内置公共源", isOn: $store.builtinPublicSubtitleEnabled)
                        }

                        HStack(spacing: 4) {
                            reorderButton(symbol: "chevron.up", disabled: index == 0, label: "上移 \(kind.displayName)") {
                                store.moveSubtitleProvider(from: index, to: index - 1)
                            }
                            reorderButton(symbol: "chevron.down", disabled: index == store.subtitleProviderOrder.count - 1, label: "下移 \(kind.displayName)") {
                                store.moveSubtitleProvider(from: index, to: index + 1)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }

                cardDivider

                ServiceKeyRow(
                    title: "伪射手 Token",
                    placeholder: "粘贴伪射手（Assrt）Token",
                    model: assrtModel
                ) { hasKey in
                    store.hasAssrtToken = hasKey
                    if hasKey { store.onlineSubtitleSearchEnabled = true }
                    store.syncAutomationCoordinators()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                cardDivider

                ServiceKeyRow(
                    title: "OpenSubtitles Key",
                    placeholder: "粘贴 OpenSubtitles API Key",
                    model: openSubtitlesModel
                ) { hasKey in
                    store.hasOpenSubtitlesAPIKey = hasKey
                    if hasKey { store.onlineSubtitleSearchEnabled = true }
                    store.syncAutomationCoordinators()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                if subtitleQueue.assrtCooldownUntil != nil || subtitleQueue.openSubtitlesCooldownUntil != nil {
                    cardDivider
                    HStack {
                        Text("部分来源处于限流冷却中")
                            .font(.system(size: 11))
                            .foregroundStyle(Cinema.amber)
                        Spacer()
                        Button {
                            Task { await subtitleQueue.resetCooldownsAndNegativeCache() }
                        } label: {
                            Text("重置冷却")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Cinema.text)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Cinema.ink(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .accessibilityLabel("重置字幕源冷却状态")
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
        }
    }

    // MARK: - Section 2: AI Subtitle Translation

    private var aiTranslationSection: some View {
        let presets = AITranslationPreset.availablePresets(for: store.capabilities)
        let currentSettings = store.aiTranslationSettings
        return VStack(alignment: .leading, spacing: 8) {
            sectionTitle("AI 字幕翻译（OpenAI Compatible）")

            sheetCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("服务预设")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Cinema.secondary)

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 106), spacing: 6)], alignment: .leading, spacing: 6) {
                        ForEach(presets) { preset in
                            let selected = currentSettings.preset == preset
                            Button {
                                var updated = store.aiTranslationSettings
                                updated.preset = preset
                                if preset != .custom {
                                    updated.customBaseURL = ""
                                }
                                updated.model = preset.defaultModel
                                store.aiTranslationSettings = updated
                                sheetState.aiVerifyMessage = nil
                                sheetState.aiVerifySuccess = nil
                            } label: {
                                Text(preset.displayName)
                                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? Cinema.primaryText : Cinema.ink(0.78))
                                    .frame(maxWidth: .infinity)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(selected ? Cinema.primaryFill : Cinema.tonalFill, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .accessibilityLabel("选择预设 \(preset.displayName)")
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                cardDivider

                HStack(spacing: 10) {
                    Text("模型名称")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 74, alignment: .leading)
                    TextField(
                        currentSettings.preset.defaultModel,
                        text: Binding(
                            get: { store.aiTranslationSettings.model },
                            set: { store.aiTranslationSettings.model = $0 }
                        )
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, design: .monospaced))
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Cinema.tonalFill, in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                    .accessibilityLabel("AI 模型名称")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                if currentSettings.preset == .custom || currentSettings.preset == .ollama || !currentSettings.customBaseURL.isEmpty {
                    cardDivider
                    HStack(spacing: 10) {
                        Text("Base URL")
                            .font(.system(size: 12, weight: .medium))
                            .frame(width: 74, alignment: .leading)
                        TextField(
                            currentSettings.preset == .ollama ? AITranslationPreset.ollama.defaultBaseURLString : "https://api.example.com/v1",
                            text: Binding(
                                get: { store.aiTranslationSettings.customBaseURL },
                                set: { store.aiTranslationSettings.customBaseURL = $0 }
                            )
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(Cinema.tonalFill, in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                        .accessibilityLabel("自定义 Base URL")
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }

                cardDivider

                HStack(spacing: 10) {
                    Text("目标语言")
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                    Picker(
                        "目标语言",
                        selection: Binding(
                            get: { store.aiTranslationSettings.resolvedTargetLanguage },
                            set: { store.aiTranslationSettings.targetLanguage = $0 }
                        )
                    ) {
                        ForEach(["简体中文", "繁體中文", "English", "日本語"], id: \.self) { lang in
                            Text(lang).tag(lang)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 120)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                if currentSettings.preset.requiresAPIKey {
                    cardDivider
                    ServiceKeyRow(
                        title: "API Key",
                        placeholder: "粘贴 \(currentSettings.preset.displayName) API Key",
                        model: aiKeyModel
                    ) { hasKey in
                        store.hasAITranslationAPIKey = hasKey
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }

                cardDivider

                HStack(spacing: 10) {
                    Text("缺失中文时允许 AI 自动翻译")
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                    compactToggle(
                        label: "缺失中文时允许 AI 自动翻译",
                        isOn: Binding(
                            get: { store.aiTranslationSettings.autoFallbackWhenMissingChinese },
                            set: { store.aiTranslationSettings.autoFallbackWhenMissingChinese = $0 }
                        )
                    )
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                cardDivider

                HStack(spacing: 10) {
                    if let message = sheetState.aiVerifyMessage {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(sheetState.aiVerifySuccess == true ? Cinema.online : Color.red)
                                .frame(width: 6, height: 6)
                            Text(message)
                                .font(.system(size: 11))
                                .foregroundStyle(Cinema.secondary)
                                .lineLimit(1)
                        }
                    } else {
                        Text("缓存：\(store.aiTranslationCacheLabel)")
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(Cinema.secondary)
                    }
                    Spacer()
                    Button {
                        verifyAITranslator()
                    } label: {
                        Text(sheetState.verifyingAI ? "测试中…" : "测试连通性")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Cinema.text)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(Cinema.ink(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .disabled(sheetState.verifyingAI)
                    .accessibilityLabel("测试 AI 翻译连通性")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
    }

    // MARK: - Section 3: Metadata & External Ratings

    private var metadataAndRatingsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("元数据与评分源")

            sheetCard {
                ServiceKeyRow(
                    title: "TMDB",
                    placeholder: "粘贴 TMDB API Key 或 Read Access Token",
                    model: tmdbModel
                ) { hasKey in
                    store.hasTMDBCredential = hasKey
                    store.syncAutomationCoordinators()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                cardDivider

                ServiceKeyRow(
                    title: "MDBList",
                    placeholder: "粘贴 MDBList API Key",
                    model: mdblistModel
                ) { hasKey in
                    store.hasMDBListAPIKey = hasKey
                    store.syncAutomationCoordinators()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
    }

    // MARK: - Helpers

    private func verifyAITranslator() {
        guard !sheetState.verifyingAI else { return }
        sheetState.verifyingAI = true
        sheetState.aiVerifyMessage = nil
        let settings = store.aiTranslationSettings
        Task {
            defer { sheetState.verifyingAI = false }
            let translator = OpenAICompatibleTranslator(settings: settings)
            let health = await translator.verify()
            switch health {
            case .ready:
                sheetState.aiVerifySuccess = true
                sheetState.aiVerifyMessage = "连通性正常（\(settings.summaryLabel)）"
            case .unconfigured:
                sheetState.aiVerifySuccess = false
                sheetState.aiVerifyMessage = "请先填写 API Key"
            case .coolingDown:
                sheetState.aiVerifySuccess = true
                sheetState.aiVerifyMessage = "连接正常（当前受限）"
            case .failing(let reason):
                sheetState.aiVerifySuccess = false
                sheetState.aiVerifyMessage = reason
            }
        }
    }

    private func providerDotColor(for kind: SubtitleProviderKind) -> Color {
        let now = Date()
        switch kind {
        case .assrt:
            if let until = subtitleQueue.assrtCooldownUntil, until > now { return Cinema.amber }
            return store.hasAssrtToken ? Cinema.online : Cinema.muted
        case .openSubtitles:
            if let until = subtitleQueue.openSubtitlesCooldownUntil, until > now { return Cinema.amber }
            return store.hasOpenSubtitlesAPIKey ? Cinema.online : Cinema.muted
        case .builtinPublic:
            if let until = subtitleQueue.builtinPublicCooldownUntil, until > now { return Cinema.amber }
            return store.builtinPublicSubtitleEnabled ? Cinema.online : Cinema.muted
        }
    }

    private func cooldownLabel(for kind: SubtitleProviderKind) -> String? {
        let now = Date()
        let until: Date? = switch kind {
        case .assrt: subtitleQueue.assrtCooldownUntil
        case .openSubtitles: subtitleQueue.openSubtitlesCooldownUntil
        case .builtinPublic: subtitleQueue.builtinPublicCooldownUntil
        }
        guard let until, until > now else { return nil }
        return "冷却至 \(until.formatted(date: .omitted, time: .shortened))"
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Cinema.secondary)
            .padding(.horizontal, 4)
    }

    private func sheetCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .background(Cinema.surface.opacity(0.9), in: RoundedRectangle(cornerRadius: Cinema.radiusLG, style: .continuous))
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

    private func reorderButton(symbol: String, disabled: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Cinema.ink(disabled ? 0.25 : 0.72))
                .frame(width: 24, height: 24)
                .background(Cinema.tonalFill, in: Circle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .disabled(disabled)
        .accessibilityLabel(label)
    }

    private func compactToggle(label: String, isOn: Binding<Bool>) -> some View {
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
                .frame(width: 34, height: 18)
                .overlay(alignment: isOn.wrappedValue ? .trailing : .leading) {
                    Circle()
                        .fill(isOn.wrappedValue ? Cinema.primaryText : Cinema.surface)
                        .frame(width: 14, height: 14)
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

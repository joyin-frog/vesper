#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Top-Level Hierarchical Settings

struct IOSSettingsView: View {
    @ObservedObject var store: VesperStore
    @Bindable var player: PlaybackSession
    let onOpenLocal: () -> Void
    let onOpenYearReview: () -> Void

    @State private var showingConnect = false
    @State private var confirmDisconnect = false
    @State private var reconnecting = false
    @State private var probing = false
    @State private var alternateLatency: Int?

    private var statusDotColor: Color {
        if store.demo { return Cinema.secondary }
        if store.connected { return store.credentialNotice == nil ? Cinema.online : Cinema.amber }
        if store.showingOfflineCache { return Cinema.amber }
        return Cinema.muted
    }

    private var activeServicesSummary: String {
        var count = 0
        if store.hasTMDBCredential && store.tmdbAutoEnrichmentEnabled { count += 1 }
        if store.hasMDBListAPIKey && store.externalRatingsEnabled { count += 1 }
        if store.hasAssrtToken || store.hasOpenSubtitlesAPIKey || store.builtinPublicSubtitleEnabled { count += 1 }
        if store.canUseAITranslation { count += 1 }
        return count > 0 ? "\(count) 项已启用" : "未配置"
    }

    var body: some View {
        List {
            serverSection

            Section("观影与智能服务") {
                NavigationLink {
                    IOSPlaybackSettingsView(store: store, player: player)
                } label: {
                    settingsNavRow(
                        title: "播放与画质",
                        symbol: "play.rectangle",
                        trailing: store.policy.title
                    )
                }

                NavigationLink {
                    IOSSubtitleSettingsView(player: player)
                } label: {
                    settingsNavRow(
                        title: "字幕与智能双语",
                        symbol: "captions.bubble",
                        trailing: player.subtitleStylePreset.title
                    )
                }

                NavigationLink {
                    IOSMediaServicesSettingsView(store: store)
                } label: {
                    settingsNavRow(
                        title: "媒体服务与 AI 翻译",
                        symbol: "sparkles",
                        trailing: activeServicesSummary
                    )
                }
            }
            .listRowBackground(Cinema.surface)

            Section("外观与发现") {
                Picker("主题外观", selection: $store.appearanceMode) {
                    ForEach(AppearanceMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Button(action: onOpenYearReview) {
                    settingsNavRow(title: "年度观影回顾", symbol: "sparkles.rectangle.stack")
                }
                .foregroundStyle(Cinema.text)
                .disabled(!store.connected && !store.demo)

                Button(action: onOpenLocal) {
                    settingsNavRow(title: "打开本地视频文件", symbol: "folder")
                }
                .foregroundStyle(Cinema.text)
            }
            .listRowBackground(Cinema.surface)

            Section("维护与关于") {
                NavigationLink {
                    IOSMaintenanceSettingsView(store: store, player: player)
                } label: {
                    settingsNavRow(
                        title: "缓存与诊断日志",
                        symbol: "internaldrive",
                        trailing: store.cacheSizeBytes > 0
                            ? ByteCountFormatter.string(fromByteCount: Int64(store.cacheSizeBytes), countStyle: .file)
                            : nil
                    )
                }

                HStack {
                    Text("版本")
                        .foregroundStyle(Cinema.secondary)
                    Spacer()
                    Text("v\(AppVersion.marketing) (\(AppVersion.build))")
                        .font(.footnote.monospaced())
                        .foregroundStyle(Cinema.muted)
                }
            }
            .listRowBackground(Cinema.surface)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.large)
        .sheet(isPresented: $showingConnect) {
            IOSConnectionSheet(store: store)
        }
        .confirmationDialog(
            "断开当前 Jellyfin 服务器？",
            isPresented: $confirmDisconnect,
            titleVisibility: .visible
        ) {
            Button("断开连接", role: .destructive) {
                player.close()
                store.signOut()
                alternateLatency = nil
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将停止当前播放，并清除此账户在本机的登录凭证与缓存。")
        }
        .task(id: store.session?.userID) {
            await store.refreshCacheMetadata()
            await store.refreshAITranslationCredentialStatus()
        }
    }

    private var serverSection: some View {
        Section("服务器与账户") {
            if let session = store.session {
                HStack(spacing: 12) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(session.serverName) · \(session.userName)")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(Cinema.text)
                            .lineLimit(1)
                        Text(session.address.absoluteString)
                            .font(.caption.monospaced())
                            .foregroundStyle(Cinema.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .padding(.vertical, 2)

                if let alternate = session.alternateAddress {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("备用地址")
                                .font(.subheadline)
                                .foregroundStyle(Cinema.text)
                            Text(alternate.absoluteString)
                                .font(.caption.monospaced())
                                .foregroundStyle(Cinema.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if let ms = alternateLatency {
                            Text("\(ms) ms")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(Cinema.secondary)
                        }
                        Button(probing ? "测速中…" : "测速") {
                            probeAlternate(alternate)
                        }
                        .font(.subheadline.weight(.medium))
                        .disabled(probing)
                    }
                }

                if let notice = store.credentialNotice {
                    Label(notice, systemImage: "key")
                        .font(.footnote)
                        .foregroundStyle(Cinema.amber)
                }

                if !store.connected {
                    Button(reconnecting ? "重连中…" : "重新连接") {
                        reconnect()
                    }
                    .disabled(reconnecting)
                }

                Button("切换或修改服务器") {
                    showingConnect = true
                }

                Button("退出登录", role: .destructive) {
                    confirmDisconnect = true
                }
            } else {
                Button {
                    showingConnect = true
                } label: {
                    Label("连接 Jellyfin 服务器", systemImage: "server.rack")
                        .font(.body.weight(.semibold))
                }
            }

            Toggle("预览片库模式", isOn: Binding(
                get: { store.demo },
                set: { store.setDemo($0) }
            ))
        }
        .listRowBackground(Cinema.surface)
    }

    private func settingsNavRow(title: String, symbol: String, trailing: String? = nil) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Cinema.text)
                .frame(width: 28, height: 28)
                .background(Cinema.tonalFill, in: RoundedRectangle(cornerRadius: Cinema.radiusXS, style: .continuous))
            Text(title)
                .font(.body)
                .foregroundStyle(Cinema.text)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(.subheadline)
                    .foregroundStyle(Cinema.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }

    private func reconnect() {
        reconnecting = true
        Task {
            await store.restore()
            reconnecting = false
        }
    }

    private func probeAlternate(_ url: URL) {
        probing = true
        Task {
            alternateLatency = await store.probeLatency(for: url)
            probing = false
        }
    }
}

// MARK: - Subpage 1: Playback & Video Quality

private struct IOSPlaybackSettingsView: View {
    @ObservedObject var store: VesperStore
    @Bindable var player: PlaybackSession

    @State private var audioLanguage: String
    @State private var subtitleLanguage: String

    init(store: VesperStore, player: PlaybackSession) {
        self.store = store
        self.player = player
        _audioLanguage = State(initialValue: store.defaults.string(forKey: "audioLanguage") ?? "auto")
        _subtitleLanguage = State(initialValue: store.defaults.string(forKey: "subtitleLanguage") ?? "chi")
    }

    var body: some View {
        List {
            Section("视频与串流") {
                Picker("播放策略", selection: $store.policy) {
                    ForEach(PlaybackPolicy.allCases) { policy in
                        Text(policy.title).tag(policy)
                    }
                }

                Toggle("HDR 直出（硬件加速）", isOn: $player.hdrPassthrough)

                Picker("杜比视界解码", selection: $player.dolbyVisionMode) {
                    ForEach(ColorPipeline.DolbyVisionMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }

                Picker("网络缓存大小", selection: $player.playbackBufferMB) {
                    ForEach(PlaybackSession.bufferPresetsMB, id: \.self) { mb in
                        Text("\(mb) MB").tag(mb)
                    }
                }
            }
            .listRowBackground(Cinema.surface)

            Section("观影自动化") {
                Toggle("自动跳过片头", isOn: $player.autoSkipIntro)
                Toggle("片尾自动切下一集", isOn: $player.skipOutroToNext)
                Toggle("播完自动连播下一集", isOn: $player.autoPlayNextEpisode)
                Toggle("拔出耳机 / 切换音频自动暂停", isOn: $player.pauseOnAudioOutputChange)
            }
            .listRowBackground(Cinema.surface)

            Section("默认语言偏好") {
                Picker("偏好音轨语言", selection: $audioLanguage) {
                    Text("原声优先").tag("auto")
                    Text("中文").tag("zho")
                    Text("英语").tag("eng")
                    Text("日语").tag("jpn")
                    Text("韩语").tag("kor")
                }
                .onChange(of: audioLanguage) { _, newValue in
                    store.defaults.set(newValue, forKey: "audioLanguage")
                }

                Picker("偏好字幕语言", selection: $subtitleLanguage) {
                    Text("中文优先").tag("chi")
                    Text("英语").tag("eng")
                    Text("日语").tag("jpn")
                }
                .onChange(of: subtitleLanguage) { _, newValue in
                    store.defaults.set(newValue, forKey: "subtitleLanguage")
                    store.syncAutomationCoordinators()
                }
            }
            .listRowBackground(Cinema.surface)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .navigationTitle("播放与画质")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Subpage 2: Streamlined Subtitle Appearance & Smart Bilingual

private struct IOSSubtitleSettingsView: View {
    @Bindable var player: PlaybackSession
    @State private var resetNotice = false

    var body: some View {
        List {
            Section {
                Toggle("智能双语字幕", isOn: $player.autoBilingualSubtitles)
            } header: {
                Text("智能匹配")
            } footer: {
                Text("自动识别单语、内嵌双语与特效字幕；外语片自动补齐对照副字幕，中文电影与已含双语的字幕不重复叠加。")
            }
            .listRowBackground(Cinema.surface)

            Section("字幕样式与排版") {
                Picker("字幕配色", selection: $player.subtitleStylePreset) {
                    ForEach(SubtitleStylePreset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }

                Text(player.subtitleStylePreset.subtitle)
                    .font(.footnote)
                    .foregroundStyle(Cinema.secondary)

                Picker("字幕字号", selection: $player.subtitleScale) {
                    Text("小").tag(0.85)
                    Text("标准").tag(1.0)
                    Text("大").tag(1.25)
                }

                Picker("字幕字体", selection: $player.subtitleFont) {
                    ForEach(PlaybackSession.subtitleFonts, id: \.1) { label, name in
                        Text(label).tag(name)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("字幕高度")
                        Spacer()
                        Text(SubtitleRenderConfig.formattedPositionOffset(player.subtitlePosition))
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(Cinema.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { SubtitleRenderConfig.defaultPosition - player.subtitlePosition },
                            set: { player.subtitlePosition = SubtitleRenderConfig.clampPosition(SubtitleRenderConfig.defaultPosition - $0.rounded()) }
                        ),
                        in: 0...50
                    )
                    .accessibilityLabel("字幕高度")
                }

                Toggle("宽屏允许落入下黑边", isOn: $player.subtitleUseMargins)
            }
            .listRowBackground(Cinema.surface)

            Section {
                Button("恢复默认字幕外观") {
                    IOSHaptics.light()
                    player.resetSubtitleAppearance()
                    resetNotice = true
                }
                if resetNotice {
                    Text("已恢复默认字幕外观。")
                        .font(.footnote)
                        .foregroundStyle(Cinema.online)
                }
            }
            .listRowBackground(Cinema.surface)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .navigationTitle("字幕与智能双语")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Subpage 3: Media Providers & AI Subtitle Translation

private struct IOSMediaServicesSettingsView: View {
    @ObservedObject var store: VesperStore
    @ObservedObject private var personalRatings = PersonalRatingStore.shared
    @ObservedObject private var subtitleQueue = AutoSubtitleQueue.shared

    @State private var ratingsBackupURL: URL?
    @State private var verifyingAI = false
    @State private var aiVerifyMessage: String?
    @State private var aiVerifySuccess: Bool?
    @State private var clearingAICache = false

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
    @StateObject private var aiKeyModel = ServiceCredentialModel(
        read: { await AITranslationCredentials.readAPIKey() },
        write: { try await AITranslationCredentials.writeAPIKey($0) },
        verify: { _ in .unknown }
    )

    var body: some View {
        let aiPresets = AITranslationPreset.availablePresets(for: store.capabilities)

        List {
            // 1. Subtitle Sources & Priority
            Section {
                Toggle("自动下载缺失字幕", isOn: $store.autoDownloadSubtitlesEnabled)

                ForEach(Array(store.subtitleProviderOrder.enumerated()), id: \.element.id) { index, kind in
                    HStack(spacing: 10) {
                        Circle()
                            .fill(providerDotColor(for: kind))
                            .frame(width: 7, height: 7)
                        Text("\(index + 1). \(kind.displayName)")
                            .font(.subheadline.weight(.medium).monospacedDigit())
                        Spacer()
                        if kind == .builtinPublic {
                            Toggle("", isOn: $store.builtinPublicSubtitleEnabled)
                                .labelsHidden()
                        }
                        HStack(spacing: 2) {
                            Button {
                                IOSHaptics.selection()
                                store.moveSubtitleProvider(from: index, to: index - 1)
                            } label: {
                                Image(systemName: "chevron.up")
                                    .font(.caption.weight(.semibold))
                                    .frame(width: 34, height: 34)
                            }
                            .buttonStyle(.borderless)
                            .disabled(index == 0)

                            Button {
                                IOSHaptics.selection()
                                store.moveSubtitleProvider(from: index, to: index + 1)
                            } label: {
                                Image(systemName: "chevron.down")
                                    .font(.caption.weight(.semibold))
                                    .frame(width: 34, height: 34)
                            }
                            .buttonStyle(.borderless)
                            .disabled(index == store.subtitleProviderOrder.count - 1)
                        }
                    }
                }

                IOSKeychainRow(title: "伪射手 Token", placeholder: "粘贴伪射手 Token", model: assrtModel) { hasKey in
                    store.hasAssrtToken = hasKey
                    if hasKey { store.onlineSubtitleSearchEnabled = true }
                    store.syncAutomationCoordinators()
                }

                IOSKeychainRow(title: "OpenSubtitles Key", placeholder: "粘贴 OpenSubtitles API Key", model: openSubtitlesModel) { hasKey in
                    store.hasOpenSubtitlesAPIKey = hasKey
                    if hasKey { store.onlineSubtitleSearchEnabled = true }
                    store.syncAutomationCoordinators()
                }

                if subtitleQueue.assrtCooldownUntil != nil || subtitleQueue.openSubtitlesCooldownUntil != nil {
                    Button("重置限流冷却") {
                        Task { await subtitleQueue.resetCooldownsAndNegativeCache() }
                    }
                    .foregroundStyle(Cinema.amber)
                }
            } header: {
                Text("在线字幕源")
            }
            .listRowBackground(Cinema.surface)

            // 2. AI Subtitle Translation (BYOK OpenAI Compatible)
            Section {
                Toggle("启用 AI 字幕翻译", isOn: Binding(
                    get: { store.aiTranslationSettings.enabled },
                    set: { store.aiTranslationSettings.enabled = $0 }
                ))

                Toggle("无中文字幕时自动触发", isOn: Binding(
                    get: { store.aiTranslationSettings.autoFallbackWhenMissingChinese },
                    set: { store.aiTranslationSettings.autoFallbackWhenMissingChinese = $0 }
                ))
                .disabled(!store.aiTranslationSettings.enabled)

                Picker("模型服务", selection: Binding(
                    get: { store.aiTranslationSettings.preset },
                    set: { newPreset in
                        var updated = store.aiTranslationSettings
                        updated.preset = newPreset
                        if newPreset != .custom { updated.customBaseURL = "" }
                        updated.model = newPreset.defaultModel
                        store.aiTranslationSettings = updated
                        aiVerifyMessage = nil
                        aiVerifySuccess = nil
                    }
                )) {
                    ForEach(aiPresets) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }

                HStack {
                    Text("模型名称")
                        .foregroundStyle(Cinema.secondary)
                    TextField(
                        store.aiTranslationSettings.preset.defaultModel,
                        text: Binding(
                            get: { store.aiTranslationSettings.model },
                            set: { store.aiTranslationSettings.model = $0 }
                        )
                    )
                    .font(.subheadline.monospaced())
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                }

                if store.aiTranslationSettings.preset == .custom {
                    HStack {
                        Text("接口地址")
                            .foregroundStyle(Cinema.secondary)
                        TextField(
                            "https://api.example.com/v1",
                            text: Binding(
                                get: { store.aiTranslationSettings.customBaseURL },
                                set: { store.aiTranslationSettings.customBaseURL = $0 }
                            )
                        )
                        .font(.subheadline.monospaced())
                        .keyboardType(.URL)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    }
                }

                IOSKeychainRow(title: "AI API Key", placeholder: "输入 OpenAI 兼容 API Key", model: aiKeyModel) { hasKey in
                    store.hasAITranslationAPIKey = hasKey
                    aiVerifyMessage = nil
                    aiVerifySuccess = nil
                }

                Button {
                    verifyAI()
                } label: {
                    HStack {
                        Text(verifyingAI ? "正在测试连接…" : "测试 AI 模型连接")
                        Spacer()
                        if verifyingAI {
                            ProgressView().controlSize(.small)
                        } else if let ok = aiVerifySuccess {
                            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(ok ? Cinema.online : Cinema.amber)
                        }
                    }
                }
                .disabled(verifyingAI || store.aiTranslationSettings.resolvedBaseURL == nil)

                if let msg = aiVerifyMessage {
                    Text(msg)
                        .font(.footnote)
                        .foregroundStyle(aiVerifySuccess == true ? Cinema.online : Cinema.amber)
                }

                HStack {
                    Text("翻译缓存")
                    Spacer()
                    Text(store.aiTranslationCacheLabel)
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(Cinema.secondary)
                    if store.aiTranslationCacheBytes > 0 {
                        Button(clearingAICache ? "清除中…" : "清除") {
                            clearingAICache = true
                            Task {
                                await store.clearAITranslationCache()
                                clearingAICache = false
                            }
                        }
                        .font(.footnote.weight(.medium))
                        .disabled(clearingAICache)
                    }
                }
            } header: {
                Text("AI 字幕翻译（OpenAI 兼容）")
            } footer: {
                Text("所有 API Key 仅加密存于系统钥匙串，不会写入导出配置。译文按字幕内容哈希本地缓存。")
            }
            .listRowBackground(Cinema.surface)

            // 3. Metadata & Ratings
            Section("元数据刮削与外部评分") {
                Toggle("TMDB 自动补齐封面与简介", isOn: $store.tmdbAutoEnrichmentEnabled)

                IOSKeychainRow(title: "TMDB API Key", placeholder: "输入 TMDB API Key / Token", model: tmdbModel) { hasKey in
                    store.hasTMDBCredential = hasKey
                    store.syncAutomationCoordinators()
                }

                Toggle("外部多平台评分（IMDb / 烂番茄）", isOn: $store.externalRatingsEnabled)

                IOSKeychainRow(title: "MDBList API Key", placeholder: "输入 MDBList API Key", model: mdblistModel) { hasKey in
                    store.hasMDBListAPIKey = hasKey
                    store.syncAutomationCoordinators()
                }

                HStack {
                    Text("个人评分与影评")
                    Spacer()
                    Text("\(personalRatings.activeRecordCount) 条")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Cinema.secondary)
                }

                if personalRatings.activeRecordCount > 0 {
                    if let url = ratingsBackupURL {
                        ShareLink(item: url) {
                            Label("导出个人影评（Markdown）", systemImage: "square.and.arrow.up")
                        }
                    } else {
                        Button("准备导出个人影评") {
                            prepareRatingsExport()
                        }
                    }
                }
            }
            .listRowBackground(Cinema.surface)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .navigationTitle("媒体服务与 AI")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await assrtModel.refresh()
            await openSubtitlesModel.refresh()
            await tmdbModel.refresh()
            await mdblistModel.refresh()
            await aiKeyModel.refresh()
            await store.refreshAITranslationCredentialStatus()
        }
    }

    private func providerDotColor(for kind: SubtitleProviderKind) -> Color {
        switch kind {
        case .assrt:
            if subtitleQueue.assrtCooldownUntil != nil { return Cinema.amber }
            return store.hasAssrtToken ? Cinema.online : Cinema.muted
        case .openSubtitles:
            if subtitleQueue.openSubtitlesCooldownUntil != nil { return Cinema.amber }
            return store.hasOpenSubtitlesAPIKey ? Cinema.online : Cinema.muted
        case .builtinPublic:
            return store.builtinPublicSubtitleEnabled ? Cinema.online : Cinema.muted
        }
    }

    private func verifyAI() {
        verifyingAI = true
        aiVerifyMessage = nil
        aiVerifySuccess = nil
        let settings = store.aiTranslationSettings
        Task {
            let translator = OpenAICompatibleTranslator(settings: settings)
            let health = await translator.verify()
            verifyingAI = false
            switch health {
            case .ready:
                aiVerifySuccess = true
                aiVerifyMessage = "连通性正常（\(settings.summaryLabel)）"
            case .unconfigured:
                aiVerifySuccess = false
                aiVerifyMessage = "请先填写有效的 API Key 与接口地址。"
            case .coolingDown:
                aiVerifySuccess = true
                aiVerifyMessage = "连接正常（当前受限流冷却中）"
            case .failing(let reason):
                aiVerifySuccess = false
                aiVerifyMessage = reason.isEmpty ? "无法连接到目标模型端点。" : reason
            }
        }
    }

    private func prepareRatingsExport() {
        let md = personalRatings.exportMarkdown()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vesper-personal-ratings.md")
        if let data = md.data(using: .utf8) {
            try? data.write(to: url, options: .atomic)
            ratingsBackupURL = url
        }
    }
}

// MARK: - Subpage 4: Cache & Diagnostics

private struct IOSMaintenanceSettingsView: View {
    @ObservedObject var store: VesperStore
    let player: PlaybackSession

    @State private var clearingCache = false
    @State private var diagnosticsFileURL: URL?
    @State private var notice: String?

    var body: some View {
        List {
            Section("缓存与记录") {
                if !store.hiddenContinueWatchingIDs.isEmpty {
                    Button("恢复已隐藏续看（\(store.hiddenContinueWatchingIDs.count) 项）") {
                        Task {
                            await store.restoreHiddenContinueWatching()
                            notice = "已恢复所有隐藏续看项。"
                        }
                    }
                }

                Button {
                    clearCache()
                } label: {
                    HStack {
                        Text(clearingCache ? "清除缓存中…" : "清除本地缓存")
                        Spacer()
                        if store.cacheSizeBytes > 0 {
                            Text(ByteCountFormatter.string(fromByteCount: Int64(store.cacheSizeBytes), countStyle: .file))
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(Cinema.secondary)
                        }
                    }
                }
                .disabled(clearingCache)
            }
            .listRowBackground(Cinema.surface)

            Section("诊断") {
                if let logURL = diagnosticsFileURL {
                    ShareLink(item: logURL) {
                        Label("导出脱敏诊断日志", systemImage: "doc.text")
                    }
                } else {
                    Button("准备诊断日志") {
                        Task { await prepareDiagnosticsLogFile() }
                    }
                }
            }
            .listRowBackground(Cinema.surface)

            if let notice {
                Section {
                    Text(notice)
                        .font(.footnote)
                        .foregroundStyle(Cinema.secondary)
                }
                .listRowBackground(Cinema.surface)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .navigationTitle("缓存与诊断")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await store.refreshCacheMetadata()
            await prepareDiagnosticsLogFile()
        }
    }

    private func clearCache() {
        clearingCache = true
        Task {
            await store.clearCaches()
            clearingCache = false
            notice = "已清除本地图片、元数据与字幕缓存。"
        }
    }

    private func prepareDiagnosticsLogFile() async {
        let report = await player.diagnosticsReportText()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vesper-diagnostics.txt")
        if let data = report.data(using: .utf8) {
            try? data.write(to: url, options: .atomic)
            diagnosticsFileURL = url
        }
    }
}

// MARK: - Shared Keychain Credential Row

private struct IOSKeychainRow: View {
    let title: String
    let placeholder: String
    @ObservedObject var model: ServiceCredentialModel
    let onChanged: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Cinema.text)
                Spacer()
                if let masked = model.maskedKey {
                    HStack(spacing: 6) {
                        healthDot(model.health)
                        Text(masked)
                            .font(.caption.monospaced())
                            .foregroundStyle(Cinema.secondary)
                    }
                    Button("移除", role: .destructive) {
                        Task {
                            await model.clear()
                            onChanged(false)
                        }
                    }
                    .font(.footnote.weight(.medium))
                    .buttonStyle(.borderless)
                    .disabled(model.busy)
                } else if !model.adding {
                    Button("配置") {
                        model.beginAdding()
                    }
                    .font(.subheadline.weight(.medium))
                    .buttonStyle(.borderless)
                }
            }

            if model.adding {
                HStack(spacing: 8) {
                    SecureField(placeholder, text: Binding(
                        get: { model.rawInput },
                        set: { model.rawInput = $0 }
                    ))
                    .font(.subheadline.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                    Button("保存") {
                        Task {
                            await model.saveAndVerify()
                            onChanged(model.maskedKey != nil)
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
                    .disabled(model.trimmedInput.isEmpty || model.busy)

                    Button("取消") {
                        model.cancelAdding()
                    }
                    .font(.subheadline)
                    .foregroundStyle(Cinema.secondary)
                    .buttonStyle(.borderless)
                }
            }
        }
    }

    @ViewBuilder
    private func healthDot(_ health: CredentialHealth) -> some View {
        switch health {
        case .checking: ProgressView().controlSize(.mini)
        case .valid: Circle().fill(Cinema.online).frame(width: 7, height: 7)
        case .invalid: Circle().fill(Color.red.opacity(0.9)).frame(width: 7, height: 7)
        case .unreachable: Circle().fill(Cinema.amber).frame(width: 7, height: 7)
        case .unknown: Circle().fill(Cinema.muted).frame(width: 7, height: 7)
        }
    }
}

// MARK: - iOS Server Connection Sheet

struct IOSConnectionSheet: View {
    @ObservedObject var store: VesperStore
    @Environment(\.dismiss) private var dismiss

    @State private var address = ""
    @State private var alternate = ""
    @State private var username = ""
    @State private var password = ""
    @State private var quickCode: String?
    @State private var copiedCode = false
    @State private var error: String?
    @State private var loading = false
    @State private var task: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Form {
                Section("服务器地址") {
                    TextField("https://jellyfin.example.com", text: $address)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("备用地址（可选）", text: $alternate)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .listRowBackground(Cinema.surface)

                Section("账户密码") {
                    TextField("用户名", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("密码", text: $password)
                }
                .listRowBackground(Cinema.surface)

                if let code = quickCode {
                    Section("Quick Connect") {
                        HStack {
                            Text(code)
                                .font(.title2.weight(.bold).monospaced())
                            Spacer()
                            Button(copiedCode ? "已复制" : "复制") {
                                PlatformClipboard.copyText(code)
                                copiedCode = true
                            }
                            Button("取消") { cancelQuickConnect() }
                                .foregroundStyle(Cinema.secondary)
                        }
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("请在 Jellyfin 控制台确认授权…")
                                .font(.footnote)
                                .foregroundStyle(Cinema.secondary)
                        }
                    }
                    .listRowBackground(Cinema.surface)
                }

                if let error {
                    Section {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(Cinema.amber)
                    }
                    .listRowBackground(Cinema.surface)
                }

                Section {
                    Button {
                        signIn()
                    } label: {
                        HStack {
                            Spacer()
                            if loading && quickCode == nil {
                                ProgressView()
                            } else {
                                Text("登录")
                                    .font(.headline.weight(.semibold))
                            }
                            Spacer()
                        }
                    }
                    .disabled(loading || address.isEmpty || username.isEmpty)

                    Button("使用 Quick Connect 授权登录") {
                        startQuickConnect()
                    }
                    .disabled(loading || address.isEmpty)
                }
                .listRowBackground(Cinema.surface)
            }
            .scrollContentBackground(.hidden)
            .background(Cinema.background.ignoresSafeArea())
            .navigationTitle("连接 Jellyfin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
            }
            .onAppear {
                if let session = store.session {
                    address = session.address.absoluteString
                    alternate = session.alternateAddress?.absoluteString ?? ""
                    username = session.userName
                }
            }
            .onDisappear {
                task?.cancel()
            }
        }
    }

    private func signIn() {
        loading = true
        error = nil
        quickCode = nil
        task = Task {
            defer { loading = false }
            do {
                try await store.signIn(
                    address: address,
                    alternate: alternate,
                    username: username,
                    password: password
                )
                password = ""
                dismiss()
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    private func cancelQuickConnect() {
        task?.cancel()
        task = nil
        quickCode = nil
        loading = false
    }

    private func startQuickConnect() {
        loading = true
        error = nil
        copiedCode = false
        task = Task {
            defer { loading = false; quickCode = nil }
            do {
                let alt = alternate.trimmingCharacters(in: .whitespacesAndNewlines)
                if !alt.isEmpty { _ = try JellyfinClient.parseAddress(alt) }
                let client = try store.publicClient(address: address)
                _ = try await client.serverInfo()
                let quick = try await client.initiateQuickConnect()
                quickCode = quick.code
                for _ in 0..<60 {
                    try await Task.sleep(for: .seconds(2))
                    if try await client.quickConnectStatus(secret: quick.secret).authenticated == true {
                        try await store.finishQuickConnect(client: client, alternate: alternate, secret: quick.secret)
                        dismiss()
                        return
                    }
                }
                error = "授权等待超时，请重试。"
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}
#endif

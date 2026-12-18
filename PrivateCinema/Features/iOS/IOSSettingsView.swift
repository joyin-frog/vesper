#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

@MainActor
private final class IOSSettingsModel: ObservableObject {
    @Published var showingConnect = false
    @Published var confirmDisconnect = false
    @Published var reconnecting = false
    @Published var clearingCache = false
    @Published var probing = false
    @Published var alternateLatency: Int?
    @Published var audioLanguage: String
    @Published var subtitleLanguage: String
    @Published var diagnosticsFileURL: URL?
    @Published var ratingsBackupURL: URL?
    @Published var notice: String?

    init(defaults: UserDefaults) {
        self.audioLanguage = defaults.string(forKey: "audioLanguage") ?? "auto"
        self.subtitleLanguage = defaults.string(forKey: "subtitleLanguage") ?? "chi"
    }
}

struct IOSSettingsView: View {
    @ObservedObject var store: VesperStore
    @Bindable var player: PlaybackSession
    let onOpenLocal: () -> Void
    let onOpenYearReview: () -> Void

    @StateObject private var model: IOSSettingsModel
    @ObservedObject private var personalRatings = PersonalRatingStore.shared
    @StateObject private var openSubtitlesModel = ServiceCredentialModel(
        read: { await OpenSubtitlesCredentials.readAPIKey() },
        write: { try await OpenSubtitlesCredentials.writeAPIKey($0) },
        verify: { raw in await OpenSubtitlesClient(apiKey: raw).verify() }
    )
    @StateObject private var assrtModel = ServiceCredentialModel(
        read: { await AssrtCredentials.readToken() },
        write: { try await AssrtCredentials.writeToken($0) },
        verify: { raw in
            guard let client = try? AssrtClient(token: raw) else { return .invalid }
            return await client.verify()
        }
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

    init(
        store: VesperStore,
        player: PlaybackSession,
        onOpenLocal: @escaping () -> Void,
        onOpenYearReview: @escaping () -> Void
    ) {
        self.store = store
        self.player = player
        self.onOpenLocal = onOpenLocal
        self.onOpenYearReview = onOpenYearReview
        self._model = StateObject(wrappedValue: IOSSettingsModel(defaults: store.defaults))
    }

    var body: some View {
        List {
            serverSection
            appearanceSection
            playbackSection
            subtitlesSection
            enrichmentAndRatingsSection
            toolsAndDiagnosticsSection

            if let notice = model.notice {
                Section {
                    Text(notice)
                        .font(.system(size: 12))
                        .foregroundStyle(Cinema.secondary)
                }
                .listRowBackground(Cinema.surface)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Cinema.background.ignoresSafeArea())
        .navigationTitle("设置")
        .sheet(isPresented: $model.showingConnect) {
            IOSConnectionSheet(store: store)
        }
        .confirmationDialog(
            "断开当前 Jellyfin 服务器？",
            isPresented: $model.confirmDisconnect,
            titleVisibility: .visible
        ) {
            Button("断开连接", role: .destructive) {
                player.close()
                store.signOut()
                model.alternateLatency = nil
                model.notice = nil
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将停止当前播放，并清除此账户在本机的登录凭证与缓存。")
        }
        .task(id: store.session?.userID) {
            await store.refreshCacheMetadata()
            await prepareDiagnosticsLogFile()
        }
        .task {
            await openSubtitlesModel.refresh()
            await assrtModel.refresh()
            await tmdbModel.refresh()
            await mdblistModel.refresh()
        }
    }

    // MARK: - 1. Server & Account

    private var serverSection: some View {
        Section("服务器与账户") {
            if let session = store.session {
                HStack(spacing: 12) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 6, height: 6)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(session.serverName) · \(session.userName)")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Cinema.text)
                            .lineLimit(1)
                        Text(session.address.absoluteString)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Cinema.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }

                if let alternate = session.alternateAddress {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("备用地址")
                                .font(.system(size: 13))
                                .foregroundStyle(Cinema.text)
                            Text(alternate.absoluteString)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Cinema.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if let ms = model.alternateLatency {
                            Text("\(ms) ms")
                                .font(.system(size: 11, design: .monospaced).monospacedDigit())
                                .foregroundStyle(Cinema.secondary)
                        }
                        Button(model.probing ? "测速中…" : "测速") {
                            probeAlternate(alternate)
                        }
                        .font(.system(size: 12, weight: .medium))
                        .disabled(model.probing)
                    }
                }

                if let notice = store.credentialNotice {
                    Label(notice, systemImage: "key")
                        .font(.system(size: 12))
                        .foregroundStyle(Cinema.amber)
                }

                if !store.connected {
                    Button(model.reconnecting ? "重连中…" : "重新连接") {
                        reconnect()
                    }
                    .disabled(model.reconnecting)
                }

                Button("切换或修改服务器") {
                    model.showingConnect = true
                }

                Button("退出登录", role: .destructive) {
                    model.confirmDisconnect = true
                }
            } else {
                Button("连接 Jellyfin 服务器") {
                    model.showingConnect = true
                }
                .font(.system(size: 14, weight: .semibold))
            }

            Toggle("预览片库模式", isOn: Binding(
                get: { store.demo },
                set: { store.setDemo($0) }
            ))
            .font(.system(size: 14))
        }
        .listRowBackground(Cinema.surface)
    }

    private var statusDotColor: Color {
        if store.demo { return Cinema.secondary }
        if store.connected { return store.credentialNotice == nil ? Cinema.online : Cinema.amber }
        if store.showingOfflineCache { return Cinema.amber }
        return Cinema.muted
    }

    // MARK: - 2. Appearance

    private var appearanceSection: some View {
        Section("外观") {
            Picker("主题外观", selection: $store.appearanceMode) {
                ForEach(AppearanceMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
        }
        .listRowBackground(Cinema.surface)
    }

    // MARK: - 3. Playback Defaults

    private var playbackSection: some View {
        Section("播放") {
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

            Toggle("自动跳过片头", isOn: $player.autoSkipIntro)
            Toggle("片尾自动切下一集", isOn: $player.skipOutroToNext)
            Toggle("播完自动连播下一集", isOn: $player.autoPlayNextEpisode)
            Toggle("拔出耳机 / 切换音频自动暂停", isOn: $player.pauseOnAudioOutputChange)

            Picker("偏好音轨语言", selection: $model.audioLanguage) {
                Text("原声优先").tag("auto")
                Text("中文").tag("zho")
                Text("英语").tag("eng")
                Text("日语").tag("jpn")
                Text("韩语").tag("kor")
            }
            .onChange(of: model.audioLanguage) { _, newValue in
                store.defaults.set(newValue, forKey: "audioLanguage")
            }

            Picker("偏好字幕语言", selection: $model.subtitleLanguage) {
                Text("中文优先").tag("chi")
                Text("英语").tag("eng")
                Text("日语").tag("jpn")
            }
            .onChange(of: model.subtitleLanguage) { _, newValue in
                store.defaults.set(newValue, forKey: "subtitleLanguage")
                store.syncAutomationCoordinators()
            }
        }
        .listRowBackground(Cinema.surface)
    }

    // MARK: - 4. Subtitles & Online Sources

    private var subtitlesSection: some View {
        Section("字幕与字幕源") {
            Picker("字幕样式", selection: $player.subtitleStylePreset) {
                ForEach(SubtitleStylePreset.allCases) { preset in
                    Text(preset.title).tag(preset)
                }
            }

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

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("字幕高度")
                    Spacer()
                    Text(SubtitleRenderConfig.formattedPositionOffset(player.subtitlePosition))
                        .font(.system(size: 12, design: .monospaced))
                        .monospacedDigit()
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

            Toggle("保留 ASS 特效排版", isOn: $player.preserveSubtitleStyle)

            Picker("双语布局", selection: $player.bilingualSubtitleLayout) {
                ForEach(BilingualSubtitleLayout.allCases) { layout in
                    Text(layout.title).tag(layout)
                }
            }

            Toggle("优先自动开启双语字幕", isOn: $player.autoBilingualSubtitles)
            Toggle("图片字幕柔化去锯齿", isOn: $player.bitmapSubtitleSoften)
            Toggle("图片字幕灰度显示", isOn: $player.bitmapSubtitleGrayscale)

            Toggle("自动下载缺失字幕", isOn: $store.autoDownloadSubtitlesEnabled)

            keychainRow(title: "OpenSubtitles API Key", placeholder: "输入 OpenSubtitles API Key", model: openSubtitlesModel) { hasKey in
                store.hasOpenSubtitlesAPIKey = hasKey
                store.onlineSubtitleSearchEnabled = hasKey
                store.syncAutomationCoordinators()
            }

            keychainRow(title: "伪射手 Token", placeholder: "输入伪射手 Token", model: assrtModel) { hasKey in
                store.hasAssrtToken = hasKey
                store.syncAutomationCoordinators()
            }

            Button("恢复默认字幕外观") {
                player.resetSubtitleAppearance()
                model.notice = "已恢复默认字幕外观。"
            }
        }
        .listRowBackground(Cinema.surface)
    }

    // MARK: - 5. Enrichment & Ratings

    private var enrichmentAndRatingsSection: some View {
        Section("刮削与评分") {
            Toggle("TMDB 自动补齐封面与简介", isOn: $store.tmdbAutoEnrichmentEnabled)

            keychainRow(title: "TMDB API Key", placeholder: "输入 TMDB API Key / Token", model: tmdbModel) { hasKey in
                store.hasTMDBCredential = hasKey
                store.syncAutomationCoordinators()
            }

            Toggle("外部多平台评分（IMDb / 烂番茄等）", isOn: $store.externalRatingsEnabled)

            keychainRow(title: "MDBList API Key", placeholder: "输入 MDBList API Key", model: mdblistModel) { hasKey in
                store.hasMDBListAPIKey = hasKey
                store.syncAutomationCoordinators()
            }

            HStack {
                Text("个人评分与影评记录")
                    .font(.system(size: 14))
                Spacer()
                Text("\(personalRatings.activeRecordCount) 条")
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(Cinema.secondary)
            }

            if personalRatings.activeRecordCount > 0 {
                if let url = model.ratingsBackupURL {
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

    // MARK: - 6. Local Files & Diagnostics

    private var toolsAndDiagnosticsSection: some View {
        Section("本地文件与维护") {
            Button(action: onOpenLocal) {
                Label("打开本地视频文件", systemImage: "folder")
            }

            Button(action: onOpenYearReview) {
                Label("年度观影回顾", systemImage: "sparkles.rectangle.stack")
            }
            .disabled(!store.connected && !store.demo)

            if !store.hiddenContinueWatchingIDs.isEmpty {
                Button("恢复已隐藏续看（\(store.hiddenContinueWatchingIDs.count) 项）") {
                    Task {
                        await store.restoreHiddenContinueWatching()
                        model.notice = "已恢复所有隐藏续看项。"
                    }
                }
            }

            Button {
                clearCache()
            } label: {
                HStack {
                    Text(model.clearingCache ? "清除缓存中…" : "清除本地缓存")
                    Spacer()
                    if store.cacheSizeBytes > 0 {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(store.cacheSizeBytes), countStyle: .file))
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(Cinema.secondary)
                    }
                }
            }
            .disabled(model.clearingCache)

            if let logURL = model.diagnosticsFileURL {
                ShareLink(item: logURL) {
                    Label("导出脱敏诊断日志", systemImage: "doc.text")
                }
            } else {
                Button("准备诊断日志") {
                    Task { await prepareDiagnosticsLogFile() }
                }
            }

            HStack {
                Text("版本")
                    .foregroundStyle(Cinema.secondary)
                Spacer()
                Text("v\(AppVersion.marketing) (\(AppVersion.build))")
                    .font(.system(size: 12, design: .monospaced).monospacedDigit())
                    .foregroundStyle(Cinema.muted)
            }
        }
        .listRowBackground(Cinema.surface)
    }

    // MARK: - Keychain Row

    @ViewBuilder
    private func keychainRow(
        title: String,
        placeholder: String,
        model fieldModel: ServiceCredentialModel,
        onChanged: @escaping (Bool) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Cinema.text)
                Spacer()
                if let masked = fieldModel.maskedKey {
                    HStack(spacing: 6) {
                        healthDot(fieldModel.health)
                        Text(masked)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Cinema.secondary)
                    }
                    Button("移除", role: .destructive) {
                        Task {
                            await fieldModel.clear()
                            onChanged(false)
                        }
                    }
                    .font(.system(size: 12))
                    .disabled(fieldModel.busy)
                } else if !fieldModel.adding {
                    Button("填写") {
                        fieldModel.beginAdding()
                    }
                    .font(.system(size: 12, weight: .medium))
                }
            }

            if fieldModel.adding {
                HStack(spacing: 8) {
                    SecureField(placeholder, text: Binding(
                        get: { fieldModel.rawInput },
                        set: { fieldModel.rawInput = $0 }
                    ))
                    .font(.system(size: 12, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                    Button("保存") {
                        Task {
                            await fieldModel.saveAndVerify()
                            onChanged(fieldModel.maskedKey != nil)
                        }
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .disabled(fieldModel.trimmedInput.isEmpty || fieldModel.busy)

                    Button("取消") {
                        fieldModel.cancelAdding()
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(Cinema.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func healthDot(_ health: CredentialHealth) -> some View {
        switch health {
        case .checking:
            ProgressView().controlSize(.mini)
        case .valid:
            Circle().fill(Cinema.online).frame(width: 6, height: 6)
        case .invalid:
            Circle().fill(Color.red.opacity(0.9)).frame(width: 6, height: 6)
        case .unreachable:
            Circle().fill(Cinema.amber).frame(width: 6, height: 6)
        case .unknown:
            Circle().fill(Cinema.muted).frame(width: 6, height: 6)
        }
    }

    // MARK: - Actions

    private func reconnect() {
        model.reconnecting = true
        Task {
            await store.restore()
            model.reconnecting = false
        }
    }

    private func probeAlternate(_ url: URL) {
        model.probing = true
        Task {
            model.alternateLatency = await store.probeLatency(for: url)
            model.probing = false
        }
    }

    private func clearCache() {
        model.clearingCache = true
        Task {
            await store.clearCaches()
            model.clearingCache = false
            model.notice = "已清除本地缓存。"
        }
    }

    private func prepareDiagnosticsLogFile() async {
        let report = await player.diagnosticsReportText()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vesper-diagnostics.txt")
        if let data = report.data(using: .utf8) {
            try? data.write(to: url, options: .atomic)
            model.diagnosticsFileURL = url
        }
    }

    private func prepareRatingsExport() {
        let md = personalRatings.exportMarkdown()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vesper-personal-ratings.md")
        if let data = md.data(using: .utf8) {
            try? data.write(to: url, options: .atomic)
            model.ratingsBackupURL = url
        }
    }
}

// MARK: - iOS Server Connection Sheet

@MainActor
private final class IOSConnectionForm: ObservableObject {
    @Published var address = ""
    @Published var alternate = ""
    @Published var username = ""
    @Published var password = ""
    @Published var quickCode: String?
    @Published var copiedCode = false
    @Published var error: String?
    @Published var loading = false
    var task: Task<Void, Never>?
}

struct IOSConnectionSheet: View {
    @ObservedObject var store: VesperStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var form = IOSConnectionForm()

    var body: some View {
        NavigationStack {
            Form {
                Section("服务器地址") {
                    TextField("https://jellyfin.example.com", text: $form.address)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("备用地址（可选）", text: $form.alternate)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .listRowBackground(Cinema.surface)

                Section("账户密码") {
                    TextField("用户名", text: $form.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("密码", text: $form.password)
                }
                .listRowBackground(Cinema.surface)

                if let code = form.quickCode {
                    Section("Quick Connect") {
                        HStack {
                            Text(code)
                                .font(.system(size: 20, weight: .bold, design: .monospaced).monospacedDigit())
                            Spacer()
                            Button(form.copiedCode ? "已复制" : "复制") {
                                PlatformClipboard.copyText(code)
                                form.copiedCode = true
                            }
                            Button("取消") { cancelQuickConnect() }
                                .foregroundStyle(Cinema.secondary)
                        }
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("请在 Jellyfin 控制台确认授权…")
                                .font(.system(size: 12))
                                .foregroundStyle(Cinema.secondary)
                        }
                    }
                    .listRowBackground(Cinema.surface)
                }

                if let error = form.error {
                    Section {
                        Text(error)
                            .font(.system(size: 12))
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
                            if form.loading && form.quickCode == nil {
                                ProgressView()
                            } else {
                                Text("登录")
                                    .font(.system(size: 15, weight: .semibold))
                            }
                            Spacer()
                        }
                    }
                    .disabled(form.loading || form.address.isEmpty || form.username.isEmpty)

                    Button("使用 Quick Connect 授权登录") {
                        startQuickConnect()
                    }
                    .disabled(form.loading || form.address.isEmpty)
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
                    form.address = session.address.absoluteString
                    form.alternate = session.alternateAddress?.absoluteString ?? ""
                    form.username = session.userName
                }
            }
            .onDisappear {
                form.task?.cancel()
            }
        }
    }

    private func signIn() {
        form.loading = true
        form.error = nil
        form.quickCode = nil
        form.task = Task {
            defer { form.loading = false }
            do {
                try await store.signIn(
                    address: form.address,
                    alternate: form.alternate,
                    username: form.username,
                    password: form.password
                )
                form.password = ""
                dismiss()
            } catch {
                if !Task.isCancelled { form.error = error.localizedDescription }
            }
        }
    }

    private func cancelQuickConnect() {
        form.task?.cancel()
        form.task = nil
        form.quickCode = nil
        form.loading = false
    }

    private func startQuickConnect() {
        form.loading = true
        form.error = nil
        form.copiedCode = false
        form.task = Task {
            defer { form.loading = false; form.quickCode = nil }
            do {
                let alt = form.alternate.trimmingCharacters(in: .whitespacesAndNewlines)
                if !alt.isEmpty { _ = try JellyfinClient.parseAddress(alt) }
                let client = try store.publicClient(address: form.address)
                _ = try await client.serverInfo()
                let quick = try await client.initiateQuickConnect()
                form.quickCode = quick.code
                for _ in 0..<60 {
                    try await Task.sleep(for: .seconds(2))
                    if try await client.quickConnectStatus(secret: quick.secret).authenticated == true {
                        try await store.finishQuickConnect(client: client, alternate: form.alternate, secret: quick.secret)
                        dismiss()
                        return
                    }
                }
                form.error = "授权等待超时，请重试。"
            } catch {
                if !Task.isCancelled { form.error = error.localizedDescription }
            }
        }
    }
}
#endif

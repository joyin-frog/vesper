#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Top-Level Card-Based Settings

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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var statusDotColor: Color {
        if store.demo { return Cinema.secondary }
        if store.connected { return store.credentialNotice == nil ? Cinema.online : Cinema.amber }
        if store.showingOfflineCache { return Cinema.amber }
        return Cinema.muted
    }

    private var connectionBadgeLabel: String {
        if store.connected {
            return store.credentialNotice == nil ? "已连接" : "凭证需更新"
        }
        if store.showingOfflineCache { return "离线缓存" }
        return "未连接"
    }

    private var activeServicesSummary: String {
        var count = 0
        if store.hasTMDBCredential && store.tmdbAutoEnrichmentEnabled { count += 1 }
        if store.hasMDBListAPIKey && store.externalRatingsEnabled { count += 1 }
        if store.hasAssrtToken || store.hasOpenSubtitlesAPIKey || store.builtinPublicSubtitleEnabled { count += 1 }
        if store.canUseAITranslation { count += 1 }
        return count > 0 ? "\(count) 项已启用" : "未配置"
    }

    private var subtitleSummary: String {
        player.autoBilingualSubtitles
            ? "\(player.subtitleStylePreset.title) · 双语"
            : player.subtitleStylePreset.title
    }

    private var cacheSummary: String? {
        guard store.cacheSizeBytes > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: Int64(store.cacheSizeBytes), countStyle: .file)
    }

    var body: some View {
        IOSSettingsScrollPage {
            serverCard

            IOSSettingsCard(title: "观影与智能") {
                NavigationLink {
                    IOSPlaybackSettingsView(store: store, player: player)
                } label: {
                    IOSSettingsNavRow(
                        title: "播放与画质",
                        symbol: "play.rectangle",
                        trailing: store.policy.title
                    )
                }
                .buttonStyle(IOSSettingsRowButtonStyle())

                IOSSettingsCardDivider(insetLeading: 58)

                NavigationLink {
                    IOSSubtitleSettingsView(player: player)
                } label: {
                    IOSSettingsNavRow(
                        title: "字幕与智能双语",
                        symbol: "captions.bubble",
                        trailing: subtitleSummary
                    )
                }
                .buttonStyle(IOSSettingsRowButtonStyle())

                IOSSettingsCardDivider(insetLeading: 58)

                NavigationLink {
                    IOSMediaServicesSettingsView(store: store)
                } label: {
                    IOSSettingsNavRow(
                        title: "媒体服务与 AI 翻译",
                        symbol: "sparkles",
                        trailing: activeServicesSummary
                    )
                }
                .buttonStyle(IOSSettingsRowButtonStyle())
            }

            IOSSettingsCard(title: "外观") {
                appearanceSelector
                    .padding(12)
            }

            IOSSettingsCard(title: "发现与本地") {
                Button(action: onOpenYearReview) {
                    IOSSettingsNavRow(
                        title: "年度观影回顾",
                        symbol: "sparkles.rectangle.stack"
                    )
                }
                .buttonStyle(IOSSettingsRowButtonStyle())
                .disabled(!store.connected && !store.demo)
                .opacity((store.connected || store.demo) ? 1 : 0.45)

                IOSSettingsCardDivider(insetLeading: 58)

                Button(action: onOpenLocal) {
                    IOSSettingsNavRow(
                        title: "打开本地视频文件",
                        symbol: "folder"
                    )
                }
                .buttonStyle(IOSSettingsRowButtonStyle())
            }

            IOSSettingsCard(title: "维护与关于") {
                NavigationLink {
                    IOSMaintenanceSettingsView(store: store, player: player)
                } label: {
                    IOSSettingsNavRow(
                        title: "缓存与诊断日志",
                        symbol: "internaldrive",
                        trailing: cacheSummary
                    )
                }
                .buttonStyle(IOSSettingsRowButtonStyle())

                IOSSettingsCardDivider(insetLeading: 58)

                HStack(spacing: 12) {
                    IOSSettingsIconTile(symbol: "info.circle")
                    Text("版本")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Cinema.text)
                    Spacer(minLength: 8)
                    Text("v\(AppVersion.marketing) (\(AppVersion.build))")
                        .font(.footnote.monospaced())
                        .foregroundStyle(Cinema.secondary)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 50)
            }
        }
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

    // MARK: - Server Hero Card

    private var serverCard: some View {
        IOSSettingsCard(title: "服务器与账户") {
            if let session = store.session {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous)
                                .fill(Cinema.tonalFill)
                                .frame(width: 40, height: 40)
                            Image(systemName: "server.rack")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Cinema.text)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(session.serverName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Cinema.text)
                                    .lineLimit(1)
                                Text("·")
                                    .font(.footnote)
                                    .foregroundStyle(Cinema.muted)
                                Text(session.userName)
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(Cinema.secondary)
                                    .lineLimit(1)
                            }
                            Text(session.address.absoluteString)
                                .font(.caption.monospaced())
                                .foregroundStyle(Cinema.muted)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 6)

                        HStack(spacing: 5) {
                            Circle()
                                .fill(statusDotColor)
                                .frame(width: 6, height: 6)
                            Text(connectionBadgeLabel)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Cinema.secondary)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Cinema.tonalFill, in: Capsule())
                    }

                    if let notice = store.credentialNotice {
                        HStack(spacing: 8) {
                            Image(systemName: "key")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Cinema.amber)
                            Text(notice)
                                .font(.caption)
                                .foregroundStyle(Cinema.amber)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Cinema.amber.opacity(0.10), in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                    }

                    if let alternate = session.alternateAddress {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("备用地址")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(Cinema.secondary)
                                Text(alternate.absoluteString)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(Cinema.muted)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            if let ms = alternateLatency {
                                Text("\(ms) ms")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(Cinema.secondary)
                            }
                            Button(probing ? "测速中…" : "测速") {
                                probeAlternate(alternate)
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Cinema.text)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(Cinema.tonalFill, in: Capsule())
                            .buttonStyle(.plain)
                            .disabled(probing)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(Cinema.tonalFill, in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                    }

                    HStack(spacing: 8) {
                        if !store.connected {
                            Button {
                                reconnect()
                            } label: {
                                Text(reconnecting ? "重连中…" : "重新连接")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(Cinema.primaryText)
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: 38)
                                    .background(Cinema.primaryFill, in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(reconnecting)
                        }

                        Button {
                            showingConnect = true
                        } label: {
                            Text("切换服务器")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(Cinema.text)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 38)
                                .background(Cinema.tonalFill, in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            confirmDisconnect = true
                        } label: {
                            Text("退出登录")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(Color.red.opacity(0.88))
                                .padding(.horizontal, 14)
                                .frame(minHeight: 38)
                                .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            } else {
                Button {
                    IOSHaptics.light()
                    showingConnect = true
                } label: {
                    HStack(spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous)
                                .fill(Cinema.primaryFill)
                                .frame(width: 40, height: 40)
                            Image(systemName: "server.rack")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Cinema.primaryText)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("连接 Jellyfin 服务器")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Cinema.text)
                            Text("登录私人媒体库，同步播放进度与片源")
                                .font(.caption)
                                .foregroundStyle(Cinema.secondary)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Cinema.muted)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(IOSSettingsRowButtonStyle())
            }

            IOSSettingsCardDivider(insetLeading: 58)

            IOSSettingsToggleRow(
                title: "预览片库模式",
                symbol: "film.stack",
                isOn: Binding(
                    get: { store.demo },
                    set: { store.setDemo($0) }
                )
            )
        }
    }

    // MARK: - Dedicated Appearance Switcher Card

    private var appearanceSelector: some View {
        HStack(spacing: 6) {
            ForEach(AppearanceMode.allCases, id: \.self) { mode in
                let active = store.appearanceMode == mode
                Button {
                    IOSHaptics.selection()
                    if reduceMotion {
                        store.appearanceMode = mode
                    } else {
                        withAnimation(.easeOut(duration: 0.18)) {
                            store.appearanceMode = mode
                        }
                    }
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: mode.symbol)
                            .font(.subheadline.weight(active ? .semibold : .regular))
                        Text(mode.title)
                            .font(.caption.weight(active ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(active ? Cinema.primaryText : Cinema.secondary)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 54)
                    .background {
                        RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous)
                            .fill(active ? Cinema.primaryFill : Cinema.tonalFill)
                    }
                    .contentShape(RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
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
        IOSSettingsScrollPage {
            IOSSettingsCard(title: "视频与串流") {
                IOSSettingsPickerRow(title: "播放策略", selection: $store.policy) {
                    ForEach(PlaybackPolicy.allCases) { policy in
                        Text(policy.title).tag(policy)
                    }
                }

                IOSSettingsCardDivider()

                IOSSettingsToggleRow(title: "HDR 直出（硬件加速）", isOn: $player.hdrPassthrough)

                IOSSettingsCardDivider()

                IOSSettingsPickerRow(title: "杜比视界解码", selection: $player.dolbyVisionMode) {
                    ForEach(ColorPipeline.DolbyVisionMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }

                IOSSettingsCardDivider()

                IOSSettingsPickerRow(title: "网络缓存大小", selection: $player.playbackBufferMB) {
                    ForEach(PlaybackSession.bufferPresetsMB, id: \.self) { mb in
                        Text("\(mb) MB").tag(mb)
                    }
                }
            }

            IOSSettingsCard(title: "观影自动化") {
                IOSSettingsToggleRow(title: "自动跳过片头", isOn: $player.autoSkipIntro)
                IOSSettingsCardDivider()
                IOSSettingsToggleRow(title: "片尾自动切下一集", isOn: $player.skipOutroToNext)
                IOSSettingsCardDivider()
                IOSSettingsToggleRow(title: "播完自动连播下一集", isOn: $player.autoPlayNextEpisode)
                IOSSettingsCardDivider()
                IOSSettingsToggleRow(title: "拔出耳机 / 切换音频自动暂停", isOn: $player.pauseOnAudioOutputChange)
            }

            IOSSettingsCard(title: "默认语言偏好") {
                IOSSettingsPickerRow(title: "偏好音轨语言", selection: $audioLanguage) {
                    Text("原声优先").tag("auto")
                    Text("中文").tag("zho")
                    Text("英语").tag("eng")
                    Text("日语").tag("jpn")
                    Text("韩语").tag("kor")
                }
                .onChange(of: audioLanguage) { _, newValue in
                    store.defaults.set(newValue, forKey: "audioLanguage")
                }

                IOSSettingsCardDivider()

                IOSSettingsPickerRow(title: "偏好字幕语言", selection: $subtitleLanguage) {
                    Text("中文优先").tag("chi")
                    Text("英语").tag("eng")
                    Text("日语").tag("jpn")
                }
                .onChange(of: subtitleLanguage) { _, newValue in
                    store.defaults.set(newValue, forKey: "subtitleLanguage")
                    store.syncAutomationCoordinators()
                }
            }
        }
        .navigationTitle("播放与画质")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Subpage 2: Streamlined Subtitle Appearance & Smart Bilingual

private struct IOSSubtitleSettingsView: View {
    @Bindable var player: PlaybackSession
    @State private var resetNotice = false

    var body: some View {
        IOSSettingsScrollPage {
            IOSSettingsCard(
                title: "智能匹配",
                footer: "自动识别单语、内嵌双语与特效字幕；外语片自动补齐对照副字幕，中文电影与已含双语的字幕不重复叠加。"
            ) {
                IOSSettingsToggleRow(title: "智能双语字幕", isOn: $player.autoBilingualSubtitles)
            }

            IOSSettingsCard(title: "字幕样式与排版") {
                IOSSettingsPickerRow(title: "字幕配色", selection: $player.subtitleStylePreset) {
                    ForEach(SubtitleStylePreset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }

                Text(player.subtitleStylePreset.subtitle)
                    .font(.caption)
                    .foregroundStyle(Cinema.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)

                IOSSettingsCardDivider()

                IOSSettingsPickerRow(title: "字幕字号", selection: $player.subtitleScale) {
                    Text("小").tag(0.85)
                    Text("标准").tag(1.0)
                    Text("大").tag(1.25)
                }

                IOSSettingsCardDivider()

                IOSSettingsPickerRow(title: "字幕字体", selection: $player.subtitleFont) {
                    ForEach(PlaybackSession.subtitleFonts, id: \.1) { label, name in
                        Text(label).tag(name)
                    }
                }

                IOSSettingsCardDivider()

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("字幕高度")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Cinema.text)
                        Spacer()
                        Text(SubtitleRenderConfig.formattedPositionOffset(player.subtitlePosition))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Cinema.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { SubtitleRenderConfig.defaultPosition - player.subtitlePosition },
                            set: { player.subtitlePosition = SubtitleRenderConfig.clampPosition(SubtitleRenderConfig.defaultPosition - $0.rounded()) }
                        ),
                        in: 0...50
                    )
                    .tint(Cinema.text)
                    .accessibilityLabel("字幕高度")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                IOSSettingsCardDivider()

                IOSSettingsToggleRow(title: "宽屏允许落入下黑边", isOn: $player.subtitleUseMargins)
            }

            IOSSettingsCard {
                Button {
                    IOSHaptics.light()
                    player.resetSubtitleAppearance()
                    resetNotice = true
                } label: {
                    HStack {
                        Text("恢复默认字幕外观")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Cinema.text)
                        Spacer()
                        if resetNotice {
                            Text("已恢复")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Cinema.online)
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(IOSSettingsRowButtonStyle())
            }
        }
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

        IOSSettingsScrollPage {
            // 1. Subtitle Sources & Priority
            IOSSettingsCard(title: "在线字幕源") {
                IOSSettingsToggleRow(title: "自动下载缺失字幕", isOn: $store.autoDownloadSubtitlesEnabled)

                ForEach(Array(store.subtitleProviderOrder.enumerated()), id: \.element.id) { index, kind in
                    IOSSettingsCardDivider()
                    HStack(spacing: 10) {
                        Circle()
                            .fill(providerDotColor(for: kind))
                            .frame(width: 7, height: 7)
                        Text("\(index + 1). \(kind.displayName)")
                            .font(.subheadline.weight(.medium).monospacedDigit())
                            .foregroundStyle(Cinema.text)
                        Spacer()
                        if kind == .builtinPublic {
                            Toggle("", isOn: $store.builtinPublicSubtitleEnabled)
                                .labelsHidden()
                                .tint(Cinema.online)
                        }
                        HStack(spacing: 2) {
                            Button {
                                IOSHaptics.selection()
                                store.moveSubtitleProvider(from: index, to: index - 1)
                            } label: {
                                Image(systemName: "chevron.up")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(index == 0 ? Cinema.muted.opacity(0.4) : Cinema.secondary)
                                    .frame(width: 32, height: 32)
                            }
                            .buttonStyle(.plain)
                            .disabled(index == 0)

                            Button {
                                IOSHaptics.selection()
                                store.moveSubtitleProvider(from: index, to: index + 1)
                            } label: {
                                Image(systemName: "chevron.down")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(index == store.subtitleProviderOrder.count - 1 ? Cinema.muted.opacity(0.4) : Cinema.secondary)
                                    .frame(width: 32, height: 32)
                            }
                            .buttonStyle(.plain)
                            .disabled(index == store.subtitleProviderOrder.count - 1)
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                }

                IOSSettingsCardDivider()

                IOSKeychainRow(title: "伪射手 Token", placeholder: "粘贴伪射手 Token", model: assrtModel) { hasKey in
                    store.hasAssrtToken = hasKey
                    if hasKey { store.onlineSubtitleSearchEnabled = true }
                    store.syncAutomationCoordinators()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                IOSSettingsCardDivider()

                IOSKeychainRow(title: "OpenSubtitles Key", placeholder: "粘贴 OpenSubtitles API Key", model: openSubtitlesModel) { hasKey in
                    store.hasOpenSubtitlesAPIKey = hasKey
                    if hasKey { store.onlineSubtitleSearchEnabled = true }
                    store.syncAutomationCoordinators()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                if subtitleQueue.assrtCooldownUntil != nil || subtitleQueue.openSubtitlesCooldownUntil != nil {
                    IOSSettingsCardDivider()
                    Button {
                        Task { await subtitleQueue.resetCooldownsAndNegativeCache() }
                    } label: {
                        HStack {
                            Text("重置限流冷却")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Cinema.amber)
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 46)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(IOSSettingsRowButtonStyle())
                }
            }

            // 2. AI Subtitle Translation (BYOK OpenAI Compatible)
            IOSSettingsCard(
                title: "AI 字幕翻译（OpenAI 兼容）",
                footer: "所有 API Key 仅加密存于系统钥匙串，不会写入导出配置。译文按字幕内容哈希本地缓存。"
            ) {
                IOSSettingsToggleRow(
                    title: "启用 AI 字幕翻译",
                    isOn: Binding(
                        get: { store.aiTranslationSettings.enabled },
                        set: { store.aiTranslationSettings.enabled = $0 }
                    )
                )

                IOSSettingsCardDivider()

                IOSSettingsToggleRow(
                    title: "无中文字幕时自动触发",
                    isOn: Binding(
                        get: { store.aiTranslationSettings.autoFallbackWhenMissingChinese },
                        set: { store.aiTranslationSettings.autoFallbackWhenMissingChinese = $0 }
                    )
                )
                .disabled(!store.aiTranslationSettings.enabled)
                .opacity(store.aiTranslationSettings.enabled ? 1 : 0.45)

                IOSSettingsCardDivider()

                IOSSettingsPickerRow(
                    title: "模型服务",
                    selection: Binding(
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
                    )
                ) {
                    ForEach(aiPresets) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }

                IOSSettingsCardDivider()

                HStack(spacing: 12) {
                    Text("模型名称")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Cinema.text)
                    TextField(
                        store.aiTranslationSettings.preset.defaultModel,
                        text: Binding(
                            get: { store.aiTranslationSettings.model },
                            set: { store.aiTranslationSettings.model = $0 }
                        )
                    )
                    .font(.subheadline.monospaced())
                    .foregroundStyle(Cinema.secondary)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 48)

                if store.aiTranslationSettings.preset == .custom {
                    IOSSettingsCardDivider()
                    HStack(spacing: 12) {
                        Text("接口地址")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Cinema.text)
                        TextField(
                            "https://api.example.com/v1",
                            text: Binding(
                                get: { store.aiTranslationSettings.customBaseURL },
                                set: { store.aiTranslationSettings.customBaseURL = $0 }
                            )
                        )
                        .font(.subheadline.monospaced())
                        .foregroundStyle(Cinema.secondary)
                        .keyboardType(.URL)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                }

                IOSSettingsCardDivider()

                IOSKeychainRow(title: "AI API Key", placeholder: "输入 OpenAI 兼容 API Key", model: aiKeyModel) { hasKey in
                    store.hasAITranslationAPIKey = hasKey
                    aiVerifyMessage = nil
                    aiVerifySuccess = nil
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                IOSSettingsCardDivider()

                Button {
                    verifyAI()
                } label: {
                    HStack {
                        Text(verifyingAI ? "正在测试连接…" : "测试 AI 模型连接")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Cinema.text)
                        Spacer()
                        if verifyingAI {
                            ProgressView().controlSize(.small)
                        } else if let ok = aiVerifySuccess {
                            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(ok ? Cinema.online : Cinema.amber)
                        } else {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Cinema.muted)
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(IOSSettingsRowButtonStyle())
                .disabled(verifyingAI || store.aiTranslationSettings.resolvedBaseURL == nil)

                if let msg = aiVerifyMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(aiVerifySuccess == true ? Cinema.online : Cinema.amber)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                }

                IOSSettingsCardDivider()

                HStack(spacing: 10) {
                    Text("翻译缓存")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Cinema.text)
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
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Cinema.text)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Cinema.tonalFill, in: Capsule())
                        .buttonStyle(.plain)
                        .disabled(clearingAICache)
                    }
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 48)
            }

            // 3. Metadata & Ratings
            IOSSettingsCard(title: "元数据刮削与外部评分") {
                IOSSettingsToggleRow(title: "TMDB 自动补齐封面与简介", isOn: $store.tmdbAutoEnrichmentEnabled)

                IOSSettingsCardDivider()

                IOSKeychainRow(title: "TMDB API Key", placeholder: "输入 TMDB API Key / Token", model: tmdbModel) { hasKey in
                    store.hasTMDBCredential = hasKey
                    store.syncAutomationCoordinators()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                IOSSettingsCardDivider()

                IOSSettingsToggleRow(title: "外部多平台评分（IMDb / 烂番茄）", isOn: $store.externalRatingsEnabled)

                IOSSettingsCardDivider()

                IOSKeychainRow(title: "MDBList API Key", placeholder: "输入 MDBList API Key", model: mdblistModel) { hasKey in
                    store.hasMDBListAPIKey = hasKey
                    store.syncAutomationCoordinators()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                IOSSettingsCardDivider()

                HStack {
                    Text("个人评分与影评")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Cinema.text)
                    Spacer()
                    Text("\(personalRatings.activeRecordCount) 条")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(Cinema.secondary)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 48)

                if personalRatings.activeRecordCount > 0 {
                    IOSSettingsCardDivider()
                    if let url = ratingsBackupURL {
                        ShareLink(item: url) {
                            HStack(spacing: 10) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.subheadline.weight(.medium))
                                Text("导出个人影评（Markdown）")
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                            }
                            .foregroundStyle(Cinema.text)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 48)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(IOSSettingsRowButtonStyle())
                    } else {
                        Button {
                            prepareRatingsExport()
                        } label: {
                            HStack {
                                Text("准备导出个人影评")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(Cinema.text)
                                Spacer()
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 48)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(IOSSettingsRowButtonStyle())
                    }
                }
            }
        }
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
        IOSSettingsScrollPage {
            IOSSettingsCard(title: "缓存与记录") {
                if !store.hiddenContinueWatchingIDs.isEmpty {
                    Button {
                        Task {
                            await store.restoreHiddenContinueWatching()
                            notice = "已恢复所有隐藏续看项。"
                        }
                    } label: {
                        HStack {
                            Text("恢复已隐藏续看")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Cinema.text)
                            Spacer()
                            Text("\(store.hiddenContinueWatchingIDs.count) 项")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(Cinema.secondary)
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(IOSSettingsRowButtonStyle())

                    IOSSettingsCardDivider()
                }

                Button {
                    clearCache()
                } label: {
                    HStack {
                        Text(clearingCache ? "清除缓存中…" : "清除本地缓存")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Cinema.text)
                        Spacer()
                        if store.cacheSizeBytes > 0 {
                            Text(ByteCountFormatter.string(fromByteCount: Int64(store.cacheSizeBytes), countStyle: .file))
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(Cinema.secondary)
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(IOSSettingsRowButtonStyle())
                .disabled(clearingCache)
            }

            IOSSettingsCard(title: "诊断") {
                if let logURL = diagnosticsFileURL {
                    ShareLink(item: logURL) {
                        HStack(spacing: 10) {
                            IOSSettingsIconTile(symbol: "doc.text")
                            Text("导出脱敏诊断日志")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Cinema.text)
                            Spacer()
                            Image(systemName: "square.and.arrow.up")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(Cinema.secondary)
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 50)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(IOSSettingsRowButtonStyle())
                } else {
                    Button {
                        Task { await prepareDiagnosticsLogFile() }
                    } label: {
                        HStack {
                            Text("准备诊断日志")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Cinema.text)
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(IOSSettingsRowButtonStyle())
                }
            }

            if let notice {
                Text(notice)
                    .font(.footnote)
                    .foregroundStyle(Cinema.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
            }
        }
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

// MARK: - Card Primitives

private struct IOSSettingsScrollPage<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var isRegular: Bool { horizontalSizeClass == .regular }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                content
            }
            .frame(maxWidth: isRegular ? 680 : .infinity, alignment: .leading)
            .padding(.horizontal, isRegular ? 28 : 16)
            .padding(.top, 12)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(Cinema.background.ignoresSafeArea())
    }
}

private struct IOSSettingsCard<Content: View>: View {
    var title: String? = nil
    var footer: String? = nil
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isLight = colorScheme == .light
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Cinema.secondary)
                    .padding(.horizontal, 6)
            }

            VStack(spacing: 0) {
                content
            }
            .background(Cinema.surface, in: RoundedRectangle(cornerRadius: Cinema.radiusOverlay, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Cinema.radiusOverlay, style: .continuous)
                    .strokeBorder(Cinema.cardBorder(isLight ? 0.08 : 0.09), lineWidth: Cinema.hairlineWidth)
                    .allowsHitTesting(false)
            }
            .shadow(
                color: .black.opacity(isLight ? 0.045 : 0),
                radius: isLight ? 10 : 0,
                y: isLight ? 2 : 0
            )

            if let footer {
                Text(footer)
                    .font(.caption)
                    .foregroundStyle(Cinema.muted)
                    .lineSpacing(3)
                    .padding(.horizontal, 6)
            }
        }
    }
}

private struct IOSSettingsCardDivider: View {
    var insetLeading: CGFloat = 16

    var body: some View {
        Rectangle()
            .fill(Cinema.sidebarDivider)
            .frame(height: 0.5)
            .padding(.leading, insetLeading)
    }
}

private struct IOSSettingsIconTile: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Cinema.text)
            .frame(width: 30, height: 30)
            .background(Cinema.tonalFill, in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
    }
}

private struct IOSSettingsNavRow: View {
    let title: String
    let symbol: String
    var trailing: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            IOSSettingsIconTile(symbol: symbol)
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Cinema.text)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(.footnote)
                    .foregroundStyle(Cinema.secondary)
                    .lineLimit(1)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Cinema.muted)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

private struct IOSSettingsToggleRow: View {
    let title: String
    var symbol: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 12) {
            if let symbol {
                IOSSettingsIconTile(symbol: symbol)
            }
            Toggle(isOn: $isOn) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Cinema.text)
            }
            .tint(Cinema.online)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 50)
    }
}

private struct IOSSettingsPickerRow<SelectionValue: Hashable, Content: View>: View {
    let title: String
    @Binding var selection: SelectionValue
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Cinema.text)
            Spacer(minLength: 8)
            Picker(title, selection: $selection) {
                content
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .tint(Cinema.secondary)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 50)
    }
}

private struct IOSSettingsRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Cinema.tonalFill : Color.clear)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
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
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.red.opacity(0.08), in: Capsule())
                    .buttonStyle(.plain)
                    .disabled(model.busy)
                } else if !model.adding {
                    Button("配置") {
                        model.beginAdding()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Cinema.text)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Cinema.tonalFill, in: Capsule())
                    .buttonStyle(.plain)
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
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Cinema.tonalFill, in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))

                    Button("保存") {
                        Task {
                            await model.saveAndVerify()
                            onChanged(model.maskedKey != nil)
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Cinema.primaryText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Cinema.primaryFill, in: Capsule())
                    .buttonStyle(.plain)
                    .disabled(model.trimmedInput.isEmpty || model.busy)

                    Button("取消") {
                        model.cancelAdding()
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Cinema.secondary)
                    .buttonStyle(.plain)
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

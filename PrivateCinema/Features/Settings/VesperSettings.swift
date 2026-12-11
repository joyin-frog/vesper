import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct VesperConfiguration: Codable, Equatable {
    static let currentVersion = 1
    private static let supportedSubtitleFonts: Set<String> = [
        "PingFang SC", "PingFang TC", "Songti SC", "Heiti SC"
    ]
    let version: Int
    let policy: PlaybackPolicy
    let pauseOnAudioOutputChange: Bool
    let autoPlayNextEpisode: Bool
    let playbackBufferMB: Int
    let skipIntroEnabled: Bool
    let hdrPassthrough: Bool
    let subtitleScale: Double
    let subtitlePosition: Double
    let subtitleFont: String
    let preserveSubtitleStyle: Bool
    let useVibrancy: Bool

    init(
        version: Int = currentVersion,
        policy: PlaybackPolicy,
        pauseOnAudioOutputChange: Bool = true,
        autoPlayNextEpisode: Bool = true,
        playbackBufferMB: Int = 512,
        skipIntroEnabled: Bool = true,
        hdrPassthrough: Bool = true,
        subtitleScale: Double = 1.0,
        subtitlePosition: Double = 100,
        subtitleFont: String = "PingFang SC",
        preserveSubtitleStyle: Bool = true,
        useVibrancy: Bool = false
    ) {
        self.version = version
        self.policy = policy
        self.pauseOnAudioOutputChange = pauseOnAudioOutputChange
        self.autoPlayNextEpisode = autoPlayNextEpisode
        self.playbackBufferMB = PlaybackSession.normalizeBufferMB(playbackBufferMB)
        self.skipIntroEnabled = skipIntroEnabled
        self.hdrPassthrough = hdrPassthrough
        self.subtitleScale = min(max(subtitleScale, 0.6), 1.8)
        self.subtitlePosition = subtitlePosition.isFinite ? min(max(subtitlePosition, 50), 100) : 100
        self.subtitleFont = Self.supportedSubtitleFonts.contains(subtitleFont) ? subtitleFont : "PingFang SC"
        self.preserveSubtitleStyle = preserveSubtitleStyle
        self.useVibrancy = useVibrancy
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        policy = try container.decode(PlaybackPolicy.self, forKey: .policy)
        pauseOnAudioOutputChange = try container.decodeIfPresent(Bool.self, forKey: .pauseOnAudioOutputChange) ?? true
        autoPlayNextEpisode = try container.decodeIfPresent(Bool.self, forKey: .autoPlayNextEpisode) ?? true
        let decodedBuffer = try container.decodeIfPresent(Int.self, forKey: .playbackBufferMB) ?? 512
        playbackBufferMB = PlaybackSession.normalizeBufferMB(decodedBuffer)
        skipIntroEnabled = try container.decodeIfPresent(Bool.self, forKey: .skipIntroEnabled) ?? true
        hdrPassthrough = try container.decodeIfPresent(Bool.self, forKey: .hdrPassthrough) ?? true
        let decodedScale = try container.decodeIfPresent(Double.self, forKey: .subtitleScale) ?? 1.0
        subtitleScale = decodedScale.isFinite ? min(max(decodedScale, 0.6), 1.8) : 1.0
        let decodedPosition = try container.decodeIfPresent(Double.self, forKey: .subtitlePosition) ?? 100
        subtitlePosition = decodedPosition.isFinite ? min(max(decodedPosition, 50), 100) : 100
        let decodedFont = try container.decodeIfPresent(String.self, forKey: .subtitleFont) ?? "PingFang SC"
        subtitleFont = Self.supportedSubtitleFonts.contains(decodedFont) ? decodedFont : "PingFang SC"
        preserveSubtitleStyle = try container.decodeIfPresent(Bool.self, forKey: .preserveSubtitleStyle) ?? true
        useVibrancy = try container.decodeIfPresent(Bool.self, forKey: .useVibrancy) ?? false
    }

    static func decode(from data: Data) throws -> VesperConfiguration {
        let config = try JSONDecoder().decode(VesperConfiguration.self, from: data)
        guard config.version == currentVersion else {
            throw NSError(domain: "VesperConfiguration", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "此配置版本不受支持。"])
        }
        return config
    }
}

struct VesperSettings: View {
    @ObservedObject var store: VesperStore
    @Bindable var player: PlaybackSession
    @StateObject private var state = SettingsState()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                BrowseScrollOffsetReader(coordinateSpaceName: "settings-scroll")

                header

                VStack(alignment: .leading, spacing: 16) {
                    switch state.tab {
                    case .general: generalTab
                    case .servers: serversTab
                    case .playback: playbackTab
                    case .subtitles: subtitlesTab
                    }
                    if let message = state.message {
                        Text(message)
                            .font(.system(size: 12))
                            .foregroundStyle(Cinema.secondary)
                            .padding(.horizontal, 4)
                    }
                }
            }
            .frame(maxWidth: 780, alignment: .leading)
            .padding(.top, Cinema.toolbarHeight + 18)
            .padding(.horizontal, Cinema.sidePadding)
            .padding(.bottom, 96)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .coordinateSpace(name: "settings-scroll")
        .scrollIndicators(.hidden)
        .foregroundStyle(Cinema.text)
        .sheet(isPresented: $state.connect) { ConnectionView(store: store) }
        .confirmationDialog(
            "断开当前 Jellyfin 服务器？",
            isPresented: $state.confirmDisconnect,
            titleVisibility: .visible
        ) {
            Button("断开连接", role: .destructive) {
                player.close()
                store.signOut()
                state.message = nil
                state.alternateLatency = nil
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将停止当前播放，并清除此账户保存在本机的登录凭证、搜索历史与离线片库缓存。")
        }
        .onChange(of: state.tab) { _, _ in
            state.message = nil
        }
        .onChange(of: store.session) { oldSession, newSession in
            state.alternateLatency = nil
            if let oldSession,
               oldSession.serverID != newSession?.serverID || oldSession.userID != newSession?.userID {
                player.close()
            }
        }
        .task(id: store.session?.userID) {
            await store.refreshCacheMetadata()
        }
    }

    // MARK: - Integrated Page Header & Segmented Tab Bar

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text("设置")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(Cinema.text)
                Text("服务器连接、Metal 播放引擎、字幕与外观偏好")
                    .font(.system(size: 13))
                    .foregroundStyle(Cinema.secondary)
            }

            HStack(spacing: 6) {
                ForEach(SettingsTab.allCases) { tab in
                    let active = state.tab == tab
                    Button {
                        state.tab = tab
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: tab.symbol)
                                .font(.system(size: 12, weight: .medium))
                            Text(tab.title)
                                .font(.system(size: 12, weight: active ? .semibold : .medium))
                        }
                        .foregroundStyle(active ? Cinema.background : Color.white.opacity(0.68))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(
                            active ? Color.white : Color.white.opacity(0.06),
                            in: Capsule()
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                }
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: - Tab 1: General

    private var generalTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsCard {
                settingsRow(title: "窗口材质", subtitle: "影院深黑或跟随系统磨砂透视") {
                    Button {
                        store.useVibrancy.toggle()
                    } label: {
                        Text(store.useVibrancy ? "macOS 透视" : "影院深黑")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Cinema.text)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.10), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                }

                cardDivider

                settingsRow(
                    title: "海报与目录缓存",
                    subtitle: store.cachedAt.map { "加速封面加载与首屏秒开（不下载视频） · 上次同步 \(Self.cacheDateFormatter.string(from: $0))" } ?? "加速封面加载与首屏秒开，不下载视频文件"
                ) {
                    Button {
                        clearOfflineAndArtworkCache()
                    } label: {
                        Text(state.clearingCache ? "清除中…" : "清除缓存")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Cinema.text)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.10), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .disabled(state.clearingCache)
                }

                if !store.hiddenContinueWatchingIDs.isEmpty {
                    cardDivider

                    settingsRow(
                        title: "已隐藏的继续观看",
                        subtitle: "当前隐藏了 \(store.hiddenContinueWatchingIDs.count) 部影片或剧集（再次播放时也会自动恢复）"
                    ) {
                        pillButton("全部恢复") {
                            Task {
                                await store.restoreHiddenContinueWatching()
                                state.message = "已恢复所有隐藏的继续观看项目。"
                            }
                        }
                    }
                }

                cardDivider

                settingsRow(title: "设计预览片库", subtitle: "离线查看内置示例海报与交互布局") {
                    obsidianToggle(label: "设计预览片库", isOn: Binding(get: { store.demo }, set: {
                        store.setDemo($0)
                        if !$0 { Task { await store.restore() } }
                    }))
                }
            }

            settingsCard {
                settingsRow(title: "配置与脱敏日志", subtitle: "配置不含登录凭证；日志导出自动遮蔽 Token 与认证头") {
                    HStack(spacing: 8) {
                        pillButton("导出配置", action: exportConfiguration)
                        pillButton("导入配置", action: importConfiguration)
                        pillButton("导出日志", action: exportLogs)
                    }
                }
            }

            settingsCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("常用快捷键")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Cinema.text)
                    Text("空格 / K 播放暂停 · ←/→ 快退进 10 秒（长按 → 2×） · J/L 15 秒 · Tab 跳片头 · E 选集 · [/] 上下集 · F 全屏 · I 诊断 · M 静音 · Esc 收起 · ⌘K 搜索 · ⌘O 本地文件 · ⌘[/] 后退前进 · ⌃⌘S 侧栏")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
            }
        }
    }

    // MARK: - Tab 2: Servers

    private var serversTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsCard {
                if let session = store.session {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(session.serverName) · \(session.userName)")
                                    .font(.system(size: 13, weight: .semibold))
                                Text(session.address.absoluteString)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Color.white.opacity(0.50))
                                    .lineLimit(1)
                            }
                            Spacer()
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(store.connected ? Cinema.online : Cinema.amber)
                                    .frame(width: 7, height: 7)
                                Text(store.connected ? "在线" : (store.showingOfflineCache ? "离线缓存" : "离线"))
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(store.connected ? Cinema.online : Cinema.amber)
                            }
                        }
                        .padding(12)
                        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))

                        if let alternate = session.alternateAddress {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("备用地址")
                                        .font(.system(size: 12, weight: .medium))
                                    Text(alternate.absoluteString)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(Color.white.opacity(0.45))
                                        .lineLimit(1)
                                }
                                Spacer()
                                if let ping = state.alternateLatency {
                                    Text("\(ping) ms")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(Color.white.opacity(0.75))
                                }
                                pillButton(state.probing ? "测速中…" : "测速") {
                                    probeAlternate(alternate)
                                }
                                .disabled(state.probing)
                            }
                            .padding(12)
                            .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                        }

                        if let notice = store.credentialNotice {
                            Label(notice, systemImage: "key")
                                .font(.system(size: 11))
                                .foregroundStyle(Cinema.amber)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        HStack(spacing: 8) {
                            pillButton(state.reconnecting ? "重连中…" : "重新连接") {
                                reconnectServer()
                            }
                            .disabled(state.reconnecting)
                            pillButton("修改连接") { state.connect = true }
                            Spacer()
                            Button {
                                state.confirmDisconnect = true
                            } label: {
                                Text("断开连接")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Color.red.opacity(0.9))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Color.red.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                        }
                        .padding(.top, 2)
                    }
                    .padding(14)
                } else {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("尚未连接 Jellyfin 服务器")
                                .font(.system(size: 13, weight: .semibold))
                            Text("支持账号密码、Quick Connect 以及同源主备双地址自动切换。")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.white.opacity(0.50))
                        }
                        Spacer()
                        Button {
                            state.connect = true
                        } label: {
                            Text("连接 Jellyfin")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Cinema.background)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(Color.white, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                    }
                    .padding(16)
                }
            }
        }
    }

    // MARK: - Tab 3: Playback

    private var playbackTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsCard {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("服务端播放策略")
                            .font(.system(size: 12, weight: .medium))
                        Text("严格原始流为默认策略；开启封装或转码前请确认 NAS 负载。")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.white.opacity(0.45))
                    }
                    HStack(spacing: 6) {
                        ForEach(PlaybackPolicy.allCases) { policy in
                            let selected = store.policy == policy
                            Button {
                                store.policy = policy
                            } label: {
                                Text(policy.title)
                                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? Cinema.background : Color.white.opacity(0.75))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(selected ? Color.white : Color.white.opacity(0.07), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                        }
                    }
                }
                .padding(14)

                cardDivider

                settingsRow(
                    title: "观看缓存（播放预读）",
                    subtitle: "播放时预读到内存，高码率 4K 拖动更顺滑，退出播放自动释放，不占硬盘"
                ) {
                    HStack(spacing: 6) {
                        ForEach(PlaybackSession.bufferPresetsMB, id: \.self) { preset in
                            let selected = player.playbackBufferMB == preset
                            let label = preset >= 1024 ? "\(preset / 1024) GB" : "\(preset) MB"
                            Button {
                                player.playbackBufferMB = preset
                            } label: {
                                Text(label)
                                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? Cinema.background : Color.white.opacity(0.75))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 5)
                                    .background(selected ? Color.white : Color.white.opacity(0.07), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                        }
                    }
                }

                cardDivider

                settingsRow(
                    title: "Metal / MoltenVK 渲染与零拷贝硬解",
                    subtitle: "内置 gpu-next · libplacebo · libdovi（支持杜比视界 P5/P8 色彩重塑与 VideoToolbox 零拷贝）"
                ) {
                    Text("已启用")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.75))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.08), in: Capsule())
                }

                cardDivider

                settingsRow(
                    title: "HDR / EDR 真高动态范围直出",
                    subtitle: "适配 MacBook Pro XDR 与 HDR 显示器；切换后下次开播生效，SDR 屏幕自动色调映射"
                ) {
                    obsidianToggle(label: "HDR / EDR 直出", isOn: $player.hdrPassthrough)
                }

                cardDivider

                settingsRow(title: "片头 / 片尾跳过提示", subtitle: "识别 Jellyfin 分段或 MKV 章节时提供一键跳过（按 Tab 键）") {
                    obsidianToggle(label: "片头片尾跳过提示", isOn: $player.skipIntroEnabled)
                }

                cardDivider

                settingsRow(title: "耳机断开或切换音频设备自动暂停", subtitle: "检测到系统默认音频输出变更时暂停播放") {
                    obsidianToggle(label: "切换音频设备自动暂停", isOn: $player.pauseOnAudioOutputChange)
                }

                cardDivider

                settingsRow(title: "剧集自动连播下一集", subtitle: "单集播完后展示 10 秒终幕衔接卡片") {
                    obsidianToggle(label: "剧集自动连播下一集", isOn: $player.autoPlayNextEpisode)
                }
            }
        }
    }

    // MARK: - Tab 4: Subtitles

    private var subtitlesTab: some View {
        let previewFontSize = CGFloat(14 * player.subtitleScale)
        return VStack(alignment: .leading, spacing: 14) {
            ZStack(alignment: .bottom) {
                LinearGradient(
                    colors: [Cinema.raised, Cinema.background],
                    startPoint: .top,
                    endPoint: .bottom
                )
                VStack(spacing: 3) {
                    Text("愿你的刀锋折断。")
                        .font(.custom(player.subtitleFont, size: previewFontSize))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.75), radius: 4, y: 1)
                    Text("May thy knife chip and shatter.")
                        .font(.custom(player.subtitleFont, size: max(previewFontSize - 3, 10)))
                        .foregroundStyle(Color.white.opacity(0.76))
                        .shadow(color: .black.opacity(0.75), radius: 4, y: 1)
                }
                .padding(.bottom, 16 + (100 - player.subtitlePosition) * 0.8)
                .padding(.horizontal, 16)
            }
            .frame(height: 112)
            .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusLG, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Cinema.radiusLG, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                    .allowsHitTesting(false)
            }

            settingsCard {
                settingsRow(title: "默认字号", subtitle: "统一应用于文本字幕") {
                    HStack(spacing: 6) {
                        ForEach([("小", 0.85), ("标准", 1.0), ("大", 1.25)], id: \.0) { label, scale in
                            let selected = abs(player.subtitleScale - scale) < 0.05
                            Button {
                                player.subtitleScale = scale
                            } label: {
                                Text(label)
                                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? Cinema.background : Color.white.opacity(0.75))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 5)
                                    .background(selected ? Color.white : Color.white.opacity(0.07), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                        }
                    }
                }

                cardDivider

                settingsRow(title: "字幕字体", subtitle: "应用于普通文本字幕；ASS 可使用原字幕字体") {
                    Picker("字幕字体", selection: $player.subtitleFont) {
                        ForEach(PlaybackSession.subtitleFonts, id: \.1) { label, name in
                            Text(label).tag(name)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }

                cardDivider

                settingsRow(title: "字幕位置", subtitle: "向上抬高字幕，控制栏出现时自动避让") {
                    HStack(spacing: 8) {
                        Slider(value: Binding(
                            get: { 100 - player.subtitlePosition },
                            set: { player.subtitlePosition = 100 - $0 }
                        ), in: 0...50, step: 1)
                        .tint(.white)
                        .accessibilityLabel("字幕抬高位置")
                        .frame(width: 130)
                        Text("\(Int(100 - player.subtitlePosition))%")
                            .font(.system(size: 11, design: .monospaced))
                            .frame(width: 34, alignment: .trailing)
                    }
                }

                cardDivider

                settingsRow(title: "保留 ASS 原样式", subtitle: "保留字幕字体与特效排版；关闭后使用统一字体，排版可能变化") {
                    obsidianToggle(label: "保留 ASS 原样式", isOn: $player.preserveSubtitleStyle)
                }

                cardDivider

                settingsRow(title: "恢复默认外观", subtitle: "图片字幕的字体和字号由原图片决定，烧录字幕随视频显示") {
                    pillButton("恢复默认") { player.resetSubtitleAppearance() }
                }

                cardDivider

                settingsRow(
                    title: "默认选轨与按剧记忆",
                    subtitle: "中英双语单轨优先 → 简中 → 繁中 → 英文；追剧时自动记住你手动切过的音轨与字幕"
                ) {
                    EmptyView()
                }
            }
        }
    }

    // MARK: - Reusable Obsidian Settings Primitives

    private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: Cinema.radiusLG, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Cinema.radiusLG, style: .continuous)
                .strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private var cardDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.06))
            .frame(height: 1)
            .padding(.horizontal, 14)
    }

    private func settingsRow<Trailing: View>(
        title: String,
        subtitle: String,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Cinema.text)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(0.45))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            trailing()
        }
        .padding(14)
    }

    private func pillButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Cinema.text)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.09), in: Capsule())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }

    private func obsidianToggle(label: String, isOn: Binding<Bool>) -> some View {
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
                .fill(isOn.wrappedValue ? Color.white : Color.white.opacity(0.16))
                .frame(width: 36, height: 20)
                .overlay(alignment: isOn.wrappedValue ? .trailing : .leading) {
                    Circle()
                        .fill(isOn.wrappedValue ? Cinema.background : Color.white)
                        .frame(width: 16, height: 16)
                        .padding(2)
                }
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(label)
        .accessibilityValue(isOn.wrappedValue ? "已开启" : "已关闭")
        .accessibilityAddTraits(.isButton)
    }

    // MARK: - Actions

    private func reconnectServer() {
        guard !state.reconnecting else { return }
        if store.demo {
            store.setDemo(false)
        }
        state.reconnecting = true
        state.message = nil
        Task {
            defer { state.reconnecting = false }
            await store.restore()
            if store.connected {
                state.message = "已重新连接服务器。"
            } else if store.showingOfflineCache {
                state.message = "服务器当前不可达，已保持离线缓存模式。"
            }
        }
    }

    private static let cacheDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    private func probeAlternate(_ address: URL) {
        state.probing = true
        state.alternateLatency = nil
        Task {
            defer { state.probing = false }
            if let ms = await store.probeLatency(for: address) {
                state.alternateLatency = ms
                state.message = "备用节点测速正常：\(ms) ms。"
            } else {
                state.message = "备用节点当前不可达。"
            }
        }
    }

    private func clearOfflineAndArtworkCache() {
        guard !state.clearingCache else { return }
        state.clearingCache = true
        Task {
            defer { state.clearingCache = false }
            await store.clearCaches()
            state.message = "已清除离线片库快照与图片缓存。"
        }
    }

    private func exportConfiguration() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Vesper.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(VesperConfiguration(
                version: VesperConfiguration.currentVersion,
                policy: store.policy,
                pauseOnAudioOutputChange: player.pauseOnAudioOutputChange,
                autoPlayNextEpisode: player.autoPlayNextEpisode,
                playbackBufferMB: player.playbackBufferMB,
                skipIntroEnabled: player.skipIntroEnabled,
                hdrPassthrough: player.hdrPassthrough,
                subtitleScale: player.subtitleScale,
                subtitlePosition: player.subtitlePosition,
                subtitleFont: player.subtitleFont,
                preserveSubtitleStyle: player.preserveSubtitleStyle,
                useVibrancy: store.useVibrancy
            )).write(to: url, options: .atomic)
            state.message = "已导出配置。"
        } catch { state.message = error.localizedDescription }
    }

    private func importConfiguration() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let configuration = try VesperConfiguration.decode(from: Data(contentsOf: url))
            store.policy = configuration.policy
            player.pauseOnAudioOutputChange = configuration.pauseOnAudioOutputChange
            player.autoPlayNextEpisode = configuration.autoPlayNextEpisode
            player.playbackBufferMB = configuration.playbackBufferMB
            player.skipIntroEnabled = configuration.skipIntroEnabled
            player.hdrPassthrough = configuration.hdrPassthrough
            player.subtitleScale = configuration.subtitleScale
            player.subtitlePosition = configuration.subtitlePosition
            player.subtitleFont = configuration.subtitleFont
            player.preserveSubtitleStyle = configuration.preserveSubtitleStyle
            store.useVibrancy = configuration.useVibrancy
            state.message = "已导入配置。"
        } catch { state.message = "无法读取配置。\(error.localizedDescription)" }
    }

    private func exportLogs() {
        Task {
            let text = await player.diagnosticsReportText()
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.plainText]
            panel.nameFieldStringValue = "Vesper-Diagnostics.log"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
                state.message = "已导出脱敏日志。"
            } catch { state.message = error.localizedDescription }
        }
    }
}

private enum SettingsTab: String, CaseIterable, Identifiable {
    case general, servers, playback, subtitles
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: "常规"
        case .servers: "服务器"
        case .playback: "播放"
        case .subtitles: "字幕"
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .servers: "server.rack"
        case .playback: "play.fill"
        case .subtitles: "captions.bubble"
        }
    }
}

@MainActor private final class SettingsState: ObservableObject {
    @Published var tab: SettingsTab = .general
    @Published var connect = false
    @Published var confirmDisconnect = false
    @Published var reconnecting = false
    @Published var clearingCache = false
    @Published var probing = false
    @Published var alternateLatency: Int?
    @Published var message: String?
}

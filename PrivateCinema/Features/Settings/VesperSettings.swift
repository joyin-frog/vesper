import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct VesperSettings: View {
    @ObservedObject var store: VesperStore
    @Bindable var player: PlaybackSession
    var openYearReview: (() -> Void)? = nil
    @StateObject var state = SettingsState()
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let contentWidth = Cinema.settingsContentWidth(for: geometry.size.width)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header

                    VStack(alignment: .leading, spacing: 16) {
                        switch store.settingsTab {
                        case .general: generalTab
                        case .servers: serversTab
                        case .playback: playbackTab
                        case .subtitles: subtitlesTab
                        case .shortcuts: shortcutsTab
                        }
                        if let message = state.message {
                            Text(message)
                                .font(.system(size: 12))
                                .foregroundStyle(Cinema.secondary)
                                .padding(.horizontal, 4)
                        }
                    }
                    .frame(width: contentWidth, alignment: .leading)
                }
                .frame(width: contentWidth, alignment: .leading)
                .padding(.top, Cinema.toolbarHeight + 18)
                .padding(.horizontal, Cinema.sidePadding)
                .padding(.bottom, 96)
                .frame(width: geometry.size.width, alignment: .center)
                .background(alignment: .top) {
                    BrowseScrollOffsetReader(coordinateSpaceName: "settings-scroll")
                }
                .overlayVerticalScrollBar()
            }
            .coordinateSpace(name: "settings-scroll")
        }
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
        .onChange(of: store.settingsTab) { _, _ in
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

    var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text("设置")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(Cinema.text)
                Text("外观、服务器、播放、字幕与快捷键")
                    .font(.system(size: 13))
                    .foregroundStyle(Cinema.secondary)
            }

            HStack(spacing: 6) {
                ForEach(SettingsTab.allCases) { tab in
                    let active = store.settingsTab == tab
                    Button {
                        store.settingsTab = tab
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: tab.symbol)
                                .font(.system(size: 12, weight: .medium))
                            Text(tab.title)
                                .font(.system(size: 12, weight: active ? .semibold : .medium))
                        }
                        .foregroundStyle(active ? Cinema.primaryText : Cinema.ink(0.68))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(
                            active ? Cinema.primaryFill : Cinema.tonalFill,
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

    var generalTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsCard {
                settingsRow(title: "外观", subtitle: "跟随系统、日间或夜间影院主题（播放画面保持暗房模式）") {
                    appearanceModeSwitcher
                }

                cardDivider

                settingsRow(
                    title: "本地缓存",
                    subtitle: cacheSubtitle
                ) {
                    Button {
                        clearOfflineAndArtworkCache()
                    } label: {
                        Text(state.clearingCache ? "清除中…" : "清除缓存")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Cinema.text)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(Cinema.ink(0.09), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .disabled(state.clearingCache)
                }

                cardDivider

                settingsRow(
                    title: "后台预缓存",
                    subtitle: "空闲时低速缓存封面、详情、演职员与片库索引；播放视频时自动暂停"
                ) {
                    obsidianToggle(label: "后台预缓存", isOn: $store.backgroundCacheEnabled)
                }

                if !store.hiddenContinueWatchingIDs.isEmpty {
                    cardDivider

                    settingsRow(
                        title: "已隐藏续看",
                        subtitle: "当前隐藏了 \(store.hiddenContinueWatchingIDs.count) 部影片或剧集（再次播放时自动恢复）"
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

                settingsRow(title: "年度回顾", subtitle: "按年份浏览已看海报墙，并导出暗房长图或桌面壁纸") {
                    pillButton("打开") {
                        openYearReview?()
                    }
                    .disabled(openYearReview == nil || (!store.connected && !store.demo))
                }

                cardDivider

                settingsRow(title: "预览模式", subtitle: "离线查看内置示例海报与交互布局") {
                    obsidianToggle(label: "预览模式", isOn: Binding(get: { store.demo }, set: {
                        store.setDemo($0)
                        if !$0 { Task { await store.restore() } }
                    }))
                }
            }

            settingsCard {
                settingsRow(title: "配置与日志", subtitle: "配置不含登录凭证；日志导出自动遮蔽 Token 与认证头") {
                    HStack(spacing: 8) {
                        pillButton("导出配置", action: exportConfiguration)
                        pillButton("导入配置", action: importConfiguration)
                        pillButton("导出日志", action: exportLogs)
                    }
                }
            }
        }
    }

    var appearanceModeSwitcher: some View {
        HStack(spacing: 2) {
            ForEach(AppearanceMode.allCases, id: \.self) { mode in
                let active = store.appearanceMode == mode
                Button {
                    if reduceMotion {
                        store.appearanceMode = mode
                    } else {
                        withAnimation(.easeOut(duration: 0.16)) {
                            store.appearanceMode = mode
                        }
                    }
                } label: {
                    Image(systemName: mode.symbol)
                        .font(.system(size: 12, weight: active ? .semibold : .regular))
                        .foregroundStyle(active ? Cinema.text : Cinema.secondary)
                        .frame(width: 30, height: 26)
                        .background {
                            if active {
                                Capsule()
                                    .fill(Cinema.surface)
                                    .overlay {
                                        Capsule()
                                            .strokeBorder(Cinema.cardBorder(0.14), lineWidth: Cinema.hairlineWidth)
                                            .allowsHitTesting(false)
                                    }
                                    .shadow(color: .black.opacity(0.16), radius: 4, y: 1)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help(mode.title)
                .accessibilityLabel(mode.title)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Cinema.tonalFill, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(Cinema.cardBorder(0.12), lineWidth: Cinema.hairlineWidth)
                .allowsHitTesting(false)
        }
    }

    var cacheSubtitle: String {
        var parts: [String] = []
        if store.cacheSizeBytes > 0 {
            let formatted = ByteCountFormatter.string(fromByteCount: Int64(store.cacheSizeBytes), countStyle: .file)
            parts.append("已缓存 \(formatted)")
        }
        if store.warmingCache {
            parts.append("后台预缓存中…")
        } else if let syncedAt = store.cachedAt {
            parts.append("上次同步 \(Self.cacheDateFormatter.string(from: syncedAt))")
        }
        parts.append("仅缓存图文与目录，不下载视频文件")
        return parts.joined(separator: " · ")
    }

    // MARK: - Tab 2: Servers

    var serversTab: some View {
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
                                    .foregroundStyle(Cinema.secondary)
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
                        .background(Cinema.tonalFill, in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))

                        if let alternate = session.alternateAddress {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("备用地址")
                                        .font(.system(size: 12, weight: .medium))
                                    Text(alternate.absoluteString)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(Cinema.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if let ping = state.alternateLatency {
                                    Text("\(ping) ms")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(Cinema.ink(0.75))
                                }
                                pillButton(state.probing ? "测速中…" : "测速") {
                                    probeAlternate(alternate)
                                }
                                .disabled(state.probing)
                            }
                            .padding(12)
                            .background(Cinema.ink(0.03), in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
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
                                .foregroundStyle(Cinema.secondary)
                        }
                        Spacer()
                        Button {
                            state.connect = true
                        } label: {
                            Text("连接 Jellyfin")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Cinema.primaryText)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(Cinema.primaryFill, in: Capsule())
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

    var playbackTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsCard {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("服务端播放策略")
                            .font(.system(size: 12, weight: .medium))
                        Text("严格原始流为默认策略；开启封装或转码前请确认 NAS 负载。")
                            .font(.system(size: 11))
                            .foregroundStyle(Cinema.secondary)
                    }
                    HStack(spacing: 6) {
                        ForEach(PlaybackPolicy.allCases) { policy in
                            let selected = store.policy == policy
                            Button {
                                store.policy = policy
                            } label: {
                                Text(policy.title)
                                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? Cinema.primaryText : Cinema.ink(0.75))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(selected ? Cinema.primaryFill : Cinema.tonalFill, in: Capsule())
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
                                    .foregroundStyle(selected ? Cinema.primaryText : Cinema.ink(0.75))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 5)
                                    .background(selected ? Cinema.primaryFill : Cinema.tonalFill, in: Capsule())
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
                        .foregroundStyle(Cinema.ink(0.75))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Cinema.tonalFill, in: Capsule())
                }

                cardDivider

                settingsRow(
                    title: "HDR / EDR 真高动态范围直出",
                    subtitle: "适配 MacBook Pro XDR 与 HDR 显示器；SDR 屏幕自动关闭直出并走 libplacebo spline 色调映射"
                ) {
                    obsidianToggle(label: "HDR / EDR 直出", isOn: $player.hdrPassthrough)
                }

                cardDivider

                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("杜比视界与 HDR 色彩保护")
                            .font(.system(size: 12, weight: .medium))
                        Text(player.dolbyVisionMode.subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(Cinema.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 6) {
                        ForEach(ColorPipeline.DolbyVisionMode.allCases) { mode in
                            let selected = player.dolbyVisionMode == mode
                            Button {
                                player.dolbyVisionMode = mode
                            } label: {
                                Text(mode.title)
                                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? Cinema.primaryText : Cinema.ink(0.75))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(selected ? Cinema.primaryFill : Cinema.tonalFill, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                        }
                    }
                }
                .padding(14)

                cardDivider

                settingsRow(title: "片头 / 片尾跳过提示", subtitle: "识别 Jellyfin 分段或 MKV 章节时提供一键跳过（按 Tab 键）") {
                    obsidianToggle(label: "片头片尾跳过提示", isOn: $player.skipIntroEnabled)
                }

                cardDivider

                settingsRow(title: "耳机断开或切换音频设备自动暂停", subtitle: "检测到系统默认音频输出变更时暂停播放") {
                    obsidianToggle(label: "切换音频设备自动暂停", isOn: $player.pauseOnAudioOutputChange)
                }

                cardDivider

                settingsRow(title: "自动跳过片头", subtitle: "每集首次进入片头时自动跳过，手动回拖后不重复跳过") {
                    obsidianToggle(label: "自动跳过片头", isOn: $player.autoSkipIntro)
                }
                cardDivider
                settingsRow(title: "跳过片尾衔接下一集", subtitle: "仅剧集且存在下一集时，进入片尾自动或按 Tab 直接切集") {
                    obsidianToggle(label: "跳过片尾衔接下一集", isOn: $player.skipOutroToNext)
                }
                cardDivider
                settingsRow(title: "剧集自动连播下一集", subtitle: "单集播完后展示 10 秒终幕衔接卡片") {
                    obsidianToggle(label: "剧集自动连播下一集", isOn: $player.autoPlayNextEpisode)
                }
            }
        }
    }

    // MARK: - Tab 4: Subtitles

    var subtitlesTab: some View {
        let previewFontSize = CGFloat(14 * player.subtitleScale)
        let preset = player.subtitleStylePreset
        return VStack(alignment: .leading, spacing: 14) {
            ZStack(alignment: .bottom) {
                LinearGradient(
                    colors: [Cinema.darkCanvas.opacity(0.68), Cinema.darkCanvas.opacity(0.92), Cinema.darkCanvas],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [Color.white.opacity(0.16), .clear], // cinema-dark-surface
                    center: .topTrailing,
                    startRadius: 8,
                    endRadius: 210
                )
                VStack(spacing: 3) {
                    Text("愿你的刀锋折断。")
                        .font(.custom(player.subtitleFont, size: previewFontSize).weight(.semibold))
                        .foregroundStyle(preset.previewTextColor) // cinema-dark-surface
                        .shadow(color: .black.opacity(preset == .softShadow ? 0.92 : 0.78),
                                radius: preset == .softShadow ? 6 : 3, y: preset == .softShadow ? 2 : 1)
                    Text("May thy knife chip and shatter.")
                        .font(.custom(player.subtitleFont, size: max(previewFontSize - 3, 10)).weight(.medium))
                        .foregroundStyle(preset.previewSecondaryTextColor) // cinema-dark-surface
                        .shadow(color: .black.opacity(preset == .softShadow ? 0.92 : 0.78),
                                radius: preset == .softShadow ? 6 : 3, y: preset == .softShadow ? 2 : 1)
                }
                .padding(.horizontal, preset.previewUsesBackdropBox ? 12 : 4)
                .padding(.vertical, preset.previewUsesBackdropBox ? 6 : 2)
                .background(
                    preset.previewUsesBackdropBox ? Color.black.opacity(0.68) : Color.clear,
                    in: RoundedRectangle(cornerRadius: Cinema.radiusXS, style: .continuous)
                )
                .padding(.bottom, 16 + (100 - player.subtitlePosition) * 0.8)
                .padding(.horizontal, 16)
            }
            .frame(height: 118)
            .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusLG, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Cinema.radiusLG, style: .continuous)
                    .strokeBorder(Cinema.cardBorder(0.10), lineWidth: 1)
                    .allowsHitTesting(false)
            }

            settingsCard {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("字幕排版样式")
                            .font(.system(size: 12, weight: .medium))
                        Text(preset.subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(Cinema.secondary)
                    }
                    HStack(spacing: 6) {
                        ForEach(SubtitleStylePreset.allCases) { candidate in
                            let selected = player.subtitleStylePreset == candidate
                            Button {
                                player.subtitleStylePreset = candidate
                            } label: {
                                Text(candidate.title)
                                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? Cinema.primaryText : Cinema.ink(0.75))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(selected ? Cinema.primaryFill : Cinema.tonalFill, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                        }
                    }
                }
                .padding(14)

                cardDivider

                settingsRow(title: "默认字号", subtitle: "统一应用于文本字幕") {
                    HStack(spacing: 6) {
                        ForEach([("小", 0.85), ("标准", 1.0), ("大", 1.25)], id: \.0) { label, scale in
                            let selected = abs(player.subtitleScale - scale) < 0.05
                            Button {
                                player.subtitleScale = scale
                            } label: {
                                Text(label)
                                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? Cinema.primaryText : Cinema.ink(0.75))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 5)
                                    .background(selected ? Cinema.primaryFill : Cinema.tonalFill, in: Capsule())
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
                            set: { player.subtitlePosition = 100 - $0.rounded() }
                        ), in: 0...50)
                        .tint(Cinema.primaryFill)
                        .accessibilityLabel("字幕抬高位置")
                        .frame(width: 130)
                        Text("\(Int(100 - player.subtitlePosition))%")
                            .font(.system(size: 11, design: .monospaced))
                            .frame(width: 34, alignment: .trailing)
                    }
                }

                cardDivider

                settingsRow(title: "HDR 柔光护眼白", subtitle: "在 XDR / HDR 屏幕上将字幕亮度限制在 203 nit 参照白，暗房观影不刺眼") {
                    obsidianToggle(label: "HDR 柔光护眼白", isOn: $player.subtitleHDRComfort)
                }

                cardDivider

                settingsRow(title: "保留 ASS 原样式", subtitle: "保留字幕字体与特效排版；关闭后使用统一字体与样式，排版可能变化") {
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

            OpenSubtitlesSettings(store: store)
        }
    }
}

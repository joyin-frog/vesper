#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct VesperSettings: View {
    @ObservedObject var store: VesperStore
    @Bindable var player: PlaybackSession
    var openYearReview: (() -> Void)? = nil
    @StateObject var state = SettingsState()
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        GeometryReader { geometry in
            let contentWidth = Cinema.settingsContentWidth(for: geometry.size.width)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header

                    VStack(alignment: .leading, spacing: 14) {
                        switch store.settingsTab {
                        case .general: generalTab
                        case .servers: mediaTab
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
            "断开 Jellyfin？",
            isPresented: $state.confirmDisconnect,
            titleVisibility: .visible
        ) {
            Button("断开连接", role: .destructive) {
                player.close()
                store.signOut()
                state.message = nil
                state.alternateLatency = nil
                state.alternateUnreachable = false
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清除本机登录凭证与缓存。")
        }
        .onChange(of: store.settingsTab) { _, _ in
            state.message = nil
        }
        .onChange(of: store.session) { oldSession, newSession in
            state.alternateLatency = nil
            state.alternateUnreachable = false
            if let oldSession,
               oldSession.serverID != newSession?.serverID || oldSession.userID != newSession?.userID {
                player.close()
            }
        }
        .task(id: store.session?.userID) {
            await store.refreshCacheMetadata()
        }
    }

    // MARK: - Page Header & 5-Tab Segmented Bar

    var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("设置")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(Cinema.text)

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
                settingsRow(title: "外观") {
                    appearanceModeSwitcher
                }

                cardDivider

                settingsRow(title: "本地缓存", subtitle: cacheSizeLabel) {
                    Button {
                        clearOfflineAndArtworkCache()
                    } label: {
                        Text(state.clearingCache ? "清除中…" : "清除")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Cinema.text)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Cinema.ink(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .disabled(state.clearingCache)
                }

                if !store.hiddenContinueWatchingIDs.isEmpty {
                    cardDivider
                    settingsRow(
                        title: "已隐藏续看",
                        subtitle: "\(store.hiddenContinueWatchingIDs.count) 项"
                    ) {
                        pillButton("恢复") {
                            Task {
                                await store.restoreHiddenContinueWatching()
                            }
                        }
                    }
                }

                cardDivider

                settingsRow(title: "年度回顾") {
                    pillButton("打开") {
                        openYearReview?()
                    }
                    .disabled(openYearReview == nil || (!store.connected && !store.demo))
                }
            }

            settingsCard {
                settingsRow(title: "诊断日志") {
                    pillButton("导出日志", action: exportLogs)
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

    var cacheSizeLabel: String? {
        guard store.cacheSizeBytes > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: Int64(store.cacheSizeBytes), countStyle: .file)
    }

    // MARK: - Tab 2: Media (Jellyfin + Two-Layer Integrations Overview)

    var mediaTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            jellyfinServerCard
            IntegrationsOverviewView(store: store)
        }
    }

    private var jellyfinServerCard: some View {
        settingsCard {
            if let session = store.session {
                HStack(spacing: 10) {
                    Circle()
                        .fill(store.connected ? Cinema.online : Cinema.amber)
                        .frame(width: 7, height: 7)
                        .help(store.connected ? "已连接" : (store.showingOfflineCache ? "离线缓存" : "离线"))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(session.serverName) · \(session.userName)")
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        Text(session.address.absoluteString)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Cinema.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 10)

                    if !store.connected {
                        pillButton(state.reconnecting ? "重连中…" : "重连") {
                            reconnectServer()
                        }
                        .disabled(state.reconnecting)
                    }

                    pillButton("修改") { state.connect = true }

                    Menu {
                        Button("重新连接") { reconnectServer() }
                            .disabled(state.reconnecting)
                        Divider()
                        Button("断开连接", role: .destructive) {
                            state.confirmDisconnect = true
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Cinema.ink(0.78))
                            .frame(width: 28, height: 28)
                            .background(Cinema.ink(0.08), in: Circle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("更多服务器操作")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 13)

                if let alternate = session.alternateAddress {
                    cardDivider
                    HStack(spacing: 10) {
                        Text("备用地址")
                            .font(.system(size: 12, weight: .medium))
                        Text(alternate.absoluteString)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Cinema.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        if let ping = state.alternateLatency {
                            Text("\(ping) ms")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Cinema.secondary)
                        } else if state.alternateUnreachable {
                            Text("不可达")
                                .font(.system(size: 11))
                                .foregroundStyle(Cinema.amber)
                        }
                        pillButton(state.probing ? "测速中…" : "测速") {
                            probeAlternate(alternate)
                        }
                        .disabled(state.probing)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                }

                if let notice = store.credentialNotice {
                    cardDivider
                    Label(notice, systemImage: "key")
                        .font(.system(size: 11))
                        .foregroundStyle(Cinema.amber)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                }
            } else {
                settingsRow(title: "Jellyfin") {
                    Button {
                        state.connect = true
                    } label: {
                        Text("连接")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Cinema.primaryText)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 6)
                            .background(Cinema.primaryFill, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                }
            }
        }
    }

    // MARK: - Tab 3: Playback

    var playbackTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsCard {
                settingsRow(title: "播放方式") {
                    HStack(spacing: 6) {
                        ForEach(PlaybackPolicy.allCases) { policy in
                            let selected = store.policy == policy
                            Button {
                                store.policy = policy
                            } label: {
                                Text(Self.policyLabel(for: policy))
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

                settingsRow(title: "HDR 画质") {
                    obsidianToggle(label: "HDR 画质", isOn: $player.hdrPassthrough)
                }
            }

            settingsCard {
                settingsRow(title: "自动跳过片头") {
                    obsidianToggle(label: "自动跳过片头", isOn: $player.autoSkipIntro)
                }

                cardDivider

                settingsRow(title: "片尾自动切下一集") {
                    obsidianToggle(label: "片尾自动切下一集", isOn: $player.skipOutroToNext)
                }

                cardDivider

                settingsRow(title: "自动连播下一集") {
                    obsidianToggle(label: "自动连播下一集", isOn: $player.autoPlayNextEpisode)
                }

                cardDivider

                settingsRow(title: "切换音频设备时暂停") {
                    obsidianToggle(label: "切换音频设备时暂停", isOn: $player.pauseOnAudioOutputChange)
                }
            }
        }
    }

    private static func policyLabel(for policy: PlaybackPolicy) -> String {
        switch policy {
        case .direct: "原画"
        case .remux: "封装"
        case .compatible: "兼容"
        }
    }

    // MARK: - Tab 4: Subtitles (Appearance, Position & Bilingual)

    var subtitlesTab: some View {
        let previewFontSize = CGFloat(14 * player.subtitleScale)
        let preset = player.subtitleStylePreset
        let bottomOffset = max(6, 10 + (100 - player.subtitlePosition) * 0.65)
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
                VStack(spacing: 2) {
                    Text("愿你的刀锋折断。")
                        .font(.custom(player.subtitleFont, size: previewFontSize).weight(.semibold))
                        .foregroundStyle(preset.previewTextColor) // cinema-dark-surface
                        .shadow(color: .black.opacity(0.78), radius: 3, y: 1)
                    Text("May thy knife chip and shatter.")
                        .font(.custom(preset.mpvSpec.secondaryFontName, size: max(previewFontSize * preset.mpvSpec.secondaryScaleRatio, 10)).weight(.regular))
                        .tracking(0.3)
                        .foregroundStyle(preset.previewSecondaryTextColor) // cinema-dark-surface
                        .shadow(color: .black.opacity(0.78), radius: 3, y: 1)
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .padding(.bottom, bottomOffset)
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
                settingsRow(title: "样式") {
                    HStack(spacing: 6) {
                        ForEach(SubtitleStylePreset.allCases) { candidate in
                            let selected = player.subtitleStylePreset == candidate
                            Button {
                                player.subtitleStylePreset = candidate
                            } label: {
                                Text(candidate.title)
                                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? Cinema.primaryText : Cinema.ink(0.75))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 5)
                                    .background(selected ? Cinema.primaryFill : Cinema.tonalFill, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .accessibilityLabel(candidate.title)
                        }
                    }
                }

                cardDivider

                settingsRow(title: "字号") {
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
                            .accessibilityLabel("字号 \(label)")
                        }
                    }
                }

                cardDivider

                settingsRow(title: "字体") {
                    Picker("字幕字体", selection: $player.subtitleFont) {
                        ForEach(PlaybackSession.subtitleFonts, id: \.1) { label, name in
                            Text(label).tag(name)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }

                cardDivider

                settingsRow(title: "高度") {
                    HStack(spacing: 8) {
                        Slider(value: Binding(
                            get: { SubtitleRenderConfig.defaultPosition - player.subtitlePosition },
                            set: { player.subtitlePosition = SubtitleRenderConfig.clampPosition(SubtitleRenderConfig.defaultPosition - $0.rounded()) }
                        ), in: 0...50)
                        .tint(Cinema.primaryFill)
                        .accessibilityLabel("字幕高度")
                        .frame(width: 130)
                        Text(SubtitleRenderConfig.formattedPositionOffset(player.subtitlePosition))
                            .font(.system(size: 11, design: .monospaced))
                            .monospacedDigit()
                            .frame(width: 40, alignment: .trailing)
                    }
                }

                cardDivider

                settingsRow(title: "字幕落入下黑边") {
                    obsidianToggle(label: "字幕落入下黑边", isOn: $player.subtitleUseMargins)
                }

                cardDivider

                settingsRow(title: "智能双语字幕") {
                    obsidianToggle(label: "智能双语字幕", isOn: $player.autoBilingualSubtitles)
                }

                cardDivider

                settingsRow(title: "保留特效原排版") {
                    obsidianToggle(label: "保留特效原排版", isOn: $player.preserveSubtitleStyle)
                }

                cardDivider

                settingsRow(title: "恢复默认") {
                    pillButton("重置") { player.resetSubtitleAppearance() }
                }
            }
        }
    }
}
#endif

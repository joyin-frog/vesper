import AppKit
import SwiftUI
import UniformTypeIdentifiers

private enum ObsidianPlayer {
    static let background = Cinema.background
    static let capsuleFill = Cinema.capsule
    static let hudFill = Cinema.hud
    static let endCardFill = Cinema.popover
    static let pillFill = Color.black.opacity(0.46)
    static let textPrimary = Cinema.text
    static let textSecondary = Cinema.secondary
    static let progressPlayed = Cinema.progressPlayed
    static let progressBuffered = Cinema.progressBuffered
    static let progressTrack = Cinema.progressTrack
    static let capsuleRadius: CGFloat = Cinema.radiusOverlay
    static let capsuleMaxWidth: CGFloat = 680
    static let popoverFill = Cinema.popover
}

struct PlayerView: View {
    let player: PlaybackSession
    @ObservedObject var store: VesperStore
    @StateObject private var overlay = PlayerOverlay()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var showOSD: Bool {
        player.title != nil && (overlay.visible || player.paused || player.ended || player.failure != nil || player.loading || overlay.activePopover != nil || overlay.volumePopoverVisible)
    }

    private var isEpisodic: Bool {
        player.item?.type == "Episode" || !player.seasonEpisodes.isEmpty || player.previous != nil || player.next != nil
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.ignoresSafeArea()
                VideoSurface(surface: player.surface, size: geometry.size)
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .background(Color.black)
                    .accessibilityHidden(true)

                // Clean transition curtain preventing stale previous-movie Metal frames during loading
                if player.title != nil && !player.videoReady {
                    Color.black
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }

                // Tap-to-play / double-tap fullscreen layer (below OSD & End-Card)
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        TapGesture(count: 2)
                            .onEnded { toggleFullScreen() }
                            .exclusively(before: TapGesture().onEnded {
                                if overlay.activePopover != nil {
                                    overlay.activePopover = nil
                                    overlay.reveal()
                                    return
                                }
                                guard !player.ended else { return }
                                player.toggle()
                                overlay.reveal()
                            })
                    )

                // Bright-scene edge contrast scrims
                if showOSD {
                    VStack(spacing: 0) {
                        LinearGradient(
                            colors: [.black.opacity(0.68), .black.opacity(0.24), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 132)
                        Spacer()
                        LinearGradient(
                            colors: [.clear, .black.opacity(0.32), .black.opacity(0.78)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 184)
                    }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }

                // Empty state (no media loaded)
                if player.title == nil {
                    VStack(spacing: 14) {
                        Image(systemName: "film.stack")
                            .font(.system(size: 30, weight: .light))
                            .foregroundStyle(ObsidianPlayer.textSecondary)
                        Text("拖入本地视频或字幕文件，或选择影片播放")
                            .font(.system(size: 13))
                            .foregroundStyle(ObsidianPlayer.textSecondary)
                        Button {
                            if let url = FilePicker.video() {
                                player.openLocal(url)
                                overlay.reveal()
                            }
                        } label: {
                            Label("打开本地文件", systemImage: "folder")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(ObsidianPlayer.background)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 9)
                                .background(Color.white, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                    }
                }

                // Buffering spinner
                if player.loading {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                        .padding(18)
                        .background(.ultraThinMaterial, in: Circle())
                        .background(ObsidianPlayer.pillFill, in: Circle())
                        .accessibilityLabel("载入视频")
                }

                // Error overlay
                if let failure = player.failure {
                    ZStack {
                        Color.black.opacity(0.72).ignoresSafeArea()
                        VStack(spacing: 14) {
                            Image(systemName: "exclamationmark.circle")
                                .font(.system(size: 32, weight: .light))
                                .foregroundStyle(ObsidianPlayer.textPrimary)
                            Text("无法播放")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(ObsidianPlayer.textPrimary)
                            Text(failure)
                                .font(.system(size: 13))
                                .foregroundStyle(ObsidianPlayer.textSecondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 420)
                            Button {
                                player.replay()
                                overlay.reveal()
                            } label: {
                                Label("重试", systemImage: "arrow.clockwise")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(ObsidianPlayer.background)
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 9)
                                    .background(Color.white, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .padding(.top, 4)
                        }
                        .padding(28)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Cinema.radiusModal, style: .continuous))
                        .background(ObsidianPlayer.endCardFill, in: RoundedRectangle(cornerRadius: Cinema.radiusModal, style: .continuous))
                        .overlay(specularBorder(radius: Cinema.radiusModal, opacity: 0.12))
                        .shadow(color: .black.opacity(0.75), radius: 32, y: 16)
                    }
                } else if player.ended {
                    episodeEndCard
                        .transition(reduceMotion ? .identity : .opacity)
                }

                // Floating Skip Intro / Outro Pill (visible even when main OSD is auto-hidden; yields to open popovers)
                if let segment = player.activeSkipSegment, !player.ended, player.failure == nil, overlay.activePopover == nil {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            skipSegmentPill(segment)
                        }
                        .padding(.horizontal, 26)
                        .padding(.bottom, showOSD ? 124 : 26)
                    }
                    .transition(reduceMotion ? .identity : .opacity)
                }

                // Lightweight Transient HUD Pill (top-center, never expands bottom OSD or blocks subtitles)
                if let hud = overlay.hud, !player.ended, player.failure == nil {
                    VStack {
                        transientHUDView(hud)
                            .padding(.top, showOSD ? 66 : 24)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.96)))
                }

                // Persistent Live Diagnostics Card (remains visible during playback when toggled with I)
                if overlay.diagnostics, player.title != nil {
                    VStack(alignment: .leading, spacing: 0) {
                        PlayerDiagnosticsCard(
                            player: player,
                            copied: overlay.copiedDiagnostics,
                            onCopy: copyDiagnostics,
                            onExport: exportDiagnostics
                        )
                        .padding(.top, Cinema.toolbarHeight + 8)
                        .padding(.leading, overlay.isFullScreen ? 20 : 90)
                        .padding(.trailing, 20)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .transition(reduceMotion ? .identity : .opacity)
                }

                // Top title bar + Bottom Obsidian Glass OSD Capsule
                if showOSD {
                    VStack(spacing: 0) {
                        topBar
                            .onHover { hovering in
                                overlay.setTopBarHovered(hovering)
                            }
                        Spacer(minLength: 0)
                    }
                    .transition(reduceMotion ? .identity : .opacity)

                    // Dismiss active popover on any click outside the popover/bottom controls
                    if overlay.activePopover != nil {
                        Color.clear
                            .contentShape(Rectangle())
                            .ignoresSafeArea()
                            .onTapGesture {
                                overlay.activePopover = nil
                                overlay.reveal()
                            }
                    }

                    if !player.ended && player.failure == nil {
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            VStack(spacing: 8) {
                                if let popover = overlay.activePopover {
                                    HStack {
                                        if popover != .speed { Spacer(minLength: 0) }
                                        osdPopoverPanel(popover)
                                        if popover == .speed { Spacer(minLength: 0) }
                                    }
                                    .frame(maxWidth: ObsidianPlayer.capsuleMaxWidth)
                                    .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .bottom)))
                                }

                                bottomCapsule
                                    .onTapGesture {
                                        if overlay.activePopover != nil {
                                            overlay.activePopover = nil
                                            overlay.reveal()
                                        }
                                    }
                            }
                            .padding(.horizontal, 20)
                            .padding(.bottom, 14)
                            .onHover { hovering in
                                overlay.setControlsHovered(hovering)
                            }
                        }
                        .transition(reduceMotion ? .identity : .opacity)
                    }
                }
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    overlay.handlePointerMoved(to: location)
                case .ended:
                    overlay.handlePointerExited()
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: player.videoReady)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: showOSD)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: overlay.activePopover)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: overlay.volumePopoverVisible)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: overlay.diagnostics)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: player.activeSkipSegment != nil)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: overlay.hud)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: player.ended)
            .foregroundStyle(ObsidianPlayer.textPrimary)
            .onDrop(of: [.fileURL], isTargeted: nil, perform: handleDrop)
        }
        .ignoresSafeArea()
        .onAppear {
            syncFullScreenState()
            overlay.reveal()
            installKeyMonitor()
            player.setSubtitleOSDShift(showOSD && !player.ended)
        }
        .onDisappear {
            overlay.cancelRightKeyHold(player: player)
            overlay.resetTransientChrome()
            overlay.removeKeyMonitor()
            player.setSubtitleOSDShift(false)
        }
        .onChange(of: player.isPresented) { _, presented in
            if presented {
                syncFullScreenState()
            } else {
                overlay.cancelRightKeyHold(player: player)
                overlay.resetTransientChrome()
            }
        }
        .onChange(of: player.paused) { _, paused in
            if paused {
                overlay.cancelRightKeyHold(player: player)
            } else {
                if overlay.visible {
                    overlay.rescheduleAutoHide()
                } else {
                    hideCursorIfAppropriate()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            overlay.cancelRightKeyHold(player: player)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            overlay.cancelRightKeyHold(player: player)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { _ in
            overlay.isFullScreen = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in
            overlay.isFullScreen = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { _ in
            overlay.isFullScreen = false
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in
            overlay.isFullScreen = false
        }
        .onChange(of: showOSD) { _, visible in
            player.setSubtitleOSDShift(visible && !player.ended)
            if !visible {
                hideCursorIfAppropriate()
            }
        }
        .onChange(of: player.subtitleSizeCapability) { _, _ in
            player.setSubtitleOSDShift(showOSD && !player.ended)
        }
        .onChange(of: player.loading) { _, loading in if !loading { overlay.reveal() } }
        .onChange(of: player.ended) { _, ended in
            player.setSubtitleOSDShift(showOSD && !ended)
            if ended {
                overlay.cancelRightKeyHold(player: player)
                overlay.resetTransientChrome()
                overlay.reveal()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in player.close() }
    }

    private func syncFullScreenState() {
        let hostWindow = NSApp.windows.first(where: { !($0 is NSPanel) && $0.isVisible }) ?? NSApp.keyWindow
        overlay.isFullScreen = hostWindow?.styleMask.contains(.fullScreen) == true
    }

    private func hideCursorIfAppropriate() {
        guard !showOSD,
              player.isPresented,
              !player.paused,
              !player.ended,
              !player.loading,
              player.failure == nil,
              NSApp.isActive,
              NSApp.modalWindow == nil else { return }
        if let window = NSApp.keyWindow,
           window.frame.contains(NSEvent.mouseLocation) {
            NSCursor.setHiddenUntilMouseMoves(true)
        }
    }

    // MARK: - Top Title Bar & Diagnostics HUD

    private var topBar: some View {
        HStack(alignment: .center, spacing: 12) {
            Button {
                player.minimize()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ObsidianPlayer.textPrimary)
                    .frame(width: 32, height: 32)
                    .background(.ultraThinMaterial, in: Circle())
                    .background(ObsidianPlayer.pillFill, in: Circle())
                    .overlay(
                        Circle()
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                            .allowsHitTesting(false)
                    )
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help("收起为迷你播控 (Esc)")
            .accessibilityLabel("收起为迷你播控")

            VStack(alignment: .leading, spacing: 1) {
                if let title = player.title {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(ObsidianPlayer.textPrimary)
                        .lineLimit(1)
                        .shadow(color: .black.opacity(0.65), radius: 6, y: 1)
                }
                if let subtitle = topBarSubtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.74))
                        .lineLimit(1)
                        .shadow(color: .black.opacity(0.65), radius: 5, y: 1)
                }
            }

            WindowDragArea()
                .frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32)

            Button {
                player.close()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.86))
                    .frame(width: 32, height: 32)
                    .background(.ultraThinMaterial, in: Circle())
                    .background(ObsidianPlayer.pillFill, in: Circle())
                    .overlay(
                        Circle()
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                            .allowsHitTesting(false)
                    )
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help("退出播放")
            .accessibilityLabel("退出播放")
        }
        .frame(height: Cinema.toolbarHeight)
        .padding(.leading, overlay.isFullScreen ? 20 : 90)
        .padding(.trailing, 20)
    }

    private var topBarSubtitle: String? {
        guard let item = player.item else { return nil }
        var parts: [String] = []
        if let year = item.productionYear { parts.append(String(year)) }
        if let genres = item.genres, !genres.isEmpty {
            parts.append(genres.prefix(2).joined(separator: " / "))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func copyDiagnostics() {
        Task {
            let text = await player.diagnosticsReportText()
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            overlay.copiedDiagnostics = true
            try? await Task.sleep(for: .seconds(2))
            overlay.copiedDiagnostics = false
        }
    }

    private func exportDiagnostics() {
        Task {
            let text = await player.diagnosticsReportText()
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.plainText]
            panel.nameFieldStringValue = "Vesper-Diagnostics.log"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    // MARK: - Bottom Dual-Layer Dark Glass OSD Capsule

    private var bottomCapsule: some View {
        VStack(spacing: 8) {
            PlayerTimeline(player: player, overlay: overlay)

            // Left: Diagnostics + Speed | Center: Transport (+ Prev/Next for Series) | Right: Audio, Subtitles, Volume, Fullscreen
            HStack(spacing: 12) {
                // Left group: Diagnostics + Speed
                HStack(spacing: 6) {
                    osdIconButton(
                        "waveform.path.ecg",
                        label: "播放诊断 (I)",
                        active: overlay.diagnostics,
                        size: 30,
                        iconSize: 12
                    ) {
                        overlay.activePopover = nil
                        overlay.diagnostics.toggle()
                    }
                    speedPopoverButton
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Center: Transport controls (always pinned to horizontal center of capsule)
                HStack(spacing: isEpisodic ? 8 : 10) {
                    if isEpisodic {
                        osdIconButton(
                            "backward.end.fill",
                            label: "上一集 ([)",
                            size: 30,
                            iconSize: 12
                        ) {
                            overlay.activePopover = nil
                            player.playPrevious(store: store)
                        }
                        .disabled(player.previous == nil)
                        .opacity(player.previous == nil ? 0.30 : 1)
                    }

                    seekStepButton(direction: .backward)
                    Button {
                        overlay.activePopover = nil
                        player.toggle()
                        overlay.reveal()
                    } label: {
                        Image(systemName: player.paused ? "play.fill" : "pause.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(ObsidianPlayer.background)
                            .offset(x: player.paused ? 1 : 0)
                            .frame(width: 36, height: 36)
                            .background(Color.white, in: Circle())
                            .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
                    }
                    .buttonStyle(ObsidianPrimaryPlayButtonStyle())
                    .focusEffectDisabled()
                    .accessibilityLabel(player.paused ? "播放" : "暂停")
                    .help(player.paused ? "播放 (空格)" : "暂停 (空格)")
                    seekStepButton(direction: .forward)

                    if isEpisodic {
                        osdIconButton(
                            "forward.end.fill",
                            label: "下一集 (])",
                            size: 30,
                            iconSize: 12
                        ) {
                            overlay.activePopover = nil
                            player.playNext(store: store)
                        }
                        .disabled(player.next == nil)
                        .opacity(player.next == nil ? 0.30 : 1)
                    }
                }
                .fixedSize()

                // Right group: Episode Playlist (series), Audio, Subtitles, Hover-Volume (Click Mute), Fullscreen
                HStack(spacing: 6) {
                    if isEpisodic {
                        osdIconButton(
                            "list.bullet",
                            label: "剧集列表 (E)",
                            active: overlay.activePopover == .episodes,
                            size: 30,
                            iconSize: 12
                        ) {
                            overlay.togglePopover(.episodes)
                        }
                    }

                    osdIconButton(
                        "headphones",
                        label: "音轨",
                        active: overlay.activePopover == .audio,
                        size: 30,
                        iconSize: 12
                    ) {
                        overlay.togglePopover(.audio)
                    }
                    .disabled(player.audioTracks.isEmpty)
                    .opacity(player.audioTracks.isEmpty ? 0.35 : 1)

                    subtitleIconButton

                    volumeControlButton

                    osdIconButton(
                        overlay.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                        label: overlay.isFullScreen ? "退出全屏 (F)" : "进入全屏 (F)",
                        size: 30,
                        iconSize: 12
                    ) {
                        overlay.activePopover = nil
                        toggleFullScreen()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .frame(maxWidth: ObsidianPlayer.capsuleMaxWidth)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: ObsidianPlayer.capsuleRadius, style: .continuous))
        .background(ObsidianPlayer.capsuleFill, in: RoundedRectangle(cornerRadius: ObsidianPlayer.capsuleRadius, style: .continuous))
        .overlay(specularBorder(radius: ObsidianPlayer.capsuleRadius, opacity: 0.15))
        .shadow(color: .black.opacity(0.68), radius: 28, y: 12)
    }

    private var volumeSymbol: String {
        if player.muted || player.volumeLevel <= 0.1 { return "speaker.slash" }
        if player.volumeLevel < 50 { return "speaker.wave.1" }
        return "speaker.wave.2"
    }

    private func skipSegmentPill(_ segment: PlaybackLogic.SkipSegment) -> some View {
        HStack(spacing: 6) {
            Button {
                player.skipActiveSegment()
                overlay.reveal()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text(segment.label)
                        .font(.system(size: 12, weight: .semibold))
                    Text("Tab")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(ObsidianPlayer.background.opacity(0.70))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(ObsidianPlayer.background.opacity(0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .foregroundStyle(ObsidianPlayer.background)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.95), in: Capsule())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()

            Button {
                player.dismissActiveSegment()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.75))
                    .frame(width: 28, height: 28)
                    .background(.ultraThinMaterial, in: Circle())
                    .background(ObsidianPlayer.pillFill, in: Circle())
                    .overlay(
                        Circle()
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                            .allowsHitTesting(false)
                    )
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help("忽略提示")
            .accessibilityLabel("忽略跳过提示")
        }
        .shadow(color: .black.opacity(0.55), radius: 16, y: 6)
    }

    private var speedPopoverButton: some View {
        let active = overlay.activePopover == .speed
        let isCustomSpeed = player.playbackSpeed != "1"
        return Button {
            overlay.togglePopover(.speed)
            overlay.reveal()
        } label: {
            Text("\(player.playbackSpeed)×")
                .font(.system(size: 11, weight: active || isCustomSpeed ? .semibold : .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(active ? ObsidianPlayer.background : Color.white.opacity(isCustomSpeed ? 0.96 : 0.82))
                .padding(.horizontal, 9)
                .frame(height: 30)
                .background(
                    active ? Color.white : Color.white.opacity(isCustomSpeed ? 0.15 : 0.08),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel("播放倍速")
        .help("播放倍速")
    }

    private var subtitleIconButton: some View {
        let active = overlay.activePopover == .subtitles
        let hasActiveSub = player.subtitles.contains(where: \.selected)
        return Button {
            overlay.togglePopover(.subtitles)
            overlay.reveal()
        } label: {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: hasActiveSub ? "captions.bubble.fill" : "captions.bubble")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(active ? ObsidianPlayer.background : Color.white.opacity(0.86))
                    .frame(width: 30, height: 30)
                if hasActiveSub && !active {
                    Circle()
                        .fill(Color.white.opacity(0.92))
                        .frame(width: 4.5, height: 4.5)
                        .offset(x: -5, y: -5)
                }
            }
        }
        .buttonStyle(ObsidianCircleButtonStyle(active: active))
        .focusEffectDisabled()
        .accessibilityLabel("字幕")
        .help("字幕")
    }

    private var volumeControlButton: some View {
        ZStack {
            osdIconButton(
                volumeSymbol,
                label: player.muted ? "取消静音 (M)" : "静音 (M)",
                active: player.muted,
                size: 30,
                iconSize: 12
            ) {
                overlay.activePopover = nil
                player.toggleMute()
            }
        }
        .overlay(alignment: .bottom) {
            if overlay.volumePopoverVisible && overlay.activePopover == nil {
                VStack(spacing: 0) {
                    ObsidianVerticalVolumeSlider(
                        level: player.muted ? 0 : player.volumeLevel / 100,
                        reduceMotion: reduceMotion,
                        onDraggingChanged: { dragging in
                            overlay.setVolumeDragging(dragging)
                        },
                        onChange: { fraction in
                            player.volume(fraction * 100)
                            overlay.reveal()
                        }
                    )
                    // Invisible bridge keeping hover continuous between popup and speaker button
                    Color.clear
                        .frame(width: 38, height: 12)
                        .contentShape(Rectangle())
                }
                .padding(.bottom, 32)
                .onHover { hovering in
                    overlay.setVolumeSliderHovered(hovering)
                }
                .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.94, anchor: .bottom)))
            }
        }
        .onHover { hovering in
            overlay.setVolumeButtonHovered(hovering)
            if hovering {
                overlay.reveal()
            }
        }
    }

    @ViewBuilder
    private func osdPopoverPanel(_ kind: PlayerOverlay.PopoverKind) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            switch kind {
            case .speed:
                popoverHeader("播放倍速")
                ForEach(["0.75", "1", "1.25", "1.5", "2"], id: \.self) { speed in
                    popoverOptionRow(
                        title: speed == "1" ? "1.0× · 正常" : "\(speed)×",
                        selected: player.playbackSpeed == speed
                    ) {
                        player.speed(speed)
                        overlay.activePopover = nil
                        overlay.reveal()
                    }
                }
            case .audio:
                popoverHeader("音轨")
                if player.audioTracks.isEmpty {
                    Text("无可选音轨")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.white.opacity(0.45))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(player.audioTracks) { track in
                                popoverOptionRow(title: track.title, selected: track.selected) {
                                    player.audio(track.id)
                                    overlay.activePopover = nil
                                    overlay.reveal()
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 220)
                }
            case .subtitles:
                popoverHeader("字幕")
                if let message = player.subtitleNotice ?? (player.hasBurnedInSubtitles ? "字幕由服务器烧录，随视频显示"
                    : player.videoReady && player.subtitles.isEmpty ? "当前片源没有可用字幕" : nil) {
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.65))
                        .padding(.horizontal, 8)
                        .padding(.bottom, 4)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if !player.hasBurnedInSubtitles || !player.subtitles.isEmpty {
                            popoverOptionRow(
                                title: player.hasBurnedInSubtitles ? "关闭额外字幕" : "关闭字幕",
                                selected: !player.subtitles.contains(where: \.selected)
                            ) {
                                player.subtitle("no")
                                overlay.activePopover = nil
                                overlay.reveal()
                            }
                        }
                        ForEach(player.subtitles) { track in
                            popoverOptionRow(title: track.title, selected: track.selected) {
                                player.subtitle(track.id)
                                if !track.id.hasPrefix("server-") { overlay.activePopover = nil }
                                overlay.reveal()
                            }
                        }
                    }
                }
                .frame(maxHeight: 210)

                switch player.subtitleSizeCapability {
                case .adjustable:
                    Divider().overlay(Color.white.opacity(0.08)).padding(.vertical, 4)
                    HStack(spacing: 6) {
                        Text("字号")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.55))
                        Spacer(minLength: 4)
                        ForEach([("小", 0.85), ("标准", 1.0), ("大", 1.2)], id: \.0) { preset in
                            let selected = abs(player.subtitleScale - preset.1) < 0.06
                            Button {
                                player.subtitleScale = preset.1
                                overlay.reveal()
                            } label: {
                                Text(preset.0)
                                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? ObsidianPlayer.background : Color.white.opacity(0.78))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(selected ? Color.white : Color.white.opacity(0.08), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                        }
                    }
                    .padding(.horizontal, 8)
                case .bitmap(let codec):
                    Text("当前为位图字幕 (\(codec))，不支持调整字号")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.52))
                        .padding(.horizontal, 8)
                        .padding(.top, 4)
                case .none:
                    EmptyView()
                }

                Divider().overlay(Color.white.opacity(0.08)).padding(.vertical, 4)

                Button {
                    overlay.activePopover = nil
                    if let url = FilePicker.subtitle() {
                        player.addSubtitle(url)
                        overlay.reveal()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus.circle")
                            .font(.system(size: 11, weight: .medium))
                        Text("加载本地字幕…")
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                    }
                    .foregroundStyle(Color.white.opacity(0.76))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .padding(.top, 2)
            case .episodes:
                episodesPopoverContent
            }
        }
        .padding(10)
        .frame(width: kind == .speed ? 168 : (kind == .episodes ? 364 : 272))
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Cinema.radiusXL, style: .continuous))
        .background(ObsidianPlayer.popoverFill, in: RoundedRectangle(cornerRadius: Cinema.radiusXL, style: .continuous))
        .overlay(specularBorder(radius: Cinema.radiusXL, opacity: 0.14))
        .shadow(color: .black.opacity(0.70), radius: 26, y: 12)
    }

    @ViewBuilder
    private var episodesPopoverContent: some View {
        HStack {
            Text(player.item?.seriesName ?? "剧集列表")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.60))
                .lineLimit(1)
            Spacer()
            if !player.seasonEpisodes.isEmpty {
                Text("\(player.seasonEpisodes.count) 集")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.42))
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 2)
        .padding(.bottom, 4)

        if player.seriesSeasons.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(player.seriesSeasons) { season in
                        let selected = season.id == player.selectedEpisodeSeasonID
                        Button {
                            player.selectEpisodeListSeason(season.id)
                            overlay.reveal()
                        } label: {
                            Text(season.name)
                                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? ObsidianPlayer.background : Color.white.opacity(0.76))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(selected ? Color.white : Color.white.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                    }
                }
                .padding(.horizontal, 6)
                .hideHorizontalScrollBar()
            }
            .scrollIndicators(.hidden)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 4)
        }

        if player.loadingSeasonEpisodes {
            HStack {
                Spacer()
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
                    .padding(.vertical, 24)
                Spacer()
            }
        } else if player.seasonEpisodes.isEmpty {
            Text("暂无分集列表")
                .font(.system(size: 12))
                .foregroundStyle(Color.white.opacity(0.45))
                .padding(.horizontal, 10)
                .padding(.vertical, 14)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(player.seasonEpisodes) { episode in
                            episodePopoverRow(episode)
                                .id(episode.id)
                        }
                    }
                }
                .frame(maxHeight: 300)
                .onAppear {
                    if let currentID = player.item?.id {
                        DispatchQueue.main.async {
                            proxy.scrollTo(currentID, anchor: .center)
                        }
                    }
                }
            }
        }
    }

    private func episodePopoverRow(_ episode: JellyfinItem) -> some View {
        let isCurrent = episode.id == player.item?.id
        let isWatched = episode.userData?.played == true
        let epNumber = episode.indexNumber.map { String(format: "E%02d", $0) }
        let titleLine = epNumber.map { "\($0) · \(episode.name)" } ?? episode.name
        let durationMinutes: Int? = episode.seconds > 0 ? max(Int((episode.seconds / 60).rounded()), 1) : nil

        return Button {
            overlay.activePopover = nil
            player.playEpisode(episode, store: store)
            overlay.reveal()
        } label: {
            HStack(spacing: 10) {
                ZStack(alignment: .bottomLeading) {
                    MediaArtwork(item: episode, client: store.client, wide: true)
                        .frame(width: 76, height: 43)
                        .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusXS, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: Cinema.radiusXS, style: .continuous)
                                .strokeBorder(Color.white.opacity(isCurrent ? 0.45 : 0.08), lineWidth: isCurrent ? Cinema.borderWidth : Cinema.hairlineWidth)
                        }

                    if isCurrent {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(ObsidianPlayer.background)
                            .frame(width: 20, height: 20)
                            .background(Color.white.opacity(0.95), in: Circle())
                            .frame(width: 76, height: 43)
                            .background(Color.black.opacity(0.32), in: RoundedRectangle(cornerRadius: Cinema.radiusXS, style: .continuous))
                    } else if episode.progress > 0.02 && episode.progress < 0.96 {
                        GeometryReader { bar in
                            ZStack(alignment: .leading) {
                                Rectangle().fill(Color.black.opacity(0.45))
                                Rectangle()
                                    .fill(Color.white.opacity(0.92))
                                    .frame(width: bar.size.width * episode.progress)
                            }
                        }
                        .frame(height: 2.5)
                        .clipShape(Capsule())
                        .padding(.horizontal, 4)
                        .padding(.bottom, 4)
                    }
                }
                .frame(width: 76, height: 43)

                VStack(alignment: .leading, spacing: 3) {
                    Text(titleLine)
                        .font(.system(size: 12, weight: isCurrent ? .semibold : .medium))
                        .foregroundStyle(isCurrent ? ObsidianPlayer.textPrimary : Color.white.opacity(0.84))
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        if isCurrent {
                            Text("正在播放")
                                .foregroundStyle(Color.white.opacity(0.85))
                        } else if let mins = durationMinutes {
                            Text("\(mins) 分钟")
                                .foregroundStyle(Color.white.opacity(0.46))
                        }
                        if isWatched && !isCurrent {
                            Text("· 已观看")
                                .foregroundStyle(Color.white.opacity(0.38))
                        }
                    }
                    .font(.system(size: 11))
                }

                Spacer(minLength: 4)

                if isCurrent {
                    Image(systemName: "waveform")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(ObsidianPlayer.textPrimary)
                } else if isWatched {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.38))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                isCurrent ? Color.white.opacity(0.13) : Color.clear,
                in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }

    private func popoverHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.45))
            .padding(.horizontal, 8)
            .padding(.top, 2)
            .padding(.bottom, 4)
    }

    private func popoverOptionRow(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? ObsidianPlayer.textPrimary : Color.white.opacity(0.75))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 6)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(ObsidianPlayer.textPrimary)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                selected ? Color.white.opacity(0.13) : Color.clear,
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }

    private func seekStepButton(direction: PlaybackLogic.SeekDirection) -> some View {
        let isForward = direction == .forward
        let symbol = isForward ? "goforward.15" : "gobackward.15"
        let label = isForward ? "快进 15 秒 (→ / L)" : "后退 15 秒 (← / J)"
        let isPreparing = overlay.preparingSeekDirection == direction
        let isPulsing = overlay.activeSeekFeedback == direction
        let pulsePhase = isPulsing ? overlay.seekPulsePhase : 0
        let kickAngle: Double = {
            guard !reduceMotion else { return 0 }
            let sign: Double = isForward ? 1 : -1
            if pulsePhase == 2 { return sign * 26 }
            if pulsePhase == 1 { return sign * 19 }
            if isPreparing { return sign * 8 }
            return 0
        }()
        let iconScale: CGFloat = {
            guard !reduceMotion else { return 1 }
            if pulsePhase == 2 { return 1.18 }
            if pulsePhase == 1 { return 1.13 }
            if isPreparing { return 0.90 }
            return 1.0
        }()
        let fillOpacity: Double = isPulsing ? 0.28 : (isPreparing ? 0.19 : 0.08)

        return Button {
            overlay.activePopover = nil
            let delta = isForward ? PlaybackLogic.defaultSeekStep : -PlaybackLogic.defaultSeekStep
            player.skip(delta)
            overlay.triggerSeekFeedback(direction)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: (isPulsing || isPreparing) ? .semibold : .medium))
                .foregroundStyle((isPulsing || isPreparing) ? Color.white : Color.white.opacity(0.86))
                .rotationEffect(.degrees(kickAngle))
                .scaleEffect(iconScale)
                .frame(width: 32, height: 32)
                .background(Color.white.opacity(fillOpacity), in: Circle())
                .overlay {
                    if isPulsing || isPreparing {
                        Circle()
                            .strokeBorder(Color.white.opacity(isPulsing ? 0.42 : 0.24), lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                }
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.58), value: pulsePhase)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isPreparing)
        .accessibilityLabel(label)
        .help(label)
    }

    private func osdIconButton(
        _ symbol: String,
        label: String,
        active: Bool = false,
        size: CGFloat = 34,
        iconSize: CGFloat = 14,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            action()
            overlay.reveal()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(active ? ObsidianPlayer.background : Color.white.opacity(0.86))
                .frame(width: size, height: size)
        }
        .buttonStyle(ObsidianCircleButtonStyle(active: active))
        .focusEffectDisabled()
        .accessibilityLabel(label)
        .help(label)
    }

    // MARK: - Episode End-Card ("下一集"终幕衔接卡片)

    private var episodeEndCard: some View {
        ZStack {
            Color.black.opacity(0.74)
                .ignoresSafeArea()

            if let next = player.next {
                VStack(alignment: .leading, spacing: 18) {
                    // Header + live countdown badge
                    HStack(alignment: .center, spacing: 10) {
                        Text("本集播放完毕")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.55))
                        Spacer()
                        if let remaining = player.nextEpisodeCountdown {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(Color.white.opacity(0.9))
                                    .frame(width: 6, height: 6)
                                Text("\(remaining) 秒后自动播放")
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(ObsidianPlayer.textPrimary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.white.opacity(0.11), in: Capsule())
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                                    .allowsHitTesting(false)
                            )
                        }
                    }

                    // Next episode still + title & episode label
                    HStack(alignment: .center, spacing: 16) {
                        MediaArtwork(item: next, client: store.client, wide: true)
                            .frame(width: 160, height: 90)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(specularBorder(radius: 12, opacity: 0.14))
                            .shadow(color: .black.opacity(0.45), radius: 12, y: 6)

                        VStack(alignment: .leading, spacing: 5) {
                            Text(nextEpisodeOverline(next))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.55))
                                .lineLimit(1)

                            Text(next.name)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(ObsidianPlayer.textPrimary)
                                .lineLimit(2)

                            if let overview = next.overview?.trimmingCharacters(in: .whitespacesAndNewlines), !overview.isEmpty {
                                Text(overview)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.white.opacity(0.62))
                                    .lineLimit(2)
                            } else if let series = next.seriesName, !series.isEmpty {
                                Text(series)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.white.opacity(0.62))
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }

                    // Action row: Replay, Cancel Auto-Play, Play Next Now
                    HStack(spacing: 10) {
                        Button {
                            player.replay()
                            overlay.reveal()
                        } label: {
                            Label("重播", systemImage: "arrow.counterclockwise")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(ObsidianPlayer.textPrimary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(Color.white.opacity(0.10), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()

                        Spacer(minLength: 8)

                        if player.nextEpisodeCountdown != nil {
                            Button {
                                player.cancelNextEpisodeCountdown()
                                overlay.reveal()
                            } label: {
                                Text("取消自动播放")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.82))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 9)
                                    .background(Color.white.opacity(0.08), in: Capsule())
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                                            .allowsHitTesting(false)
                                    )
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                        }

                        Button {
                            player.cancelNextEpisodeCountdown()
                            Task { await player.open(next, store: store) }
                        } label: {
                            Label("立即播放下一集", systemImage: "play.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(ObsidianPlayer.background)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 9)
                                .background(Color.white, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                    }
                    .padding(.top, 2)
                }
                .padding(24)
                .frame(maxWidth: 520)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Cinema.radiusModal, style: .continuous))
                .background(ObsidianPlayer.endCardFill, in: RoundedRectangle(cornerRadius: Cinema.radiusModal, style: .continuous))
                .overlay(specularBorder(radius: Cinema.radiusModal, opacity: 0.14))
                .shadow(color: .black.opacity(0.80), radius: 36, y: 18)
                .padding(24)
            } else {
                // Movie or final episode end-card
                VStack(spacing: 16) {
                    Text("播放结束")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.55))
                    if let title = player.title {
                        Text(title)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(ObsidianPlayer.textPrimary)
                            .multilineTextAlignment(.center)
                    }
                    Button {
                        player.replay()
                        overlay.reveal()
                    } label: {
                        Label("重播", systemImage: "arrow.counterclockwise")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(ObsidianPlayer.background)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 10)
                            .background(Color.white, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .padding(.top, 4)
                }
                .padding(28)
                .frame(minWidth: 320, maxWidth: 440)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Cinema.radiusModal, style: .continuous))
                .background(ObsidianPlayer.endCardFill, in: RoundedRectangle(cornerRadius: Cinema.radiusModal, style: .continuous))
                .overlay(specularBorder(radius: Cinema.radiusModal, opacity: 0.14))
                .shadow(color: .black.opacity(0.80), radius: 36, y: 18)
                .padding(24)
            }
        }
    }

    private func nextEpisodeOverline(_ next: JellyfinItem) -> String {
        if let season = next.parentIndexNumber, let episode = next.indexNumber {
            let code = String(format: "S%dE%02d", season, episode)
            if let series = next.seriesName, !series.isEmpty {
                return "下一集 · \(code) · \(series)"
            }
            return "下一集 · \(code)"
        }
        return "下一集 · \(next.episodeLabel)"
    }

    private func transientHUDView(_ hud: PlayerOverlay.TransientHUD) -> some View {
        HStack(spacing: 8) {
            Image(systemName: hud.icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(hud.persistent ? Color.white : Color.white.opacity(0.92))

            Text(hud.text)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(ObsidianPlayer.textPrimary)

            if let progress = hud.progress {
                let clamped = min(max(progress, 0), 1)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.20))
                        .frame(width: 48, height: 3)
                    if clamped > 0 {
                        Capsule()
                            .fill(Color.white.opacity(0.95))
                            .frame(width: max(48 * clamped, 3), height: 3)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(.ultraThinMaterial, in: Capsule())
        .background(ObsidianPlayer.capsuleFill, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(hud.persistent ? 0.24 : 0.16), .white.opacity(0.05)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: Cinema.borderWidth
                )
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.55), radius: 16, y: 6)
    }

    // MARK: - Window, Keyboard & Drag-Drop

    private func toggleFullScreen() { NSApp.keyWindow?.toggleFullScreen(nil) }

    private func installKeyMonitor() {
        overlay.installKeyMonitor { [player, store, overlay] event in
            guard player.isPresented, NSApp.modalWindow == nil else {
                if event.type == .keyUp && event.keyCode == 124 {
                    overlay.cancelRightKeyHold(player: player)
                }
                return false
            }
            if let keyWindow = NSApp.keyWindow, keyWindow is NSPanel {
                return false
            }
            if let eventWindow = event.window, eventWindow is NSPanel {
                return false
            }

            if event.type == .keyUp {
                if event.keyCode == 124 {
                    return overlay.handleRightArrowKeyUp(player: player)
                }
                return false
            }

            if let responder = NSApp.keyWindow?.firstResponder,
               responder is NSTextView || responder is NSTextField {
                return false
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let disallowed: NSEvent.ModifierFlags = [.command, .control, .option]
            guard flags.intersection(disallowed).isEmpty else { return false }
            let shift = flags.contains(.shift)

            switch event.keyCode {
            case 49: // Space
                overlay.activePopover = nil
                overlay.cancelRightKeyHold(player: player)
                let wasEndedOrFailed = player.ended || player.failure != nil
                let wasPaused = player.paused
                player.toggle()
                if wasEndedOrFailed {
                    overlay.showTransientHUD(icon: "arrow.counterclockwise", text: "重新播放")
                } else if wasPaused {
                    overlay.dismissIfIdle()
                    overlay.showTransientHUD(icon: "play.fill", text: "继续播放")
                } else {
                    overlay.reveal()
                }
                return true
            case 123: // Left Arrow
                overlay.activePopover = nil
                let delta: Double = shift ? -PlaybackLogic.coarseSeekStep : -PlaybackLogic.defaultSeekStep
                player.skip(delta)
                overlay.triggerSeekFeedback(.backward)
                return true
            case 124: // Right Arrow (short press: +15s; long press while playing: 2x speed boost)
                overlay.activePopover = nil
                if shift || player.paused || player.ended || player.failure != nil {
                    let delta: Double = shift ? PlaybackLogic.coarseSeekStep : PlaybackLogic.defaultSeekStep
                    player.skip(delta)
                    overlay.triggerSeekFeedback(.forward)
                    return true
                }
                return overlay.handleRightArrowKeyDown(isRepeat: event.isARepeat, player: player)
            case 126: // Up Arrow
                player.adjustVolume(by: 5)
                overlay.showVolumeHUD(level: player.volumeLevel, muted: player.muted)
                return true
            case 125: // Down Arrow
                player.adjustVolume(by: -5)
                overlay.showVolumeHUD(level: player.volumeLevel, muted: player.muted)
                return true
            case 48: // Tab
                if player.activeSkipSegment != nil {
                    let label = player.activeSkipSegment?.label ?? "已跳过"
                    player.skipActiveSegment()
                    overlay.showTransientHUD(icon: "forward.end.fill", text: label)
                    return true
                }
                return false
            case 53: // Escape
                overlay.cancelRightKeyHold(player: player)
                if overlay.activePopover != nil {
                    overlay.activePopover = nil
                } else if player.nextEpisodeCountdown != nil {
                    player.cancelNextEpisodeCountdown()
                } else if overlay.diagnostics {
                    overlay.diagnostics = false
                } else if let window = NSApp.keyWindow, window.styleMask.contains(.fullScreen) {
                    window.toggleFullScreen(nil)
                } else {
                    player.minimize()
                }
                overlay.reveal()
                return true
            default:
                break
            }

            guard let chars = event.charactersIgnoringModifiers?.lowercased() else { return false }
            switch chars {
            case "k":
                overlay.activePopover = nil
                overlay.cancelRightKeyHold(player: player)
                let wasEndedOrFailed = player.ended || player.failure != nil
                let wasPaused = player.paused
                player.toggle()
                if wasEndedOrFailed {
                    overlay.showTransientHUD(icon: "arrow.counterclockwise", text: "重新播放")
                } else if wasPaused {
                    overlay.dismissIfIdle()
                    overlay.showTransientHUD(icon: "play.fill", text: "继续播放")
                } else {
                    overlay.reveal()
                }
                return true
            case "j":
                overlay.activePopover = nil
                player.skip(-PlaybackLogic.defaultSeekStep)
                overlay.triggerSeekFeedback(.backward)
                return true
            case "l":
                overlay.activePopover = nil
                player.skip(PlaybackLogic.defaultSeekStep)
                overlay.triggerSeekFeedback(.forward)
                return true
            case "m":
                player.toggleMute()
                overlay.showVolumeHUD(level: player.volumeLevel, muted: player.muted)
                return true
            case "f":
                overlay.activePopover = nil
                NSApp.keyWindow?.toggleFullScreen(nil)
                overlay.reveal()
                return true
            case "i":
                overlay.activePopover = nil
                overlay.diagnostics.toggle()
                overlay.reveal()
                return true
            case "e":
                if player.item?.type == "Episode" || !player.seasonEpisodes.isEmpty || player.previous != nil || player.next != nil {
                    overlay.togglePopover(.episodes)
                    overlay.reveal()
                    return true
                }
                return false
            case "[":
                if player.previous != nil {
                    overlay.activePopover = nil
                    player.playPrevious(store: store)
                    overlay.reveal()
                    return true
                }
                return false
            case "]":
                if player.next != nil {
                    overlay.activePopover = nil
                    player.playNext(store: store)
                    overlay.reveal()
                    return true
                }
                return false
            default:
                return false
            }
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            Self.loadDroppedFileURL(from: provider) { [player, overlay] url in
                if PlaybackLogic.isSubtitleFile(url) {
                    player.addSubtitle(url)
                } else {
                    player.openLocal(url)
                }
                overlay.reveal()
            }
        }
        return accepted
    }

    /// Loads a dropped file URL outside `@MainActor` isolation because `NSItemProvider.loadItem`
    /// invokes its completion handler on an XPC background queue (Swift 6 would otherwise trap).
    nonisolated static func loadDroppedFileURL(
        from provider: NSItemProvider,
        onLoaded: @escaping @MainActor (URL) -> Void
    ) {
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let rawURL: URL?
            if let data = item as? Data {
                rawURL = URL(dataRepresentation: data, relativeTo: nil)
            } else if let url = item as? URL {
                rawURL = url
            } else {
                rawURL = nil
            }
            guard let url = rawURL, url.isFileURL else { return }
            Task { @MainActor in
                onLoaded(url)
            }
        }
    }
}

private struct PlayerTimeline: View {
    let player: PlaybackSession
    @ObservedObject var overlay: PlayerOverlay
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let displayPosition = overlay.seeking ? overlay.position : player.position
        let safeDuration = max(player.duration, 0)
        let playedFraction = safeDuration > 0 ? min(max(displayPosition / safeDuration, 0), 1) : 0
        let remaining = max(safeDuration - displayPosition, 0)

        return VStack(spacing: 4) {
            ObsidianProgressBar(
                playedFraction: playedFraction,
                bufferedFraction: player.bufferedProgress,
                duration: safeDuration,
                chapters: player.chapters,
                isSeeking: overlay.seeking,
                reduceMotion: reduceMotion,
                formatTime: time,
                onScrubChanged: { fraction in
                    guard safeDuration > 0 else { return }
                    overlay.activePopover = nil
                    overlay.seeking = true
                    overlay.position = fraction * safeDuration
                    overlay.reveal()
                },
                onScrubEnded: { fraction in
                    guard safeDuration > 0 else {
                        overlay.seeking = false
                        return
                    }
                    let target = fraction * safeDuration
                    overlay.position = target
                    overlay.seeking = false
                    player.seek(target)
                    overlay.reveal()
                },
                onAdjustByStep: { delta in
                    overlay.activePopover = nil
                    player.skip(delta)
                    overlay.reveal()
                }
            )

            HStack {
                Text(time(displayPosition))
                    .foregroundStyle(Color.white.opacity(0.76))
                Spacer(minLength: 8)
                if player.chapters.count > 1, let chapter = player.currentChapter {
                    chapterMenu(current: chapter)
                }
                Spacer(minLength: 8)
                Button {
                    overlay.toggleTimeDisplayMode()
                    overlay.reveal()
                } label: {
                    if safeDuration > 0 {
                        Text(overlay.showRemainingTime ? "-\(time(remaining))" : time(safeDuration))
                            .foregroundStyle(Color.white.opacity(0.60))
                    } else {
                        Text("0:00")
                            .foregroundStyle(Color.white.opacity(0.46))
                    }
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help(overlay.showRemainingTime ? "点击切换为总片长" : "点击切换为剩余时间")
            }
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .monospacedDigit()
        }
    }

    private func chapterMenu(current: PlaybackLogic.Chapter) -> some View {
        Menu {
            ForEach(player.chapters) { chapter in
                Button {
                    player.jumpToChapter(chapter)
                    overlay.reveal()
                } label: {
                    let label = "\(time(chapter.startTime)) · \(chapter.title)"
                    if chapter.id == current.id {
                        Label(label, systemImage: "checkmark")
                    } else {
                        Text(label)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(current.title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.78))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.42))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Color.white.opacity(0.06), in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(maxWidth: 240)
        .help("切换章节")
    }

    private func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let whole = Int(seconds)
        if whole >= 3600 { return String(format: "%d:%02d:%02d", whole / 3600, whole / 60 % 60, whole % 60) }
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}

private struct PlayerDiagnosticsCard: View {
    let player: PlaybackSession
    let copied: Bool
    let onCopy: () -> Void
    let onExport: () -> Void

    var body: some View {
        let d = player.diagnostics
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text("\(d.playMethod) · \(d.verificationLevel)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(d.playMethod == "Transcode" ? Cinema.amber : ObsidianPlayer.textPrimary)
                Spacer(minLength: 12)
                Button(copied ? "已复制" : "复制", action: onCopy)
                    .buttonStyle(ObsidianMiniPillButtonStyle())
                    .focusEffectDisabled()
                Button("导出…", action: onExport)
                    .buttonStyle(ObsidianMiniPillButtonStyle())
                    .focusEffectDisabled()
            }
            Divider().overlay(Color.white.opacity(0.08))
            diagRow("渲染", d.renderBackend)
            diagRow("解码", d.decoder)
            diagRow("视频", "\(d.videoCodec) · \(d.resolution) · \(d.fps) · \(d.pixelFormat)")
            diagRow("色彩", d.colorInput)
            diagRow("输出", d.hdrOutputStatus)
            diagRow("音频", "\(d.audioInput) → \(d.audioOutput)")
            diagRow("字幕", d.subtitleStatus)
            diagRow("性能", "缓冲 \(d.bufferDuration) · 丢帧 \(d.droppedFrames) · 偏差 \(d.avSync)")
            if d.syncPending {
                HStack(spacing: 5) {
                    Circle().fill(Cinema.amber).frame(width: 6, height: 6)
                    Text("观看进度待补偿同步")
                }
                .foregroundStyle(Cinema.amber)
                .padding(.top, 2)
            }
        }
        .font(.system(size: 11, design: .monospaced))
        .monospacedDigit()
        .padding(14)
        .frame(maxWidth: 440, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Cinema.radiusXL, style: .continuous))
        .background(ObsidianPlayer.hudFill, in: RoundedRectangle(cornerRadius: Cinema.radiusXL, style: .continuous))
        .overlay(specularBorder(radius: Cinema.radiusXL, opacity: 0.13))
        .shadow(color: .black.opacity(0.62), radius: 24, y: 10)
    }

    private func diagRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .foregroundStyle(Color.white.opacity(0.50))
                .frame(width: 30, alignment: .leading)
            Text(value)
                .foregroundStyle(Color.white.opacity(0.92))
                .lineLimit(2)
        }
    }
}

private func specularBorder(radius: CGFloat, opacity: Double) -> some View {
    RoundedRectangle(cornerRadius: radius, style: .continuous)
        .strokeBorder(
            LinearGradient(
                colors: [.white.opacity(opacity), .white.opacity(opacity * 0.35), .clear],
                startPoint: .top,
                endPoint: .bottom
            ),
            lineWidth: 1
        )
        .allowsHitTesting(false)
}

// MARK: - Interactive 3-Segment Progress Bar

private struct ObsidianProgressBar: View {
    let playedFraction: Double
    let bufferedFraction: Double
    let duration: Double
    var chapters: [PlaybackLogic.Chapter] = []
    let isSeeking: Bool
    let reduceMotion: Bool
    let formatTime: (Double) -> String
    let onScrubChanged: (Double) -> Void
    let onScrubEnded: (Double) -> Void
    let onAdjustByStep: (Double) -> Void

    private var hovered = State<Bool>(wrappedValue: false)
    private var hoverFraction = State<Double?>(wrappedValue: nil)

    private var expanded: Bool { hovered.wrappedValue || isSeeking }

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let clampedPlayed = min(max(playedFraction, 0), 1)
            let clampedBuffered = min(max(max(bufferedFraction, clampedPlayed), 0), 1)
            let barHeight: CGFloat = expanded ? 8 : 5
            let playedWidth = width * clampedPlayed
            let bufferedWidth = width * clampedBuffered
            let thumbDiameter: CGFloat = isSeeking ? 14 : 12
            let thumbX = min(max(playedWidth, thumbDiameter / 2), width - thumbDiameter / 2)
            let previewFraction = isSeeking ? clampedPlayed : hoverFraction.wrappedValue

            ZStack(alignment: .leading) {
                // Remaining track (white 15%)
                Capsule()
                    .fill(ObsidianPlayer.progressTrack)
                    .frame(height: barHeight)

                // Buffered segment (white 30%)
                if bufferedWidth > 0 {
                    Capsule()
                        .fill(ObsidianPlayer.progressBuffered)
                        .frame(width: max(bufferedWidth, barHeight), height: barHeight)
                }

                // Played segment (white 95%)
                if playedWidth > 0 {
                    Capsule()
                        .fill(ObsidianPlayer.progressPlayed)
                        .frame(width: max(playedWidth, barHeight), height: barHeight)
                }

                // Subtle chapter boundary ticks (only when file contains multiple chapters)
                if chapters.count > 1, duration > 0 {
                    ForEach(chapters.dropFirst()) { chapter in
                        let frac = min(max(chapter.startTime / duration, 0), 1)
                        if frac > 0.01 && frac < 0.99 {
                            Rectangle()
                                .fill(Color.black.opacity(0.68))
                                .frame(width: 1.5, height: barHeight)
                                .position(x: width * frac, y: geometry.size.height / 2)
                                .allowsHitTesting(false)
                        }
                    }
                }

                // Live thumb indicator on hover / drag
                if expanded {
                    Circle()
                        .fill(Color.white)
                        .frame(width: thumbDiameter, height: thumbDiameter)
                        .shadow(color: .black.opacity(0.55), radius: 5, y: 2)
                        .position(x: thumbX, y: geometry.size.height / 2)
                }

                // Floating live time + chapter tooltip while hovering or dragging
                if let previewFraction, duration > 0 {
                    let hoverTime = previewFraction * duration
                    let hoverChapter = chapters.count > 1 ? PlaybackLogic.currentChapter(at: hoverTime, in: chapters)?.title : nil
                    let tooltipText = PlaybackLogic.formatProgressTooltip(
                        timeText: formatTime(hoverTime),
                        chapterTitle: hoverChapter
                    )
                    let visualUnits = tooltipText.unicodeScalars.reduce(CGFloat(0)) { acc, scalar in
                        acc + (scalar.isASCII ? 6.5 : 11.0)
                    }
                    let estimatedHalfWidth = min(max((visualUnits + 18) * 0.5, 28), max(width * 0.5 - 4, 28))
                    let tooltipX = min(max(width * previewFraction, estimatedHalfWidth), width - estimatedHalfWidth)
                    Text(tooltipText)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(ObsidianPlayer.textPrimary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(Cinema.popover, in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                                .allowsHitTesting(false)
                        )
                        .shadow(color: .black.opacity(0.55), radius: 8, y: 3)
                        .position(x: tooltipX, y: -14)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    hovered.wrappedValue = true
                    hoverFraction.wrappedValue = min(max(location.x / width, 0), 1)
                case .ended:
                    hovered.wrappedValue = false
                    hoverFraction.wrappedValue = nil
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let fraction = min(max(value.location.x / width, 0), 1)
                        hoverFraction.wrappedValue = fraction
                        onScrubChanged(fraction)
                    }
                    .onEnded { value in
                        let fraction = min(max(value.location.x / width, 0), 1)
                        onScrubEnded(fraction)
                    }
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: expanded)
        }
        .frame(height: 20)
        .accessibilityElement()
        .accessibilityLabel("播放进度")
        .accessibilityValue(formatTime(playedFraction * duration))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onAdjustByStep(15)
            case .decrement: onAdjustByStep(-15)
            @unknown default: break
            }
        }
    }
}

// MARK: - Hover Vertical Volume Slider Capsule

private struct ObsidianVerticalVolumeSlider: View {
    let level: Double
    let reduceMotion: Bool
    let onDraggingChanged: (Bool) -> Void
    let onChange: (Double) -> Void

    private var dragging = State<Bool>(wrappedValue: false)

    var body: some View {
        let clamped = min(max(level, 0), 1)
        let pct = Int((clamped * 100).rounded())

        VStack(spacing: 8) {
            Text("\(pct)")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(Color.white.opacity(0.78))

            GeometryReader { geometry in
                let height = max(geometry.size.height, 1)
                let trackWidth: CGFloat = dragging.wrappedValue ? 6 : 4.5
                let fillHeight = height * clamped
                let knobY = min(max(height - fillHeight, 5), height - 5)

                ZStack(alignment: .bottom) {
                    Capsule()
                        .fill(Color.white.opacity(0.18))
                        .frame(width: trackWidth, height: height)
                    if fillHeight > 0 {
                        Capsule()
                            .fill(Color.white.opacity(0.92))
                            .frame(width: trackWidth, height: max(fillHeight, trackWidth))
                    }
                    Circle()
                        .fill(Color.white)
                        .frame(width: 11, height: 11)
                        .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
                        .position(x: geometry.size.width / 2, y: knobY)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if !dragging.wrappedValue {
                                dragging.wrappedValue = true
                                onDraggingChanged(true)
                            }
                            let fraction = min(max(1 - (value.location.y / height), 0), 1)
                            onChange(fraction)
                        }
                        .onEnded { value in
                            dragging.wrappedValue = false
                            onDraggingChanged(false)
                            let fraction = min(max(1 - (value.location.y / height), 0), 1)
                            onChange(fraction)
                        }
                )
                .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: dragging.wrappedValue)
            }
            .frame(width: 24, height: 92)
        }
        .padding(.vertical, 10)
        .frame(width: 38)
        .background(.ultraThinMaterial, in: Capsule())
        .background(ObsidianPlayer.popoverFill, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.16), .white.opacity(0.05)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.68), radius: 20, y: 8)
        .accessibilityElement()
        .accessibilityLabel("音量")
        .accessibilityValue("\(pct)%")
    }
}

// MARK: - Obsidian Button Styles

private struct ObsidianCircleButtonStyle: ButtonStyle {
    var active = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                active
                    ? Color.white.opacity(configuration.isPressed ? 0.80 : 1)
                    : Color.white.opacity(configuration.isPressed ? 0.20 : 0.08),
                in: Circle()
            )
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
    }
}

private struct ObsidianPrimaryPlayButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
    }
}

private struct ObsidianMiniPillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.88))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.white.opacity(configuration.isPressed ? 0.20 : 0.10), in: Capsule())
    }
}

// MARK: - Overlay Visibility State

@MainActor private final class PlayerOverlay: ObservableObject {
    enum PopoverKind: Equatable {
        case speed, audio, subtitles, episodes
    }

    struct TransientHUD: Equatable {
        let icon: String
        let text: String
        let progress: Double?
        let persistent: Bool
    }

    @Published var visible = true
    @Published var isFullScreen = false
    @Published var diagnostics = false
    @Published var copiedDiagnostics = false
    @Published var hoveringControls = false
    @Published var hoveringTopBar = false
    @Published var activePopover: PopoverKind? = nil
    @Published var volumePopoverVisible = false
    @Published var seeking = false
    @Published var position = 0.0
    @Published var hud: TransientHUD? = nil
    @Published var preparingSeekDirection: PlaybackLogic.SeekDirection? = nil
    @Published var activeSeekFeedback: PlaybackLogic.SeekDirection? = nil
    @Published var seekPulsePhase = 0
    @Published var showRemainingTime: Bool = UserDefaults.standard.bool(forKey: "playerShowRemainingTime")
    private var volumeButtonHovered = false
    private var volumeSliderHovered = false
    private var volumeDragging = false
    private var lastHoverLocation: CGPoint?
    private var volumeHideTask: Task<Void, Never>?
    private var hide: Task<Void, Never>?
    private var hudHideTask: Task<Void, Never>?
    private var seekFeedbackTask: Task<Void, Never>?
    private var seekAccumulator = PlaybackLogic.SeekHUDAccumulator()
    private var rightHoldTask: Task<Void, Never>?
    private var rightKeyHeld = false
    private var rightKeyBoosted = false
    nonisolated(unsafe) private var keyMonitor: Any?

    deinit {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    func installKeyMonitor(_ handler: @escaping @MainActor (NSEvent) -> Bool) {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
            nonisolated(unsafe) let localEvent = event
            let handled = MainActor.assumeIsolated {
                handler(localEvent)
            }
            return handled ? nil : event
        }
    }

    func removeKeyMonitor() {
        rightHoldTask?.cancel()
        rightHoldTask = nil
        hudHideTask?.cancel()
        hudHideTask = nil
        seekFeedbackTask?.cancel()
        seekFeedbackTask = nil
        preparingSeekDirection = nil
        activeSeekFeedback = nil
        seekPulsePhase = 0
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    func dismissIfIdle() {
        guard PlaybackLogic.OSDAutoHidePolicy.canAutoHide(
            seeking: seeking,
            volumeDragging: volumeDragging,
            hasActivePopover: activePopover != nil
        ) else { return }
        hide?.cancel()
        hoveringControls = false
        hoveringTopBar = false
        volumeButtonHovered = false
        volumeSliderHovered = false
        volumeHideTask?.cancel()
        volumeHideTask = nil
        volumePopoverVisible = false
        visible = false
    }

    func handlePointerMoved(to location: CGPoint) {
        if let last = lastHoverLocation,
           abs(location.x - last.x) < 1.0 && abs(location.y - last.y) < 1.0 {
            return
        }
        lastHoverLocation = location
        reveal()
    }

    func handlePointerExited() {
        lastHoverLocation = nil
        if visible {
            rescheduleAutoHide()
        }
    }

    func setControlsHovered(_ hovering: Bool) {
        hoveringControls = hovering
        if hovering {
            reveal()
        } else if visible {
            rescheduleAutoHide()
        }
    }

    func setTopBarHovered(_ hovering: Bool) {
        hoveringTopBar = hovering
        if hovering {
            reveal()
        } else if visible {
            rescheduleAutoHide()
        }
    }

    func resetTransientChrome() {
        hoveringControls = false
        hoveringTopBar = false
        activePopover = nil
        volumeButtonHovered = false
        volumeSliderHovered = false
        volumeDragging = false
        lastHoverLocation = nil
        volumeHideTask?.cancel()
        volumeHideTask = nil
        volumePopoverVisible = false
        seekFeedbackTask?.cancel()
        seekFeedbackTask = nil
        preparingSeekDirection = nil
        activeSeekFeedback = nil
        seekPulsePhase = 0
    }

    func showTransientHUD(icon: String, text: String, progress: Double? = nil, durationMs: Int = 650) {
        seekAccumulator.reset()
        hudHideTask?.cancel()
        let savedBoostHUD = rightKeyBoosted ? hud : nil
        hud = TransientHUD(icon: icon, text: text, progress: progress, persistent: false)
        hudHideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(durationMs))
            guard !Task.isCancelled, let self, self.hud?.persistent == false else { return }
            if self.rightKeyBoosted, let savedBoostHUD {
                self.hud = savedBoostHUD
            } else {
                self.hud = nil
            }
        }
    }

    func prepareSeek(_ direction: PlaybackLogic.SeekDirection) {
        preparingSeekDirection = direction
        reveal()
    }

    func triggerSeekFeedback(_ direction: PlaybackLogic.SeekDirection) {
        preparingSeekDirection = nil
        activeSeekFeedback = direction
        seekPulsePhase = (seekPulsePhase == 1) ? 2 : 1
        reveal()
        seekFeedbackTask?.cancel()
        seekFeedbackTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(240))
            guard !Task.isCancelled, let self else { return }
            self.activeSeekFeedback = nil
            self.seekPulsePhase = 0
        }
    }

    func showVolumeHUD(level: Double, muted: Bool) {
        let pct = Int(level.rounded())
        let icon: String
        let text: String
        let fraction: Double
        if muted || pct <= 0 {
            icon = "speaker.slash.fill"
            text = "已静音"
            fraction = 0
        } else {
            icon = pct < 50 ? "speaker.wave.1.fill" : "speaker.wave.2.fill"
            text = "\(pct)%"
            fraction = Double(pct) / 100.0
        }
        showTransientHUD(icon: icon, text: text, progress: fraction)
    }

    func handleRightArrowKeyDown(isRepeat: Bool, player: PlaybackSession) -> Bool {
        if rightKeyHeld || isRepeat {
            return true
        }
        rightKeyHeld = true
        rightKeyBoosted = false
        prepareSeek(.forward)
        rightHoldTask?.cancel()
        rightHoldTask = Task { [weak self, weak player] in
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled, let self, let player,
                  self.rightKeyHeld, player.isPresented,
                  !player.paused, !player.ended, player.failure == nil else { return }
            self.preparingSeekDirection = nil
            self.rightKeyBoosted = true
            player.beginSpeedBoost()
            self.hudHideTask?.cancel()
            self.seekAccumulator.reset()
            self.hud = TransientHUD(
                icon: "forward.fill",
                text: "\(player.playbackSpeed)× 快进中",
                progress: nil,
                persistent: true
            )
        }
        return true
    }

    func handleRightArrowKeyUp(player: PlaybackSession) -> Bool {
        guard rightKeyHeld else { return false }
        rightHoldTask?.cancel()
        rightHoldTask = nil
        rightKeyHeld = false
        preparingSeekDirection = nil
        if rightKeyBoosted {
            rightKeyBoosted = false
            player.endSpeedBoost()
            if hud?.persistent == true {
                hud = nil
            }
            reveal()
        } else {
            player.skip(PlaybackLogic.defaultSeekStep)
            triggerSeekFeedback(.forward)
        }
        return true
    }

    func cancelRightKeyHold(player: PlaybackSession) {
        rightHoldTask?.cancel()
        rightHoldTask = nil
        rightKeyHeld = false
        preparingSeekDirection = nil
        if rightKeyBoosted || player.isSpeedBoosting {
            rightKeyBoosted = false
            player.endSpeedBoost()
            if hud?.persistent == true {
                hud = nil
            }
        }
    }

    func toggleTimeDisplayMode() {
        showRemainingTime.toggle()
        UserDefaults.standard.set(showRemainingTime, forKey: "playerShowRemainingTime")
    }

    func togglePopover(_ kind: PopoverKind) {
        let next: PopoverKind? = (activePopover == kind) ? nil : kind
        activePopover = next
        if next != nil {
            volumeHideTask?.cancel()
            volumeHideTask = nil
            volumePopoverVisible = false
        }
    }

    func setVolumeButtonHovered(_ hovering: Bool) {
        volumeButtonHovered = hovering
        updateVolumePopover()
        if visible { rescheduleAutoHide() }
    }

    func setVolumeSliderHovered(_ hovering: Bool) {
        volumeSliderHovered = hovering
        updateVolumePopover()
        if visible { rescheduleAutoHide() }
    }

    func setVolumeDragging(_ dragging: Bool) {
        volumeDragging = dragging
        updateVolumePopover()
        if visible { rescheduleAutoHide() }
    }

    private func updateVolumePopover() {
        if activePopover != nil {
            volumeHideTask?.cancel()
            volumeHideTask = nil
            if volumePopoverVisible {
                volumePopoverVisible = false
            }
            return
        }
        if volumeButtonHovered || volumeSliderHovered || volumeDragging {
            volumeHideTask?.cancel()
            volumeHideTask = nil
            if !volumePopoverVisible {
                volumePopoverVisible = true
            }
        } else {
            volumeHideTask?.cancel()
            volumeHideTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled, let self,
                      !self.volumeButtonHovered, !self.volumeSliderHovered, !self.volumeDragging else { return }
                self.volumePopoverVisible = false
            }
        }
    }

    func reveal() {
        if !visible { visible = true }
        rescheduleAutoHide()
    }

    func rescheduleAutoHide() {
        hide?.cancel()
        let delayMs = PlaybackLogic.OSDAutoHidePolicy.hideDelayMs(
            hoveringControls: hoveringControls,
            hoveringTopBar: hoveringTopBar,
            volumePopoverVisible: volumePopoverVisible
        )
        hide = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled, let self,
                  PlaybackLogic.OSDAutoHidePolicy.canAutoHide(
                      seeking: self.seeking,
                      volumeDragging: self.volumeDragging,
                      hasActivePopover: self.activePopover != nil
                  ) else { return }
            self.hoveringControls = false
            self.hoveringTopBar = false
            self.volumeButtonHovered = false
            self.volumeSliderHovered = false
            self.volumeHideTask?.cancel()
            self.volumeHideTask = nil
            self.volumePopoverVisible = false
            self.visible = false
        }
    }
}

@MainActor enum FilePicker {
    static func video() -> URL? { select(message: "选择本地视频文件") }
    static func subtitle() -> URL? { select(message: "选择字幕文件") }

    private static func select(message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.message = message
        panel.canChooseDirectories = false
        return panel.runModal() == .OK ? panel.url : nil
    }
}

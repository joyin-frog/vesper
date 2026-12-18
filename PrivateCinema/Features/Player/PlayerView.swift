import SwiftUI

enum ObsidianPlayer {
    static let background = Cinema.darkCanvas
    static let capsuleFill = Color.black.opacity(0.46)
    static let hudFill = Color.black.opacity(0.68)
    static let endCardFill = Color.black.opacity(0.76)
    static let pillFill = Color.black.opacity(0.32)
    static let textPrimary = Color.white.opacity(0.96)
    static let textSecondary = Color.white.opacity(0.62)
    static let progressPlayed = Color.white.opacity(0.95)
    static let progressBuffered = Color.white.opacity(0.28)
    static let progressTrack = Color.white.opacity(0.14)
    static let capsuleRadius: CGFloat = Cinema.radiusModal
    static let capsuleMaxWidth: CGFloat = 640
    static let popoverFill = Color.black.opacity(0.66)
}

#if os(macOS)
import AppKit
import UniformTypeIdentifiers

struct PlayerView: View {
    let player: PlaybackSession
    @ObservedObject var store: VesperStore
    var onOSDVisibilityChanged: ((Bool) -> Void)? = nil
    @StateObject var overlay = PlayerOverlay()
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var showOSD: Bool {
        player.title != nil && (overlay.visible || player.paused || player.ended || player.failure != nil || player.loading || overlay.activePopover != nil || overlay.volumePopoverVisible)
    }

    var isEpisodic: Bool {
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
                                if overlay.activePopover != nil || overlay.diagnostics {
                                    overlay.activePopover = nil
                                    overlay.diagnostics = false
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
                } else if player.ended, player.next != nil {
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

                // Dismiss active popover or diagnostics card on any click outside
                if overlay.activePopover != nil || overlay.diagnostics {
                    Color.clear
                        .contentShape(Rectangle())
                        .ignoresSafeArea()
                        .onTapGesture {
                            overlay.activePopover = nil
                            overlay.diagnostics = false
                            overlay.reveal()
                        }
                }

                // Live Diagnostics Card (auto-dismisses on outside click, other controls, or Esc/I)
                if overlay.diagnostics, player.title != nil {
                    VStack(alignment: .leading, spacing: 0) {
                        PlayerDiagnosticsCard(
                            player: player,
                            copied: overlay.copiedDiagnostics,
                            onCopy: copyDiagnostics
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
                                        if overlay.activePopover != nil || overlay.diagnostics {
                                            overlay.activePopover = nil
                                            overlay.diagnostics = false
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

                // Centered Online Subtitle Search Modal (full-width Obsidian dark glass)
                if overlay.subtitleSearchOpen {
                    Color.black.opacity(0.62)
                        .ignoresSafeArea()
                        .onTapGesture {
                            overlay.subtitleSearchOpen = false
                            overlay.reveal()
                        }

                    PlayerSubtitleSearchModal(player: player, store: store) {
                        overlay.subtitleSearchOpen = false
                        overlay.reveal()
                    }
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.96)))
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
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: overlay.subtitleSearchOpen)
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
            onOSDVisibilityChanged?(true)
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
        .onChange(of: showOSD, initial: true) { _, visible in
            onOSDVisibilityChanged?(visible)
            player.setSubtitleOSDShift(visible && !player.ended)
            if !visible {
                hideCursorIfAppropriate()
            }
        }
        .onChange(of: player.subtitleSizeCapability) { _, _ in
            player.setSubtitleOSDShift(showOSD && !player.ended)
        }
        .onChange(of: player.controlNotice) { _, notice in
            if let notice { overlay.showTransientHUD(icon: "checkmark.circle", text: notice.text, durationMs: 2200) }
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

    func syncFullScreenState() {
        let hostWindow = NSApp.windows.first(where: { !($0 is NSPanel) && $0.isVisible }) ?? NSApp.keyWindow
        overlay.isFullScreen = hostWindow?.styleMask.contains(.fullScreen) == true
    }

    func hideCursorIfAppropriate() {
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

}
#endif

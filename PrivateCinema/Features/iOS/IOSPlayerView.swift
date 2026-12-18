#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

struct IOSPlayerView: View {
    @ObservedObject var store: VesperStore
    let player: PlaybackSession

    @StateObject private var overlay = IOSPlayerOverlayState()
    @StateObject private var orientation = IOSOrientationController()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    init(store: VesperStore, player: PlaybackSession) {
        self.store = store
        self.player = player
    }

    private var showHUD: Bool {
        guard player.title != nil, !overlay.isScreenLocked else { return false }
        return overlay.controlsVisible || player.paused || player.ended || player.failure != nil || overlay.isTimelineScrubbing
    }

    private var isEpisodic: Bool {
        player.item?.type == "Episode" || !player.seasonEpisodes.isEmpty || player.previous != nil || player.next != nil
    }

    private var subtitleContentTypes: [UTType] {
        var types: [UTType] = [.plainText, .data]
        for ext in ["srt", "ass", "ssa", "vtt", "sub"] {
            if let ut = UTType(filenameExtension: ext) {
                types.append(ut)
            }
        }
        return types
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.ignoresSafeArea()

                VideoSurface(
                    surface: player.surface,
                    size: geometry.size,
                    fillsViewport: overlay.aspectMode == .fill
                )
                .frame(width: geometry.size.width, height: geometry.size.height)
                .background(Color.black)
                .ignoresSafeArea()
                .accessibilityHidden(true)

                // Transition curtain avoiding stale Metal frames while opening a new title
                if player.title != nil && !player.videoReady {
                    Color.black
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }

                // Touch gesture layer beneath controls
                IOSPlayerGestureLayer(player: player, overlay: overlay)
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .ignoresSafeArea()

                // Edge contrast scrims when HUD is visible
                if showHUD && !player.ended && player.failure == nil {
                    VStack(spacing: 0) {
                        LinearGradient(
                            colors: [.black.opacity(0.72), .black.opacity(0.24), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 124)
                        Spacer()
                        LinearGradient(
                            colors: [.clear, .black.opacity(0.32), .black.opacity(0.82)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 180)
                    }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }

                // Gesture visual feedback HUDs (speed boost, seek ripples, brightness/volume, horizontal scrub, toast)
                IOSPlayerGestureHUDLayer(player: player, overlay: overlay)

                // Buffering spinner
                if player.loading && player.failure == nil && !player.ended {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                        .padding(20)
                        .background(.ultraThinMaterial, in: Circle())
                        .background(ObsidianPlayer.hudFill, in: Circle())
                        .accessibilityLabel("正在缓冲")
                }

                // Error overlay or Next Episode countdown card
                if let failure = player.failure {
                    errorOverlay(failure)
                        .transition(reduceMotion ? .identity : .opacity)
                } else if player.ended, player.next != nil {
                    nextEpisodeEndCard
                        .transition(reduceMotion ? .identity : .opacity)
                }

                // Skip Intro / Skip Outro floating pill (visible even when HUD is hidden)
                if let segment = player.activeSkipSegment, !player.ended, player.failure == nil, !overlay.isScreenLocked {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            skipSegmentPill(segment)
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, showHUD ? 132 : 28)
                    }
                    .transition(reduceMotion ? .identity : .opacity)
                }

                // Real-time technical stats HUD overlay
                if overlay.showDiagnostics && !overlay.isScreenLocked && player.title != nil {
                    VStack(alignment: .leading, spacing: 0) {
                        IOSPlayerDiagnosticsCard(
                            player: player,
                            copied: overlay.copiedDiagnostics,
                            onCopy: copyDiagnostics,
                            onClose: { overlay.showDiagnostics = false }
                        )
                        .padding(.top, 64)
                        .padding(.horizontal, 16)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .transition(reduceMotion ? .identity : .opacity)
                }

                // Main auto-hiding HUD controls
                if showHUD && !player.ended && player.failure == nil {
                    VStack(spacing: 0) {
                        topBar
                        Spacer(minLength: 0)
                        if !player.loading {
                            centerTransportControls
                        }
                        Spacer(minLength: 0)
                        bottomControls
                    }
                    .padding(.horizontal, horizontalSizeClass == .regular ? 28 : 16)
                    .padding(.top, 8)
                    .padding(.bottom, 12)
                    .transition(reduceMotion ? .identity : .opacity)
                }

                // Screen-locked unlock pill
                if overlay.isScreenLocked && overlay.unlockButtonVisible {
                    VStack {
                        Spacer()
                        HStack {
                            Button {
                                overlay.unlockScreen()
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "lock.fill")
                                        .font(.system(size: 13, weight: .semibold))
                                    Text("点击解锁屏幕")
                                        .font(.system(size: 13, weight: .semibold))
                                }
                                .foregroundStyle(ObsidianPlayer.background)
                                .padding(.horizontal, 16)
                                .frame(height: 40)
                                .background(Color.white.opacity(0.95), in: Capsule())
                                .shadow(color: .black.opacity(0.55), radius: 14, y: 6)
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .accessibilityLabel("解锁屏幕")
                            Spacer()
                        }
                        .padding(.horizontal, 24)
                        .padding(.bottom, 32)
                    }
                    .transition(reduceMotion ? .identity : .opacity)
                }
            }
            .foregroundStyle(ObsidianPlayer.textPrimary)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: showHUD)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: player.videoReady)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: overlay.showDiagnostics)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: overlay.unlockButtonVisible)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: player.ended)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: player.activeSkipSegment != nil)
        }
        .iosFullscreenPlayerChrome(active: player.isPresented, hideStatusBar: true)
        .sheet(item: $overlay.activeSheet) { sheet in
            IOSPlayerSheetRouter(
                sheet: sheet,
                player: player,
                store: store,
                overlay: overlay,
                orientation: orientation
            )
        }
        .fileImporter(
            isPresented: $overlay.fileImporterPresented,
            allowedContentTypes: subtitleContentTypes,
            allowsMultipleSelection: false
        ) { result in
            handleSubtitleFileImport(result)
        }
        .onAppear {
            orientation.refreshOrientation()
            overlay.revealControls(autoHide: !player.paused)
            player.setSubtitleOSDShift(showHUD && !player.ended)
        }
        .onDisappear {
            overlay.cancelAllTimers(player: player)
            orientation.restoreDefaultOrientations()
            player.setSubtitleOSDShift(false)
        }
        .onChange(of: player.isPresented) { _, presented in
            if presented {
                orientation.refreshOrientation()
                overlay.revealControls(autoHide: !player.paused)
            } else {
                overlay.activeSheet = nil
                overlay.cancelAllTimers(player: player)
                orientation.restoreDefaultOrientations()
            }
        }
        .onChange(of: player.paused) { _, paused in
            if paused {
                if overlay.isSpeedBoosting || player.isSpeedBoosting {
                    overlay.isSpeedBoosting = false
                    player.endSpeedBoost()
                }
                overlay.cancelAutoHide()
            } else if overlay.controlsVisible {
                overlay.scheduleAutoHide()
            }
        }
        .onChange(of: showHUD, initial: true) { _, visible in
            player.setSubtitleOSDShift(visible && !player.ended)
        }
        .onChange(of: player.activeSheetResetToken) { _, _ in
            overlay.applyAspectMode(overlay.aspectMode, to: player, showFeedback: false)
        }
        .onChange(of: player.controlNotice) { _, notice in
            if let notice {
                overlay.showToast(icon: "checkmark.circle", text: notice.text, durationMs: 2000)
            }
        }
        .onChange(of: player.ended) { _, ended in
            player.setSubtitleOSDShift(showHUD && !ended)
            if ended {
                overlay.activeSheet = nil
                overlay.isScreenLocked = false
                overlay.cancelAllTimers(player: player)
                overlay.revealControls(autoHide: false)
            }
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 10) {
            hudCircleButton("chevron.down", label: "收起为迷你播放器") {
                orientation.restoreDefaultOrientations()
                player.minimize()
            }

            VStack(alignment: .leading, spacing: 2) {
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
                        .monospacedDigit()
                        .foregroundStyle(Color.white.opacity(0.72))
                        .lineLimit(1)
                        .shadow(color: .black.opacity(0.65), radius: 5, y: 1)
                }
            }

            Spacer(minLength: 8)

            hudCircleButton("lock.open", label: "锁定屏幕") {
                overlay.lockScreen()
            }

            hudCircleButton("rotate.right", label: orientation.isLandscape ? "切换竖屏" : "切换横屏") {
                orientation.toggleOrientation()
                overlay.scheduleAutoHide()
            }

            hudCircleButton("waveform.path.ecg", label: "技术统计", active: overlay.showDiagnostics) {
                overlay.showDiagnostics.toggle()
                if !overlay.showDiagnostics { overlay.scheduleAutoHide() }
            }

            hudCircleButton("ellipsis", label: "更多设置") {
                overlay.cancelAutoHide()
                overlay.activeSheet = .more
            }

            hudCircleButton("xmark", label: "退出播放") {
                orientation.restoreDefaultOrientations()
                player.close()
            }
        }
    }

    private var topBarSubtitle: String? {
        guard let item = player.item else { return player.method == nil ? "本地文件" : nil }
        var parts: [String] = []
        if item.type == "Episode" {
            if let code = DetailLogic.shortEpisodeCode(item), !code.isEmpty { parts.append(code) }
            if let series = item.seriesName, !series.isEmpty { parts.append(series) }
        } else {
            if let year = item.productionYear { parts.append(String(year)) }
            if let genres = item.genres, !genres.isEmpty {
                parts.append(genres.prefix(2).joined(separator: " / "))
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: - Center Transport Controls

    private var centerTransportControls: some View {
        let wideLayout = horizontalSizeClass == .regular || orientation.isLandscape
        return HStack(spacing: wideLayout ? 36 : 26) {
            if isEpisodic && wideLayout {
                Button {
                    player.playPrevious(store: store)
                    overlay.revealControls(autoHide: true)
                } label: {
                    Image(systemName: "backward.end.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(ObsidianPlayer.textPrimary)
                        .frame(width: 48, height: 48)
                        .background(.ultraThinMaterial, in: Circle())
                        .background(ObsidianPlayer.pillFill, in: Circle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityLabel("上一集")
                .disabled(player.previous == nil)
                .opacity(player.previous == nil ? 0.30 : 1)
            }

            Button {
                player.skip(-10)
                overlay.showToast(icon: "gobackward.10", text: "−10 秒", durationMs: 650)
                overlay.scheduleAutoHide()
            } label: {
                Image(systemName: "gobackward.10")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(ObsidianPlayer.textPrimary)
                    .frame(width: 54, height: 54)
                    .background(.ultraThinMaterial, in: Circle())
                    .background(ObsidianPlayer.pillFill, in: Circle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityLabel("后退 10 秒")

            Button {
                player.toggle()
                overlay.revealControls(autoHide: !player.paused)
            } label: {
                Image(systemName: player.paused ? "play.fill" : "pause.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(ObsidianPlayer.background)
                    .offset(x: player.paused ? 2 : 0)
                    .frame(width: 66, height: 66)
                    .background(Color.white.opacity(0.96), in: Circle())
                    .shadow(color: .black.opacity(0.45), radius: 14, y: 4)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityLabel(player.paused ? "播放" : "暂停")

            Button {
                player.skip(10)
                overlay.showToast(icon: "goforward.10", text: "+10 秒", durationMs: 650)
                overlay.scheduleAutoHide()
            } label: {
                Image(systemName: "goforward.10")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(ObsidianPlayer.textPrimary)
                    .frame(width: 54, height: 54)
                    .background(.ultraThinMaterial, in: Circle())
                    .background(ObsidianPlayer.pillFill, in: Circle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityLabel("快进 10 秒")

            if isEpisodic && wideLayout {
                Button {
                    player.playNext(store: store)
                    overlay.revealControls(autoHide: true)
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(ObsidianPlayer.textPrimary)
                        .frame(width: 48, height: 48)
                        .background(.ultraThinMaterial, in: Circle())
                        .background(ObsidianPlayer.pillFill, in: Circle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityLabel("下一集")
                .disabled(player.next == nil)
                .opacity(player.next == nil ? 0.30 : 1)
            }
        }
    }

    // MARK: - Bottom Timeline & Quick Pills

    private var bottomControls: some View {
        VStack(spacing: 12) {
            IOSTouchTimeline(player: player, overlay: overlay, reduceMotion: reduceMotion)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    let isCustomSpeed = player.playbackSpeed != "1"
                    quickPill(
                        symbol: "gauge.with.dots.needle.67percent",
                        title: player.playbackSpeed == "1" ? "倍速" : "\(player.playbackSpeed)×",
                        highlighted: isCustomSpeed
                    ) {
                        overlay.cancelAutoHide()
                        overlay.activeSheet = .speed
                    }

                    quickPill(symbol: "headphones", title: "音轨") {
                        overlay.cancelAutoHide()
                        overlay.activeSheet = .audio
                    }

                    let hasActiveSub = player.subtitles.contains(where: \.selected)
                    quickPill(
                        symbol: hasActiveSub ? "captions.bubble.fill" : "captions.bubble",
                        title: "字幕",
                        highlighted: hasActiveSub
                    ) {
                        overlay.cancelAutoHide()
                        overlay.activeSheet = .subtitles
                    }

                    quickPill(symbol: "sparkles.tv", title: player.method ?? "片源") {
                        overlay.cancelAutoHide()
                        overlay.activeSheet = .more
                    }

                    if isEpisodic {
                        quickPill(symbol: "list.bullet", title: "选集") {
                            overlay.cancelAutoHide()
                            overlay.activeSheet = .episodes
                        }
                    }

                    quickPill(
                        symbol: overlay.aspectMode.symbol,
                        title: overlay.aspectMode.shortTitle,
                        highlighted: overlay.aspectMode != .fit
                    ) {
                        overlay.toggleAspectFitFill(player: player)
                        overlay.scheduleAutoHide()
                    }
                }
                .hideHorizontalScrollBar()
            }
            .scrollIndicators(.hidden)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Cinema.radiusXL, style: .continuous))
        .background(ObsidianPlayer.capsuleFill, in: RoundedRectangle(cornerRadius: Cinema.radiusXL, style: .continuous))
        .overlay(specularBorder(radius: Cinema.radiusXL, opacity: 0.14))
        .shadow(color: .black.opacity(0.55), radius: 22, y: 8)
    }

    private func quickPill(symbol: String, title: String, highlighted: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: highlighted ? .semibold : .medium))
                    .monospacedDigit()
            }
            .foregroundStyle(highlighted ? ObsidianPlayer.background : Color.white.opacity(0.90))
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(highlighted ? Color.white.opacity(0.95) : Color.white.opacity(0.11), in: Capsule())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(title)
    }

    private func hudCircleButton(_ symbol: String, label: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(active ? ObsidianPlayer.background : Color.white.opacity(0.92))
                .frame(width: 36, height: 36)
                .background(.ultraThinMaterial, in: Circle())
                .background(active ? Color.white.opacity(0.96) : ObsidianPlayer.pillFill, in: Circle())
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: Cinema.hairlineWidth)
                        .allowsHitTesting(false)
                )
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(label)
    }

    // MARK: - Skip Segment Pill, Error Overlay & Next Episode End Card

    private func skipSegmentPill(_ segment: PlaybackLogic.SkipSegment) -> some View {
        HStack(spacing: 8) {
            Button {
                player.skipActiveSegment()
                overlay.revealControls(autoHide: true)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "forward.end.fill").font(.system(size: 12, weight: .semibold))
                    Text(segment.label).font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(ObsidianPlayer.background)
                .padding(.horizontal, 16)
                .frame(height: 38)
                .background(Color.white.opacity(0.96), in: Capsule())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityLabel(segment.label)

            Button {
                player.dismissActiveSegment()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.82))
                    .frame(width: 34, height: 34)
                    .background(.ultraThinMaterial, in: Circle())
                    .background(ObsidianPlayer.hudFill, in: Circle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityLabel("忽略跳过提示")
        }
        .shadow(color: .black.opacity(0.55), radius: 14, y: 6)
    }

    private func errorOverlay(_ failure: String) -> some View {
        ZStack {
            Color.black.opacity(0.76).ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "exclamationmark.circle")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(ObsidianPlayer.textPrimary)
                Text("无法播放")
                    .font(.system(size: 18, weight: .semibold))
                Text(failure)
                    .font(.system(size: 13))
                    .foregroundStyle(ObsidianPlayer.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)

                HStack(spacing: 12) {
                    Button {
                        orientation.restoreDefaultOrientations()
                        player.close()
                    } label: {
                        Text("关闭")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(ObsidianPlayer.textPrimary)
                            .padding(.horizontal, 20)
                            .frame(height: 40)
                            .background(Color.white.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .accessibilityLabel("关闭播放器")

                    Button {
                        player.replay()
                        overlay.revealControls(autoHide: true)
                    } label: {
                        Label("重试", systemImage: "arrow.clockwise")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(ObsidianPlayer.background)
                            .padding(.horizontal, 22)
                            .frame(height: 40)
                            .background(Color.white, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .accessibilityLabel("重试播放")
                }
                .padding(.top, 4)
            }
            .padding(26)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Cinema.radiusModal, style: .continuous))
            .background(ObsidianPlayer.endCardFill, in: RoundedRectangle(cornerRadius: Cinema.radiusModal, style: .continuous))
            .overlay(specularBorder(radius: Cinema.radiusModal, opacity: 0.14))
            .shadow(color: .black.opacity(0.75), radius: 28, y: 14)
            .padding(24)
        }
    }

    private var nextEpisodeEndCard: some View {
        ZStack {
            Color.black.opacity(0.78).ignoresSafeArea()
            if let next = player.next {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text("本集播放完毕")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(ObsidianPlayer.textSecondary)
                        Spacer()
                        if let remaining = player.nextEpisodeCountdown {
                            HStack(spacing: 6) {
                                Circle().fill(Color.white.opacity(0.92)).frame(width: 6, height: 6)
                                Text("\(remaining) 秒后自动播放")
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .monospacedDigit()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.white.opacity(0.12), in: Capsule())
                        }
                    }

                    HStack(spacing: 14) {
                        MediaArtwork(item: next, client: store.client, wide: true)
                            .frame(width: 128, height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
                            .overlay(specularBorder(radius: Cinema.radiusMD, opacity: 0.14))

                        VStack(alignment: .leading, spacing: 4) {
                            Text("下一集 · \(next.episodeLabel)")
                                .font(.system(size: 11, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(ObsidianPlayer.textSecondary)
                            Text(next.name)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(ObsidianPlayer.textPrimary)
                                .lineLimit(2)
                            if let series = next.seriesName, !series.isEmpty {
                                Text(series)
                                    .font(.system(size: 12))
                                    .foregroundStyle(ObsidianPlayer.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 10) {
                        Button {
                            player.replay()
                            overlay.revealControls(autoHide: true)
                        } label: {
                            Label("重播", systemImage: "arrow.counterclockwise")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(ObsidianPlayer.textPrimary)
                                .padding(.horizontal, 14)
                                .frame(height: 38)
                                .background(Color.white.opacity(0.10), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .accessibilityLabel("重播本集")

                        if player.nextEpisodeCountdown != nil {
                            Button {
                                player.cancelNextEpisodeCountdown()
                            } label: {
                                Text("取消自动")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.84))
                                    .padding(.horizontal, 14)
                                    .frame(height: 38)
                                    .background(Color.white.opacity(0.08), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .accessibilityLabel("取消自动播放下一集")
                        } else {
                            Button {
                                orientation.restoreDefaultOrientations()
                                player.close()
                            } label: {
                                Text("关闭")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.84))
                                    .padding(.horizontal, 14)
                                    .frame(height: 38)
                                    .background(Color.white.opacity(0.08), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .accessibilityLabel("关闭播放器")
                        }

                        Spacer(minLength: 0)

                        Button {
                            player.cancelNextEpisodeCountdown()
                            Task { _ = await player.open(next, store: store) }
                        } label: {
                            Label("立即播放", systemImage: "play.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(ObsidianPlayer.background)
                                .padding(.horizontal, 16)
                                .frame(height: 38)
                                .background(Color.white, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .accessibilityLabel("立即播放下一集")
                    }
                }
                .padding(22)
                .frame(maxWidth: 480)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Cinema.radiusModal, style: .continuous))
                .background(ObsidianPlayer.endCardFill, in: RoundedRectangle(cornerRadius: Cinema.radiusModal, style: .continuous))
                .overlay(specularBorder(radius: Cinema.radiusModal, opacity: 0.14))
                .shadow(color: .black.opacity(0.80), radius: 32, y: 16)
                .padding(20)
            }
        }
    }

    // MARK: - Helpers

    private func copyDiagnostics() {
        Task {
            let text = await player.diagnosticsReportText()
            PlatformClipboard.copyText(text)
            overlay.copiedDiagnostics = true
            try? await Task.sleep(for: .seconds(2))
            overlay.copiedDiagnostics = false
        }
    }

    private func handleSubtitleFileImport(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let picked = urls.first else { return }
        let accessed = picked.startAccessingSecurityScopedResource()
        defer { if accessed { picked.stopAccessingSecurityScopedResource() } }

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("VesperImportedSubtitles", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let ext = picked.pathExtension.isEmpty ? "srt" : picked.pathExtension
            let dest = tempDir.appendingPathComponent("\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: picked, to: dest)
            player.addSubtitle(dest)
            overlay.showToast(icon: "captions.bubble.fill", text: "正在加载本地字幕")
        } catch {
            overlay.showToast(icon: "exclamationmark.triangle", text: "无法读取所选字幕文件")
        }
    }
}

private extension PlaybackSession {
    var activeSheetResetToken: String {
        "\(title ?? "")-\(videoReady)"
    }
}
#endif

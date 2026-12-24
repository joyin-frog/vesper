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

    private var isWideLayout: Bool {
        horizontalSizeClass == .regular || orientation.isLandscape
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

                // Atmospheric edge contrast scrims (Apple TV / Infuse style, no heavy opaque box)
                if showHUD && !player.ended && player.failure == nil {
                    VStack(spacing: 0) {
                        LinearGradient(
                            colors: [.black.opacity(0.76), .black.opacity(0.28), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 136)
                        Spacer()
                        LinearGradient(
                            colors: [.clear, .black.opacity(0.42), .black.opacity(0.86)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 196)
                    }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }

                // Gesture feedback HUDs
                IOSPlayerGestureHUDLayer(player: player, overlay: overlay)

                // Buffering spinner
                if player.loading && player.failure == nil && !player.ended {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                        .padding(22)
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

                // Skip Intro / Skip Outro floating pill
                if let segment = player.activeSkipSegment, !player.ended, player.failure == nil, !overlay.isScreenLocked {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            skipSegmentPill(segment)
                        }
                        .padding(.horizontal, isWideLayout ? 32 : 20)
                        .padding(.bottom, showHUD ? 124 : 30)
                    }
                    .transition(reduceMotion ? .identity : .opacity)
                }

                // Real-time technical stats overlay
                if overlay.showDiagnostics && !overlay.isScreenLocked && player.title != nil {
                    VStack(alignment: .leading, spacing: 0) {
                        IOSPlayerDiagnosticsCard(
                            player: player,
                            copied: overlay.copiedDiagnostics,
                            onCopy: copyDiagnostics,
                            onClose: { overlay.showDiagnostics = false }
                        )
                        .padding(.top, 68)
                        .padding(.horizontal, isWideLayout ? 32 : 16)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .transition(reduceMotion ? .identity : .opacity)
                }

                // Main minimalist auto-hiding HUD controls
                if showHUD && !player.ended && player.failure == nil {
                    ZStack {
                        VStack(spacing: 0) {
                            topBar
                            Spacer(minLength: 0)
                            if !player.loading {
                                centerTransportControls
                            }
                            Spacer(minLength: 0)
                            bottomControls
                        }

                        // Ergonomic left-edge screen lock button (never clutters top bar)
                        HStack {
                            hudCircleButton("lock.open", label: "锁定屏幕") {
                                IOSHaptics.light()
                                overlay.lockScreen()
                            }
                            Spacer()
                        }
                    }
                    .padding(.horizontal, isWideLayout ? 32 : 16)
                    .padding(.top, 10)
                    .padding(.bottom, 12)
                    .transition(reduceMotion ? .identity : .opacity)
                }

                // Screen-locked unlock pill
                if overlay.isScreenLocked && overlay.unlockButtonVisible {
                    VStack {
                        Spacer()
                        HStack {
                            Button {
                                IOSHaptics.medium()
                                overlay.unlockScreen()
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "lock.fill")
                                        .font(.subheadline.weight(.semibold))
                                    Text("点击解锁屏幕")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .foregroundStyle(ObsidianPlayer.background)
                                .padding(.horizontal, 18)
                                .frame(height: 44)
                                .background(Color.white.opacity(0.96), in: Capsule())
                                .shadow(color: .black.opacity(0.55), radius: 14, y: 6)
                            }
                            .buttonStyle(IOSPressScaleStyle())
                            .accessibilityLabel("解锁屏幕")
                            Spacer()
                        }
                        .padding(.horizontal, 28)
                        .padding(.bottom, 34)
                    }
                    .transition(reduceMotion ? .identity : .opacity)
                }
            }
            .foregroundStyle(ObsidianPlayer.textPrimary)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: showHUD)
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

    // MARK: - Minimalist Top Bar (2 Trailing Actions Only)

    private var topBar: some View {
        HStack(spacing: 12) {
            hudCircleButton("chevron.down", label: "收起为迷你播放器") {
                IOSHaptics.light()
                orientation.restoreDefaultOrientations()
                player.minimize()
            }

            VStack(alignment: .leading, spacing: 2) {
                if let title = player.title {
                    Text(title)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(ObsidianPlayer.textPrimary)
                        .lineLimit(1)
                        .shadow(color: .black.opacity(0.65), radius: 6, y: 1)
                }
                if let subtitle = topBarSubtitle {
                    Text(subtitle)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.76))
                        .lineLimit(1)
                        .shadow(color: .black.opacity(0.65), radius: 5, y: 1)
                }
            }

            Spacer(minLength: 10)

            hudCircleButton("ellipsis", label: "画面、片源与更多设置", active: overlay.showDiagnostics) {
                IOSHaptics.light()
                overlay.cancelAutoHide()
                overlay.activeSheet = .more
            }

            hudCircleButton("xmark", label: "退出播放") {
                IOSHaptics.light()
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
        HStack(spacing: isWideLayout ? 40 : 28) {
            if isEpisodic && isWideLayout {
                Button {
                    IOSHaptics.light()
                    player.playPrevious(store: store)
                    overlay.revealControls(autoHide: true)
                } label: {
                    Image(systemName: "backward.end.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(ObsidianPlayer.textPrimary)
                        .frame(width: 50, height: 50)
                        .background(.ultraThinMaterial, in: Circle())
                        .background(ObsidianPlayer.pillFill, in: Circle())
                }
                .buttonStyle(IOSPressScaleStyle(scale: 0.92))
                .accessibilityLabel("上一集")
                .disabled(player.previous == nil)
                .opacity(player.previous == nil ? 0.30 : 1)
            }

            Button {
                IOSHaptics.light()
                player.skip(-10)
                overlay.showToast(icon: "gobackward.10", text: "−10 秒", durationMs: 650)
                overlay.scheduleAutoHide()
            } label: {
                Image(systemName: "gobackward.10")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(ObsidianPlayer.textPrimary)
                    .frame(width: 56, height: 56)
                    .background(.ultraThinMaterial, in: Circle())
                    .background(ObsidianPlayer.pillFill, in: Circle())
            }
            .buttonStyle(IOSPressScaleStyle(scale: 0.92))
            .accessibilityLabel("后退 10 秒")

            Button {
                IOSHaptics.medium()
                player.toggle()
                overlay.revealControls(autoHide: !player.paused)
            } label: {
                Image(systemName: player.paused ? "play.fill" : "pause.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(ObsidianPlayer.background)
                    .offset(x: player.paused ? 2 : 0)
                    .frame(width: 72, height: 72)
                    .background(Color.white.opacity(0.96), in: Circle())
                    .shadow(color: .black.opacity(0.45), radius: 16, y: 5)
            }
            .buttonStyle(IOSPressScaleStyle(scale: 0.92))
            .accessibilityLabel(player.paused ? "播放" : "暂停")

            Button {
                IOSHaptics.light()
                player.skip(10)
                overlay.showToast(icon: "goforward.10", text: "+10 秒", durationMs: 650)
                overlay.scheduleAutoHide()
            } label: {
                Image(systemName: "goforward.10")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(ObsidianPlayer.textPrimary)
                    .frame(width: 56, height: 56)
                    .background(.ultraThinMaterial, in: Circle())
                    .background(ObsidianPlayer.pillFill, in: Circle())
            }
            .buttonStyle(IOSPressScaleStyle(scale: 0.92))
            .accessibilityLabel("快进 10 秒")

            if isEpisodic && isWideLayout {
                Button {
                    IOSHaptics.light()
                    player.playNext(store: store)
                    overlay.revealControls(autoHide: true)
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(ObsidianPlayer.textPrimary)
                        .frame(width: 50, height: 50)
                        .background(.ultraThinMaterial, in: Circle())
                        .background(ObsidianPlayer.pillFill, in: Circle())
                }
                .buttonStyle(IOSPressScaleStyle(scale: 0.92))
                .accessibilityLabel("下一集")
                .disabled(player.next == nil)
                .opacity(player.next == nil ? 0.30 : 1)
            }
        }
    }

    // MARK: - Airy Borderless Bottom Controls (Apple TV / Infuse Style)

    private var bottomControls: some View {
        let hasActiveSub = player.subtitles.contains(where: \.selected)
        let isCustomSpeed = player.playbackSpeed != "1"

        return VStack(spacing: 8) {
            IOSTouchTimeline(player: player, overlay: overlay, reduceMotion: reduceMotion)

            HStack(spacing: isWideLayout ? 14 : 6) {
                // Leading primary track controls
                bottomActionButton(
                    symbol: hasActiveSub ? "captions.bubble.fill" : "captions.bubble",
                    title: isWideLayout ? "字幕" : nil,
                    highlighted: hasActiveSub || player.aiTranslationState.isRunning,
                    badgeDot: player.isBilingualActive || player.aiTranslationState.isRunning
                ) {
                    IOSHaptics.light()
                    overlay.cancelAutoHide()
                    overlay.activeSheet = .subtitles
                }
                .accessibilityLabel("字幕")

                bottomActionButton(
                    symbol: "headphones",
                    title: isWideLayout ? "音轨" : nil
                ) {
                    IOSHaptics.light()
                    overlay.cancelAutoHide()
                    overlay.activeSheet = .audio
                }
                .accessibilityLabel("音轨")

                bottomActionButton(
                    symbol: nil,
                    title: isCustomSpeed ? "\(player.playbackSpeed)×" : "1.0×",
                    highlighted: isCustomSpeed
                ) {
                    IOSHaptics.light()
                    overlay.cancelAutoHide()
                    overlay.activeSheet = .speed
                }
                .accessibilityLabel("播放倍速")

                Spacer(minLength: 4)

                // Trailing viewport & episode controls
                if isEpisodic {
                    bottomActionButton(
                        symbol: "list.bullet",
                        title: isWideLayout ? "选集" : nil
                    ) {
                        IOSHaptics.light()
                        overlay.cancelAutoHide()
                        overlay.activeSheet = .episodes
                    }
                    .accessibilityLabel("选集")
                }

                bottomActionButton(
                    symbol: overlay.aspectMode.symbol,
                    title: isWideLayout ? overlay.aspectMode.shortTitle : nil,
                    highlighted: overlay.aspectMode != .fit
                ) {
                    IOSHaptics.light()
                    overlay.toggleAspectFitFill(player: player)
                    overlay.scheduleAutoHide()
                }
                .accessibilityLabel("切换画面比例")

                bottomActionButton(
                    symbol: "rotate.right",
                    title: nil
                ) {
                    IOSHaptics.light()
                    orientation.toggleOrientation()
                    overlay.scheduleAutoHide()
                }
                .accessibilityLabel(orientation.isLandscape ? "切换竖屏" : "切换横屏")
            }
        }
    }

    private func bottomActionButton(
        symbol: String?,
        title: String?,
        highlighted: Bool = false,
        badgeDot: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 16, weight: .semibold))
                }
                if let title {
                    Text(title)
                        .font(.subheadline.weight(highlighted ? .semibold : .medium).monospacedDigit())
                }
                if badgeDot {
                    Circle()
                        .fill(highlighted ? ObsidianPlayer.background : Color.white)
                        .frame(width: 5, height: 5)
                }
            }
            .foregroundStyle(highlighted ? ObsidianPlayer.background : Color.white.opacity(0.94))
            .padding(.horizontal, title != nil ? 14 : 0)
            .frame(minWidth: 44, minHeight: 40)
            .background {
                if highlighted {
                    Capsule().fill(Color.white.opacity(0.95))
                } else {
                    Capsule()
                        .fill(.ultraThinMaterial)
                        .overlay(Capsule().fill(Color.white.opacity(0.10)))
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(IOSPressScaleStyle(scale: 0.94))
    }

    private func hudCircleButton(_ symbol: String, label: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(active ? ObsidianPlayer.background : Color.white.opacity(0.95))
                .frame(width: 44, height: 44)
                .background {
                    if active {
                        Circle().fill(Color.white.opacity(0.96))
                    } else {
                        Circle()
                            .fill(.ultraThinMaterial)
                            .overlay(Circle().fill(ObsidianPlayer.pillFill))
                    }
                }
                .overlay {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.16), lineWidth: Cinema.hairlineWidth)
                        .allowsHitTesting(false)
                }
                .contentShape(Circle())
        }
        .buttonStyle(IOSPressScaleStyle(scale: 0.92))
        .accessibilityLabel(label)
    }

    // MARK: - Skip Segment, Error Overlay & Next Episode End Card

    private func skipSegmentPill(_ segment: PlaybackLogic.SkipSegment) -> some View {
        HStack(spacing: 8) {
            Button {
                IOSHaptics.medium()
                player.skipActiveSegment()
                overlay.revealControls(autoHide: true)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "forward.end.fill").font(.footnote.weight(.semibold))
                    Text(segment.label).font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(ObsidianPlayer.background)
                .padding(.horizontal, 18)
                .frame(height: 44)
                .background(Color.white.opacity(0.96), in: Capsule())
            }
            .buttonStyle(IOSPressScaleStyle())
            .accessibilityLabel(segment.label)

            Button {
                IOSHaptics.light()
                player.dismissActiveSegment()
            } label: {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.white.opacity(0.86))
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
                    .background(ObsidianPlayer.hudFill, in: Circle())
            }
            .buttonStyle(IOSPressScaleStyle())
            .accessibilityLabel("忽略跳过提示")
        }
        .shadow(color: .black.opacity(0.55), radius: 14, y: 6)
    }

    private func errorOverlay(_ failure: String) -> some View {
        ZStack {
            Color.black.opacity(0.78).ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "exclamationmark.circle")
                    .font(.system(size: 38, weight: .light))
                    .foregroundStyle(ObsidianPlayer.textPrimary)
                Text("无法播放")
                    .font(.title3.weight(.semibold))
                Text(failure)
                    .font(.subheadline)
                    .foregroundStyle(ObsidianPlayer.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)

                HStack(spacing: 12) {
                    Button {
                        orientation.restoreDefaultOrientations()
                        player.close()
                    } label: {
                        Text("关闭")
                    }
                    .buttonStyle(IOSSecondaryCTAStyle(overArtwork: true))
                    .accessibilityLabel("关闭播放器")

                    Button {
                        player.replay()
                        overlay.revealControls(autoHide: true)
                    } label: {
                        Label("重试", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(IOSPrimaryCTAStyle(overArtwork: true))
                    .accessibilityLabel("重试播放")
                }
                .padding(.top, 4)
            }
            .padding(28)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Cinema.radiusModal, style: .continuous))
            .background(ObsidianPlayer.endCardFill, in: RoundedRectangle(cornerRadius: Cinema.radiusModal, style: .continuous))
            .overlay(specularBorder(radius: Cinema.radiusModal, opacity: 0.16))
            .shadow(color: .black.opacity(0.75), radius: 28, y: 14)
            .padding(24)
        }
    }

    private var nextEpisodeEndCard: some View {
        ZStack {
            Color.black.opacity(0.80).ignoresSafeArea()
            if let next = player.next {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Text("本集播放完毕")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(ObsidianPlayer.textSecondary)
                        Spacer()
                        if let remaining = player.nextEpisodeCountdown {
                            HStack(spacing: 6) {
                                Circle().fill(Color.white.opacity(0.92)).frame(width: 6, height: 6)
                                Text("\(remaining) 秒后自动播放")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.12), in: Capsule())
                        }
                    }

                    HStack(spacing: 14) {
                        MediaArtwork(item: next, client: store.client, wide: true)
                            .frame(width: 136, height: 76)
                            .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
                            .overlay(specularBorder(radius: Cinema.radiusMD, opacity: 0.14))

                        VStack(alignment: .leading, spacing: 5) {
                            Text("下一集 · \(next.episodeLabel)")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(ObsidianPlayer.textSecondary)
                            Text(next.name)
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(ObsidianPlayer.textPrimary)
                                .lineLimit(2)
                            if let series = next.seriesName, !series.isEmpty {
                                Text(series)
                                    .font(.footnote)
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
                        }
                        .buttonStyle(IOSSecondaryCTAStyle(overArtwork: true))
                        .accessibilityLabel("重播本集")

                        if player.nextEpisodeCountdown != nil {
                            Button("取消自动") {
                                player.cancelNextEpisodeCountdown()
                            }
                            .buttonStyle(IOSSecondaryCTAStyle(overArtwork: true))
                            .accessibilityLabel("取消自动播放下一集")
                        } else {
                            Button("关闭") {
                                orientation.restoreDefaultOrientations()
                                player.close()
                            }
                            .buttonStyle(IOSSecondaryCTAStyle(overArtwork: true))
                            .accessibilityLabel("关闭播放器")
                        }

                        Spacer(minLength: 0)

                        Button {
                            player.cancelNextEpisodeCountdown()
                            Task { _ = await player.open(next, store: store) }
                        } label: {
                            Label("立即播放", systemImage: "play.fill")
                        }
                        .buttonStyle(IOSPrimaryCTAStyle(overArtwork: true))
                        .accessibilityLabel("立即播放下一集")
                    }
                }
                .padding(24)
                .frame(maxWidth: 500)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Cinema.radiusModal, style: .continuous))
                .background(ObsidianPlayer.endCardFill, in: RoundedRectangle(cornerRadius: Cinema.radiusModal, style: .continuous))
                .overlay(specularBorder(radius: Cinema.radiusModal, opacity: 0.16))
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

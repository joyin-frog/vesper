import AppKit
import SwiftUI
import UniformTypeIdentifiers
extension PlayerView {
    func seekStepButton(direction: PlaybackLogic.SeekDirection) -> some View {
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
        let fillOpacity: Double = isPulsing ? 0.24 : (isPreparing ? 0.14 : 0.0)

        return Button {
            overlay.activePopover = nil
            overlay.diagnostics = false
            let delta = isForward ? PlaybackLogic.defaultSeekStep : -PlaybackLogic.defaultSeekStep
            player.skip(delta)
            overlay.triggerSeekFeedback(direction)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: (isPulsing || isPreparing) ? .semibold : .medium))
                .foregroundStyle((isPulsing || isPreparing) ? Color.white : Color.white.opacity(0.86))
                .rotationEffect(.degrees(kickAngle))
                .scaleEffect(iconScale)
                .frame(width: 32, height: 32)
                .background(Color.white.opacity(fillOpacity), in: Circle())
                .overlay {
                    if isPulsing || isPreparing {
                        Circle()
                            .strokeBorder(Color.white.opacity(isPulsing ? 0.38 : 0.22), lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                }
        }
        .buttonStyle(ObsidianCircleButtonStyle())
        .focusEffectDisabled()
        .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.58), value: pulsePhase)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isPreparing)
        .accessibilityLabel(label)
        .help(label)
    }

    func osdIconButton(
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

    var episodeEndCard: some View {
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

    func nextEpisodeOverline(_ next: JellyfinItem) -> String {
        if let season = next.parentIndexNumber, let episode = next.indexNumber {
            let code = String(format: "S%dE%02d", season, episode)
            if let series = next.seriesName, !series.isEmpty {
                return "下一集 · \(code) · \(series)"
            }
            return "下一集 · \(code)"
        }
        return "下一集 · \(next.episodeLabel)"
    }

    func transientHUDView(_ hud: PlayerOverlay.TransientHUD) -> some View {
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

    func toggleFullScreen() { NSApp.keyWindow?.toggleFullScreen(nil) }

    func installKeyMonitor() {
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

            if overlay.subtitleSearchOpen {
                if event.keyCode == 53 {
                    overlay.subtitleSearchOpen = false
                    overlay.reveal()
                    return true
                }
                return false
            }

            if event.keyCode == 53, overlay.activePopover != nil {
                overlay.activePopover = nil
                overlay.reveal()
                return true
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
            case "s":
                player.takeScreenshot()
                return true
            case "z":
                player.setSubtitleDelay(player.controls.subtitleDelay - 0.1)
                return true
            case "x":
                player.setSubtitleDelay(player.controls.subtitleDelay + 0.1)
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

    func handleDrop(_ providers: [NSItemProvider]) -> Bool {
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

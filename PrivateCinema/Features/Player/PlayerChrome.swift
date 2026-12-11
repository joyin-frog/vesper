import AppKit
import SwiftUI
import UniformTypeIdentifiers
extension PlayerView {
    var topBar: some View {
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

    var topBarSubtitle: String? {
        guard let item = player.item else { return nil }
        var parts: [String] = []
        if let year = item.productionYear { parts.append(String(year)) }
        if let genres = item.genres, !genres.isEmpty {
            parts.append(genres.prefix(2).joined(separator: " / "))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    func copyDiagnostics() {
        Task {
            let text = await player.diagnosticsReportText()
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            overlay.copiedDiagnostics = true
            try? await Task.sleep(for: .seconds(2))
            overlay.copiedDiagnostics = false
        }
    }

    // MARK: - Bottom Dual-Layer Dark Glass OSD Capsule

    var bottomCapsule: some View {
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
                            overlay.diagnostics = false
                            player.playPrevious(store: store)
                        }
                        .disabled(player.previous == nil)
                        .opacity(player.previous == nil ? 0.30 : 1)
                    }

                    seekStepButton(direction: .backward)
                    Button {
                        overlay.activePopover = nil
                        overlay.diagnostics = false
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
                            overlay.diagnostics = false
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


                    subtitleIconButton

                    volumeControlButton

                    osdIconButton(
                        overlay.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                        label: overlay.isFullScreen ? "退出全屏 (F)" : "进入全屏 (F)",
                        size: 30,
                        iconSize: 12
                    ) {
                        overlay.activePopover = nil
                        overlay.diagnostics = false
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

    var volumeSymbol: String {
        if player.muted || player.volumeLevel <= 0.1 { return "speaker.slash" }
        if player.volumeLevel < 50 { return "speaker.wave.1" }
        return "speaker.wave.2"
    }

    func skipSegmentPill(_ segment: PlaybackLogic.SkipSegment) -> some View {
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

    var speedPopoverButton: some View {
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

    var subtitleIconButton: some View {
        let active = overlay.activePopover == .subtitles
        let hasActiveSub = player.subtitles.contains(where: \.selected)
        return Button {
            overlay.togglePopover(.subtitles)
            overlay.reveal()
        } label: {
            Image(systemName: hasActiveSub ? "captions.bubble.fill" : "captions.bubble")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(active ? ObsidianPlayer.background : Color.white.opacity(0.86))
                .frame(width: 30, height: 30)
        }
        .buttonStyle(ObsidianCircleButtonStyle(active: active))
        .focusEffectDisabled()
        .accessibilityLabel("字幕")
        .help("字幕")
    }

    var volumeControlButton: some View {
        ZStack {
            osdIconButton(
                volumeSymbol,
                label: player.muted ? "取消静音 (M)" : "静音 (M)",
                active: player.muted,
                size: 30,
                iconSize: 12
            ) {
                overlay.activePopover = nil
                overlay.diagnostics = false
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
}

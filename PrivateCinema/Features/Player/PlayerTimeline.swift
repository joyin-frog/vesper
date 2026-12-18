import SwiftUI

enum PlayerTimeFormatter {
    static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let whole = Int(seconds)
        if whole >= 3600 { return String(format: "%d:%02d:%02d", whole / 3600, whole / 60 % 60, whole % 60) }
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }

    static func formatRemaining(_ seconds: Double) -> String {
        "−\(formatTime(seconds))"
    }
}

#if os(macOS)
import AppKit
import UniformTypeIdentifiers

struct PlayerTimeline: View {
    let player: PlaybackSession
    @ObservedObject var overlay: PlayerOverlay
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        let displayPosition = overlay.seeking ? overlay.position : player.position
        let safeDuration = max(player.duration, 0)
        let playedFraction = safeDuration > 0 ? min(max(displayPosition / safeDuration, 0), 1) : 0
        let remaining = max(safeDuration - displayPosition, 0)

        return HStack(alignment: .center, spacing: 12) {
            Text(time(displayPosition))
                .foregroundStyle(Color.white.opacity(0.68))
                .fixedSize()

            ObsidianProgressBar(
                playedFraction: playedFraction,
                bufferedFraction: player.bufferedProgress,
                duration: safeDuration,
                trickplay: player.trickplay,
                isSeeking: overlay.seeking,
                reduceMotion: reduceMotion,
                formatTime: time,
                onScrubChanged: { fraction in
                    guard safeDuration > 0 else { return }
                    overlay.activePopover = nil
                    overlay.diagnostics = false
                    overlay.seeking = true
                    let target = fraction * safeDuration
                    overlay.position = target
                    player.scrubPreview(target)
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
                    overlay.diagnostics = false
                    player.skip(delta)
                    overlay.reveal()
                }
            )

            Button {
                overlay.toggleTimeDisplayMode()
                overlay.reveal()
            } label: {
                if safeDuration > 0 {
                    Text(overlay.showRemainingTime ? Self.formatRemaining(remaining) : Self.formatTime(safeDuration))
                        .foregroundStyle(Color.white.opacity(0.52))
                } else {
                    Text("0:00")
                        .foregroundStyle(Color.white.opacity(0.42))
                }
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .fixedSize()
            .help(overlay.showRemainingTime ? "点击切换为总片长" : "点击切换为剩余时间")
        }
        .font(.system(size: 11, weight: .medium))
        .monospacedDigit()
    }

    func time(_ seconds: Double) -> String {
        Self.formatTime(seconds)
    }

    static func formatTime(_ seconds: Double) -> String {
        PlayerTimeFormatter.formatTime(seconds)
    }

    static func formatRemaining(_ seconds: Double) -> String {
        PlayerTimeFormatter.formatRemaining(seconds)
    }
}

struct PlayerDiagnosticsCard: View {
    let player: PlaybackSession
    let copied: Bool
    let onCopy: () -> Void

    var body: some View {
        let d = player.diagnostics
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text("\(d.playMethod) · \(d.verificationLevel)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(d.playMethod == "Transcode" ? Cinema.amber : ObsidianPlayer.textPrimary)
                Spacer(minLength: 12)
                Button(action: onCopy) {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(copied ? Cinema.online : Color.white.opacity(0.78))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help(copied ? "已复制诊断信息" : "复制诊断信息")
                .accessibilityLabel(copied ? "已复制诊断信息" : "复制诊断信息")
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

    func diagRow(_ label: String, _ value: String) -> some View {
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
#endif

func specularBorder(radius: CGFloat, opacity: Double) -> some View {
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

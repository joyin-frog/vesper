#if os(iOS)
import SwiftUI

struct IOSMiniPlayerBar: View {
    let player: PlaybackSession
    let onExpand: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            HStack(spacing: 12) {
                Button(action: onExpand) {
                    HStack(spacing: 10) {
                        Group {
                            if let item = player.item {
                                MediaArtwork(item: item, client: player.current?.client, wide: true)
                            } else {
                                Image(systemName: "film")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(ObsidianPlayer.textSecondary)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(Color.white.opacity(0.08))
                            }
                        }
                        .frame(width: 52, height: 34)
                        .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusXS, style: .continuous))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(player.title ?? "")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(ObsidianPlayer.textPrimary)
                                .lineLimit(1)
                            MiniPlayerSubtitle(player: player)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityLabel("展开播放器")

                HStack(spacing: 6) {
                    Button {
                        player.toggle()
                    } label: {
                        Image(systemName: player.paused ? "play.fill" : "pause.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(ObsidianPlayer.background)
                            .offset(x: player.paused ? 1 : 0)
                            .frame(width: 34, height: 34)
                            .background(Color.white.opacity(0.95), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .accessibilityLabel(player.paused ? "播放" : "暂停")

                    Button {
                        player.close()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(ObsidianPlayer.textSecondary)
                            .frame(width: 32, height: 32)
                            .background(Color.white.opacity(0.10), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .accessibilityLabel("关闭播放")
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 9)
            .padding(.bottom, 11)

            CardEdgeProgressBar(
                progress: player.progress,
                cornerRadius: Cinema.radiusLG,
                barHeight: 2,
                scrimHeight: 6
            )
        }
        .frame(maxWidth: 560)
        .frame(height: 58)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Cinema.radiusLG, style: .continuous))
        .background(ObsidianPlayer.hudFill, in: RoundedRectangle(cornerRadius: Cinema.radiusLG, style: .continuous))
        .overlay(specularBorder(radius: Cinema.radiusLG, opacity: 0.16))
        .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusLG, style: .continuous))
        .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
    }
}
#endif

#if os(iOS)
import SwiftUI

struct IOSMiniPlayerBar: View {
    let player: PlaybackSession
    let onExpand: () -> Void

    @State private var dragOffsetY: CGFloat = 0

    var body: some View {
        ZStack(alignment: .bottom) {
            HStack(spacing: 12) {
                Button {
                    IOSHaptics.light()
                    onExpand()
                } label: {
                    HStack(spacing: 12) {
                        Group {
                            if let item = player.item {
                                MediaArtwork(item: item, client: player.current?.client, wide: true)
                            } else {
                                Image(systemName: "film")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(ObsidianPlayer.textSecondary)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(Color.white.opacity(0.08))
                            }
                        }
                        .frame(width: 58, height: 38)
                        .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: Cinema.hairlineWidth)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(player.title ?? "")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(ObsidianPlayer.textPrimary)
                                .lineLimit(1)
                            MiniPlayerSubtitle(player: player)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("展开播放器")

                HStack(spacing: 4) {
                    Button {
                        IOSHaptics.light()
                        player.toggle()
                    } label: {
                        Image(systemName: player.paused ? "play.fill" : "pause.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(ObsidianPlayer.background)
                            .offset(x: player.paused ? 1 : 0)
                            .frame(width: 36, height: 36)
                            .background(Color.white.opacity(0.96), in: Circle())
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(player.paused ? "播放" : "暂停")

                    Button {
                        IOSHaptics.light()
                        player.close()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(ObsidianPlayer.textSecondary)
                            .frame(width: 32, height: 32)
                            .background(Color.white.opacity(0.10), in: Circle())
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭播放")
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .padding(.vertical, 8)

            CardEdgeProgressBar(
                progress: player.progress,
                cornerRadius: Cinema.radiusXL,
                barHeight: 2.5,
                scrimHeight: 6
            )
        }
        .frame(maxWidth: 580)
        .frame(height: 62)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Cinema.radiusXL, style: .continuous))
        .background(ObsidianPlayer.hudFill, in: RoundedRectangle(cornerRadius: Cinema.radiusXL, style: .continuous))
        .overlay(specularBorder(radius: Cinema.radiusXL, opacity: 0.16))
        .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusXL, style: .continuous))
        .shadow(color: .black.opacity(0.42), radius: 20, y: 8)
        .offset(y: dragOffsetY)
        .gesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    let dy = value.translation.height
                    dragOffsetY = dy < 0 ? max(dy * 0.45, -24) : min(dy * 0.65, 44)
                }
                .onEnded { value in
                    let dy = value.translation.height
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        dragOffsetY = 0
                    }
                    if dy < -28 {
                        IOSHaptics.light()
                        onExpand()
                    } else if dy > 44 {
                        IOSHaptics.medium()
                        player.close()
                    }
                }
        )
    }
}
#endif

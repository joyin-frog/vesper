#if os(macOS)
import AppKit
import SwiftUI
struct PosterCard: View {
    let item: JellyfinItem
    let client: JellyfinClient?
    var cacheServerAddress: URL? = nil
    var wide = false
    var selecting = false
    var selected = false
    let show: () -> Void
    let play: () -> Void
    let mark: (Bool?, Bool?) -> Void
    var hideFromContinueWatching: (() -> Void)? = nil
    var onCommandSelect: (() -> Void)? = nil
    var onStartSelect: (() -> Void)? = nil

    @StateObject var hover = HoverState()
    @FocusState var focused: Bool
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.colorScheme) var colorScheme

    var isWatched: Bool { item.userData?.played == true }

    var body: some View {
        Button {
            if let onCommandSelect, NSEvent.modifierFlags.contains(.command) {
                onCommandSelect()
            } else {
                show()
            }
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                MediaArtwork(item: item, client: client, cacheServerAddress: cacheServerAddress, wide: wide)
                    .aspectRatio(wide ? 16.0 / 9 : 2.0 / 3, contentMode: .fit)
                    .saturation(isWatched ? 0.84 : 1.0)
                    .background(Cinema.surface)
                    .clipShape(RoundedRectangle(cornerRadius: Cinema.cardRadius))
                    .overlay {
                        RoundedRectangle(cornerRadius: Cinema.cardRadius)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Cinema.cardBorder(hover.active ? 0.18 : 0.08),
                                        .clear,
                                        .clear
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                            .allowsHitTesting(false)
                    }
                    .overlay {
                        if selecting {
                            ZStack(alignment: .topTrailing) {
                                if selected {
                                    RoundedRectangle(cornerRadius: Cinema.cardRadius)
                                        .fill(Color.white.opacity(0.12))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: Cinema.cardRadius)
                                                .strokeBorder(Color.white, lineWidth: 2)
                                        }
                                }

                                ZStack {
                                    Circle()
                                        .fill(selected ? Color.white : Color.black.opacity(0.50))
                                        .overlay {
                                            if !selected {
                                                Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 1.25)
                                            }
                                        }
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(Cinema.darkCanvas)
                                    }
                                }
                                .frame(width: 20, height: 20)
                                .padding(9)
                            }
                            .allowsHitTesting(false)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if !selecting && !hover.active {
                            if isWatched {
                                ZStack {
                                    Circle()
                                        .fill(Color.black.opacity(0.56))
                                        .overlay {
                                            Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75)
                                        }
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(Color.white.opacity(0.92))
                                }
                                .frame(width: 20, height: 20)
                                .padding(9)
                                .allowsHitTesting(false)
                                .accessibilityLabel("已观看")
                            } else if item.isSeries, let unplayed = item.userData?.unplayedItemCount, unplayed > 0 {
                                Text("\(unplayed)")
                                    .font(.system(size: 10, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(Color.white.opacity(0.92))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color.black.opacity(0.60), in: Capsule())
                                    .overlay {
                                        Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                                    }
                                    .padding(9)
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                    .overlay {
                        if !selecting && hover.active {
                            RoundedRectangle(cornerRadius: Cinema.cardRadius)
                                .fill(Color.white.opacity(0.05))
                                .allowsHitTesting(false)
                        }
                    }
                    .overlay {
                        if focused {
                            RoundedRectangle(cornerRadius: Cinema.cardRadius + 3)
                                .strokeBorder(Cinema.focusRing, lineWidth: 2)
                                .padding(-4)
                                .allowsHitTesting(false)
                        }
                    }
                    .overlay {
                        if item.progress > 0 && item.userData?.played != true {
                            CardEdgeProgressBar(progress: item.progress)
                        }
                    }
                    .shadow(
                        color: .black.opacity(Cinema.cardShadow(isLight: colorScheme == .light, hovered: hover.active).opacity),
                        radius: Cinema.cardShadow(isLight: colorScheme == .light, hovered: hover.active).radius,
                        y: Cinema.cardShadow(isLight: colorScheme == .light, hovered: hover.active).y
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Cinema.text.opacity(0.92))
                        .lineLimit(1)
                    Text(subtitleText ?? " ")
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(Cinema.muted)
                        .lineLimit(1)
                        .opacity(subtitleText == nil ? 0 : 1)
                }
                .padding(.horizontal, 2)
            }
            .scaleEffect(reduceMotion || !hover.active ? 1.0 : 1.015)
            .offset(y: reduceMotion || !hover.active ? 0 : -4)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: hover.active)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .focused($focused)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contentShape(Rectangle())
        .onHover { hover.active = $0 }
        .contextMenu { cardMenuItems }
    }

    var subtitleText: String? {
        if item.type == "BoxSet" { return "合集" }
        if item.type == "Episode" { return item.episodeLabel }
        return item.productionYear.map(String.init)
    }

    @ViewBuilder
    var cardMenuItems: some View {
        if item.type == "BoxSet" {
            Button("打开合集", action: show)
        } else {
            Button("立即播放", action: play)
            Button("查看详情", action: show)
            Divider()
            Button(isWatched ? "标为未看" : "标为已看") { mark(nil, !isWatched) }
            Button(item.userData?.isFavorite == true ? "取消收藏" : "加入收藏") {
                mark(item.userData?.isFavorite != true, nil)
            }
            if let onStartSelect {
                Divider()
                Button("批量选择…", action: onStartSelect)
            }
        }
    }
}
#endif


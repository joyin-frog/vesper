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
        VStack(alignment: .leading, spacing: 7) {
            Button {
                if let onCommandSelect, NSEvent.modifierFlags.contains(.command) {
                    onCommandSelect()
                } else {
                    show()
                }
            } label: {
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
                                        Cinema.cardBorder(hover.active ? 0.16 : 0.08),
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
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .focused($focused)
            .accessibilityLabel(item.title)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .overlay {
                // Multi-select state overlay (distinct from keyboard focus ring)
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
                // Restrained achromatic badges (zero colored stickers)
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
                // Pure cinema hover overlay: centered luminous white play + stable top-right ••• menu
                if !selecting {
                    ZStack {
                        if hover.active {
                            RoundedRectangle(cornerRadius: Cinema.cardRadius)
                                .fill(
                                    LinearGradient(
                                        colors: [.clear, Color.black.opacity(0.18), Color.black.opacity(0.72)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .allowsHitTesting(false)

                            if item.type != "BoxSet" {
                                Button(action: play) {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(Cinema.darkCanvas)
                                        .offset(x: 1)
                                        .frame(width: 40, height: 40)
                                        .background(Color.white.opacity(0.95), in: Circle())
                                        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
                                }
                                .buttonStyle(.plain)
                                .focusEffectDisabled()
                                .help("播放 \(item.title)")
                                .accessibilityLabel("播放 \(item.title)")
                            }
                        }

                        Menu {
                            cardMenuItems
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.92))
                                .frame(width: 28, height: 28)
                                .background(Color.black.opacity(0.58), in: Circle())
                                .overlay {
                                    Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                                }
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .padding(8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .opacity(hover.active ? 1 : 0)
                        .allowsHitTesting(hover.active)
                        .help("更多操作")
                        .accessibilityLabel("更多操作")
                    }
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hover.active)
                }
            }
            .overlay {
                // Keyboard focus ring: 2pt #D6E4FF outer ring with 3pt offset (distinct from multi-select)
                if focused {
                    RoundedRectangle(cornerRadius: Cinema.cardRadius + 3)
                        .strokeBorder(Cinema.focusRing, lineWidth: 2)
                        .padding(-4)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottom) {
                // Progress bar for partially watched items (both wide and 2:3 cards)
                if item.progress > 0 && item.userData?.played != true {
                    GeometryReader { geometry in
                        Capsule()
                            .fill(Color.white.opacity(0.28))
                            .overlay(alignment: .leading) {
                                Capsule()
                                    .fill(Color.white.opacity(0.95))
                                    .frame(width: geometry.size.width * item.progress)
                            }
                    }
                    .frame(height: 2.5)
                    .padding(9)
                    .allowsHitTesting(false)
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
                Text(subtitleText)
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(Cinema.muted)
                    .lineLimit(1)
            }
            .padding(.horizontal, 2)
        }
        .scaleEffect(reduceMotion || !hover.active ? 1.0 : 1.015)
        .offset(y: reduceMotion || !hover.active ? 0 : -4)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: hover.active)
        .onHover { hover.active = $0 }
        .contextMenu { cardMenuItems }
    }

    var subtitleText: String {
        if item.type == "BoxSet" { return "合集" }
        if item.type == "Episode" { return item.episodeLabel }
        let kind = item.isSeries ? "剧集" : "电影"
        if let year = item.productionYear { return "\(year) · \(kind)" }
        return kind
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


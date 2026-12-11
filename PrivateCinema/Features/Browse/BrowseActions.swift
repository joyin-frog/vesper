import AppKit
import SwiftUI
extension BrowseView {
    func show(_ item: JellyfinItem) {
        if item.type == "BoxSet" {
            navigation.go(.collection(item.id, item.name))
        } else if item.type == "Person" {
            let person = JellyfinItem.Person(
                id: item.id,
                name: item.name,
                role: nil,
                type: nil,
                primaryImageTag: item.imageTags?["Primary"]
            )
            navigation.go(.person(person))
        } else {
            navigation.go(.detail(item))
        }
    }

    func play(_ item: JellyfinItem, source: String? = nil, restart: Bool = false) {
        Task {
            _ = await player.open(item, store: store, sourceID: source, restart: restart)
        }
    }

    func openLocal() {
        if let url = FilePicker.video() {
            player.openLocal(url)
        }
    }
}

struct MiniPlayer: View {
    let player: PlaybackSession
    let client: JellyfinClient?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { player.present() } label: {
                    HStack(spacing: 10) {
                        Group {
                            if let item = player.item {
                                MediaArtwork(item: item, client: client, wide: true)
                            } else {
                                Image(systemName: "film")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Cinema.secondary)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(Cinema.raised)
                            }
                        }
                        .frame(width: 40, height: 32)
                        .clipShape(RoundedRectangle(cornerRadius: 9))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(player.title ?? "")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Cinema.text)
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
                .help("展开播放器")

                HStack(spacing: 4) {
                    miniControl("gobackward.15", label: "后退 15 秒") { player.skip(-15) }

                    Button { player.toggle() } label: {
                        Image(systemName: player.paused ? "play.fill" : "pause.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Cinema.text)
                            .frame(width: 32, height: 32)
                            .background(Color.white.opacity(0.16), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .accessibilityLabel(player.paused ? "播放" : "暂停")
                    .help(player.paused ? "播放" : "暂停")

                    miniControl("goforward.15", label: "快进 15 秒") { player.skip(15) }
                }

                HStack(spacing: 2) {
                    miniControl("arrow.up.left.and.arrow.down.right", label: "展开播放器") {
                        player.present()
                    }

                    Button {
                        player.close()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.55))
                            .frame(width: 28, height: 28)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .accessibilityLabel("关闭播放")
                    .help("关闭播放")
                }
            }
            .padding(.horizontal, 10)
            .frame(maxHeight: .infinity)

            MiniPlayerProgress(player: player)
            .frame(height: 2)
            .padding(.horizontal, 20)
            .padding(.bottom, 1)
        }
        .frame(maxWidth: 520)
        .frame(height: 54)
        .background(.ultraThinMaterial, in: Capsule())
        .background(Cinema.capsule, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.13), .white.opacity(0.03)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: Cinema.hairlineWidth
                )
                .allowsHitTesting(false)
        }
        .clipShape(Capsule())
        .shadow(color: .black.opacity(0.55), radius: 16, y: 6)
    }

    func miniControl(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.78))
                .frame(width: 30, height: 30)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(label)
        .help(label)
    }
}

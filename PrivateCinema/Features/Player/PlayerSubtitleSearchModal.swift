#if os(macOS)
import SwiftUI

struct PlayerSubtitleSearchModal: View {
    let player: PlaybackSession
    @ObservedObject var store: VesperStore
    let onDismiss: () -> Void
    @StateObject private var state = ModalState()

    @MainActor final class ModalState: ObservableObject {
        let search = OnlineSubtitleSearch()
        @Published var scope: SubtitleCacheScope?
        @Published var movieHash: String?
        @Published var cachedItems: [SubtitleCache.Cached] = []
        @Published var activeFile: String?
    }

    private func cachedMatch(for subtitle: OpenSubtitle) -> SubtitleCache.Cached? {
        state.cachedItems.first { cached in
            if let remoteID = cached.remoteID {
                return remoteID == subtitle.id
            }
            return cached.title == subtitle.title
        }
    }

    var body: some View {
        @Bindable var search = state.search
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("在线搜索字幕")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Cinema.text)
                    if let title = player.title {
                        Text(title)
                            .font(.system(size: 12))
                            .foregroundStyle(Cinema.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Button {
                    state.search.cancel()
                    onDismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.76))
                        .frame(width: 28, height: 28)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityLabel("关闭字幕搜索")
            }

            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.45))
                    TextField("留空自动匹配影片，或输入英文原名关键词", text: $search.keyword)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(Cinema.text)
                        .onSubmit { triggerSearch() }
                        .accessibilityLabel("在线字幕搜索关键词")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Cinema.tonalFill, in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.09), lineWidth: Cinema.hairlineWidth)
                        .allowsHitTesting(false)
                }

                if search.busy {
                    Button {
                        state.search.cancel()
                    } label: {
                        Text("取消")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Cinema.text)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.white.opacity(0.10), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                } else {
                    Button {
                        triggerSearch()
                    } label: {
                        Text("搜索")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Cinema.background)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(Color.white, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                }
            }

            HStack(spacing: 6) {
                ForEach([
                    ("中 / 英", "zh-cn,zh-tw,en"),
                    ("简体中文", "zh-cn"),
                    ("繁體中文", "zh-tw"),
                    ("English", "en"),
                    ("日本語", "ja")
                ], id: \.1) { label, code in
                    let active = search.languages == code
                    Button {
                        search.languages = code
                        triggerSearch()
                    } label: {
                        Text(label)
                            .font(.system(size: 11, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? Cinema.background : Color.white.opacity(0.72))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(active ? Color.white : Color.white.opacity(0.07), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                }
                Spacer(minLength: 0)
                if search.busy {
                    ProgressView().controlSize(.small)
                }
            }

            if let message = search.message {
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(search.downloadedTitle != nil ? Cinema.online : Cinema.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider().overlay(Color.white.opacity(0.08))

            if !state.cachedItems.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("已保存（\(state.cachedItems.count)）")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Cinema.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(state.cachedItems) { cached in
                                let isActive = state.activeFile == cached.file
                                HStack(spacing: 6) {
                                    Button {
                                        guard let scope = state.scope else { return }
                                        state.activeFile = cached.file
                                        player.mountCachedSubtitle(cached)
                                        Task { await player.subtitleCache.setActive(scope: scope, file: cached.file) }
                                        player.showControlNotice("已切换字幕")
                                    } label: {
                                        HStack(spacing: 5) {
                                            if isActive {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 9, weight: .bold))
                                            }
                                            Text(cached.title)
                                                .font(.system(size: 11, weight: isActive ? .semibold : .medium))
                                                .lineLimit(1)
                                        }
                                        .foregroundStyle(isActive ? Cinema.background : Cinema.text)
                                    }
                                    .buttonStyle(.plain)
                                    .focusEffectDisabled()

                                    Button {
                                        guard let scope = state.scope else { return }
                                        Task {
                                            await player.removeCachedSubtitle(cached, scope: scope)
                                            state.cachedItems = await player.subtitleCache.all(scope: scope)
                                            state.activeFile = await player.subtitleCache.selected(scope: scope)?.file
                                            await store.refreshCacheMetadata()
                                        }
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(isActive ? Cinema.background.opacity(0.72) : Cinema.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .focusEffectDisabled()
                                    .accessibilityLabel("移除 \(cached.title)")
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(isActive ? Color.white : Color.white.opacity(0.09), in: Capsule())
                            }
                        }
                        .hideHorizontalScrollBar()
                    }
                    .scrollIndicators(.hidden)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            if search.results.isEmpty {
                Spacer(minLength: 0)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(search.results) { subtitle in
                            subtitleRow(subtitle, search: search)
                        }
                    }
                    .padding(.vertical, 2)
                    .overlayVerticalScrollBar()
                }
            }
        }
        .padding(20)
        .frame(width: 540, height: 460)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Cinema.radiusOverlay, style: .continuous))
        .background(Cinema.popover, in: RoundedRectangle(cornerRadius: Cinema.radiusOverlay, style: .continuous))
        .overlay(specularBorder(radius: Cinema.radiusOverlay, opacity: 0.14))
        .shadow(color: .black.opacity(0.75), radius: 32, y: 14)
        .task {
            guard let request = player.current else { return }
            if let (scope, hash) = await player.subtitleIdentity(for: request) {
                state.scope = scope
                state.movieHash = hash
                state.cachedItems = await player.subtitleCache.all(scope: scope)
                state.activeFile = await player.subtitleCache.selected(scope: scope)?.file
            }
            state.search.search(request: request, movieHash: state.movieHash)
        }
        .onDisappear {
            state.search.cancel()
        }
    }

    private func subtitleRow(_ subtitle: OpenSubtitle, search: OnlineSubtitleSearch) -> some View {
        let isDownloading = search.downloadingID == subtitle.id
        let cached = cachedMatch(for: subtitle)
        let downloaded = cached != nil

        return HStack(spacing: 8) {
            Button {
                guard let scope = state.scope else { return }
                if let cached {
                    state.activeFile = cached.file
                    player.mountCachedSubtitle(cached)
                    Task { await player.subtitleCache.setActive(scope: scope, file: cached.file) }
                    player.showControlNotice("已切换字幕")
                } else {
                    state.search.download(subtitle, scope: scope, cache: player.subtitleCache) { saved in
                        Task {
                            state.cachedItems = await player.subtitleCache.all(scope: scope)
                            state.activeFile = saved.file
                            await store.refreshCacheMetadata()
                        }
                        player.mountCachedSubtitle(saved)
                        player.showControlNotice("已下载并加载字幕")
                    }
                }
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(subtitle.title)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Cinema.text)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        HStack(spacing: 6) {
                            Text(subtitle.provider == .assrt ? "伪射手" : "OS")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.86))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.white.opacity(subtitle.provider == .assrt ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: Cinema.radiusXS))
                            Text(subtitle.language.uppercased())
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color.white.opacity(0.75))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: Cinema.radiusXS))
                            if subtitle.filename != subtitle.title {
                                Text(subtitle.filename)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Cinema.muted)
                                    .lineLimit(1)
                            }
                        }
                    }
                    Spacer(minLength: 8)
                    if isDownloading {
                        ProgressView().controlSize(.small)
                    } else if downloaded {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.85))
                    } else {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.72))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .disabled(search.busy || state.scope == nil)
            .accessibilityLabel(downloaded ? "切换使用已下载字幕 \(subtitle.title)" : "下载并加载字幕 \(subtitle.title) \(subtitle.language)")

            if let cached, let scope = state.scope {
                Button {
                    Task {
                        await player.removeCachedSubtitle(cached, scope: scope)
                        state.cachedItems = await player.subtitleCache.all(scope: scope)
                        await store.refreshCacheMetadata()
                    }
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.76))
                        .frame(width: 26, height: 26)
                        .background(Color.white.opacity(0.09), in: Circle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .disabled(search.busy)
                .help("移除此条已下载字幕")
                .accessibilityLabel("移除已下载字幕 \(subtitle.title)")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            downloaded ? Color.white.opacity(0.10) : Cinema.tonalFill,
            in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous)
        )
    }

    private func triggerSearch() {
        guard let request = player.current else { return }
        state.search.search(request: request, movieHash: state.movieHash)
    }
}
#endif

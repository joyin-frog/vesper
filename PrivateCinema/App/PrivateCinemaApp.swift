import SwiftUI

extension Notification.Name {
    static let vesperOpenSettings = Notification.Name("vesper.openSettings")
    static let vesperRefreshLibrary = Notification.Name("vesper.refreshLibrary")
    static let vesperToggleSidebar = Notification.Name("vesper.toggleSidebar")
    static let vesperOpenSearch = Notification.Name("vesper.openSearch")
    static let vesperNavigateBack = Notification.Name("vesper.navigateBack")
    static let vesperNavigateForward = Notification.Name("vesper.navigateForward")
}

@main
struct PrivateCinemaApp: App {
    @StateObject private var store = VesperStore()
    @State private var player = PlaybackSession()
    #if os(iOS)
    @StateObject private var securityScope = SecurityScopedURLTracker()
    #endif

    var body: some Scene {
        #if os(macOS)
        Window("Vesper", id: "main") {
            BrowseView(store: store, player: player)
                .frame(minWidth: 960, minHeight: 620)
                .preferredColorScheme(store.appearanceMode.colorScheme)
                .onOpenURL { url in
                    if url.isFileURL {
                        player.openLocal(url)
                    }
                }
                .task {
                    try? await Task.sleep(for: .milliseconds(250))
                    player.prewarmEngineIfNeeded()
                }
        }
        .defaultSize(width: 1240, height: 820)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("设置…") {
                    NotificationCenter.default.post(name: .vesperOpenSettings, object: nil)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(after: .newItem) {
                Button("打开本地文件…") {
                    if let url = FilePicker.video() {
                        player.openLocal(url)
                    }
                }
                .keyboardShortcut("o", modifiers: .command)
            }
            CommandGroup(after: .toolbar) {
                Button("显示或隐藏侧栏") {
                    NotificationCenter.default.post(name: .vesperToggleSidebar, object: nil)
                }
                .keyboardShortcut("s", modifiers: [.control, .command])
                .disabled(player.isPresented)

                Button("搜索媒体库…") {
                    NotificationCenter.default.post(name: .vesperOpenSearch, object: nil)
                }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(player.isPresented)

                Divider()

                Button("后退") {
                    NotificationCenter.default.post(name: .vesperNavigateBack, object: nil)
                }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(player.isPresented)

                Button("前进") {
                    NotificationCenter.default.post(name: .vesperNavigateForward, object: nil)
                }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(player.isPresented)

                Divider()

                Button("刷新媒体库") {
                    NotificationCenter.default.post(name: .vesperRefreshLibrary, object: nil)
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(player.isPresented || (!store.connected && !store.showingOfflineCache))
            }
            CommandMenu("播放") {
                Button(player.paused ? "播放" : "暂停") {
                    player.toggle()
                }
                .disabled(player.title == nil)

                Button("快退 15 秒") {
                    player.skip(-15)
                }
                .disabled(player.title == nil)

                Button("快进 15 秒") {
                    player.skip(15)
                }
                .disabled(player.title == nil)

                Divider()

                Button(player.muted ? "取消静音" : "静音") {
                    player.toggleMute()
                }
                .disabled(player.title == nil)

                Toggle("智能双语字幕", isOn: Binding(
                    get: { player.autoBilingualSubtitles },
                    set: { player.autoBilingualSubtitles = $0 }
                ))

                Button("导入本地字幕…") {
                    if let url = FilePicker.subtitle() {
                        player.addSubtitle(url)
                    }
                }
                .disabled(player.title == nil)

                Divider()

                Button("收起为迷你播控") {
                    player.minimize()
                }
                .disabled(!player.isPresented)

                Button("退出播放") {
                    player.close()
                }
                .disabled(player.title == nil)
            }
        }
        #elseif os(iOS)
        WindowGroup {
            IOSRootView(store: store, player: player)
                .environment(\.locale, Locale(identifier: "zh-Hans"))
                .preferredColorScheme(store.appearanceMode.colorScheme)
                .onOpenURL { url in
                    if url.isFileURL {
                        securityScope.beginAccessing(url)
                        player.openLocal(url)
                    }
                }
                .onChange(of: player.title) { _, newTitle in
                    if newTitle == nil || player.current?.url != securityScope.currentURL {
                        securityScope.endAccessing()
                    }
                }
                .onChange(of: player.sessionFinishedToken) { _, _ in
                    if player.title == nil || player.current?.url != securityScope.currentURL {
                        securityScope.endAccessing()
                    }
                }
                .task {
                    try? await Task.sleep(for: .milliseconds(250))
                    player.prewarmEngineIfNeeded()
                }
        }
        #endif
    }
}

#if os(iOS)
@MainActor
private final class SecurityScopedURLTracker: ObservableObject {
    private nonisolated(unsafe) var activeURL: URL?

    var currentURL: URL? { activeURL }

    func beginAccessing(_ url: URL) {
        if activeURL == url { return }
        endAccessing()
        if url.startAccessingSecurityScopedResource() {
            activeURL = url
        }
    }

    func endAccessing() {
        if let url = activeURL {
            url.stopAccessingSecurityScopedResource()
            activeURL = nil
        }
    }

    deinit {
        if let url = activeURL {
            url.stopAccessingSecurityScopedResource()
        }
    }
}
#endif

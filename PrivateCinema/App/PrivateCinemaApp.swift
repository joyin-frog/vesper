import SwiftUI

extension Notification.Name {
    static let vesperOpenSettings = Notification.Name("vesper.openSettings")
    static let vesperRefreshLibrary = Notification.Name("vesper.refreshLibrary")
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
                Button("刷新媒体库") {
                    NotificationCenter.default.post(name: .vesperRefreshLibrary, object: nil)
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(player.isPresented || (!store.connected && !store.showingOfflineCache))
            }
        }
        #elseif os(iOS)
        WindowGroup {
            IOSRootView(store: store, player: player)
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

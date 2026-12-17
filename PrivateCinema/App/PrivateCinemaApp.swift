import SwiftUI

extension Notification.Name {
    static let vesperOpenSettings = Notification.Name("vesper.openSettings")
    static let vesperRefreshLibrary = Notification.Name("vesper.refreshLibrary")
}

@main
struct PrivateCinemaApp: App {
    @StateObject private var store = VesperStore()
    @State private var player = PlaybackSession()

    var body: some Scene {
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
    }
}

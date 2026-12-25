import SwiftUI
struct ShortcutEntry {
    let title: String
    let subtitle: String?
    let keys: [String]
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, servers, playback, subtitles, shortcuts
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: "常规"
        case .servers: "媒体"
        case .playback: "播放"
        case .subtitles: "字幕"
        case .shortcuts: "快捷键"
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .servers: "rectangle.stack"
        case .playback: "play.fill"
        case .subtitles: "captions.bubble"
        case .shortcuts: "keyboard"
        }
    }
}

@MainActor final class SettingsState: ObservableObject {
    @Published var tab: SettingsTab = .general
    @Published var connect = false
    @Published var confirmDisconnect = false
    @Published var reconnecting = false
    @Published var clearingCache = false
    @Published var probing = false
    @Published var alternateLatency: Int?
    @Published var alternateUnreachable = false
    @Published var message: String?
}

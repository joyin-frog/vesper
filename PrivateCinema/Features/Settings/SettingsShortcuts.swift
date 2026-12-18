#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension VesperSettings {

    // MARK: - Tab 5: Shortcuts

    var shortcutsTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            shortcutSection(title: "播放控制", items: [
                ShortcutEntry(title: "播放 / 暂停", subtitle: nil, keys: ["空格", "K"]),
                ShortcutEntry(title: "快退 / 快进 15 秒", subtitle: nil, keys: ["←", "→", "J", "L"]),
                ShortcutEntry(title: "快退 / 快进 30 秒", subtitle: nil, keys: ["⇧←", "⇧→"]),
                ShortcutEntry(title: "临时 2× 倍速", subtitle: nil, keys: ["长按 →"]),
                ShortcutEntry(title: "音量", subtitle: nil, keys: ["↑", "↓"]),
                ShortcutEntry(title: "截图", subtitle: nil, keys: ["S"]),
                ShortcutEntry(title: "字幕延迟", subtitle: nil, keys: ["Z", "X"]),
                ShortcutEntry(title: "静音", subtitle: nil, keys: ["M"]),
                ShortcutEntry(title: "跳过片头 / 片尾", subtitle: nil, keys: ["Tab"])
            ])

            shortcutSection(title: "剧集与画面", items: [
                ShortcutEntry(title: "剧集列表", subtitle: nil, keys: ["E"]),
                ShortcutEntry(title: "上一集 / 下一集", subtitle: nil, keys: ["[", "]"]),
                ShortcutEntry(title: "全屏", subtitle: nil, keys: ["F"]),
                ShortcutEntry(title: "播放信息", subtitle: nil, keys: ["I"]),
                ShortcutEntry(title: "返回 / 最小化", subtitle: nil, keys: ["Esc"])
            ])

            shortcutSection(title: "浏览与窗口", items: [
                ShortcutEntry(title: "快速搜索", subtitle: nil, keys: ["⌘K"]),
                ShortcutEntry(title: "打开本地文件", subtitle: nil, keys: ["⌘O"]),
                ShortcutEntry(title: "刷新", subtitle: nil, keys: ["⌘R"]),
                ShortcutEntry(title: "后退 / 前进", subtitle: nil, keys: ["⌘[", "⌘]"]),
                ShortcutEntry(title: "侧栏", subtitle: nil, keys: ["⌃⌘S"]),
                ShortcutEntry(title: "设置", subtitle: nil, keys: ["⌘,"])
            ])
        }
    }

    func shortcutSection(title: String, items: [ShortcutEntry]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Cinema.secondary)
                .padding(.horizontal, 4)

            settingsCard {
                ForEach(Array(items.enumerated()), id: \.offset) { index, entry in
                    if index > 0 {
                        cardDivider
                    }
                    HStack(spacing: 12) {
                        Text(entry.title)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Cinema.text)
                        Spacer(minLength: 10)
                        HStack(spacing: 5) {
                            ForEach(entry.keys, id: \.self) { key in
                                Text(key)
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundStyle(Cinema.ink(0.88))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(
                                        Cinema.ink(0.08),
                                        in: RoundedRectangle(cornerRadius: Cinema.radiusXS, style: .continuous)
                                    )
                                    .overlay {
                                        RoundedRectangle(cornerRadius: Cinema.radiusXS, style: .continuous)
                                            .strokeBorder(Cinema.cardBorder(0.14), lineWidth: Cinema.hairlineWidth)
                                            .allowsHitTesting(false)
                                    }
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
        }
    }
}
#endif

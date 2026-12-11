import AppKit
import SwiftUI
import UniformTypeIdentifiers
extension VesperSettings {

    // MARK: - Tab 5: Shortcuts

    var shortcutsTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            shortcutSection(title: "播放控制", items: [
                ShortcutEntry(title: "播放 / 暂停", subtitle: nil, keys: ["空格", "K"]),
                ShortcutEntry(title: "快退 / 快进 15 秒", subtitle: "按住 ⇧ 配合 ← / → 可单次跳转 30 秒", keys: ["←", "→", "J", "L"]),
                ShortcutEntry(title: "临时 2× 倍速快进", subtitle: "播放时按住不放，松开自动恢复原倍速", keys: ["长按 →"]),
                ShortcutEntry(title: "调节音量", subtitle: "每次增减 5%", keys: ["↑", "↓"]),
                ShortcutEntry(title: "无损原片截图", subtitle: "保存纯净 PNG 到桌面并复制到剪贴板", keys: ["S"]),
                ShortcutEntry(title: "字幕延迟 − / + 0.1 秒", subtitle: nil, keys: ["Z", "X"]),
                ShortcutEntry(title: "静音 / 取消静音", subtitle: nil, keys: ["M"]),
                ShortcutEntry(title: "跳过片头 / 片尾", subtitle: "出现跳过提示胶囊时生效", keys: ["Tab"])
            ])

            shortcutSection(title: "剧集与画面", items: [
                ShortcutEntry(title: "展开剧集列表", subtitle: "播放剧集时可用", keys: ["E"]),
                ShortcutEntry(title: "上一集 / 下一集", subtitle: nil, keys: ["[", "]"]),
                ShortcutEntry(title: "进入 / 退出全屏", subtitle: nil, keys: ["F"]),
                ShortcutEntry(title: "播放诊断信息", subtitle: "查看渲染、硬解、HDR 与缓冲状态", keys: ["I"]),
                ShortcutEntry(title: "收起浮窗或切换迷你播控", subtitle: "依次收起弹窗、退出全屏或最小化播放器", keys: ["Esc"])
            ])

            shortcutSection(title: "浏览与窗口", items: [
                ShortcutEntry(title: "全局快速搜索", subtitle: "支持片名、拼音首字母、演职员与类型", keys: ["⌘K"]),
                ShortcutEntry(title: "打开本地视频文件", subtitle: nil, keys: ["⌘O"]),
                ShortcutEntry(title: "刷新当前页面与片库", subtitle: nil, keys: ["⌘R"]),
                ShortcutEntry(title: "后退 / 前进", subtitle: nil, keys: ["⌘[", "⌘]"]),
                ShortcutEntry(title: "显示 / 隐藏侧栏", subtitle: nil, keys: ["⌃⌘S"]),
                ShortcutEntry(title: "打开设置", subtitle: nil, keys: ["⌘,"])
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
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.title)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Cinema.text)
                            if let subtitle = entry.subtitle {
                                Text(subtitle)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.white.opacity(0.45))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 10)
                        HStack(spacing: 5) {
                            ForEach(entry.keys, id: \.self) { key in
                                Text(key)
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundStyle(Color.white.opacity(0.88))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(
                                        Color.white.opacity(0.08),
                                        in: RoundedRectangle(cornerRadius: Cinema.radiusXS, style: .continuous)
                                    )
                                    .overlay {
                                        RoundedRectangle(cornerRadius: Cinema.radiusXS, style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.14), lineWidth: Cinema.hairlineWidth)
                                            .allowsHitTesting(false)
                                    }
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                }
            }
        }
    }

    // MARK: - Reusable Obsidian Settings Primitives
}

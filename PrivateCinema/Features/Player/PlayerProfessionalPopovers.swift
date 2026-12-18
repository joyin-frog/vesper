#if os(macOS)
import AppKit
import SwiftUI

extension PlayerView {
    var subtitleAdjustments: some View {
        VStack(alignment: .leading, spacing: 6) {
            if case .adjustable = player.subtitleSizeCapability {
                HStack(spacing: 4) {
                    ForEach([("小", 0.85), ("标准", 1.0), ("大", 1.25)], id: \.0) { label, scale in
                        let selected = abs(player.subtitleScale - scale) < 0.05
                        Button {
                            player.subtitleScale = scale
                            overlay.reveal()
                        } label: {
                            Text(label)
                                .font(.system(size: 10, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? ObsidianPlayer.background : Color.white.opacity(0.78))
                                .padding(.horizontal, 8)
                                .frame(height: 22)
                                .background(selected ? Color.white : Color.white.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .accessibilityLabel("字幕字号 \(label)")
                    }
                    Spacer(minLength: 4)
                    Button {
                        let all = SubtitleStylePreset.allCases
                        if let idx = all.firstIndex(of: player.subtitleStylePreset) {
                            player.subtitleStylePreset = all[(idx + 1) % all.count]
                        }
                        overlay.reveal()
                    } label: {
                        Text(player.subtitleStylePreset.shortTitle)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.84))
                            .padding(.horizontal, 8)
                            .frame(height: 22)
                            .background(Color.white.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .accessibilityLabel("切换字幕样式")
                    .help("切换字幕样式（当前：\(player.subtitleStylePreset.title)）")
                }
            }

            CompactDelayRow(
                title: "字幕延迟",
                value: player.controls.subtitleDelay,
                step: 0.1,
                unit: "s",
                hint: "快捷键 Z / X",
                change: player.setSubtitleDelay
            )
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
    }

    var audioAdjustments: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 1)
                .padding(.vertical, 2)
            CompactDelayRow(
                title: "音频延迟",
                value: player.controls.audioDelay * 1000,
                step: 50,
                unit: "ms",
                hint: nil
            ) {
                player.setAudioDelay($0 / 1000)
            }
            HStack(spacing: 5) {
                Image(systemName: "speaker.wave.2")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.38))
                Text(AudioOutputMonitor.currentOutputName())
                    .font(.system(size: 10))
                    .foregroundStyle(Color.white.opacity(0.45))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 2)
    }
}

struct CompactDelayRow: View {
    let title: String
    let value: Double
    let step: Double
    let unit: String
    let hint: String?
    let change: (Double) -> Void

    private var isZero: Bool { abs(value) < (step * 0.25) }

    private var formattedValue: String {
        if isZero {
            return step < 1 ? "0.0\(unit)" : "0\(unit)"
        }
        return step < 1
            ? String(format: "%+.1f%@", value, unit)
            : String(format: "%+.0f%@", value, unit)
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.55))
                .lineLimit(1)

            if !isZero {
                Button {
                    change(0)
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.62))
                        .frame(width: 20, height: 20)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help("归零\(hint.map { " · \($0)" } ?? "")")
                .accessibilityLabel("\(title)归零")
            }

            Spacer(minLength: 4)

            HStack(spacing: 0) {
                stepperButton("chevron.left", label: "提前\(title)") {
                    change(value - step)
                }

                Button {
                    change(0)
                } label: {
                    Text(formattedValue)
                        .font(.system(size: 11, weight: isZero ? .regular : .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(isZero ? Color.white.opacity(0.58) : ObsidianPlayer.textPrimary)
                        .lineLimit(1)
                        .frame(minWidth: 50, minHeight: 22)
                        .padding(.horizontal, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .disabled(isZero)
                .help(isZero ? (hint ?? "\(title)正常") : "点击归零\(hint.map { " · \($0)" } ?? "")")
                .accessibilityLabel("\(title)当前值 \(formattedValue)")

                stepperButton("chevron.right", label: "延后\(title)") {
                    change(value + step)
                }
            }
            .padding(.horizontal, 2)
            .frame(height: 24)
            .background(Color.white.opacity(0.08), in: Capsule())
        }
    }

    private func stepperButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.78))
                .frame(width: 22, height: 22)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(label)
        .help(label)
    }
}
#endif

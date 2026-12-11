import AppKit
import SwiftUI
import UniformTypeIdentifiers
// MARK: - Interactive 3-Segment Progress Bar

struct ObsidianProgressBar: View {
    let playedFraction: Double
    let bufferedFraction: Double
    let duration: Double
    var chapters: [PlaybackLogic.Chapter] = []
    let isSeeking: Bool
    let reduceMotion: Bool
    let formatTime: (Double) -> String
    let onScrubChanged: (Double) -> Void
    let onScrubEnded: (Double) -> Void
    let onAdjustByStep: (Double) -> Void

    var hovered = State<Bool>(wrappedValue: false)
    var hoverFraction = State<Double?>(wrappedValue: nil)

    var expanded: Bool { hovered.wrappedValue || isSeeking }

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let clampedPlayed = min(max(playedFraction, 0), 1)
            let clampedBuffered = min(max(max(bufferedFraction, clampedPlayed), 0), 1)
            let barHeight: CGFloat = expanded ? 8 : 5
            let playedWidth = width * clampedPlayed
            let bufferedWidth = width * clampedBuffered
            let thumbDiameter: CGFloat = isSeeking ? 14 : 12
            let thumbX = min(max(playedWidth, thumbDiameter / 2), width - thumbDiameter / 2)
            let previewFraction = isSeeking ? clampedPlayed : hoverFraction.wrappedValue

            ZStack(alignment: .leading) {
                // Remaining track (white 15%)
                Capsule()
                    .fill(ObsidianPlayer.progressTrack)
                    .frame(height: barHeight)

                // Buffered segment (white 30%)
                if bufferedWidth > 0 {
                    Capsule()
                        .fill(ObsidianPlayer.progressBuffered)
                        .frame(width: max(bufferedWidth, barHeight), height: barHeight)
                }

                // Played segment (white 95%)
                if playedWidth > 0 {
                    Capsule()
                        .fill(ObsidianPlayer.progressPlayed)
                        .frame(width: max(playedWidth, barHeight), height: barHeight)
                }

                // Live thumb indicator on hover / drag
                if expanded {
                    Circle()
                        .fill(Color.white)
                        .frame(width: thumbDiameter, height: thumbDiameter)
                        .shadow(color: .black.opacity(0.55), radius: 5, y: 2)
                        .position(x: thumbX, y: geometry.size.height / 2)
                }

                // Floating live time tooltip while hovering or dragging
                if let previewFraction, duration > 0 {
                    let hoverTime = previewFraction * duration
                    let tooltipText = formatTime(hoverTime)
                    let visualUnits = tooltipText.unicodeScalars.reduce(CGFloat(0)) { acc, scalar in
                        acc + (scalar.isASCII ? 6.5 : 11.0)
                    }
                    let estimatedHalfWidth = min(max((visualUnits + 18) * 0.5, 28), max(width * 0.5 - 4, 28))
                    let tooltipX = min(max(width * previewFraction, estimatedHalfWidth), width - estimatedHalfWidth)
                    Text(tooltipText)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(ObsidianPlayer.textPrimary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(Cinema.popover, in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                                .allowsHitTesting(false)
                        )
                        .shadow(color: .black.opacity(0.55), radius: 8, y: 3)
                        .position(x: tooltipX, y: -14)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    hovered.wrappedValue = true
                    hoverFraction.wrappedValue = min(max(location.x / width, 0), 1)
                case .ended:
                    hovered.wrappedValue = false
                    hoverFraction.wrappedValue = nil
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let fraction = min(max(value.location.x / width, 0), 1)
                        hoverFraction.wrappedValue = fraction
                        onScrubChanged(fraction)
                    }
                    .onEnded { value in
                        let fraction = min(max(value.location.x / width, 0), 1)
                        onScrubEnded(fraction)
                    }
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: expanded)
        }
        .frame(height: 20)
        .accessibilityElement()
        .accessibilityLabel("播放进度")
        .accessibilityValue(formatTime(playedFraction * duration))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onAdjustByStep(15)
            case .decrement: onAdjustByStep(-15)
            @unknown default: break
            }
        }
    }
}

// MARK: - Hover Vertical Volume Slider Capsule

struct ObsidianVerticalVolumeSlider: View {
    let level: Double
    let reduceMotion: Bool
    let onDraggingChanged: (Bool) -> Void
    let onChange: (Double) -> Void

    var dragging = State<Bool>(wrappedValue: false)

    var body: some View {
        let clamped = min(max(level, 0), 1)
        let pct = Int((clamped * 100).rounded())

        VStack(spacing: 8) {
            Text("\(pct)")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(Color.white.opacity(0.78))

            GeometryReader { geometry in
                let height = max(geometry.size.height, 1)
                let trackWidth: CGFloat = dragging.wrappedValue ? 6 : 4.5
                let fillHeight = height * clamped
                let knobY = min(max(height - fillHeight, 5), height - 5)

                ZStack(alignment: .bottom) {
                    Capsule()
                        .fill(Color.white.opacity(0.18))
                        .frame(width: trackWidth, height: height)
                    if fillHeight > 0 {
                        Capsule()
                            .fill(Color.white.opacity(0.92))
                            .frame(width: trackWidth, height: max(fillHeight, trackWidth))
                    }
                    Circle()
                        .fill(Color.white)
                        .frame(width: 11, height: 11)
                        .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
                        .position(x: geometry.size.width / 2, y: knobY)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if !dragging.wrappedValue {
                                dragging.wrappedValue = true
                                onDraggingChanged(true)
                            }
                            let fraction = min(max(1 - (value.location.y / height), 0), 1)
                            onChange(fraction)
                        }
                        .onEnded { value in
                            dragging.wrappedValue = false
                            onDraggingChanged(false)
                            let fraction = min(max(1 - (value.location.y / height), 0), 1)
                            onChange(fraction)
                        }
                )
                .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: dragging.wrappedValue)
            }
            .frame(width: 24, height: 92)
        }
        .padding(.vertical, 10)
        .frame(width: 38)
        .background(.ultraThinMaterial, in: Capsule())
        .background(ObsidianPlayer.popoverFill, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.16), .white.opacity(0.05)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.68), radius: 20, y: 8)
        .accessibilityElement()
        .accessibilityLabel("音量")
        .accessibilityValue("\(pct)%")
    }
}

// MARK: - Obsidian Button Styles

struct ObsidianCircleButtonStyle: ButtonStyle {
    var active = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                active
                    ? Color.white.opacity(configuration.isPressed ? 0.80 : 1)
                    : Color.white.opacity(configuration.isPressed ? 0.20 : 0.08),
                in: Circle()
            )
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
    }
}

struct ObsidianPrimaryPlayButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
    }
}

struct ObsidianMiniPillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.88))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.white.opacity(configuration.isPressed ? 0.20 : 0.10), in: Capsule())
    }
}

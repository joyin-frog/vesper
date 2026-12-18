#if os(iOS)
import SwiftUI
import UIKit

enum IOSVideoAspectMode: String, CaseIterable, Identifiable, Sendable {
    case fit
    case fill
    case stretch
    case ratio16x9
    case ratio4x3

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fit: "适应画面"
        case .fill: "铺满全屏"
        case .stretch: "拉伸填充"
        case .ratio16x9: "16:9"
        case .ratio4x3: "4:3"
        }
    }

    var shortTitle: String {
        switch self {
        case .fit: "适应"
        case .fill: "铺满"
        case .stretch: "拉伸"
        case .ratio16x9: "16:9"
        case .ratio4x3: "4:3"
        }
    }

    var symbol: String {
        switch self {
        case .fit: "rectangle.arrowtriangle.2.inward"
        case .fill: "rectangle.arrowtriangle.2.outward"
        case .stretch: "arrow.up.left.and.arrow.down.right"
        case .ratio16x9, .ratio4x3: "aspectratio"
        }
    }

    @MainActor
    func apply(to player: PlaybackSession) {
        switch self {
        case .fit:
            player.surface.dispatchCommand(["set", "keepaspect", "yes"])
            player.surface.dispatchCommand(["set", "panscan", "0"])
            player.surface.dispatchCommand(["set", "video-aspect-override", "-1"])
        case .fill:
            // Aspect-fill scaling is handled natively by VideoSurface(fillsViewport: true) on MPVMetalSurface.
            player.surface.dispatchCommand(["set", "keepaspect", "yes"])
            player.surface.dispatchCommand(["set", "panscan", "0"])
            player.surface.dispatchCommand(["set", "video-aspect-override", "-1"])
        case .stretch:
            player.surface.dispatchCommand(["set", "keepaspect", "no"])
            player.surface.dispatchCommand(["set", "panscan", "0"])
            player.surface.dispatchCommand(["set", "video-aspect-override", "-1"])
        case .ratio16x9:
            player.surface.dispatchCommand(["set", "keepaspect", "yes"])
            player.surface.dispatchCommand(["set", "panscan", "0"])
            player.surface.dispatchCommand(["set", "video-aspect-override", "16:9"])
        case .ratio4x3:
            player.surface.dispatchCommand(["set", "keepaspect", "yes"])
            player.surface.dispatchCommand(["set", "panscan", "0"])
            player.surface.dispatchCommand(["set", "video-aspect-override", "4:3"])
        }
    }
}

@MainActor
final class IOSOrientationController: ObservableObject {
    @Published private(set) var isLandscape = false
    @Published private(set) var isOrientationLocked = false
    @Published private(set) var lockedMask: UIInterfaceOrientationMask?

    private var hasForcedGeometry = false
    private nonisolated(unsafe) var orientationObserver: NSObjectProtocol?

    init() {
        refreshOrientation()
        orientationObserver = NotificationCenter.default.addObserver(
            forName: UIDevice.orientationDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshOrientation() }
        }
    }

    deinit {
        if let observer = orientationObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    static var activeWindowScene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
    }

    static var currentScreen: UIScreen? { activeWindowScene?.screen }

    static var screenBrightness: CGFloat {
        get { currentScreen?.brightness ?? 0.5 }
        set {
            guard newValue.isFinite else { return }
            currentScreen?.brightness = min(max(newValue, 0.01), 1.0)
        }
    }

    func refreshOrientation() {
        guard let scene = Self.activeWindowScene else { return }
        let landscape = scene.effectiveGeometry.interfaceOrientation.isLandscape
        if isLandscape != landscape { isLandscape = landscape }
    }

    func toggleOrientation() {
        refreshOrientation()
        let targetMask: UIInterfaceOrientationMask = isLandscape ? .portrait : .landscapeRight
        requestOrientation(targetMask)
        isLandscape.toggle()
        if isOrientationLocked {
            lockedMask = isLandscape ? .landscape : .portrait
        }
    }

    func toggleOrientationLock() {
        if isOrientationLocked { unlockOrientation() } else { lockToCurrentOrientation() }
    }

    func lockToCurrentOrientation() {
        refreshOrientation()
        let mask: UIInterfaceOrientationMask = isLandscape ? .landscape : .portrait
        isOrientationLocked = true
        lockedMask = mask
        requestOrientation(mask)
    }

    func unlockOrientation() {
        isOrientationLocked = false
        lockedMask = nil
        requestOrientation(Self.defaultMask)
    }

    func restoreDefaultOrientations() {
        isOrientationLocked = false
        lockedMask = nil
        guard hasForcedGeometry else { return }
        hasForcedGeometry = false
        requestOrientation(Self.defaultMask)
    }

    private static var defaultMask: UIInterfaceOrientationMask {
        UIDevice.current.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
    }

    private func requestOrientation(_ mask: UIInterfaceOrientationMask) {
        guard let scene = Self.activeWindowScene else { return }
        hasForcedGeometry = (mask != Self.defaultMask)
        let preferences = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: mask)
        scene.requestGeometryUpdate(preferences) { error in
            DiagnosticLog.log(.warning, .render, "iOS orientation update failed: \(error.localizedDescription)")
        }
        scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
    }
}

struct IOSFullscreenPlayerChromeModifier: ViewModifier {
    let active: Bool
    let hideStatusBar: Bool

    func body(content: Content) -> some View {
        content
            .statusBarHidden(active && hideStatusBar)
            .persistentSystemOverlays(active ? .hidden : .automatic)
            .defersSystemGestures(on: active ? .all : [])
    }
}

extension View {
    func iosFullscreenPlayerChrome(active: Bool, hideStatusBar: Bool = true) -> some View {
        modifier(IOSFullscreenPlayerChromeModifier(active: active, hideStatusBar: hideStatusBar))
    }
}

// MARK: - Photos Saver & Shared Obsidian Sheet Primitives

@MainActor
final class IOSPhotoLibrarySaver: NSObject {
    private static var activeSavers: Set<IOSPhotoLibrarySaver> = []
    private let completion: @MainActor (Error?) -> Void

    private init(completion: @escaping @MainActor (Error?) -> Void) {
        self.completion = completion
    }

    static func save(_ image: UIImage, completion: @escaping @MainActor (Error?) -> Void) {
        let saver = IOSPhotoLibrarySaver(completion: completion)
        activeSavers.insert(saver)
        UIImageWriteToSavedPhotosAlbum(image, saver, #selector(handleSave(_:didFinishSavingWithError:contextInfo:)), nil)
    }

    @objc private func handleSave(
        _ image: UIImage,
        didFinishSavingWithError error: NSError?,
        contextInfo: UnsafeRawPointer?
    ) {
        IOSPhotoLibrarySaver.activeSavers.remove(self)
        completion(error)
    }
}

struct IOSSheetHeader: View {
    let title: String
    var subtitle: String? = nil
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(ObsidianPlayer.textPrimary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(ObsidianPlayer.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(ObsidianPlayer.textSecondary)
                    .frame(width: 30, height: 30)
                    .background(Color.white.opacity(0.10), in: Circle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityLabel("关闭\(title)")
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 12)
    }
}

struct IOSSheetOptionRow: View {
    let title: String
    var detail: String? = nil
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? ObsidianPlayer.textPrimary : Color.white.opacity(0.84))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if let detail, !detail.isEmpty {
                        Text(detail)
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(ObsidianPlayer.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ObsidianPlayer.textPrimary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                selected ? Color.white.opacity(0.14) : Color.white.opacity(0.05),
                in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(selected ? "\(title)，已选中" : title)
    }
}

struct IOSSheetPillChip: View {
    let title: String
    let selected: Bool
    var accessibilityPrefix: String = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? ObsidianPlayer.background : Color.white.opacity(0.82))
                .padding(.horizontal, 13)
                .frame(height: 32)
                .background(selected ? Color.white : Color.white.opacity(0.09), in: Capsule())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(accessibilityPrefix.isEmpty ? title : "\(accessibilityPrefix)\(title)")
    }
}

struct IOSDelayControlCard: View {
    let title: String
    let value: Double
    let step: Double
    let unit: String
    let onChange: (Double) -> Void

    private var isZero: Bool { abs(value) < (step * 0.25) }

    private var formattedValue: String {
        if isZero { return step < 1 ? "0.0\(unit)" : "0\(unit)" }
        return step < 1 ? String(format: "%+.1f%@", value, unit) : String(format: "%+.0f%@", value, unit)
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(ObsidianPlayer.textPrimary)
            Spacer(minLength: 8)
            stepperCircle("minus", label: "减少\(title)") { onChange(value - step) }
            Button { onChange(0) } label: {
                Text(formattedValue)
                    .font(.system(size: 13, weight: isZero ? .regular : .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(isZero ? ObsidianPlayer.textSecondary : ObsidianPlayer.textPrimary)
                    .frame(minWidth: 74, minHeight: 34)
                    .background(isZero ? Color.white.opacity(0.05) : Color.white.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityLabel("\(title)归零")
            .disabled(isZero)
            stepperCircle("plus", label: "增加\(title)") { onChange(value + step) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
    }

    private func stepperCircle(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(ObsidianPlayer.textPrimary)
                .frame(width: 34, height: 34)
                .background(Color.white.opacity(0.10), in: Circle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(label)
    }
}

// MARK: - Touch Scrub Timeline with Trickplay Preview

struct IOSTouchTimeline: View {
    let player: PlaybackSession
    @ObservedObject var overlay: IOSPlayerOverlayState
    let reduceMotion: Bool

    var body: some View {
        let safeDuration = max(player.duration, 0)
        let displayPos = overlay.isTimelineScrubbing ? overlay.scrubPosition : player.position
        let playedFraction = safeDuration > 0 ? min(max(displayPos / safeDuration, 0), 1) : 0
        let bufferedFraction = min(max(max(player.bufferedProgress, playedFraction), 0), 1)
        let remaining = max(safeDuration - displayPos, 0)

        HStack(spacing: 10) {
            Text(PlayerTimeFormatter.formatTime(displayPos))
                .foregroundStyle(Color.white.opacity(0.76))
                .fixedSize()

            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                let barHeight: CGFloat = overlay.isTimelineScrubbing ? 6 : 4
                let playedW = width * playedFraction
                let bufferedW = width * bufferedFraction
                let thumbSize: CGFloat = overlay.isTimelineScrubbing ? 16 : 12
                let thumbX = min(max(playedW, thumbSize / 2), width - thumbSize / 2)

                ZStack(alignment: .leading) {
                    Capsule().fill(ObsidianPlayer.progressTrack).frame(height: barHeight)
                    if bufferedW > 0 {
                        Capsule().fill(ObsidianPlayer.progressBuffered).frame(width: max(bufferedW, barHeight), height: barHeight)
                    }
                    if playedW > 0 {
                        Capsule().fill(ObsidianPlayer.progressPlayed).frame(width: max(playedW, barHeight), height: barHeight)
                    }
                    Circle()
                        .fill(Color.white)
                        .frame(width: thumbSize, height: thumbSize)
                        .shadow(color: .black.opacity(0.55), radius: 5, y: 2)
                        .position(x: thumbX, y: geo.size.height / 2)

                    if overlay.isTimelineScrubbing && safeDuration > 0 {
                        timelinePreviewBubble(
                            fraction: playedFraction,
                            barWidth: width,
                            timeText: PlayerTimeFormatter.formatTime(displayPos)
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard safeDuration > 0 else { return }
                            let fraction = min(max(value.location.x / width, 0), 1)
                            let target = fraction * safeDuration
                            overlay.isTimelineScrubbing = true
                            overlay.scrubPosition = target
                            overlay.cancelAutoHide()
                            player.trickplay.requestPreview(at: target)
                            player.scrubPreview(target)
                        }
                        .onEnded { value in
                            guard safeDuration > 0 else {
                                overlay.isTimelineScrubbing = false
                                return
                            }
                            let fraction = min(max(value.location.x / width, 0), 1)
                            let target = fraction * safeDuration
                            overlay.isTimelineScrubbing = false
                            overlay.scrubPosition = target
                            player.trickplay.clearActivePreview()
                            player.seek(target)
                            overlay.revealControls(autoHide: true)
                        }
                )
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: overlay.isTimelineScrubbing)
            }
            .frame(height: 28)
            .accessibilityElement()
            .accessibilityLabel("播放进度")
            .accessibilityValue(PlayerTimeFormatter.formatTime(displayPos))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: player.skip(10)
                case .decrement: player.skip(-10)
                @unknown default: break
                }
            }

            Button {
                overlay.toggleTimeDisplayMode()
            } label: {
                Text(safeDuration > 0
                    ? (overlay.showRemainingTime ? PlayerTimeFormatter.formatRemaining(remaining) : PlayerTimeFormatter.formatTime(safeDuration))
                    : "0:00")
                    .foregroundStyle(Color.white.opacity(0.60))
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityLabel(overlay.showRemainingTime ? "切换为总时长" : "切换为剩余时间")
            .fixedSize()
        }
        .font(.system(size: 11, weight: .semibold))
        .monospacedDigit()
    }

    @ViewBuilder
    private func timelinePreviewBubble(fraction: Double, barWidth: CGFloat, timeText: String) -> some View {
        if let image = player.trickplay.currentImage, let spec = player.trickplay.spec {
            let previewW: CGFloat = 148
            let previewH = min(max(previewW / max(spec.aspectRatio, 0.5), 64), 98)
            let clampedX = min(max(barWidth * fraction, previewW * 0.5), max(barWidth - previewW * 0.5, previewW * 0.5))
            ZStack(alignment: .bottom) {
                Image(platformImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: previewW, height: previewH)
                    .clipped()
                LinearGradient(colors: [.clear, Color.black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                Text(timeText)
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(ObsidianPlayer.textPrimary)
                    .padding(.bottom, 5)
            }
            .frame(width: previewW, height: previewH)
            .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
            .overlay(specularBorder(radius: Cinema.radiusSM, opacity: 0.20))
            .shadow(color: .black.opacity(0.65), radius: 12, y: 5)
            .position(x: clampedX, y: -(previewH * 0.5) - 14)
            .allowsHitTesting(false)
        } else {
            let clampedX = min(max(barWidth * fraction, 34), max(barWidth - 34, 34))
            Text(timeText)
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(ObsidianPlayer.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(.ultraThinMaterial, in: Capsule())
                .background(ObsidianPlayer.hudFill, in: Capsule())
                .position(x: clampedX, y: -18)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Real-Time Technical Stats HUD Card

struct IOSPlayerDiagnosticsCard: View {
    let player: PlaybackSession
    let copied: Bool
    let onCopy: () -> Void
    let onClose: () -> Void

    private var bitrateText: String? {
        guard let bitRate = player.current?.source?.mediaStreams?.first(where: { $0.type == "Video" })?.bitRate,
              bitRate > 0 else { return nil }
        return String(format: "%.1f Mbps", Double(bitRate) / 1_000_000)
    }

    var body: some View {
        let d = player.diagnostics
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text("\(d.playMethod) · \(d.verificationLevel)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(d.playMethod == "Transcode" ? Cinema.amber : ObsidianPlayer.textPrimary)
                Spacer(minLength: 8)
                Button(action: onCopy) {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(copied ? Cinema.online : ObsidianPlayer.textPrimary)
                        .frame(width: 26, height: 26)
                        .background(Color.white.opacity(0.10), in: Circle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityLabel("复制诊断信息")

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(ObsidianPlayer.textSecondary)
                        .frame(width: 26, height: 26)
                        .background(Color.white.opacity(0.10), in: Circle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityLabel("关闭技术统计")
            }
            Divider().overlay(Color.white.opacity(0.10))
            statRow("解码", "\(d.decoder) · \(d.renderBackend)")
            statRow("视频", "\(d.videoCodec) · \(d.resolution) · \(d.fps)\(bitrateText.map { " · \($0)" } ?? "")")
            statRow("色彩", "\(d.colorInput) · \(d.hdrOutputStatus)")
            statRow("音频", "\(d.audioInput) → \(d.audioOutput)")
            statRow("字幕", d.subtitleStatus)
            statRow("缓存", "\(d.bufferDuration) · 丢帧 \(d.droppedFrames) · 偏差 \(d.avSync)")
        }
        .font(.system(size: 11, design: .monospaced))
        .monospacedDigit()
        .padding(14)
        .frame(maxWidth: 420, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Cinema.radiusXL, style: .continuous))
        .background(ObsidianPlayer.hudFill, in: RoundedRectangle(cornerRadius: Cinema.radiusXL, style: .continuous))
        .overlay(specularBorder(radius: Cinema.radiusXL, opacity: 0.14))
        .shadow(color: .black.opacity(0.65), radius: 22, y: 8)
    }

    private func statRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .foregroundStyle(Color.white.opacity(0.50))
                .frame(width: 30, alignment: .leading)
            Text(value)
                .foregroundStyle(Color.white.opacity(0.92))
                .lineLimit(2)
        }
    }
}
#endif

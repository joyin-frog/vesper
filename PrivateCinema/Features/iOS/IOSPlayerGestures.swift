#if os(iOS)
import SwiftUI
import UIKit

enum IOSPlayerFormatting {
    static func formatSignedDelta(_ delta: Double) -> String {
        let sign = delta >= 0 ? "+" : "−"
        return "\(sign)\(PlayerTimeFormatter.formatTime(abs(delta)))"
    }
}

@MainActor
final class IOSPlayerOverlayState: ObservableObject {
    enum ActiveSheet: String, Identifiable {
        case audio
        case subtitles
        case speed
        case more
        case episodes
        case subtitleSearch

        var id: String { rawValue }
    }

    enum GestureFeedback: Equatable {
        case seekRipple(direction: PlaybackLogic.SeekDirection, seconds: Int)
        case brightness(Double)
        case volume(Double, muted: Bool)
        case horizontalScrub(target: Double, delta: Double)
        case toast(icon: String, text: String)
    }

    @Published var controlsVisible = true
    @Published var isScreenLocked = false
    @Published var unlockButtonVisible = false
    @Published var showDiagnostics = false
    @Published var copiedDiagnostics = false
    @Published var activeSheet: ActiveSheet?
    @Published var aspectMode: IOSVideoAspectMode = .fit
    @Published var isTimelineScrubbing = false
    @Published var scrubPosition: Double = 0
    @Published var showRemainingTime: Bool = UserDefaults.standard.bool(forKey: "playerShowRemainingTime")
    @Published var isSpeedBoosting = false
    @Published var gestureFeedback: GestureFeedback?
    @Published var fileImporterPresented = false

    private var autoHideTask: Task<Void, Never>?
    private var unlockHideTask: Task<Void, Never>?
    private var feedbackHideTask: Task<Void, Never>?
    private var seekAccumDirection: PlaybackLogic.SeekDirection?
    private var seekAccumSeconds = 0
    private var seekAccumResetTask: Task<Void, Never>?

    static let doubleTapSeekStep: Double = 10
    static let hudAutoHideSeconds: Double = 4.0

    func revealControls(autoHide: Bool = true) {
        if !controlsVisible { controlsVisible = true }
        if autoHide {
            scheduleAutoHide()
        } else {
            cancelAutoHide()
        }
    }

    func toggleControls() {
        if controlsVisible {
            cancelAutoHide()
            controlsVisible = false
        } else {
            revealControls(autoHide: true)
        }
    }

    func scheduleAutoHide() {
        autoHideTask?.cancel()
        autoHideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(Self.hudAutoHideSeconds * 1000)))
            guard !Task.isCancelled, let self else { return }
            guard self.activeSheet == nil,
                  !self.isTimelineScrubbing,
                  !self.isScreenLocked,
                  !self.showDiagnostics else { return }
            self.controlsVisible = false
        }
    }

    func cancelAutoHide() {
        autoHideTask?.cancel()
        autoHideTask = nil
    }

    func lockScreen() {
        cancelAutoHide()
        isScreenLocked = true
        controlsVisible = false
        showDiagnostics = false
        activeSheet = nil
        showUnlockButtonBriefly()
    }

    func unlockScreen() {
        unlockHideTask?.cancel()
        unlockHideTask = nil
        isScreenLocked = false
        unlockButtonVisible = false
        revealControls(autoHide: true)
    }

    func showUnlockButtonBriefly() {
        unlockButtonVisible = true
        unlockHideTask?.cancel()
        unlockHideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self else { return }
            self.unlockButtonVisible = false
        }
    }

    func toggleTimeDisplayMode() {
        showRemainingTime.toggle()
        UserDefaults.standard.set(showRemainingTime, forKey: "playerShowRemainingTime")
        scheduleAutoHide()
    }

    func applyAspectMode(_ mode: IOSVideoAspectMode, to player: PlaybackSession, showFeedback: Bool = true) {
        aspectMode = mode
        mode.apply(to: player)
        if showFeedback {
            showToast(icon: mode.symbol, text: mode.title, durationMs: 1100)
        }
    }

    func toggleAspectFitFill(player: PlaybackSession) {
        let next: IOSVideoAspectMode = (aspectMode == .fill) ? .fit : .fill
        applyAspectMode(next, to: player, showFeedback: true)
    }

    func recordDoubleTapSeek(direction: PlaybackLogic.SeekDirection, player: PlaybackSession) {
        let step = Int(Self.doubleTapSeekStep)
        if seekAccumDirection == direction {
            seekAccumSeconds += step
        } else {
            seekAccumDirection = direction
            seekAccumSeconds = step
        }
        let delta = direction == .forward ? Self.doubleTapSeekStep : -Self.doubleTapSeekStep
        player.skip(delta)
        setTransientFeedback(.seekRipple(direction: direction, seconds: seekAccumSeconds), durationMs: 750)
        seekAccumResetTask?.cancel()
        seekAccumResetTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled, let self else { return }
            self.seekAccumDirection = nil
            self.seekAccumSeconds = 0
        }
    }

    func showToast(icon: String, text: String, durationMs: Int = 1800) {
        setTransientFeedback(.toast(icon: icon, text: text), durationMs: durationMs)
    }

    func setContinuousFeedback(_ feedback: GestureFeedback) {
        feedbackHideTask?.cancel()
        feedbackHideTask = nil
        gestureFeedback = feedback
    }

    func clearContinuousFeedback(afterMs: Int = 350) {
        feedbackHideTask?.cancel()
        if afterMs <= 0 {
            gestureFeedback = nil
            return
        }
        feedbackHideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(afterMs))
            guard !Task.isCancelled, let self else { return }
            self.gestureFeedback = nil
        }
    }

    func setTransientFeedback(_ feedback: GestureFeedback, durationMs: Int) {
        feedbackHideTask?.cancel()
        gestureFeedback = feedback
        feedbackHideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(durationMs))
            guard !Task.isCancelled, let self else { return }
            if self.gestureFeedback == feedback {
                self.gestureFeedback = nil
            }
        }
    }

    func cancelAllTimers(player: PlaybackSession) {
        autoHideTask?.cancel()
        autoHideTask = nil
        unlockHideTask?.cancel()
        unlockHideTask = nil
        feedbackHideTask?.cancel()
        feedbackHideTask = nil
        seekAccumResetTask?.cancel()
        seekAccumResetTask = nil
        if isSpeedBoosting || player.isSpeedBoosting {
            isSpeedBoosting = false
            player.endSpeedBoost()
        }
        gestureFeedback = nil
        isTimelineScrubbing = false
    }
}

struct IOSPlayerGestureLayer: UIViewRepresentable {
    let player: PlaybackSession
    @ObservedObject var overlay: IOSPlayerOverlayState

    func makeCoordinator() -> Coordinator {
        Coordinator(player: player, overlay: overlay)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.player = player
        context.coordinator.overlay = overlay
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var player: PlaybackSession
        var overlay: IOSPlayerOverlayState

        private enum PanMode {
            case undecided
            case horizontalScrub
            case brightness
            case volume
        }

        private var panMode: PanMode = .undecided
        private var panStartPoint: CGPoint = .zero
        private var panInitialBrightness: CGFloat = 0.5
        private var panInitialVolume: Double = 100
        private var panInitialPosition: Double = 0
        private var panCurrentTarget: Double = 0
        private var pinchHandled = false

        private weak var singleTapRecognizer: UITapGestureRecognizer?
        private weak var doubleTapRecognizer: UITapGestureRecognizer?
        private weak var longPressRecognizer: UILongPressGestureRecognizer?
        private weak var panRecognizer: UIPanGestureRecognizer?
        private weak var pinchRecognizer: UIPinchGestureRecognizer?

        private let lightHaptic = UIImpactFeedbackGenerator(style: .light)
        private let mediumHaptic = UIImpactFeedbackGenerator(style: .medium)

        init(player: PlaybackSession, overlay: IOSPlayerOverlayState) {
            self.player = player
            self.overlay = overlay
        }

        func attach(to view: UIView) {
            let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap(_:)))
            singleTap.numberOfTapsRequired = 1
            singleTap.delegate = self

            let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
            doubleTap.numberOfTapsRequired = 2
            doubleTap.delegate = self
            singleTap.require(toFail: doubleTap)

            let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
            longPress.minimumPressDuration = 0.35
            longPress.allowableMovement = 14
            longPress.delegate = self

            let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            pan.minimumNumberOfTouches = 1
            pan.maximumNumberOfTouches = 1
            pan.delegate = self

            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
            pinch.delegate = self

            view.addGestureRecognizer(singleTap)
            view.addGestureRecognizer(doubleTap)
            view.addGestureRecognizer(longPress)
            view.addGestureRecognizer(pan)
            view.addGestureRecognizer(pinch)

            singleTapRecognizer = singleTap
            doubleTapRecognizer = doubleTap
            longPressRecognizer = longPress
            panRecognizer = pan
            pinchRecognizer = pinch
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard player.title != nil, player.failure == nil, !player.ended else {
                return gestureRecognizer === singleTapRecognizer
            }
            if overlay.isScreenLocked {
                return gestureRecognizer === singleTapRecognizer
            }
            if gestureRecognizer === panRecognizer, let view = gestureRecognizer.view {
                let loc = gestureRecognizer.location(in: view)
                let edgeMargin: CGFloat = 24
                if loc.y < edgeMargin || loc.y > view.bounds.height - edgeMargin {
                    return false
                }
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }

        @objc private func handleSingleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended else { return }
            if overlay.isScreenLocked {
                overlay.showUnlockButtonBriefly()
                return
            }
            if overlay.showDiagnostics {
                overlay.showDiagnostics = false
                overlay.revealControls(autoHide: true)
                return
            }
            overlay.toggleControls()
        }

        @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, !overlay.isScreenLocked,
                  let view = recognizer.view, view.bounds.width > 0 else { return }
            let fraction = recognizer.location(in: view).x / view.bounds.width
            lightHaptic.impactOccurred()
            if fraction < (1.0 / 3.0) {
                overlay.recordDoubleTapSeek(direction: .backward, player: player)
            } else if fraction > (2.0 / 3.0) {
                overlay.recordDoubleTapSeek(direction: .forward, player: player)
            } else {
                let wasPaused = player.paused
                player.toggle()
                overlay.showToast(
                    icon: wasPaused ? "play.fill" : "pause.fill",
                    text: wasPaused ? "继续播放" : "已暂停",
                    durationMs: 750
                )
                if !wasPaused {
                    overlay.revealControls(autoHide: false)
                } else {
                    overlay.scheduleAutoHide()
                }
            }
        }

        @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            guard !overlay.isScreenLocked else { return }
            switch recognizer.state {
            case .began:
                guard !player.paused, !player.ended, player.failure == nil else { return }
                mediumHaptic.impactOccurred()
                player.beginSpeedBoost()
                overlay.isSpeedBoosting = true
            case .ended, .cancelled, .failed:
                if overlay.isSpeedBoosting || player.isSpeedBoosting {
                    overlay.isSpeedBoosting = false
                    player.endSpeedBoost()
                }
            default:
                break
            }
        }

        @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
            guard !overlay.isScreenLocked, let view = recognizer.view, view.bounds.width > 0, view.bounds.height > 0 else {
                return
            }
            let translation = recognizer.translation(in: view)

            switch recognizer.state {
            case .began:
                panMode = .undecided
                panStartPoint = recognizer.location(in: view)
                panInitialBrightness = IOSOrientationController.screenBrightness
                panInitialVolume = player.muted ? 0 : player.volumeLevel
                panInitialPosition = player.position
                panCurrentTarget = player.position

            case .changed:
                if panMode == .undecided {
                    let dx = abs(translation.x)
                    let dy = abs(translation.y)
                    guard max(dx, dy) >= 10 else { return }
                    if dx > dy {
                        guard player.duration > 0 else { return }
                        panMode = .horizontalScrub
                        overlay.isTimelineScrubbing = true
                        overlay.cancelAutoHide()
                    } else if panStartPoint.x < view.bounds.width * 0.5 {
                        panMode = .brightness
                    } else {
                        panMode = .volume
                    }
                }

                switch panMode {
                case .undecided:
                    break
                case .brightness:
                    let sensitivity = max(view.bounds.height * 0.55, 180)
                    let delta = -translation.y / sensitivity
                    let next = min(max(panInitialBrightness + delta, 0.01), 1.0)
                    IOSOrientationController.screenBrightness = next
                    overlay.setContinuousFeedback(.brightness(Double(next)))

                case .volume:
                    let sensitivity = max(view.bounds.height * 0.55, 180)
                    let delta = Double(-translation.y / sensitivity) * 100.0
                    let next = min(max(panInitialVolume + delta, 0), 100)
                    player.volume(next)
                    overlay.setContinuousFeedback(.volume(next / 100.0, muted: next <= 0.5))

                case .horizontalScrub:
                    let duration = max(player.duration, 1)
                    let span = min(max(duration * 0.35, 60), 240)
                    let deltaSeconds = Double(translation.x / max(view.bounds.width, 1)) * span
                    let target = min(max(panInitialPosition + deltaSeconds, 0), duration)
                    panCurrentTarget = target
                    overlay.scrubPosition = target
                    player.trickplay.requestPreview(at: target)
                    overlay.setContinuousFeedback(
                        .horizontalScrub(target: target, delta: target - panInitialPosition)
                    )
                }

            case .ended:
                if panMode == .horizontalScrub {
                    overlay.isTimelineScrubbing = false
                    player.trickplay.clearActivePreview()
                    player.seek(panCurrentTarget)
                    overlay.clearContinuousFeedback(afterMs: 120)
                    if overlay.controlsVisible {
                        overlay.scheduleAutoHide()
                    }
                } else if panMode != .undecided {
                    overlay.clearContinuousFeedback(afterMs: 450)
                }
                panMode = .undecided

            case .cancelled, .failed:
                if panMode == .horizontalScrub {
                    overlay.isTimelineScrubbing = false
                    player.trickplay.clearActivePreview()
                }
                overlay.clearContinuousFeedback(afterMs: 0)
                panMode = .undecided

            default:
                break
            }
        }

        @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
            guard !overlay.isScreenLocked else { return }
            switch recognizer.state {
            case .began:
                pinchHandled = false
            case .changed:
                guard !pinchHandled else { return }
                if recognizer.scale > 1.15 {
                    pinchHandled = true
                    mediumHaptic.impactOccurred()
                    overlay.applyAspectMode(.fill, to: player)
                } else if recognizer.scale < 0.85 {
                    pinchHandled = true
                    mediumHaptic.impactOccurred()
                    overlay.applyAspectMode(.fit, to: player)
                }
            case .ended, .cancelled, .failed:
                pinchHandled = false
            default:
                break
            }
        }
    }
}

// MARK: - Gesture Visual Feedback HUDs

struct IOSPlayerGestureHUDLayer: View {
    let player: PlaybackSession
    @ObservedObject var overlay: IOSPlayerOverlayState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if overlay.isSpeedBoosting {
                VStack {
                    speedBoostPill
                        .padding(.top, 56)
                    Spacer()
                }
                .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.94)))
            }

            if let feedback = overlay.gestureFeedback {
                switch feedback {
                case .seekRipple(let direction, let seconds):
                    seekRippleHUD(direction: direction, seconds: seconds)
                        .transition(reduceMotion ? .identity : .opacity)

                case .brightness(let level):
                    HStack {
                        verticalMeterCapsule(
                            icon: brightnessSymbol(for: level),
                            level: level,
                            label: "\(Int((level * 100).rounded()))%"
                        )
                        .padding(.leading, 28)
                        Spacer()
                    }
                    .transition(reduceMotion ? .identity : .opacity)

                case .volume(let level, let muted):
                    HStack {
                        Spacer()
                        verticalMeterCapsule(
                            icon: volumeSymbol(for: level, muted: muted),
                            level: muted ? 0 : level,
                            label: muted ? "静音" : "\(Int((level * 100).rounded()))%"
                        )
                        .padding(.trailing, 28)
                    }
                    .transition(reduceMotion ? .identity : .opacity)

                case .horizontalScrub(let target, let delta):
                    horizontalScrubHUD(target: target, delta: delta)
                        .transition(reduceMotion ? .identity : .opacity)

                case .toast(let icon, let text):
                    VStack {
                        toastPill(icon: icon, text: text)
                            .padding(.top, overlay.isSpeedBoosting ? 100 : 56)
                        Spacer()
                    }
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.96)))
                }
            }
        }
        .allowsHitTesting(false)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: overlay.isSpeedBoosting)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: overlay.gestureFeedback)
    }

    private var speedBoostPill: some View {
        let speedLabel = player.playbackSpeed == "2" ? "2.0" : player.playbackSpeed
        return HStack(spacing: 8) {
            Image(systemName: "forward.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white)
            Text("\(speedLabel)× 快进中")
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(ObsidianPlayer.textPrimary)
        }
        .padding(.horizontal, 16)
        .frame(height: 36)
        .background(.ultraThinMaterial, in: Capsule())
        .background(ObsidianPlayer.hudFill, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(0.22), lineWidth: Cinema.borderWidth)
                .allowsHitTesting(false)
        )
        .shadow(color: .black.opacity(0.55), radius: 14, y: 6)
    }

    private func seekRippleHUD(direction: PlaybackLogic.SeekDirection, seconds: Int) -> some View {
        let isForward = direction == .forward
        return HStack(spacing: 0) {
            if isForward { Spacer() }
            VStack(spacing: 6) {
                Image(systemName: isForward ? "goforward.10" : "gobackward.10")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(ObsidianPlayer.textPrimary)
                Text("\(isForward ? "+" : "−")\(seconds)s")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(ObsidianPlayer.textPrimary)
            }
            .frame(width: 92, height: 92)
            .background(.ultraThinMaterial, in: Circle())
            .background(ObsidianPlayer.hudFill, in: Circle())
            .overlay(
                Circle()
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: Cinema.borderWidth)
                    .allowsHitTesting(false)
            )
            .shadow(color: .black.opacity(0.5), radius: 18, y: 6)
            .padding(.horizontal, 44)
            if !isForward { Spacer() }
        }
    }

    private func verticalMeterCapsule(icon: String, level: Double, label: String) -> some View {
        let clamped = min(max(level, 0), 1)
        return VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(ObsidianPlayer.textPrimary)

            GeometryReader { geo in
                let height = max(geo.size.height, 1)
                ZStack(alignment: .bottom) {
                    Capsule()
                        .fill(Color.white.opacity(0.18))
                        .frame(width: 5, height: height)
                    if clamped > 0 {
                        Capsule()
                            .fill(Color.white.opacity(0.95))
                            .frame(width: 5, height: max(height * clamped, 5))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: 24, height: 112)

            Text(label)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(ObsidianPlayer.textSecondary)
        }
        .padding(.vertical, 14)
        .frame(width: 48)
        .background(.ultraThinMaterial, in: Capsule())
        .background(ObsidianPlayer.hudFill, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(0.16), lineWidth: Cinema.borderWidth)
                .allowsHitTesting(false)
        )
        .shadow(color: .black.opacity(0.55), radius: 18, y: 6)
    }

    private func horizontalScrubHUD(target: Double, delta: Double) -> some View {
        VStack(spacing: 8) {
            if let previewImage = player.trickplay.currentImage, let spec = player.trickplay.spec {
                let width: CGFloat = 176
                let height = min(max(width / max(spec.aspectRatio, 0.5), 76), 116)
                Image(platformImage: previewImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: width, height: height)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                    .overlay(specularBorder(radius: Cinema.radiusSM, opacity: 0.20))
                    .shadow(color: .black.opacity(0.65), radius: 16, y: 6)
            }

            HStack(spacing: 8) {
                Text(PlayerTimeFormatter.formatTime(target))
                    .font(.system(size: 16, weight: .semibold, design: .monospaced))
                    .foregroundStyle(ObsidianPlayer.textPrimary)
                Text("/")
                    .font(.system(size: 13))
                    .foregroundStyle(ObsidianPlayer.textSecondary)
                Text(PlayerTimeFormatter.formatTime(player.duration))
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(ObsidianPlayer.textSecondary)
                Text(IOSPlayerFormatting.formatSignedDelta(delta))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(ObsidianPlayer.background)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.92), in: Capsule())
            }
            .monospacedDigit()
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: Capsule())
            .background(ObsidianPlayer.hudFill, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: Cinema.borderWidth)
                    .allowsHitTesting(false)
            )
            .shadow(color: .black.opacity(0.55), radius: 14, y: 6)
        }
    }

    private func toastPill(icon: String, text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(ObsidianPlayer.textPrimary)
            Text(text)
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(ObsidianPlayer.textPrimary)
        }
        .padding(.horizontal, 16)
        .frame(height: 36)
        .background(.ultraThinMaterial, in: Capsule())
        .background(ObsidianPlayer.hudFill, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(0.16), lineWidth: Cinema.borderWidth)
                .allowsHitTesting(false)
        )
        .shadow(color: .black.opacity(0.55), radius: 14, y: 6)
    }

    private func brightnessSymbol(for level: Double) -> String {
        if level < 0.33 { return "sun.min.fill" }
        return "sun.max.fill"
    }

    private func volumeSymbol(for level: Double, muted: Bool) -> String {
        if muted || level <= 0.01 { return "speaker.slash.fill" }
        if level < 0.35 { return "speaker.wave.1.fill" }
        if level < 0.70 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }
}
#endif

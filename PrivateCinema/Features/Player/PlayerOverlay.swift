#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers
// MARK: - Overlay Visibility State

@MainActor final class PlayerOverlay: ObservableObject {
    enum PopoverKind: Equatable {
        case speed, audio, subtitles, episodes
    }

    enum SubtitleSlot: Equatable {
        case primary, secondary
    }

    struct TransientHUD: Equatable {
        let icon: String
        let text: String
        let progress: Double?
        let persistent: Bool
    }

    @Published var visible = true
    @Published var isFullScreen = false
    @Published var diagnostics = false
    @Published var subtitleSearchOpen = false
    @Published var copiedDiagnostics = false
    @Published var hoveringControls = false
    @Published var hoveringTopBar = false
    @Published var activePopover: PopoverKind? = nil
    @Published var subtitleSlot: SubtitleSlot = .primary
    @Published var volumePopoverVisible = false
    @Published var seeking = false
    @Published var position = 0.0
    @Published var hud: TransientHUD? = nil
    @Published var preparingSeekDirection: PlaybackLogic.SeekDirection? = nil
    @Published var activeSeekFeedback: PlaybackLogic.SeekDirection? = nil
    @Published var seekPulsePhase = 0
    @Published var showRemainingTime: Bool = UserDefaults.standard.bool(forKey: "playerShowRemainingTime")
    var volumeButtonHovered = false
    var volumeSliderHovered = false
    var volumeDragging = false
    var lastHoverLocation: CGPoint?
    var volumeHideTask: Task<Void, Never>?
    var hide: Task<Void, Never>?
    var hudHideTask: Task<Void, Never>?
    var seekFeedbackTask: Task<Void, Never>?
    var seekAccumulator = PlaybackLogic.SeekHUDAccumulator()
    var rightHoldTask: Task<Void, Never>?
    var rightKeyHeld = false
    var rightKeyBoosted = false
    nonisolated(unsafe) var keyMonitor: Any?

    deinit {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    func installKeyMonitor(_ handler: @escaping @MainActor (NSEvent) -> Bool) {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
            nonisolated(unsafe) let localEvent = event
            let handled = MainActor.assumeIsolated {
                handler(localEvent)
            }
            return handled ? nil : event
        }
    }

    func removeKeyMonitor() {
        rightHoldTask?.cancel()
        rightHoldTask = nil
        hudHideTask?.cancel()
        hudHideTask = nil
        seekFeedbackTask?.cancel()
        seekFeedbackTask = nil
        preparingSeekDirection = nil
        activeSeekFeedback = nil
        seekPulsePhase = 0
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    func dismissIfIdle() {
        guard PlaybackLogic.OSDAutoHidePolicy.canAutoHide(
            seeking: seeking,
            volumeDragging: volumeDragging,
            hasActivePopover: activePopover != nil || subtitleSearchOpen
        ) else { return }
        hide?.cancel()
        hoveringControls = false
        hoveringTopBar = false
        volumeButtonHovered = false
        volumeSliderHovered = false
        volumeHideTask?.cancel()
        volumeHideTask = nil
        volumePopoverVisible = false
        visible = false
    }

    func handlePointerMoved(to location: CGPoint) {
        if let last = lastHoverLocation,
           abs(location.x - last.x) < 1.0 && abs(location.y - last.y) < 1.0 {
            return
        }
        lastHoverLocation = location
        reveal()
    }

    func handlePointerExited() {
        lastHoverLocation = nil
        if visible {
            rescheduleAutoHide()
        }
    }

    func setControlsHovered(_ hovering: Bool) {
        hoveringControls = hovering
        if hovering {
            reveal()
        } else if visible {
            rescheduleAutoHide()
        }
    }

    func setTopBarHovered(_ hovering: Bool) {
        hoveringTopBar = hovering
        if hovering {
            reveal()
        } else if visible {
            rescheduleAutoHide()
        }
    }

    func resetTransientChrome() {
        hoveringControls = false
        hoveringTopBar = false
        activePopover = nil
        subtitleSlot = .primary
        subtitleSearchOpen = false
        volumeButtonHovered = false
        volumeSliderHovered = false
        volumeDragging = false
        lastHoverLocation = nil
        volumeHideTask?.cancel()
        volumeHideTask = nil
        volumePopoverVisible = false
        seekFeedbackTask?.cancel()
        seekFeedbackTask = nil
        preparingSeekDirection = nil
        activeSeekFeedback = nil
        seekPulsePhase = 0
    }

    func showTransientHUD(icon: String, text: String, progress: Double? = nil, durationMs: Int = 650) {
        seekAccumulator.reset()
        hudHideTask?.cancel()
        let savedBoostHUD = rightKeyBoosted ? hud : nil
        hud = TransientHUD(icon: icon, text: text, progress: progress, persistent: false)
        hudHideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(durationMs))
            guard !Task.isCancelled, let self, self.hud?.persistent == false else { return }
            if self.rightKeyBoosted, let savedBoostHUD {
                self.hud = savedBoostHUD
            } else {
                self.hud = nil
            }
        }
    }

    func prepareSeek(_ direction: PlaybackLogic.SeekDirection) {
        if visible {
            preparingSeekDirection = direction
            rescheduleAutoHide()
        }
    }

    func triggerSeekFeedback(
        _ direction: PlaybackLogic.SeekDirection,
        delta: Double? = nil,
        revealControls: Bool = false
    ) {
        preparingSeekDirection = nil
        if revealControls || visible {
            activeSeekFeedback = direction
            seekPulsePhase = (seekPulsePhase == 1) ? 2 : 1
            if revealControls {
                reveal()
            } else {
                rescheduleAutoHide()
            }
            seekFeedbackTask?.cancel()
            seekFeedbackTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(240))
                guard !Task.isCancelled, let self else { return }
                self.activeSeekFeedback = nil
                self.seekPulsePhase = 0
            }
            return
        }

        // When the playback bar is hidden, keep keyboard skips unobtrusive: show a compact
        // transient HUD pill (+15s / -15s) without popping up the full bottom control bar.
        let step = delta ?? (direction == .forward ? PlaybackLogic.defaultSeekStep : -PlaybackLogic.defaultSeekStep)
        seekAccumulator.add(step)
        let icon = direction == .forward ? "goforward.15" : "gobackward.15"
        hudHideTask?.cancel()
        hud = TransientHUD(icon: icon, text: seekAccumulator.formattedLabel, progress: nil, persistent: false)
        hudHideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled, let self, self.hud?.persistent == false else { return }
            self.seekAccumulator.reset()
            self.hud = nil
        }
    }

    func showVolumeHUD(level: Double, muted: Bool) {
        let pct = Int(level.rounded())
        let icon: String
        let text: String
        let fraction: Double
        if muted || pct <= 0 {
            icon = "speaker.slash.fill"
            text = "已静音"
            fraction = 0
        } else {
            icon = pct < 50 ? "speaker.wave.1.fill" : "speaker.wave.2.fill"
            text = "\(pct)%"
            fraction = Double(pct) / 100.0
        }
        showTransientHUD(icon: icon, text: text, progress: fraction)
    }

    func handleRightArrowKeyDown(isRepeat: Bool, player: PlaybackSession) -> Bool {
        if rightKeyHeld || isRepeat {
            return true
        }
        rightKeyHeld = true
        rightKeyBoosted = false
        prepareSeek(.forward)
        rightHoldTask?.cancel()
        rightHoldTask = Task { [weak self, weak player] in
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled, let self, let player,
                  self.rightKeyHeld, player.isPresented,
                  !player.paused, !player.ended, player.failure == nil else { return }
            self.preparingSeekDirection = nil
            self.rightKeyBoosted = true
            player.beginSpeedBoost()
            self.hudHideTask?.cancel()
            self.seekAccumulator.reset()
            self.hud = TransientHUD(
                icon: "forward.fill",
                text: "\(player.playbackSpeed)× 快进中",
                progress: nil,
                persistent: true
            )
        }
        return true
    }

    func handleRightArrowKeyUp(player: PlaybackSession) -> Bool {
        guard rightKeyHeld else { return false }
        rightHoldTask?.cancel()
        rightHoldTask = nil
        rightKeyHeld = false
        preparingSeekDirection = nil
        if rightKeyBoosted {
            rightKeyBoosted = false
            player.endSpeedBoost()
            if hud?.persistent == true {
                hud = nil
            }
        } else {
            player.skip(PlaybackLogic.defaultSeekStep)
            triggerSeekFeedback(.forward, delta: PlaybackLogic.defaultSeekStep)
        }
        return true
    }

    func cancelRightKeyHold(player: PlaybackSession) {
        rightHoldTask?.cancel()
        rightHoldTask = nil
        rightKeyHeld = false
        preparingSeekDirection = nil
        if rightKeyBoosted || player.isSpeedBoosting {
            rightKeyBoosted = false
            player.endSpeedBoost()
            if hud?.persistent == true {
                hud = nil
            }
        }
    }

    func toggleTimeDisplayMode() {
        showRemainingTime.toggle()
        UserDefaults.standard.set(showRemainingTime, forKey: "playerShowRemainingTime")
    }

    func togglePopover(_ kind: PopoverKind) {
        let next: PopoverKind? = (activePopover == kind) ? nil : kind
        activePopover = next
        if next != .subtitles {
            subtitleSlot = .primary
        }
        if next != nil {
            diagnostics = false
            volumeHideTask?.cancel()
            volumeHideTask = nil
            volumePopoverVisible = false
        }
    }

    func setVolumeButtonHovered(_ hovering: Bool) {
        volumeButtonHovered = hovering
        updateVolumePopover()
        if visible { rescheduleAutoHide() }
    }

    func setVolumeSliderHovered(_ hovering: Bool) {
        volumeSliderHovered = hovering
        updateVolumePopover()
        if visible { rescheduleAutoHide() }
    }

    func setVolumeDragging(_ dragging: Bool) {
        volumeDragging = dragging
        updateVolumePopover()
        if visible { rescheduleAutoHide() }
    }

    func updateVolumePopover() {
        if activePopover != nil {
            volumeHideTask?.cancel()
            volumeHideTask = nil
            if volumePopoverVisible {
                volumePopoverVisible = false
            }
            return
        }
        if volumeButtonHovered || volumeSliderHovered || volumeDragging {
            volumeHideTask?.cancel()
            volumeHideTask = nil
            if !volumePopoverVisible {
                volumePopoverVisible = true
            }
        } else {
            volumeHideTask?.cancel()
            volumeHideTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled, let self,
                      !self.volumeButtonHovered, !self.volumeSliderHovered, !self.volumeDragging else { return }
                self.volumePopoverVisible = false
            }
        }
    }

    func reveal() {
        if !visible { visible = true }
        rescheduleAutoHide()
    }

    func rescheduleAutoHide() {
        hide?.cancel()
        let delayMs = PlaybackLogic.OSDAutoHidePolicy.hideDelayMs(
            hoveringControls: hoveringControls,
            hoveringTopBar: hoveringTopBar,
            volumePopoverVisible: volumePopoverVisible
        )
        hide = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled, let self,
                  PlaybackLogic.OSDAutoHidePolicy.canAutoHide(
                      seeking: self.seeking,
                      volumeDragging: self.volumeDragging,
                      hasActivePopover: self.activePopover != nil || self.subtitleSearchOpen
                  ) else { return }
            self.hoveringControls = false
            self.hoveringTopBar = false
            self.volumeButtonHovered = false
            self.volumeSliderHovered = false
            self.volumeHideTask?.cancel()
            self.volumeHideTask = nil
            self.volumePopoverVisible = false
            self.visible = false
        }
    }
}

@MainActor enum FilePicker {
    static func video() -> URL? { select(message: "选择本地视频文件") }
    static func subtitle() -> URL? { select(message: "选择字幕文件") }

    static func select(message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.message = message
        panel.canChooseDirectories = false
        return panel.runModal() == .OK ? panel.url : nil
    }
}
#endif

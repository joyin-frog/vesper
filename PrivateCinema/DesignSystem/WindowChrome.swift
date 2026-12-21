import SwiftUI

#if os(macOS)
import AppKit

/// Configures the host `NSWindow` for a full-size transparent `.unified` toolbar (52pt tall)
/// so macOS natively positions traffic-light buttons to match the active OS window radius and 26pt axis,
/// while still fading them cleanly when the full-window player OSD hides.
struct WindowChromeConfigurator: NSViewRepresentable {
    var syncTrigger: Bool = false
    var hideTrafficLights: Bool = false
    var appearanceMode: AppearanceMode = .dark

    func makeNSView(context: Context) -> WindowChromeHostView {
        let view = WindowChromeHostView()
        view.isPlayerActive = syncTrigger
        view.hideTrafficLights = hideTrafficLights
        view.appearanceMode = appearanceMode
        return view
    }

    func updateNSView(_ nsView: WindowChromeHostView, context: Context) {
        nsView.isPlayerActive = syncTrigger
        nsView.hideTrafficLights = hideTrafficLights
        nsView.appearanceMode = appearanceMode
        nsView.applyWindowChrome()
        DispatchQueue.main.async { [weak nsView] in
            nsView?.updateTrafficLightsVisibility()
        }
    }
}

final class WindowChromeHostView: NSView {
    var isPlayerActive: Bool = false
    var hideTrafficLights: Bool = false
    var appearanceMode: AppearanceMode = .dark
    private var lastHiddenState: Bool?
    private var configuredWindowID: ObjectIdentifier?
    private var unifiedToolbar: NSToolbar?
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeObservers()
        configuredWindowID = nil
        guard let window else { return }
        DispatchQueue.main.async { [weak self] in
            self?.applyWindowChrome()
        }
        let center = NotificationCenter.default
        let willEnterFS = center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.setFullScreenChrome(true)
            }
        }
        let didEnterFS = center.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.setFullScreenChrome(true)
            }
        }
        let didExitFS = center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.setFullScreenChrome(false)
            }
        }
        observers = [willEnterFS, didEnterFS, didExitFS]
    }

    private func setFullScreenChrome(_ fullScreen: Bool) {
        guard let window else { return }
        if fullScreen {
            if let existing = window.toolbar {
                unifiedToolbar = existing
                window.toolbar = nil
            }
            window.backgroundColor = .black
        } else {
            restoreUnifiedToolbar(on: window)
            updateWindowBackground(on: window)
            updateTrafficLightsVisibility()
        }
    }

    private func restoreUnifiedToolbar(on window: NSWindow) {
        if window.toolbar == nil {
            let toolbar = unifiedToolbar ?? {
                let created = NSToolbar(identifier: "VesperUnifiedChromeToolbar")
                created.displayMode = .iconOnly
                created.showsBaselineSeparator = false
                return created
            }()
            unifiedToolbar = toolbar
            window.toolbar = toolbar
        }
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
    }

    private func updateWindowBackground(on window: NSWindow) {
        let isFS = window.styleMask.contains(.fullScreen)
        if isFS || isPlayerActive {
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = .black
        } else {
            window.appearance = appearanceMode.nsAppearance
            window.backgroundColor = Cinema.adaptiveNSColor(
                dark: NSColor(red: 9/255, green: 10/255, blue: 13/255, alpha: 1),
                light: NSColor(red: 245/255, green: 246/255, blue: 248/255, alpha: 1)
            )
        }
    }

    func applyWindowChrome() {
        guard let window else { return }
        let windowID = ObjectIdentifier(window)
        let isFS = window.styleMask.contains(.fullScreen)
        if configuredWindowID != windowID {
            configuredWindowID = windowID
            if !window.styleMask.contains(.fullSizeContentView) {
                window.styleMask.insert(.fullSizeContentView)
            }
            if !isFS {
                restoreUnifiedToolbar(on: window)
            } else {
                window.toolbar = nil
            }
        }
        updateWindowBackground(on: window)
        updateTrafficLightsVisibility()
    }

    static func shouldHideTrafficLights(isPlayerActive: Bool, hideTrafficLights: Bool, isFullScreen: Bool) -> Bool {
        !isFullScreen && isPlayerActive && hideTrafficLights
    }

    func updateTrafficLightsVisibility() {
        guard let window, !window.styleMask.contains(.fullScreen) else { return }
        let shouldHide = Self.shouldHideTrafficLights(
            isPlayerActive: isPlayerActive,
            hideTrafficLights: hideTrafficLights,
            isFullScreen: false
        )
        guard lastHiddenState != shouldHide else { return }
        lastHiddenState = shouldHide
        let types: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        let buttons = types.compactMap { window.standardWindowButton($0) }
        let targetAlpha: CGFloat = shouldHide ? 0 : 1
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            for button in buttons {
                button.alphaValue = targetAlpha
                button.isEnabled = !shouldHide
            }
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                for button in buttons {
                    button.animator().alphaValue = targetAlpha
                    button.isEnabled = !shouldHide
                }
            }
        }
    }

    private func removeObservers() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}

/// Invisible drag region enabling native macOS window dragging on custom header areas.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        WindowDragView()
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class WindowDragView: NSView {
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            window?.performZoom(nil)
        } else {
            window?.performDrag(with: event)
        }
    }
}
#elseif os(iOS)
struct WindowChromeConfigurator: View {
    var syncTrigger: Bool = false
    var hideTrafficLights: Bool = false
    var appearanceMode: AppearanceMode = .dark

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct WindowDragArea: View {
    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
#endif

import AppKit
import SwiftUI

enum Cinema {
    // Obsidian Ambient Cinema v2 palette
    static let background = Color(red: 9/255, green: 10/255, blue: 13/255)      // #090A0D
    static let surface = Color(red: 19/255, green: 20/255, blue: 26/255)        // #13141A
    static let raised = Color(red: 26/255, green: 28/255, blue: 36/255)         // #1A1C24
    static let sidebar = Color(red: 13/255, green: 14/255, blue: 18/255)        // #0D0E12 · Unified Obsidian darkroom sidebar
    static let sidebarDivider = Color.white.opacity(0.065)
    static let text = Color(red: 246/255, green: 247/255, blue: 249/255)        // #F6F7F9
    static let secondary = Color(red: 160/255, green: 165/255, blue: 177/255)   // #A0A5B1
    static let muted = Color(red: 104/255, green: 110/255, blue: 125/255)       // #686E7D
    static let focusRing = Color(red: 214/255, green: 228/255, blue: 255/255)   // #D6E4FF
    static let accent = Color(red: 214/255, green: 228/255, blue: 255/255)      // Luminous focus/accent
    static let online = Color(red: 52/255, green: 211/255, blue: 153/255)       // #34D399 · Semantic online status
    static let amber = Color(red: 251/255, green: 196/255, blue: 109/255)       // #FBC46D · Semantic warning

    // Standard translucent dark-glass surface tokens
    static let toolbarFrosted = Color(red: 13/255, green: 15/255, blue: 20/255).opacity(0.78)
    static let hud = Color(red: 12/255, green: 14/255, blue: 18/255).opacity(0.84)       // #0C0E12 @0.84
    static let capsule = Color(red: 16/255, green: 18/255, blue: 24/255).opacity(0.82)   // #101218 @0.82
    static let popover = Color(red: 20/255, green: 22/255, blue: 29/255).opacity(0.95)   // #14161D @0.95

    // Standard alpha white tokens
    static let tonalFill = Color.white.opacity(0.06)
    static let tonalFillHover = Color.white.opacity(0.11)
    static let specularHighlight = Color.white.opacity(0.075)

    static let progressPlayed = Color.white.opacity(0.95)
    static let progressBuffered = Color.white.opacity(0.30)
    static let progressTrack = Color.white.opacity(0.15)

    // Standard border width tokens
    static let hairlineWidth: CGFloat = 0.75
    static let borderWidth: CGFloat = 1
    static let focusBorderWidth: CGFloat = 2

    // Docked cinema layout & standard radius tokens (6 / 9 / 12 / 14 / 16 / 18 / 22)
    static let sidebarMinWidth: CGFloat = 212
    static let sidebarMaxWidth: CGFloat = 264
    static let radiusXS: CGFloat = 6
    static let radiusSM: CGFloat = 9
    static let radiusMD: CGFloat = 12
    static let radiusLG: CGFloat = 14
    static let radiusXL: CGFloat = 16
    static let radiusOverlay: CGFloat = 18
    static let radiusModal: CGFloat = 22
    static let sidebarCardRadius: CGFloat = radiusSM
    static let cardRadius: CGFloat = radiusMD
    static let episodeStillRadius: CGFloat = radiusSM
    static let toolbarHeight: CGFloat = 52
    static let sidePadding: CGFloat = 28

    static func sidebarWidth(for windowWidth: CGFloat) -> CGFloat {
        guard windowWidth.isFinite, windowWidth > 0 else { return 224 }
        return round(min(max(windowWidth * 0.175, sidebarMinWidth), sidebarMaxWidth))
    }
}

@MainActor
final class HoverState: ObservableObject {
    @Published var active = false
}

struct BrowseScrollOffsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

struct BrowseScrollOffsetReader: View {
    let coordinateSpaceName: String

    var body: some View {
        GeometryReader { proxy in
            let offset = max(0, -proxy.frame(in: .named(coordinateSpaceName)).minY)
            Color.clear.preference(key: BrowseScrollOffsetKey.self, value: offset)
        }
        .frame(width: 1, height: 1)
        .opacity(0.001)
        .allowsHitTesting(false)
    }
}

/// Bridges an enclosing horizontal NSScrollView to completely suppress macOS legacy scrollbar troughs
/// (even when an external mouse is attached or "Show scroll bars: Always" is enabled) and enable
/// smooth animated page-stepping via Apple TV+ style ‹ › controls.
@MainActor
final class HorizontalShelfController: ObservableObject {
    @Published private(set) var canScrollLeft = false
    @Published private(set) var canScrollRight = false
    private weak var scrollView: NSScrollView?
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

    func attach(to scrollView: NSScrollView) {
        if self.scrollView === scrollView {
            enforceHiddenScroller(on: scrollView)
            refreshBounds()
            return
        }
        detach()
        self.scrollView = scrollView
        enforceHiddenScroller(on: scrollView)
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.postsFrameChangedNotifications = true
        let center = NotificationCenter.default
        let boundsToken = center.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: scrollView.contentView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshBounds() }
        }
        let frameToken = center.addObserver(
            forName: NSView.frameDidChangeNotification,
            object: scrollView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshBounds() }
        }
        var newObservers: [NSObjectProtocol] = [boundsToken, frameToken]
        if let doc = scrollView.documentView {
            doc.postsFrameChangedNotifications = true
            let docToken = center.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: doc,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshBounds() }
            }
            newObservers.append(docToken)
        }
        observers = newObservers
        DispatchQueue.main.async { [weak self] in
            self?.refreshBounds()
        }
    }

    func page(_ direction: CGFloat) {
        guard let scrollView, let doc = scrollView.documentView else { return }
        enforceHiddenScroller(on: scrollView)
        let visible = scrollView.contentView.bounds
        let maxX = max(doc.bounds.width - visible.width, 0)
        guard maxX > 1 else { return }
        let step = max(visible.width * 0.78, 320)
        let targetX = min(max(visible.origin.x + direction * step, 0), maxX)
        let targetPoint = NSPoint(x: round(targetX), y: visible.origin.y)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            scrollView.contentView.setBoundsOrigin(targetPoint)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            refreshBounds()
            return
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.30
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            scrollView.contentView.animator().setBoundsOrigin(targetPoint)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                self?.refreshBounds()
            }
        }
    }

    private func enforceHiddenScroller(on scrollView: NSScrollView) {
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.horizontalScroller?.isHidden = true
        scrollView.horizontalScroller?.alphaValue = 0
    }

    private func refreshBounds() {
        guard let scrollView, let doc = scrollView.documentView else { return }
        enforceHiddenScroller(on: scrollView)
        let visible = scrollView.contentView.bounds
        let maxX = max(doc.bounds.width - visible.width, 0)
        let left = visible.origin.x > 4
        let right = maxX > 4 && visible.origin.x < maxX - 4
        if canScrollLeft != left { canScrollLeft = left }
        if canScrollRight != right { canScrollRight = right }
    }

    private func detach() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        scrollView = nil
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}

struct HorizontalScrollBarHider: NSViewRepresentable {
    var controller: HorizontalShelfController? = nil

    func makeNSView(context: Context) -> HorizontalScrollProbeView {
        let view = HorizontalScrollProbeView()
        view.controller = controller
        return view
    }

    func updateNSView(_ nsView: HorizontalScrollProbeView, context: Context) {
        nsView.controller = controller
        nsView.bindEnclosingScrollView()
    }
}

final class HorizontalScrollProbeView: NSView {
    weak var controller: HorizontalShelfController?

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        scheduleBind()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        scheduleBind()
    }

    private func scheduleBind() {
        bindEnclosingScrollView()
        DispatchQueue.main.async { [weak self] in
            self?.bindEnclosingScrollView()
        }
    }

    func bindEnclosingScrollView() {
        var current: NSView? = superview
        while let view = current {
            if let scrollView = view as? NSScrollView {
                scrollView.hasHorizontalScroller = false
                scrollView.autohidesScrollers = true
                scrollView.scrollerStyle = .overlay
                scrollView.horizontalScroller?.isHidden = true
                scrollView.horizontalScroller?.alphaValue = 0
                controller?.attach(to: scrollView)
                return
            }
            current = view.superview
        }
    }
}

extension View {
    func hideHorizontalScrollBar(controller: HorizontalShelfController? = nil) -> some View {
        background(
            HorizontalScrollBarHider(controller: controller)
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)
        )
    }

    /// Apple TV / Infuse style edge-centered floating Obsidian glass chevrons.
    /// Hidden at rest; fades in on shelf hover only for directions with overflow.
    func shelfEdgeControls(
        controller: HorizontalShelfController,
        buttonOffsetY: CGFloat = 0,
        buttonSize: CGFloat = 40,
        edgeInset: CGFloat = 14,
        fadeColor: Color = Cinema.background
    ) -> some View {
        modifier(
            ShelfEdgeControlsModifier(
                controller: controller,
                buttonOffsetY: buttonOffsetY,
                buttonSize: buttonSize,
                edgeInset: edgeInset,
                fadeColor: fadeColor
            )
        )
    }
}

struct ShelfAllLink: View {
    let action: () -> Void
    @StateObject private var hover = HoverState()

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text("全部")
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.white.opacity(hover.active ? 0.92 : 0.56))
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hover.active = $0 }
    }
}

private struct ShelfEdgeControlsModifier: ViewModifier {
    @ObservedObject var controller: HorizontalShelfController
    var buttonOffsetY: CGFloat
    var buttonSize: CGFloat
    var edgeInset: CGFloat
    var fadeColor: Color

    @StateObject private var shelfHover = HoverState()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .leading) {
                LinearGradient(
                    colors: [fadeColor.opacity(0.92), fadeColor.opacity(0.45), .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: 60)
                .opacity(shelfHover.active && controller.canScrollLeft ? 1 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: shelfHover.active)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: controller.canScrollLeft)
                .allowsHitTesting(false)
            }
            .overlay(alignment: .trailing) {
                LinearGradient(
                    colors: [.clear, fadeColor.opacity(0.45), fadeColor.opacity(0.94)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: 64)
                .opacity(controller.canScrollRight ? (shelfHover.active ? 1.0 : 0.72) : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: shelfHover.active)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: controller.canScrollRight)
                .allowsHitTesting(false)
            }
            .overlay(alignment: .leading) {
                ShelfEdgeChevronButton(
                    direction: -1,
                    size: buttonSize,
                    visible: shelfHover.active && controller.canScrollLeft
                ) {
                    controller.page(-1)
                }
                .padding(.leading, edgeInset)
                .offset(y: buttonOffsetY)
            }
            .overlay(alignment: .trailing) {
                ShelfEdgeChevronButton(
                    direction: 1,
                    size: buttonSize,
                    visible: shelfHover.active && controller.canScrollRight
                ) {
                    controller.page(1)
                }
                .padding(.trailing, edgeInset)
                .offset(y: buttonOffsetY)
            }
            .onHover { shelfHover.active = $0 }
    }
}

private struct ShelfEdgeChevronButton: View {
    let direction: CGFloat
    let size: CGFloat
    let visible: Bool
    let action: () -> Void

    @StateObject private var hover = HoverState()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: round(size * 0.39), weight: .semibold))
                .foregroundStyle(Color.white.opacity(hover.active ? 0.98 : 0.88))
                .offset(x: direction < 0 ? -0.5 : 0.5)
                .frame(width: size, height: size)
                .background(.ultraThinMaterial, in: Circle())
                .background(
                    Cinema.sidebar.opacity(hover.active ? 0.78 : 0.58),
                    in: Circle()
                )
                .overlay {
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    .white.opacity(hover.active ? 0.34 : 0.20),
                                    .white.opacity(hover.active ? 0.12 : 0.06)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: Cinema.borderWidth
                        )
                        .allowsHitTesting(false)
                }
                .shadow(color: .black.opacity(0.55), radius: 16, y: 6)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(direction < 0 ? "向左翻页" : "向右翻页")
        .scaleEffect(visible ? (hover.active ? 1.07 : 1.0) : 0.88)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: visible)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hover.active)
        .onHover { hover.active = $0 }
    }
}

/// Configures the host NSWindow for a full-size transparent unified titlebar (52pt tall)
/// and locks macOS traffic-light buttons onto the unified 26pt vertical axis across Browse & Player.

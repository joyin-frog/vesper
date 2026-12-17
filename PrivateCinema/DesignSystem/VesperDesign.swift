import AppKit
import SwiftUI

enum AppearanceMode: String, Codable, CaseIterable, Hashable, Sendable {
    case system
    case light
    case dark

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "日间模式"
        case .dark: "夜间模式"
        }
    }

    var symbol: String {
        switch self {
        case .system: "desktopcomputer"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

enum Cinema {
    private static func adaptive(dark: NSColor, light: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }

    static func adaptiveNSColor(dark: NSColor, light: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }

    static func ink(_ opacity: Double) -> Color {
        adaptive(
            dark: NSColor.white.withAlphaComponent(opacity),
            light: NSColor.black.withAlphaComponent(opacity)
        )
    }

    static func cardBorder(_ opacity: Double) -> Color {
        adaptive(
            dark: NSColor.white.withAlphaComponent(opacity),
            light: NSColor.black.withAlphaComponent(min(opacity * 1.1, 0.22))
        )
    }

    // Always-dark obsidian tone for full-bleed movie backdrops & player overlays
    static let darkCanvas = Color(red: 9/255, green: 10/255, blue: 13/255)

    // Adaptive Obsidian / Daylight Cinema palette
    static let background = adaptive(
        dark: NSColor(red: 9/255, green: 10/255, blue: 13/255, alpha: 1),
        light: NSColor(red: 245/255, green: 246/255, blue: 248/255, alpha: 1)
    )
    static let surface = adaptive(
        dark: NSColor(red: 19/255, green: 20/255, blue: 26/255, alpha: 1),
        light: NSColor(red: 255/255, green: 255/255, blue: 255/255, alpha: 1)
    )
    static let raised = adaptive(
        dark: NSColor(red: 26/255, green: 28/255, blue: 36/255, alpha: 1),
        light: NSColor(red: 233/255, green: 236/255, blue: 242/255, alpha: 1)
    )
    static let sidebar = adaptive(
        dark: NSColor(red: 13/255, green: 14/255, blue: 18/255, alpha: 1),
        light: NSColor(red: 236/255, green: 238/255, blue: 243/255, alpha: 1)
    )
    static let sidebarDivider = adaptive(
        dark: NSColor.white.withAlphaComponent(0.065),
        light: NSColor.black.withAlphaComponent(0.08)
    )
    static let text = adaptive(
        dark: NSColor(red: 246/255, green: 247/255, blue: 249/255, alpha: 1),
        light: NSColor(red: 17/255, green: 19/255, blue: 24/255, alpha: 1)
    )
    static let secondary = adaptive(
        dark: NSColor(red: 160/255, green: 165/255, blue: 177/255, alpha: 1),
        light: NSColor(red: 88/255, green: 94/255, blue: 109/255, alpha: 1)
    )
    static let muted = adaptive(
        dark: NSColor(red: 104/255, green: 110/255, blue: 125/255, alpha: 1),
        light: NSColor(red: 132/255, green: 139/255, blue: 155/255, alpha: 1)
    )
    static let primaryFill = adaptive(
        dark: NSColor.white.withAlphaComponent(0.98),
        light: NSColor(red: 20/255, green: 22/255, blue: 29/255, alpha: 1)
    )
    static let primaryText = adaptive(
        dark: NSColor(red: 9/255, green: 10/255, blue: 13/255, alpha: 1),
        light: NSColor.white
    )
    static let focusRing = adaptive(
        dark: NSColor(red: 214/255, green: 228/255, blue: 255/255, alpha: 1),
        light: NSColor(red: 37/255, green: 99/255, blue: 235/255, alpha: 0.55)
    )
    static let accent = adaptive(
        dark: NSColor(red: 214/255, green: 228/255, blue: 255/255, alpha: 1),
        light: NSColor(red: 37/255, green: 99/255, blue: 235/255, alpha: 1)
    )
    static let online = adaptive(
        dark: NSColor(red: 52/255, green: 211/255, blue: 153/255, alpha: 1),
        light: NSColor(red: 4/255, green: 120/255, blue: 87/255, alpha: 1)
    )
    static let amber = adaptive(
        dark: NSColor(red: 251/255, green: 196/255, blue: 109/255, alpha: 1),
        light: NSColor(red: 180/255, green: 83/255, blue: 9/255, alpha: 1)
    )

    // Standard translucent glass surface tokens
    static let toolbarFrosted = adaptive(
        dark: NSColor(red: 13/255, green: 15/255, blue: 20/255, alpha: 0.78),
        light: NSColor(red: 245/255, green: 246/255, blue: 248/255, alpha: 0.82)
    )
    static let hud = Color(red: 12/255, green: 14/255, blue: 18/255).opacity(0.84)       // Always dark cinema HUD
    static let capsule = adaptive(
        dark: NSColor(red: 16/255, green: 18/255, blue: 24/255, alpha: 0.82),
        light: NSColor(red: 255/255, green: 255/255, blue: 255/255, alpha: 0.86)
    )
    static let popover = adaptive(
        dark: NSColor(red: 20/255, green: 22/255, blue: 29/255, alpha: 0.95),
        light: NSColor(red: 255/255, green: 255/255, blue: 255/255, alpha: 0.96)
    )

    // Standard adaptive alpha tokens
    static let tonalFill = adaptive(
        dark: NSColor.white.withAlphaComponent(0.06),
        light: NSColor.black.withAlphaComponent(0.05)
    )
    static let tonalFillHover = adaptive(
        dark: NSColor.white.withAlphaComponent(0.11),
        light: NSColor.black.withAlphaComponent(0.095)
    )
    static let specularHighlight = adaptive(
        dark: NSColor.white.withAlphaComponent(0.075),
        light: NSColor.black.withAlphaComponent(0.085)
    )

    static let progressPlayed = adaptive(
        dark: NSColor.white.withAlphaComponent(0.95),
        light: NSColor(red: 20/255, green: 22/255, blue: 29/255, alpha: 0.90)
    )
    static let progressBuffered = adaptive(
        dark: NSColor.white.withAlphaComponent(0.30),
        light: NSColor.black.withAlphaComponent(0.22)
    )
    static let progressTrack = adaptive(
        dark: NSColor.white.withAlphaComponent(0.15),
        light: NSColor.black.withAlphaComponent(0.10)
    )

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
    static let controlHeight: CGFloat = 30
    static let searchPillWidth: CGFloat = 210
    static let sidePadding: CGFloat = 28
    static let shelfVerticalPaddingTop: CGFloat = 12
    static let shelfVerticalPaddingBottom: CGFloat = 16
    static let cardHoverLift: CGFloat = 4
    static let heroScrimBottomOpacity: Double = 0.94

    struct CardShadowSpec: Equatable, Sendable {
        let opacity: Double
        let radius: CGFloat
        let y: CGFloat
    }

    static func showsShelfEdgeFade(isLight: Bool) -> Bool {
        !isLight
    }

    static func cardShadow(isLight: Bool, hovered: Bool) -> CardShadowSpec {
        if isLight {
            return CardShadowSpec(
                opacity: hovered ? 0.18 : 0.10,
                radius: hovered ? 10 : 6,
                y: hovered ? 5 : 3
            )
        }
        return CardShadowSpec(
            opacity: hovered ? 0.52 : 0.34,
            radius: hovered ? 16 : 10,
            y: hovered ? 8 : 5
        )
    }

    static func settingsContentWidth(for viewportWidth: CGFloat) -> CGFloat {
        guard viewportWidth.isFinite, viewportWidth > 0 else { return 780 }
        return max(min(viewportWidth - sidePadding * 2, 780), 320)
    }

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
        let styleToken = center.addObserver(
            forName: NSScroller.preferredScrollerStyleDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshBounds() }
        }
        var newObservers: [NSObjectProtocol] = [boundsToken, frameToken, styleToken]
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
            .foregroundStyle(Cinema.ink(hover.active ? 0.92 : 0.56))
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
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let showEdgeFade = Cinema.showsShelfEdgeFade(isLight: colorScheme == .light)
        content
            .overlay(alignment: .leading) {
                if showEdgeFade {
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
            }
            .overlay(alignment: .trailing) {
                if showEdgeFade {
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
            }
            .overlay(alignment: .leading) {
                if shelfHover.active && controller.canScrollLeft {
                    ShelfEdgeChevronButton(
                        direction: -1,
                        size: buttonSize,
                        visible: true
                    ) {
                        controller.page(-1)
                    }
                    .padding(.leading, edgeInset)
                    .offset(y: buttonOffsetY)
                    .transition(reduceMotion ? .identity : .opacity)
                }
            }
            .overlay(alignment: .trailing) {
                if shelfHover.active && controller.canScrollRight {
                    ShelfEdgeChevronButton(
                        direction: 1,
                        size: buttonSize,
                        visible: true
                    ) {
                        controller.page(1)
                    }
                    .padding(.trailing, edgeInset)
                    .offset(y: buttonOffsetY)
                    .transition(reduceMotion ? .identity : .opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: shelfHover.active)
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
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isLight = colorScheme == .light
        Button(action: action) {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: round(size * 0.39), weight: .semibold))
                .foregroundStyle(
                    isLight
                        ? Cinema.darkCanvas.opacity(hover.active ? 0.95 : 0.78)
                        : Cinema.ink(hover.active ? 0.98 : 0.85)
                )
                .offset(x: direction < 0 ? -0.5 : 0.5)
                .frame(width: size, height: size)
                .background {
                    if isLight {
                        Circle().fill(Color.white.opacity(hover.active ? 0.98 : 0.92))
                    } else {
                        Circle()
                            .fill(.ultraThinMaterial)
                            .overlay(Circle().fill(Cinema.capsule.opacity(hover.active ? 0.92 : 0.72)))
                    }
                }
                .overlay {
                    Circle()
                        .strokeBorder(
                            isLight
                                ? Color.black.opacity(hover.active ? 0.14 : 0.08)
                                : Color.white.opacity(hover.active ? 0.24 : 0.14),
                            lineWidth: Cinema.borderWidth
                        )
                        .allowsHitTesting(false)
                }
                .shadow(
                    color: .black.opacity(isLight ? 0.18 : 0.28),
                    radius: isLight ? 10 : 14,
                    y: isLight ? 3 : 5
                )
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

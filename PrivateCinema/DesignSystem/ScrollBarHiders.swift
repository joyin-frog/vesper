import AppKit
import SwiftUI

/// Forces an enclosing vertical NSScrollView into macOS `.overlay` scroller style even when
/// an external mouse is attached or System Settings enables "Show scroll bars: Always".
///
/// This removes the dedicated ~15pt right-edge legacy gutter and opaque track background so
/// pages remain full-bleed, while preserving the slim floating overlay scrollbar for visual
/// position feedback and direct dragging.
struct OverlayVerticalScrollBar: NSViewRepresentable {
    var knobStyle: NSScroller.KnobStyle = .default

    func makeNSView(context: Context) -> OverlayVerticalScrollProbeView {
        let view = OverlayVerticalScrollProbeView()
        view.knobStyle = knobStyle
        return view
    }

    func updateNSView(_ nsView: OverlayVerticalScrollProbeView, context: Context) {
        nsView.knobStyle = knobStyle
        nsView.bindEnclosingScrollView()
    }
}

final class OverlayVerticalScrollProbeView: NSView {
    var knobStyle: NSScroller.KnobStyle = .default
    private weak var observedScrollView: NSScrollView?
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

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
                attachObserversIfNeeded(to: scrollView)
                Self.enforceOverlayVerticalScroller(on: scrollView, knobStyle: knobStyle)
                return
            }
            current = view.superview
        }
    }

    private func attachObserversIfNeeded(to scrollView: NSScrollView) {
        guard observedScrollView !== scrollView else { return }
        detachObservers()
        observedScrollView = scrollView
        scrollView.postsFrameChangedNotifications = true
        scrollView.contentView.postsBoundsChangedNotifications = true

        let center = NotificationCenter.default
        let styleToken = center.addObserver(
            forName: NSScroller.preferredScrollerStyleDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let target = self.observedScrollView else { return }
                Self.enforceOverlayVerticalScroller(on: target, knobStyle: self.knobStyle)
            }
        }
        let frameToken = center.addObserver(
            forName: NSView.frameDidChangeNotification,
            object: scrollView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let target = self.observedScrollView else { return }
                Self.enforceOverlayVerticalScroller(on: target, knobStyle: self.knobStyle)
            }
        }
        let boundsToken = center.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: scrollView.contentView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let target = self.observedScrollView else { return }
                Self.enforceOverlayVerticalScroller(on: target, knobStyle: self.knobStyle)
            }
        }
        observers = [styleToken, frameToken, boundsToken]
    }

    static func enforceOverlayVerticalScroller(
        on scrollView: NSScrollView,
        knobStyle: NSScroller.KnobStyle = .default
    ) {
        var needsTile = false
        if scrollView.scrollerStyle != .overlay {
            scrollView.scrollerStyle = .overlay
            needsTile = true
        }
        if !scrollView.hasVerticalScroller {
            scrollView.hasVerticalScroller = true
            needsTile = true
        }
        if !scrollView.autohidesScrollers {
            scrollView.autohidesScrollers = true
        }
        if scrollView.scrollerKnobStyle != knobStyle {
            scrollView.scrollerKnobStyle = knobStyle
        }
        if scrollView.drawsBackground {
            scrollView.drawsBackground = false
        }
        if scrollView.contentView.drawsBackground {
            scrollView.contentView.drawsBackground = false
        }
        if let scroller = scrollView.verticalScroller, scroller.scrollerStyle != .overlay {
            scroller.scrollerStyle = .overlay
        }
        if needsTile {
            scrollView.tile()
        }
    }

    private func detachObservers() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        observedScrollView = nil
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}

extension View {
    /// Forces the enclosing vertical `ScrollView` into macOS floating `.overlay` scrollbar style
    /// with no reserved right-edge gutter and no opaque track background, while keeping the
    /// slim translucent scrollbar visible on scroll and draggable with a mouse.
    func overlayVerticalScrollBar(knobStyle: NSScroller.KnobStyle = .default) -> some View {
        background(
            OverlayVerticalScrollBar(knobStyle: knobStyle)
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)
        )
    }
}

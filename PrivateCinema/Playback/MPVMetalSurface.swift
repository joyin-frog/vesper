import Foundation
import Libmpv
import QuartzCore

#if os(macOS)
import AppKit
#endif

/// Custom CAMetalLayer implementing battle-tested MoltenVK fixes on macOS & iOS:
/// 1. Ignores MoltenVK's transient 1x1 drawableSize reset that causes flicker or stuck 1x1 output (mpv#13651).
/// 2. Forces `wantsExtendedDynamicRangeContent` updates onto the main thread so Apple displays activate XDR/EDR mode.
final class VesperMetalLayer: CAMetalLayer, @unchecked Sendable {
    var lockedDrawableSize: CGSize? {
        didSet {
            if let size = lockedDrawableSize, Int(size.width) > 1, Int(size.height) > 1 {
                super.drawableSize = size
            }
        }
    }

    var lockedBoundsSize: CGSize? {
        didSet {
            if let size = lockedBoundsSize, size.width > 1, size.height > 1 {
                super.bounds = CGRect(origin: .zero, size: size)
            }
        }
    }

    var lockedContentsScale: CGFloat? {
        didSet {
            if let scale = lockedContentsScale, scale >= 1 {
                super.contentsScale = scale
            }
        }
    }

    override var bounds: CGRect {
        get { super.bounds }
        set {
            if let locked = lockedBoundsSize {
                let target = CGRect(origin: .zero, size: locked)
                if super.bounds != target {
                    super.bounds = target
                }
                return
            }
            super.bounds = newValue
        }
    }

    override var contentsScale: CGFloat {
        get { super.contentsScale }
        set {
            if let locked = lockedContentsScale {
                if super.contentsScale != locked {
                    super.contentsScale = locked
                }
                return
            }
            super.contentsScale = newValue
        }
    }

    override var drawableSize: CGSize {
        get { super.drawableSize }
        set {
            if let locked = lockedDrawableSize {
                if super.drawableSize != locked {
                    super.drawableSize = locked
                }
                return
            }
            if Int(newValue.width) > 1 && Int(newValue.height) > 1 {
                super.drawableSize = newValue
            }
        }
    }

    #if os(macOS) || os(iOS)
    override var wantsExtendedDynamicRangeContent: Bool {
        get { super.wantsExtendedDynamicRangeContent }
        set {
            if Thread.isMainThread {
                super.wantsExtendedDynamicRangeContent = newValue
            } else {
                // Async hop avoids AB-BA deadlock when mpv's vo thread toggles EDR during main-thread shutdown.
                nonisolated(unsafe) let target = self
                DispatchQueue.main.async {
                    target.setSuperWantsEDR(newValue)
                }
            }
        }
    }

    private func setSuperWantsEDR(_ enabled: Bool) {
        super.wantsExtendedDynamicRangeContent = enabled
    }
    #endif
}

// MARK: - Shared Types & Pure Geometry Solver

extension MPVMetalSurface {
    struct TrackSnapshot: Sendable, Equatable {
        let id: String
        let type: String
        let title: String?
        let language: String?
        let codec: String?
        let channels: Int?
        let isDefault: Bool
        let isForced: Bool
        let isSDH: Bool
        let selected: Bool
        var secondarySelected: Bool = false
        let externalFilename: String?
    }

    struct Snapshot: Sendable {
        let loaded: Bool
        let videoReady: Bool
        let ended: Bool
        let failure: String?
        let paused: Bool
        let pausedForCache: Bool
        let seeking: Bool
        let seekRevision: UInt64
        let position: Double?
        let duration: Double?
        let cacheTime: Double?
        let cacheDuration: Double?
        let tracks: [TrackSnapshot]
        let chapters: [PlaybackLogic.Chapter]
        let diagnostics: DiagnosticSnapshot?
        let decoderDroppedFrames: String?
        let voDroppedFrames: String?
        let logMessages: [String]
    }

    struct DiagnosticSnapshot: Sendable {
        let hwdecCurrent: String?
        let videoCodec: String?
        let width: String?
        let height: String?
        let containerFPS: Double?
        let actualFPS: Double?
        let pixelFormat: String?
        let primaries: String?
        let gamma: String?
        let colorMatrix: String?
        let dolbyVisionProfile: Int?
        let hdrHintEnabled: Bool
        let sigPeak: Double?
        let audioCodec: String?
        let audioInChannels: String?
        let audioInRate: String?
        let audioOutputDriver: String?
        let audioOutChannels: String?
        let audioOutRate: String?
        let avSync: Double?
        let hasActiveTextSubtitle: Bool?
    }

    struct VideoLayout: Sendable, Equatable {
        let drawableWidth: Double
        let drawableHeight: Double
        let marginLeft: Double
        let marginRight: Double
        let marginTop: Double
        let marginBottom: Double
        let aspect: Double?
    }

    struct LayerPlacement: Sendable, Equatable {
        let position: CGPoint
        let scaleX: CGFloat
        let scaleY: CGFloat
    }

    /// Pure geometry solver computing `metalLayer.position` and `metalLayer.transform` scale
    /// so the active movie picture (excluding mpv's internal letterbox/pillarbox margins) is always
    /// strictly centered inside `containerSize` while `metalLayer.bounds` stays immutable.
    nonisolated static func computeLayerPlacement(
        containerSize: CGSize,
        layerBoundsSize: CGSize,
        drawableSize: CGSize,
        layout: VideoLayout?,
        fillsContainer: Bool = false,
        yAxisFlipped: Bool = false
    ) -> LayerPlacement {
        let containerW = Double(containerSize.width)
        let containerH = Double(containerSize.height)
        let boundsW = Double(layerBoundsSize.width)
        let boundsH = Double(layerBoundsSize.height)
        guard containerW > 1, containerH > 1, boundsW > 1, boundsH > 1 else {
            return LayerPlacement(
                position: CGPoint(x: containerW * 0.5, y: containerH * 0.5),
                scaleX: 1,
                scaleY: 1
            )
        }

        let dw = (layout?.drawableWidth ?? 0) > 1 ? layout!.drawableWidth : Double(drawableSize.width)
        let dh = (layout?.drawableHeight ?? 0) > 1 ? layout!.drawableHeight : Double(drawableSize.height)
        guard dw > 1, dh > 1 else {
            return LayerPlacement(
                position: CGPoint(x: containerW * 0.5, y: containerH * 0.5),
                scaleX: 1,
                scaleY: 1
            )
        }

        var ml = max(layout?.marginLeft ?? 0, 0)
        var mr = max(layout?.marginRight ?? 0, 0)
        var mt = max(layout?.marginTop ?? 0, 0)
        var mb = max(layout?.marginBottom ?? 0, 0)
        var videoW = dw - ml - mr
        var videoH = dh - mt - mb

        if videoW <= 1 || videoH <= 1 || (ml == 0 && mr == 0 && mt == 0 && mb == 0) {
            if let aspect = layout?.aspect, aspect.isFinite, aspect > 0.1 {
                let drawableAspect = dw / dh
                if abs(drawableAspect - aspect) > 0.005 {
                    if drawableAspect > aspect {
                        videoH = dh
                        videoW = dh * aspect
                    } else {
                        videoW = dw
                        videoH = dw / aspect
                    }
                    ml = (dw - videoW) * 0.5
                    mr = ml
                    mt = (dh - videoH) * 0.5
                    mb = mt
                } else {
                    videoW = dw
                    videoH = dh
                }
            } else {
                videoW = dw
                videoH = dh
                ml = 0
                mr = 0
                mt = 0
                mb = 0
            }
        }

        let pixelToContainer = fillsContainer
            ? max(containerW / videoW, containerH / videoH)
            : min(containerW / videoW, containerH / videoH)
        let visualW = dw * pixelToContainer
        let visualH = dh * pixelToContainer
        let scaleX = visualW / boundsW
        let scaleY = visualH / boundsH

        // Active video center offset from layer center (bottom-up AppKit vs top-down UIKit).
        let dx = ((ml + videoW * 0.5) - dw * 0.5) * pixelToContainer
        let verticalMargin = yAxisFlipped ? mt : mb
        let dy = ((verticalMargin + videoH * 0.5) - dh * 0.5) * pixelToContainer
        let position = CGPoint(x: containerW * 0.5 - dx, y: containerH * 0.5 - dy)
        return LayerPlacement(position: position, scaleX: scaleX, scaleY: scaleY)
    }

    static var disabledLayerActions: [String: CAAction] {
        [
            "frame": NSNull(),
            "bounds": NSNull(),
            "position": NSNull(),
            "transform": NSNull(),
            "sublayerTransform": NSNull(),
            "contentsScale": NSNull(),
            "hidden": NSNull()
        ]
    }
}

#if os(macOS)
/// Native Metal/MoltenVK (`vo=gpu-next`, `gpu-context=moltenvk`, `libplacebo`, `libdovi`) video surface.
/// All `libmpv` commands, property reads, and event loops execute on a dedicated background serial queue,
/// keeping the macOS MainActor 100% unblocked even during high-bitrate network stalls or seeks.
final class MPVMetalSurface: NSView {
    private let hostLayer = CALayer()
    private let metalLayer = VesperMetalLayer()
    private let engine: MPVEngine
    private var fixedLogicalSize: CGSize = CGSize(width: 1280, height: 720)
    private var fixedBackingScale: CGFloat = 2.0
    private var videoLayout: VideoLayout?
    private var useMarginsPreference = false
    private(set) var effectiveMarginBehavior = SubtitleRenderConfig.EffectiveMarginBehavior(
        useMargins: false,
        extraMarginY: 0,
        maxSafePosition: SubtitleRenderConfig.maxPosition
    )
    private var onVideoReady: (@MainActor () -> Void)?
    private var onMarginBehaviorChanged: (@MainActor (SubtitleRenderConfig.EffectiveMarginBehavior) -> Void)?
    nonisolated(unsafe) private var windowObservers: [NSObjectProtocol] = []
    nonisolated(unsafe) private var screenObserver: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
        let safeRect = (frameRect.width > 1 && frameRect.height > 1)
            ? frameRect
            : NSRect(x: 0, y: 0, width: 1280, height: 720)
        let rawPtr = Int64(bitPattern: UInt64(UInt(bitPattern: Unmanaged.passUnretained(metalLayer).toOpaque())))
        self.engine = MPVEngine(metalLayerPointer: rawPtr)
        super.init(frame: safeRect)
        configureMetalLayer(for: safeRect)
        bindEngineCallbacks()
        observeScreenParameters()
    }

    required init?(coder: NSCoder) {
        let rawPtr = Int64(bitPattern: UInt64(UInt(bitPattern: Unmanaged.passUnretained(metalLayer).toOpaque())))
        self.engine = MPVEngine(metalLayerPointer: rawPtr)
        super.init(coder: coder)
        configureMetalLayer(for: bounds.width > 1 ? bounds : NSRect(x: 0, y: 0, width: 1280, height: 720))
        bindEngineCallbacks()
        observeScreenParameters()
    }

    deinit {
        for observer in windowObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
        // Guarantee libmpv / MoltenVK finishes tearing down BEFORE `metalLayer` is deallocated.
        engine.shutdown()
    }

    override func makeBackingLayer() -> CALayer {
        hostLayer
    }

    func setVideoReadyHandler(_ handler: @escaping @MainActor () -> Void) {
        onVideoReady = handler
    }

    func setMarginBehaviorHandler(_ handler: @escaping @MainActor (SubtitleRenderConfig.EffectiveMarginBehavior) -> Void) {
        onMarginBehaviorChanged = handler
    }

    private func bindEngineCallbacks() {
        engine.setVideoLayoutHandler { [weak self] layout in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.videoLayout != layout {
                    self.videoLayout = layout
                    self.syncMetalLayerGeometry()
                }
            }
        }
        engine.setVideoReadyHandler { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.onVideoReady?()
            }
        }
    }

    private func observeScreenParameters() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.pushCurrentDisplayCapability()
            }
        }
    }

    private func pushCurrentDisplayCapability() {
        engine.updateDisplayCapability(displayCapability)
    }

    private func configureMetalLayer(for rect: NSRect) {
        let screen = NSScreen.main
        let scale = max(screen?.backingScaleFactor ?? 2.0, 1.0)
        let initialDrawable = Self.preferredBackingDrawableSize(for: screen)
        let logicalSize = CGSize(
            width: initialDrawable.width / scale,
            height: initialDrawable.height / scale
        )
        fixedBackingScale = scale
        fixedLogicalSize = logicalSize

        let noAnimations = Self.disabledLayerActions

        hostLayer.frame = CGRect(origin: .zero, size: rect.size)
        hostLayer.backgroundColor = NSColor.black.cgColor
        hostLayer.isOpaque = true
        hostLayer.masksToBounds = true
        hostLayer.actions = noAnimations

        // MoltenVK derives VkSurfaceCapabilitiesKHR.currentExtent from `metalLayer.bounds.size * contentsScale`,
        // while MPVKit's context_moltenvk.m only syncs `vo->dwidth/dheight` once in `moltenvk_reconfig`
        // (its `moltenvk_control` returns VO_NOTIMPL). Therefore `metalLayer.bounds`, `contentsScale`,
        // and `drawableSize` MUST remain immutable for the lifetime of the surface, and all window
        // resizing/centering is performed via `metalLayer.position` + `metalLayer.transform`.
        metalLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        metalLayer.lockedBoundsSize = logicalSize
        metalLayer.lockedContentsScale = scale
        metalLayer.lockedDrawableSize = initialDrawable
        metalLayer.framebufferOnly = true
        metalLayer.isOpaque = true
        metalLayer.contentsGravity = .resize
        metalLayer.minificationFilter = .trilinear
        metalLayer.magnificationFilter = .linear
        metalLayer.backgroundColor = NSColor.black.cgColor
        metalLayer.isHidden = true
        metalLayer.actions = noAnimations

        hostLayer.addSublayer(metalLayer)
        layer = hostLayer
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize

        syncMetalLayerGeometry(explicitSize: rect.size)
    }

    private static func preferredBackingDrawableSize(for screen: NSScreen?) -> CGSize {
        let scale = max(screen?.backingScaleFactor ?? 2.0, 1.0)
        let screenSize = screen?.frame.size ?? CGSize(width: 1440, height: 900)
        var width = round(screenSize.width * scale)
        var height = round(screenSize.height * scale)
        if width < 1920 || height < 1080 {
            let up = max(1920 / max(width, 1), 1080 / max(height, 1))
            width = round(width * up)
            height = round(height * up)
        }
        let maxW: CGFloat = 3840
        let maxH: CGFloat = 2160
        if width > maxW || height > maxH {
            let down = min(maxW / width, maxH / height)
            width = round(width * down)
            height = round(height * down)
        }
        // Keep exact integer logical bounds by snapping pixel dimensions to multiples of backing scale.
        let step = max(round(scale), 1)
        width = max(round(width / step) * step, 2)
        height = max(round(height / step) * step, 2)
        return CGSize(width: width, height: height)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        syncMetalLayerGeometry(explicitSize: newSize)
    }

    override func setBoundsSize(_ newSize: NSSize) {
        super.setBoundsSize(newSize)
        syncMetalLayerGeometry(explicitSize: newSize)
    }

    override func layout() {
        super.layout()
        syncMetalLayerGeometry()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        syncMetalLayerGeometry()
        pushCurrentDisplayCapability()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for observer in windowObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        windowObservers.removeAll()
        if let window {
            let names: [Notification.Name] = [
                NSWindow.didResizeNotification,
                NSWindow.didEndLiveResizeNotification,
                NSWindow.didEnterFullScreenNotification,
                NSWindow.didExitFullScreenNotification,
                NSWindow.didChangeScreenNotification
            ]
            windowObservers = names.map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.syncMetalLayerGeometry()
                        self?.pushCurrentDisplayCapability()
                    }
                }
            }
        }
        syncMetalLayerGeometry()
        pushCurrentDisplayCapability()
    }

    func syncMetalLayerGeometry(explicitSize: CGSize? = nil) {
        let size = explicitSize ?? bounds.size
        guard size.width > 1, size.height > 1 else { return }
        syncEffectiveMarginBehavior(containerSize: size)
        let placement = Self.computeLayerPlacement(
            containerSize: size,
            layerBoundsSize: fixedLogicalSize,
            drawableSize: metalLayer.drawableSize,
            layout: videoLayout
        )
        let frame = CGRect(origin: .zero, size: size)
        let transform = CATransform3DMakeScale(placement.scaleX, placement.scaleY, 1)
        guard hostLayer.frame != frame || metalLayer.position != placement.position ||
                !CATransform3DEqualToTransform(metalLayer.transform, transform) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hostLayer.frame = frame
        // NEVER mutate `metalLayer.bounds`, `metalLayer.frame`, or `metalLayer.contentsScale` here!
        // Only update `position` + `transform` so MoltenVK's VkSurfaceCapabilitiesKHR.currentExtent
        // stays locked 1:1 to `mpv`'s `vo->dwidth × vo->dheight`.
        metalLayer.position = placement.position
        metalLayer.transform = transform
        CATransaction.commit()
    }

    private func syncEffectiveMarginBehavior(containerSize: CGSize) {
        let next = SubtitleRenderConfig.resolveEffectiveMarginBehavior(
            useMarginsPreference: useMarginsPreference,
            containerSize: containerSize,
            drawableSize: metalLayer.drawableSize,
            layout: videoLayout,
            fillsViewport: false
        )
        if effectiveMarginBehavior != next {
            effectiveMarginBehavior = next
            engine.updateSafeMarginBehavior(next)
            onMarginBehaviorChanged?(next)
        }
    }

    // MARK: - Main-Thread Display Capabilities (Honest EDR Reporting)

    var renderBackendDescription: String {
        "Metal / MoltenVK (gpu-next · libplacebo · libdovi)"
    }

    var displayPotentialEDRHeadroom: Double {
        let screen = window?.screen ?? NSScreen.main
        return Double(screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 0)
    }

    var displayCurrentEDRHeadroom: Double {
        let screen = window?.screen ?? NSScreen.main
        return Double(screen?.maximumExtendedDynamicRangeColorComponentValue ?? 0)
    }

    var displayCapability: ColorPipeline.DisplayCapability {
        ColorPipeline.DisplayCapability(
            potentialEDRHeadroom: displayPotentialEDRHeadroom,
            currentEDRHeadroom: displayCurrentEDRHeadroom
        )
    }

    var isMetalEDRActive: Bool {
        metalLayer.wantsExtendedDynamicRangeContent
    }

    // MARK: - Async Engine Commands (Never Block Main Thread)

    func prewarmEngine() {
        engine.prewarm(displayCapability: displayCapability)
    }

    func configureInitialPreferences(
        hdrPassthrough: Bool,
        dolbyVisionMode: ColorPipeline.DolbyVisionMode,
        bufferMB: Int,
        volume: Double,
        muted: Bool,
        subtitleParams: SubtitleRenderConfig.Parameters
    ) {
        useMarginsPreference = subtitleParams.useMarginsInLetterbox
        syncEffectiveMarginBehavior(containerSize: bounds.size)
        engine.configureInitialPreferences(
            hdrPassthrough: hdrPassthrough,
            dolbyVisionMode: dolbyVisionMode,
            displayCapability: displayCapability,
            bufferMB: bufferMB,
            volume: volume,
            muted: muted,
            subtitleParams: subtitleParams
        )
    }

    func setHDRPassthroughPreference(_ enabled: Bool) {
        engine.setHDRPassthroughPreference(enabled)
    }

    func setDolbyVisionMode(_ mode: ColorPipeline.DolbyVisionMode) {
        engine.setDolbyVisionMode(mode)
    }

    func updateSubtitleRenderParameters(_ params: SubtitleRenderConfig.Parameters) {
        if useMarginsPreference != params.useMarginsInLetterbox {
            useMarginsPreference = params.useMarginsInLetterbox
            syncEffectiveMarginBehavior(containerSize: bounds.size)
        }
        engine.updateSubtitleRenderParameters(params)
    }

    func updateSubtitlePositionOnly(_ params: SubtitleRenderConfig.Parameters) {
        engine.updateSubtitlePositionOnly(params)
    }

    func setVideoLayerVisible(_ visible: Bool) {
        let shouldHide = !visible
        guard metalLayer.isHidden != shouldHide else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.isHidden = shouldHide
        CATransaction.commit()
    }

    func load(
        url: URL,
        authorization: String?,
        proxyURL: String?,
        position: Double,
        sourceColorHint: ColorPipeline.SourceColorHint = .unknown
    ) {
        videoLayout = nil
        setVideoLayerVisible(false)
        engine.load(
            url: url,
            authorization: authorization,
            proxyURL: proxyURL,
            position: position,
            sourceColorHint: sourceColorHint,
            displayCapability: displayCapability
        )
    }

    func seek(
        to target: Double,
        durationHint: Double,
        intent: PlaybackTuning.SeekIntent,
        revision: UInt64
    ) {
        engine.seek(to: target, durationHint: durationHint, intent: intent, revision: revision)
    }

    func screenshot(to file: URL, completion: @escaping @Sendable (Bool) -> Void) {
        engine.screenshot(to: file, completion: completion)
    }

    func dispatchCommand(_ arguments: [String]) {
        if arguments.first == "stop" {
            videoLayout = nil
            setVideoLayerVisible(false)
        }
        engine.dispatchCommand(arguments)
    }

    func setBufferMB(_ bufferMB: Int) {
        engine.setBufferMB(bufferMB)
    }

    func selectExternalSubtitle(
        path: String,
        title: String,
        language: String?,
        select: Bool = true,
        completion: @escaping @Sendable (Bool) -> Void
    ) {
        engine.selectExternalSubtitle(path: path, title: title, language: language, select: select, completion: completion)
    }

    func selectSecondaryExternalSubtitle(
        path: String,
        title: String,
        language: String?,
        completion: @escaping @Sendable (Bool) -> Void
    ) {
        engine.selectSecondaryExternalSubtitle(path: path, title: title, language: language, completion: completion)
    }

    func mountMergedBilingualSubtitle(
        path: String,
        replacing oldPath: String?,
        title: String,
        completion: @escaping @Sendable (Bool) -> Void
    ) {
        engine.mountMergedBilingualSubtitle(path: path, replacing: oldPath, title: title, completion: completion)
    }

    func removeExternalSubtitle(path: String) {
        engine.removeExternalSubtitle(path: path)
    }

    func fetchSnapshot(completion: @escaping @Sendable (Snapshot) -> Void) {
        engine.fetchSnapshot(completion: completion)
    }

    func shutdown() {
        engine.shutdown()
    }
}
#endif

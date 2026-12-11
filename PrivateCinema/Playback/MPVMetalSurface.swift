import AppKit
import Foundation
import Libmpv
import QuartzCore

/// Custom CAMetalLayer implementing both battle-tested macOS MoltenVK fixes:
/// 1. Ignores MoltenVK's transient 1x1 drawableSize reset that causes flicker or stuck 1x1 output (mpv#13651).
/// 2. Forces `wantsExtendedDynamicRangeContent` updates onto the main thread so macOS actually activates XDR/EDR mode.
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
}

/// Native Metal/MoltenVK (`vo=gpu-next`, `gpu-context=moltenvk`, `libplacebo`, `libdovi`) video surface.
/// All `libmpv` commands, property reads, and event loops execute on a dedicated background serial queue,
/// keeping the macOS MainActor 100% unblocked even during high-bitrate network stalls or seeks.
final class MPVMetalSurface: NSView {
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
        let externalFilename: String?
    }

    struct Snapshot: Sendable {
        let loaded: Bool
        let videoReady: Bool
        let ended: Bool
        let failure: String?
        let paused: Bool
        let pausedForCache: Bool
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

    private let hostLayer = CALayer()
    private let metalLayer = VesperMetalLayer()
    private let engine: MPVEngine
    private var fixedLogicalSize: CGSize = CGSize(width: 1280, height: 720)
    private var fixedBackingScale: CGFloat = 2.0
    private var videoLayout: VideoLayout?
    nonisolated(unsafe) private var windowObservers: [NSObjectProtocol] = []

    override init(frame frameRect: NSRect) {
        let safeRect = (frameRect.width > 1 && frameRect.height > 1)
            ? frameRect
            : NSRect(x: 0, y: 0, width: 1280, height: 720)
        let rawPtr = Int64(bitPattern: UInt64(UInt(bitPattern: Unmanaged.passUnretained(metalLayer).toOpaque())))
        self.engine = MPVEngine(metalLayerPointer: rawPtr)
        super.init(frame: safeRect)
        configureMetalLayer(for: safeRect)
        bindEngineCallbacks()
    }

    required init?(coder: NSCoder) {
        let rawPtr = Int64(bitPattern: UInt64(UInt(bitPattern: Unmanaged.passUnretained(metalLayer).toOpaque())))
        self.engine = MPVEngine(metalLayerPointer: rawPtr)
        super.init(coder: coder)
        configureMetalLayer(for: bounds.width > 1 ? bounds : NSRect(x: 0, y: 0, width: 1280, height: 720))
        bindEngineCallbacks()
    }

    deinit {
        for observer in windowObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        // Guarantee libmpv / MoltenVK finishes tearing down BEFORE `metalLayer` is deallocated.
        engine.shutdown()
    }

    override func makeBackingLayer() -> CALayer {
        hostLayer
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

        let noAnimations: [String: CAAction] = [
            "frame": NSNull(),
            "bounds": NSNull(),
            "position": NSNull(),
            "transform": NSNull(),
            "sublayerTransform": NSNull(),
            "contentsScale": NSNull(),
            "hidden": NSNull()
        ]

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

    /// Pure geometry solver computing `metalLayer.position` and `metalLayer.transform` scale
    /// so the active movie picture (excluding mpv's internal letterbox/pillarbox margins) is always
    /// strictly centered inside `containerSize` while `metalLayer.bounds` stays immutable.
    nonisolated static func computeLayerPlacement(
        containerSize: CGSize,
        layerBoundsSize: CGSize,
        drawableSize: CGSize,
        layout: VideoLayout?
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

        let pixelToContainer = min(containerW / videoW, containerH / videoH)
        let visualW = dw * pixelToContainer
        let visualH = dh * pixelToContainer
        let scaleX = visualW / boundsW
        let scaleY = visualH / boundsH

        // Active video center offset from layer center in bottom-up AppKit coordinates.
        let dx = ((ml + videoW * 0.5) - dw * 0.5) * pixelToContainer
        let dy = ((mb + videoH * 0.5) - dh * 0.5) * pixelToContainer
        let position = CGPoint(x: containerW * 0.5 - dx, y: containerH * 0.5 - dy)
        return LayerPlacement(position: position, scaleX: scaleX, scaleY: scaleY)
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
                NSWindow.didExitFullScreenNotification
            ]
            windowObservers = names.map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.syncMetalLayerGeometry()
                    }
                }
            }
        }
        syncMetalLayerGeometry()
    }

    func syncMetalLayerGeometry(explicitSize: CGSize? = nil) {
        let size = explicitSize ?? bounds.size
        guard size.width > 1, size.height > 1 else { return }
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

    // MARK: - Main-Thread Display Capabilities (Honest EDR Reporting)

    var renderBackendDescription: String {
        "Metal / MoltenVK (gpu-next · libplacebo)"
    }

    var displayPotentialEDRHeadroom: Double {
        let screen = window?.screen ?? NSScreen.main
        return Double(screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 0)
    }

    var displayCurrentEDRHeadroom: Double {
        let screen = window?.screen ?? NSScreen.main
        return Double(screen?.maximumExtendedDynamicRangeColorComponentValue ?? 0)
    }

    var isMetalEDRActive: Bool {
        metalLayer.wantsExtendedDynamicRangeContent
    }

    // MARK: - Async Engine Commands (Never Block Main Thread)

    func configureInitialPreferences(
        hdrPassthrough: Bool,
        bufferMB: Int,
        volume: Double,
        muted: Bool,
        subtitleScale: Double
    ) {
        engine.configureInitialPreferences(
            hdrPassthrough: hdrPassthrough,
            bufferMB: bufferMB,
            volume: volume,
            muted: muted,
            subtitleScale: subtitleScale
        )
    }

    func setHDRPassthroughPreference(_ enabled: Bool) {
        engine.setHDRPassthroughPreference(enabled)
    }

    func setVideoLayerVisible(_ visible: Bool) {
        let shouldHide = !visible
        guard metalLayer.isHidden != shouldHide else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.isHidden = shouldHide
        CATransaction.commit()
    }

    func load(url: URL, authorization: String?, proxyURL: String?, position: Double) {
        videoLayout = nil
        setVideoLayerVisible(false)
        engine.load(url: url, authorization: authorization, proxyURL: proxyURL, position: position)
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

    func selectExternalSubtitle(path: String, title: String, language: String?,
                                completion: @escaping @Sendable (Bool) -> Void) {
        engine.selectExternalSubtitle(path: path, title: title, language: language, completion: completion)
    }

    func fetchSnapshot(completion: @escaping @Sendable (Snapshot) -> Void) {
        engine.fetchSnapshot(completion: completion)
    }

    func shutdown() {
        engine.shutdown()
    }
}

// MARK: - Dedicated Background Serial MPV Engine (Zero Main-Thread Locking)

private final class MPVEngine: @unchecked Sendable {
    private static let textSubtitleCodecs: Set<String> = [
        "ass", "ssa", "subrip", "srt", "webvtt", "mov_text", "text", "sami", "microdvd", "ttml", "eia_608"
    ]
    private final class WakeupBridge: @unchecked Sendable {
        weak var engine: MPVEngine?
        init(_ engine: MPVEngine) { self.engine = engine }
    }

    private static let queueKey = DispatchSpecificKey<UUID>()
    private let queueID = UUID()
    private let queue = DispatchQueue(label: "vesper.mpv.engine", qos: .userInitiated)
    private let metalLayerRawPointer: Int64

    // All mutable fields below are accessed exclusively on `queue`
    private var mpv: OpaquePointer?
    private var wakeupBridge: WakeupBridge?
    private var initializedHDRPassthrough = true
    private var desiredHDRPassthrough = true
    private var desiredBufferMB = 512
    private var desiredVolume = 100.0
    private var desiredMuted = false
    private var desiredSubScale = 1.0
    private var desiredSubPosition = "100"
    private var desiredSubFont = "PingFang SC"
    private var desiredSubOverride = "no"
    private var transition = PlaybackLogic.LoadTransitionState()
    private var endedState = false
    private var failureState: String?
    private var logBuffer: [String] = []
    private enum ObservedProperty: UInt64 {
        case tracks = 1
        case layout
    }

    private var cachedTracks: [MPVMetalSurface.TrackSnapshot]?
    private var lastDiagnosticsRead: ContinuousClock.Instant?
    private var cachedChapters: [PlaybackLogic.Chapter] = []
    private var chaptersLoaded = false
    private var onVideoLayoutChanged: (@Sendable (MPVMetalSurface.VideoLayout?) -> Void)?
    private var lastReportedLayout: MPVMetalSurface.VideoLayout?

    init(metalLayerPointer: Int64) {
        self.metalLayerRawPointer = metalLayerPointer
        queue.setSpecific(key: Self.queueKey, value: queueID)
    }

    func setVideoLayoutHandler(_ handler: @escaping @Sendable (MPVMetalSurface.VideoLayout?) -> Void) {
        queue.async { [weak self] in
            self?.onVideoLayoutChanged = handler
        }
    }

    deinit {
        shutdown()
    }

    func configureInitialPreferences(
        hdrPassthrough: Bool,
        bufferMB: Int,
        volume: Double,
        muted: Bool,
        subtitleScale: Double
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            self.desiredHDRPassthrough = hdrPassthrough
            self.desiredBufferMB = bufferMB
            self.desiredVolume = volume
            self.desiredMuted = muted
            self.desiredSubScale = subtitleScale
            if self.mpv != nil {
                self.applyBufferOptions(bufferMB)
            }
        }
    }

    func setHDRPassthroughPreference(_ enabled: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            // Per MPVKit/mpv: never mutate `target-colorspace-hint` mid-playback; apply cleanly on next mpv init.
            self.desiredHDRPassthrough = enabled
        }
    }

    func load(url: URL, authorization: String?, proxyURL: String?, position: Double) {
        queue.async { [weak self] in
            guard let self else { return }
            if self.mpv != nil && self.initializedHDRPassthrough != self.desiredHDRPassthrough {
                self.teardownMPV()
            }
            guard self.ensureMPVInitialized() else { return }

            self.discardPendingEvents()
            self.transition.beginLoad()
            self.endedState = false
            self.failureState = nil
            self.cachedTracks = nil
            self.lastDiagnosticsRead = nil
            self.cachedChapters = []
            self.chaptersLoaded = false
            self.reportVideoLayout(nil)

            self.setHTTPHeaders(authorization)
            self.setPropertyString("http-proxy", proxyURL ?? "")
            self.setPropertyString("volume", String(self.desiredVolume))
            self.setPropertyString("mute", self.desiredMuted ? "yes" : "no")
            self.setPropertyString("sub-scale", String(self.desiredSubScale))
            self.setPropertyString("sub-ass-override", self.desiredSubOverride)
            self.setPropertyString("sub-pos", self.desiredSubPosition)
            self.setPropertyString("sub-font", self.desiredSubFont)
            self.applyBufferOptions(self.desiredBufferMB)
            self.setPropertyString("pause", "no")

            let startArg = String(format: "start=%.3f", max(position, 0))
            let location = url.isFileURL ? url.path : url.absoluteString
            let status = self.runCommand(["loadfile", location, "replace", "-1", startArg])
            if status < 0, let err = mpv_error_string(status) {
                self.transition.reset()
                self.failureState = String(cString: err)
            }
        }
    }

    func dispatchCommand(_ arguments: [String]) {
        guard !arguments.isEmpty else { return }
        queue.async { [weak self] in
            guard let self else { return }
            if arguments.count >= 3, arguments[0] == "set" {
                switch arguments[1] {
                case "volume":
                    if let val = Double(arguments[2]) { self.desiredVolume = val }
                case "mute":
                    self.desiredMuted = arguments[2] == "yes"
                case "sub-scale":
                    if let val = Double(arguments[2]) { self.desiredSubScale = val }
                case "sub-pos":
                    self.desiredSubPosition = arguments[2]
                case "sub-font":
                    self.desiredSubFont = arguments[2]
                case "sub-ass-override":
                    self.desiredSubOverride = arguments[2]
                default:
                    break
                }
            }
            guard self.mpv != nil else { return }
            if arguments.first == "stop" {
                self.transition.reset()
                self.endedState = false
                self.cachedTracks = nil
                self.lastDiagnosticsRead = nil
                self.cachedChapters = []
                self.chaptersLoaded = false
                self.reportVideoLayout(nil)
            }
            _ = self.runCommand(arguments)
        }
    }

    func setBufferMB(_ bufferMB: Int) {
        queue.async { [weak self] in
            guard let self else { return }
            self.desiredBufferMB = bufferMB
            if self.mpv != nil {
                self.applyBufferOptions(bufferMB)
            }
        }
    }

    func selectExternalSubtitle(path: String, title: String, language: String?,
                                completion: @escaping @Sendable (Bool) -> Void) {
        queue.async { [weak self] in
            guard let self, self.mpv != nil else {
                completion(false)
                return
            }
            let count = Int(self.getPropertyString("track-list/count") ?? "") ?? 0
            for idx in 0..<count {
                let base = "track-list/\(idx)/"
                if self.getPropertyString(base + "type") == "sub",
                   self.getPropertyString(base + "external-filename") == path,
                   let sid = self.getPropertyString(base + "id") {
                    completion(self.runCommand(["set", "sid", sid]) >= 0)
                    return
                }
            }
            completion(self.runCommand(["sub-add", path, "select", title, language ?? ""]) >= 0)
        }
    }

    func fetchSnapshot(completion: @escaping @Sendable (MPVMetalSurface.Snapshot) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            self.drainEvents()
            let logs = self.logBuffer
            self.logBuffer.removeAll(keepingCapacity: true)

            let playingFile = self.transition.fileLoaded && !self.endedState && self.failureState == nil
            let pausedForCache = playingFile && self.getPropertyString("paused-for-cache") == "yes"
            let position = playingFile ? self.getPropertyString("time-pos").flatMap(Double.init) : nil
            if playingFile && !self.transition.videoReady {
                let hasVideoTrack = self.getPropertyString("vid") != "no"
                    && (self.getPropertyString("current-tracks/video/id") != nil || self.getPropertyString("video-params/w") != nil)
                let voConfigured = self.getPropertyString("vo-configured") == "yes"
                let seeking = self.getPropertyString("seeking") == "yes"
                let coreIdle = self.getPropertyString("core-idle") == "yes"
                let becameReady = self.transition.evaluateVideoReady(
                    hasVideoTrack: hasVideoTrack,
                    voConfigured: voConfigured,
                    seeking: seeking,
                    pausedForCache: pausedForCache,
                    coreIdle: coreIdle,
                    position: position,
                    nowSeconds: ProcessInfo.processInfo.systemUptime
                )
                if becameReady {
                    self.refreshVideoLayout()
                }
            }

            var diagnostics: MPVMetalSurface.DiagnosticSnapshot?
            if playingFile {
                if self.cachedTracks == nil {
                    self.cachedTracks = self.readTracks()
                }
                if !self.chaptersLoaded {
                    self.chaptersLoaded = true
                    self.cachedChapters = self.readChapters()
                }
                let now = ContinuousClock.now
                if self.lastDiagnosticsRead.map({ $0.duration(to: now) >= .seconds(1) }) ?? true {
                    diagnostics = self.readDiagnostics(pausedForCache: pausedForCache)
                    self.lastDiagnosticsRead = now
                }
            }

            completion(MPVMetalSurface.Snapshot(
                loaded: self.transition.fileLoaded,
                videoReady: self.transition.videoReady,
                ended: self.endedState,
                failure: self.failureState,
                paused: !playingFile || self.getPropertyString("pause") == "yes",
                pausedForCache: pausedForCache,
                position: position,
                duration: playingFile ? self.getPropertyString("duration").flatMap(Double.init) : nil,
                cacheTime: playingFile ? self.getPropertyString("demuxer-cache-time").flatMap(Double.init) : nil,
                cacheDuration: playingFile ? self.getPropertyString("demuxer-cache-duration").flatMap(Double.init) : nil,
                tracks: self.cachedTracks ?? [],
                chapters: self.cachedChapters,
                diagnostics: diagnostics,
                decoderDroppedFrames: playingFile ? self.getPropertyString("decoder-frame-drop-count") : nil,
                voDroppedFrames: playingFile ? self.getPropertyString("frame-drop-count") : nil,
                logMessages: logs
            ))
        }
    }

    private func readTracks() -> [MPVMetalSurface.TrackSnapshot] {
        let count = Int(getPropertyString("track-list/count") ?? "") ?? 0
        var tracks: [MPVMetalSurface.TrackSnapshot] = []
        tracks.reserveCapacity(count)
        for index in 0..<count {
            let base = "track-list/\(index)/"
            guard let type = getPropertyString(base + "type"), type == "audio" || type == "sub",
                  let id = getPropertyString(base + "id") else { continue }
            tracks.append(MPVMetalSurface.TrackSnapshot(
                id: id,
                type: type,
                title: getPropertyString(base + "title"),
                language: getPropertyString(base + "lang"),
                codec: getPropertyString(base + "codec"),
                channels: getPropertyString(base + "demux-channel-count").flatMap(Int.init),
                isDefault: getPropertyString(base + "default") == "yes",
                isForced: getPropertyString(base + "forced") == "yes",
                isSDH: getPropertyString(base + "hearing-impaired") == "yes",
                selected: getPropertyString(base + "selected") == "yes",
                externalFilename: getPropertyString(base + "external-filename")
            ))
        }
        return tracks
    }

    private func readDiagnostics(pausedForCache: Bool) -> MPVMetalSurface.DiagnosticSnapshot {
        let activeCodec = cachedTracks?.first { $0.type == "sub" && $0.selected }?.codec
        let hasActiveTextSubtitle = activeCodec.map(Self.textSubtitleCodecs.contains) == true && transition.videoReady && !pausedForCache
            ? !(getPropertyString("sub-text") ?? "").isEmpty : nil
        return MPVMetalSurface.DiagnosticSnapshot(
            hwdecCurrent: getPropertyString("hwdec-current"),
            videoCodec: getPropertyString("video-codec"),
            width: getPropertyString("video-params/w"),
            height: getPropertyString("video-params/h"),
            containerFPS: getPropertyString("container-fps").flatMap(Double.init),
            actualFPS: getPropertyString("estimated-vf-fps").flatMap(Double.init),
            pixelFormat: getPropertyString("video-params/pixelformat"),
            primaries: getPropertyString("video-params/primaries"),
            gamma: getPropertyString("video-params/gamma"),
            sigPeak: getPropertyString("video-params/sig-peak").flatMap(Double.init),
            audioCodec: getPropertyString("audio-codec-name"),
            audioInChannels: getPropertyString("audio-params/channels")
                ?? getPropertyString("audio-params/channel-count").map { "\($0)ch" },
            audioInRate: getPropertyString("audio-params/samplerate"),
            audioOutputDriver: getPropertyString("current-ao"),
            audioOutChannels: getPropertyString("audio-out-params/channels")
                ?? getPropertyString("audio-out-params/channel-count").map { "\($0)ch" },
            audioOutRate: getPropertyString("audio-out-params/samplerate"),
            avSync: getPropertyString("avsync").flatMap(Double.init),
            hasActiveTextSubtitle: hasActiveTextSubtitle
        )
    }

    func shutdown() {
        if DispatchQueue.getSpecific(key: Self.queueKey) == queueID {
            teardownMPV()
        } else {
            queue.sync {
                teardownMPV()
            }
        }
    }

    // MARK: - Private Engine Queue Implementation

    private func ensureMPVInitialized() -> Bool {
        if mpv != nil { return true }
        guard let handle = mpv_create() else {
            failureState = "无法创建 libmpv 播放引擎。"
            return false
        }

        // Bind embedded CAMetalLayer pointer as window ID (`wid`) for MoltenVK gpu-next.
        var wid = metalLayerRawPointer
        mpv_set_option(handle, "wid", MPV_FORMAT_INT64, &wid)

        // Modern Metal/MoltenVK + libplacebo + libdovi pipeline
        mpv_set_option_string(handle, "config", "no")
        mpv_set_option_string(handle, "vo", "gpu-next")
        mpv_set_option_string(handle, "gpu-api", "vulkan")
        mpv_set_option_string(handle, "gpu-context", "moltenvk")

        // Hardware decode: zero-copy VideoToolbox with automatic CPU fallback (Hi10P, etc.)
        mpv_set_option_string(handle, "hwdec", "videotoolbox")
        mpv_set_option_string(handle, "hwdec-software-fallback", "yes")

        // HDR / EDR + Dolby Vision reshaping (set once at init, never mutated at runtime)
        initializedHDRPassthrough = desiredHDRPassthrough
        mpv_set_option_string(handle, "target-colorspace-hint", desiredHDRPassthrough ? "yes" : "no")
        mpv_set_option_string(handle, "tone-mapping", "auto")
        mpv_set_option_string(handle, "hdr-compute-peak", "auto")

        // ProMotion 120Hz VSync stability + lock original movie aspect ratio + lossless audio + pitch preservation
        mpv_set_option_string(handle, "video-sync", "audio")
        mpv_set_option_string(handle, "keepaspect", "yes")
        mpv_set_option_string(handle, "panscan", "0")
        // mpv 0.41.0 can leave a CoreAudio listener registered after AO init fails
        // (mpv-player/mpv#18383). Use only AVFoundation until the bundled libmpv has the fix.
        mpv_set_option_string(handle, "ao", "avfoundation")
        mpv_set_option_string(handle, "audio-channels", "auto-safe")
        mpv_set_option_string(handle, "audio-pitch-correction", "yes")

        // Subtitles: preserve ASS embedded fonts & original styling + fast macOS CJK fallback.
        // Keep subtitles inside the active movie picture so aspect-fit layer centering never clips them.
        mpv_set_option_string(handle, "embeddedfonts", "yes")
        mpv_set_option_string(handle, "sub-ass-override", "no")
        mpv_set_option_string(handle, "sub-use-margins", "no")
        mpv_set_option_string(handle, "sub-ass-force-margins", "no")
        mpv_set_option_string(handle, "sub-font", "PingFang SC")
        mpv_set_option_string(handle, "sub-auto", "exact")
        mpv_set_option_string(handle, "slang", "chi,zho,zh,eng,en")

        // Smooth RAM playback buffer + accurate seeking + redirect-safe streaming
        mpv_set_option_string(handle, "cache", "yes")
        mpv_set_option_string(handle, "demuxer-readahead-secs", "60")
        mpv_set_option_string(handle, "hr-seek", "yes")
        mpv_set_option_string(handle, "hr-seek-framedrop", "yes")
        mpv_set_option_string(handle, "keep-open", "no")
        mpv_set_option_string(handle, "input-default-bindings", "no")
        mpv_set_option_string(handle, "osc", "no")
        mpv_set_option_string(handle, "ytdl", "no")
        mpv_set_option_string(handle, "network-timeout", "15")
        mpv_set_option_string(handle, "tls-verify", "yes")
        mpv_set_option_string(handle, "stream-lavf-o", "max_redirects=0,reconnect=1,reconnect_on_network_error=1,reconnect_streamed=1,reconnect_delay_max=4,reconnect_max_retries=2")

        mpv_request_log_messages(handle, "warn")

        let initStatus = mpv_initialize(handle)
        if initStatus < 0 {
            let reason = mpv_error_string(initStatus).map { String(cString: $0) } ?? "code \(initStatus)"
            mpv_terminate_destroy(handle)
            failureState = "无法初始化 Metal 播放引擎（\(reason)）。"
            return false
        }

        let bridge = WakeupBridge(self)
        wakeupBridge = bridge
        let rawCtx = Unmanaged.passUnretained(bridge).toOpaque()
        mpv_set_wakeup_callback(handle, { ctx in
            guard let ctx else { return }
            let bridge = Unmanaged<WakeupBridge>.fromOpaque(ctx).takeUnretainedValue()
            guard let engine = bridge.engine else { return }
            engine.queue.async { [weak engine] in
                engine?.drainEvents()
            }
        }, rawCtx)

        for property in ["track-list", "aid", "sid"] {
            mpv_observe_property(handle, ObservedProperty.tracks.rawValue, property, MPV_FORMAT_NONE)
        }
        mpv_observe_property(handle, ObservedProperty.layout.rawValue, "osd-dimensions", MPV_FORMAT_NONE)

        mpv = handle
        applyBufferOptions(desiredBufferMB)
        return true
    }

    private func teardownMPV() {
        guard let handle = mpv else { return }
        mpv_set_wakeup_callback(handle, nil, nil)
        mpv = nil
        mpv_terminate_destroy(handle)
        wakeupBridge = nil
        transition.reset()
        endedState = false
        cachedTracks = nil
        lastDiagnosticsRead = nil
        cachedChapters = []
        chaptersLoaded = false
        reportVideoLayout(nil)
    }

    private func applyBufferOptions(_ bufferMB: Int) {
        let clamped = max(bufferMB, 64)
        let backMB = max(clamped / 4, 32)
        setPropertyString("demuxer-max-bytes", "\(clamped)MiB")
        setPropertyString("demuxer-max-back-bytes", "\(backMB)MiB")
    }

    private func setHTTPHeaders(_ authorization: String?) {
        guard let mpv else { return }
        if let authorization, !authorization.isEmpty {
            let line = "Authorization: \(authorization)"
            line.withCString { cstr in
                var entry = mpv_node()
                entry.format = MPV_FORMAT_STRING
                entry.u.string = UnsafeMutablePointer(mutating: cstr)
                withUnsafeMutablePointer(to: &entry) { entryPtr in
                    var list = mpv_node_list(num: 1, values: entryPtr, keys: nil)
                    withUnsafeMutablePointer(to: &list) { listPtr in
                        var root = mpv_node()
                        root.format = MPV_FORMAT_NODE_ARRAY
                        root.u.list = listPtr
                        mpv_set_property(mpv, "http-header-fields", MPV_FORMAT_NODE, &root)
                    }
                }
            }
        } else {
            var list = mpv_node_list(num: 0, values: nil, keys: nil)
            withUnsafeMutablePointer(to: &list) { listPtr in
                var root = mpv_node()
                root.format = MPV_FORMAT_NODE_ARRAY
                root.u.list = listPtr
                mpv_set_property(mpv, "http-header-fields", MPV_FORMAT_NODE, &root)
            }
        }
    }

    private func setPropertyString(_ name: String, _ value: String) {
        guard let mpv else { return }
        mpv_set_property_string(mpv, name, value)
    }

    private func getPropertyString(_ name: String) -> String? {
        guard let mpv, let raw = mpv_get_property_string(mpv, name) else { return nil }
        defer { mpv_free(raw) }
        return String(cString: raw)
    }

    @discardableResult
    private func runCommand(_ arguments: [String]) -> Int32 {
        guard let mpv, !arguments.isEmpty else { return 0 }
        var cStrings: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) }
        cStrings.append(nil)
        defer {
            for ptr in cStrings where ptr != nil {
                free(ptr)
            }
        }
        return cStrings.withUnsafeMutableBufferPointer { buf in
            let constPtr = UnsafeMutableRawPointer(buf.baseAddress)?.assumingMemoryBound(to: UnsafePointer<CChar>?.self)
            return mpv_command(mpv, constPtr)
        }
    }

    private func discardPendingEvents() {
        guard let mpv else { return }
        while true {
            guard let event = mpv_wait_event(mpv, 0) else { break }
            if event.pointee.event_id == MPV_EVENT_NONE { break }
            if event.pointee.event_id == MPV_EVENT_SHUTDOWN {
                teardownMPV()
                return
            }
        }
    }

    private func drainEvents() {
        guard let mpv else { return }
        while true {
            guard let event = mpv_wait_event(mpv, 0) else { break }
            let id = event.pointee.event_id
            if id == MPV_EVENT_NONE { break }
            switch id {
            case MPV_EVENT_LOG_MESSAGE:
                if let data = event.pointee.data {
                    let msg = data.assumingMemoryBound(to: mpv_event_log_message.self).pointee
                    let prefix = msg.prefix.map { String(cString: $0) } ?? "mpv"
                    let level = msg.level.map { String(cString: $0) } ?? "warn"
                    let text = (msg.text.map { String(cString: $0) } ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty && logBuffer.count < 128 {
                        logBuffer.append("[\(prefix)/\(level)] \(text)")
                    }
                }
            case MPV_EVENT_START_FILE:
                let entryID = event.pointee.data?
                    .assumingMemoryBound(to: mpv_event_start_file.self).pointee.playlist_entry_id ?? 0
                transition.handleStartFile(playlistEntryID: entryID)
            case MPV_EVENT_FILE_LOADED:
                if transition.handleFileLoaded() {
                    cachedTracks = nil
                    chaptersLoaded = false
                    lastDiagnosticsRead = nil
                    refreshVideoLayout()
                }
            case MPV_EVENT_VIDEO_RECONFIG:
                if transition.handleVideoReconfig() {
                    lastDiagnosticsRead = nil
                    refreshVideoLayout()
                }
            case MPV_EVENT_AUDIO_RECONFIG:
                if !transition.awaitingStartFile {
                    lastDiagnosticsRead = nil
                }
            case MPV_EVENT_PROPERTY_CHANGE:
                switch ObservedProperty(rawValue: event.pointee.reply_userdata) {
                case .tracks:
                    if !transition.awaitingStartFile {
                        cachedTracks = nil
                        lastDiagnosticsRead = nil
                    }
                case .layout:
                    if transition.fileLoaded { refreshVideoLayout() }
                case nil:
                    break
                }
            case MPV_EVENT_PLAYBACK_RESTART:
                if transition.handlePlaybackRestart() {
                    refreshVideoLayout()
                }
            case MPV_EVENT_END_FILE:
                if let data = event.pointee.data {
                    let end = data.assumingMemoryBound(to: mpv_event_end_file.self).pointee
                    guard transition.matchesActiveFile(playlistEntryID: end.playlist_entry_id) else { break }
                    if end.reason == MPV_END_FILE_REASON_EOF {
                        endedState = true
                    } else if end.reason == MPV_END_FILE_REASON_ERROR {
                        failureState = mpv_error_string(end.error).map { String(cString: $0) } ?? "播放失败"
                    }
                }
            case MPV_EVENT_SHUTDOWN:
                teardownMPV()
                return
            default:
                break
            }
        }
    }

    private func refreshVideoLayout() {
        guard mpv != nil else { return }
        let w = getPropertyString("osd-dimensions/w").flatMap(Double.init)
            ?? getPropertyString("osd-width").flatMap(Double.init)
            ?? 0
        let h = getPropertyString("osd-dimensions/h").flatMap(Double.init)
            ?? getPropertyString("osd-height").flatMap(Double.init)
            ?? 0
        let aspect = getPropertyString("video-out-params/aspect").flatMap(Double.init)
            ?? getPropertyString("video-params/aspect").flatMap(Double.init)
        let hasValidAspect = aspect.map { $0 > 0.1 } ?? false
        guard (w > 1 && h > 1) || hasValidAspect else {
            return
        }
        let ml = getPropertyString("osd-dimensions/ml").flatMap(Double.init) ?? 0
        let mr = getPropertyString("osd-dimensions/mr").flatMap(Double.init) ?? 0
        let mt = getPropertyString("osd-dimensions/mt").flatMap(Double.init) ?? 0
        let mb = getPropertyString("osd-dimensions/mb").flatMap(Double.init) ?? 0
        let layout = MPVMetalSurface.VideoLayout(
            drawableWidth: w,
            drawableHeight: h,
            marginLeft: ml,
            marginRight: mr,
            marginTop: mt,
            marginBottom: mb,
            aspect: aspect
        )
        reportVideoLayout(layout)
    }

    private func reportVideoLayout(_ layout: MPVMetalSurface.VideoLayout?) {
        guard layout != lastReportedLayout else { return }
        lastReportedLayout = layout
        onVideoLayoutChanged?(layout)
    }

    private func readChapters() -> [PlaybackLogic.Chapter] {
        let count = Int(getPropertyString("chapter-list/count") ?? "") ?? 0
        guard count > 0 else { return [] }
        var output: [PlaybackLogic.Chapter] = []
        output.reserveCapacity(count)
        for index in 0..<count {
            guard let start = getPropertyString("chapter-list/\(index)/time").flatMap(Double.init),
                  start.isFinite, start >= 0 else { continue }
            let rawTitle = getPropertyString("chapter-list/\(index)/title")?.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = (rawTitle.flatMap { $0.isEmpty ? nil : $0 }) ?? "章节 \(index + 1)"
            output.append(PlaybackLogic.Chapter(index: index, title: title, startTime: start))
        }
        return output
    }
}

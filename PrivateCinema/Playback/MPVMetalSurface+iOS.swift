#if os(iOS)
import Foundation
import Libmpv
import QuartzCore
import UIKit

/// Native iOS/iPadOS Metal/MoltenVK (`vo=gpu-next`, `gpu-context=moltenvk`, `libplacebo`, `libdovi`) video surface.
/// Uses an immutable backing `VesperMetalLayer` sublayer positioned via `CATransform3D` so portrait/landscape
/// rotations and iPad Split View resizing never hit MPVKit's `context_moltenvk` `VO_NOTIMPL` resize bug.
final class MPVMetalSurface: UIView {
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
    nonisolated(unsafe) private var lifecycleObservers: [NSObjectProtocol] = []

    var fillsViewport: Bool = false {
        didSet {
            if fillsViewport != oldValue {
                syncMetalLayerGeometry()
            }
        }
    }

    override init(frame: CGRect) {
        let safeRect = (frame.width > 1 && frame.height > 1)
            ? frame
            : CGRect(x: 0, y: 0, width: 1280, height: 720)
        let rawPtr = Int64(bitPattern: UInt64(UInt(bitPattern: Unmanaged.passUnretained(metalLayer).toOpaque())))
        self.engine = MPVEngine(metalLayerPointer: rawPtr)
        super.init(frame: safeRect)
        configureMetalLayer(for: safeRect)
        bindEngineCallbacks()
        observeApplicationLifecycle()
    }

    required init?(coder: NSCoder) {
        let rawPtr = Int64(bitPattern: UInt64(UInt(bitPattern: Unmanaged.passUnretained(metalLayer).toOpaque())))
        self.engine = MPVEngine(metalLayerPointer: rawPtr)
        super.init(coder: coder)
        let initialRect = bounds.width > 1 ? bounds : CGRect(x: 0, y: 0, width: 1280, height: 720)
        configureMetalLayer(for: initialRect)
        bindEngineCallbacks()
        observeApplicationLifecycle()
    }

    deinit {
        for observer in lifecycleObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        // Guarantee libmpv / MoltenVK finishes tearing down BEFORE `metalLayer` is deallocated.
        engine.shutdown()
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

    private func observeApplicationLifecycle() {
        let center = NotificationCenter.default
        let becameActive = center.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleForegroundResume()
            }
        }
        let willEnterForeground = center.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleForegroundResume()
            }
        }
        let willResignActive = center.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.pushCurrentDisplayCapability()
            }
        }
        let didEnterBackground = center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                // iOS terminates apps submitting Metal command buffers in the background;
                // disabling video output also prevents a black frame on foreground resume.
                self?.engine.setBackgroundVideoSuspended(true)
            }
        }
        lifecycleObservers = [becameActive, willEnterForeground, willResignActive, didEnterBackground]
    }

    private func handleForegroundResume() {
        engine.setBackgroundVideoSuspended(false)
        syncMetalLayerGeometry()
        pushCurrentDisplayCapability()
    }

    private func currentScreen() -> UIScreen? {
        if let screen = window?.windowScene?.screen {
            return screen
        }
        return UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.screen }
            .first
    }

    private func pushCurrentDisplayCapability() {
        engine.updateDisplayCapability(displayCapability)
    }

    private func configureMetalLayer(for rect: CGRect) {
        let screen = currentScreen()
        let scale = max(screen?.scale ?? 3.0, 1.0)
        let initialDrawable = Self.preferredBackingDrawableSize(for: screen)
        let logicalSize = CGSize(
            width: initialDrawable.width / scale,
            height: initialDrawable.height / scale
        )
        fixedBackingScale = scale
        fixedLogicalSize = logicalSize

        let noAnimations = Self.disabledLayerActions

        backgroundColor = .black
        isOpaque = true
        clipsToBounds = true
        layer.backgroundColor = UIColor.black.cgColor
        layer.isOpaque = true
        layer.masksToBounds = true
        layer.actions = noAnimations

        metalLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        metalLayer.lockedBoundsSize = logicalSize
        metalLayer.lockedContentsScale = scale
        metalLayer.lockedDrawableSize = initialDrawable
        metalLayer.framebufferOnly = true
        metalLayer.isOpaque = true
        metalLayer.contentsGravity = .resize
        metalLayer.minificationFilter = .trilinear
        metalLayer.magnificationFilter = .linear
        metalLayer.backgroundColor = UIColor.black.cgColor
        metalLayer.isHidden = true
        metalLayer.actions = noAnimations

        layer.addSublayer(metalLayer)
        syncMetalLayerGeometry(explicitSize: rect.size)
    }

    private static func preferredBackingDrawableSize(for screen: UIScreen?) -> CGSize {
        let scale = max(screen?.scale ?? 3.0, 1.0)
        let rawSize = screen?.bounds.size ?? CGSize(width: 844, height: 390)
        // Always orient the immutable backing drawable in landscape (longer edge horizontal)
        // so fullscreen landscape video gets native 1:1 sharpness on iPhone & iPad.
        let landscapeW = max(rawSize.width, rawSize.height)
        let landscapeH = min(rawSize.width, rawSize.height)
        var width = round(landscapeW * scale)
        var height = round(landscapeH * scale)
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
        let step = max(round(scale), 1)
        width = max(round(width / step) * step, 2)
        height = max(round(height / step) * step, 2)
        return CGSize(width: width, height: height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        syncMetalLayerGeometry()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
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
            layout: videoLayout,
            fillsContainer: fillsViewport,
            yAxisFlipped: true
        )
        let transform = CATransform3DMakeScale(placement.scaleX, placement.scaleY, 1)
        guard metalLayer.position != placement.position ||
                !CATransform3DEqualToTransform(metalLayer.transform, transform) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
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
            fillsViewport: fillsViewport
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
        Double(currentScreen()?.potentialEDRHeadroom ?? 1.0)
    }

    var displayCurrentEDRHeadroom: Double {
        Double(currentScreen()?.currentEDRHeadroom ?? 1.0)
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

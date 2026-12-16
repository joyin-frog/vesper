import Foundation

/// Core startup, buffering, network, and seek-precision tuning for Vesper's libmpv 0.41.0 engine.
/// Kept as pure, deterministic value logic so every kernel option and seek decision is unit-tested.
enum PlaybackTuning {
    /// Redirect-safe, proxy-compatible FFmpeg HTTP/TLS reconnect options.
    /// Note: `multiple_requests=1` must NOT be forced globally because FFmpeg's HTTP seek over
    /// HTTPS CONNECT proxies (`HTTPSRoute`) and reverse proxies can hit `Connection reset by peer`
    /// and fail MKV header Cues seeks.
    static let streamLavfOptions = [
        "max_redirects=0",
        "reconnect=1",
        "reconnect_on_network_error=1",
        "reconnect_streamed=1",
        "reconnect_on_http_error=429,500,502,503,504",
        "reconnect_delay_max=4",
        "reconnect_max_retries=2"
    ].joined(separator: ",")

    /// 256 KiB stream read buffer balances low-latency WAN MKV Cues seeks with smooth 4K streaming.
    static let streamBufferSize = "256KiB"

    /// Balanced lavf probe budget: cuts WAN startup download before first frame while preserving full
    /// HDR/Dolby Vision side-data and multi-track discovery on MKV/MP4/TS containers.
    static let demuxerProbeSize = "1048576" // 1 MiB
    static let demuxerAnalyzeDuration = "1.0" // seconds

    /// Aggressive readahead ceiling (always capped by user's `demuxer-max-bytes`) so nearby forward & backward
    /// seeks hit warm RAM instead of triggering new HTTP Range roundtrips.
    static let demuxerReadaheadSecs = "180"
    static let demuxerHysteresisSecs = "10"
    static let cachePauseWaitSecs = "1"

    /// Fast pre-ready snapshot polling cadence (~30 Hz) so the first-frame curtain lifts immediately once presented.
    static let startupPollIntervalMs: Int = 33
    static let steadyPollIntervalMs: Int = 250

    /// Minimum interval between live keyframe scrub previews during continuous progress-bar dragging.
    static let liveScrubPreviewIntervalSeconds: TimeInterval = 0.14

    /// Coalescing window for rapid consecutive keyboard step taps (`←`/`→`/`J`/`L`).
    static let rapidSkipCoalesceMs: Int = 55

    struct BufferBudget: Equatable, Sendable {
        let forwardBytesOption: String
        let backwardBytesOption: String
        let readaheadSecsOption: String

        init(totalMB: Int) {
            let clamped = max(totalMB, 64)
            let backMB = max(clamped / 3, 48)
            self.forwardBytesOption = "\(clamped)MiB"
            self.backwardBytesOption = "\(backMB)MiB"
            self.readaheadSecsOption = PlaybackTuning.demuxerReadaheadSecs
        }
    }

    struct CacheDirectories: Equatable, Sendable {
        let shaderCachePath: String
        let iccCachePath: String

        static func defaultDirectories(fileManager: FileManager = .default) -> CacheDirectories {
            let base = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            let root = base.appendingPathComponent("Vesper/mpv-cache", isDirectory: true)
            let shaders = root.appendingPathComponent("shaders", isDirectory: true)
            let icc = root.appendingPathComponent("icc", isDirectory: true)
            try? fileManager.createDirectory(at: shaders, withIntermediateDirectories: true)
            try? fileManager.createDirectory(at: icc, withIntermediateDirectories: true)
            return CacheDirectories(shaderCachePath: shaders.path, iccCachePath: icc.path)
        }
    }

    enum SeekIntent: Equatable, Sendable {
        /// Interactive progress-bar click/release or step skip: exact inside warm RAM cache,
        /// instant keyframe lock when jumping out of cache on remote streams.
        case interactive
        /// Continuous drag preview: always keyframe-only for zero decoder backlog.
        case scrubPreview
        /// Deterministic structural jumps (Skip Intro/Outro, Chapters, System Media): frame-accurate.
        case precise
    }

    struct CacheWindow: Equatable, Sendable {
        let start: Double
        let end: Double

        func contains(_ target: Double, margin: Double = 1.0) -> Bool {
            guard target.isFinite, start.isFinite, end.isFinite, end > start else { return false }
            return target >= (start - margin) && target <= (end + margin)
        }
    }

    enum SeekPrecision: String, Equatable, Sendable {
        case exact = "absolute+exact"
        case keyframes = "absolute+keyframes"
    }

    struct SeekDecision: Equatable, Sendable {
        let target: Double
        let precision: SeekPrecision
        let usedCacheHit: Bool
    }

    /// Resolves the fastest stutter-free seek flag for a given target timestamp.
    static func resolveSeek(
        target: Double,
        duration: Double,
        intent: SeekIntent,
        isLocalFile: Bool,
        cacheWindow: CacheWindow?
    ) -> SeekDecision {
        let safeTarget: Double
        if target.isFinite {
            let floored = max(target, 0)
            safeTarget = duration.isFinite && duration > 0 ? min(floored, duration) : floored
        } else {
            safeTarget = 0
        }

        let inCache = cacheWindow?.contains(safeTarget) ?? false

        switch intent {
        case .scrubPreview:
            return SeekDecision(target: safeTarget, precision: .keyframes, usedCacheHit: inCache)
        case .precise:
            return SeekDecision(target: safeTarget, precision: .exact, usedCacheHit: inCache)
        case .interactive:
            if isLocalFile || inCache {
                return SeekDecision(target: safeTarget, precision: .exact, usedCacheHit: inCache)
            }
            return SeekDecision(target: safeTarget, precision: .keyframes, usedCacheHit: false)
        }
    }

    /// Latest-wins seek coalescer so rapid scrubbing or repeated key taps never queue up
    /// sequential GOP decodes behind an in-flight network seek.
    struct SeekCoalescer: Equatable, Sendable {
        private(set) var revision: UInt64 = 0
        private(set) var inFlight = false
        private(set) var pending: SeekDecision?

        mutating func enqueue(_ decision: SeekDecision) -> (dispatchNow: SeekDecision?, revision: UInt64) {
            revision &+= 1
            if inFlight {
                pending = decision
                return (nil, revision)
            }
            inFlight = true
            pending = nil
            return (decision, revision)
        }

        mutating func completeInFlight() -> SeekDecision? {
            if let next = pending {
                pending = nil
                inFlight = true
                return next
            }
            inFlight = false
            return nil
        }

        mutating func reset() {
            inFlight = false
            pending = nil
        }
    }

    /// Startup/demuxer/cache options applied once during mpv initialization.
    static func coreInitOptions(cacheDirs: CacheDirectories) -> [(String, String)] {
        [
            ("gpu-shader-cache", "yes"),
            ("gpu-shader-cache-dir", cacheDirs.shaderCachePath),
            ("icc-cache", "yes"),
            ("icc-cache-dir", cacheDirs.iccCachePath),
            ("cache", "yes"),
            ("cache-pause", "yes"),
            ("cache-pause-initial", "no"),
            ("cache-pause-wait", cachePauseWaitSecs),
            ("demuxer-readahead-secs", demuxerReadaheadSecs),
            ("demuxer-hysteresis-secs", demuxerHysteresisSecs),
            ("demuxer-donate-buffer", "yes"),
            ("demuxer-seekable-cache", "yes"),
            ("demuxer-cache-wait", "no"),
            ("force-seekable", "yes"),
            ("stream-buffer-size", streamBufferSize),
            ("demuxer-lavf-probesize", demuxerProbeSize),
            ("demuxer-lavf-analyzeduration", demuxerAnalyzeDuration),
            // Keep subtitle preroll off on remote HTTP streams so 80–90 Mbps PGS Remuxes don't download
            // extra multi-second clusters before first frame or on every seek; enabled per-load for local files.
            ("demuxer-mkv-subtitle-preroll", "no"),
            ("demuxer-mkv-subtitle-preroll-secs", "1"),
            ("demuxer-mkv-probe-start-time", "no"),
            // Keep default `hr-seek=no` so initial `loadfile ... start=X` resume jumps land immediately on
            // the nearest keyframe; explicit `seek()` calls still pass `absolute+exact` when appropriate.
            ("hr-seek", "no"),
            ("hr-seek-framedrop", "yes"),
            ("vd-lavc-dr", "yes"),
            ("vd-lavc-fast", "yes"),
            ("vd-lavc-threads", "0"),
            ("stream-lavf-o", streamLavfOptions)
        ]
    }
}

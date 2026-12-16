import Foundation

/// Color management, HDR/EDR signaling, and Dolby Vision Profile 5 anti-purple protection
/// for libmpv 0.41.0 + libplacebo 7.360 + libdovi + MoltenVK on macOS.
enum ColorPipeline {
    /// Controls how Dolby Vision Profile 5 (IPTPQc2 without HDR10 fallback) is decoded before
    /// libplacebo + libdovi reshapes it.
    enum DolbyVisionMode: String, Codable, CaseIterable, Identifiable, Sendable {
        /// Uses VideoToolbox zero-copy for normal content and automatically switches to
        /// `videotoolbox-copy` for Profile 5 so CVPixelBuffer matrix tags never bypass libdovi reshaping.
        case auto
        /// Always uses `videotoolbox-copy` for Dolby Vision / HDR streams for maximum color safety.
        case safeCopy
        /// Keeps zero-copy `videotoolbox` for all streams (lowest memory bandwidth).
        case zeroCopy

        var id: String { rawValue }

        var title: String {
            switch self {
            case .auto: "自动保护（推荐）"
            case .safeCopy: "全 HDR 色彩保护"
            case .zeroCopy: "零拷贝优先"
            }
        }

        var subtitle: String {
            switch self {
            case .auto: "普通影片零拷贝硬解；检测到杜比视界 Profile 5 自动启用 copy-back，避免偏紫/偏绿"
            case .safeCopy: "所有杜比视界与 HDR 片源均走硬解回传给 libplacebo 重塑，色彩最稳"
            case .zeroCopy: "始终保持 VideoToolbox 零拷贝直通（部分 DV Profile 5 片源可能出现偏色）"
            }
        }
    }

    /// Pre-load hint derived from Jellyfin `MediaSource` metadata (or nil for local files).
    struct SourceColorHint: Equatable, Sendable {
        let isDolbyVision: Bool
        let isProfile5Likely: Bool
        let isHDR: Bool
        let rawRangeType: String?

        static let unknown = SourceColorHint(isDolbyVision: false, isProfile5Likely: false, isHDR: false, rawRangeType: nil)

        static func detect(from source: MediaSource?) -> SourceColorHint {
            guard let video = source?.mediaStreams?.first(where: { $0.type == "Video" }) else {
                return .unknown
            }
            let range = (video.videoRangeType ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let upper = range.uppercased()
            let title = [video.displayTitle, video.title, video.profile]
                .compactMap { $0 }
                .joined(separator: " ")
                .uppercased()

            let isDV = upper.contains("DOVI") || upper.contains("DOLBY")
                || title.contains("DOLBY VISION") || title.contains("DOVI")
            let hasHDR10OrHLGFallback = upper.contains("HDR10") || upper.contains("HLG") || upper.contains("SDR")
            let explicitP5 = upper.contains("DOVI5") || upper.contains("PROFILE 5") || upper.contains("DVHE.05")
                || title.contains("PROFILE 5") || title.contains("DVHE.05") || title.contains("DV.P5") || title.contains("P5")
            // Jellyfin reports pure Dolby Vision Profile 5 as exactly "DOVI" (no HDR10/HLG/SDR fallback suffix),
            // whereas Profile 8.1 is "DOVIWithHDR10" and 8.4 is "DOVIWithHLG".
            let isBareDOVI = upper == "DOVI" || upper == "DOLBYVISION"
            let isProfile5Likely = isDV && (explicitP5 || (isBareDOVI && !hasHDR10OrHLGFallback))
            let isHDR = isDV || upper.contains("HDR") || upper.contains("HLG") || upper.contains("PQ")

            return SourceColorHint(
                isDolbyVision: isDV,
                isProfile5Likely: isProfile5Likely,
                isHDR: isHDR,
                rawRangeType: range.isEmpty ? nil : range
            )
        }
    }

    struct DisplayCapability: Equatable, Sendable {
        let potentialEDRHeadroom: Double
        let currentEDRHeadroom: Double

        var supportsEDR: Bool {
            potentialEDRHeadroom.isFinite && potentialEDRHeadroom > 1.05
        }
    }

    struct EngineConfiguration: Equatable, Sendable {
        let targetColorspaceHint: Bool
        let targetColorspaceHintMode: String
        let targetColorspaceHintStrict: Bool
        let toneMapping: String
        let gamutMappingMode: String
        let hdrComputePeak: String
        let hdrPeakPercentile: String
        let hdrContrastRecovery: String
        let ditherDepth: String
        let inverseToneMapping: String

        var mpvOptions: [(String, String)] {
            var opts: [(String, String)] = [
                ("target-colorspace-hint", targetColorspaceHint ? "yes" : "no"),
                ("tone-mapping", toneMapping),
                ("gamut-mapping-mode", gamutMappingMode),
                ("hdr-compute-peak", hdrComputePeak),
                ("hdr-peak-percentile", hdrPeakPercentile),
                ("hdr-contrast-recovery", hdrContrastRecovery),
                ("dither-depth", ditherDepth),
                ("inverse-tone-mapping", inverseToneMapping)
            ]
            if targetColorspaceHint {
                opts.append(("target-colorspace-hint-mode", targetColorspaceHintMode))
                opts.append(("target-colorspace-hint-strict", targetColorspaceHintStrict ? "yes" : "no"))
            }
            return opts
        }
    }

    /// Resolves init-time libplacebo / MoltenVK color options.
    /// Critically, never forces `target-colorspace-hint=yes` on SDR monitors (where PQ swapchains
    /// cause broken macOS color management / magenta-washed output).
    static func resolveEngineConfiguration(
        hdrPassthroughPreference: Bool,
        display: DisplayCapability
    ) -> EngineConfiguration {
        let enableHDRHint = hdrPassthroughPreference && display.supportsEDR
        return EngineConfiguration(
            targetColorspaceHint: enableHDRHint,
            targetColorspaceHintMode: "source-dynamic",
            targetColorspaceHintStrict: true,
            toneMapping: "spline",
            gamutMappingMode: "perceptual",
            hdrComputePeak: "yes",
            hdrPeakPercentile: "99.995",
            hdrContrastRecovery: "0.30",
            ditherDepth: "auto",
            inverseToneMapping: "no"
        )
    }

    /// Resolves the ideal `hwdec` value for the current source before `loadfile` starts.
    static func preferredHWDec(
        mode: DolbyVisionMode,
        sourceHint: SourceColorHint
    ) -> String {
        switch mode {
        case .zeroCopy:
            return "videotoolbox"
        case .safeCopy:
            return (sourceHint.isDolbyVision || sourceHint.isHDR) ? "videotoolbox-copy" : "videotoolbox"
        case .auto:
            return sourceHint.isProfile5Likely ? "videotoolbox-copy" : "videotoolbox"
        }
    }

    /// Runtime safeguard: when playing a local file or container without Jellyfin metadata, mpv itself
    /// discovers `dolby-vision-profile=5` or `colormatrix=dolbyvision` on FILE_LOADED / VIDEO_RECONFIG.
    /// If zero-copy VideoToolbox is active on Profile 5 under `.auto` or `.safeCopy`, switch to `videotoolbox-copy`
    /// cleanly so libplacebo + libdovi reshapes IPT-PQ-C2 without purple/green tint.
    static func runtimeHWDecOverrideIfNeeded(
        mode: DolbyVisionMode,
        currentHWDec: String?,
        dolbyVisionProfile: Int?,
        colorMatrix: String?
    ) -> String? {
        guard mode != .zeroCopy else { return nil }
        let normalizedHW = (currentHWDec ?? "").lowercased()
        guard normalizedHW == "videotoolbox" else { return nil }

        let matrix = (colorMatrix ?? "").lowercased()
        let isProfile5: Bool
        if let profile = dolbyVisionProfile {
            isProfile5 = (profile == 5)
        } else {
            isProfile5 = (matrix == "dolbyvision")
        }
        let isAnyDV = dolbyVisionProfile != nil || matrix == "dolbyvision"

        switch mode {
        case .auto where isProfile5:
            return "videotoolbox-copy"
        case .safeCopy where isAnyDV:
            return "videotoolbox-copy"
        default:
            return nil
        }
    }

    /// Formats an accurate, user-readable color & HDR output summary for the Diagnostics HUD.
    static func describeOutputStatus(
        gamma: String?,
        primaries: String?,
        colorMatrix: String?,
        sigPeak: Double?,
        dolbyVisionProfile: Int?,
        hwdecCurrent: String?,
        display: DisplayCapability,
        edrLayerActive: Bool,
        hdrHintEnabled: Bool
    ) -> (colorInput: String, outputStatus: String) {
        let matrixLower = (colorMatrix ?? "").lowercased()
        let isDV = dolbyVisionProfile != nil || matrixLower == "dolbyvision"
        let isHDRInput = isDV
            || (gamma?.localizedCaseInsensitiveContains("pq") == true)
            || (gamma?.localizedCaseInsensitiveContains("hlg") == true)
            || (sigPeak ?? 0) > 1.05

        var inputParts: [String] = []
        if let profile = dolbyVisionProfile {
            inputParts.append("Dolby Vision P\(profile)")
        } else if matrixLower == "dolbyvision" {
            inputParts.append("Dolby Vision (IPTPQc2)")
        }
        if let gamma, !gamma.isEmpty { inputParts.append(gamma.uppercased()) }
        if let primaries, !primaries.isEmpty { inputParts.append(primaries.uppercased()) }
        if let colorMatrix, !colorMatrix.isEmpty, matrixLower != "dolbyvision" {
            inputParts.append(colorMatrix)
        }
        let colorInput = inputParts.isEmpty ? "未知" : inputParts.joined(separator: " · ")

        let copyProtected = (hwdecCurrent ?? "").lowercased() == "videotoolbox-copy"
        let dvTag = isDV ? (copyProtected ? "DV 重塑保护 (libdovi · copy-back)" : "DV 重塑 (libdovi)") : nil

        let outputStatus: String
        if isHDRInput {
            if hdrHintEnabled && edrLayerActive && display.supportsEDR {
                let base = String(format: "Metal EDR 真 HDR 直出（峰值 %.1fx，当前 %.1fx）",
                                  display.potentialEDRHeadroom, display.currentEDRHeadroom)
                outputStatus = dvTag.map { "\($0) → \(base)" } ?? base
            } else if display.supportsEDR {
                let base = String(format: "libplacebo spline 色调映射→SDR（屏幕支持 EDR %.1fx）",
                                  display.potentialEDRHeadroom)
                outputStatus = dvTag.map { "\($0) → \(base)" } ?? base
            } else if display.potentialEDRHeadroom > 0 {
                let base = "libplacebo spline 色调映射→SDR（SDR 屏幕自动防偏色）"
                outputStatus = dvTag.map { "\($0) → \(base)" } ?? base
            } else {
                let base = "libplacebo spline 色调映射→SDR"
                outputStatus = dvTag.map { "\($0) → \(base)" } ?? base
            }
        } else if gamma != nil {
            outputStatus = "SDR 原色直出（perceptual 色域保护）"
        } else {
            outputStatus = "未知"
        }

        return (colorInput, outputStatus)
    }
}

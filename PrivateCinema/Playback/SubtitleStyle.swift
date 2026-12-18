import CoreGraphics
import Foundation
import SwiftUI

/// Dual-subtitle spatial layout when two subtitle tracks are active simultaneously.
/// Default and primary UX is always `.bottomStacked` (zero-overlap Primary above Secondary).
enum BilingualSubtitleLayout: String, Codable, CaseIterable, Identifiable, Sendable {
    case bottomStacked
    case topSecondary

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bottomStacked: "底部双行"
        case .topSecondary: "副字幕置顶"
        }
    }
}

/// Cinema-grade subtitle typography presets and libass/mpv rendering parameters.
/// Curated to two cohesive dual-compatible palettes so single-track and bilingual subtitles both stay harmonious.
enum SubtitleStylePreset: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Cinema Dual-White: soft neutral cinema white primary + cool silver-gray secondary.
    case cinema
    /// Warm Gold & Soft White: classic warm film-gold primary (#F2D37D) + cool soft-white secondary (#CED4DE).
    case warmGold

    var id: String { rawValue }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self.fromPersistedValue(raw) ?? .cinema
    }

    static func fromPersistedValue(_ raw: String) -> SubtitleStylePreset? {
        switch raw {
        case "cinema", "softShadow", "translucentBox":
            return .cinema
        case "warmGold", "whiteGold", "classicAmber":
            return .warmGold
        default:
            return nil
        }
    }

    var title: String {
        switch self {
        case .cinema: "影院双白"
        case .warmGold: "暖金柔白"
        }
    }

    var shortTitle: String {
        switch self {
        case .cinema: "双白"
        case .warmGold: "暖金"
        }
    }

    var subtitle: String {
        switch self {
        case .cinema: "柔白主字幕配冷银灰副字幕，通透克制如影院流媒体"
        case .warmGold: "暖胶片金主字幕配冷柔白副字幕，亮暗场景单双语皆清晰"
        }
    }

    struct MPVSpec: Equatable, Sendable {
        let fontSize: Double
        let bold: Bool
        let textColor: String
        let secondaryFontName: String
        let secondaryItalic: Bool
        let secondaryTextColor: String
        let secondaryScaleRatio: Double
        let borderStyle: String
        let outlineSize: Double
        let outlineColor: String
        let shadowOffset: Double
        let shadowColor: String
        let backColor: String
        let blur: Double
        let marginX: Int
        let marginY: Int
        let lineSpacing: Int
        let spacing: Double
    }

    /// Exact libmpv 0.41.0 subtitle rendering specification.
    /// Color format follows mpv `#AARRGGBB` convention.
    /// Restrained 39pt primary + crisp fine outline & subtle blur, paired with 29pt (0.74x) upright Avenir Next secondary.
    var mpvSpec: MPVSpec {
        switch self {
        case .cinema:
            return MPVSpec(
                fontSize: 39,
                bold: true,
                textColor: "#F0F0F2F5",
                secondaryFontName: "Avenir Next",
                secondaryItalic: false,
                secondaryTextColor: "#C4B8C0CC",
                secondaryScaleRatio: 0.74,
                borderStyle: "outline-and-shadow",
                outlineSize: 1.35,
                outlineColor: "#C8080A0E",
                shadowOffset: 1.3,
                shadowColor: "#80000000",
                backColor: "#00000000",
                blur: 0.50,
                marginX: 52,
                marginY: 12,
                lineSpacing: 2,
                spacing: 0.35
            )
        case .warmGold:
            return MPVSpec(
                fontSize: 39,
                bold: true,
                textColor: "#F2F2D37D",
                secondaryFontName: "Avenir Next",
                secondaryItalic: false,
                secondaryTextColor: "#CCCED4DE",
                secondaryScaleRatio: 0.74,
                borderStyle: "outline-and-shadow",
                outlineSize: 1.35,
                outlineColor: "#CC080A0E",
                shadowOffset: 1.3,
                shadowColor: "#85000000",
                backColor: "#00000000",
                blur: 0.50,
                marginX: 52,
                marginY: 12,
                lineSpacing: 2,
                spacing: 0.35
            )
        }
    }

    var previewTextColor: Color {
        switch self {
        case .cinema:
            return Color(red: 240.0 / 255.0, green: 242.0 / 255.0, blue: 245.0 / 255.0, opacity: 0.94)
        case .warmGold:
            return Color(red: 242.0 / 255.0, green: 211.0 / 255.0, blue: 125.0 / 255.0, opacity: 0.95)
        }
    }

    var previewSecondaryTextColor: Color {
        switch self {
        case .cinema:
            return Color(red: 184.0 / 255.0, green: 192.0 / 255.0, blue: 204.0 / 255.0, opacity: 0.77)
        case .warmGold:
            return Color(red: 206.0 / 255.0, green: 212.0 / 255.0, blue: 222.0 / 255.0, opacity: 0.80)
        }
    }
}

/// Builds the complete set of libmpv 0.41.0 subtitle properties for initialization & live updates.
enum SubtitleRenderConfig {
    /// ITU-R BT.2408 reference graphics white (203 nits) so HDR/EDR subtitles stay crisp without blinding the viewer.
    static let hdrComfortPeakNits = "203"
    /// Full HDR peak for text subtitles when comfort limiting is disabled (libmpv `sub-hdr-peak` accepts `"sdr"` or numeric nits).
    static let hdrNativePeak = "1000"
    /// Native video-peak tracking for image/PGS subtitles when comfort limiting is disabled.
    static let hdrImageNativePeak = "video"

    /// Supported `sub-pos` bounds: strictly capped at `100` so subtitles can never be pushed below
    /// the visible video/window edge when the OSD auto-hides.
    static let minPosition: Double = 50
    static let defaultPosition: Double = 100
    static let maxPosition: Double = 100

    /// Gentle Gaussian blur for PGS/VobSub bitmap subtitles to eliminate harsh jagged edges while enabling sw scaling.
    static let bitmapSoftenGauss = "0.45"

    /// Result of dynamic letterbox anti-clipping geometry check.
    struct EffectiveMarginBehavior: Equatable, Sendable {
        let useMargins: Bool
        /// Additional vertical margin in mpv's 720p virtual coordinate space to prevent bottom clipping
        /// for text subtitles when `metalLayer`'s letterbox exceeds the visible container height.
        let extraMarginY: Int
        /// Upper bound for `sub-pos` (<= 100) guaranteeing BOTH text and PGS bitmap subtitles remain
        /// completely visible inside the current window/viewport even when letterbox margins are clipped.
        let maxSafePosition: Double
    }

    struct Parameters: Equatable, Sendable {
        var font: String = "PingFang SC"
        var scale: Double = 1.0
        var position: Double = SubtitleRenderConfig.defaultPosition
        var preserveASSStyle: Bool = true
        var preset: SubtitleStylePreset = .cinema
        var hdrComfortWhite: Bool = true
        var useMarginsInLetterbox: Bool = false
        var effectiveUseMargins: Bool = false
        var safeExtraMarginY: Int = 0
        var maxSafePosition: Double = SubtitleRenderConfig.maxPosition
        /// Built-in cinema defaults for PGS/VobSub bitmap tracks (soften jagged edges + HDR 203 nit comfort;
        /// keep grayscale off by default so colored Blu-ray PGS subtitles preserve intentional colors).
        var bitmapSoften: Bool = true
        var bitmapGrayscale: Bool = false
        var bilingualLayout: BilingualSubtitleLayout = .bottomStacked
        /// When our dynamically composed bilingual `.ass` is active, lock `sub-ass-override=no`
        /// so libass honors the distinct Primary and Secondary styles we generated from `preset`/`scale`/`font`.
        var usingMergedBilingualASS: Bool = false
        /// True when a PGS/bitmap primary track is paired with a text secondary track in mpv's `secondary-sid`,
        /// allowing mpv to style the secondary text at subordinate size & softer contrast without touching PGS.
        var nativeSecondaryIsSubordinateText: Bool = false
        /// True when native `sid` (e.g. PGS primary) should sit above `secondary-sid` (e.g. English text
        /// secondary) so primary stays on top and secondary stays below — matching merged bilingual ASS.
        var nativeSecondaryBelowPrimary: Bool = false
    }

    static func clampPosition(_ value: Double) -> Double {
        guard value.isFinite else { return defaultPosition }
        return min(max(value, minPosition), maxPosition)
    }

    /// Formats vertical offset relative to default (`100 - position`):
    /// `0` -> "默认", positive -> "+10%".
    static func formattedPositionOffset(_ position: Double) -> String {
        let offset = Int((defaultPosition - clampPosition(position)).rounded())
        if offset == 0 { return "默认" }
        return "+\(offset)%"
    }

    static func assOverrideValue(
        preserveASSStyle: Bool,
        scale: Double,
        usingMergedBilingualASS: Bool = false
    ) -> String {
        // Use `scale` for our synthetic merged bilingual ASS so libass preserves distinct Primary &
        // Secondary styles (fonts, bold, colors, 0.74x ratio) while scaling smoothly via `sub-scale`
        // without rewriting or reloading the ASS file when the user changes font size.
        if usingMergedBilingualASS { return "scale" }
        if !preserveASSStyle { return "force" }
        return abs(scale - 1.0) < 0.02 ? "no" : "scale"
    }

    /// Pure geometry solver preventing clipped subtitles when `useMarginsPreference` is enabled on
    /// fixed-aspect `CAMetalLayer` surfaces inside differently-proportioned windows or rotated viewports.
    static func resolveEffectiveMarginBehavior(
        useMarginsPreference: Bool,
        containerSize: CGSize,
        drawableSize: CGSize,
        layout: MPVMetalSurface.VideoLayout?,
        fillsViewport: Bool = false
    ) -> EffectiveMarginBehavior {
        let disabled = EffectiveMarginBehavior(useMargins: false, extraMarginY: 0, maxSafePosition: maxPosition)
        guard useMarginsPreference, !fillsViewport else { return disabled }
        let containerW = Double(containerSize.width)
        let containerH = Double(containerSize.height)
        guard containerW > 1, containerH > 1 else { return disabled }
        let dw = (layout?.drawableWidth ?? 0) > 1 ? layout!.drawableWidth : Double(drawableSize.width)
        let dh = (layout?.drawableHeight ?? 0) > 1 ? layout!.drawableHeight : Double(drawableSize.height)
        guard dw > 1, dh > 1 else { return disabled }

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
                return disabled
            }
        }

        guard mb > 18, videoW > 1, videoH > 1 else { return disabled }

        let pixelToContainer = min(containerW / videoW, containerH / videoH)
        guard pixelToContainer > 0 else { return disabled }
        let visibleBottomBarPt = max((containerH - videoH * pixelToContainer) * 0.5, 0)
        let visibleBottomMarginPx = min(mb, visibleBottomBarPt / pixelToContainer)
        // Require enough visible black bar height so subtitles actually benefit from entering margins.
        guard visibleBottomMarginPx >= 24 else { return disabled }

        let clippedBottomPx = max(mb - visibleBottomMarginPx, 0)
        let extraMarginY: Int
        let safePosCap: Double
        if clippedBottomPx > 1 {
            extraMarginY = Int(ceil((clippedBottomPx / dh) * 720.0)) + 8
            safePosCap = max(min(floor((1.0 - (clippedBottomPx / dh)) * 100.0) - 1.0, maxPosition), minPosition)
        } else {
            extraMarginY = 0
            safePosCap = maxPosition
        }
        return EffectiveMarginBehavior(useMargins: true, extraMarginY: extraMarginY, maxSafePosition: safePosCap)
    }

    static func effectivePositions(for params: Parameters) -> (primary: Double, secondary: Double) {
        let useMargins = params.useMarginsInLetterbox && params.effectiveUseMargins
        let posCap = useMargins ? min(max(params.maxSafePosition, minPosition), maxPosition) : maxPosition
        let safePos = min(clampPosition(params.position), posCap)
        if params.bilingualLayout == .topSecondary {
            return (safePos, 4)
        }
        if params.nativeSecondaryBelowPrimary {
            // In libmpv, smaller `sub-pos` is higher on screen: lift PGS primary above text secondary
            // so primary stays on top and secondary sits neatly underneath, matching merged ASS.
            return (max(safePos - 6.5, minPosition), safePos)
        }
        return (safePos, max(safePos - 5.5, minPosition))
    }

    /// Lightweight live update used when OSD fades in/out so libmpv never flushes bitmap/font state.
    static func positionOnlyUpdates(for params: Parameters) -> [(String, String)] {
        let (safePos, secondaryPos) = effectivePositions(for: params)
        return [
            ("sub-pos", String(format: "%.1f", safePos)),
            ("secondary-sub-pos", String(format: "%.1f", secondaryPos))
        ]
    }

    /// Static init-time libass / shaping options applied once when creating the mpv handle.
    static let baseInitOptions: [(String, String)] = [
        ("embeddedfonts", "yes"),
        ("sub-use-margins", "no"),
        ("sub-ass-force-margins", "no"),
        ("sub-ass-use-video-data", "all"),
        ("sub-ass-shaper", "complex"),
        ("sub-scale-by-window", "yes"),
        ("sub-fix-timing", "yes"),
        ("sub-auto", "exact"),
        ("slang", "chi,zho,zh,eng,en")
    ]

    /// Dynamic properties applied on init, load, and whenever user tweaks subtitle appearance live.
    static func propertyUpdates(for params: Parameters) -> [(String, String)] {
        let spec = params.preset.mpvSpec
        let safeScale = params.scale.isFinite ? min(max(params.scale, 0.6), 1.8) : 1.0
        let (safePos, secondaryPos) = effectivePositions(for: params)
        let overrideMode = assOverrideValue(
            preserveASSStyle: params.preserveASSStyle,
            scale: safeScale,
            usingMergedBilingualASS: params.usingMergedBilingualASS
        )
        let hdrPeak = params.hdrComfortWhite ? hdrComfortPeakNits : hdrNativePeak
        let imageHdrPeak = params.hdrComfortWhite ? hdrComfortPeakNits : hdrImageNativePeak
        let useMargins = params.useMarginsInLetterbox && params.effectiveUseMargins
        let effectiveMarginY = spec.marginY + (useMargins ? max(params.safeExtraMarginY, 0) : 0)

        let effectiveFont = params.nativeSecondaryIsSubordinateText ? spec.secondaryFontName : params.font
        let effectiveFontSize = params.nativeSecondaryIsSubordinateText
            ? (spec.fontSize * spec.secondaryScaleRatio).rounded()
            : spec.fontSize
        let effectiveBold = params.nativeSecondaryIsSubordinateText ? false : spec.bold
        let effectiveColor = params.nativeSecondaryIsSubordinateText ? spec.secondaryTextColor : spec.textColor

        return [
            ("sub-font", effectiveFont),
            ("sub-font-size", String(format: "%.0f", effectiveFontSize)),
            ("sub-bold", effectiveBold ? "yes" : "no"),
            ("sub-scale", String(format: "%.3f", safeScale)),
            ("sub-pos", String(format: "%.1f", safePos)),
            ("sub-ass-override", overrideMode),
            ("sub-color", effectiveColor),
            ("sub-border-style", spec.borderStyle),
            ("sub-outline-size", String(format: "%.2f", spec.outlineSize)),
            ("sub-outline-color", spec.outlineColor),
            ("sub-shadow-offset", String(format: "%.2f", spec.shadowOffset)),
            ("sub-shadow-color", spec.shadowColor),
            ("sub-back-color", spec.backColor),
            ("sub-blur", String(format: "%.2f", spec.blur)),
            ("sub-use-margins", useMargins ? "yes" : "no"),
            ("sub-ass-force-margins", useMargins ? "yes" : "no"),
            ("sub-margin-x", "\(spec.marginX)"),
            ("sub-margin-y", "\(effectiveMarginY)"),
            ("sub-line-spacing", "\(spec.lineSpacing)"),
            ("sub-spacing", String(format: "%.2f", spec.spacing)),
            ("sub-hdr-peak", hdrPeak),
            ("image-subs-hdr-peak", imageHdrPeak),
            ("sub-gauss", params.bitmapSoften ? bitmapSoftenGauss : "0.0"),
            ("sub-gray", params.bitmapGrayscale ? "yes" : "no"),
            ("secondary-sub-pos", String(format: "%.1f", secondaryPos))
        ]
    }
}

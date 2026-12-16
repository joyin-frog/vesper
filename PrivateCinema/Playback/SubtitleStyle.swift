import Foundation
import SwiftUI

/// Cinema-grade subtitle typography presets and libass/mpv rendering parameters.
/// Replaces mpv's raw oversized black-border defaults with crisp, readable Apple TV+ / Infuse-caliber rendering.
enum SubtitleStylePreset: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Refined warm off-white text, crisp dark outline with subtle blur, gentle drop shadow.
    case cinema
    /// Minimal hairline outline + deeper cinematic drop shadow (Apple TV+ / film festival aesthetic).
    case softShadow
    /// Sleek semi-transparent dark backdrop pill for maximum contrast on bright scenes.
    case translucentBox
    /// Classic cinema warm amber text with crisp outline & shadow.
    case classicAmber

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cinema: "影院描边"
        case .softShadow: "柔影无框"
        case .translucentBox: "暗底衬托"
        case .classicAmber: "经典暖黄"
        }
    }

    var shortTitle: String {
        switch self {
        case .cinema: "影院"
        case .softShadow: "柔影"
        case .translucentBox: "暗底"
        case .classicAmber: "暖黄"
        }
    }

    var subtitle: String {
        switch self {
        case .cinema: "柔白微描边与轻投影，兼顾暗场质感与亮场清晰度"
        case .softShadow: "极细描边配柔和投影，观感通透如流媒体影院"
        case .translucentBox: "半透明深色底衬，雪景、白墙与高反差画面依然清晰"
        case .classicAmber: "胶片感暖黄字幕配深色轮廓，经典耐看不刺眼"
        }
    }

    struct MPVSpec: Equatable, Sendable {
        let fontSize: Double
        let bold: Bool
        let textColor: String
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
    var mpvSpec: MPVSpec {
        switch self {
        case .cinema:
            return MPVSpec(
                fontSize: 44,
                bold: true,
                textColor: "#F5F4F5F7",
                borderStyle: "outline-and-shadow",
                outlineSize: 1.75,
                outlineColor: "#CC080A0E",
                shadowOffset: 1.8,
                shadowColor: "#8C000000",
                backColor: "#00000000",
                blur: 0.35,
                marginX: 52,
                marginY: 38,
                lineSpacing: 5,
                spacing: 0.3
            )
        case .softShadow:
            return MPVSpec(
                fontSize: 44,
                bold: true,
                textColor: "#F8F6F7F9",
                borderStyle: "outline-and-shadow",
                outlineSize: 0.85,
                outlineColor: "#9906080C",
                shadowOffset: 2.6,
                shadowColor: "#BF000000",
                backColor: "#00000000",
                blur: 0.65,
                marginX: 52,
                marginY: 38,
                lineSpacing: 5,
                spacing: 0.35
            )
        case .translucentBox:
            return MPVSpec(
                fontSize: 43,
                bold: true,
                textColor: "#F8F6F7F9",
                borderStyle: "background-box",
                outlineSize: 6.5,
                outlineColor: "#00000000",
                shadowOffset: 0,
                shadowColor: "#00000000",
                backColor: "#A80B0D12",
                blur: 0,
                marginX: 52,
                marginY: 38,
                lineSpacing: 6,
                spacing: 0.25
            )
        case .classicAmber:
            return MPVSpec(
                fontSize: 44,
                bold: true,
                textColor: "#F8F5D77F",
                borderStyle: "outline-and-shadow",
                outlineSize: 1.85,
                outlineColor: "#D9080A0E",
                shadowOffset: 1.8,
                shadowColor: "#99000000",
                backColor: "#00000000",
                blur: 0.3,
                marginX: 52,
                marginY: 38,
                lineSpacing: 5,
                spacing: 0.3
            )
        }
    }

    var previewTextColor: Color {
        switch self {
        case .cinema, .softShadow, .translucentBox:
            return Color.white.opacity(0.96)
        case .classicAmber:
            return Cinema.amber
        }
    }

    var previewSecondaryTextColor: Color {
        switch self {
        case .cinema, .softShadow, .translucentBox:
            return Color.white.opacity(0.78)
        case .classicAmber:
            return Cinema.amber.opacity(0.82)
        }
    }

    var previewUsesBackdropBox: Bool {
        self == .translucentBox
    }
}

/// Builds the complete set of libmpv 0.41.0 subtitle properties for initialization & live updates.
enum SubtitleRenderConfig {
    /// ITU-R BT.2408 reference graphics white (203 nits) so HDR/EDR subtitles stay crisp without blinding the viewer.
    static let hdrComfortPeakNits = "203"
    static let hdrNativePeak = "auto"

    struct Parameters: Equatable, Sendable {
        var font: String = "PingFang SC"
        var scale: Double = 1.0
        var position: Double = 100
        var preserveASSStyle: Bool = true
        var preset: SubtitleStylePreset = .cinema
        var hdrComfortWhite: Bool = true
    }

    static func assOverrideValue(preserveASSStyle: Bool, scale: Double) -> String {
        if !preserveASSStyle { return "force" }
        return abs(scale - 1.0) < 0.02 ? "no" : "scale"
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
        let safePos = params.position.isFinite ? min(max(params.position, 50), 100) : 100
        let overrideMode = assOverrideValue(preserveASSStyle: params.preserveASSStyle, scale: safeScale)
        let hdrPeak = params.hdrComfortWhite ? hdrComfortPeakNits : hdrNativePeak

        return [
            ("sub-font", params.font),
            ("sub-font-size", String(format: "%.0f", spec.fontSize)),
            ("sub-bold", spec.bold ? "yes" : "no"),
            ("sub-scale", String(format: "%.3f", safeScale)),
            ("sub-pos", String(format: "%.1f", safePos)),
            ("sub-ass-override", overrideMode),
            ("sub-color", spec.textColor),
            ("sub-border-style", spec.borderStyle),
            ("sub-outline-size", String(format: "%.2f", spec.outlineSize)),
            ("sub-outline-color", spec.outlineColor),
            ("sub-shadow-offset", String(format: "%.2f", spec.shadowOffset)),
            ("sub-shadow-color", spec.shadowColor),
            ("sub-back-color", spec.backColor),
            ("sub-blur", String(format: "%.2f", spec.blur)),
            ("sub-margin-x", "\(spec.marginX)"),
            ("sub-margin-y", "\(spec.marginY)"),
            ("sub-line-spacing", "\(spec.lineSpacing)"),
            ("sub-spacing", String(format: "%.2f", spec.spacing)),
            ("sub-hdr-peak", hdrPeak)
        ]
    }
}

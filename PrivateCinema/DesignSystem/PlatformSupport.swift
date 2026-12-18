import CoreGraphics
import Foundation
import SwiftUI

#if os(macOS)
import AppKit

typealias PlatformImage = NSImage
typealias PlatformColor = NSColor
#elseif os(iOS)
import UIKit

typealias PlatformImage = UIImage
typealias PlatformColor = UIColor
#endif

extension Image {
    init(platformImage: PlatformImage) {
        #if os(macOS)
        self.init(nsImage: platformImage)
        #elseif os(iOS)
        self.init(uiImage: platformImage)
        #endif
    }
}

extension Color {
    init(platformColor: PlatformColor) {
        #if os(macOS)
        self.init(nsColor: platformColor)
        #elseif os(iOS)
        self.init(uiColor: platformColor)
        #endif
    }
}

extension PlatformImage {
    static func vesperImage(data: Data) -> PlatformImage? {
        #if os(macOS)
        NSImage(data: data)
        #elseif os(iOS)
        UIImage(data: data)
        #endif
    }

    static func vesperImage(cgImage: CGImage, size: CGSize) -> PlatformImage {
        #if os(macOS)
        NSImage(cgImage: cgImage, size: size)
        #elseif os(iOS)
        let scale: CGFloat
        if size.width > 0, cgImage.width > 0 {
            let computed = CGFloat(cgImage.width) / size.width
            scale = (computed.isFinite && computed > 0) ? computed : 1.0
        } else {
            scale = 1.0
        }
        return UIImage(cgImage: cgImage, scale: scale, orientation: .up)
        #endif
    }

    static func vesperNamed(_ name: String) -> PlatformImage? {
        #if os(macOS)
        NSImage(named: name)
        #elseif os(iOS)
        UIImage(named: name)
        #endif
    }

    var vesperCGImage: CGImage? {
        #if os(macOS)
        cgImage(forProposedRect: nil, context: nil, hints: nil)
        #elseif os(iOS)
        cgImage
        #endif
    }

    var vesperPixelSize: (width: Int, height: Int) {
        #if os(macOS)
        if let bitmap = representations
            .compactMap({ $0 as? NSBitmapImageRep })
            .first(where: { $0.pixelsWide > 0 && $0.pixelsHigh > 0 }) {
            return (bitmap.pixelsWide, bitmap.pixelsHigh)
        }
        if let cg = cgImage(forProposedRect: nil, context: nil, hints: nil),
           cg.width > 0, cg.height > 0 {
            return (cg.width, cg.height)
        }
        if let rep = representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            return (rep.pixelsWide, rep.pixelsHigh)
        }
        return (max(Int(size.width), 1), max(Int(size.height), 1))
        #elseif os(iOS)
        if let cg = cgImage {
            return (max(cg.width, 1), max(cg.height, 1))
        }
        let width = max(Int(size.width * scale), 1)
        let height = max(Int(size.height * scale), 1)
        return (width, height)
        #endif
    }

    func vesperPNGData() -> Data? {
        #if os(macOS)
        if let bitmap = representations.compactMap({ $0 as? NSBitmapImageRep }).first,
           let data = bitmap.representation(using: .png, properties: [:]) {
            return data
        }
        if let cg = cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
        }
        guard let tiff = tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
        #elseif os(iOS)
        pngData()
        #endif
    }
}

extension PlatformColor {
    static func vesperDynamic(light: PlatformColor, dark: PlatformColor) -> PlatformColor {
        #if os(macOS)
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
        #elseif os(iOS)
        UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        }
        #endif
    }

    static func vesperDynamicColor(light: PlatformColor, dark: PlatformColor) -> Color {
        Color(platformColor: vesperDynamic(light: light, dark: dark))
    }
}

enum PlatformClipboard {
    @MainActor
    static func copyText(_ text: String) {
        #if os(macOS)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        #elseif os(iOS)
        UIPasteboard.general.string = text
        #endif
    }

    @MainActor
    static func copyImage(_ image: PlatformImage) {
        #if os(macOS)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([image])
        #elseif os(iOS)
        UIPasteboard.general.image = image
        #endif
    }
}

enum PlatformSystem {
    @MainActor
    static func openURL(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #elseif os(iOS)
        UIApplication.shared.open(url)
        #endif
    }
}

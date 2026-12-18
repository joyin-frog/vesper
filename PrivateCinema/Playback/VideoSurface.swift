import Foundation
import SwiftUI

#if os(macOS)
import AppKit

struct VideoSurface: NSViewRepresentable {
    let surface: MPVMetalSurface
    let size: CGSize

    func makeNSView(context: Context) -> MPVMetalSurface { surface }

    func updateNSView(_ nsView: MPVMetalSurface, context: Context) {
        nsView.syncMetalLayerGeometry(explicitSize: size)
    }
}
#elseif os(iOS)
import UIKit

struct VideoSurface: UIViewRepresentable {
    let surface: MPVMetalSurface
    var size: CGSize = .zero
    var fillsViewport: Bool = false

    func makeUIView(context: Context) -> MPVMetalSurface {
        surface.fillsViewport = fillsViewport
        return surface
    }

    func updateUIView(_ uiView: MPVMetalSurface, context: Context) {
        uiView.fillsViewport = fillsViewport
        let explicit = (size.width > 1 && size.height > 1) ? size : nil
        uiView.syncMetalLayerGeometry(explicitSize: explicit)
    }
}
#endif

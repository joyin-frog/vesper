import AppKit
import Foundation
import SwiftUI

struct VideoSurface: NSViewRepresentable {
    let surface: MPVMetalSurface
    let size: CGSize
    func makeNSView(context: Context) -> MPVMetalSurface { surface }
    func updateNSView(_ nsView: MPVMetalSurface, context: Context) {
        nsView.syncMetalLayerGeometry(explicitSize: size)
    }
}

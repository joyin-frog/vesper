import CoreGraphics
import Foundation
import ImageIO
import Libmpv

/// MPVKit omits libavcodec's PNG encoder. Ask mpv for the clean source frame,
/// then encode those pixels losslessly with macOS ImageIO, preserving 16-bit output when available.
enum MPVScreenshot {
    static func write(handle: OpaquePointer, to file: URL) -> Bool {
        for arguments in [["screenshot-raw", "video", "rgba64"], ["screenshot-raw", "video"]] {
            var result = mpv_node()
            let pointers = arguments.map { strdup($0) }
            defer { pointers.forEach { free($0) } }
            var cStrings: [UnsafePointer<CChar>?] = pointers.map { $0.map { UnsafePointer($0) } }
            cStrings.append(nil)
            let status = cStrings.withUnsafeMutableBufferPointer { buffer in
                mpv_command_ret(handle, buffer.baseAddress, &result)
            }
            defer { mpv_free_node_contents(&result) }
            if status >= 0, encode(result, to: file) { return true }
        }
        return false
    }

    private static func encode(_ node: mpv_node, to file: URL) -> Bool {
        guard node.format == MPV_FORMAT_NODE_MAP, let list = node.u.list?.pointee,
              list.num > 0, let keys = list.keys, let values = list.values else { return false }
        var fields: [String: mpv_node] = [:]
        for index in 0..<Int(list.num) {
            if let key = keys[index] { fields[String(cString: key)] = values[index] }
        }
        func integer(_ key: String) -> Int? {
            guard let node = fields[key], node.format == MPV_FORMAT_INT64 else { return nil }
            return Int(exactly: node.u.int64)
        }
        guard let width = integer("w"), let height = integer("h"), let stride = integer("stride"),
              width > 0, height > 0, width <= 16_384, height <= 16_384, stride > 0,
              let formatNode = fields["format"], formatNode.format == MPV_FORMAT_STRING,
              let name = formatNode.u.string, let bytes = fields["data"], bytes.format == MPV_FORMAT_BYTE_ARRAY,
              let array = bytes.u.ba?.pointee, let pixels = array.data else { return false }
        let format = String(cString: name)
        let highDepth = format == "rgba64"
        guard highDepth || format == "bgr0", stride >= width * (highDepth ? 8 : 4),
              stride <= 16_384 * 16, array.size >= stride * height else { return false }
        let data = Data(bytes: pixels, count: stride * height)
        guard let provider = CGDataProvider(data: data as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return false }
        let info: CGBitmapInfo = highDepth
            ? CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue).union(.byteOrder16Little)
            : CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue).union(.byteOrder32Little)
        guard let image = CGImage(width: width, height: height, bitsPerComponent: highDepth ? 16 : 8,
                                  bitsPerPixel: highDepth ? 64 : 32, bytesPerRow: stride, space: colorSpace,
                                  bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let destination = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination)
    }
}

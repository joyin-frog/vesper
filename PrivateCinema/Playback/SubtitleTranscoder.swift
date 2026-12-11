import Foundation
import CoreFoundation
import Libuchardet

/// Shared ingress for local, Jellyfin and online text subtitles. Bitmap tracks pass through.
enum SubtitleTranscoder {
    static let textExtensions: Set<String> = ["srt", "ass", "ssa", "vtt", "smi"]
    static let maximumBytes = 20 * 1_024 * 1_024

    struct Decoded: Equatable {
        let text: String
        let encoding: String
        let usedFallback: Bool
    }

    static func decode(_ data: Data) -> Decoded {
        let bytes = [UInt8](data.prefix(4))
        if bytes.starts(with: [0xff, 0xfe]), let text = String(data: data.dropFirst(2), encoding: .utf16LittleEndian) {
            return Decoded(text: text, encoding: "UTF-16LE", usedFallback: false)
        }
        if bytes.starts(with: [0xfe, 0xff]), let text = String(data: data.dropFirst(2), encoding: .utf16BigEndian) {
            return Decoded(text: text, encoding: "UTF-16BE", usedFallback: false)
        }
        let payload = bytes.starts(with: [0xef, 0xbb, 0xbf]) ? data.dropFirst(3) : data
        if let text = String(data: payload, encoding: .utf8) {
            return Decoded(text: text, encoding: "UTF-8", usedFallback: false)
        }
        if let detector = uchardet_new() {
            defer { uchardet_delete(detector) }
            data.withUnsafeBytes { raw in
                if let base = raw.baseAddress {
                    _ = uchardet_handle_data(detector, base.assumingMemoryBound(to: CChar.self), raw.count)
                }
            }
            uchardet_data_end(detector)
            let charset = String(cString: uchardet_get_charset(detector)).uppercased()
            if charset == "UTF-16LE", let text = String(data: data, encoding: .utf16LittleEndian) {
                return Decoded(text: text, encoding: charset, usedFallback: false)
            }
            if charset == "UTF-16BE", let text = String(data: data, encoding: .utf16BigEndian) {
                return Decoded(text: text, encoding: charset, usedFallback: false)
            }
            if charset == "WINDOWS-1252", let text = String(data: data, encoding: .windowsCP1252) {
                return Decoded(text: text, encoding: charset, usedFallback: false)
            }
            if charset == "ISO-8859-1", let text = String(data: data, encoding: .isoLatin1) {
                return Decoded(text: text, encoding: charset, usedFallback: false)
            }
            let names: [String: CFStringEncodings] = [
                "GB18030": .GB_18030_2000, "GB2312": .GB_18030_2000, "GBK": .GB_18030_2000,
                "BIG5": .big5, "BIG5-HKSCS": .big5_HKSCS_1999,
                "SHIFT_JIS": .shiftJIS, "SHIFT-JIS": .shiftJIS,
                "EUC-JP": .EUC_JP, "EUC-KR": .EUC_KR
            ]
            if let encoding = names[charset] {
                let nsEncoding = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(encoding.rawValue))
                if let text = String(data: data, encoding: String.Encoding(rawValue: nsEncoding)) {
                    return Decoded(text: text, encoding: charset, usedFallback: false)
                }
            }
        }
        // Never silently interpret damaged UTF data as Latin-1; preserve valid fragments visibly.
        return Decoded(text: String(decoding: data, as: UTF8.self), encoding: "UTF-8", usedFallback: true)
    }

    static func normalize(_ file: URL) throws -> URL {
        guard textExtensions.contains(file.pathExtension.lowercased()) else { return file }
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= maximumBytes else { throw CocoaError(.fileReadTooLarge) }
        let decoded = decode(try Data(contentsOf: file))
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("vesper-utf8-\(UUID().uuidString)")
            .appendingPathExtension(file.pathExtension.lowercased())
        try Data(decoded.text.utf8).write(to: output, options: .atomic)
        return output
    }
}

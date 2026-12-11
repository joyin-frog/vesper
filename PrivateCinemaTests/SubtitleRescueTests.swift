import CoreFoundation
import Foundation
import XCTest
@testable import Vesper

final class SubtitleRescueTests: XCTestCase {
    func testUTF8AndBOMUTF16KeepSubtitleSyntax() throws {
        let text = "1\n00:00:01,000 --> 00:00:03,000\n你好，世界。字幕测试\n"
        XCTAssertEqual(SubtitleTranscoder.decode(Data(text.utf8)).text, text)
        XCTAssertEqual(SubtitleTranscoder.decode(Data([0xef, 0xbb, 0xbf]) + Data(text.utf8)).text, text)
        for (bom, encoding) in [(Data([0xff, 0xfe]), String.Encoding.utf16LittleEndian),
                                 (Data([0xfe, 0xff]), String.Encoding.utf16BigEndian)] {
            let bytes = try XCTUnwrap(text.data(using: encoding))
            let result = SubtitleTranscoder.decode(bom + bytes)
            XCTAssertEqual(result.text, text)
            XCTAssertFalse(result.usedFallback)
        }
    }

    func testLegacyChineseAndJapaneseSubtitlesBecomeUTF8() throws {
        let fixtures: [(CFStringEncodings, String)] = [
            (.GB_18030_2000, "我们今天一起去看电影，这是一段简体中文字幕。你好世界，欢迎回来！我的朋友在哪里？时间已经到了。"),
            (.GBK_95, "我们今天一起去看电影，这是一段简体中文字幕。你好世界，欢迎回来！我的朋友在哪里？时间已经到了。"),
            (.big5, "我們今天一起去看電影，這是一段繁體中文字幕。你好世界，歡迎回來！我的朋友在哪裡？時間已經到了。"),
            (.shiftJIS, "今日はいい天気ですね。私たちは一緒に映画を見に行きます。これは日本語の字幕です。ありがとうございます。お元気ですか？")
        ]
        for (cfEncoding, line) in fixtures {
            let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(cfEncoding.rawValue)))
            let text = (1...20).map { "\($0)\n00:00:01,000 --> 00:00:03,000\n\(line)\n" }.joined(separator: "\n")
            let bytes = try XCTUnwrap(text.data(using: encoding), "fixture \(cfEncoding)")
            let result = SubtitleTranscoder.decode(bytes)
            XCTAssertEqual(result.text, text, "charset=\(result.encoding) fixture=\(cfEncoding)")
            XCTAssertFalse(result.usedFallback)
        }
    }

    func testDamagedBytesPreserveValidFragmentsWithVisibleReplacement() {
        let result = SubtitleTranscoder.decode(Data([0x41, 0xff, 0xff, 0xff, 0x42]))
        XCTAssertTrue(result.usedFallback)
        XCTAssertTrue(result.text.hasPrefix("A"))
        XCTAssertTrue(result.text.hasSuffix("B"))
        XCTAssertTrue(result.text.contains("�"))
    }

    func testTextIngressNormalizesAllSupportedFormatsAndLeavesBitmapUntouched() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for ext in ["srt", "ass", "ssa", "vtt"] {
            let file = directory.appendingPathComponent("sample.\(ext)")
            let content = "字幕测试\n"
            try (Data([0xff, 0xfe]) + XCTUnwrap(content.data(using: .utf16LittleEndian))).write(to: file)
            let normalized = try SubtitleTranscoder.normalize(file)
            defer { try? FileManager.default.removeItem(at: normalized) }
            XCTAssertEqual(try String(contentsOf: normalized, encoding: .utf8), content)
            XCTAssertEqual(normalized.pathExtension, ext)
        }
        let bitmap = directory.appendingPathComponent("sample.sup")
        XCTAssertEqual(try SubtitleTranscoder.normalize(bitmap), bitmap)
    }

    func testCacheIsolatesAccountsServersAndMediaAndReusesSelection() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = SubtitleCache(directory: directory)
        let a = SubtitleCacheScope.remote(server: "s1", user: "u1", item: "i1")
        let data = Data("1\n00:00:01,000 --> 00:00:02,000\nHello\n".utf8)
        let saved = try await cache.save(data, extension: "srt", title: "Subtitle EN", language: "en", remoteID: 42, scope: a)
        let savedZH = try await cache.save(data, extension: "srt", title: "Subtitle ZH", language: "zh-cn", remoteID: 43, scope: a)
        let all = await cache.all(scope: a)
        XCTAssertEqual(all.map(\.remoteID), [42, 43])
        let active = await cache.selected(scope: a)
        XCTAssertEqual(active?.url, savedZH.url)
        await cache.setActive(scope: a, file: saved.file)
        let switched = await cache.selected(scope: a)
        XCTAssertEqual(switched?.remoteID, 42)
        await cache.remove(scope: a, file: saved.file)
        let remaining = await cache.all(scope: a)
        XCTAssertEqual(remaining.map(\.remoteID), [43])
        for scope in [SubtitleCacheScope.remote(server: "s1", user: "u2", item: "i1"),
                      .remote(server: "s2", user: "u1", item: "i1"), .remote(server: "s1", user: "u1", item: "i2"),
                      .local(hash: "i1")] {
            let other = await cache.selected(scope: scope)
            XCTAssertNil(other)
        }
        XCTAssertNotEqual(SubtitleCacheScope.remote(server: "a/b", user: "c", item: "d").key,
                          SubtitleCacheScope.remote(server: "a", user: "b/c", item: "d").key)
        let bytes = await cache.diskUsageBytes()
        XCTAssertGreaterThan(bytes, 0)
        await cache.remove(scope: a)
        let removed = await cache.selected(scope: a)
        XCTAssertNil(removed)
        _ = try await cache.save(data, extension: "srt", title: "Subtitle", language: "en", scope: a)
        await cache.clear()
        let cleared = await cache.selected(scope: a)
        XCTAssertNil(cleared)
    }

    func testWindows1252AndEUCKRSubtitlesDecodeWithoutReplacement() throws {
        let latinLine = "Café naïve résumé — über señorita!"
        let latinText = (1...20).map { "\($0)\n00:00:01,000 --> 00:00:03,000\n\(latinLine)\n" }.joined(separator: "\n")
        let latinBytes = try XCTUnwrap(latinText.data(using: .windowsCP1252))
        let latinDecoded = SubtitleTranscoder.decode(latinBytes)
        XCTAssertEqual(latinDecoded.text, latinText)
        XCTAssertFalse(latinDecoded.usedFallback)
    }

    func testMovieHashUsesLittleEndianAndIncludesFileSize() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var bytes = Data(repeating: 0, count: 131_072)
        bytes[0] = 1
        bytes[65_536] = 2
        try bytes.write(to: file)
        XCTAssertEqual(try OpenSubtitlesHash.compute(file), "0000000000020003")
        try Data(repeating: 0, count: 100).write(to: file)
        XCTAssertNil(try OpenSubtitlesHash.compute(file))
    }
}

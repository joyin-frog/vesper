import Foundation
import XCTest
@testable import Vesper

final class AITranslationTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vesper-ai-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        MockAIURLProtocol.handler = nil
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // MARK: - Mock URLProtocol

    private final class MockAIURLProtocol: URLProtocol, @unchecked Sendable {
        nonisolated(unsafe) static var handler: (@Sendable (URLRequest) throws -> (HTTPURLResponse, Data))?

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let handler = Self.handler else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            do {
                let (response, data) = try handler(request)
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }

        override func stopLoading() {}
    }

    private func makeMockSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockAIURLProtocol.self]
        return URLSession(configuration: config)
    }

    private static func wrapOpenAIContent(_ content: String) -> Data {
        struct Payload: Encodable {
            struct Choice: Encodable {
                struct Msg: Encodable { let role: String; let content: String }
                let message: Msg
            }
            let choices: [Choice]
        }
        return (try? JSONEncoder().encode(Payload(choices: [.init(message: .init(role: "assistant", content: content))]))) ?? Data()
    }

    private final class RequestCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func increment() -> Int {
            lock.lock()
            defer { lock.unlock() }
            count += 1
            return count
        }
        var value: Int {
            lock.lock()
            defer { lock.unlock() }
            return count
        }
    }

    private final class RecordedBatches: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [[Int]] = []
        func append(_ ids: [Int]) {
            lock.lock()
            defer { lock.unlock() }
            list.append(ids)
        }
        var snapshot: [[Int]] {
            lock.lock()
            defer { lock.unlock() }
            return list
        }
    }

    private struct FakeTranslator: TranslatorProvider {
        let meta = ProviderMeta(id: "fake-ai", displayName: "Fake AI", mode: .byok)
        let recorded: RecordedBatches
        let onBatch: (@Sendable (TranslationBatchRequest) async -> ProviderResult<TranslationBatchResponse>)?

        func verify() async -> ProviderHealth { .ready }

        func translate(batch: TranslationBatchRequest) async -> ProviderResult<TranslationBatchResponse> {
            recorded.append(batch.cues.map(\.id))
            if let onBatch {
                return await onBatch(batch)
            }
            var map: [Int: String] = [:]
            for cue in batch.cues {
                map[cue.id] = "译:\(cue.text)"
            }
            return .hit(TranslationBatchResponse(translations: map, promptTokens: 10, completionTokens: 10))
        }
    }

    // MARK: - 1. Strict JSON Parser & Binary-Split Retry

    func testStrictJSONParsingSupportsCodeFenceAndRejectsMissingIDs() {
        let valid = """
        ```json
        {"items":[{"id":1,"text":"你好"},{"id":2,"text":"世界"}]}
        ```
        """
        let parsed = OpenAICompatibleTranslator.parseTranslationJSON(valid, expectedIDs: [1, 2])
        XCTAssertEqual(parsed, [1: "你好", 2: "世界"])

        // Missing ID 2 must fail strict validation
        let dropped = #"{"items":[{"id":1,"text":"你好世界"}]}"#
        XCTAssertNil(OpenAICompatibleTranslator.parseTranslationJSON(dropped, expectedIDs: [1, 2]))
    }

    func testMissingLineTriggersBinarySplitRetryWithoutTimelineDrift() async {
        let counter = RequestCounter()
        MockAIURLProtocol.handler = { request in
            let callIndex = counter.increment()
            let http = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if callIndex == 1 {
                // First attempt intentionally drops cue 3 & 4 to trigger binary-split retry.
                return (http, Self.wrapOpenAIContent(#"{"items":[{"id":1,"text":"一"},{"id":2,"text":"二"}]}"#))
            } else if callIndex == 2 {
                // Left half [1, 2]
                return (http, Self.wrapOpenAIContent(#"{"items":[{"id":1,"text":"第一句"},{"id":2,"text":"第二句"}]}"#))
            } else {
                // Right half [3, 4]
                return (http, Self.wrapOpenAIContent(#"{"items":[{"id":3,"text":"第三句"},{"id":4,"text":"第四句"}]}"#))
            }
        }

        let settings = AITranslationSettings(enabled: true, preset: .deepSeek)
        let translator = OpenAICompatibleTranslator(
            settings: settings,
            session: makeMockSession(),
            apiKeyReader: { "sk-test-only" }
        )

        let batch = TranslationBatchRequest(
            cues: [
                TranslationCueInput(id: 1, text: "One"),
                TranslationCueInput(id: 2, text: "Two"),
                TranslationCueInput(id: 3, text: "Three"),
                TranslationCueInput(id: 4, text: "Four")
            ],
            contextBefore: [],
            context: TranslationContext(title: "Dune")
        )

        let result = await translator.translate(batch: batch)
        guard case .hit(let response) = result else {
            return XCTFail("Expected binary split retry to succeed, got \(result)")
        }
        XCTAssertEqual(counter.value, 3)
        XCTAssertEqual(response.translations, [1: "第一句", 2: "第二句", 3: "第三句", 4: "第四句"])
    }

    // MARK: - 2. Positioned ASS Effects Preservation & [T, T+180s] Priority Queue

    func testPositionedOverlayCuesArePreservedUntouched() async {
        let cues: [BilingualSubtitleMerger.Cue] = [
            .init(startMs: 1_000, endMs: 3_000, text: #"{\pos(320,80)}CHAPTER ONE"#, isPositionedOverlay: true),
            .init(startMs: 4_000, endMs: 6_000, text: "Hello there.", isPositionedOverlay: false),
            .init(startMs: 7_000, endMs: 9_000, text: "General Kenobi.", isPositionedOverlay: false)
        ]

        let cache = AITranslationCache(directory: tempDir)
        let engine = SubtitleTranslationEngine(cache: cache)
        let recorded = RecordedBatches()
        let translator = FakeTranslator(recorded: recorded, onBatch: nil)

        let result = await engine.translate(
            sourceCues: cues,
            context: TranslationContext(title: "Star Wars"),
            modelIdentifier: "fake:1",
            translator: translator,
            capabilities: .macOS,
            initialPlaybackSeconds: 0,
            batchSize: 10
        ) { _ in }

        guard case .hit(let snapshot) = result else {
            return XCTFail("Expected translation hit")
        }
        // Only dialogue indices [1, 2] should ever be sent to LLM; index 0 overlay stays verbatim.
        XCTAssertEqual(recorded.snapshot, [[1, 2]])
        XCTAssertEqual(snapshot.translatedCues[0], cues[0])
        XCTAssertEqual(snapshot.translatedCues[1].text, "译:Hello there.")
        XCTAssertEqual(snapshot.translatedCues[2].text, "译:General Kenobi.")
    }

    func testPlaybackWindowPrioritizesCurrentPositionPlus180SecondsFirst() {
        // 6 batches spanning 0s..600s (each 100s)
        var cues: [BilingualSubtitleMerger.Cue] = []
        for i in 0..<12 {
            let startMs = i * 50_000
            cues.append(.init(startMs: startMs, endMs: startMs + 45_000, text: "Line \(i)"))
        }
        let batches = SubtitleTranslationEngine.buildBatches(from: cues, batchSize: 2)
        XCTAssertEqual(batches.count, 6)

        // Viewer is at T = 260s -> window [260s, 440s] covers batches 2 (200-295s), 3 (300-395s), 4 (400-495s),
        // followed by forward batch 5 (500-595s), then earlier batches 0, 1.
        let order = SubtitleTranslationEngine.prioritizeBatchIndices(
            batches: batches,
            pendingBatchIndices: Set(batches.map(\.batchIndex)),
            playbackPositionSeconds: 260,
            lookaheadSeconds: 180
        )
        XCTAssertEqual(order, [2, 3, 4, 5, 0, 1])
    }

    // MARK: - 3. Persistent Cache Hit (0ms / Zero Network) & Clear

    func testTranslationCacheHitsWithoutCallingTranslatorOnReopen() async {
        let cues: [BilingualSubtitleMerger.Cue] = [
            .init(startMs: 1_000, endMs: 2_000, text: "First line"),
            .init(startMs: 3_000, endMs: 4_000, text: "Second line")
        ]
        let cache = AITranslationCache(directory: tempDir)
        let engine = SubtitleTranslationEngine(cache: cache)
        let recorded = RecordedBatches()
        let translator = FakeTranslator(recorded: recorded, onBatch: nil)

        // First run populates cache
        _ = await engine.translate(
            sourceCues: cues,
            context: TranslationContext(title: "Arrival"),
            modelIdentifier: "deepseek:deepseek-chat",
            translator: translator,
            capabilities: .macOS,
            initialPlaybackSeconds: 0,
            batchSize: 10
        ) { _ in }
        XCTAssertEqual(recorded.snapshot.count, 1)
        let bytes = await cache.totalBytes()
        XCTAssertGreaterThan(bytes, 0)

        // Second run must hit cache directly with zero translator invocations
        let secondRun = await engine.translate(
            sourceCues: cues,
            context: TranslationContext(title: "Arrival"),
            modelIdentifier: "deepseek:deepseek-chat",
            translator: translator,
            capabilities: .macOS,
            initialPlaybackSeconds: 0,
            batchSize: 10
        ) { _ in }
        XCTAssertEqual(recorded.snapshot.count, 1)
        XCTAssertEqual(secondRun.value?.fromCache, true)
        XCTAssertEqual(secondRun.value?.translatedCues.map(\.text), ["译:First line", "译:Second line"])

        await cache.clearAll()
        let afterClear = await cache.totalBytes()
        XCTAssertEqual(afterClear, 0)
    }

    // MARK: - 4. Platform Capability Filtering for Local Ollama

    func testOllamaPresetFilteredOutOnIOSCapabilities() {
        let macPresets = AITranslationPreset.availablePresets(for: .macOS)
        let iosPresets = AITranslationPreset.availablePresets(for: .iOS)
        XCTAssertTrue(macPresets.contains(.ollama))
        XCTAssertFalse(iosPresets.contains(.ollama))
    }

    // MARK: - 5. VesperConfiguration Round-Trip & Zero Secret Leakage

    func testConfigurationExportIncludesProviderAndAIPresetsWithoutAnySecrets() throws {
        let aiSettings = AITranslationSettings(
            enabled: true,
            autoFallbackWhenMissingChinese: true,
            preset: .geminiFlash,
            customBaseURL: "",
            model: "gemini-2.5-flash",
            targetLanguage: "简体中文"
        )
        let config = VesperConfiguration(
            policy: .direct,
            autoBilingualSubtitles: true,
            autoDownloadSubtitlesEnabled: true,
            builtinPublicSubtitleEnabled: true,
            subtitleProviderOrder: [.openSubtitles, .assrt, .builtinPublic],
            aiTranslationSettings: aiSettings
        )

        let data = try JSONEncoder().encode(config)
        let jsonString = String(decoding: data, as: UTF8.self).lowercased()
        XCTAssertFalse(jsonString.contains("apikey"))
        XCTAssertFalse(jsonString.contains("api_key"))
        XCTAssertFalse(jsonString.contains("token"))
        XCTAssertFalse(jsonString.contains("password"))
        XCTAssertFalse(jsonString.contains("secret"))

        let decoded = try VesperConfiguration.decode(from: data)
        XCTAssertEqual(decoded.subtitleProviderOrder, [.openSubtitles, .assrt, .builtinPublic])
        XCTAssertTrue(decoded.builtinPublicSubtitleEnabled)
        XCTAssertEqual(decoded.aiTranslationSettings, aiSettings)

        // Legacy v1 JSON missing Step 4 fields must still decode cleanly with safe defaults.
        let legacyJSON = Data(#"{"version":1,"policy":"direct"}"#.utf8)
        let legacyDecoded = try VesperConfiguration.decode(from: legacyJSON)
        XCTAssertEqual(legacyDecoded.subtitleProviderOrder, SubtitleProviderKind.defaultPriorityOrder)
        XCTAssertFalse(legacyDecoded.builtinPublicSubtitleEnabled)
        XCTAssertEqual(legacyDecoded.aiTranslationSettings, AITranslationSettings())
    }
}

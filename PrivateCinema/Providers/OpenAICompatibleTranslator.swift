import Foundation

/// OpenAI Chat Completions compatible `TranslatorProvider` (BYOK / Local Ollama).
///
/// Enforces strict structured JSON (`{"items":[{"id":1,"text":"..."}]}`) and automatically performs
/// up to 2 levels of binary-split retry whenever a model drops, merges, or misformats lines,
/// guaranteeing zero timeline drift.
struct OpenAICompatibleTranslator: TranslatorProvider {
    static let maxBinarySplitDepth = 2

    let meta: ProviderMeta
    let settings: AITranslationSettings
    private let session: URLSession
    private let apiKeyReader: @Sendable () async -> String?

    init(
        settings: AITranslationSettings,
        session: URLSession = Self.defaultSession,
        apiKeyReader: @escaping @Sendable () async -> String? = { await AITranslationCredentials.readAPIKey() }
    ) {
        self.settings = settings
        self.session = session
        self.apiKeyReader = apiKeyReader
        self.meta = ProviderMeta(
            id: "ai-\(settings.preset.rawValue)",
            displayName: settings.preset.displayName,
            mode: settings.preset.providerMode,
            supportsChineseEffects: false,
            requiresCredentials: settings.preset.requiresAPIKey
        )
    }

    static let defaultSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 45
        config.timeoutIntervalForResource = 90
        return URLSession(configuration: config)
    }()

    // MARK: - Verification

    func verify() async -> ProviderHealth {
        guard let baseURL = settings.resolvedBaseURL else {
            return .failing(reason: "Base URL 无效或非 HTTPS/本机地址")
        }
        let key = (await apiKeyReader() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if settings.preset.requiresAPIKey && key.isEmpty {
            return .unconfigured
        }

        // First try lightweight `/models` check; if unsupported (404/405), fall back to a tiny 1-cue translation ping.
        let modelsURL = Self.endpointURL(baseURL: baseURL, suffix: "models")
        var req = URLRequest(url: modelsURL, timeoutInterval: 12)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if !key.isEmpty {
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        do {
            let (_, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                return .failing(reason: "未收到有效响应")
            }
            switch http.statusCode {
            case 200..<300:
                return .ready
            case 401, 403:
                return .failing(reason: "API Key 鉴权失败")
            case 429:
                return .ready
            case 404, 405:
                let ping = TranslationBatchRequest(
                    cues: [TranslationCueInput(id: 1, text: "Hello.")],
                    contextBefore: [],
                    context: TranslationContext(title: "Test", targetLanguage: settings.resolvedTargetLanguage)
                )
                switch await translateSingleAttempt(batch: ping, baseURL: baseURL, apiKey: key) {
                case .hit: return .ready
                case .miss: return .failing(reason: "模型返回空结果")
                case .failure(.authFailed): return .failing(reason: "API Key 鉴权失败")
                case .failure(.rateLimited): return .ready
                case .failure(let err): return .failing(reason: err.localizedDescription)
                }
            default:
                return .failing(reason: "服务返回 HTTP \(http.statusCode)")
            }
        } catch {
            return .failing(reason: "无法连接到 \(baseURL.host ?? "端点")")
        }
    }

    // MARK: - Batch Translation with Binary Split Fallback

    func translate(batch: TranslationBatchRequest) async -> ProviderResult<TranslationBatchResponse> {
        guard !batch.cues.isEmpty else {
            return .hit(TranslationBatchResponse(translations: [:], promptTokens: 0, completionTokens: 0))
        }
        guard let baseURL = settings.resolvedBaseURL else {
            return .failure(.unconfigured)
        }
        let key = (await apiKeyReader() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if settings.preset.requiresAPIKey && key.isEmpty {
            return .failure(.unconfigured)
        }
        return await translateWithSplitFallback(batch: batch, baseURL: baseURL, apiKey: key, depth: 0)
    }

    /// Optional lightweight first-pass proper-noun glossary builder from sampled dialogue lines.
    func extractGlossary(sampleLines: [String], context: TranslationContext) async -> [String: String] {
        guard !sampleLines.isEmpty, let baseURL = settings.resolvedBaseURL else { return [:] }
        let key = (await apiKeyReader() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if settings.preset.requiresAPIKey && key.isEmpty { return [:] }

        let sample = sampleLines.prefix(40).joined(separator: "\n")
        let system = """
        You extract a concise proper-noun glossary (character names, places, organizations) for movie subtitle translation into \(context.targetLanguage).
        Return ONLY valid JSON: {"glossary":{"Original":"Translated"}}. Keep at most 15 important terms.
        """
        let user = "Title: \(context.title)\nSample lines:\n\(sample)"
        guard let content = try? await performChatCompletion(
            baseURL: baseURL,
            apiKey: key,
            systemPrompt: system,
            userPrompt: user,
            temperature: 0.1
        ).content else {
            return [:]
        }
        return Self.parseGlossaryJSON(content)
    }

    private func translateWithSplitFallback(
        batch: TranslationBatchRequest,
        baseURL: URL,
        apiKey: String,
        depth: Int
    ) async -> ProviderResult<TranslationBatchResponse> {
        let attempt = await translateSingleAttempt(batch: batch, baseURL: baseURL, apiKey: apiKey)
        switch attempt {
        case .hit(let response):
            return .hit(response)
        case .failure(.authFailed), .failure(.unconfigured), .failure(.rateLimited):
            // Never split on credential or quota failures.
            return attempt
        case .miss, .failure:
            // On malformed JSON, missing/merged cue IDs, or transient parse error, bisect up to `maxBinarySplitDepth`.
            if batch.cues.count > 1 && depth < Self.maxBinarySplitDepth {
                let mid = batch.cues.count / 2
                let leftCues = Array(batch.cues[..<mid])
                let rightCues = Array(batch.cues[mid...])
                let rightContext = Array((batch.contextBefore + leftCues.map(\.text)).suffix(4))

                let leftBatch = TranslationBatchRequest(
                    cues: leftCues,
                    contextBefore: batch.contextBefore,
                    context: batch.context
                )
                let rightBatch = TranslationBatchRequest(
                    cues: rightCues,
                    contextBefore: rightContext,
                    context: batch.context
                )

                let leftRes = await translateWithSplitFallback(batch: leftBatch, baseURL: baseURL, apiKey: apiKey, depth: depth + 1)
                let rightRes = await translateWithSplitFallback(batch: rightBatch, baseURL: baseURL, apiKey: apiKey, depth: depth + 1)

                // Propagate hard auth/quota errors cleanly; otherwise merge partial successes with original text fallback.
                if case .failure(let err) = leftRes, (err == .authFailed || err.isRateLimit) { return .failure(err) }
                if case .failure(let err) = rightRes, (err == .authFailed || err.isRateLimit) { return .failure(err) }

                var merged: [Int: String] = [:]
                for cue in batch.cues {
                    merged[cue.id] = cue.text
                }
                if case .hit(let l) = leftRes {
                    for (k, v) in l.translations { merged[k] = v }
                }
                if case .hit(let r) = rightRes {
                    for (k, v) in r.translations { merged[k] = v }
                }
                let promptTokens = (leftRes.value?.promptTokens ?? 0) + (rightRes.value?.promptTokens ?? 0)
                let completionTokens = (leftRes.value?.completionTokens ?? 0) + (rightRes.value?.completionTokens ?? 0)
                return .hit(TranslationBatchResponse(
                    translations: merged,
                    promptTokens: promptTokens > 0 ? promptTokens : nil,
                    completionTokens: completionTokens > 0 ? completionTokens : nil
                ))
            }

            // Leaf fallback: preserve original text for the failing cue(s) so whole-movie translation never aborts or shifts.
            var passthrough: [Int: String] = [:]
            for cue in batch.cues {
                passthrough[cue.id] = cue.text
            }
            return .hit(TranslationBatchResponse(translations: passthrough, promptTokens: nil, completionTokens: nil))
        }
    }

    private func translateSingleAttempt(
        batch: TranslationBatchRequest,
        baseURL: URL,
        apiKey: String
    ) async -> ProviderResult<TranslationBatchResponse> {
        let (systemPrompt, userPrompt) = Self.buildPrompts(for: batch)
        do {
            let reply = try await performChatCompletion(
                baseURL: baseURL,
                apiKey: apiKey,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                temperature: 0.2
            )
            let expectedIDs = Set(batch.cues.map(\.id))
            guard let parsed = Self.parseTranslationJSON(reply.content, expectedIDs: expectedIDs) else {
                return .failure(.invalidOutput)
            }
            return .hit(TranslationBatchResponse(
                translations: parsed,
                promptTokens: reply.promptTokens,
                completionTokens: reply.completionTokens
            ))
        } catch let error as ProviderError {
            return .failure(error)
        } catch {
            return .failure(.network(code: (error as? URLError)?.errorCode))
        }
    }

    // MARK: - HTTP Execution

    private struct CompletionReply {
        let content: String
        let promptTokens: Int?
        let completionTokens: Int?
    }

    private func performChatCompletion(
        baseURL: URL,
        apiKey: String,
        systemPrompt: String,
        userPrompt: String,
        temperature: Double
    ) async throws -> CompletionReply {
        let url = Self.endpointURL(baseURL: baseURL, suffix: "chat/completions")
        var request = URLRequest(url: url, timeoutInterval: 45)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let payload = ChatRequest(
            model: settings.resolvedModel,
            temperature: temperature,
            responseFormat: ResponseFormat(type: "json_object"),
            messages: [
                ChatMessage(role: "system", content: systemPrompt),
                ChatMessage(role: "user", content: userPrompt)
            ]
        )
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else {
            throw ProviderError.invalidOutput
        }
        switch http.statusCode {
        case 200..<300:
            break
        case 401, 403:
            throw ProviderError.authFailed
        case 429:
            let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
            throw ProviderError.rateLimited(retryAfterSeconds: retryAfter)
        default:
            throw ProviderError.network(code: http.statusCode)
        }

        guard let decoded = try? JSONDecoder().decode(ChatResponse.self, from: data),
              let content = decoded.choices.first?.message.content,
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ProviderError.invalidOutput
        }
        return CompletionReply(
            content: content,
            promptTokens: decoded.usage?.promptTokens,
            completionTokens: decoded.usage?.completionTokens
        )
    }

    // MARK: - Prompting & Strict JSON Parsing (Testable Pure Helpers)

    static func endpointURL(baseURL: URL, suffix: String) -> URL {
        let raw = baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if raw.hasSuffix("/chat/completions") && suffix == "chat/completions" {
            return baseURL
        }
        return URL(string: "\(raw)/\(suffix)") ?? baseURL.appendingPathComponent(suffix)
    }

    static func buildPrompts(for batch: TranslationBatchRequest) -> (system: String, user: String) {
        let ctx = batch.context
        var metaLines: [String] = ["Title: \(ctx.title)"]
        if let year = ctx.year { metaLines.append("Year: \(year)") }
        if !ctx.genres.isEmpty { metaLines.append("Genres: \(ctx.genres.joined(separator: ", "))") }
        if let sourceLang = ctx.sourceLanguage, !sourceLang.isEmpty { metaLines.append("Source language: \(sourceLang)") }
        metaLines.append("Target language: \(ctx.targetLanguage)")

        var glossaryBlock = ""
        if !ctx.glossary.isEmpty {
            let pairs = ctx.glossary.keys.sorted().map { "\($0) => \(ctx.glossary[$0] ?? "")" }.joined(separator: "; ")
            glossaryBlock = "\nGlossary (must follow consistently): \(pairs)"
        }

        let system = """
        You are a professional theatrical film subtitle translator translating into natural, concise \(ctx.targetLanguage).
        Rules:
        1. Translate EVERY item in `items` strictly one-to-one by `id`. Never merge, split, skip, or reorder IDs.
        2. Keep subtitle dialogue concise, idiomatic, and suitable for on-screen reading. Preserve speaker dashes (`- `) if present.
        3. Use `context_before` only for tone/pronoun continuity; DO NOT include `context_before` in output.
        4. Respond ONLY with valid JSON matching: {"items":[{"id":1,"text":"..."}]}.\(glossaryBlock)
        """

        let payload = PromptInputPayload(
            metadata: metaLines.joined(separator: " | "),
            contextBefore: batch.contextBefore,
            items: batch.cues
        )
        let encoded = (try? JSONEncoder().encode(payload)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return (system, encoded)
    }

    /// Strictly parses `{"items":[{"id":1,"text":"..."}]}` (tolerating markdown code fences) and
    /// verifies exact 1-to-1 coverage of `expectedIDs` with non-empty translated text.
    static func parseTranslationJSON(_ raw: String, expectedIDs: Set<Int>) -> [Int: String]? {
        let cleaned = stripCodeFence(raw)
        guard let data = cleaned.data(using: .utf8) else { return nil }
        guard let envelope = try? JSONDecoder().decode(TranslationEnvelope.self, from: data) else {
            return nil
        }
        guard envelope.items.count == expectedIDs.count else { return nil }
        var map: [Int: String] = [:]
        map.reserveCapacity(expectedIDs.count)
        for item in envelope.items {
            guard expectedIDs.contains(item.id) else { return nil }
            let trimmed = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            map[item.id] = trimmed
        }
        guard map.count == expectedIDs.count else { return nil }
        return map
    }

    static func parseGlossaryJSON(_ raw: String) -> [String: String] {
        struct GlossaryEnvelope: Decodable {
            let glossary: [String: String]?
        }
        let cleaned = stripCodeFence(raw)
        guard let data = cleaned.data(using: .utf8),
              let envelope = try? JSONDecoder().decode(GlossaryEnvelope.self, from: data),
              let rawMap = envelope.glossary else {
            return [:]
        }
        var clean: [String: String] = [:]
        for (k, v) in rawMap {
            let kt = k.trimmingCharacters(in: .whitespacesAndNewlines)
            let vt = v.trimmingCharacters(in: .whitespacesAndNewlines)
            if !kt.isEmpty && !vt.isEmpty {
                clean[kt] = vt
            }
        }
        return clean
    }

    private static func stripCodeFence(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            if let newline = text.firstIndex(of: "\n") {
                text = String(text[text.index(after: newline)...])
            }
            if text.hasSuffix("```") {
                text = String(text.dropLast(3))
            }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let firstBrace = text.firstIndex(of: "{"), let lastBrace = text.lastIndex(of: "}") {
            return String(text[firstBrace...lastBrace])
        }
        return text
    }

    // MARK: - Wire Schemas

    private struct PromptInputPayload: Encodable {
        let metadata: String
        let contextBefore: [String]
        let items: [TranslationCueInput]

        enum CodingKeys: String, CodingKey {
            case metadata
            case contextBefore = "context_before"
            case items
        }
    }

    private struct ChatRequest: Encodable {
        let model: String
        let temperature: Double
        let responseFormat: ResponseFormat
        let messages: [ChatMessage]

        enum CodingKeys: String, CodingKey {
            case model, temperature, messages
            case responseFormat = "response_format"
        }
    }

    private struct ResponseFormat: Encodable {
        let type: String
    }

    private struct ChatMessage: Codable {
        let role: String
        let content: String
    }

    private struct ChatResponse: Decodable {
        struct Choice: Decodable {
            let message: ChatMessage
        }
        struct Usage: Decodable {
            let promptTokens: Int?
            let completionTokens: Int?
            enum CodingKeys: String, CodingKey {
                case promptTokens = "prompt_tokens"
                case completionTokens = "completion_tokens"
            }
        }
        let choices: [Choice]
        let usage: Usage?
    }

    private struct TranslationEnvelope: Decodable {
        struct Item: Decodable {
            let id: Int
            let text: String
        }
        let items: [Item]
    }
}

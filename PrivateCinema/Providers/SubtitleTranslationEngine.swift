import Foundation

/// Playback-aware sliding-window AI subtitle translation engine (`actor`).
///
/// Pipeline:
/// 1. Preserves positioned ASS effect/sign cues (`isPositionedOverlay == true`) untouched.
/// 2. Batches translatable dialogue cues into windows of `25...35` lines with `3...5` read-only `contextBefore` lines.
/// 3. Prioritizes batches overlapping `[T, T + 180s]` around the active playback/seek position `T` so the viewer
///    receives translated subtitles in seconds, then silently completes the rest with bounded concurrency.
/// 4. Incrementally persists every completed batch to `AITranslationCache` so re-opens hit cache in 0ms.
actor SubtitleTranslationEngine {
    struct Batch: Equatable, Sendable {
        let batchIndex: Int
        /// Indices into the original `sourceCues` array.
        let cueIndices: [Int]
        let startMs: Int
        let endMs: Int
        let contextBefore: [String]
    }

    struct ProgressSnapshot: Sendable {
        let translatedCues: [BilingualSubtitleMerger.Cue]
        let sourceCues: [BilingualSubtitleMerger.Cue]
        let completedDialogueCount: Int
        let totalDialogueCount: Int
        let isComplete: Bool
        let fromCache: Bool
    }

    private var activePlaybackSeconds: Double = 0
    private let cache: AITranslationCache

    init(cache: AITranslationCache = .shared) {
        self.cache = cache
    }

    func updatePlaybackPosition(_ seconds: Double) {
        activePlaybackSeconds = max(0, seconds)
    }

    // MARK: - Pure Testable Planning & Composition Helpers

    static func buildBatches(
        from cues: [BilingualSubtitleMerger.Cue],
        batchSize: Int = 30,
        contextWindow: Int = 4
    ) -> [Batch] {
        let safeBatchSize = max(1, batchSize)
        let dialogueIndices = cues.indices.filter { !cues[$0].isPositionedOverlay }
        guard !dialogueIndices.isEmpty else { return [] }

        var batches: [Batch] = []
        var offset = 0
        var batchIndex = 0
        while offset < dialogueIndices.count {
            let end = min(offset + safeBatchSize, dialogueIndices.count)
            let slice = Array(dialogueIndices[offset..<end])
            let contextStart = max(0, offset - contextWindow)
            let contextBefore = dialogueIndices[contextStart..<offset].map { cues[$0].text }
            let startMs = slice.first.map { cues[$0].startMs } ?? 0
            let endMs = slice.last.map { cues[$0].endMs } ?? startMs
            batches.append(Batch(
                batchIndex: batchIndex,
                cueIndices: slice,
                startMs: startMs,
                endMs: endMs,
                contextBefore: contextBefore
            ))
            offset = end
            batchIndex += 1
        }
        return batches
    }

    /// Orders remaining batch indices so `[T, T + lookaheadSeconds]` executes first,
    /// followed by later batches forward, and finally earlier batches before `T`.
    static func prioritizeBatchIndices(
        batches: [Batch],
        pendingBatchIndices: Set<Int>,
        playbackPositionSeconds: Double,
        lookaheadSeconds: Double = 180
    ) -> [Int] {
        let tMs = Int(max(0, playbackPositionSeconds) * 1000)
        let windowEndMs = tMs + Int(max(30, lookaheadSeconds) * 1000)

        let pending = batches.filter { pendingBatchIndices.contains($0.batchIndex) }
        var immediate: [Batch] = []
        var forward: [Batch] = []
        var earlier: [Batch] = []

        for batch in pending {
            let overlapsWindow = batch.endMs >= tMs && batch.startMs <= windowEndMs
            if overlapsWindow {
                immediate.append(batch)
            } else if batch.startMs > windowEndMs {
                forward.append(batch)
            } else {
                earlier.append(batch)
            }
        }
        immediate.sort { $0.startMs < $1.startMs }
        forward.sort { $0.startMs < $1.startMs }
        earlier.sort { $0.startMs < $1.startMs }
        return (immediate + forward + earlier).map(\.batchIndex)
    }

    /// Composes full cue timeline:
    /// - Positioned overlay ASS cues pass through untouched (`isPositionedOverlay == true`)
    /// - Translated dialogue cues carry the AI translation
    /// - Untranslated dialogue cues (not yet reached) fall back cleanly to source text so timing never shifts
    static func composeTranslatedCues(
        sourceCues: [BilingualSubtitleMerger.Cue],
        translationsByIndex: [Int: String]
    ) -> [BilingualSubtitleMerger.Cue] {
        sourceCues.enumerated().map { index, cue in
            if cue.isPositionedOverlay {
                return cue
            }
            let translated = translationsByIndex[index] ?? cue.text
            return BilingualSubtitleMerger.Cue(
                startMs: cue.startMs,
                endMs: cue.endMs,
                text: translated,
                isPositionedOverlay: false
            )
        }
    }

    static func canonicalSourceDigestText(cues: [BilingualSubtitleMerger.Cue]) -> String {
        cues.map { "\($0.startMs)-\($0.endMs)|\($0.isPositionedOverlay ? 1 : 0)|\($0.text)" }
            .joined(separator: "\n")
    }

    // MARK: - Execution Pipeline

    func translate(
        sourceCues: [BilingualSubtitleMerger.Cue],
        context: TranslationContext,
        modelIdentifier: String,
        translator: any TranslatorProvider,
        capabilities: PlatformCapabilities,
        initialPlaybackSeconds: Double,
        batchSize: Int = 30,
        onUpdate: @Sendable (ProgressSnapshot) async -> Void
    ) async -> ProviderResult<ProgressSnapshot> {
        activePlaybackSeconds = max(0, initialPlaybackSeconds)
        let batches = Self.buildBatches(from: sourceCues, batchSize: batchSize)
        let totalDialogue = batches.reduce(0) { $0 + $1.cueIndices.count }
        guard totalDialogue > 0 else {
            let empty = ProgressSnapshot(
                translatedCues: sourceCues,
                sourceCues: sourceCues,
                completedDialogueCount: 0,
                totalDialogueCount: 0,
                isComplete: true,
                fromCache: true
            )
            await onUpdate(empty)
            return .hit(empty)
        }

        let sourceFingerprint = Self.canonicalSourceDigestText(cues: sourceCues)
        let key = AITranslationCache.cacheKey(
            sourceSubtitleText: sourceFingerprint,
            targetLanguage: context.targetLanguage,
            modelIdentifier: modelIdentifier
        )

        var translationsByIndex: [Int: String] = [:]
        if let cached = await cache.load(key: key) {
            translationsByIndex = cached.translatedByIndex
            if cached.isComplete {
                let snapshot = ProgressSnapshot(
                    translatedCues: Self.composeTranslatedCues(sourceCues: sourceCues, translationsByIndex: translationsByIndex),
                    sourceCues: sourceCues,
                    completedDialogueCount: totalDialogue,
                    totalDialogueCount: totalDialogue,
                    isComplete: true,
                    fromCache: true
                )
                await onUpdate(snapshot)
                return .hit(snapshot)
            }
        }

        var pendingIndices = Set(batches.filter { batch in
            batch.cueIndices.contains { translationsByIndex[$0] == nil }
        }.map(\.batchIndex))

        // Emit any partial cached progress immediately before hitting network.
        if !translationsByIndex.isEmpty {
            let partial = ProgressSnapshot(
                translatedCues: Self.composeTranslatedCues(sourceCues: sourceCues, translationsByIndex: translationsByIndex),
                sourceCues: sourceCues,
                completedDialogueCount: min(translationsByIndex.count, totalDialogue),
                totalDialogueCount: totalDialogue,
                isComplete: false,
                fromCache: true
            )
            await onUpdate(partial)
        }

        // First-pass: always execute the immediate playback batch first so首屏字幕 lands fastest.
        let maxConcurrency = max(1, min(capabilities.maxBackgroundConcurrency, 3))
        var fatalError: ProviderError?

        while !pendingIndices.isEmpty {
            if Task.isCancelled {
                return .failure(.network(code: nil))
            }
            let prioritized = Self.prioritizeBatchIndices(
                batches: batches,
                pendingBatchIndices: pendingIndices,
                playbackPositionSeconds: activePlaybackSeconds
            )
            guard !prioritized.isEmpty else { break }

            // Wave size: 1 for the very first uncached window (minimal TTFT), then up to `maxConcurrency`.
            let waveSize = translationsByIndex.isEmpty ? 1 : maxConcurrency
            let waveIndices = Array(prioritized.prefix(waveSize))
            for idx in waveIndices {
                pendingIndices.remove(idx)
            }

            let waveBatches = waveIndices.map { batches[$0] }
            let results = await executeWave(
                waveBatches,
                sourceCues: sourceCues,
                existingTranslations: translationsByIndex,
                context: context,
                translator: translator
            )

            var newlyAdded: [Int: String] = [:]
            for (_, result) in results {
                switch result {
                case .hit(let response):
                    for (cueIdx, text) in response.translations {
                        translationsByIndex[cueIdx] = text
                        newlyAdded[cueIdx] = text
                    }
                case .miss:
                    break
                case .failure(let error):
                    if error == .authFailed || error == .unconfigured || error.isRateLimit {
                        fatalError = error
                    }
                }
            }

            if !newlyAdded.isEmpty {
                _ = await cache.mergeAndSave(
                    key: key,
                    targetLanguage: context.targetLanguage,
                    modelIdentifier: modelIdentifier,
                    totalDialogueCount: totalDialogue,
                    newTranslations: newlyAdded
                )
                let completed = min(translationsByIndex.count, totalDialogue)
                let snapshot = ProgressSnapshot(
                    translatedCues: Self.composeTranslatedCues(sourceCues: sourceCues, translationsByIndex: translationsByIndex),
                    sourceCues: sourceCues,
                    completedDialogueCount: completed,
                    totalDialogueCount: totalDialogue,
                    isComplete: pendingIndices.isEmpty && fatalError == nil,
                    fromCache: false
                )
                await onUpdate(snapshot)
            }

            if let fatalError {
                return .failure(fatalError)
            }
        }

        let finalSnapshot = ProgressSnapshot(
            translatedCues: Self.composeTranslatedCues(sourceCues: sourceCues, translationsByIndex: translationsByIndex),
            sourceCues: sourceCues,
            completedDialogueCount: min(translationsByIndex.count, totalDialogue),
            totalDialogueCount: totalDialogue,
            isComplete: true,
            fromCache: false
        )
        return .hit(finalSnapshot)
    }

    private func executeWave(
        _ waveBatches: [Batch],
        sourceCues: [BilingualSubtitleMerger.Cue],
        existingTranslations: [Int: String],
        context: TranslationContext,
        translator: any TranslatorProvider
    ) async -> [(Int, ProviderResult<TranslationBatchResponse>)] {
        await withTaskGroup(of: (Int, ProviderResult<TranslationBatchResponse>).self) { group in
            for batch in waveBatches {
                let missingInputs = batch.cueIndices.compactMap { idx -> TranslationCueInput? in
                    guard existingTranslations[idx] == nil else { return nil }
                    return TranslationCueInput(id: idx, text: sourceCues[idx].text)
                }
                guard !missingInputs.isEmpty else { continue }
                let request = TranslationBatchRequest(
                    cues: missingInputs,
                    contextBefore: batch.contextBefore,
                    context: context
                )
                group.addTask {
                    let result = await translator.translate(batch: request)
                    return (batch.batchIndex, result)
                }
            }
            var collected: [(Int, ProviderResult<TranslationBatchResponse>)] = []
            for await item in group {
                collected.append(item)
            }
            return collected.sorted { $0.0 < $1.0 }
        }
    }
}

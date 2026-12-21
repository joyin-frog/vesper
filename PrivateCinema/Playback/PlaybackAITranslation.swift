import Foundation

extension PlaybackSession {
    enum AITranslationState: Equatable {
        case idle
        case translating(completed: Int, total: Int)
        case completed
        case failed(String)

        var isRunning: Bool {
            if case .translating = self { return true }
            return false
        }

        var shortLabel: String? {
            switch self {
            case .idle:
                return nil
            case .translating(let completed, let total):
                guard total > 0 else { return "AI 翻译中…" }
                let pct = min(100, Int((Double(completed) / Double(total) * 100.0).rounded()))
                return "AI 翻译 \(pct)%"
            case .completed:
                return "AI 双语"
            case .failed:
                return nil
            }
        }
    }

    /// True when the active media has at least one translatable non-Chinese text subtitle track.
    var canOfferAITranslation: Bool {
        current != nil && pickForeignTextTrackForAITranslation() != nil
    }

    /// True when no Chinese text track is present while a translatable foreign text track exists,
    /// used to subtly highlight the "AI 翻译字幕" button in the player subtitle menu.
    var shouldHighlightAITranslation: Bool {
        guard canOfferAITranslation else { return false }
        return !hasChineseTextSubtitleTrack
    }

    var hasChineseTextSubtitleTrack: Bool {
        lastSubtitleCandidates.contains { candidate in
            !TrackSelector.isBitmapCodec(candidate.codec)
                && TrackSelector.normalizeLanguage(candidate.language) == "zho"
        }
    }

    func pickForeignTextTrackForAITranslation() -> TrackSelector.SubtitleCandidate? {
        // 1. Prefer the currently selected primary track if it is non-bitmap & non-Chinese.
        if let activeID = primarySubtitleID ?? subtitles.first(where: \.selected)?.id,
           let active = subtitleCandidateForMemory(id: activeID),
           !TrackSelector.isBitmapCodec(active.codec),
           TrackSelector.normalizeLanguage(active.language) != "zho" {
            return active
        }
        // 2. Otherwise prefer an English text track, or any non-Chinese non-forced text track.
        let foreignText = lastSubtitleCandidates.filter { candidate in
            !TrackSelector.isBitmapCodec(candidate.codec)
                && !candidate.isForced
                && TrackSelector.normalizeLanguage(candidate.language) != "zho"
        }
        if let english = foreignText.first(where: { TrackSelector.normalizeLanguage($0.language) == "eng" }) {
            return english
        }
        return foreignText.first
    }

    func cancelAITranslation() {
        aiTranslationTask?.cancel()
        aiTranslationTask = nil
        aiTranslationGeneration = UUID()
        if aiTranslationState.isRunning {
            aiTranslationState = .idle
        }
    }

    func notifyAITranslationPlaybackPosition(_ seconds: Double) {
        guard aiTranslationState.isRunning else { return }
        let engine = aiTranslationEngine
        Task {
            await engine.updatePlaybackPosition(seconds)
        }
    }

    /// Starts playback-prioritized AI subtitle translation for the active foreign text track,
    /// progressively mounting translated Chinese + original foreign cues via flicker-free ASS swap.
    func startAITranslationForCurrentSubtitle(
        settings: AITranslationSettings,
        capabilities: PlatformCapabilities,
        translatorOverride: (any TranslatorProvider)? = nil
    ) {
        guard let request = current else { return }
        guard let sourceTrack = pickForeignTextTrackForAITranslation() else {
            showControlNotice("当前影片没有可翻译的外语文本字幕")
            return
        }

        aiTranslationTask?.cancel()
        aiTranslationGeneration = UUID()
        let generation = aiTranslationGeneration
        let token = currentID
        let initialPosition = position
        let engine = aiTranslationEngine
        let translator: any TranslatorProvider = translatorOverride ?? OpenAICompatibleTranslator(settings: settings)
        let title = request.item?.name ?? self.title ?? request.url.deletingPathExtension().lastPathComponent
        let year = request.item?.productionYear
        let genres = request.item?.genres ?? []
        let sourceLang = sourceTrack.language
        let targetLang = settings.resolvedTargetLanguage
        let modelIdentifier = settings.modelIdentifier

        aiTranslationState = .translating(completed: 0, total: 1)
        showControlNotice("AI 正在优先翻译当前进度字幕…")

        aiTranslationTask = Task { [weak self] in
            guard let self else { return }
            guard let sourceCues = await self.resolveSubtitleCuesPublic(for: sourceTrack.id, request: request),
                  !sourceCues.isEmpty else {
                guard self.currentID == token, self.aiTranslationGeneration == generation else { return }
                self.aiTranslationState = .failed("无法提取原字幕文本")
                self.showControlNotice("无法提取原字幕文本")
                return
            }
            guard !Task.isCancelled, self.currentID == token, self.aiTranslationGeneration == generation else { return }

            let context = TranslationContext(
                title: title,
                year: year,
                genres: genres,
                sourceLanguage: sourceLang,
                targetLanguage: targetLang
            )

            let outcome = await engine.translate(
                sourceCues: sourceCues,
                context: context,
                modelIdentifier: modelIdentifier,
                translator: translator,
                capabilities: capabilities,
                initialPlaybackSeconds: initialPosition
            ) { [weak self] snapshot in
                await MainActor.run {
                    guard let self, self.currentID == token, self.aiTranslationGeneration == generation else { return }
                    let primaryKey = "ai-translated:\(sourceTrack.id)"
                    self.bilingualCueCache[primaryKey] = snapshot.translatedCues
                    self.bilingualCueCache[sourceTrack.id] = snapshot.sourceCues
                    self.primarySubtitleID = primaryKey
                    self.secondarySubtitleID = sourceTrack.id
                    self.smartSubtitleStatus = .aiTranslated
                    self.bilingualMergeGeneration = UUID()
                    self.mountComposedBilingualASSPublic(
                        primaryCues: snapshot.translatedCues,
                        secondaryCues: snapshot.sourceCues,
                        primaryID: primaryKey,
                        secondaryID: sourceTrack.id
                    )
                    if snapshot.isComplete {
                        self.aiTranslationState = .completed
                        if snapshot.fromCache {
                            self.showControlNotice("已秒开缓存的 AI 双语字幕")
                        } else {
                            self.showControlNotice("AI 双语字幕翻译完成")
                        }
                    } else {
                        self.aiTranslationState = .translating(
                            completed: snapshot.completedDialogueCount,
                            total: snapshot.totalDialogueCount
                        )
                    }
                }
            }

            guard !Task.isCancelled, self.currentID == token, self.aiTranslationGeneration == generation else { return }
            switch outcome {
            case .hit:
                self.aiTranslationState = .completed
            case .miss:
                self.aiTranslationState = .failed("AI 未返回有效译文")
                self.showControlNotice("AI 翻译未返回有效译文")
            case .failure(let error):
                self.aiTranslationState = .failed(error.localizedDescription)
                self.showControlNotice(error.localizedDescription)
            }
        }
    }
}

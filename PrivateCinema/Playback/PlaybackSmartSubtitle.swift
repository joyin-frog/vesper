import Foundation

extension PlaybackSession {
    /// Zero-config smart subtitle engine invoked after a primary subtitle is chosen automatically
    /// (or when the user re-enables smart mode / toggles "智能双语字幕").
    ///
    /// Pipeline:
    /// 1. Never stacks anything onto PGS/bitmap tracks (`pgsFallback`).
    /// 2. Content-verifies the primary track (`SubtitleContentClassifier`):
    ///    - Rich effects ASS -> lock untouched (`effectsPreserved`).
    ///    - Already Chinese+English bilingual text (even if untagged!) -> lock untouched (`nativeBilingual`).
    /// 3. When `autoBilingualSubtitles` is enabled and primary is single-language Chinese text:
    ///    - Pairs an existing English text track if present;
    ///    - Otherwise silently fetches a clean English SRT via OpenSubtitles, verifies content & `alass`
    ///      timestamp alignment against the Chinese track, caches it, and upgrades seamlessly to bilingual ASS.
    func runSmartSubtitleEngineIfNeeded(primaryID: String) {
        smartSubtitleTask?.cancel()
        smartSubtitleTask = nil
        smartSubtitleGeneration = UUID()

        guard let request = current, primaryID != "no" else {
            smartSubtitleStatus = .idle
            return
        }
        if isTrackBitmapPublic(primaryID) {
            smartSubtitleStatus = .pgsFallback
            return
        }

        let generation = smartSubtitleGeneration
        let token = currentID
        let wantsBilingual = autoBilingualSubtitles

        smartSubtitleTask = Task { [weak self] in
            guard let self else { return }
            guard let (primaryCues, primaryProfile) = await self.resolveAndClassifyTrack(trackID: primaryID, request: request) else {
                return
            }
            guard !Task.isCancelled, self.currentID == token, self.smartSubtitleGeneration == generation else { return }

            // Rescue untranslated foreign-language scenes from a container `Forced` text track strictly
            // in time gaps where the primary subtitle is silent (never overlapping existing dialogue).
            let enrichedPrimaryCues = await self.gapFillWithForcedTrackIfPresent(
                primaryID: primaryID,
                primaryCues: primaryCues,
                request: request,
                token: token,
                generation: generation
            )
            guard !Task.isCancelled, self.currentID == token, self.smartSubtitleGeneration == generation else { return }
            let didGapFill = enrichedPrimaryCues.count > primaryCues.count
            if !enrichedPrimaryCues.isEmpty {
                self.bilingualCueCache[primaryID] = enrichedPrimaryCues
            }

            switch primaryProfile.kind {
            case .styledEffectsASS:
                self.smartSubtitleStatus = .effectsPreserved
                if self.secondarySubtitleID != nil || self.activeMergedBilingualPath != nil {
                    self.teardownBilingualState(clearSecondaryID: true)
                    self.surface.dispatchCommand(["set", "secondary-sid", "no"])
                    self.applySubtitleScaleSettings()
                    self.refreshSubtitleTracksPresentation()
                }
                return

            case .singleTrackBilingual:
                self.smartSubtitleStatus = .nativeBilingual
                if self.secondarySubtitleID != nil || self.activeMergedBilingualPath != nil {
                    self.teardownBilingualState(clearSecondaryID: true)
                    self.surface.dispatchCommand(["set", "secondary-sid", "no"])
                    self.applySubtitleScaleSettings()
                    self.refreshSubtitleTracksPresentation()
                }
                if didGapFill {
                    self.mountGapFilledSingleTrack(primaryID: primaryID, cues: enrichedPrimaryCues, token: token, generation: generation)
                }
                return

            case .chineseText:
                let activeAudioLang = self.activeSpokenAudioLanguage()
                guard wantsBilingual else {
                    self.smartSubtitleStatus = .idle
                    if didGapFill {
                        self.mountGapFilledSingleTrack(primaryID: primaryID, cues: enrichedPrimaryCues, token: token, generation: generation)
                    }
                    return
                }
                // Scheme 2: Chinese-language films/dubs stay clean single-language Chinese.
                if activeAudioLang == "zho" {
                    if self.secondarySubtitleID != nil || self.activeMergedBilingualPath != nil {
                        self.teardownBilingualState(clearSecondaryID: true)
                        self.surface.dispatchCommand(["set", "secondary-sid", "no"])
                        self.surface.dispatchCommand(["set", "sid", primaryID])
                        self.applySubtitleScaleSettings()
                        self.refreshSubtitleTracksPresentation()
                    }
                    self.smartSubtitleStatus = .idle
                    if didGapFill {
                        self.mountGapFilledSingleTrack(primaryID: primaryID, cues: enrichedPrimaryCues, token: token, generation: generation)
                    }
                    return
                }
                // 1. Check if a secondary track is already selected & valid text.
                if let existingSecondaryID = self.secondarySubtitleID,
                   existingSecondaryID != primaryID,
                   !self.isTrackBitmapPublic(existingSecondaryID) {
                    if self.activeMergedBilingualPath != nil {
                        self.smartSubtitleStatus = .smartBilingual
                        if didGapFill {
                            self.refreshMergedBilingualASSIfNeeded()
                        }
                    }
                    return
                }
                // 2. Check existing text tracks in source matching the movie's spoken audio language
                //    (English for English films; matching native text track for Japanese/Korean/French/German films).
                if let primaryCandidate = self.subtitleCandidateForMemory(id: primaryID),
                   case .track(let companionCandidate) = TrackSelector.selectPreferredSecondarySubtitle(
                       from: self.lastSubtitleCandidates,
                       primary: primaryCandidate,
                       autoBilingual: true,
                       preference: nil,
                       audioLanguage: activeAudioLang
                   ),
                   !TrackSelector.isBitmapCodec(companionCandidate.codec) {
                    self.selectSecondarySubtitleTrack(companionCandidate.id, rememberForSeries: false)
                    self.smartSubtitleStatus = .smartBilingual
                    return
                }
                // 3. Only fetch an online English companion when the movie's spoken audio is English (or unknown);
                //    never force-fetch second-hand English for Japanese/Korean/French/German films.
                if activeAudioLang == nil || activeAudioLang == "eng" {
                    await self.fetchAndComposeEnglishCompanionIfPossible(
                        primaryID: primaryID,
                        primaryCues: enrichedPrimaryCues,
                        request: request,
                        token: token,
                        generation: generation
                    )
                } else {
                    self.smartSubtitleStatus = .idle
                }
                if didGapFill && self.activeMergedBilingualPath == nil {
                    self.mountGapFilledSingleTrack(primaryID: primaryID, cues: enrichedPrimaryCues, token: token, generation: generation)
                }

            case .englishText, .otherText:
                if wantsBilingual,
                   ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
                   !self.hasChineseTextSubtitleTrack,
                   let store = self.activeStore,
                   store.canUseAITranslation,
                   store.aiTranslationSettings.autoFallbackWhenMissingChinese {
                    self.startAITranslationForCurrentSubtitle(
                        settings: store.aiTranslationSettings,
                        capabilities: store.capabilities
                    )
                    return
                }
                self.smartSubtitleStatus = .idle
                if didGapFill {
                    self.mountGapFilledSingleTrack(primaryID: primaryID, cues: enrichedPrimaryCues, token: token, generation: generation)
                }

            case .emptyOrInvalid:
                self.smartSubtitleStatus = .idle
                if didGapFill {
                    self.mountGapFilledSingleTrack(primaryID: primaryID, cues: enrichedPrimaryCues, token: token, generation: generation)
                }
            }
        }
    }

    /// Resolves the canonical spoken language of the active audio track (falling back to the default
    /// main audio track when the selected track is untagged).
    func activeSpokenAudioLanguage(selectedAudioID: String? = nil) -> String? {
        let targetID = selectedAudioID ?? audioTracks.first(where: \.selected)?.id
        if let targetID,
           let selected = lastAudioCandidates.first(where: { $0.id == targetID }),
           let resolved = TrackSelector.resolvedAudioLanguage(for: selected) {
            return resolved
        }
        let mainTracks = lastAudioCandidates.filter { !TrackSelector.isCommentaryOrAD($0.title) }
        if let defaultTrack = mainTracks.first(where: \.isDefault),
           let resolved = TrackSelector.resolvedAudioLanguage(for: defaultTrack) {
            return resolved
        }
        for track in mainTracks {
            if let resolved = TrackSelector.resolvedAudioLanguage(for: track) {
                return resolved
            }
        }
        return nil
    }

    private func gapFillWithForcedTrackIfPresent(
        primaryID: String,
        primaryCues: [BilingualSubtitleMerger.Cue],
        request: Request,
        token: UUID,
        generation: UUID
    ) async -> [BilingualSubtitleMerger.Cue] {
        guard let forcedCandidate = findTextForcedCandidate(excluding: primaryID) else {
            return primaryCues
        }
        guard let forcedCues = await resolveSubtitleCuesPublic(for: forcedCandidate.id, request: request),
              !forcedCues.isEmpty,
              !Task.isCancelled, currentID == token, smartSubtitleGeneration == generation else {
            return primaryCues
        }
        let filled = await Task.detached(priority: .utility) {
            BilingualSubtitleMerger.fillGaps(in: primaryCues, with: forcedCues)
        }.value
        let added = filled.count - primaryCues.count
        if added > 0 {
            DiagnosticLog.log(.info, .playback, "Gap-filled \(added) foreign-language forced cue(s) from track id=\(forcedCandidate.id)")
        }
        return filled
    }

    private func findTextForcedCandidate(excluding primaryID: String) -> TrackSelector.SubtitleCandidate? {
        let forcedText = lastSubtitleCandidates.filter { candidate in
            guard candidate.id != primaryID, !TrackSelector.isBitmapCodec(candidate.codec) else { return false }
            if candidate.isForced { return true }
            let title = (candidate.title ?? "").lowercased()
            return title.contains("forced") || title.contains("强制") || title.contains("foreign parts")
        }
        guard !forcedText.isEmpty else { return nil }
        // Prefer Chinese forced cues first, then English forced cues, then any text forced track.
        if let zhForced = forcedText.first(where: { TrackSelector.normalizeLanguage($0.language) == "zho" }) {
            return zhForced
        }
        if let enForced = forcedText.first(where: { TrackSelector.normalizeLanguage($0.language) == "eng" }) {
            return enForced
        }
        return forcedText.first
    }

    private func mountGapFilledSingleTrack(
        primaryID: String,
        cues: [BilingualSubtitleMerger.Cue],
        token: UUID,
        generation: UUID
    ) {
        Task { [weak self] in
            let written: URL? = await Task.detached(priority: .utility) {
                try? SubtitleAutoAligner.writeTemporaryAlignedSRT(cues: cues)
            }.value
            guard let self, let url = written else {
                if let url = written { try? FileManager.default.removeItem(at: url) }
                return
            }
            guard !Task.isCancelled, self.currentID == token, self.smartSubtitleGeneration == generation,
                  self.primarySubtitleID == primaryID, self.activeMergedBilingualPath == nil else {
                try? FileManager.default.removeItem(at: url)
                return
            }
            self.localSubtitleFiles.insert(url)
            self.surface.selectExternalSubtitle(path: url.path, title: "已补全外语片段", language: nil) { _ in }
        }
    }

    /// Re-enables smart subtitle resolution after the user previously clicked a single fallback track.
    func restoreSmartSubtitleMode() {
        manualSubtitleSelection = false
        smartSubtitleStatus = .idle
        if let scope = trackPreferenceScope(for: current) {
            updateTrackPreference(for: scope) { pref in
                pref.subtitleDisabled = false
                pref.subtitleTrackID = nil
                pref.subtitleTitle = nil
                pref.subtitleLanguage = nil
                pref.subtitleCodec = nil
                pref.secondarySubtitleDisabled = false
                pref.secondarySubtitleTrackID = nil
                pref.secondarySubtitleTitle = nil
                pref.secondarySubtitleLanguage = nil
                pref.secondarySubtitleCodec = nil
            }
        }
        guard let current else { return }
        let selectedAudio = audioTracks.first(where: \.selected)?.id
        let selectedSub = subtitles.first(where: \.selected)?.id
        applyDefaultTracksIfNeeded(
            request: current,
            audioCandidates: lastAudioCandidates,
            selectedAudioID: selectedAudio,
            subtitleCandidates: lastSubtitleCandidates,
            selectedSubID: selectedSub
        )
        showControlNotice("已恢复智能字幕")
    }

    func handleSmartBilingualPreferenceChanged() {
        guard current != nil else { return }
        if autoBilingualSubtitles {
            if smartSubtitleStatus != .manualOverride, let primaryID = primarySubtitleID {
                runSmartSubtitleEngineIfNeeded(primaryID: primaryID)
            }
        } else {
            smartSubtitleTask?.cancel()
            smartSubtitleTask = nil
            if smartSubtitleStatus == .smartBilingual {
                let primaryID = primarySubtitleID
                teardownBilingualState(clearSecondaryID: true)
                surface.dispatchCommand(["set", "secondary-sid", "no"])
                if let primaryID {
                    surface.dispatchCommand(["set", "sid", primaryID])
                }
                applySubtitleScaleSettings()
                smartSubtitleStatus = .idle
                refreshSubtitleTracksPresentation()
            }
        }
    }

    // MARK: - Private Classification & English Companion Acquisition

    private func resolveAndClassifyTrack(
        trackID: String,
        request: Request
    ) async -> (cues: [BilingualSubtitleMerger.Cue], profile: SubtitleContentProfile)? {
        // Prefer raw file bytes when available so ASS `[V4+ Styles]` & effect tags are inspected verbatim.
        if let filePath = localFilePath(for: trackID) {
            let fileURL = URL(fileURLWithPath: filePath)
            let ext = fileURL.pathExtension
            let result: ([BilingualSubtitleMerger.Cue], SubtitleContentProfile)? = await Task.detached(priority: .utility) {
                guard let data = try? Data(contentsOf: fileURL), !data.isEmpty else { return nil }
                let profile = SubtitleContentClassifier.classify(data: data, fileExtension: ext)
                let cues = BilingualSubtitleMerger.parse(data: data, fileExtension: ext)
                return (cues, profile)
            }.value
            if let result, !result.0.isEmpty {
                return result
            }
        }

        // Check Jellyfin stream via persistent disk cache / serial fetch.
        if let source = request.source,
           let stream = resolveJellyfinStream(for: trackID, in: source),
           !TrackSelector.isBitmapCodec(stream.codec) {
            if let (file, persisted) = try? await fetchOrDownloadJellyfinSubtitle(request: request, stream: stream) {
                defer {
                    if !persisted && !trackID.hasPrefix("server-") && !extractedSubtitleCache.owns(path: file.path) {
                        try? FileManager.default.removeItem(at: file)
                    }
                }
                let ext = file.pathExtension.isEmpty ? stream.codec : file.pathExtension
                let result: ([BilingualSubtitleMerger.Cue], SubtitleContentProfile)? = await Task.detached(priority: .utility) {
                    guard let data = try? Data(contentsOf: file), !data.isEmpty else { return nil }
                    let profile = SubtitleContentClassifier.classify(data: data, fileExtension: ext)
                    let cues = BilingualSubtitleMerger.parse(data: data, fileExtension: ext)
                    return (cues, profile)
                }.value
                if let result, !result.0.isEmpty {
                    return result
                }
            }
        }

        if let cues = await resolveSubtitleCuesPublic(for: trackID, request: request), !cues.isEmpty {
            let profile = await Task.detached(priority: .utility) {
                SubtitleContentClassifier.classify(cues: cues)
            }.value
            return (cues, profile)
        }
        return nil
    }

    private func fetchAndComposeEnglishCompanionIfPossible(
        primaryID: String,
        primaryCues: [BilingualSubtitleMerger.Cue],
        request: Request,
        token: UUID,
        generation: UUID
    ) async {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        guard let (scope, movieHash) = await subtitleIdentity(for: request) else { return }
        guard !Task.isCancelled, currentID == token, smartSubtitleGeneration == generation else { return }

        let refSpans = primaryCues
            .filter { !$0.isPositionedOverlay }
            .map { SubtitleTimeSpan(startMs: $0.startMs, endMs: $0.endMs) }
        guard refSpans.count >= 16 else { return }

        // 1. Reuse already-cached English text track in SubtitleCache if present (0ms).
        let cachedItems = await subtitleCache.all(scope: scope)
        for item in cachedItems {
            let lang = (item.language ?? "").lowercased()
            let titleLower = item.title.lowercased()
            guard lang.hasPrefix("en") || titleLower.contains("english") || titleLower.contains(".en.") else { continue }
            if let alignedEnglish = await loadAndAlignEnglishFile(url: item.url, referenceSpans: refSpans) {
                guard !Task.isCancelled, currentID == token, smartSubtitleGeneration == generation else { return }
                mountSmartComposedBilingual(
                    primaryID: primaryID,
                    primaryCues: primaryCues,
                    englishCues: alignedEnglish,
                    companionKey: "smart-en:\(item.file)"
                )
                return
            }
        }

        // 2. Fetch clean English SRT through SubtitleAggregator (OpenSubtitles first, optional builtin fallback).
        async let apiKeyTask = OpenSubtitlesCredentials.readAPIKey()
        async let builtinEnabledTask = SubtitleAggregator.shared.isProviderEnabled(.builtinPublic)
        let apiKey = (await apiKeyTask ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var configuredKinds: Set<SubtitleProviderKind> = []
        if !apiKey.isEmpty { configuredKinds.insert(.openSubtitles) }
        if await builtinEnabledTask { configuredKinds.insert(.builtinPublic) }
        guard !configuredKinds.isEmpty else { return }

        var seriesItem: JellyfinItem? = nil
        if request.item?.type == "Episode", let seriesID = request.item?.seriesId, let client = request.client {
            seriesItem = try? await client.item(id: seriesID)
        }
        let releaseHint = SubtitleCandidateScorer.ReleaseHint.detect(
            from: request.source,
            fallbackName: request.url.deletingPathExtension().lastPathComponent
        )
        let searchRequest = SubtitleSearchRequest(
            item: request.item,
            series: seriesItem,
            filename: request.url.deletingPathExtension().lastPathComponent,
            movieHash: movieHash,
            languages: "en",
            preferredLanguage: "en",
            releaseHint: releaseHint,
            requireStrongReleaseMatch: false,
            englishCompanionOnly: true
        )
        let resolution = await SubtitleAggregator.shared.resolveBestAndDownload(
            request: searchRequest,
            configuredKinds: configuredKinds,
            recordStats: false
        )
        guard case .downloaded(let payload) = resolution,
              !Task.isCancelled, currentID == token, smartSubtitleGeneration == generation else {
            return
        }

        let safeExt = payload.fileExtension.isEmpty ? "srt" : payload.fileExtension
        let verified: [BilingualSubtitleMerger.Cue]? = await Task.detached(priority: .utility) {
            let rawCues = BilingualSubtitleMerger.parse(data: payload.data, fileExtension: safeExt)
            let baseline = SubtitleAutoAligner.baselineOverlapScore(reference: refSpans, target: rawCues)
            if baseline >= 0.40 {
                return rawCues
            }
            if let aligned = SubtitleAutoAligner.align(reference: refSpans, target: rawCues),
               aligned.confidence >= 0.45 {
                return SubtitleAutoAligner.apply(aligned, to: rawCues)
            }
            return nil
        }.value

        guard let alignedEnglish = verified,
              !Task.isCancelled, currentID == token, smartSubtitleGeneration == generation else {
            DiagnosticLog.log(.info, .playback, "Smart English companion rejected by content/alass gate; staying on pure Chinese")
            return
        }

        let saved = try? await subtitleCache.save(
            payload.data,
            extension: safeExt,
            title: "[自动英文] \(payload.title)",
            language: "en",
            remoteID: payload.remoteID,
            scope: scope,
            setAsActive: false
        )
        mountSmartComposedBilingual(
            primaryID: primaryID,
            primaryCues: primaryCues,
            englishCues: alignedEnglish,
            companionKey: saved.map { "smart-en:\($0.file)" } ?? "smart-en-ephemeral"
        )
        showControlNotice("已自动匹配英文并合成双语字幕")
    }

    private func loadAndAlignEnglishFile(
        url: URL,
        referenceSpans: [SubtitleTimeSpan]
    ) async -> [BilingualSubtitleMerger.Cue]? {
        let ext = url.pathExtension
        return await Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
            let profile = SubtitleContentClassifier.classify(data: data, fileExtension: ext)
            guard profile.kind == .englishText, profile.cueCount >= 16 else { return nil }
            let cues = BilingualSubtitleMerger.parse(data: data, fileExtension: ext)
            let baseline = SubtitleAutoAligner.baselineOverlapScore(reference: referenceSpans, target: cues)
            if baseline >= 0.40 { return cues }
            if let aligned = SubtitleAutoAligner.align(reference: referenceSpans, target: cues),
               aligned.confidence >= 0.45 {
                return SubtitleAutoAligner.apply(aligned, to: cues)
            }
            return nil
        }.value
    }

    private func mountSmartComposedBilingual(
        primaryID: String,
        primaryCues: [BilingualSubtitleMerger.Cue],
        englishCues: [BilingualSubtitleMerger.Cue],
        companionKey: String
    ) {
        bilingualCueCache[primaryID] = primaryCues
        bilingualCueCache[companionKey] = englishCues
        primarySubtitleID = primaryID
        secondarySubtitleID = companionKey
        smartSubtitleStatus = .smartBilingual
        bilingualMergeGeneration = UUID()
        mountComposedBilingualASSPublic(
            primaryCues: primaryCues,
            secondaryCues: englishCues,
            primaryID: primaryID,
            secondaryID: companionKey
        )
    }
}

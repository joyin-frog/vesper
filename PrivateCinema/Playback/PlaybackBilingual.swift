import Foundation

extension PlaybackSession {
    /// Returns whether `track` can legally be paired as a secondary subtitle alongside the active primary track.
    func canSelectAsSecondary(_ track: Track) -> Bool {
        guard let primaryID = primarySubtitleID ?? subtitles.first(where: \.selected)?.id else {
            return false
        }
        if track.id == primaryID { return false }
        let primaryIsBitmap = subtitles.first(where: { $0.id == primaryID })?.isBitmap
            ?? TrackSelector.isBitmapCodec(lastSubtitleCandidates.first(where: { $0.id == primaryID })?.codec)
        if primaryIsBitmap && track.isBitmap { return false }
        return true
    }

    func selectSecondarySubtitleTrack(_ id: String, rememberForSeries: Bool) {
        secondarySubtitleLoadTask?.cancel()
        secondarySubtitleLoadTask = nil
        secondarySubtitleSelectionID = UUID()

        if id == "no" {
            let hadMerged = activeMergedBilingualPath != nil
            teardownBilingualState(clearSecondaryID: true)
            surface.dispatchCommand(["set", "secondary-sid", "no"])
            if hadMerged, let primary = primarySubtitleID {
                restoreNativePrimaryTrack(primary)
            }
            applySubtitleScaleSettings()
            if rememberForSeries {
                rememberSecondarySubtitle(nil, disabled: true)
            }
            refreshSubtitleTracksPresentation()
            return
        }

        let currentPrimary = primarySubtitleID ?? subtitles.first(where: \.selected)?.id
        guard let primaryID = currentPrimary, primaryID != "no" else {
            // If no primary subtitle is active yet, promote the tapped track to primary cleanly.
            selectSubtitleTrack(id, rememberForSeries: rememberForSeries)
            return
        }
        guard id != primaryID else { return }

        let primaryCandidate = subtitleCandidateForMemory(id: primaryID)
        let secondaryCandidate = subtitleCandidateForMemory(id: id)
        let primaryIsBitmap = subtitles.first(where: { $0.id == primaryID })?.isBitmap
            ?? TrackSelector.isBitmapCodec(primaryCandidate?.codec)
        let secondaryIsBitmap = subtitles.first(where: { $0.id == id })?.isBitmap
            ?? TrackSelector.isBitmapCodec(secondaryCandidate?.codec)

        if primaryIsBitmap && secondaryIsBitmap {
            subtitleNotice = "暂不支持同时叠加两条图片字幕（PGS/VobSub）"
            showControlNotice("暂不支持同时叠加两条图片字幕")
            return
        }

        subtitleNotice = nil
        primarySubtitleID = primaryID
        secondarySubtitleID = id
        if rememberForSeries {
            rememberSecondarySubtitle(secondaryCandidate, disabled: false)
        }
        refreshSubtitleTracksPresentation()
        // If primary `server-N` track is currently downloading asynchronously, its completion
        // handler will automatically trigger `syncBilingualPipeline()` once mounted.
        if subtitleLoadTask == nil {
            syncBilingualPipeline()
        }
    }

    func syncBilingualPipeline() {
        bilingualMergeTask?.cancel()
        bilingualMergeTask = nil
        bilingualMergeGeneration = UUID()

        guard let primaryID = primarySubtitleID, let secondaryID = secondarySubtitleID else {
            let hadMerged = activeMergedBilingualPath != nil
            removeMergedBilingualTrackFromMPV()
            surface.dispatchCommand(["set", "secondary-sid", "no"])
            if hadMerged, let primaryID = primarySubtitleID {
                restoreNativePrimaryTrack(primaryID)
            }
            applySubtitleScaleSettings()
            return
        }

        let primaryIsBitmap = isTrackBitmap(primaryID)
        let secondaryIsBitmap = isTrackBitmap(secondaryID)
        let shouldComposeBottomMerged = bilingualSubtitleLayout == .bottomStacked
            && !primaryIsBitmap
            && !secondaryIsBitmap

        // Always establish native dual-track playback first so the user sees immediate feedback
        // (and has a clean fallback if a stream cannot be extracted for ASS merging).
        if !shouldComposeBottomMerged {
            removeMergedBilingualTrackFromMPV()
            applySubtitleScaleSettings()
            activateNativeDualTracks(
                primaryID: primaryID,
                secondaryID: secondaryID,
                primaryIsBitmap: primaryIsBitmap,
                secondaryIsBitmap: secondaryIsBitmap
            )
            return
        }

        // Bottom-stacked dual text: if already cached in memory, compose and mount immediately on a background thread.
        if let pCues = bilingualCueCache[primaryID], let sCues = bilingualCueCache[secondaryID],
           !pCues.isEmpty, !sCues.isEmpty {
            mountComposedBilingualASS(primaryCues: pCues, secondaryCues: sCues, primaryID: primaryID, secondaryID: secondaryID)
            return
        }

        // Keep the primary subtitle clean while resolving both text cue streams in background — avoiding
        // jarring size/color/order jumps from flashing native `secondary-sid` before the merged ASS mounts.
        removeMergedBilingualTrackFromMPV()
        surface.dispatchCommand(["set", "secondary-sid", "no"])
        ensureTrackMountedInMPV(trackID: primaryID, asSecondary: false)
        applySubtitleScaleSettings()

        let generation = bilingualMergeGeneration
        let token = currentID
        let request = current
        bilingualMergeTask = Task { [weak self] in
            guard let self else { return }
            // Avoid running two concurrent Jellyfin `ffmpeg` embedded MKV extractions on NAS HDD at once;
            // serialize when both tracks need uncached server-side extraction, otherwise resolve in parallel.
            let serializeServerExtraction = await self.shouldSerializeServerExtraction(
                primaryID: primaryID,
                secondaryID: secondaryID,
                request: request
            )
            let pCues: [BilingualSubtitleMerger.Cue]?
            let sCues: [BilingualSubtitleMerger.Cue]?
            if serializeServerExtraction {
                pCues = await self.resolveSubtitleCues(for: primaryID, request: request)
                guard !Task.isCancelled, self.bilingualMergeGeneration == generation else { return }
                sCues = await self.resolveSubtitleCues(for: secondaryID, request: request)
            } else {
                async let pResolved = self.resolveSubtitleCues(for: primaryID, request: request)
                async let sResolved = self.resolveSubtitleCues(for: secondaryID, request: request)
                (pCues, sCues) = await (pResolved, sResolved)
            }
            guard !Task.isCancelled,
                  self.currentID == token,
                  self.bilingualMergeGeneration == generation,
                  self.primarySubtitleID == primaryID,
                  self.secondarySubtitleID == secondaryID,
                  self.bilingualSubtitleLayout == .bottomStacked else { return }
            if let pCues, !pCues.isEmpty { self.bilingualCueCache[primaryID] = pCues }
            if let sCues, !sCues.isEmpty { self.bilingualCueCache[secondaryID] = sCues }
            guard let pCues, !pCues.isEmpty, let sCues, !sCues.isEmpty else {
                DiagnosticLog.log(.info, .playback, "Bilingual bottom-stack fell back to native secondary-sid (p=\(pCues?.count ?? 0) s=\(sCues?.count ?? 0))")
                self.applySubtitleScaleSettings()
                self.activateNativeDualTracks(
                    primaryID: primaryID,
                    secondaryID: secondaryID,
                    primaryIsBitmap: false,
                    secondaryIsBitmap: false
                )
                return
            }
            // Content guardrail: if primary cues turn out to be already Chinese+English bilingual or
            // rich positioned effects ASS, never stack a secondary track on top of them.
            let primaryProfile = await Task.detached(priority: .utility) {
                SubtitleContentClassifier.classify(cues: pCues)
            }.value
            guard !Task.isCancelled,
                  self.currentID == token,
                  self.bilingualMergeGeneration == generation else { return }
            if primaryProfile.forbidsSecondaryStacking {
                self.smartSubtitleStatus = primaryProfile.kind == .styledEffectsASS ? .effectsPreserved : .nativeBilingual
                self.teardownBilingualState(clearSecondaryID: true)
                self.surface.dispatchCommand(["set", "secondary-sid", "no"])
                self.applySubtitleScaleSettings()
                self.refreshSubtitleTracksPresentation()
                return
            }
            let (alignedPrimary, alignedSecondary) = await self.alignExternalBilingualTrackIfNeeded(
                primaryID: primaryID,
                primaryCues: pCues,
                secondaryID: secondaryID,
                secondaryCues: sCues
            )
            // Co-axial quality guard: never force-merge two tracks whose timestamps still disagree
            // (e.g. mismatched Blu-ray vs WEB-DL cuts). Keep crisp single-track primary instead.
            let coAxialOverlap: Double = await Task.detached(priority: .utility) {
                let refSpans = alignedPrimary
                    .filter { !$0.isPositionedOverlay }
                    .map { SubtitleTimeSpan(startMs: $0.startMs, endMs: $0.endMs) }
                guard refSpans.count >= 8, alignedSecondary.count >= 8 else { return 1.0 }
                return SubtitleAutoAligner.baselineOverlapScore(reference: refSpans, target: alignedSecondary)
            }.value
            guard !Task.isCancelled,
                  self.currentID == token,
                  self.bilingualMergeGeneration == generation else { return }
            if coAxialOverlap < 0.35 {
                DiagnosticLog.log(
                    .info,
                    .playback,
                    String(format: "Skipped bilingual merge due to low co-axial overlap=%.2f; staying on clean single track", coAxialOverlap)
                )
                self.teardownBilingualState(clearSecondaryID: true)
                self.surface.dispatchCommand(["set", "secondary-sid", "no"])
                self.surface.dispatchCommand(["set", "sid", primaryID])
                self.applySubtitleScaleSettings()
                self.smartSubtitleStatus = .idle
                self.refreshSubtitleTracksPresentation()
                return
            }
            self.smartSubtitleStatus = .smartBilingual
            self.mountComposedBilingualASS(
                primaryCues: alignedPrimary,
                secondaryCues: alignedSecondary,
                primaryID: primaryID,
                secondaryID: secondaryID
            )
        }
    }

    func refreshMergedBilingualASSIfNeeded() {
        guard activeMergedBilingualPath != nil,
              bilingualSubtitleLayout == .bottomStacked,
              let primaryID = primarySubtitleID,
              let secondaryID = secondarySubtitleID,
              let pCues = bilingualCueCache[primaryID],
              let sCues = bilingualCueCache[secondaryID],
              !pCues.isEmpty, !sCues.isEmpty else { return }
        bilingualMergeGeneration = UUID()
        mountComposedBilingualASS(primaryCues: pCues, secondaryCues: sCues, primaryID: primaryID, secondaryID: secondaryID)
    }

    func teardownBilingualState(clearSecondaryID: Bool) {
        bilingualMergeTask?.cancel()
        bilingualMergeTask = nil
        bilingualMergeGeneration = UUID()
        secondarySubtitleLoadTask?.cancel()
        secondarySubtitleLoadTask = nil
        secondarySubtitleSelectionID = UUID()
        removeMergedBilingualTrackFromMPV()
        for file in temporaryMergedBilingualFiles {
            try? FileManager.default.removeItem(at: file)
        }
        temporaryMergedBilingualFiles.removeAll()
        if clearSecondaryID {
            secondarySubtitleID = nil
        }
    }

    func removeMergedBilingualTrackFromMPV() {
        guard let path = activeMergedBilingualPath else { return }
        activeMergedBilingualPath = nil
        surface.removeExternalSubtitle(path: path)
        try? FileManager.default.removeItem(atPath: path)
        temporaryMergedBilingualFiles.remove(URL(fileURLWithPath: path))
    }

    func resolveCanonicalTrackID(
        _ id: String?,
        in rawSubs: [PlaybackLogic.RawSubtitleTrack]
    ) -> String? {
        guard let id else { return nil }
        if rawSubs.contains(where: { $0.id == id }) {
            return id
        }
        if id.hasPrefix("external:") {
            let extPath = String(id.dropFirst(9))
            if let matched = rawSubs.first(where: { $0.externalFilename == extPath }) {
                return matched.id
            }
        }
        if id.hasPrefix("server-"),
           let index = Int(id.dropFirst(7)),
           let loadedPath = loadedExternalSubtitles[index],
           let matched = rawSubs.first(where: { $0.externalFilename == loadedPath }) {
            return matched.id
        }
        return id
    }

    func refreshSubtitleTracksPresentation() {
        guard let current else { return }
        lastAppliedTracks = nil
        applyTracks(rawMPVTracks, current: current)
    }

    func mountComposedBilingualASSPublic(
        primaryCues: [BilingualSubtitleMerger.Cue],
        secondaryCues: [BilingualSubtitleMerger.Cue],
        primaryID: String,
        secondaryID: String
    ) {
        mountComposedBilingualASS(
            primaryCues: primaryCues,
            secondaryCues: secondaryCues,
            primaryID: primaryID,
            secondaryID: secondaryID
        )
    }

    func isTrackBitmapPublic(_ trackID: String) -> Bool {
        isTrackBitmap(trackID)
    }

    func resolveSubtitleCuesPublic(
        for trackID: String,
        request: Request?
    ) async -> [BilingualSubtitleMerger.Cue]? {
        await resolveSubtitleCues(for: trackID, request: request)
    }

    // MARK: - Private Composition & Native Dual Helpers

    private func mountComposedBilingualASS(
        primaryCues: [BilingualSubtitleMerger.Cue],
        secondaryCues: [BilingualSubtitleMerger.Cue],
        primaryID: String,
        secondaryID: String
    ) {
        var mutableParams = subtitleRenderParameters
        mutableParams.usingMergedBilingualASS = true
        let renderParams = mutableParams
        let generation = bilingualMergeGeneration
        let token = currentID

        Task { [weak self] in
            let written: Result<URL, Error> = await Task.detached(priority: .userInitiated) {
                Result {
                    try BilingualSubtitleMerger.writeTemporaryMergedFile(
                        primary: primaryCues,
                        secondary: secondaryCues,
                        params: renderParams
                    )
                }
            }.value
            guard let self else {
                if case .success(let url) = written { try? FileManager.default.removeItem(at: url) }
                return
            }
            guard case .success(let mergedURL) = written else {
                if case .failure(let error) = written {
                    DiagnosticLog.log(.warning, .playback, "Failed to write merged bilingual ASS: \(error.localizedDescription)")
                }
                return
            }
            guard self.currentID == token, self.bilingualMergeGeneration == generation else {
                try? FileManager.default.removeItem(at: mergedURL)
                return
            }

            let oldPath = self.activeMergedBilingualPath
            self.activeMergedBilingualPath = mergedURL.path
            self.temporaryMergedBilingualFiles.insert(mergedURL)
            self.applySubtitleScaleSettings()
            self.surface.mountMergedBilingualSubtitle(
                path: mergedURL.path,
                replacing: oldPath,
                title: "双语字幕"
            ) { [weak self] success in
                Task { @MainActor in
                    guard let self else { return }
                    if let oldPath, oldPath != mergedURL.path {
                        try? FileManager.default.removeItem(atPath: oldPath)
                        self.temporaryMergedBilingualFiles.remove(URL(fileURLWithPath: oldPath))
                    }
                    guard self.bilingualMergeGeneration == generation else { return }
                    if !success {
                        self.activeMergedBilingualPath = nil
                        self.applySubtitleScaleSettings()
                        self.activateNativeDualTracks(
                            primaryID: primaryID,
                            secondaryID: secondaryID,
                            primaryIsBitmap: false,
                            secondaryIsBitmap: false
                        )
                    } else {
                        self.refreshSubtitleTracksPresentation()
                    }
                }
            }
        }
    }

    private func activateNativeDualTracks(
        primaryID: String,
        secondaryID: String,
        primaryIsBitmap: Bool,
        secondaryIsBitmap: Bool
    ) {
        // libmpv's `secondary-sid` only renders text tracks; if the user picked Text primary + PGS secondary,
        // place the PGS track in mpv's `sid` slot and the text track in `secondary-sid` transparently.
        let mpvPrimaryID = (!primaryIsBitmap && secondaryIsBitmap) ? secondaryID : primaryID
        let mpvSecondaryID = (!primaryIsBitmap && secondaryIsBitmap) ? primaryID : secondaryID

        ensureTrackMountedInMPV(trackID: mpvPrimaryID, asSecondary: false)
        ensureTrackMountedInMPV(trackID: mpvSecondaryID, asSecondary: true)
    }

    private func restoreNativePrimaryTrack(_ id: String) {
        ensureTrackMountedInMPV(trackID: id, asSecondary: false)
    }

    private func ensureTrackMountedInMPV(trackID: String, asSecondary: Bool) {
        if trackID.hasPrefix("server-"),
           let request = current, let source = request.source, let index = Int(trackID.dropFirst(7)),
           let stream = source.mediaStreams?.first(where: { $0.type == "Subtitle" && $0.index == index }) {
            let display = lastSubtitleCandidates.first(where: { $0.id == trackID })?.title ?? "字幕轨道 \(index)"
            if let cachedPath = loadedExternalSubtitles[index] {
                if asSecondary {
                    surface.selectSecondaryExternalSubtitle(path: cachedPath, title: display, language: stream.language) { _ in }
                } else {
                    surface.selectExternalSubtitle(path: cachedPath, title: display, language: stream.language) { _ in }
                }
                return
            }
            let selection = secondarySubtitleSelectionID
            subtitleNotice = "正在加载副字幕 \(display)…"
            secondarySubtitleLoadTask = Task { [weak self] in
                guard let self else { return }
                do {
                    let (file, persisted) = try await self.fetchOrDownloadJellyfinSubtitle(request: request, stream: stream)
                    guard self.secondarySubtitleSelectionID == selection, !Task.isCancelled else {
                        if !persisted && !self.extractedSubtitleCache.owns(path: file.path) {
                            try? FileManager.default.removeItem(at: file)
                        }
                        return
                    }
                    self.loadedExternalSubtitles[index] = file.path
                    let onDone: @Sendable (Bool) -> Void = { [weak self] ok in
                        Task { @MainActor in
                            guard let self, self.secondarySubtitleSelectionID == selection else { return }
                            self.subtitleNotice = ok ? nil : "副字幕加载失败，请重试或选择其他轨道。"
                        }
                    }
                    if asSecondary {
                        self.surface.selectSecondaryExternalSubtitle(path: file.path, title: display, language: stream.language, completion: onDone)
                    } else {
                        self.surface.selectExternalSubtitle(path: file.path, title: display, language: stream.language, completion: onDone)
                    }
                } catch {
                    guard self.secondarySubtitleSelectionID == selection, !Task.isCancelled else { return }
                    self.subtitleNotice = "副字幕下载失败，请重试或选择其他轨道。"
                }
            }
            return
        }

        let prop = asSecondary ? "secondary-sid" : "sid"
        surface.dispatchCommand(["set", prop, trackID])
    }

    private func isTrackBitmap(_ trackID: String) -> Bool {
        if let listed = subtitles.first(where: { $0.id == trackID }) {
            return listed.isBitmap
        }
        if let candidate = lastSubtitleCandidates.first(where: { $0.id == trackID }) {
            return TrackSelector.isBitmapCodec(candidate.codec)
        }
        return false
    }

    // MARK: - Cue Resolution (Local File / Jellyfin Stream / Local Embedded MKV)

    private func resolveSubtitleCues(
        for trackID: String,
        request: Request?
    ) async -> [BilingualSubtitleMerger.Cue]? {
        if let cached = bilingualCueCache[trackID] {
            return cached
        }
        guard let request else { return nil }

        // 1. Already-downloaded Jellyfin server subtitle or external local subtitle in mpv track-list.
        if let filePath = localFilePath(for: trackID) {
            let fileURL = URL(fileURLWithPath: filePath)
            if let data = try? Data(contentsOf: fileURL), !data.isEmpty {
                let parsed = await Task.detached(priority: .utility) {
                    BilingualSubtitleMerger.parse(data: data, fileExtension: fileURL.pathExtension)
                }.value
                return parsed.isEmpty ? nil : parsed
            }
        }

        // 2. Jellyfin track (either `server-<index>` or embedded stream matched to Jellyfin `MediaStream`).
        if let source = request.source,
           let stream = resolveJellyfinStream(for: trackID, in: source) {
            guard !TrackSelector.isBitmapCodec(stream.codec) else { return nil }
            do {
                let (file, persisted) = try await fetchOrDownloadJellyfinSubtitle(request: request, stream: stream)
                defer {
                    if !persisted && !trackID.hasPrefix("server-") && !extractedSubtitleCache.owns(path: file.path) {
                        try? FileManager.default.removeItem(at: file)
                    }
                }
                if trackID.hasPrefix("server-") {
                    loadedExternalSubtitles[stream.index] = file.path
                }
                guard let data = try? Data(contentsOf: file), !data.isEmpty else { return nil }
                let ext = file.pathExtension.isEmpty ? stream.codec : file.pathExtension
                let parsed = await Task.detached(priority: .utility) {
                    BilingualSubtitleMerger.parse(data: data, fileExtension: ext)
                }.value
                return parsed.isEmpty ? nil : parsed
            } catch {
                DiagnosticLog.log(.warning, .playback, "Jellyfin cue download failed for track=\(trackID): \(error.localizedDescription)")
                return nil
            }
        }

        // 3. Local container embedded text subtitle track via Libavformat.
        if request.url.isFileURL, let ordinal = Int(trackID), ordinal > 0 {
            let fileURL = request.url
            let extracted = await Task.detached(priority: .utility) {
                EmbeddedSubtitleExtractor.extractTextSubtitles(from: fileURL, subtitleOrdinals: [ordinal])[ordinal]
            }.value
            if let extracted, !extracted.isEmpty {
                return extracted
            }
        }

        return nil
    }

    // MARK: - Persistent Jellyfin Extracted Subtitle Cache & Serial NAS Guard

    func extractedSubtitleKey(for request: Request, streamIndex: Int) -> ExtractedSubtitleKey? {
        guard let serverID = request.serverID,
              let userID = request.client?.userID,
              let itemID = request.item?.id,
              let sourceID = request.source?.id else {
            return nil
        }
        return ExtractedSubtitleKey(
            serverID: serverID,
            userID: userID,
            itemID: itemID,
            sourceID: sourceID,
            streamIndex: streamIndex
        )
    }

    func fetchOrDownloadJellyfinSubtitle(
        request: Request,
        stream: MediaSource.Stream
    ) async throws -> (url: URL, isPersistentCache: Bool) {
        if let existingPath = loadedExternalSubtitles[stream.index],
           FileManager.default.fileExists(atPath: existingPath) {
            return (URL(fileURLWithPath: existingPath), extractedSubtitleCache.owns(path: existingPath))
        }
        let expectedExt = JellyfinClient.SubtitleFormat(codec: stream.codec).fileExtension
        let cacheKey = extractedSubtitleKey(for: request, streamIndex: stream.index)
        if let cacheKey,
           let cachedURL = await extractedSubtitleCache.cachedFile(for: cacheKey, expectedExtension: expectedExt) {
            DiagnosticLog.log(.info, .playback, "Extracted subtitle disk cache hit index=\(stream.index)")
            return (cachedURL, true)
        }
        guard let client = request.client, let item = request.item, let source = request.source else {
            throw URLError(.fileDoesNotExist)
        }
        let tempFile = try await client.downloadSubtitle(
            item: item.id,
            source: source.id,
            track: stream,
            route: request.route
        )
        if let cacheKey {
            let finalExt = tempFile.pathExtension.isEmpty ? expectedExt : tempFile.pathExtension
            if let storedURL = try? await extractedSubtitleCache.store(from: tempFile, for: cacheKey, fileExtension: finalExt) {
                try? FileManager.default.removeItem(at: tempFile)
                return (storedURL, true)
            }
        }
        return (tempFile, false)
    }

    func shouldSerializeServerExtraction(
        primaryID: String,
        secondaryID: String,
        request: Request?
    ) async -> Bool {
        guard let request else { return false }
        let primaryNeeds = await needsUncachedEmbeddedServerExtraction(for: primaryID, request: request)
        guard primaryNeeds else { return false }
        return await needsUncachedEmbeddedServerExtraction(for: secondaryID, request: request)
    }

    private func needsUncachedEmbeddedServerExtraction(for trackID: String, request: Request) async -> Bool {
        if bilingualCueCache[trackID] != nil { return false }
        if localFilePath(for: trackID) != nil { return false }
        guard let source = request.source,
              let stream = resolveJellyfinStream(for: trackID, in: source),
              stream.isExternal != true else {
            return false
        }
        if let key = extractedSubtitleKey(for: request, streamIndex: stream.index) {
            let expectedExt = JellyfinClient.SubtitleFormat(codec: stream.codec).fileExtension
            if await extractedSubtitleCache.cachedFile(for: key, expectedExtension: expectedExt) != nil {
                return false
            }
        }
        return true
    }

    func localFilePath(for trackID: String) -> String? {
        if trackID.hasPrefix("server-"), let index = Int(trackID.dropFirst(7)) {
            return loadedExternalSubtitles[index]
        }
        if let snapshot = rawMPVTracks.first(where: { $0.type == "sub" && $0.id == trackID }),
           let extPath = snapshot.externalFilename,
           FileManager.default.fileExists(atPath: extPath) {
            return extPath
        }
        return nil
    }

    func resolveJellyfinStream(for trackID: String, in source: MediaSource) -> MediaSource.Stream? {
        let subtitleStreams = (source.mediaStreams ?? []).filter { $0.type == "Subtitle" }
        if trackID.hasPrefix("server-"), let index = Int(trackID.dropFirst(7)) {
            return subtitleStreams.first { $0.index == index }
        }
        // Embedded MKV streams in mpv are numbered 1...N matching Jellyfin's non-external subtitle streams order.
        let embeddedStreams = subtitleStreams.filter { $0.isExternal != true }
        if let ordinal = Int(trackID), ordinal >= 1, ordinal <= embeddedStreams.count {
            return embeddedStreams[ordinal - 1]
        }
        return nil
    }
}

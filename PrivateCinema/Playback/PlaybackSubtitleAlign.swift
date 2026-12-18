import Foundation

extension PlaybackSession {
    /// Non-blocking background timestamp anchor alignment (`alass`-inspired) for an external,
    /// downloaded, or user-dropped text subtitle file against a frame-accurate embedded reference track.
    func scheduleAutoAlignForExternalSubtitle(
        fileURL: URL,
        title: String,
        language: String?
    ) {
        subtitleAutoAlignTask?.cancel()
        subtitleAutoAlignTask = nil
        guard let request = current else { return }
        let token = currentID
        let selection = subtitleSelectionID

        subtitleAutoAlignTask = Task { [weak self] in
            guard let self else { return }
            guard let referenceSpans = await self.resolveReferenceSubtitleSpans(for: request),
                  referenceSpans.count >= 8 else {
                return
            }
            guard !Task.isCancelled, self.currentID == token, self.subtitleSelectionID == selection else { return }

            let ext = fileURL.pathExtension
            let externalCues: [BilingualSubtitleMerger.Cue] = await Task.detached(priority: .utility) {
                guard let data = try? Data(contentsOf: fileURL), !data.isEmpty else { return [] }
                return BilingualSubtitleMerger.parse(data: data, fileExtension: ext)
            }.value
            guard !Task.isCancelled,
                  self.currentID == token,
                  self.subtitleSelectionID == selection,
                  externalCues.count >= 8 else {
                return
            }

            let alignment: SubtitleAutoAligner.AlignmentResult? = await Task.detached(priority: .utility) {
                SubtitleAutoAligner.align(reference: referenceSpans, target: externalCues)
            }.value
            guard !Task.isCancelled,
                  self.currentID == token,
                  self.subtitleSelectionID == selection,
                  let alignment else {
                return
            }

            // Never clobber a delay the user already dialed in manually.
            guard self.controls.subtitleDelay == 0 else { return }

            if alignment.isConstantShiftOnly {
                let notice = String(format: "已自动校准字幕时间轴（%+.1fs）", alignment.offsetSeconds)
                self.applyAutomaticSubtitleDelay(alignment.offsetSeconds, notice: notice)
                DiagnosticLog.log(
                    .info,
                    .playback,
                    String(
                        format: "Auto-aligned external subtitle offset=%+dms f1=%.2f->%.2f matched=%.0f%%",
                        alignment.offsetMs,
                        alignment.baselineScore,
                        alignment.confidence,
                        alignment.matchedCueRatio * 100
                    )
                )
                return
            }

            // Framerate drift (e.g. 23.976 ↔ 25.0 fps): rewrite timestamps into a clean temporary SRT.
            let alignedCues = SubtitleAutoAligner.apply(alignment, to: externalCues)
            let alignedURL: URL? = await Task.detached(priority: .utility) {
                try? SubtitleAutoAligner.writeTemporaryAlignedSRT(cues: alignedCues)
            }.value
            guard !Task.isCancelled,
                  self.currentID == token,
                  self.subtitleSelectionID == selection,
                  let alignedURL else {
                if let alignedURL { try? FileManager.default.removeItem(at: alignedURL) }
                return
            }
            self.localSubtitleFiles.insert(alignedURL)
            self.surface.removeExternalSubtitle(path: fileURL.path)
            self.surface.selectExternalSubtitle(path: alignedURL.path, title: title, language: language) { [weak self] ok in
                Task { @MainActor in
                    guard let self, self.currentID == token, self.subtitleSelectionID == selection, ok else { return }
                    let notice = String(
                        format: "已自动校准字幕帧率与时间轴（%.3f×，%+.1fs）",
                        alignment.speedFactor,
                        alignment.offsetSeconds
                    )
                    self.showControlNotice(notice)
                    DiagnosticLog.log(
                        .info,
                        .playback,
                        String(
                            format: "Auto-aligned external subtitle speed=%.5f offset=%+dms f1=%.2f->%.2f",
                            alignment.speedFactor,
                            alignment.offsetMs,
                            alignment.baselineScore,
                            alignment.confidence
                        )
                    )
                }
            }
        }
    }

    /// Aligns two bilingual subtitle tracks whenever a high-confidence global offset or framerate
    /// drift exists between them (works for embedded+external, external+external, AND muxed
    /// embedded+embedded tracks where one track carries a container offset).
    func alignExternalBilingualTrackIfNeeded(
        primaryID: String,
        primaryCues: [BilingualSubtitleMerger.Cue],
        secondaryID: String,
        secondaryCues: [BilingualSubtitleMerger.Cue]
    ) async -> (primary: [BilingualSubtitleMerger.Cue], secondary: [BilingualSubtitleMerger.Cue]) {
        let primaryIsExternal = isExternalSubtitleTrackID(primaryID)
        let secondaryIsExternal = isExternalSubtitleTrackID(secondaryID)

        // When primary is external and secondary is embedded, anchor external primary to embedded secondary.
        if primaryIsExternal && !secondaryIsExternal {
            let refSpans = secondaryCues
                .filter { !$0.isPositionedOverlay }
                .map { SubtitleTimeSpan(startMs: $0.startMs, endMs: $0.endMs) }
            let result = await Task.detached(priority: .utility) {
                SubtitleAutoAligner.align(reference: refSpans, target: primaryCues)
            }.value
            if let result {
                let aligned = SubtitleAutoAligner.apply(result, to: primaryCues)
                let notice = String(format: "双语主字幕已自动对齐（%+.1fs）", result.offsetSeconds)
                showControlNotice(notice)
                return (aligned, secondaryCues)
            }
            return (primaryCues, secondaryCues)
        }

        // In all other pairings (embedded+external, embedded+embedded, external+external), anchor
        // secondary to primary so both languages appear in lockstep with zero double-jump drift.
        let refSpans = primaryCues
            .filter { !$0.isPositionedOverlay }
            .map { SubtitleTimeSpan(startMs: $0.startMs, endMs: $0.endMs) }
        let result = await Task.detached(priority: .utility) {
            SubtitleAutoAligner.align(reference: refSpans, target: secondaryCues)
        }.value
        if let result {
            let aligned = SubtitleAutoAligner.apply(result, to: secondaryCues)
            let notice = String(format: "双语副字幕已自动对齐（%+.1fs）", result.offsetSeconds)
            showControlNotice(notice)
            return (primaryCues, aligned)
        }
        return (primaryCues, secondaryCues)
    }

    // MARK: - Reference Span Resolution (Zero-OCR Local MKV PGS/Text or Cached Embedded Jellyfin Text)

    private func isExternalSubtitleTrackID(_ trackID: String) -> Bool {
        if trackID.hasPrefix("server-") {
            if let source = current?.source, let index = Int(trackID.dropFirst(7)),
               let stream = source.mediaStreams?.first(where: { $0.type == "Subtitle" && $0.index == index }) {
                return stream.isExternal == true
            }
            return true
        }
        if let snapshot = rawMPVTracks.first(where: { $0.type == "sub" && $0.id == trackID }) {
            return snapshot.externalFilename != nil
        }
        return false
    }

    private func resolveReferenceSubtitleSpans(for request: Request) async -> [SubtitleTimeSpan]? {
        // 1. Local container file (MKV / MP4): extract frame-accurate packet timestamps directly from
        //    the first embedded subtitle track (PGS, VobSub, SRT, ASS) with zero OCR.
        if request.url.isFileURL {
            let embeddedTracks = rawMPVTracks.filter { $0.type == "sub" && $0.externalFilename == nil }
            let preferredTrack = embeddedTracks.first(where: { !$0.isForced }) ?? embeddedTracks.first
            guard let track = preferredTrack, let ordinal = Int(track.id), ordinal > 0 else {
                return nil
            }
            let cacheKey = "local-\(ordinal)"
            if let cached = referenceSubtitleSpansCache[cacheKey] {
                return cached
            }
            let fileURL = request.url
            let extracted = await Task.detached(priority: .utility) {
                EmbeddedSubtitleExtractor.extractSubtitleTimestamps(from: fileURL, subtitleOrdinal: ordinal)
            }.value
            if !extracted.isEmpty {
                referenceSubtitleSpansCache[cacheKey] = extracted
                return extracted
            }
            return nil
        }

        // 2. Remote Jellyfin stream: reuse any already-cached embedded text subtitle in memory or on disk
        //    (0ms instant hit without triggering extra NAS ffmpeg extraction).
        guard let source = request.source else { return nil }
        let embeddedTextStreams = (source.mediaStreams ?? []).filter {
            $0.type == "Subtitle" && $0.isExternal != true && !TrackSelector.isBitmapCodec($0.codec)
        }
        for (idx, stream) in embeddedTextStreams.enumerated() {
            let ordinalID = String(idx + 1)
            if let cues = bilingualCueCache[ordinalID], !cues.isEmpty {
                return cues.filter { !$0.isPositionedOverlay }
                    .map { SubtitleTimeSpan(startMs: $0.startMs, endMs: $0.endMs) }
            }
            let cacheKey = "jellyfin-\(stream.index)"
            if let cached = referenceSubtitleSpansCache[cacheKey] {
                return cached
            }
            if let key = extractedSubtitleKey(for: request, streamIndex: stream.index) {
                let ext = JellyfinClient.SubtitleFormat(codec: stream.codec).fileExtension
                if let fileURL = await extractedSubtitleCache.cachedFile(for: key, expectedExtension: ext) {
                    let spans: [SubtitleTimeSpan] = await Task.detached(priority: .utility) {
                        guard let data = try? Data(contentsOf: fileURL), !data.isEmpty else { return [] }
                        return BilingualSubtitleMerger.parse(data: data, fileExtension: ext)
                            .filter { !$0.isPositionedOverlay }
                            .map { SubtitleTimeSpan(startMs: $0.startMs, endMs: $0.endMs) }
                    }.value
                    if !spans.isEmpty {
                        referenceSubtitleSpansCache[cacheKey] = spans
                        return spans
                    }
                }
            }
        }
        return nil
    }
}

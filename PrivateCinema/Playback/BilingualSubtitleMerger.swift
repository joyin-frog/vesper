import Foundation

/// Parses SRT / WebVTT / ASS / SSA text subtitles and composes a zero-overlap bottom-stacked
/// bilingual ASS v4+ track whose Primary and Secondary styles match Vesper's active cinema preset.
enum BilingualSubtitleMerger {
    /// Filename prefix used for synthetic merged bilingual ASS files so track lists hide the helper track.
    static let mergedFilenamePrefix = "vesper-bilingual-merged-"

    struct Cue: Equatable, Sendable {
        let startMs: Int
        let endMs: Int
        let text: String
        /// True for positioned ASS screen-text / sign translations (`\pos`, `\move`, `\an4`–`\an9`)
        /// which must pass through untouched rather than being stacked into bottom dialogue.
        var isPositionedOverlay: Bool = false
    }

    static func isMergedTrackFilename(_ path: String?) -> Bool {
        guard let path else { return false }
        return URL(fileURLWithPath: path).lastPathComponent.hasPrefix(mergedFilenamePrefix)
    }

    // MARK: - Universal Text Subtitle Parser (SRT / VTT / ASS / SSA)

    static func parse(data: Data, fileExtension: String?) -> [Cue] {
        let decoded = SubtitleTranscoder.decode(data).text
        return parse(text: decoded, fileExtension: fileExtension)
    }

    static func parse(text rawText: String, fileExtension: String?) -> [Cue] {
        let normalized = rawText
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let ext = (fileExtension ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if ext == "ass" || ext == "ssa" || normalized.contains("[Events]") && normalized.contains("Dialogue:") {
            let parsed = parseASS(normalized)
            if !parsed.isEmpty { return parsed }
        }
        if ext == "vtt" || normalized.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("WEBVTT") {
            let parsed = parseSRTOrVTT(normalized)
            if !parsed.isEmpty { return parsed }
        }
        let srt = parseSRTOrVTT(normalized)
        if !srt.isEmpty { return srt }
        return parseASS(normalized)
    }

    private static func parseSRTOrVTT(_ text: String) -> [Cue] {
        let lines = text.components(separatedBy: "\n")
        var cues: [Cue] = []
        var idx = 0
        while idx < lines.count {
            let line = lines[idx].trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("WEBVTT") || line.hasPrefix("NOTE") || line.hasPrefix("STYLE") {
                idx += 1
                continue
            }
            if let (startMs, endMs) = parseArrowTimestampLine(line) {
                idx += 1
                var textLines: [String] = []
                while idx < lines.count {
                    let bodyLine = lines[idx].trimmingCharacters(in: .whitespaces)
                    if bodyLine.isEmpty { break }
                    textLines.append(bodyLine)
                    idx += 1
                }
                let cleaned = sanitizePlainText(textLines.joined(separator: "\n"))
                if !cleaned.isEmpty, endMs > startMs {
                    cues.append(Cue(startMs: startMs, endMs: endMs, text: cleaned))
                }
            } else {
                idx += 1
            }
        }
        return cues
    }

    private static func parseArrowTimestampLine(_ line: String) -> (Int, Int)? {
        guard let arrowRange = line.range(of: "-->") else { return nil }
        let left = line[..<arrowRange.lowerBound].trimmingCharacters(in: .whitespaces)
        let rightRaw = line[arrowRange.upperBound...].trimmingCharacters(in: .whitespaces)
        let right = rightRaw.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init) ?? rightRaw
        guard let start = parseFlexibleTimestampMs(left), let end = parseFlexibleTimestampMs(right) else {
            return nil
        }
        return (start, end)
    }

    private static func parseFlexibleTimestampMs(_ token: String) -> Int? {
        let normalized = token.replacingOccurrences(of: ",", with: ".")
        let parts = normalized.split(separator: ":")
        guard parts.count == 2 || parts.count == 3 else { return nil }
        let hours: Int
        let minutes: Int
        let secPart: Substring
        if parts.count == 3 {
            guard let h = Int(parts[0]), let m = Int(parts[1]) else { return nil }
            hours = h
            minutes = m
            secPart = parts[2]
        } else {
            guard let m = Int(parts[0]) else { return nil }
            hours = 0
            minutes = m
            secPart = parts[1]
        }
        let secSplit = secPart.split(separator: ".", maxSplits: 1)
        guard let secs = Int(secSplit[0]) else { return nil }
        let millis: Int
        if secSplit.count == 2 {
            let frac = String(secSplit[1].prefix(3)).padding(toLength: 3, withPad: "0", startingAt: 0)
            millis = Int(frac) ?? 0
        } else {
            millis = 0
        }
        return max(0, ((hours * 60 + minutes) * 60 + secs) * 1000 + millis)
    }

    private static func parseASS(_ text: String) -> [Cue] {
        var inEvents = false
        var startIdx = 1
        var endIdx = 2
        var textIdx = 9
        var cues: [Cue] = []

        for rawLine in text.components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
                inEvents = trimmed.caseInsensitiveCompare("[Events]") == .orderedSame
                continue
            }
            if !inEvents && !trimmed.hasPrefix("Dialogue:") { continue }
            if trimmed.hasPrefix("Format:") {
                let fields = trimmed.dropFirst(7)
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                if let s = fields.firstIndex(of: "start") { startIdx = s }
                if let e = fields.firstIndex(of: "end") { endIdx = e }
                if let t = fields.firstIndex(of: "text") { textIdx = t }
                continue
            }
            guard trimmed.hasPrefix("Dialogue:") else { continue }
            let payload = String(trimmed.dropFirst(9)).trimmingCharacters(in: .whitespaces)
            let columns = splitASSDialogue(payload, expectedColumns: textIdx + 1)
            guard columns.count > textIdx else { continue }
            guard let startMs = parseASSTimestampMs(columns[startIdx]),
                  let endMs = parseASSTimestampMs(columns[endIdx]),
                  endMs > startMs else { continue }
            let rawDialogue = columns[textIdx]
            // Skip ASS vector drawing commands (\p1, \p2, etc.) which are shapes rather than text.
            if rawDialogue.range(of: #"\\p[1-9]"#, options: .regularExpression) != nil { continue }
            if isPositionedASSEvent(rawDialogue) {
                let trimmedOverlay = rawDialogue.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedOverlay.isEmpty {
                    cues.append(Cue(startMs: startMs, endMs: endMs, text: trimmedOverlay, isPositionedOverlay: true))
                }
                continue
            }
            let cleaned = sanitizeASSText(rawDialogue)
            if !cleaned.isEmpty {
                cues.append(Cue(startMs: startMs, endMs: endMs, text: cleaned))
            }
        }
        return cues
    }

    private static func isPositionedASSEvent(_ raw: String) -> Bool {
        raw.range(of: #"\\(?:pos|move|org)\s*\(|\\an[4-9]\b"#, options: .regularExpression) != nil
    }

    private static func splitASSDialogue(_ payload: String, expectedColumns: Int) -> [String] {
        guard expectedColumns > 1 else { return [payload] }
        var result: [String] = []
        result.reserveCapacity(expectedColumns)
        var cursor = payload.startIndex
        for _ in 0..<(expectedColumns - 1) {
            guard let comma = payload[cursor...].firstIndex(of: ",") else { break }
            result.append(String(payload[cursor..<comma]).trimmingCharacters(in: .whitespaces))
            cursor = payload.index(after: comma)
        }
        result.append(String(payload[cursor...]))
        return result
    }

    private static func parseASSTimestampMs(_ token: String) -> Int? {
        let trimmed = token.trimmingCharacters(in: .whitespaces)
        let parts = trimmed.split(separator: ":")
        guard parts.count == 3, let h = Int(parts[0]), let m = Int(parts[1]) else { return nil }
        let secSplit = parts[2].split(separator: ".", maxSplits: 1)
        guard let secs = Int(secSplit[0]) else { return nil }
        let centis: Int
        if secSplit.count == 2 {
            let frac = String(secSplit[1].prefix(2)).padding(toLength: 2, withPad: "0", startingAt: 0)
            centis = Int(frac) ?? 0
        } else {
            centis = 0
        }
        return max(0, ((h * 60 + m) * 60 + secs) * 1000 + centis * 10)
    }

    private static func sanitizePlainText(_ raw: String) -> String {
        let stripped = raw
            .replacingOccurrences(of: #"\{\\[^}]*\}"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        let lines = stripped
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let reflowed = unwrapArtificialLatinLineBreaks(lines)
        return escapeForASS(reflowed.joined(separator: "\n"))
    }

    private static func sanitizeASSText(_ raw: String) -> String {
        let withoutTags = raw
            .replacingOccurrences(of: #"\{[^}]*\}"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\N", with: "\n")
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\h", with: " ")
        let lines = withoutTags
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let reflowed = unwrapArtificialLatinLineBreaks(lines)
        return escapeForASS(reflowed.joined(separator: "\n"))
    }

    /// Joins artificial 2-line SRT hard-wraps in short Latin/English cues (e.g. Netflix/Blu-ray ~38-char
    /// breaks) into one clean line so bilingual subtitles stay compact, while preserving multi-speaker
    /// dialogue dashes (`- ...`), musical lyrics, CJK lines, and genuinely long sentences.
    static func unwrapArtificialLatinLineBreaks(_ lines: [String]) -> [String] {
        guard lines.count == 2 else { return lines }
        let first = lines[0]
        let second = lines[1]
        let preservePrefixes = ["-", "–", "—", "♪", "♫", "•"]
        if preservePrefixes.contains(where: { first.hasPrefix($0) || second.hasPrefix($0) }) {
            return lines
        }
        let joined = "\(first) \(second)"
        guard joined.count <= 68 else { return lines }
        // Only unwrap when the text is predominantly Latin/Western (not CJK bilingual lines).
        let containsCJK = joined.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value)
                || (0x3400...0x4DBF).contains(scalar.value)
                || (0x3040...0x30FF).contains(scalar.value)
                || (0xAC00...0xD7AF).contains(scalar.value)
        }
        return containsCJK ? lines : [joined]
    }

    private static func escapeForASS(_ plainMultiline: String) -> String {
        plainMultiline
            .replacingOccurrences(of: "{", with: "(")
            .replacingOccurrences(of: "}", with: ")")
            .replacingOccurrences(of: "\n", with: "\\N")
    }

    /// Merges cues from a `Forced` (foreign-parts-only) track into `primary` strictly in time gaps
    /// where `primary` has no overlapping dialogue cues, rescuing untranslated foreign segments
    /// (e.g. East German dialogue in an English film) without ever colliding with existing lines.
    static func fillGaps(
        in primary: [Cue],
        with forced: [Cue],
        minimumGapMarginMs: Int = 120
    ) -> [Cue] {
        guard !forced.isEmpty else { return primary }
        let primaryDialogue = primary
            .filter { !$0.isPositionedOverlay && $0.endMs > $0.startMs }
            .sorted { $0.startMs < $1.startMs }
        let forcedDialogue = forced.filter { !$0.isPositionedOverlay && $0.endMs > $0.startMs }
        guard !forcedDialogue.isEmpty else { return primary }

        var rescued: [Cue] = []
        for candidate in forcedDialogue {
            let duration = max(candidate.endMs - candidate.startMs, 1)
            let overlapLimit = min(250, max(60, duration / 3))
            var maxOverlap = 0
            for existing in primaryDialogue {
                if existing.startMs >= candidate.endMs + minimumGapMarginMs { break }
                if existing.endMs <= candidate.startMs - minimumGapMarginMs { continue }
                let lo = max(existing.startMs, candidate.startMs)
                let hi = min(existing.endMs, candidate.endMs)
                if hi > lo {
                    maxOverlap = max(maxOverlap, hi - lo)
                    if maxOverlap >= overlapLimit { break }
                }
            }
            if maxOverlap < overlapLimit {
                rescued.append(candidate)
            }
        }
        guard !rescued.isEmpty else { return primary }
        return (primary + rescued).sorted { lhs, rhs in
            if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
            return lhs.endMs < rhs.endMs
        }
    }

    // MARK: - Time-Slice Atomic Bilingual ASS Composer

    /// Composes a single ASS v4+ document stacking Primary above Secondary at the bottom with zero overlap
    /// and strict visual hierarchy derived from `SubtitleRenderConfig.Parameters`.
    static func composeBilingualASS(
        primary: [Cue],
        secondary: [Cue],
        params: SubtitleRenderConfig.Parameters
    ) -> String {
        let spec = params.preset.mpvSpec
        // Compose bilingual ASS at base 1.0 font sizes and let libass's `sub-ass-override=scale` +
        // `sub-scale` scale both lines smoothly on GPU with zero file rewrites when user changes size.
        let primarySize = max(Int(spec.fontSize.rounded()), 16)
        let secondarySize = max(Int((spec.fontSize * spec.secondaryScaleRatio).rounded()), 12)
        let useMargins = params.useMarginsInLetterbox && params.effectiveUseMargins
        let marginV = spec.marginY + (useMargins ? max(params.safeExtraMarginY, 0) : 0)

        let primaryColor = mpvColorToASS(spec.textColor)
        let secondaryColor = mpvColorToASS(spec.secondaryTextColor)
        let isBox = spec.borderStyle == "background-box"
        let borderStyleCode = isBox ? 3 : 1
        let outlineColor = isBox ? mpvColorToASS(spec.backColor) : mpvColorToASS(spec.outlineColor)
        let backColor = isBox ? mpvColorToASS(spec.backColor) : mpvColorToASS(spec.shadowColor)
        let outlineSize = String(format: "%.2f", spec.outlineSize)
        let secondaryOutlineSize = String(format: "%.2f", isBox ? max(spec.outlineSize - 1.0, 4.0) : max(spec.outlineSize * 0.74, 0.65))
        let shadowSize = String(format: "%.2f", spec.shadowOffset)
        let secondaryShadowSize = String(format: "%.2f", spec.shadowOffset * 0.80)
        let boldFlag = spec.bold ? -1 : 0
        let secondaryItalicFlag = spec.secondaryItalic ? -1 : 0
        let spacing = String(format: "%.2f", spec.spacing)
        let secondarySpacing = String(format: "%.2f", max(spec.spacing + 0.10, 0.45))
        let blurTag = spec.blur > 0.01 ? String(format: "\\blur%.2f", spec.blur) : ""

        var out: [String] = [
            "[Script Info]",
            "ScriptType: v4.00+",
            "PlayResX: 1280",
            "PlayResY: 720",
            "WrapStyle: 0",
            "ScaledBorderAndShadow: yes",
            "Collisions: Normal",
            "",
            "[V4+ Styles]",
            "Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding",
            "Style: Primary,\(params.font),\(primarySize),\(primaryColor),\(primaryColor),\(outlineColor),\(backColor),\(boldFlag),0,0,0,100,100,\(spacing),0,\(borderStyleCode),\(outlineSize),\(shadowSize),2,\(spec.marginX),\(spec.marginX),\(marginV),1",
            "Style: Secondary,\(spec.secondaryFontName),\(secondarySize),\(secondaryColor),\(secondaryColor),\(outlineColor),\(backColor),0,\(secondaryItalicFlag),0,0,100,100,\(secondarySpacing),0,\(borderStyleCode),\(secondaryOutlineSize),\(secondaryShadowSize),2,\(spec.marginX),\(spec.marginX),\(marginV),1",
            "",
            "[Events]",
            "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text"
        ]

        let primaryOverlays = primary.filter(\.isPositionedOverlay)
        let secondaryOverlays = secondary.filter(\.isPositionedOverlay)
        let primaryDialogue = primary.filter { !$0.isPositionedOverlay }
        let secondaryDialogue = secondary.filter { !$0.isPositionedOverlay }

        for cue in primaryOverlays {
            out.append("Dialogue: 1,\(formatASSTimestamp(cue.startMs)),\(formatASSTimestamp(cue.endMs)),Primary,,0,0,0,,\(cue.text)")
        }
        for cue in secondaryOverlays {
            out.append("Dialogue: 1,\(formatASSTimestamp(cue.startMs)),\(formatASSTimestamp(cue.endMs)),Secondary,,0,0,0,,\(cue.text)")
        }

        let atomicEvents = buildAtomicEvents(primary: primaryDialogue, secondary: secondaryDialogue, blurTag: blurTag)
        for event in atomicEvents {
            out.append("Dialogue: 0,\(formatASSTimestamp(event.startMs)),\(formatASSTimestamp(event.endMs)),\(event.style),,0,0,0,,\(event.text)")
        }
        return out.joined(separator: "\n") + "\n"
    }

    private struct AtomicEvent: Equatable {
        var startMs: Int
        var endMs: Int
        let style: String
        let text: String
    }

    /// Stabilizes secondary cue boundaries against `primary` to eliminate per-line vertical jumps
    /// and trailing solo-line flashes caused by 100–450ms timing jitter between two independent tracks:
    /// 1. Snaps a secondary cue's start/end to a matching primary cue's start/end within `±450ms`.
    /// 2. Bridges tiny `<= 220ms` inter-cue gaps between consecutive secondary cues while a primary
    ///    cue spans across the gap, keeping the upper primary line rock-steady without bouncing down/up.
    static func stabilizeSecondaryTiming(
        primary: [Cue],
        secondary: [Cue],
        snapToleranceMs: Int = 450,
        bridgeGapMs: Int = 220
    ) -> [Cue] {
        guard !primary.isEmpty, !secondary.isEmpty else { return secondary }
        let sortedPrimary = primary.sorted { $0.startMs < $1.startMs }
        var adjusted = secondary.sorted { $0.startMs < $1.startMs }

        for idx in adjusted.indices {
            let cue = adjusted[idx]
            let prevEnd = idx > 0 ? adjusted[idx - 1].endMs : 0
            let nextStart = idx + 1 < adjusted.count ? adjusted[idx + 1].startMs : Int.max

            var newStart = cue.startMs
            var newEnd = cue.endMs

            // Snap start boundary to nearest primary start within tolerance (without invading previous cue).
            var bestStartDist = snapToleranceMs + 1
            var snappedStart: Int?
            for p in sortedPrimary {
                if p.startMs > cue.startMs + snapToleranceMs { break }
                let dist = abs(p.startMs - cue.startMs)
                if dist < bestStartDist && p.startMs >= prevEnd && p.startMs < cue.endMs {
                    bestStartDist = dist
                    snappedStart = p.startMs
                }
            }
            if let snappedStart { newStart = snappedStart }

            // Snap end boundary to nearest primary end within tolerance (without invading next cue).
            var bestEndDist = snapToleranceMs + 1
            var snappedEnd: Int?
            for p in sortedPrimary {
                if p.startMs > cue.endMs + snapToleranceMs { break }
                let dist = abs(p.endMs - cue.endMs)
                if dist < bestEndDist && p.endMs <= nextStart && p.endMs > newStart {
                    bestEndDist = dist
                    snappedEnd = p.endMs
                }
            }
            if let snappedEnd { newEnd = snappedEnd }

            if newEnd > newStart {
                adjusted[idx] = Cue(
                    startMs: newStart,
                    endMs: newEnd,
                    text: cue.text,
                    isPositionedOverlay: cue.isPositionedOverlay
                )
            }
        }

        // Bridge tiny secondary gaps that occur inside an active primary cue so the primary line stays anchored.
        if adjusted.count >= 2 {
            for idx in 0..<(adjusted.count - 1) {
                let gapStart = adjusted[idx].endMs
                let gapEnd = adjusted[idx + 1].startMs
                let gap = gapEnd - gapStart
                guard gap > 0, gap <= bridgeGapMs else { continue }
                let coveredByPrimary = sortedPrimary.contains { p in
                    p.startMs <= gapStart && p.endMs >= gapEnd
                }
                if coveredByPrimary {
                    adjusted[idx] = Cue(
                        startMs: adjusted[idx].startMs,
                        endMs: gapEnd,
                        text: adjusted[idx].text,
                        isPositionedOverlay: adjusted[idx].isPositionedOverlay
                    )
                }
            }
        }

        return adjusted
    }

    private static func buildAtomicEvents(
        primary: [Cue],
        secondary: [Cue],
        blurTag: String
    ) -> [AtomicEvent] {
        let sortedPrimary = primary.sorted { $0.startMs < $1.startMs }
        let sortedSecondary = stabilizeSecondaryTiming(primary: sortedPrimary, secondary: secondary)
        var boundaries: [Int] = []
        boundaries.reserveCapacity((sortedPrimary.count + sortedSecondary.count) * 2)
        for c in sortedPrimary {
            boundaries.append(c.startMs)
            boundaries.append(c.endMs)
        }
        for c in sortedSecondary {
            boundaries.append(c.startMs)
            boundaries.append(c.endMs)
        }
        guard boundaries.count >= 2 else { return [] }
        boundaries.sort()

        var uniqueBounds: [Int] = []
        uniqueBounds.reserveCapacity(boundaries.count)
        for t in boundaries {
            if uniqueBounds.last != t {
                uniqueBounds.append(t)
            }
        }
        guard uniqueBounds.count >= 2 else { return [] }

        var events: [AtomicEvent] = []
        events.reserveCapacity(uniqueBounds.count)
        var pStart = 0
        var sStart = 0

        for idx in 0..<(uniqueBounds.count - 1) {
            let segStart = uniqueBounds[idx]
            let segEnd = uniqueBounds[idx + 1]
            guard segEnd > segStart else { continue }

            while pStart < sortedPrimary.count && sortedPrimary[pStart].endMs <= segStart {
                pStart += 1
            }
            while sStart < sortedSecondary.count && sortedSecondary[sStart].endMs <= segStart {
                sStart += 1
            }

            var activePrimary: [String] = []
            var pCursor = pStart
            while pCursor < sortedPrimary.count && sortedPrimary[pCursor].startMs < segEnd {
                let cue = sortedPrimary[pCursor]
                if cue.endMs > segStart && !activePrimary.contains(cue.text) {
                    activePrimary.append(cue.text)
                }
                pCursor += 1
            }

            var activeSecondary: [String] = []
            var sCursor = sStart
            while sCursor < sortedSecondary.count && sortedSecondary[sCursor].startMs < segEnd {
                let cue = sortedSecondary[sCursor]
                if cue.endMs > segStart && !activeSecondary.contains(cue.text) {
                    activeSecondary.append(cue.text)
                }
                sCursor += 1
            }

            guard !activePrimary.isEmpty || !activeSecondary.isEmpty else { continue }
            let style: String
            let payload: String
            let blurPrefix = blurTag.isEmpty ? "" : "{\(blurTag)}"
            if !activePrimary.isEmpty && !activeSecondary.isEmpty {
                style = "Primary"
                let pText = activePrimary.joined(separator: "\\N")
                let sText = activeSecondary.joined(separator: "\\N")
                let secondaryOverride = blurTag.isEmpty ? "{\\rSecondary}" : "{\\rSecondary\(blurTag)}"
                payload = "\(blurPrefix)\(pText)\\N\(secondaryOverride)\(sText)"
            } else if !activePrimary.isEmpty {
                style = "Primary"
                payload = "\(blurPrefix)\(activePrimary.joined(separator: "\\N"))"
            } else {
                style = "Secondary"
                payload = "\(blurPrefix)\(activeSecondary.joined(separator: "\\N"))"
            }

            if var last = events.last, last.endMs == segStart, last.style == style, last.text == payload {
                last.endMs = segEnd
                events[events.count - 1] = last
            } else {
                events.append(AtomicEvent(startMs: segStart, endMs: segEnd, style: style, text: payload))
            }
        }
        return events
    }

    /// Converts mpv `#AARRGGBB` (AA=opacity, FF=opaque) to ASS `&HAABBGGRR` (AA=transparency, 00=opaque).
    static func mpvColorToASS(_ mpvHex: String) -> String {
        let raw = mpvHex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard raw.count == 8, let value = UInt32(raw, radix: 16) else {
            return "&H00FFFFFF"
        }
        let alpha = Int((value >> 24) & 0xFF)
        let red = Int((value >> 16) & 0xFF)
        let green = Int((value >> 8) & 0xFF)
        let blue = Int(value & 0xFF)
        let assAlpha = max(0, min(255, 255 - alpha))
        return String(format: "&H%02X%02X%02X%02X", assAlpha, blue, green, red)
    }

    static func formatASSTimestamp(_ ms: Int) -> String {
        let safe = max(ms, 0)
        let centis = (safe / 10) % 100
        let totalSeconds = safe / 1000
        let seconds = totalSeconds % 60
        let minutes = (totalSeconds / 60) % 60
        let hours = totalSeconds / 3600
        return String(format: "%d:%02d:%02d.%02d", hours, minutes, seconds, centis)
    }

    /// Writes a composed bilingual ASS script into a unique temporary file for libmpv mounting.
    static func writeTemporaryMergedFile(
        primary: [Cue],
        secondary: [Cue],
        params: SubtitleRenderConfig.Parameters
    ) throws -> URL {
        let ass = composeBilingualASS(primary: primary, secondary: secondary, params: params)
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(mergedFilenamePrefix)\(UUID().uuidString).ass")
        try Data(ass.utf8).write(to: fileURL, options: .atomic)
        return fileURL
    }
}

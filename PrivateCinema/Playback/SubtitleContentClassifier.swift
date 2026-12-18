import Foundation

/// Content-verified classification of a text subtitle track so the smart engine never relies solely
/// on untrustworthy MKV/Jellyfin metadata titles (e.g. a track titled "简体中文" that actually contains
/// Chinese+English bilingual lines, or a rich styled/effects ASS track).
struct SubtitleContentProfile: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// Styled/effects ASS with multiple styles or frequent positioned/animated tags (`\pos`, `\move`, `\fad`, `\t`).
        /// Must preserve native ASS layout and NEVER be stacked with a secondary subtitle.
        case styledEffectsASS
        /// Single-track bilingual Chinese+English text subtitle (e.g. `中文\nEnglish`).
        /// Already bilingual — NEVER stack a secondary subtitle on top of it.
        case singleTrackBilingual
        /// Clean single-language Chinese text subtitle.
        case chineseText
        /// Clean single-language English/Latin text subtitle.
        case englishText
        /// Valid text subtitle in another language (Japanese, Korean, French, etc.).
        case otherText
        /// Too few cues or unparseable garbage.
        case emptyOrInvalid
    }

    let kind: Kind
    let cueCount: Int
    let bilingualCueRatio: Double
    let cjkCueRatio: Double
    let latinCueRatio: Double
    let assStyleCount: Int
    let assEffectCueRatio: Double

    /// True when stacking a secondary subtitle would corrupt layout or duplicate content.
    var forbidsSecondaryStacking: Bool {
        switch kind {
        case .styledEffectsASS, .singleTrackBilingual, .emptyOrInvalid:
            return true
        case .chineseText, .englishText, .otherText:
            return false
        }
    }

    var isValidChineseOrBilingual: Bool {
        kind == .chineseText || kind == .singleTrackBilingual || (kind == .styledEffectsASS && cjkCueRatio >= 0.35)
    }
}

enum SubtitleContentClassifier {
    private static let minimumValidCues = 8
    private static let sampleLimit = 60

    static func classify(data: Data, fileExtension: String?) -> SubtitleContentProfile {
        let decoded = SubtitleTranscoder.decode(data).text
        return classify(text: decoded, fileExtension: fileExtension)
    }

    static func classify(text rawText: String, fileExtension: String?) -> SubtitleContentProfile {
        let normalized = rawText
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let ext = (fileExtension ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let isASS = ext == "ass" || ext == "ssa" || (normalized.contains("[Events]") && normalized.contains("Dialogue:"))

        var assStyleCount = 0
        var assEffectRatio = 0.0
        if isASS {
            let assStats = scanASSEffects(normalized)
            assStyleCount = assStats.styleCount
            assEffectRatio = assStats.effectCueRatio
        }

        let cues = BilingualSubtitleMerger.parse(text: normalized, fileExtension: ext)
        return evaluate(
            cues: cues,
            isASS: isASS,
            assStyleCount: assStyleCount,
            assEffectCueRatio: assEffectRatio
        )
    }

    static func classify(cues: [BilingualSubtitleMerger.Cue]) -> SubtitleContentProfile {
        let positionedCount = cues.filter(\.isPositionedOverlay).count
        let effectRatio = cues.isEmpty ? 0.0 : Double(positionedCount) / Double(cues.count)
        return evaluate(
            cues: cues,
            isASS: positionedCount > 0,
            assStyleCount: 0,
            assEffectCueRatio: effectRatio
        )
    }

    // MARK: - Private Sampling & Heuristics

    private static func evaluate(
        cues: [BilingualSubtitleMerger.Cue],
        isASS: Bool,
        assStyleCount: Int,
        assEffectCueRatio: Double
    ) -> SubtitleContentProfile {
        let dialogueCues = cues.filter { !$0.isPositionedOverlay }
        let positionedCount = cues.count - dialogueCues.count
        guard cues.count >= minimumValidCues else {
            return SubtitleContentProfile(
                kind: .emptyOrInvalid,
                cueCount: cues.count,
                bilingualCueRatio: 0,
                cjkCueRatio: 0,
                latinCueRatio: 0,
                assStyleCount: assStyleCount,
                assEffectCueRatio: assEffectCueRatio
            )
        }

        let sample = pickEvenSample(from: dialogueCues.isEmpty ? cues : dialogueCues, limit: sampleLimit)
        var bilingualCount = 0
        var cjkCount = 0
        var latinCount = 0
        var kanaOrHangulCount = 0

        for cue in sample {
            let text = cue.text
                .replacingOccurrences(of: "\\N", with: " ")
                .replacingOccurrences(of: #"\{[^}]*\}"#, with: "", options: .regularExpression)
            let hasCJK = containsHan(text)
            let hasLatinWord = containsLatinWord(text)
            let hasKanaOrHangul = containsKanaOrHangul(text)
            if hasCJK { cjkCount += 1 }
            if hasLatinWord { latinCount += 1 }
            if hasKanaOrHangul { kanaOrHangulCount += 1 }
            if hasCJK && hasLatinWord { bilingualCount += 1 }
        }

        let denom = Double(max(sample.count, 1))
        let bilingualRatio = Double(bilingualCount) / denom
        let cjkRatio = Double(cjkCount) / denom
        let latinRatio = Double(latinCount) / denom
        let kanaHangulRatio = Double(kanaOrHangulCount) / denom

        let isRichEffectsASS = isASS && (
            assStyleCount >= 3
                || assEffectCueRatio >= 0.08
                || positionedCount >= 5
        )
        // Detect BOTH inline bilingual ("中文\nEnglish" in one cue) AND split-line bilingual
        // (separate Chinese Dialogue and English Dialogue entries at matching timestamps in the same file).
        let isInlineBilingual = bilingualRatio >= 0.30 && bilingualCount >= 4
        let isSplitLineBilingual = cjkRatio >= 0.25 && latinRatio >= 0.25 && cjkCount >= 4 && latinCount >= 4

        let kind: SubtitleContentProfile.Kind
        if isRichEffectsASS {
            kind = .styledEffectsASS
        } else if isInlineBilingual || isSplitLineBilingual {
            kind = .singleTrackBilingual
        } else if cjkRatio >= 0.40 && kanaHangulRatio < 0.25 {
            kind = .chineseText
        } else if latinRatio >= 0.60 && cjkRatio < 0.08 {
            kind = .englishText
        } else {
            kind = .otherText
        }

        return SubtitleContentProfile(
            kind: kind,
            cueCount: cues.count,
            bilingualCueRatio: bilingualRatio,
            cjkCueRatio: cjkRatio,
            latinCueRatio: latinRatio,
            assStyleCount: assStyleCount,
            assEffectCueRatio: assEffectCueRatio
        )
    }

    private static func scanASSEffects(_ text: String) -> (styleCount: Int, effectCueRatio: Double) {
        var inStyles = false
        var styles: Set<String> = []
        var sampledDialogues = 0
        var effectDialogues = 0

        for rawLine in text.components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
                inStyles = trimmed.caseInsensitiveCompare("[V4+ Styles]") == .orderedSame
                    || trimmed.caseInsensitiveCompare("[V4 Styles]") == .orderedSame
                continue
            }
            if inStyles && trimmed.hasPrefix("Style:") {
                let payload = trimmed.dropFirst(6).trimmingCharacters(in: .whitespaces)
                let name = payload.split(separator: ",", maxSplits: 1).first.map {
                    String($0).trimmingCharacters(in: .whitespaces).lowercased()
                } ?? ""
                if !name.isEmpty { styles.insert(name) }
                continue
            }
            if trimmed.hasPrefix("Dialogue:") {
                sampledDialogues += 1
                if trimmed.range(
                    of: #"\\(?:pos|move|org|fad|fade|t|clip|iclip|an[4-9]|frz|fscx|fscy|k[fo]?)\b"#,
                    options: .regularExpression
                ) != nil {
                    effectDialogues += 1
                }
                if sampledDialogues >= 80 { break }
            }
        }

        let ratio = sampledDialogues > 0 ? Double(effectDialogues) / Double(sampledDialogues) : 0.0
        return (styles.count, ratio)
    }

    private static func pickEvenSample<T>(from items: [T], limit: Int) -> [T] {
        guard items.count > limit, limit > 0 else { return items }
        var sample: [T] = []
        sample.reserveCapacity(limit)
        let stride = Double(items.count - 1) / Double(limit - 1)
        for i in 0..<limit {
            let idx = min(items.count - 1, Int((Double(i) * stride).rounded()))
            sample.append(items[idx])
        }
        return sample
    }

    private static func containsHan(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value) || (0x3400...0x4DBF).contains(scalar.value)
        }
    }

    private static func containsKanaOrHangul(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x3040...0x30FF).contains(scalar.value) || (0xAC00...0xD7AF).contains(scalar.value)
        }
    }

    /// Requires at least one real Latin word (≥2 consecutive ASCII letters) so stray punctuation or
    /// numbers like "2024" or "A." inside Chinese sentences don't cause false bilingual positives.
    private static func containsLatinWord(_ text: String) -> Bool {
        var run = 0
        for scalar in text.unicodeScalars {
            if scalar.isASCII && ((scalar.value >= 65 && scalar.value <= 90) || (scalar.value >= 97 && scalar.value <= 122)) {
                run += 1
                if run >= 2 { return true }
            } else {
                run = 0
            }
        }
        return false
    }
}

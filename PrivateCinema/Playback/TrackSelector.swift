import Foundation

#if os(macOS)
import CoreAudio
#elseif os(iOS)
import AVFoundation
#endif

enum TrackSelector {
    struct AudioCandidate: Equatable {
        let id: String
        let title: String?
        let language: String?
        let codec: String?
        let channels: Int?
        let isDefault: Bool
    }

    struct SubtitleCandidate: Equatable {
        let id: String
        let title: String?
        let language: String?
        let codec: String?
        let isDefault: Bool
        let isForced: Bool
        let isSDH: Bool
        let isExternal: Bool
    }

    /// Semantic & exact track preference remembered per TV series, movie, or local file.
    struct SeriesTrackPreference: Codable, Equatable, Sendable {
        var audioLanguage: String?
        var audioTitle: String?
        var subtitleLanguage: String?
        var subtitleTitle: String?
        var subtitleTrackID: String?
        var subtitleCodec: String?
        var subtitleDisabled: Bool
        var secondarySubtitleLanguage: String?
        var secondarySubtitleTitle: String?
        var secondarySubtitleTrackID: String?
        var secondarySubtitleCodec: String?
        var secondarySubtitleDisabled: Bool
        var updatedAt: Date

        init(
            audioLanguage: String? = nil,
            audioTitle: String? = nil,
            subtitleLanguage: String? = nil,
            subtitleTitle: String? = nil,
            subtitleTrackID: String? = nil,
            subtitleCodec: String? = nil,
            subtitleDisabled: Bool = false,
            secondarySubtitleLanguage: String? = nil,
            secondarySubtitleTitle: String? = nil,
            secondarySubtitleTrackID: String? = nil,
            secondarySubtitleCodec: String? = nil,
            secondarySubtitleDisabled: Bool = false,
            updatedAt: Date = Date()
        ) {
            self.audioLanguage = audioLanguage
            self.audioTitle = audioTitle
            self.subtitleLanguage = subtitleLanguage
            self.subtitleTitle = subtitleTitle
            self.subtitleTrackID = subtitleTrackID
            self.subtitleCodec = subtitleCodec
            self.subtitleDisabled = subtitleDisabled
            self.secondarySubtitleLanguage = secondarySubtitleLanguage
            self.secondarySubtitleTitle = secondarySubtitleTitle
            self.secondarySubtitleTrackID = secondarySubtitleTrackID
            self.secondarySubtitleCodec = secondarySubtitleCodec
            self.secondarySubtitleDisabled = secondarySubtitleDisabled
            self.updatedAt = updatedAt
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            audioLanguage = try container.decodeIfPresent(String.self, forKey: .audioLanguage)
            audioTitle = try container.decodeIfPresent(String.self, forKey: .audioTitle)
            subtitleLanguage = try container.decodeIfPresent(String.self, forKey: .subtitleLanguage)
            subtitleTitle = try container.decodeIfPresent(String.self, forKey: .subtitleTitle)
            subtitleTrackID = try container.decodeIfPresent(String.self, forKey: .subtitleTrackID)
            subtitleCodec = try container.decodeIfPresent(String.self, forKey: .subtitleCodec)
            subtitleDisabled = try container.decodeIfPresent(Bool.self, forKey: .subtitleDisabled) ?? false
            secondarySubtitleLanguage = try container.decodeIfPresent(String.self, forKey: .secondarySubtitleLanguage)
            secondarySubtitleTitle = try container.decodeIfPresent(String.self, forKey: .secondarySubtitleTitle)
            secondarySubtitleTrackID = try container.decodeIfPresent(String.self, forKey: .secondarySubtitleTrackID)
            secondarySubtitleCodec = try container.decodeIfPresent(String.self, forKey: .secondarySubtitleCodec)
            secondarySubtitleDisabled = try container.decodeIfPresent(Bool.self, forKey: .secondarySubtitleDisabled) ?? false
            updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        }
    }

    enum SubtitleSelectionResult: Equatable {
        case disable
        case track(SubtitleCandidate)
        case keepCurrent
    }

    /// Matches a remembered per-series audio preference semantically before falling back to smart default.
    static func selectPreferredAudio(
        from tracks: [AudioCandidate],
        preference: SeriesTrackPreference?
    ) -> AudioCandidate? {
        guard !tracks.isEmpty else { return nil }
        if let pref = preference, (pref.audioLanguage != nil || pref.audioTitle != nil) {
            let prefLang = normalizeLanguage(pref.audioLanguage)
            let prefTitle = normalizedHint(pref.audioTitle)
            if let exact = tracks.enumerated().max(by: { lhs, rhs in
                let ls = rememberedAudioScore(lhs.element, prefLang: prefLang, prefTitle: prefTitle)
                let rs = rememberedAudioScore(rhs.element, prefLang: prefLang, prefTitle: prefTitle)
                if ls != rs { return ls < rs }
                return lhs.offset > rhs.offset
            }), rememberedAudioScore(exact.element, prefLang: prefLang, prefTitle: prefTitle) >= 1000 {
                return exact.element
            }
        }
        return selectDefaultAudio(from: tracks)
    }

    /// Matches a remembered per-series, per-movie, or per-file subtitle preference before falling back to smart default.
    static func selectPreferredSubtitle(
        from tracks: [SubtitleCandidate],
        preference: SeriesTrackPreference?,
        matchExactTrackID: Bool = false
    ) -> SubtitleSelectionResult {
        if let pref = preference {
            if pref.subtitleDisabled {
                return .disable
            }
            if pref.subtitleTrackID != nil || pref.subtitleLanguage != nil || pref.subtitleTitle != nil {
                let prefLang = normalizeLanguage(pref.subtitleLanguage)
                let prefTitle = normalizedHint(pref.subtitleTitle)
                let prefTier = subtitlePreferenceTier(title: prefTitle ?? "", lang: prefLang ?? "")
                let exactID = matchExactTrackID ? pref.subtitleTrackID : nil
                if let matched = tracks.enumerated().max(by: { lhs, rhs in
                    let ls = rememberedSubtitleScore(
                        lhs.element,
                        prefLang: prefLang,
                        prefTitle: prefTitle,
                        prefTier: prefTier,
                        prefTrackID: exactID,
                        prefCodec: pref.subtitleCodec
                    )
                    let rs = rememberedSubtitleScore(
                        rhs.element,
                        prefLang: prefLang,
                        prefTitle: prefTitle,
                        prefTier: prefTier,
                        prefTrackID: exactID,
                        prefCodec: pref.subtitleCodec
                    )
                    if ls != rs { return ls < rs }
                    return lhs.offset > rhs.offset
                }), rememberedSubtitleScore(
                    matched.element,
                    prefLang: prefLang,
                    prefTitle: prefTitle,
                    prefTier: prefTier,
                    prefTrackID: exactID,
                    prefCodec: pref.subtitleCodec
                ) >= 1000 {
                    return .track(matched.element)
                }
            }
        }
        if let fallback = selectDefaultSubtitle(from: tracks) {
            return .track(fallback)
        }
        return .keepCurrent
    }

    static func isBitmapCodec(_ codec: String?) -> Bool {
        let normalized = (codec ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.contains("pgs") || normalized.contains("hdmv")
            || normalized.contains("dvd") || normalized.contains("vobsub")
            || normalized.contains("dvb") || normalized.contains("xsub")
    }

    /// Infers a canonical ISO-639-2 language code (`"zho"`, `"eng"`, `"jpn"`, `"kor"`, `"fra"`, `"deu"`, etc.)
    /// from an audio track's language tag and/or title (catching Chinese/Cantonese tracks tagged `und`).
    static func resolvedAudioLanguage(for track: AudioCandidate) -> String? {
        if let normalized = normalizeLanguage(track.language) {
            return normalized
        }
        guard let title = track.title?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !title.isEmpty else { return nil }
        if title.contains("国语") || title.contains("國語") || title.contains("粤语") || title.contains("粵語")
            || title.contains("普通话") || title.contains("中文") || title.contains("华语")
            || title.contains("mandarin") || title.contains("cantonese") || title.contains("chinese") {
            return "zho"
        }
        if title.contains("英语") || title.contains("英文") || title.contains("english") { return "eng" }
        if title.contains("日语") || title.contains("日文") || title.contains("japanese") { return "jpn" }
        if title.contains("韩语") || title.contains("韩文") || title.contains("korean") { return "kor" }
        if title.contains("法语") || title.contains("法文") || title.contains("french") { return "fra" }
        if title.contains("德语") || title.contains("德文") || title.contains("german") { return "deu" }
        if title.contains("西班牙") || title.contains("spanish") { return "spa" }
        if title.contains("意大利") || title.contains("italian") { return "ita" }
        if title.contains("俄语") || title.contains("russian") { return "rus" }
        return nil
    }

    /// Resolves an optional secondary subtitle track for bilingual playback, honoring per-media/series
    /// memory first and falling back to audio-language-aware pairing when `autoBilingual` is enabled:
    /// - Chinese audio (`zho`): stays clean single-language Chinese (never stacks English).
    /// - English audio (`eng`) or unknown (`nil`): pairs Chinese + English.
    /// - Other foreign audio (`jpn`, `kor`, `fra`, `deu`, ...): pairs Chinese + matching original-language
    ///   text track ONLY if present in source (never falls back to second-hand English).
    /// Never pairs onto bitmap PGS tracks or single-track bilingual subs.
    static func selectPreferredSecondarySubtitle(
        from tracks: [SubtitleCandidate],
        primary: SubtitleCandidate,
        autoBilingual: Bool,
        preference: SeriesTrackPreference?,
        matchExactTrackID: Bool = false,
        audioLanguage: String? = nil
    ) -> SubtitleSelectionResult {
        let primaryIsBitmap = isBitmapCodec(primary.codec)
        let eligible = tracks.filter { candidate in
            candidate.id != primary.id && !(primaryIsBitmap && isBitmapCodec(candidate.codec))
        }
        guard !eligible.isEmpty else { return .disable }

        if let pref = preference {
            if pref.secondarySubtitleDisabled {
                return .disable
            }
            if pref.secondarySubtitleTrackID != nil || pref.secondarySubtitleLanguage != nil || pref.secondarySubtitleTitle != nil {
                let prefLang = normalizeLanguage(pref.secondarySubtitleLanguage)
                let prefTitle = normalizedHint(pref.secondarySubtitleTitle)
                let prefTier = subtitlePreferenceTier(title: prefTitle ?? "", lang: prefLang ?? "")
                let exactID = matchExactTrackID ? pref.secondarySubtitleTrackID : nil
                if let matched = eligible.enumerated().max(by: { lhs, rhs in
                    let ls = rememberedSubtitleScore(
                        lhs.element,
                        prefLang: prefLang,
                        prefTitle: prefTitle,
                        prefTier: prefTier,
                        prefTrackID: exactID,
                        prefCodec: pref.secondarySubtitleCodec
                    )
                    let rs = rememberedSubtitleScore(
                        rhs.element,
                        prefLang: prefLang,
                        prefTitle: prefTitle,
                        prefTier: prefTier,
                        prefTrackID: exactID,
                        prefCodec: pref.secondarySubtitleCodec
                    )
                    if ls != rs { return ls < rs }
                    return lhs.offset > rhs.offset
                }), rememberedSubtitleScore(
                    matched.element,
                    prefLang: prefLang,
                    prefTitle: prefTitle,
                    prefTier: prefTier,
                    prefTrackID: exactID,
                    prefCodec: pref.secondarySubtitleCodec
                ) >= 1000 {
                    return .track(matched.element)
                }
            }
        }

        guard autoBilingual else { return .disable }
        // Never auto-stack a secondary track onto a bitmap/PGS primary track: Blu-ray PGS tracks
        // frequently contain unlabeled 2-line Chinese+English bitmaps and collide with secondary text.
        guard !primaryIsBitmap else { return .disable }
        let primaryTitle = (primary.title ?? "").lowercased()
        let primaryLang = (primary.language ?? "").lowercased()
        if isBilingualZhEn(title: primaryTitle, lang: primaryLang) {
            return .disable
        }

        let normalizedAudio = normalizeLanguage(audioLanguage)
        // Chinese-language films/dubs never need an automatic secondary translation track.
        if normalizedAudio == "zho" {
            return .disable
        }

        let primaryIsChinese = isSimplifiedChinese(title: primaryTitle, lang: primaryLang)
            || isTraditionalChinese(title: primaryTitle, lang: primaryLang)
            || isGenericChinese(title: primaryTitle, lang: primaryLang)
        let primaryIsEnglish = isEnglish(title: primaryTitle, lang: primaryLang)

        let textEligible = eligible.filter { !isBitmapCodec($0.codec) && !$0.isForced }

        // Non-English foreign films (Japanese/Korean/French/German/etc.): only pair with an existing
        // original-language text subtitle from the source; never stack second-hand English translation.
        if let foreignLang = normalizedAudio, foreignLang != "eng" {
            guard primaryIsChinese else { return .disable }
            let nativePool = textEligible.filter { candidate in
                let t = (candidate.title ?? "").lowercased()
                let l = (candidate.language ?? "").lowercased()
                guard !isBilingualZhEn(title: t, lang: l) else { return false }
                return matchesForeignLanguage(candidate, canonicalCode: foreignLang)
            }
            if let best = selectBestForeignCompanion(from: nativePool) {
                return .track(best)
            }
            return .disable
        }

        let targetPool: [SubtitleCandidate]
        if primaryIsChinese {
            targetPool = textEligible.filter {
                let t = ($0.title ?? "").lowercased()
                let l = ($0.language ?? "").lowercased()
                return !isBilingualZhEn(title: t, lang: l) && isEnglish(title: t, lang: l)
            }
        } else if primaryIsEnglish {
            targetPool = textEligible.filter {
                let t = ($0.title ?? "").lowercased()
                let l = ($0.language ?? "").lowercased()
                return !isBilingualZhEn(title: t, lang: l)
                    && (isSimplifiedChinese(title: t, lang: l)
                        || isTraditionalChinese(title: t, lang: l)
                        || isGenericChinese(title: t, lang: l))
            }
        } else {
            return .disable
        }

        if let best = selectDefaultSubtitle(from: targetPool) {
            return .track(best)
        }
        return .disable
    }

    private static func matchesForeignLanguage(_ track: SubtitleCandidate, canonicalCode: String) -> Bool {
        if normalizeLanguage(track.language) == canonicalCode { return true }
        let title = (track.title ?? "").lowercased()
        let titleHints: [String: [String]] = [
            "jpn": ["japanese", "日本語", "日语", "日文", "jpn"],
            "kor": ["korean", "한국어", "韩语", "韩文", "kor"],
            "fra": ["french", "français", "francais", "法语", "法文"],
            "deu": ["german", "deutsch", "德语", "德文"],
            "spa": ["spanish", "español", "espanol", "西班牙语", "西语"],
            "ita": ["italian", "italiano", "意大利语", "意语"],
            "rus": ["russian", "русский", "俄语", "俄文"]
        ]
        if let hints = titleHints[canonicalCode], hints.contains(where: { title.contains($0) }) {
            return true
        }
        return false
    }

    private static func selectBestForeignCompanion(from pool: [SubtitleCandidate]) -> SubtitleCandidate? {
        guard !pool.isEmpty else { return nil }
        return pool.enumerated().max { lhs, rhs in
            let ls = foreignCompanionScore(lhs.element)
            let rs = foreignCompanionScore(rhs.element)
            if ls != rs { return ls < rs }
            return lhs.offset > rhs.offset
        }?.element
    }

    private static func foreignCompanionScore(_ track: SubtitleCandidate) -> Int {
        let title = (track.title ?? "").lowercased()
        var score = 0
        let codec = (track.codec ?? "").lowercased()
        if codec == "ass" || codec == "ssa" { score += 300 }
        else if codec == "subrip" || codec == "srt" || codec == "webvtt" || codec == "vtt" { score += 200 }
        if track.isSDH || title.contains("sdh") || title.contains("cc") || title.contains("hearing") { score -= 500 }
        if title.contains("signs") || title.contains("songs") || title.contains("forced") { score -= 2_000 }
        if track.isDefault { score += 50 }
        return score
    }

    /// Selects the preferred audio track following PRD FR-07.02:
    /// original language first, higher quality main track within the same language,
    /// avoiding commentary / audio-description tracks unless no main track exists.
    static func selectDefaultAudio(
        from tracks: [AudioCandidate],
        preferredLanguage: String? = nil
    ) -> AudioCandidate? {
        guard !tracks.isEmpty else { return nil }
        let nonCommentary = tracks.filter { !isCommentaryOrAD($0.title) }
        let pool = nonCommentary.isEmpty ? tracks : nonCommentary

        let targetLang: String?
        if let preferred = normalizeLanguage(preferredLanguage) {
            targetLang = preferred
        } else if let explicitOriginal = pool.first(where: { isExplicitOriginal($0.title) }),
                  let lang = normalizeLanguage(explicitOriginal.language) {
            targetLang = lang
        } else if let defaultMain = pool.first(where: { $0.isDefault }),
                  let lang = normalizeLanguage(defaultMain.language) {
            targetLang = lang
        } else {
            targetLang = pool.compactMap { normalizeLanguage($0.language) }.first
        }

        return pool.enumerated().max { lhs, rhs in
            let leftScore = audioScore(lhs.element, targetLanguage: targetLang)
            let rightScore = audioScore(rhs.element, targetLanguage: targetLang)
            if leftScore != rightScore { return leftScore < rightScore }
            return lhs.offset > rhs.offset
        }?.element
    }

    /// Selects the preferred subtitle track following PRD FR-06.02:
    /// single-track Chinese+English bilingual first -> Simplified Chinese -> Traditional Chinese -> English.
    /// Avoids forced-only and SDH tracks when clean full tracks exist in the same tier.
    static func selectDefaultSubtitle(from tracks: [SubtitleCandidate]) -> SubtitleCandidate? {
        guard !tracks.isEmpty else { return nil }
        let scored = tracks.enumerated().compactMap { offset, track -> (Int, Int, SubtitleCandidate)? in
            guard let score = subtitleScore(track) else { return nil }
            return (score, offset, track)
        }
        let preferred = scored.max { lhs, rhs in
            if lhs.0 != rhs.0 { return lhs.0 < rhs.0 }
            return lhs.1 > rhs.1
        }?.2
        return preferred ?? tracks.first { $0.isDefault && !$0.isForced }
            ?? tracks.first { !$0.isForced } ?? tracks.first
    }

    // MARK: - Audio Scoring

    private static func audioScore(_ track: AudioCandidate, targetLanguage: String?) -> Int {
        var score = 0
        if let targetLanguage, normalizeLanguage(track.language) == targetLanguage {
            score += 10_000
        }
        if isExplicitOriginal(track.title) {
            score += 2_000
        }
        score += audioCodecTier(track.codec, title: track.title) * 100
        score += min(track.channels ?? 0, 16) * 10
        if track.isDefault {
            score += 5
        }
        return score
    }

    private static func audioCodecTier(_ codec: String?, title: String?) -> Int {
        let combined = "\(codec ?? "") \(title ?? "")".lowercased()
        if combined.contains("truehd") || combined.contains("mlp") || combined.contains("dts-hd ma")
            || combined.contains("dts_hd_ma") || combined.contains("dts-hd.ma") || combined.contains("dtshd_ma")
            || combined.contains("flac") || combined.contains("pcm") || combined.contains("alac") {
            return 4
        }
        if combined.contains("dts-hd") || combined.contains("dts") || combined.contains("eac3")
            || combined.contains("ec-3") || combined.contains("e-ac-3") {
            return 3
        }
        if combined.contains("ac3") || combined.contains("ac-3") || combined.contains("opus") {
            return 2
        }
        if combined.contains("aac") || combined.contains("mp3") || combined.contains("vorbis") {
            return 1
        }
        return 0
    }

    static func isCommentaryOrAD(_ title: String?) -> Bool {
        guard let lower = title?.lowercased(), !lower.isEmpty else { return false }
        let keywords = [
            "commentary", "director", "cast", "audio description", "visually impaired",
            "descriptive", "narration", "评论", "解说", "导演", "幕后", "旁白", "口述影像"
        ]
        if keywords.contains(where: { lower.contains($0) }) { return true }
        return lower == "ad" || lower.contains(" (ad)") || lower.contains("[ad]")
    }

    private static func isExplicitOriginal(_ title: String?) -> Bool {
        guard let lower = title?.lowercased(), !lower.isEmpty else { return false }
        return lower.contains("original") || lower.contains("原声") || lower.contains("原音")
    }

    // MARK: - Subtitle Scoring

    private static func subtitleScore(_ track: SubtitleCandidate) -> Int? {
        let title = (track.title ?? "").lowercased()
        let lang = (track.language ?? "").lowercased()
        let isSDH = track.isSDH || title.contains("sdh") || title.contains("cc") || title.contains("hearing impaired")
            || title.contains("听障")
        let isForced = track.isForced || title.contains("forced") || title.contains("强制") || title.contains("特效字幕仅")
        let isSignsOnly = title.contains("signs") || title.contains("songs") || title.contains("屏幕字")

        let isBitmap = isBitmapCodec(track.codec)
        let isChineseTier: Bool
        let tier: Int
        if isBilingualZhEn(title: title, lang: lang) {
            isChineseTier = true
            tier = 40_000 + (isTraditional(title: title, lang: lang) ? 0 : 1_000)
        } else if isSimplifiedChinese(title: title, lang: lang) {
            isChineseTier = true
            tier = 30_000
        } else if isTraditionalChinese(title: title, lang: lang) {
            isChineseTier = true
            tier = 20_000
        } else if isGenericChinese(title: title, lang: lang) {
            isChineseTier = true
            tier = 28_000
        } else if isEnglish(title: title, lang: lang) {
            isChineseTier = false
            tier = 10_000
        } else {
            return nil
        }

        // Prioritize clean text subtitles (ASS/SRT/VTT) over bitmap PGS/VobSub within the same
        // language family, while keeping Chinese PGS ahead of English text when no Chinese text exists.
        var score = tier
        if !isBitmap {
            score += isChineseTier ? 25_000 : 2_000
        }
        if isForced || isSignsOnly { score -= 5_000 }
        if isSDH { score -= 1_500 }
        let codec = (track.codec ?? "").lowercased()
        if codec == "ass" || codec == "ssa" { score += 300 }
        else if codec == "subrip" || codec == "srt" || codec == "webvtt" || codec == "vtt" { score += 200 }
        else if codec.contains("pgs") || codec.contains("vobsub") || codec.contains("dvd") { score += 50 }
        if track.isDefault { score += 100 }
        return score
    }

    private static func isBilingualZhEn(title: String, lang: String) -> Bool {
        let bilingualKeywords = [
            "双语", "雙語", "中英", "简英", "簡英", "繁英", "英中", "bilingual",
            "chs&eng", "cht&eng", "chs+eng", "cht+eng", "sc&en", "tc&en",
            "zh&en", "zh+en", "chi+eng", "chi&eng", "简体&英文", "繁体&英文", "中/英"
        ]
        if bilingualKeywords.contains(where: { title.contains($0) }) { return true }
        let hasChinese = title.contains("简") || title.contains("繁") || title.contains("中")
            || title.contains("chs") || title.contains("cht") || isGenericChinese(title: title, lang: lang)
        let hasEnglish = title.contains("eng") || title.contains("英文") || title.contains("英语") || title.contains("english")
        return hasChinese && hasEnglish
    }

    private static func isSimplifiedChinese(title: String, lang: String) -> Bool {
        let markers = ["简体", "简中", "chs", "zh-cn", "zh-hans", "zh_cn", "zh_hans", "simplified"]
        if markers.contains(where: { title.contains($0) || lang.contains($0) }) { return true }
        return title.contains(" sc") || title.hasPrefix("sc ") || title == "sc" || title.contains("[sc]") || title.contains("(sc)")
    }

    private static func isTraditionalChinese(title: String, lang: String) -> Bool {
        let markers = ["繁体", "繁體", "繁中", "cht", "zh-tw", "zh-hk", "zh-hant", "zh_tw", "zh_hk", "zh_hant", "traditional"]
        if markers.contains(where: { title.contains($0) || lang.contains($0) }) { return true }
        return title.contains(" tc") || title.hasPrefix("tc ") || title == "tc" || title.contains("[tc]") || title.contains("(tc)")
    }

    private static func isTraditional(title: String, lang: String) -> Bool {
        isTraditionalChinese(title: title, lang: lang) || title.contains("繁")
    }

    private static func isGenericChinese(title: String, lang: String) -> Bool {
        let langs: Set<String> = ["chi", "zho", "zh", "cmn", "chinese"]
        return langs.contains(lang) || title.contains("中文") || title.contains("chinese")
    }

    private static func isEnglish(title: String, lang: String) -> Bool {
        let langs: Set<String> = ["eng", "en", "english"]
        return langs.contains(lang) || title.contains("english") || title.contains("英文") || title.contains("英语")
    }

    static func normalizeLanguage(_ raw: String?) -> String? {
        guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !value.isEmpty, value != "und", value != "unknown" else { return nil }
        switch value {
        case "en", "eng", "english": return "eng"
        case "zh", "chi", "zho", "cmn", "yue", "zh-cn", "zh-tw", "zh-hk", "zh-hans", "zh-hant", "chinese", "cantonese", "mandarin": return "zho"
        case "ja", "jpn", "japanese": return "jpn"
        case "ko", "kor", "korean": return "kor"
        case "fr", "fra", "fre", "french": return "fra"
        case "de", "deu", "ger", "german": return "deu"
        case "es", "spa", "spanish": return "spa"
        case "it", "ita", "italian": return "ita"
        case "ru", "rus", "russian": return "rus"
        default: return value
        }
    }

    private static func normalizedHint(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private static func rememberedAudioScore(
        _ track: AudioCandidate,
        prefLang: String?,
        prefTitle: String?
    ) -> Int {
        var score = 0
        let trackLang = normalizeLanguage(track.language)
        let trackTitle = normalizedHint(track.title)
        if let prefLang, trackLang == prefLang {
            score += 2_000
        }
        if let prefTitle, let trackTitle {
            if trackTitle == prefTitle {
                score += 1_500
            } else if trackTitle.contains(prefTitle) || prefTitle.contains(trackTitle) {
                score += 800
            }
        }
        if score > 0 {
            if !isCommentaryOrAD(track.title) { score += 200 }
            score += audioCodecTier(track.codec, title: track.title) * 20
            score += min(track.channels ?? 0, 16) * 2
        }
        return score
    }

    private static func subtitlePreferenceTier(title: String, lang: String) -> String? {
        if isBilingualZhEn(title: title, lang: lang) { return "bilingual" }
        if isSimplifiedChinese(title: title, lang: lang) { return "chs" }
        if isTraditionalChinese(title: title, lang: lang) { return "cht" }
        if isGenericChinese(title: title, lang: lang) { return "zho" }
        if isEnglish(title: title, lang: lang) { return "eng" }
        return nil
    }

    private static func rememberedSubtitleScore(
        _ track: SubtitleCandidate,
        prefLang: String?,
        prefTitle: String?,
        prefTier: String?,
        prefTrackID: String? = nil,
        prefCodec: String? = nil
    ) -> Int {
        var score = 0
        if let prefTrackID, !prefTrackID.isEmpty, track.id == prefTrackID {
            score += 3_000
        }
        let trackLang = normalizeLanguage(track.language)
        let trackTitle = normalizedHint(track.title) ?? ""
        let trackTier = subtitlePreferenceTier(title: trackTitle, lang: track.language?.lowercased() ?? "")
        if let prefTitle, !trackTitle.isEmpty {
            if trackTitle == prefTitle {
                score += 2_500
            } else if trackTitle.contains(prefTitle) || prefTitle.contains(trackTitle) {
                score += 1_400
            }
        }
        if let prefTier, trackTier == prefTier {
            score += 1_800
        }
        if let prefLang, trackLang == prefLang {
            score += 1_200
        }
        if score > 0 {
            if let prefCodec, !prefCodec.isEmpty {
                let normPrefCodec = prefCodec.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let normTrackCodec = (track.codec ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if normPrefCodec == normTrackCodec {
                    score += 500
                } else if isBitmapCodec(normPrefCodec) == isBitmapCodec(normTrackCodec) {
                    score += 300
                }
            }
            if track.isForced { score -= 500 }
            if track.isSDH { score -= 200 }
            if track.isDefault { score += 40 }
        }
        return score
    }
}

#if os(macOS)
final class AudioOutputMonitor: @unchecked Sendable {
    private static let queueKey = DispatchSpecificKey<UUID>()
    private let queueID = UUID()
    private let queue = DispatchQueue(label: "vesper.audio-output-monitor")
    private var listenerBlock: AudioObjectPropertyListenerBlock?
    private var lastDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var started = false

    init() {
        queue.setSpecific(key: Self.queueKey, value: queueID)
    }

    func start(onDeviceChanged: @escaping @Sendable () -> Void) {
        queue.async { [weak self] in
            guard let self, !self.started else { return }
            self.lastDeviceID = Self.currentDefaultOutputDevice()
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                guard let self else { return }
                let next = Self.currentDefaultOutputDevice()
                guard next != kAudioObjectUnknown, next != self.lastDeviceID else { return }
                self.lastDeviceID = next
                onDeviceChanged()
            }
            let status = AudioObjectAddPropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                self.queue,
                block
            )
            if status == noErr {
                self.listenerBlock = block
                self.started = true
            }
        }
    }

    func stop() {
        let teardown = {
            guard self.started, let block = self.listenerBlock else { return }
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                self.queue,
                block
            )
            self.listenerBlock = nil
            self.started = false
        }
        if DispatchQueue.getSpecific(key: Self.queueKey) == queueID {
            teardown()
        } else {
            queue.sync(execute: teardown)
        }
    }

    deinit {
        stop()
    }

    static func currentOutputName() -> String {
        let device = currentDefaultOutputDevice()
        guard device != kAudioObjectUnknown else { return "系统默认输出" }
        var address = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                                mScope: kAudioObjectPropertyScopeGlobal,
                                                mElement: kAudioObjectPropertyElementMain)
        var name: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name)
        return status == noErr ? name as String : "系统默认输出"
    }

    private static func currentDefaultOutputDevice() -> AudioDeviceID {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        return status == noErr ? deviceID : kAudioObjectUnknown
    }
}
#elseif os(iOS)
final class AudioOutputMonitor: @unchecked Sendable {
    func start(onDeviceChanged: @escaping @Sendable () -> Void) {}
    func stop() {}

    static func currentOutputName() -> String {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        if let name = outputs.first?.portName, !name.isEmpty {
            return name
        }
        return "系统默认输出"
    }
}
#endif

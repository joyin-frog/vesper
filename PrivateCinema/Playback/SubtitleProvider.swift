import Foundation

enum SubtitleProviderKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case assrt
    case openSubtitles
    case builtinPublic

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .assrt: "伪射手（Assrt）"
        case .openSubtitles: "OpenSubtitles"
        case .builtinPublic: "内置公共源"
        }
    }

    var shortBadge: String {
        switch self {
        case .assrt: "伪射手"
        case .openSubtitles: "OS"
        case .builtinPublic: "公共"
        }
    }

    static let defaultPriorityOrder: [SubtitleProviderKind] = [.assrt, .openSubtitles, .builtinPublic]
}

/// Evaluates whether a Jellyfin item already has a subtitle stream matching the user's
/// preferred language so the background auto-subtitle queue skips it with zero API calls.
enum SubtitleLanguageMatcher {
    static func preferredTokens(for setting: String) -> Set<String> {
        let raw = setting.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty || raw.contains("zh") || raw.contains("chi") || raw.contains("zho") || raw.contains("中") {
            return ["zh", "zho", "chi", "zh-cn", "zh-hans", "zh-tw", "zh-hant", "chs", "cht", "cmn", "sc", "tc", "中文", "简体", "繁体", "中字", "双语", "中英"]
        }
        if raw.contains("en") || raw.contains("eng") {
            return ["en", "eng", "english", "英文", "英语"]
        }
        if raw.contains("ja") || raw.contains("jpn") {
            return ["ja", "jpn", "japanese", "日文", "日语"]
        }
        if raw.contains("ko") || raw.contains("kor") {
            return ["ko", "kor", "korean", "韩文", "韩语"]
        }
        return [raw]
    }

    static func openSubtitlesLanguages(for setting: String) -> String {
        let raw = setting.lowercased()
        if raw.isEmpty || raw.contains("zh") || raw.contains("chi") || raw.contains("zho") {
            return "zh-cn,zh-tw"
        }
        if raw.contains("en") { return "en" }
        if raw.contains("ja") || raw.contains("jpn") { return "ja" }
        if raw.contains("ko") || raw.contains("kor") { return "ko" }
        return "zh-cn,zh-tw"
    }

    /// Returns true if any media source already contains a matching subtitle stream.
    /// By default (`requireText == true`), bitmap-only tracks (PGS / VobSub / DVB / XSUB) do NOT satisfy
    /// the requirement so AutoSubtitleQueue automatically fetches a clean text SRT/ASS upgrade.
    static func hasPreferredSubtitle(
        mediaSources: [MediaSource]?,
        preferredLanguage: String,
        requireText: Bool = true
    ) -> Bool {
        let tokens = preferredTokens(for: preferredLanguage)
        for source in mediaSources ?? [] {
            for stream in source.mediaStreams ?? [] where stream.type == "Subtitle" {
                if requireText && TrackSelector.isBitmapCodec(stream.codec) {
                    continue
                }
                if matches(language: stream.language, title: stream.displayTitle ?? stream.title, tokens: tokens) {
                    return true
                }
            }
        }
        return false
    }

    static func hasPreferredCachedSubtitle(_ cached: [SubtitleCache.Cached], preferredLanguage: String) -> Bool {
        guard !cached.isEmpty else { return false }
        let tokens = preferredTokens(for: preferredLanguage)
        return cached.contains { matches(language: $0.language, title: $0.title, tokens: tokens) }
    }

    static func matches(language: String?, title: String?, tokens: Set<String>) -> Bool {
        if let lang = language?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines), !lang.isEmpty {
            if tokens.contains(lang) { return true }
            if tokens.contains(where: { $0.count >= 2 && lang.hasPrefix($0) }) { return true }
        }
        if let title = title?.lowercased(), !title.isEmpty {
            for token in tokens where token.count >= 2 {
                // Avoid accidental substring hits like "sc" inside "disc" or "en" inside "french".
                if token.allSatisfy(\.isASCII) {
                    let words = title.split { !$0.isLetter && !$0.isNumber && $0 != "-" }
                    if words.contains(where: { String($0) == token }) { return true }
                } else if title.contains(token) {
                    return true
                }
            }
        }
        return false
    }
}

/// Deterministic ranking for automatic & manual subtitle selection across OpenSubtitles & Assrt.
enum SubtitleCandidateScorer {
    /// Release fingerprint extracted from a media filename / Jellyfin MediaSource name so downloaded
    /// text subtitles align tightly with the video's exact Blu-ray / WEB-DL cut and timing.
    struct ReleaseHint: Equatable, Sendable {
        enum SourceEdition: Equatable, Sendable {
            case bluray
            case webDL
            case webRip
            case hdtv
        }

        let edition: SourceEdition?
        let releaseGroup: String?
        let cutTokens: Set<String>

        static func detect(from source: MediaSource?, fallbackName: String? = nil) -> ReleaseHint? {
            let raw = [source?.name, fallbackName]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
            guard let raw else { return nil }
            return parse(raw)
        }

        static func parse(_ rawName: String) -> ReleaseHint {
            let lower = rawName.lowercased()
            let edition = detectEdition(in: lower)
            let cutTokens = detectCutTokens(in: lower)
            let group = extractReleaseGroup(from: lower)
            return ReleaseHint(edition: edition, releaseGroup: group, cutTokens: cutTokens)
        }

        var hasAnyStrongSignal: Bool {
            edition != nil || releaseGroup != nil
        }

        /// Strict release fingerprint match gate used before replacing a remote PGS-only Blu-ray track
        /// without extracting its remote timestamps: requires matching release group OR matching source
        /// edition (`BluRay` == `BluRay`, `WEB-DL` == `WEB-DL`, etc.) with no edition mismatch penalty.
        func isStrongMatch(for candidateText: String) -> Bool {
            let lower = candidateText.lowercased()
            if let group = releaseGroup, Self.containsWord(group, in: lower) {
                return true
            }
            if let targetEdition = edition,
               let candidateEdition = Self.detectEdition(in: lower),
               candidateEdition == targetEdition {
                return compatibilityScore(for: lower) >= 20
            }
            return false
        }

        func compatibilityScore(for candidateText: String) -> Int {
            let lower = candidateText.lowercased()
            var score = 0
            if let group = releaseGroup, Self.containsWord(group, in: lower) {
                score += 35
            }
            if let targetEdition = edition, let candidateEdition = Self.detectEdition(in: lower) {
                if candidateEdition == targetEdition {
                    score += 22
                } else if (targetEdition == .bluray && (candidateEdition == .webDL || candidateEdition == .webRip || candidateEdition == .hdtv))
                    || ((targetEdition == .webDL || targetEdition == .webRip) && candidateEdition == .bluray) {
                    score -= 12
                }
            }
            if !cutTokens.isEmpty {
                let candidateCuts = Self.detectCutTokens(in: lower)
                let shared = cutTokens.intersection(candidateCuts)
                score += shared.count * 14
            }
            return score
        }

        private static func detectEdition(in lower: String) -> SourceEdition? {
            if lower.contains("remux") || lower.contains("bluray") || lower.contains("blu-ray")
                || lower.contains("bdrip") || lower.contains("bdremux") || lower.contains("brrip")
                || containsWord("uhd", in: lower) {
                return .bluray
            }
            if lower.contains("web-dl") || lower.contains("webdl") || lower.contains("web.dl") {
                return .webDL
            }
            if lower.contains("webrip") || lower.contains("web-rip") || lower.contains("web.rip") {
                return .webRip
            }
            if containsWord("hdtv", in: lower) {
                return .hdtv
            }
            return nil
        }

        private static func detectCutTokens(in lower: String) -> Set<String> {
            let candidates: [(String, [String])] = [
                ("imax", ["imax"]),
                ("extended", ["extended", "加长"]),
                ("director", ["director", "directors", "导演剪辑"]),
                ("unrated", ["unrated"]),
                ("remastered", ["remastered"]),
                ("criterion", ["criterion", "cc"]),
                ("nf", ["nf", "netflix"]),
                ("amzn", ["amzn", "amazon"]),
                ("atvp", ["atvp", "appletv"]),
                ("dsnp", ["dsnp", "disney"]),
                ("hmax", ["hmax"])
            ]
            var matched: Set<String> = []
            for (canonical, aliases) in candidates {
                if aliases.contains(where: { alias in
                    alias.allSatisfy(\.isASCII) ? containsWord(alias, in: lower) : lower.contains(alias)
                }) {
                    matched.insert(canonical)
                }
            }
            return matched
        }

        private static func extractReleaseGroup(from lower: String) -> String? {
            let stripped = lower.replacingOccurrences(of: #"\.(mkv|mp4|mov|m2ts|ts|avi|srt|ass|ssa|vtt)$"#, with: "", options: .regularExpression)
            guard let dashIndex = stripped.lastIndex(of: "-") else { return nil }
            let suffix = stripped[stripped.index(after: dashIndex)...]
            let token = suffix.split { !$0.isLetter && !$0.isNumber }.first.map(String.init) ?? ""
            let ignored: Set<String> = [
                "dl", "rip", "ray", "hdr", "hdr10", "dv", "dovi", "atmos", "truehd", "dts", "ddp",
                "ac3", "aac", "flac", "hevc", "x265", "x264", "h265", "h264", "av1", "10bit",
                "2160p", "1080p", "720p", "4k", "chs", "cht", "eng", "zh", "cn", "tw", "en"
            ]
            guard token.count >= 2, token.count <= 16, !ignored.contains(token), token.contains(where: \.isLetter) else {
                return nil
            }
            return token
        }

        private static func containsWord(_ word: String, in text: String) -> Bool {
            let parts = text.split { !$0.isLetter && !$0.isNumber }
            return parts.contains { $0 == word }
        }
    }

    static func pickBestOpenSubtitle(
        from results: [OpenSubtitle],
        preferredLanguage: String,
        releaseHint: ReleaseHint? = nil
    ) -> OpenSubtitle? {
        results.max { lhs, rhs in
            scoreOpenSubtitle(lhs, preferredLanguage: preferredLanguage, releaseHint: releaseHint)
                < scoreOpenSubtitle(rhs, preferredLanguage: preferredLanguage, releaseHint: releaseHint)
        }
    }

    static func rankOpenSubtitles(
        _ results: [OpenSubtitle],
        preferredLanguage: String,
        releaseHint: ReleaseHint? = nil
    ) -> [OpenSubtitle] {
        guard releaseHint != nil else { return results }
        return results.enumerated()
            .sorted { lhs, rhs in
                let ls = scoreOpenSubtitle(lhs.element, preferredLanguage: preferredLanguage, releaseHint: releaseHint)
                let rs = scoreOpenSubtitle(rhs.element, preferredLanguage: preferredLanguage, releaseHint: releaseHint)
                if ls != rs { return ls > rs }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    static func scoreOpenSubtitle(
        _ sub: OpenSubtitle,
        preferredLanguage: String,
        releaseHint: ReleaseHint? = nil
    ) -> Int {
        var score = 0
        let lang = sub.language.lowercased()
        let wantsChinese = preferredLanguage.lowercased().contains("zh") || preferredLanguage.lowercased().contains("chi") || preferredLanguage.isEmpty
        if wantsChinese {
            if lang == "zh-cn" || lang == "zh-hans" { score += 50 }
            else if lang == "zh" || lang == "zho" || lang == "chi" { score += 42 }
            else if lang == "zh-tw" || lang == "zh-hant" { score += 30 }
        }
        let lowerTitle = "\(sub.title) \(sub.filename)".lowercased()
        if lowerTitle.contains("双语") || lowerTitle.contains("中英") || lowerTitle.contains("chs&eng") || lowerTitle.contains("chs+eng") {
            score += 22
        } else if lowerTitle.contains("chs") || lowerTitle.contains("简体") {
            score += 18
        }
        if lowerTitle.hasSuffix(".ass") || lowerTitle.hasSuffix(".ssa") { score += 8 }
        else if lowerTitle.hasSuffix(".srt") { score += 6 }
        if lowerTitle.contains("hi") || lowerTitle.contains("sdh") || lowerTitle.contains("forced") {
            score -= 10
        }
        if let releaseHint {
            score += releaseHint.compatibilityScore(for: lowerTitle)
        }
        return score
    }

    static func pickBestAssrt(
        from results: [AssrtSubtitle],
        preferredLanguage: String,
        releaseHint: ReleaseHint? = nil
    ) -> AssrtSubtitle? {
        results.max { lhs, rhs in
            scoreAssrt(lhs, preferredLanguage: preferredLanguage, releaseHint: releaseHint)
                < scoreAssrt(rhs, preferredLanguage: preferredLanguage, releaseHint: releaseHint)
        }
    }

    static func rankAssrt(
        _ results: [AssrtSubtitle],
        preferredLanguage: String,
        releaseHint: ReleaseHint? = nil
    ) -> [AssrtSubtitle] {
        results.enumerated()
            .sorted { lhs, rhs in
                let ls = scoreAssrt(lhs.element, preferredLanguage: preferredLanguage, releaseHint: releaseHint)
                let rs = scoreAssrt(rhs.element, preferredLanguage: preferredLanguage, releaseHint: releaseHint)
                if ls != rs { return ls > rs }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    /// Picks the cleanest non-SDH, non-forced English text subtitle from OpenSubtitles for automatic
    /// bilingual pairing, prioritizing exact release edition & group compatibility.
    static func pickBestEnglishOpenSubtitle(
        from results: [OpenSubtitle],
        releaseHint: ReleaseHint? = nil
    ) -> OpenSubtitle? {
        let englishCandidates = results.filter { sub in
            let lang = sub.language.lowercased()
            return lang == "en" || lang == "eng" || lang.hasPrefix("en-") || lang.hasPrefix("en_")
        }
        guard !englishCandidates.isEmpty else { return nil }
        return englishCandidates.max { lhs, rhs in
            scoreEnglishCompanion(lhs, releaseHint: releaseHint) < scoreEnglishCompanion(rhs, releaseHint: releaseHint)
        }
    }

    private static func scoreEnglishCompanion(_ sub: OpenSubtitle, releaseHint: ReleaseHint?) -> Int {
        let lower = "\(sub.title) \(sub.filename)".lowercased()
        var score = 0
        if lower.hasSuffix(".srt") { score += 12 }
        else if lower.hasSuffix(".vtt") { score += 8 }
        else if lower.hasSuffix(".ass") || lower.hasSuffix(".ssa") { score += 6 }
        if lower.contains("sdh") || lower.contains("hearing") || lower.contains(".hi.") || lower.contains("cc") {
            score -= 18
        }
        if lower.contains("forced") || lower.contains("commentary") {
            score -= 40
        }
        if let releaseHint {
            score += releaseHint.compatibilityScore(for: lower)
        }
        return score
    }

    static func scoreAssrt(
        _ sub: AssrtSubtitle,
        preferredLanguage: String,
        releaseHint: ReleaseHint? = nil
    ) -> Int {
        var score = AssrtClient.fileScore(sub.displayTitle, preferredLanguage: preferredLanguage)
        let joinedLangs = sub.languages.joined(separator: " ").lowercased()
        if joinedLangs.contains("简") || joinedLangs.contains("chs") { score += 35 }
        if joinedLangs.contains("双语") || joinedLangs.contains("英") { score += 20 }
        if joinedLangs.contains("繁") || joinedLangs.contains("cht") { score += 12 }
        score += min(max(sub.voteScore, 0), 30)
        if let releaseHint {
            score += releaseHint.compatibilityScore(for: sub.displayTitle)
        }
        return score
    }

    static func buildSearchQuery(for item: JellyfinItem, series: JellyfinItem? = nil) -> String {
        if item.type == "Episode" {
            let showName = series?.originalTitle ?? series?.name ?? item.seriesName ?? item.name
            let cleanShow = TMDBQueryNormalizer.normalize(title: showName, year: series?.productionYear).query
            if let s = item.parentIndexNumber, let e = item.indexNumber {
                return "\(cleanShow) \(String(format: "S%02dE%02d", s, e))"
            }
            return cleanShow
        }
        let base = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = TMDBQueryNormalizer.normalize(title: base, year: item.productionYear)
        if let year = cleaned.year {
            return "\(cleaned.query) \(year)"
        }
        return cleaned.query
    }
}

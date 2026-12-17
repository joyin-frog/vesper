import Foundation

enum SubtitleProviderKind: String, Codable, CaseIterable, Sendable {
    case openSubtitles
    case assrt

    var displayName: String {
        switch self {
        case .openSubtitles: "OpenSubtitles"
        case .assrt: "伪射手（Assrt）"
        }
    }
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

    static func hasPreferredSubtitle(mediaSources: [MediaSource]?, preferredLanguage: String) -> Bool {
        let tokens = preferredTokens(for: preferredLanguage)
        for source in mediaSources ?? [] {
            for stream in source.mediaStreams ?? [] where stream.type == "Subtitle" {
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

/// Deterministic ranking for automatic subtitle selection across OpenSubtitles & Assrt.
enum SubtitleCandidateScorer {
    static func pickBestOpenSubtitle(from results: [OpenSubtitle], preferredLanguage: String) -> OpenSubtitle? {
        results.max { lhs, rhs in
            scoreOpenSubtitle(lhs, preferredLanguage: preferredLanguage) < scoreOpenSubtitle(rhs, preferredLanguage: preferredLanguage)
        }
    }

    static func scoreOpenSubtitle(_ sub: OpenSubtitle, preferredLanguage: String) -> Int {
        var score = 0
        let lang = sub.language.lowercased()
        let wantsChinese = preferredLanguage.lowercased().contains("zh") || preferredLanguage.lowercased().contains("chi") || preferredLanguage.isEmpty
        if wantsChinese {
            if lang == "zh-cn" || lang == "zh-hans" { score += 50 }
            else if lang == "zh" || lang == "zho" || lang == "chi" { score += 42 }
            else if lang == "zh-tw" || lang == "zh-hant" { score += 30 }
        }
        let lowerTitle = "\(sub.title) \(sub.filename)".lowercased()
        if lowerTitle.contains("双语") || lowerTitle.contains("chs") || lowerTitle.contains("简体") {
            score += 18
        }
        if lowerTitle.hasSuffix(".ass") || lowerTitle.hasSuffix(".ssa") { score += 8 }
        else if lowerTitle.hasSuffix(".srt") { score += 6 }
        if lowerTitle.contains("hi") || lowerTitle.contains("sdh") || lowerTitle.contains("forced") {
            score -= 10
        }
        return score
    }

    static func pickBestAssrt(from results: [AssrtSubtitle], preferredLanguage: String) -> AssrtSubtitle? {
        results.max { lhs, rhs in
            scoreAssrt(lhs, preferredLanguage: preferredLanguage) < scoreAssrt(rhs, preferredLanguage: preferredLanguage)
        }
    }

    static func scoreAssrt(_ sub: AssrtSubtitle, preferredLanguage: String) -> Int {
        var score = AssrtClient.fileScore(sub.displayTitle, preferredLanguage: preferredLanguage)
        let joinedLangs = sub.languages.joined(separator: " ").lowercased()
        if joinedLangs.contains("简") || joinedLangs.contains("chs") { score += 35 }
        if joinedLangs.contains("双语") || joinedLangs.contains("英") { score += 15 }
        if joinedLangs.contains("繁") || joinedLangs.contains("cht") { score += 12 }
        score += min(max(sub.voteScore, 0), 30)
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

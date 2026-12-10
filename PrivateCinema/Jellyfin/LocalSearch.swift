import Foundation

/// Lightweight, zero-dependency local matcher supporting:
/// - Case-insensitive substring matching (Chinese / English / original title / genres / people)
/// - Traditional <-> Simplified Chinese normalization
/// - Full Pinyin (`shaqiu2` -> `沙丘 2`) and Pinyin initials (`sq` -> `沙丘`, `rsqgs` -> `人生切割术`)
enum LocalSearch {
    struct IndexedItem {
        let item: JellyfinItem
        let simplifiedText: String
        let pinyinFull: String
        let pinyinInitials: String
    }

    static func filter(_ items: [JellyfinItem], query: String, limit: Int = 15) -> [JellyfinItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Array(items.prefix(limit)) }

        let simplifiedQuery = normalizeSimplified(trimmed)
        let compactQuery = compactAlphanumeric(simplifiedQuery)
        let isLatinQuery = !compactQuery.isEmpty && compactQuery.unicodeScalars.allSatisfy { $0.isASCII }

        var scored: [(score: Int, index: Int, item: JellyfinItem)] = []
        for (idx, item) in items.enumerated() {
            let score = matchScore(
                item: item,
                simplifiedQuery: simplifiedQuery,
                compactQuery: compactQuery,
                isLatinQuery: isLatinQuery
            )
            if score > 0 {
                scored.append((score, idx, item))
            }
        }
        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.index < rhs.index
        }
        return Array(scored.prefix(limit).map(\.item))
    }

    static func matchScore(
        item: JellyfinItem,
        simplifiedQuery: String,
        compactQuery: String,
        isLatinQuery: Bool
    ) -> Int {
        let title = normalizeSimplified(item.title)
        let name = normalizeSimplified(item.name)
        let original = item.originalTitle.map(normalizeSimplified) ?? ""

        if title == simplifiedQuery || name == simplifiedQuery || original == simplifiedQuery {
            return 1000
        }
        if title.hasPrefix(simplifiedQuery) || name.hasPrefix(simplifiedQuery) || original.hasPrefix(simplifiedQuery) {
            return 850
        }
        if title.contains(simplifiedQuery) || name.contains(simplifiedQuery) || original.contains(simplifiedQuery) {
            return 700
        }

        if isLatinQuery {
            let (titleFull, titleInitials) = pinyinKeys(for: title)
            if !titleFull.isEmpty {
                if titleFull.hasPrefix(compactQuery) { return 620 }
                if titleInitials.hasPrefix(compactQuery) { return 600 }
                if titleFull.contains(compactQuery) { return 520 }
                if titleInitials.contains(compactQuery) { return 500 }
            }
            if name != title {
                let (nameFull, nameInitials) = pinyinKeys(for: name)
                if nameFull.contains(compactQuery) || nameInitials.contains(compactQuery) {
                    return 480
                }
            }
        }

        if let genres = item.genres {
            for genre in genres {
                let norm = normalizeSimplified(genre)
                if norm.contains(simplifiedQuery) { return 360 }
                if isLatinQuery {
                    let (gFull, gInit) = pinyinKeys(for: norm)
                    if gFull.contains(compactQuery) || gInit.contains(compactQuery) { return 320 }
                }
            }
        }

        if let people = item.people {
            for person in people {
                let norm = normalizeSimplified(person.name)
                if norm.contains(simplifiedQuery) { return 300 }
                if isLatinQuery {
                    let (pFull, pInit) = pinyinKeys(for: norm)
                    if pFull.contains(compactQuery) || pInit.contains(compactQuery) { return 260 }
                }
            }
        }

        return 0
    }

    static func normalizeSimplified(_ text: String) -> String {
        let converted = text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? text
        return converted
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .lowercased()
    }

    /// Returns `(fullCompactPinyin, initials)` for a string, e.g. `"沙丘 2"` -> `("shaqiu2", "sq2")`.
    static func pinyinKeys(for text: String) -> (full: String, initials: String) {
        let mutable = NSMutableString(string: text) as CFMutableString
        CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
        CFStringTransform(mutable, nil, kCFStringTransformStripCombiningMarks, false)
        let latin = (mutable as String).lowercased()

        let tokens = latin.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return ("", "") }

        let full = tokens.joined()
        var initials = ""
        initials.reserveCapacity(tokens.count)
        for token in tokens {
            if token.allSatisfy(\.isNumber) {
                initials.append(token)
            } else if let first = token.first {
                initials.append(first)
            }
        }
        return (full, initials)
    }

    private static func compactAlphanumeric(_ text: String) -> String {
        text.components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    }
}

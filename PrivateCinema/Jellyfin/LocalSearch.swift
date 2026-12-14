import Foundation

/// Lightweight, zero-dependency local matcher supporting:
/// - Case-insensitive substring matching (Chinese / English / original title / genres / people / year)
/// - Traditional <-> Simplified Chinese normalization
/// - Full Pinyin (`shaqiu2` -> `沙丘 2`) and Pinyin initials (`sq` -> `沙丘`, `rsqgs` -> `人生切割术`)
/// - Precomputed index records for 0-latency full-library search
enum LocalSearch {
    struct PinyinPair: Codable, Hashable, Sendable {
        let full: String
        let initials: String
    }

    struct PrecomputedRecord: Codable, Hashable, Sendable {
        var item: JellyfinItem
        let simplifiedTitle: String
        let simplifiedName: String
        let simplifiedOriginal: String
        let titlePinyin: PinyinPair
        let namePinyin: PinyinPair
        let simplifiedGenres: [String]
        let genrePinyins: [PinyinPair]
        let yearText: String

        init(item: JellyfinItem) {
            self.item = item
            let sTitle = LocalSearch.normalizeSimplified(item.title)
            let sName = LocalSearch.normalizeSimplified(item.name)
            let sOrig = item.originalTitle.map(LocalSearch.normalizeSimplified) ?? ""
            self.simplifiedTitle = sTitle
            self.simplifiedName = sName
            self.simplifiedOriginal = sOrig
            let tPin = LocalSearch.pinyinKeys(for: sTitle)
            self.titlePinyin = PinyinPair(full: tPin.full, initials: tPin.initials)
            if sName != sTitle {
                let nPin = LocalSearch.pinyinKeys(for: sName)
                self.namePinyin = PinyinPair(full: nPin.full, initials: nPin.initials)
            } else {
                self.namePinyin = PinyinPair(full: "", initials: "")
            }
            let genres = (item.genres ?? []).map(LocalSearch.normalizeSimplified)
            self.simplifiedGenres = genres
            self.genrePinyins = genres.map { genre in
                let pair = LocalSearch.pinyinKeys(for: genre)
                return PinyinPair(full: pair.full, initials: pair.initials)
            }
            self.yearText = item.productionYear.map(String.init) ?? ""
        }
    }

    static func index(_ items: [JellyfinItem]) -> [PrecomputedRecord] {
        var seen: Set<String> = []
        var records: [PrecomputedRecord] = []
        records.reserveCapacity(items.count)
        for item in items where seen.insert(item.id).inserted {
            records.append(PrecomputedRecord(item: item))
        }
        return records
    }

    static func filter(indexed records: [PrecomputedRecord], query: String, limit: Int = 15) -> [JellyfinItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Array(records.prefix(limit).map(\.item)) }

        let simplifiedQuery = normalizeSimplified(trimmed)
        let compactQuery = compactAlphanumeric(simplifiedQuery)
        let isLatinQuery = !compactQuery.isEmpty && compactQuery.unicodeScalars.allSatisfy { $0.isASCII }

        var scored: [(score: Int, index: Int, item: JellyfinItem)] = []
        for (idx, record) in records.enumerated() {
            let score = matchScore(
                record: record,
                simplifiedQuery: simplifiedQuery,
                compactQuery: compactQuery,
                isLatinQuery: isLatinQuery
            )
            if score > 0 {
                scored.append((score, idx, record.item))
            }
        }
        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.index < rhs.index
        }
        return Array(scored.prefix(limit).map(\.item))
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

    /// Merges instant local results with silent remote supplements while preserving
    /// top local hits and deduplicating by item ID.
    static func merge(local: [JellyfinItem], remote: [JellyfinItem], limit: Int = 15) -> [JellyfinItem] {
        var seen: Set<String> = []
        var output: [JellyfinItem] = []
        output.reserveCapacity(min(limit, local.count + remote.count))

        // Prefer fresher remote payload when the same item exists in both sets,
        // while keeping local ranking stability at the top.
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for item in local {
            guard seen.insert(item.id).inserted else { continue }
            output.append(remoteByID[item.id] ?? item)
            if output.count >= limit { return output }
        }
        for item in remote {
            guard seen.insert(item.id).inserted else { continue }
            output.append(item)
            if output.count >= limit { return output }
        }
        return output
    }

    static func matchScore(
        record: PrecomputedRecord,
        simplifiedQuery: String,
        compactQuery: String,
        isLatinQuery: Bool
    ) -> Int {
        if record.simplifiedTitle == simplifiedQuery ||
            record.simplifiedName == simplifiedQuery ||
            (!record.simplifiedOriginal.isEmpty && record.simplifiedOriginal == simplifiedQuery) {
            return 1000
        }
        if record.simplifiedTitle.hasPrefix(simplifiedQuery) ||
            record.simplifiedName.hasPrefix(simplifiedQuery) ||
            record.simplifiedOriginal.hasPrefix(simplifiedQuery) {
            return 850
        }
        if record.simplifiedTitle.contains(simplifiedQuery) ||
            record.simplifiedName.contains(simplifiedQuery) ||
            record.simplifiedOriginal.contains(simplifiedQuery) {
            return 700
        }

        if isLatinQuery {
            if !record.titlePinyin.full.isEmpty {
                if record.titlePinyin.full.hasPrefix(compactQuery) { return 620 }
                if record.titlePinyin.initials.hasPrefix(compactQuery) { return 600 }
                if record.titlePinyin.full.contains(compactQuery) { return 520 }
                if record.titlePinyin.initials.contains(compactQuery) { return 500 }
            }
            if !record.namePinyin.full.isEmpty {
                if record.namePinyin.full.contains(compactQuery) || record.namePinyin.initials.contains(compactQuery) {
                    return 480
                }
            }
        }

        if !record.yearText.isEmpty && record.yearText == compactQuery {
            return 380
        }

        for (idx, norm) in record.simplifiedGenres.enumerated() {
            if norm.contains(simplifiedQuery) { return 360 }
            if isLatinQuery && idx < record.genrePinyins.count {
                let gPin = record.genrePinyins[idx]
                if gPin.full.contains(compactQuery) || gPin.initials.contains(compactQuery) { return 320 }
            }
        }

        if let people = record.item.people {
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

    static func matchScore(
        item: JellyfinItem,
        simplifiedQuery: String,
        compactQuery: String,
        isLatinQuery: Bool
    ) -> Int {
        let title = normalizeSimplified(item.title)
        let name = normalizeSimplified(item.name)
        let original = item.originalTitle.map(normalizeSimplified) ?? ""

        if title == simplifiedQuery || name == simplifiedQuery || (!original.isEmpty && original == simplifiedQuery) {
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

        if let year = item.productionYear, String(year) == compactQuery {
            return 380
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

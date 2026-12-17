import CryptoKit
import Foundation

/// A single personal rating and/or viewing note for a Movie, Series, or Season.
/// Stores ratings on an integer 1...10 scale (0.5...5.0 half-stars) alongside
/// canonical external IDs (`imdbId`, `tmdbId`) for future Trakt sync compatibility.
struct PersonalRatingRecord: Codable, Equatable, Identifiable, Sendable {
    let id: String
    var itemType: String
    var title: String
    var parentTitle: String?
    var seasonNumber: Int?
    var productionYear: Int?
    var imdbId: String?
    var tmdbId: String?
    /// Integer 1...10 scale representing 0.5...5.0 stars, or nil if note-only.
    var rating10: Int?
    var note: String
    var ratedAt: Date
    var updatedAt: Date

    var stars: Double? {
        guard let rating10, (1...10).contains(rating10) else { return nil }
        return Double(rating10) / 2.0
    }

    var formattedStars: String? {
        guard let stars else { return nil }
        return String(format: "%.1f", stars)
    }

    var trimmedNote: String {
        note.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasNote: Bool {
        !trimmedNote.isEmpty
    }

    var hasContent: Bool {
        stars != nil || hasNote
    }

    var displayTitle: String {
        if let parentTitle, !parentTitle.isEmpty {
            return "\(parentTitle) · \(title)"
        }
        return title
    }

    static func normalizedRating10(_ raw: Int?) -> Int? {
        guard let raw, raw > 0 else { return nil }
        return min(max(raw, 1), 10)
    }
}

struct PersonalRatingBackup: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    let schemaVersion: Int
    let exportedAt: Date
    let items: [PersonalRatingRecord]
}

/// Durable, account-isolated local persistence for personal ratings and viewing notes.
/// Stored in Application Support (never in Caches) and intentionally preserved across
/// sign-out and cache clears.
@MainActor
final class PersonalRatingStore: ObservableObject {
    static let shared = PersonalRatingStore()

    @Published private(set) var records: [String: PersonalRatingRecord] = [:]

    private let directory: URL
    private var activeServerID: String?
    private var activeUserID: String?

    init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directory = base.appendingPathComponent("Vesper/PersonalRatings", isDirectory: true)
        }
    }

    var activeRecordCount: Int {
        records.values.filter(\.hasContent).count
    }

    func hydrate(serverID: String, userID: String) {
        activeServerID = serverID
        activeUserID = userID
        records = loadFromDisk(serverID: serverID, userID: userID)
    }

    /// Clears only in-memory state when signing out or switching to preview mode.
    /// On-disk files are intentionally preserved so re-signing restores all personal records.
    func resetActiveSession() {
        activeServerID = nil
        activeUserID = nil
        records = [:]
    }

    func record(for itemID: String) -> PersonalRatingRecord? {
        records[itemID]
    }

    func rating10(for itemID: String) -> Int? {
        records[itemID]?.rating10
    }

    func setRating(
        _ rawRating10: Int?,
        for item: JellyfinItem,
        parentSeries: JellyfinItem? = nil,
        now: Date = Date()
    ) {
        let normalized = PersonalRatingRecord.normalizedRating10(rawRating10)
        var current = records[item.id] ?? makeEmptyRecord(for: item, parentSeries: parentSeries, now: now)
        current.rating10 = normalized
        current.updatedAt = now
        refreshMetadata(&current, from: item, parentSeries: parentSeries)
        commit(current)
    }

    func setNote(
        _ rawNote: String,
        for item: JellyfinItem,
        parentSeries: JellyfinItem? = nil,
        now: Date = Date()
    ) {
        let trimmed = rawNote.trimmingCharacters(in: .whitespacesAndNewlines)
        var current = records[item.id] ?? makeEmptyRecord(for: item, parentSeries: parentSeries, now: now)
        current.note = trimmed
        current.updatedAt = now
        refreshMetadata(&current, from: item, parentSeries: parentSeries)
        commit(current)
    }

    func clearRecord(for itemID: String) {
        guard records.removeValue(forKey: itemID) != nil else { return }
        persistCurrent()
    }

    // MARK: - Backup & Export

    func exportJSON(now: Date = Date()) throws -> Data {
        let sortedItems = records.values
            .filter(\.hasContent)
            .sorted { lhs, rhs in
                if lhs.ratedAt != rhs.ratedAt { return lhs.ratedAt > rhs.ratedAt }
                return lhs.id < rhs.id
            }
        let backup = PersonalRatingBackup(
            schemaVersion: PersonalRatingBackup.currentSchemaVersion,
            exportedAt: now,
            items: sortedItems
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(backup)
    }

    func exportMarkdown() -> String {
        let sortedItems = records.values
            .filter(\.hasContent)
            .sorted { lhs, rhs in
                if lhs.ratedAt != rhs.ratedAt { return lhs.ratedAt > rhs.ratedAt }
                return lhs.id < rhs.id
            }
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "yyyy-MM-dd"

        var lines: [String] = ["# Vesper 观影手记", ""]
        if sortedItems.isEmpty {
            lines.append("暂无个人评分与观影感想记录。")
            return lines.joined(separator: "\n")
        }

        for item in sortedItems {
            let yearSuffix = item.productionYear.map { " (\($0))" } ?? ""
            lines.append("## \(item.displayTitle)\(yearSuffix)")
            let starLine = item.formattedStars.map { "★ \($0) / 5.0" } ?? "未打星"
            lines.append("- **评分**：\(starLine)")
            lines.append("- **记录日期**：\(dateFormatter.string(from: item.ratedAt))")
            if let imdb = item.imdbId, !imdb.isEmpty {
                lines.append("- **IMDb**：\(imdb)")
            }
            if item.hasNote {
                lines.append("")
                for noteLine in item.trimmedNote.components(separatedBy: .newlines) {
                    lines.append("> \(noteLine)")
                }
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    @discardableResult
    func importJSON(_ data: Data) throws -> Int {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup = try decoder.decode(PersonalRatingBackup.self, from: data)
        guard backup.schemaVersion == PersonalRatingBackup.currentSchemaVersion else {
            throw ImportError.unsupportedVersion(backup.schemaVersion)
        }

        var mergedCount = 0
        for raw in backup.items {
            var sanitized = raw
            sanitized.rating10 = PersonalRatingRecord.normalizedRating10(raw.rating10)
            sanitized.note = raw.trimmedNote
            guard sanitized.hasContent else { continue }

            if let existing = records[sanitized.id] {
                if sanitized.updatedAt >= existing.updatedAt {
                    records[sanitized.id] = sanitized
                    mergedCount += 1
                }
            } else {
                records[sanitized.id] = sanitized
                mergedCount += 1
            }
        }
        if mergedCount > 0 {
            persistCurrent()
        }
        return mergedCount
    }

    enum ImportError: LocalizedError {
        case unsupportedVersion(Int)

        var errorDescription: String? {
            switch self {
            case .unsupportedVersion(let version):
                return "不支持的备份文件版本（v\(version)）。"
            }
        }
    }

    // MARK: - Helpers

    private func makeEmptyRecord(
        for item: JellyfinItem,
        parentSeries: JellyfinItem?,
        now: Date
    ) -> PersonalRatingRecord {
        let resolvedType = item.type ?? (parentSeries != nil ? "Season" : "Movie")
        let imdb = providerValue("imdb", in: item) ?? parentSeries.flatMap { providerValue("imdb", in: $0) }
        let tmdb = providerValue("tmdb", in: item) ?? parentSeries.flatMap { providerValue("tmdb", in: $0) }
        return PersonalRatingRecord(
            id: item.id,
            itemType: resolvedType,
            title: item.title,
            parentTitle: parentSeries?.title ?? item.seriesName,
            seasonNumber: resolvedType == "Season" ? item.indexNumber : nil,
            productionYear: item.productionYear ?? parentSeries?.productionYear,
            imdbId: imdb,
            tmdbId: tmdb,
            rating10: nil,
            note: "",
            ratedAt: now,
            updatedAt: now
        )
    }

    private func refreshMetadata(
        _ record: inout PersonalRatingRecord,
        from item: JellyfinItem,
        parentSeries: JellyfinItem?
    ) {
        record.title = item.title
        if let parentTitle = parentSeries?.title ?? item.seriesName {
            record.parentTitle = parentTitle
        }
        if let year = item.productionYear ?? parentSeries?.productionYear {
            record.productionYear = year
        }
        if let imdb = providerValue("imdb", in: item) ?? parentSeries.flatMap({ providerValue("imdb", in: $0) }) {
            record.imdbId = imdb
        }
        if let tmdb = providerValue("tmdb", in: item) ?? parentSeries.flatMap({ providerValue("tmdb", in: $0) }) {
            record.tmdbId = tmdb
        }
    }

    private func providerValue(_ name: String, in item: JellyfinItem) -> String? {
        guard let raw = item.providerIds?.first(where: { $0.key.lowercased() == name })?.value else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func commit(_ record: PersonalRatingRecord) {
        if record.hasContent {
            records[record.id] = record
        } else {
            records.removeValue(forKey: record.id)
        }
        persistCurrent()
    }

    private func persistCurrent() {
        guard let serverID = activeServerID, let userID = activeUserID else { return }
        // Skip disk writes for demo items in preview mode.
        let persistable = records.filter { !$0.key.hasPrefix("demo-") }
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) {
            try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(persistable) else { return }
        try? data.write(to: fileURL(serverID: serverID, userID: userID), options: .atomic)
    }

    private func loadFromDisk(serverID: String, userID: String) -> [String: PersonalRatingRecord] {
        let file = fileURL(serverID: serverID, userID: userID)
        guard let data = try? Data(contentsOf: file) else { return [:] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([String: PersonalRatingRecord].self, from: data)) ?? [:]
    }

    private func fileURL(serverID: String, userID: String) -> URL {
        let key = "\(serverID.utf8.count):\(serverID)\(userID)"
        let digest = SHA256.hash(data: Data(key.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined() + ".json"
        return directory.appendingPathComponent(name)
    }
}

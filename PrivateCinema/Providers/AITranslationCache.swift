import CryptoKit
import Foundation

/// Content-hashed incremental disk cache for AI-translated subtitles (`Caches/Vesper/AITranslations/<digest>.json`).
///
/// Supports partial chunk persistence so resuming an interrupted translation reuses previously translated
/// cues with zero redundant token spend, and enforces an LRU size cap via `PlatformCapabilities`.
actor AITranslationCache {
    static let shared = AITranslationCache()

    struct Entry: Codable, Equatable, Sendable {
        let cacheKey: String
        let targetLanguage: String
        let modelIdentifier: String
        let totalDialogueCount: Int
        var translatedByIndex: [Int: String]
        var updatedAt: Date

        var isComplete: Bool {
            totalDialogueCount > 0 && translatedByIndex.count >= totalDialogueCount
        }
    }

    private let directory: URL
    private let maxBytes: Int64

    init(directory: URL? = nil, maxBytes: Int64 = PlatformCapabilities.macOS.translationCacheBudgetBytes) {
        self.directory = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Vesper/AITranslations", isDirectory: true)
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("Vesper/AITranslations", isDirectory: true)
        self.maxBytes = max(maxBytes, 4 * 1024 * 1024)
    }

    nonisolated static func cacheKey(
        sourceSubtitleText: String,
        targetLanguage: String,
        modelIdentifier: String
    ) -> String {
        let composite = "\(targetLanguage)\n\(modelIdentifier)\n\(sourceSubtitleText)"
        let digest = SHA256.hash(data: Data(composite.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func load(key: String) -> Entry? {
        let url = fileURL(for: key)
        guard let data = try? Data(contentsOf: url),
              let entry = try? JSONDecoder().decode(Entry.self, from: data) else {
            return nil
        }
        // Touch mtime for LRU freshness.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return entry
    }

    @discardableResult
    func mergeAndSave(
        key: String,
        targetLanguage: String,
        modelIdentifier: String,
        totalDialogueCount: Int,
        newTranslations: [Int: String]
    ) -> Entry {
        var existing = load(key: key) ?? Entry(
            cacheKey: key,
            targetLanguage: targetLanguage,
            modelIdentifier: modelIdentifier,
            totalDialogueCount: totalDialogueCount,
            translatedByIndex: [:],
            updatedAt: Date()
        )
        for (idx, text) in newTranslations {
            existing.translatedByIndex[idx] = text
        }
        existing.updatedAt = Date()

        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) {
            try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        if let encoded = try? JSONEncoder().encode(existing) {
            try? encoded.write(to: fileURL(for: key), options: .atomic)
        }
        evictIfNeeded()
        return existing
    }

    func totalBytes() -> Int {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]) else {
            return 0
        }
        return urls.reduce(0) { sum, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return sum + size
        }
    }

    func clearAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func evictIfNeeded() {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        var records: [(url: URL, size: Int64, mtime: Date)] = urls.compactMap { url in
            guard let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else {
                return nil
            }
            return (url, Int64(vals.fileSize ?? 0), vals.contentModificationDate ?? .distantPast)
        }
        var total = records.reduce(Int64(0)) { $0 + $1.size }
        guard total > maxBytes else { return }

        records.sort { $0.mtime < $1.mtime }
        for item in records {
            if total <= maxBytes { break }
            try? fm.removeItem(at: item.url)
            total -= item.size
        }
    }

    private func fileURL(for key: String) -> URL {
        let safe = key.filter { $0.isHexDigit || $0 == "-" || $0 == "_" }
        return directory.appendingPathComponent("\(safe.isEmpty ? "entry" : safe).json")
    }
}

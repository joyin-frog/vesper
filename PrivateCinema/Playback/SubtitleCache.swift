import CryptoKit
import Foundation

struct SubtitleCacheScope: Codable, Hashable, Sendable {
    let serverID: String?
    let userID: String?
    let mediaID: String

    static func remote(server: String, user: String, item: String) -> Self {
        Self(serverID: server, userID: user, mediaID: item)
    }
    static func local(hash: String) -> Self { Self(serverID: nil, userID: nil, mediaID: hash) }

    var key: String {
        let data = (try? JSONEncoder().encode([serverID ?? "", userID ?? "", mediaID])) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

actor SubtitleCache {
    static let shared = SubtitleCache()
    let root: URL

    struct Selection: Codable, Equatable, Sendable {
        let file: String
        let title: String
        let language: String?
        let remoteID: Int?
    }

    private struct Manifest: Codable, Sendable {
        var entries: [Selection]
        var activeFile: String?
    }

    struct Cached: Equatable, Identifiable, Sendable {
        let url: URL
        let file: String
        let title: String
        let language: String?
        let remoteID: Int?
        var id: String { file }
    }

    init(directory: URL? = nil) {
        root = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Vesper/Subtitles", isDirectory: true)
    }

    func save(
        _ data: Data,
        extension ext: String,
        title: String,
        language: String?,
        remoteID: Int? = nil,
        scope: SubtitleCacheScope,
        setAsActive: Bool = true
    ) throws -> Cached {
        try Task.checkCancellation()
        guard data.count <= SubtitleTranscoder.maximumBytes, !data.isEmpty else { throw CocoaError(.fileReadTooLarge) }
        let safeExtension = SubtitleTranscoder.textExtensions.contains(ext.lowercased()) ? ext.lowercased() : "srt"
        let directory = root.appendingPathComponent(scope.key, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var manifest = loadManifest(in: directory)
        // Replace existing cached file only if it represents the exact same remoteID.
        if let remoteID, let existingIndex = manifest.entries.firstIndex(where: { $0.remoteID == remoteID }) {
            let old = manifest.entries.remove(at: existingIndex)
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(old.file))
        }

        let filename = UUID().uuidString + "." + safeExtension
        let fileURL = directory.appendingPathComponent(filename)
        try Data(SubtitleTranscoder.decode(data).text.utf8).write(to: fileURL, options: .atomic)

        let entry = Selection(file: filename, title: title, language: language, remoteID: remoteID)
        manifest.entries.append(entry)
        if setAsActive {
            manifest.activeFile = filename
        }
        try saveManifest(manifest, in: directory)
        return Cached(url: fileURL, file: filename, title: title, language: language, remoteID: remoteID)
    }

    func all(scope: SubtitleCacheScope) -> [Cached] {
        let directory = root.appendingPathComponent(scope.key)
        let manifest = loadManifest(in: directory)
        return manifest.entries.compactMap { cached(from: $0, in: directory) }
    }

    func selected(scope: SubtitleCacheScope) -> Cached? {
        let directory = root.appendingPathComponent(scope.key)
        let manifest = loadManifest(in: directory)
        if let active = manifest.activeFile,
           let match = manifest.entries.first(where: { $0.file == active }),
           let resolved = cached(from: match, in: directory) {
            return resolved
        }
        return manifest.entries.last.flatMap { cached(from: $0, in: directory) }
    }

    func setActive(scope: SubtitleCacheScope, file: String) {
        let directory = root.appendingPathComponent(scope.key)
        var manifest = loadManifest(in: directory)
        guard manifest.entries.contains(where: { $0.file == file }) else { return }
        manifest.activeFile = file
        try? saveManifest(manifest, in: directory)
    }

    func remove(scope: SubtitleCacheScope, file: String) {
        let directory = root.appendingPathComponent(scope.key)
        var manifest = loadManifest(in: directory)
        manifest.entries.removeAll { $0.file == file }
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(file))
        if manifest.activeFile == file {
            manifest.activeFile = manifest.entries.last?.file
        }
        if manifest.entries.isEmpty {
            try? FileManager.default.removeItem(at: directory)
        } else {
            try? saveManifest(manifest, in: directory)
        }
    }

    func remove(scope: SubtitleCacheScope) {
        try? FileManager.default.removeItem(at: root.appendingPathComponent(scope.key))
    }

    func diskUsageBytes() -> Int {
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        return files.compactMap { $0 as? URL }.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    func clear() { try? FileManager.default.removeItem(at: root) }

    private func cached(from selection: Selection, in directory: URL) -> Cached? {
        guard selection.file == URL(fileURLWithPath: selection.file).lastPathComponent else { return nil }
        let fileURL = directory.appendingPathComponent(selection.file)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        return Cached(url: fileURL, file: selection.file, title: selection.title, language: selection.language, remoteID: selection.remoteID)
    }

    private func loadManifest(in directory: URL) -> Manifest {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("selection.json")) else {
            return Manifest(entries: [], activeFile: nil)
        }
        if let manifest = try? JSONDecoder().decode(Manifest.self, from: data) {
            let valid = manifest.entries.filter {
                $0.file == URL(fileURLWithPath: $0.file).lastPathComponent
                    && FileManager.default.fileExists(atPath: directory.appendingPathComponent($0.file).path)
            }
            return Manifest(entries: valid, activeFile: manifest.activeFile)
        }
        // Backwards compatibility with legacy single-Selection selection.json.
        if let single = try? JSONDecoder().decode(Selection.self, from: data),
           single.file == URL(fileURLWithPath: single.file).lastPathComponent,
           FileManager.default.fileExists(atPath: directory.appendingPathComponent(single.file).path) {
            return Manifest(entries: [single], activeFile: single.file)
        }
        return Manifest(entries: [], activeFile: nil)
    }

    private func saveManifest(_ manifest: Manifest, in directory: URL) throws {
        try JSONEncoder().encode(manifest).write(to: directory.appendingPathComponent("selection.json"), options: .atomic)
    }
}

enum OpenSubtitlesHash {
    /// OpenSubtitles moviehash: file size + first/last 64 KiB as little-endian UInt64 words.
    static func compute(_ url: URL) throws -> String? {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        guard size >= 131_072 else { return nil }
        try handle.seek(toOffset: 0)
        let first = try handle.read(upToCount: 65_536) ?? Data()
        try handle.seek(toOffset: size - 65_536)
        let last = try handle.read(upToCount: 65_536) ?? Data()
        guard first.count == 65_536, last.count == 65_536 else { return nil }
        var hash = size
        for data in [first, last] {
            data.withUnsafeBytes { bytes in
                for index in stride(from: 0, to: bytes.count, by: 8) {
                    hash = hash &+ UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: index, as: UInt64.self))
                }
            }
        }
        return String(format: "%016llx", hash)
    }
}

/// Account- and server-isolated persistent disk cache for Jellyfin-extracted subtitle tracks
/// (both embedded MKV tracks extracted via server `ffmpeg` and external server sidecar tracks),
/// eliminating repeated NAS extraction wait times on track switches, bilingual merges, and replays.
struct ExtractedSubtitleKey: Hashable, Sendable {
    let serverID: String
    let userID: String
    let itemID: String
    let sourceID: String
    let streamIndex: Int

    var digest: String {
        let payload = (try? JSONEncoder().encode([serverID, userID, itemID, sourceID, String(streamIndex)])) ?? Data()
        return SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
    }
}

actor ExtractedSubtitleCache {
    static let shared = ExtractedSubtitleCache()
    static let defaultMaxBytes = 64 * 1_024 * 1_024 // 64 MiB
    static let maxSingleFileBytes = 32 * 1_024 * 1_024 // 32 MiB

    let root: URL
    private let maxTotalBytes: Int

    init(directory: URL? = nil, maxTotalBytes: Int = defaultMaxBytes) {
        self.root = (directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Vesper/ExtractedSubtitles", isDirectory: true))
            .standardizedFileURL
        self.maxTotalBytes = max(maxTotalBytes, 1_024 * 1_024)
    }

    nonisolated func owns(path: String) -> Bool {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        return standardized.hasPrefix(prefix)
    }

    func cachedFile(for key: ExtractedSubtitleKey, expectedExtension: String) -> URL? {
        let fileURL = fileURL(for: key, fileExtension: expectedExtension)
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size > 0 else {
            return nil
        }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: fileURL.path)
        return fileURL
    }

    func store(from sourceURL: URL, for key: ExtractedSubtitleKey, fileExtension: String) throws -> URL {
        try Task.checkCancellation()
        let values = try sourceURL.resourceValues(forKeys: [.fileSizeKey])
        let size = values.fileSize ?? 0
        guard size > 0, size <= Self.maxSingleFileBytes else {
            throw CocoaError(.fileReadTooLarge)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let destination = fileURL(for: key, fileExtension: fileExtension)
        let data = try Data(contentsOf: sourceURL)
        guard !data.isEmpty else { throw URLError(.zeroByteResource) }
        try data.write(to: destination, options: .atomic)
        trimIfNeeded(preserving: destination)
        return destination
    }

    func remove(for key: ExtractedSubtitleKey, fileExtension: String) {
        let target = fileURL(for: key, fileExtension: fileExtension)
        try? FileManager.default.removeItem(at: target)
    }

    func remove(url: URL) {
        guard owns(path: url.path) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    func diskUsageBytes() -> Int {
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        return files.compactMap { $0 as? URL }.reduce(0) {
            $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    func clear() {
        try? FileManager.default.removeItem(at: root)
    }

    private func fileURL(for key: ExtractedSubtitleKey, fileExtension: String) -> URL {
        let cleanExt = sanitizeExtension(fileExtension)
        return root.appendingPathComponent("\(key.digest).\(cleanExt)")
    }

    private func sanitizeExtension(_ raw: String) -> String {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let allowed = lower.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return allowed.isEmpty ? "srt" : String(allowed.prefix(8))
    }

    private func trimIfNeeded(preserving protectedURL: URL) {
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        struct Entry {
            let url: URL
            let size: Int
            let modified: Date
        }
        var total = 0
        var entries: [Entry] = []
        for url in contents {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = values?.fileSize ?? 0
            total += size
            entries.append(Entry(url: url, size: size, modified: values?.contentModificationDate ?? .distantPast))
        }
        guard total > maxTotalBytes else { return }
        let protectedPath = protectedURL.standardizedFileURL.path
        for entry in entries.sorted(by: { $0.modified < $1.modified }) {
            guard total > maxTotalBytes else { break }
            if entry.url.standardizedFileURL.path == protectedPath { continue }
            try? FileManager.default.removeItem(at: entry.url)
            total -= entry.size
        }
    }
}

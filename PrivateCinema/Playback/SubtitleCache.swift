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
        scope: SubtitleCacheScope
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
        manifest.activeFile = filename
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

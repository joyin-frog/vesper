import Foundation

struct PlaybackDiagnostics: Equatable, Sendable {
    var playMethod: String = "未知"
    var verificationLevel: String = "未验证"
    var renderBackend: String = "未知"
    var decoder: String = "未知"
    var videoCodec: String = "未知"
    var resolution: String = "未知"
    var fps: String = "未知"
    var pixelFormat: String = "未知"
    var colorInput: String = "未知"
    var hdrOutputStatus: String = "未知"
    var audioInput: String = "未知"
    var audioOutput: String = "未知"
    var subtitleStatus: String = "无"
    var bufferDuration: String = "未知"
    var droppedFrames: String = "未知"
    var avSync: String = "未知"
    var syncPending: Bool = false

    func formattedReport(title: String?) -> String {
        let lines = [
            "Vesper 播放诊断快照",
            "片源: \(title ?? "无")",
            "播放方式: \(playMethod) (\(verificationLevel))",
            "渲染后端: \(renderBackend)",
            "解码器: \(decoder)",
            "视频: \(videoCodec) · \(resolution) · \(fps) · \(pixelFormat)",
            "色彩输入: \(colorInput)",
            "HDR/显示输出: \(hdrOutputStatus)",
            "音频输入: \(audioInput)",
            "音频输出: \(audioOutput)",
            "字幕: \(subtitleStatus)",
            "缓冲: \(bufferDuration)",
            "丢帧: \(droppedFrames)",
            "音画偏差: \(avSync)",
            "进度同步: \(syncPending ? "有待补偿进度" : "已同步")"
        ]
        return lines.joined(separator: "\n")
    }
}

actor DiagnosticLog {
    static let shared = DiagnosticLog()

    enum Level: String, Sendable {
        case info = "INFO"
        case warning = "WARN"
        case error = "ERROR"
    }

    enum Category: String, Sendable {
        case auth = "Auth"
        case network = "Network"
        case playback = "Playback"
        case sync = "Sync"
        case render = "Render"
        case mpv = "MPV"
    }

    private let logFileURL: URL
    private let maxFileBytes: Int
    private let maxInMemoryLines: Int
    private var entries: [String] = []
    private let timestampFormatter: ISO8601DateFormatter

    init(directory: URL? = nil, maxFileBytes: Int = 1_024 * 1_024, maxInMemoryLines: Int = 300) {
        let root = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Vesper/Logs", isDirectory: true)
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("Vesper/Logs", isDirectory: true)
        self.logFileURL = root.appendingPathComponent("vesper.log")
        self.maxFileBytes = maxFileBytes
        self.maxInMemoryLines = maxInMemoryLines
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.timestampFormatter = formatter
    }

    nonisolated static func log(_ level: Level, _ category: Category, _ message: String) {
        Task.detached(priority: .utility) {
            await DiagnosticLog.shared.record(level, category, message)
        }
    }

    func record(_ level: Level, _ category: Category, _ message: String) {
        let clean = Self.sanitize(message)
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let line = "[\(timestampFormatter.string(from: Date()))] [\(level.rawValue)] [\(category.rawValue)] \(clean)"
        entries.append(line)
        if entries.count > maxInMemoryLines {
            entries.removeFirst(entries.count - maxInMemoryLines)
        }
        appendToDisk(line + "\n")
    }

    func recentLines(limit: Int = 100) -> [String] {
        guard limit > 0 else { return [] }
        return Array(entries.suffix(limit))
    }

    func exportText(diagnosticsSummary: String? = nil) -> String {
        var sections: [String] = []
        if let summary = diagnosticsSummary, !summary.isEmpty {
            sections.append(Self.sanitize(summary))
        }
        let diskContent = (try? String(contentsOf: logFileURL, encoding: .utf8)) ?? ""
        let body = diskContent.isEmpty ? entries.joined(separator: "\n") : diskContent
        if !body.isEmpty {
            sections.append("=== Vesper 脱敏运行日志 ===\n" + Self.sanitize(body))
        } else {
            sections.append("=== Vesper 脱敏运行日志 ===\n（暂无日志记录）")
        }
        return sections.joined(separator: "\n\n")
    }

    func clear() {
        entries.removeAll()
        let fm = FileManager.default
        try? fm.removeItem(at: logFileURL)
        try? fm.removeItem(at: rotatedURL)
    }

    nonisolated static func sanitize(_ input: String) -> String {
        var text = input
        let patterns: [(String, String)] = [
            (#"(?i)(Api[-_]?Key\s*:\s*)[^\r\n]+"#, "$1<redacted>"),
            // Authorization / Jellyfin token headers
            (#"(?i)(Authorization\s*:\s*)[^\r\n]+"#, "$1<redacted>"),
            (#"(?i)(X-(?:Emby|MediaBrowser)-Token\s*:\s*)[^\r\n]+"#, "$1<redacted>"),
            (#"(?i)(Token\s*=\s*")[^"]+(")"#, "$1<redacted>$2"),
            // Query parameters or key=value pairs with secrets
            (#"(?i)((?:[?&]|\b)(?:api[-_]?key|token|access_token|password|pw|secret)=)[^&\s"'<>]+"#, "$1<redacted>"),
            // JSON fields with secrets
            (#"(?i)("(?:Pw|Password|AccessToken|Token|Secret|ApiKey|api_key|api-key)"\s*:\s*")[^"]*(")"#, "$1<redacted>$2"),
            // URL userinfo credentials
            (#"(?i)(https?://)([^/@\s:]+):([^/@\s]+)@"#, "$1<redacted>:<redacted>@")
        ]
        for (pattern, replacement) in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(text.startIndex..., in: text)
                text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: replacement)
            }
        }
        return text
    }

    private var rotatedURL: URL {
        logFileURL.deletingLastPathComponent().appendingPathComponent("vesper.log.1")
    }

    private func appendToDisk(_ line: String) {
        let fm = FileManager.default
        let dir = logFileURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        if let attrs = try? fm.attributesOfItem(atPath: logFileURL.path),
           let size = attrs[.size] as? Int, size >= maxFileBytes {
            try? fm.removeItem(at: rotatedURL)
            try? fm.moveItem(at: logFileURL, to: rotatedURL)
        }
        guard let data = line.data(using: .utf8) else { return }
        if fm.fileExists(atPath: logFileURL.path),
           let handle = try? FileHandle(forWritingTo: logFileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: logFileURL, options: .atomic)
        }
    }
}

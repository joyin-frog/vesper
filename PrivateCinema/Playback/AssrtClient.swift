import Compression
import Foundation

enum AssrtError: LocalizedError, Equatable, Sendable {
    case missingToken
    case authentication
    case quota
    case network
    case transport(Int)
    case response(Int)
    case invalidResponse
    case unsupportedArchive

    var errorDescription: String? {
        switch self {
        case .missingToken: "请先在「设置 → 媒体」填写伪射手（Assrt）Token。"
        case .authentication: "伪射手 Token 无效，请在「设置 → 媒体」检查后重试。"
        case .quota: "伪射手请求配额已达上限，已自动休眠等待恢复。"
        case .network: "无法连接伪射手接口，请检查网络后重试。"
        case .transport(let code): "无法连接伪射手（网络错误 \(code)）。"
        case .response(let code): "伪射手请求失败（HTTP \(code)）。"
        case .invalidResponse: "伪射手返回了无法读取的数据。"
        case .unsupportedArchive: "该字幕包为非标准压缩格式，已自动跳过。"
        }
    }

    static func fromHTTPStatus(_ code: Int) -> AssrtError {
        switch code {
        case 401, 403: .authentication
        case 406, 429: .quota
        default: .response(code)
        }
    }

    static func fromAPIStatus(_ code: Int) -> AssrtError? {
        switch code {
        case 0: nil
        case 1, 20000: .authentication
        case 30001, 30900, 20001, 20900: .quota
        default: .response(code)
        }
    }
}

struct AssrtSubtitle: Identifiable, Equatable, Sendable {
    let id: Int
    let title: String
    let nativeName: String
    let releaseSite: String?
    let languages: [String]
    let voteScore: Int
    let downloadURL: URL?
    let filename: String?
    let files: [FileEntry]

    struct FileEntry: Equatable, Sendable {
        let name: String
        let url: URL
    }

    var displayTitle: String {
        nativeName.isEmpty ? title : nativeName
    }
}

/// Official Assrt (伪射手) REST JSON API client (`https://api.assrt.net/v1`).
struct AssrtClient: Sendable {
    static let defaultBaseURL = URL(string: "https://api.assrt.net/v1")!

    let token: String
    let baseURL: URL
    let session: URLSession

    init(token: String, baseURL: URL = Self.defaultBaseURL, session: URLSession = .shared) throws {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AssrtError.missingToken }
        self.token = trimmed
        self.baseURL = baseURL
        self.session = session
    }

    /// Lightweight authenticated ping to verify Assrt token validity.
    func verify() async -> CredentialHealth {
        do {
            _ = try await search(query: "test", limit: 1)
            return .valid
        } catch AssrtError.authentication, AssrtError.missingToken {
            return .invalid
        } catch AssrtError.quota {
            return .valid
        } catch {
            return .unreachable
        }
    }

    func search(query: String, limit: Int = 15) async throws -> [AssrtSubtitle] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let response = try await get(
            Envelope<SearchPayload>.self,
            path: "sub/search",
            query: [
                "q": trimmed,
                "cnt": String(min(max(limit, 1), 15)),
                "pos": "0",
                "no_muxer": "1"
            ]
        )
        if let err = AssrtError.fromAPIStatus(response.status) { throw err }
        return (response.sub?.subs ?? []).map { $0.toModel() }
    }

    func detail(id: Int) async throws -> AssrtSubtitle? {
        let response = try await get(
            Envelope<DetailPayload>.self,
            path: "sub/detail",
            query: ["id": String(id)]
        )
        if let err = AssrtError.fromAPIStatus(response.status) { throw err }
        return response.sub?.subs?.first?.toModel()
    }

    /// Downloads the best text subtitle file from a detailed Assrt record.
    /// Prefers direct text files listed in `filelist`; falls back to extracting a `.zip` bundle safely.
    func downloadBestSubtitle(from detail: AssrtSubtitle, preferredLanguage: String) async throws -> (data: Data, ext: String, filename: String) {
        let textFiles = detail.files.filter { entry in
            SubtitleTranscoder.textExtensions.contains(URL(fileURLWithPath: entry.name).pathExtension.lowercased())
        }
        if let picked = Self.pickBestFileEntry(from: textFiles, preferredLanguage: preferredLanguage) {
            let data = try await fetchBinary(from: picked.url)
            let ext = URL(fileURLWithPath: picked.name).pathExtension.lowercased()
            return (data, ext.isEmpty ? "srt" : ext, picked.name)
        }

        guard let archiveURL = detail.downloadURL else { throw AssrtError.invalidResponse }
        let raw = try await fetchBinary(from: archiveURL)
        let ext = URL(fileURLWithPath: detail.filename ?? archiveURL.lastPathComponent).pathExtension.lowercased()
        if SubtitleTranscoder.textExtensions.contains(ext) {
            return (raw, ext, detail.filename ?? "subtitle.\(ext)")
        }
        if ext == "zip" || SubtitleArchiveExtractor.isZIP(raw) {
            return try SubtitleArchiveExtractor.extractBestSubtitle(fromZIP: raw, preferredLanguage: preferredLanguage)
        }
        throw AssrtError.unsupportedArchive
    }

    static func pickBestFileEntry(from files: [AssrtSubtitle.FileEntry], preferredLanguage: String) -> AssrtSubtitle.FileEntry? {
        files.max { lhs, rhs in
            fileScore(lhs.name, preferredLanguage: preferredLanguage) < fileScore(rhs.name, preferredLanguage: preferredLanguage)
        }
    }

    static func fileScore(_ filename: String, preferredLanguage: String) -> Int {
        let lower = filename.lowercased()
        var score = 0
        if lower.hasSuffix(".ass") || lower.hasSuffix(".ssa") { score += 12 }
        else if lower.hasSuffix(".srt") { score += 10 }
        else if lower.hasSuffix(".vtt") { score += 6 }

        let wantsSimplified = preferredLanguage.lowercased().contains("zh") || preferredLanguage.lowercased().contains("chi")
        if wantsSimplified {
            if lower.contains("chs") || lower.contains("sc") || lower.contains("简体") || lower.contains("简中") || lower.contains("zh-hans") {
                score += 40
            }
            if lower.contains("双语") || lower.contains("中英") || lower.contains("chs&eng") || lower.contains("chs_eng") {
                score += 18
            }
            if lower.contains("cht") || lower.contains("tc") || lower.contains("繁体") || lower.contains("繁中") {
                score += 15
            }
        }
        if lower.contains("特效") { score += 8 }
        if lower.contains("forced") || lower.contains("commentary") { score -= 20 }
        return score
    }

    private func fetchBinary(from url: URL) async throws -> Data {
        guard url.scheme?.lowercased() == "https" || url.scheme?.lowercased() == "http" else {
            throw AssrtError.invalidResponse
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Vesper/1.1", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw AssrtError.invalidResponse }
            guard (200..<300).contains(http.statusCode) else { throw AssrtError.fromHTTPStatus(http.statusCode) }
            guard !data.isEmpty, data.count <= SubtitleTranscoder.maximumBytes * 3 else {
                throw AssrtError.invalidResponse
            }
            return data
        } catch let error as AssrtError {
            throw error
        } catch let error as URLError {
            throw AssrtError.transport(error.errorCode)
        } catch {
            throw AssrtError.network
        }
    }

    private func get<T: Decodable>(_ type: T.Type, path: String, query: [String: String]) async throws -> T {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        var items = query.keys.sorted().map { URLQueryItem(name: $0, value: query[$0]) }
        items.append(URLQueryItem(name: "token", value: token))
        components?.queryItems = items
        guard let url = components?.url else { throw AssrtError.invalidResponse }

        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Vesper/1.1", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw AssrtError.invalidResponse }
            guard (200..<300).contains(http.statusCode) else { throw AssrtError.fromHTTPStatus(http.statusCode) }
            guard let decoded = try? JSONDecoder().decode(T.self, from: data) else {
                throw AssrtError.invalidResponse
            }
            return decoded
        } catch let error as AssrtError {
            throw error
        } catch let error as URLError {
            throw AssrtError.transport(error.errorCode)
        } catch {
            throw AssrtError.network
        }
    }

    // MARK: - API Response Models

    private struct Envelope<Sub: Decodable>: Decodable {
        let status: Int
        let sub: Sub?
    }

    private struct SearchPayload: Decodable {
        let subs: [RawSubtitle]?
    }

    private struct DetailPayload: Decodable {
        let subs: [RawSubtitle]?
    }

    private struct RawSubtitle: Decodable {
        let id: Int
        let nativeName: String?
        let videoname: String?
        let releaseSite: String?
        let lang: LangBox?
        let voteScore: Int?
        let url: String?
        let filename: String?
        let filelist: [RawFile]?

        struct LangBox: Decodable {
            let desc: String?
            let langlist: [String: Bool]?
        }

        struct RawFile: Decodable {
            let f: String
            let url: String
        }

        enum CodingKeys: String, CodingKey {
            case id, videoname, lang, url, filename, filelist
            case nativeName = "native_name"
            case releaseSite = "release_site"
            case voteScore = "vote_score"
        }

        func toModel() -> AssrtSubtitle {
            var langs: [String] = []
            if let desc = lang?.desc, !desc.isEmpty { langs.append(desc) }
            if let map = lang?.langlist {
                for (key, enabled) in map where enabled {
                    let clean = key.replacingOccurrences(of: "lang", with: "")
                    if !clean.isEmpty { langs.append(clean) }
                }
            }
            let entries: [AssrtSubtitle.FileEntry] = (filelist ?? []).compactMap { file in
                guard let parsed = URL(string: file.url) else { return nil }
                return AssrtSubtitle.FileEntry(name: file.f, url: parsed)
            }
            return AssrtSubtitle(
                id: id,
                title: videoname ?? nativeName ?? "Assrt #\(id)",
                nativeName: nativeName ?? "",
                releaseSite: releaseSite,
                languages: langs,
                voteScore: voteScore ?? 0,
                downloadURL: url.flatMap(URL.init(string:)),
                filename: filename,
                files: entries
            )
        }
    }
}

/// Safe ZIP subtitle extractor using macOS built-in `/usr/bin/bsdtar` in stdout-only mode
/// with UTF-8 locale (preserves Chinese filenames inside archives, zero filesystem extraction,
/// immune to zip-slip path traversal).
enum SubtitleArchiveExtractor {
    static func isZIP(_ data: Data) -> Bool {
        data.count >= 4 && data[0] == 0x50 && data[1] == 0x4B && (data[2] == 0x03 || data[2] == 0x05)
    }

    static func extractBestSubtitle(fromZIP data: Data, preferredLanguage: String) throws -> (data: Data, ext: String, filename: String) {
        #if os(macOS)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vesper-subzip-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let zipURL = tempDir.appendingPathComponent("archive.zip")
        try data.write(to: zipURL, options: .atomic)

        let listOutput = try runTar(arguments: ["-tf", zipURL.path])
        let entries = String(decoding: listOutput, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map(String.init)
            .filter { entry in
                !entry.hasPrefix("/") && !entry.contains("..") && !entry.contains("__MACOSX/")
                    && SubtitleTranscoder.textExtensions.contains(URL(fileURLWithPath: entry).pathExtension.lowercased())
            }

        guard let bestEntry = entries.max(by: {
            AssrtClient.fileScore($0, preferredLanguage: preferredLanguage) < AssrtClient.fileScore($1, preferredLanguage: preferredLanguage)
        }) else {
            throw AssrtError.unsupportedArchive
        }

        let extracted = try runTar(arguments: ["-xOf", zipURL.path, bestEntry], maxBytes: SubtitleTranscoder.maximumBytes)
        guard !extracted.isEmpty, extracted.count <= SubtitleTranscoder.maximumBytes else {
            throw AssrtError.invalidResponse
        }
        let ext = URL(fileURLWithPath: bestEntry).pathExtension.lowercased()
        return (extracted, ext.isEmpty ? "srt" : ext, URL(fileURLWithPath: bestEntry).lastPathComponent)
        #elseif os(iOS)
        return try extractBestSubtitleInMemory(fromZIP: data, preferredLanguage: preferredLanguage)
        #else
        throw AssrtError.unsupportedArchive
        #endif
    }

    #if os(macOS)
    private static func runTar(arguments: [String], maxBytes: Int = 8 * 1024 * 1024) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        env["LANG"] = "en_US.UTF-8"
        env["LC_ALL"] = "en_US.UTF-8"
        process.environment = env
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()

        var collected = Data()
        let handle = stdout.fileHandleForReading
        while true {
            let chunk = handle.readData(ofLength: 65_536)
            if chunk.isEmpty { break }
            collected.append(chunk)
            if collected.count > maxBytes {
                process.terminate()
                throw AssrtError.invalidResponse
            }
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw AssrtError.unsupportedArchive }
        return collected
    }
    #endif

    private struct ZIPEntry {
        let name: String
        let method: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    static func extractBestSubtitleInMemory(
        fromZIP data: Data,
        preferredLanguage: String
    ) throws -> (data: Data, ext: String, filename: String) {
        let normalized = data.startIndex == 0 ? data : Data(data)
        let entries = parseCentralDirectory(in: normalized).filter { entry in
            !entry.name.hasPrefix("/")
                && !entry.name.contains("..")
                && !entry.name.contains("__MACOSX/")
                && (entry.method == 0 || entry.method == 8)
                && entry.uncompressedSize > 0
                && entry.uncompressedSize <= SubtitleTranscoder.maximumBytes
                && SubtitleTranscoder.textExtensions.contains(URL(fileURLWithPath: entry.name).pathExtension.lowercased())
        }

        guard let best = entries.max(by: {
            AssrtClient.fileScore($0.name, preferredLanguage: preferredLanguage)
                < AssrtClient.fileScore($1.name, preferredLanguage: preferredLanguage)
        }) else {
            throw AssrtError.unsupportedArchive
        }

        let extracted = try decompress(entry: best, in: normalized)
        guard !extracted.isEmpty, extracted.count <= SubtitleTranscoder.maximumBytes else {
            throw AssrtError.invalidResponse
        }
        let ext = URL(fileURLWithPath: best.name).pathExtension.lowercased()
        return (extracted, ext.isEmpty ? "srt" : ext, URL(fileURLWithPath: best.name).lastPathComponent)
    }

    private static func parseCentralDirectory(in data: Data) -> [ZIPEntry] {
        guard data.count >= 22 else { return [] }
        let searchStart = max(0, data.count - 65_557)
        var eocdOffset: Int?
        for offset in stride(from: data.count - 22, through: searchStart, by: -1) {
            if readUInt32LE(data, at: offset) == 0x0605_4b50 {
                eocdOffset = offset
                break
            }
        }
        guard let eocd = eocdOffset,
              let entryCount = readUInt16LE(data, at: eocd + 10).map(Int.init),
              let cdOffset = readUInt32LE(data, at: eocd + 16).map(Int.init),
              cdOffset >= 0, cdOffset < data.count else {
            return []
        }

        let baseIndex = data.startIndex
        var cursor = cdOffset
        var results: [ZIPEntry] = []
        results.reserveCapacity(min(entryCount, 256))
        for _ in 0..<entryCount {
            guard cursor + 46 <= data.count,
                  readUInt32LE(data, at: cursor) == 0x0201_4b50,
                  let method = readUInt16LE(data, at: cursor + 10),
                  let compressed = readUInt32LE(data, at: cursor + 20).map(Int.init),
                  let uncompressed = readUInt32LE(data, at: cursor + 24).map(Int.init),
                  let nameLen = readUInt16LE(data, at: cursor + 28).map(Int.init),
                  let extraLen = readUInt16LE(data, at: cursor + 30).map(Int.init),
                  let commentLen = readUInt16LE(data, at: cursor + 32).map(Int.init),
                  let localOffset = readUInt32LE(data, at: cursor + 42).map(Int.init) else {
                break
            }
            let nameStart = cursor + 46
            let nameEnd = nameStart + nameLen
            guard nameEnd <= data.count else { break }
            let nameData = data.subdata(in: (baseIndex + nameStart)..<(baseIndex + nameEnd))
            let name = String(data: nameData, encoding: .utf8)
                ?? String(data: nameData, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))))
                ?? String(decoding: nameData, as: UTF8.self)
            results.append(ZIPEntry(
                name: name,
                method: method,
                compressedSize: compressed,
                uncompressedSize: uncompressed,
                localHeaderOffset: localOffset
            ))
            cursor = nameEnd + extraLen + commentLen
        }
        return results
    }

    private static func decompress(entry: ZIPEntry, in data: Data) throws -> Data {
        let base = entry.localHeaderOffset
        guard base >= 0, base + 30 <= data.count,
              readUInt32LE(data, at: base) == 0x0403_4b50,
              let nameLen = readUInt16LE(data, at: base + 26).map(Int.init),
              let extraLen = readUInt16LE(data, at: base + 28).map(Int.init) else {
            throw AssrtError.unsupportedArchive
        }
        let payloadStart = base + 30 + nameLen + extraLen
        let payloadEnd = payloadStart + entry.compressedSize
        guard payloadStart >= base, payloadEnd <= data.count else {
            throw AssrtError.unsupportedArchive
        }
        let baseIndex = data.startIndex
        let payload = data.subdata(in: (baseIndex + payloadStart)..<(baseIndex + payloadEnd))
        if entry.method == 0 {
            return payload
        }
        let capacity = min(entry.uncompressedSize + 1, SubtitleTranscoder.maximumBytes + 1)
        var output = Data(count: capacity)
        let decodedCount = output.withUnsafeMutableBytes { dstBuf -> Int in
            guard let dstPtr = dstBuf.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return payload.withUnsafeBytes { srcBuf -> Int in
                guard let srcPtr = srcBuf.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(
                    dstPtr,
                    capacity,
                    srcPtr,
                    payload.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        guard decodedCount > 0, decodedCount < capacity, decodedCount <= SubtitleTranscoder.maximumBytes else {
            throw AssrtError.unsupportedArchive
        }
        output.count = decodedCount
        return output
    }

    private static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16? {
        guard offset >= 0, offset + 2 <= data.count else { return nil }
        let i = data.startIndex + offset
        return UInt16(data[i]) | (UInt16(data[i + 1]) << 8)
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        let i = data.startIndex + offset
        return UInt32(data[i])
            | (UInt32(data[i + 1]) << 8)
            | (UInt32(data[i + 2]) << 16)
            | (UInt32(data[i + 3]) << 24)
    }
}

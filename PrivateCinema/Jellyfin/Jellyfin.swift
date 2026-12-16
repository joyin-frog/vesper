import Foundation

struct ServerSession: Codable, Equatable, Sendable {
    let address: URL
    let alternateAddress: URL?
    let serverID: String
    let userID: String
    let userName: String
    let serverName: String
}

struct JellyfinItem: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    var type: String? = nil
    var providerIds: [String: String]? = nil
    var originalTitle: String? = nil
    var overview: String? = nil
    var productionYear: Int? = nil
    var runTimeTicks: Int64? = nil
    var communityRating: Double? = nil
    var genres: [String]? = nil
    var seriesName: String? = nil
    var seriesId: String? = nil
    var seasonId: String? = nil
    var indexNumber: Int? = nil
    var parentIndexNumber: Int? = nil
    var collectionType: String? = nil
    var imageTags: [String: String]? = nil
    var backdropImageTags: [String]? = nil
    var parentLogoItemId: String? = nil
    var parentLogoImageTag: String? = nil
    var userData: UserData? = nil
    var people: [Person]? = nil
    var taglines: [String]? = nil
    var officialRating: String? = nil
    var dateCreated: String? = nil
    var width: Int? = nil
    var height: Int? = nil
    var trickplay: [String: [String: TrickplayInfo]]? = nil

    struct TrickplayInfo: Codable, Hashable, Sendable {
        let width: Int
        let height: Int
        let tileWidth: Int
        let tileHeight: Int
        let thumbnailCount: Int
        let interval: Int
        let bandwidth: Int?
    }

    struct Person: Codable, Identifiable, Hashable, Sendable {
        let id: String
        let name: String
        var role: String? = nil
        var type: String? = nil
        var primaryImageTag: String? = nil
    }

    struct UserData: Codable, Hashable, Sendable {
        var playbackPositionTicks: Int64?
        var playedPercentage: Double?
        var played: Bool?
        var isFavorite: Bool?
        var unplayedItemCount: Int?
        var lastPlayedDate: String?
    }
    var isSeries: Bool { type == "Series" }
    var is4K: Bool { (width ?? 0) >= 3800 || (height ?? 0) >= 2100 }
    var title: String { seriesName ?? name }
    var seconds: Double { Double(runTimeTicks ?? 0) / 10_000_000 }
    var position: Double { Double(userData?.playbackPositionTicks ?? 0) / 10_000_000 }
    var progress: Double {
        if let pct = userData?.playedPercentage, pct > 0 { return min(max(pct / 100, 0), 1) }
        return seconds > 0 ? min(max(position / seconds, 0), 1) : 0
    }
    var episodeLabel: String {
        if let season = parentIndexNumber, let episode = indexNumber {
            return "S\(season) E\(episode) · \(name)"
        }
        return name
    }
}

struct MediaSource: Decodable, Identifiable, Sendable {
    let id: String
    let name: String?
    let container: String?
    let `protocol`: String?
    let videoType: String?
    let isRemote: Bool?
    let requiresOpening: Bool?
    let isInfiniteStream: Bool?
    let supportsDirectPlay: Bool?
    let supportsDirectStream: Bool?
    let supportsTranscoding: Bool?
    let transcodingUrl: String?
    let mediaStreams: [Stream]?

    var canReadOriginalFile: Bool {
        `protocol`?.lowercased() == "file" && videoType?.lowercased() == "videofile" &&
            isRemote != true && requiresOpening != true && isInfiniteStream != true
    }

    var isOpticalDisc: Bool {
        let type = videoType?.lowercased()
        return type == "bluray" || type == "dvd"
    }

    var canUseAdvertisedDirectPlay: Bool {
        supportsDirectPlay == true && requiresOpening != true && isInfiniteStream != true && !isOpticalDisc
    }

    static func hasBurnedInSubtitles(in url: URL) -> Bool {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains {
            $0.name.caseInsensitiveCompare("SubtitleMethod") == .orderedSame &&
                $0.value?.caseInsensitiveCompare("Encode") == .orderedSame
        } == true
    }

    func separatelyLoadableSubtitles(method: String?, url: URL, hasEmbedded: Bool) -> [Stream] {
        guard !Self.hasBurnedInSubtitles(in: url) else { return [] }
        return (mediaStreams ?? []).filter { stream in
            guard stream.type == "Subtitle" else { return false }
            if stream.isExternal == true { return true }
            guard method == "Transcode" || !hasEmbedded else { return false }
            return stream.supportsExternalStream == true || isOpticalDisc
        }
    }

    struct Stream: Decodable, Sendable {
        let index: Int
        let type: String?
        let codec: String?
        let title: String?
        let displayTitle: String?
        let language: String?
        let displayLanguage: String?
        let isDefault: Bool?
        let isForced: Bool?
        let isHearingImpaired: Bool?
        let isExternal: Bool?
        let supportsExternalStream: Bool?
        let channels: Int?
        let bitRate: Int?
        let profile: String?
        let videoRangeType: String?
        let width: Int?
        let height: Int?
    }
}

struct PlaybackInfo: Decodable, Sendable {
    let mediaSources: [MediaSource]?
    let playSessionId: String?
    let errorCode: String?
}

enum PlaybackPolicy: String, Codable, CaseIterable, Identifiable {
    case direct, remux, compatible
    var id: String { rawValue }
    var title: String {
        switch self {
        case .direct: "严格原始流"
        case .remux: "允许无重编码封装"
        case .compatible: "允许服务端转码"
        }
    }
}

struct PlaybackReport: Codable {
    var itemId: String
    var mediaSourceId: String
    var playSessionId: String?
    var playMethod: String
    var positionTicks: Int64
    var isPaused: Bool
    var canSeek = true
}

struct ServerInfo: Decodable { let id: String; let serverName: String }
struct QuickCode: Decodable { let secret: String; let code: String; let authenticated: Bool? }
struct ItemPage: Decodable { let items: [JellyfinItem]; let totalRecordCount: Int? }

struct MediaSegment: Decodable, Equatable, Sendable {
    let id: String?
    let type: String
    let startTicks: Int64
    let endTicks: Int64

    var startSeconds: Double { Double(startTicks) / 10_000_000 }
    var endSeconds: Double { Double(endTicks) / 10_000_000 }
}

private struct MediaSegmentPage: Decodable {
    let items: [MediaSegment]?
}

enum JellyfinError: LocalizedError {
    case invalidAddress, wrongServer, noSource, unsafeStream, response(Int)
    case noPlaybackSources(String?)
    case connection(URLError.Code, address: String)
    var errorDescription: String? {
        switch self {
        case .invalidAddress: "请输入有效的 Jellyfin HTTP 或 HTTPS 地址。"
        case .wrongServer: "备用地址与主地址指向不同的 Jellyfin 服务器。"
        case .noSource: "此版本无法按当前策略播放。原始流模式支持普通视频文件。光盘目录及需服务器处理的源可在设置中选择兼容模式。"
        case .noPlaybackSources(let code):
            if let code { "Jellyfin 没有返回可播放的媒体源（\(code)）。请确认服务器可以读取该影片文件。" }
            else { "Jellyfin 没有返回媒体源。请确认服务器可以读取该影片文件。" }
        case .unsafeStream: "服务器返回的媒体地址与当前服务器来源不一致。"
        case .connection(.secureConnectionFailed, let address):
            "与 \(address) 的 TLS 握手失败（-1200）。请检查该域名解析到的地址和 HTTPS 端口，或重试。"
        case .connection(.serverCertificateUntrusted, let address),
             .connection(.serverCertificateHasUnknownRoot, let address),
             .connection(.serverCertificateHasBadDate, let address),
             .connection(.serverCertificateNotYetValid, let address):
            "macOS 无法验证 \(address) 的服务器证书。请检查域名、证书有效期和完整证书链。"
        case .connection(.timedOut, let address):
            "连接 \(address) 超时。请检查该地址和端口是否可达。"
        case .connection(let code, let address):
            "无法连接到 \(address)（网络错误 \(code.rawValue)）。"
        case .response(401): "登录状态已失效（HTTP 401），请重新登录 Jellyfin。"
        case .response(403): "Jellyfin 拒绝访问该内容（HTTP 403），请检查账号权限或重新登录。"
        case .response(let status): "Jellyfin 请求失败（HTTP \(status)）。"
        }
    }
}

private enum PlaybackCapabilities {
    static let video = "h264,hevc,av1,vp8,vp9,mpeg2video,mpeg4,vc1,prores"
    static let audio = "aac,ac3,eac3,truehd,dts,mp3,flac,opus,vorbis,pcm_s16le,pcm_s24le"

    static func canRemux(_ source: MediaSource) -> Bool {
        guard let streams = source.mediaStreams,
              let codec = streams.first(where: { $0.type == "Video" })?.codec,
              video.split(separator: ",").contains(Substring(codec)) else { return false }
        let supportedAudio = Set(audio.split(separator: ",").map(String.init))
        return streams.filter { $0.type == "Audio" }.allSatisfy { supportedAudio.contains($0.codec ?? "") }
    }
}

struct JellyfinClient: Sendable {
    let address: URL
    var token: String? = nil
    var deviceID: String
    var userID = ""

    struct LoginResult: Decodable {
        let accessToken: String
        let user: User
        struct User: Decodable { let id: String; let name: String }
    }
    private struct LoginBody: Encodable {
        let Username: String
        let Pw: String
    }
    private struct QuickBody: Encodable { let Secret: String }
    private struct PlaybackRequest: Encodable {
        let UserId: String
        let MediaSourceId: String?
        let IsPlayback = true
        let AutoOpenLiveStream = false
        let EnableDirectPlay = true
        let EnableDirectStream: Bool
        let EnableTranscoding: Bool
        let AllowVideoStreamCopy = true
        let AllowAudioStreamCopy = true
        let MaxStreamingBitrate: Int
        let DeviceProfile: Profile

        struct Profile: Encodable {
            let Name = "Vesper"
            let MaxStreamingBitrate: Int
            let DirectPlayProfiles: [[String: String]]
            let TranscodingProfiles = [
                ["Type": "Video", "Protocol": "hls", "Context": "Streaming", "Container": "ts",
                 "VideoCodec": "h264", "AudioCodec": "aac,ac3", "MaxAudioChannels": "6"]
            ]
            let SubtitleProfiles = [
                ["Format": "ass", "Method": "Embed", "Container": "mkv"],
                ["Format": "ssa", "Method": "Embed", "Container": "mkv"],
                ["Format": "subrip", "Method": "Embed", "Container": "mkv"],
                ["Format": "pgssub", "Method": "Embed", "Container": "mkv"],
                ["Format": "dvdsub", "Method": "Embed", "Container": "mkv"],
                ["Format": "mov_text", "Method": "Embed", "Container": "mp4,m4v,mov"],
                ["Format": "ass", "Method": "External"],
                ["Format": "ssa", "Method": "External"],
                ["Format": "srt", "Method": "External"],
                ["Format": "vtt", "Method": "External"],
                ["Format": "pgssub", "Method": "External"],
                ["Format": "vobsub", "Method": "External", "Container": "mks"]
            ]

            init(policy: PlaybackPolicy) {
                if policy == .direct {
                    MaxStreamingBitrate = Int(Int32.max)
                    DirectPlayProfiles = [["Type": "Video"]]
                } else {
                    MaxStreamingBitrate = 500_000_000
                    DirectPlayProfiles = [
                        ["Type": "Video", "Container": "mkv,mp4,mov,webm,mpegts,avi,m4v,ts,m2ts",
                         "VideoCodec": PlaybackCapabilities.video, "AudioCodec": PlaybackCapabilities.audio]
                    ]
                }
            }
        }
    }

    static func parseAddress(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: trimmed),
            let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
            let host = parts.host, !host.isEmpty,
            parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil
        else { throw JellyfinError.invalidAddress }
        parts.scheme = scheme
        guard let url = parts.url else { throw JellyfinError.invalidAddress }
        return url
    }

    var authorization: String {
        var header = "MediaBrowser Client=\"Vesper\", Device=\"macOS\", DeviceId=\"\(deviceID)\", Version=\"\(AppVersion.marketing)\""
        if let token { header += ", Token=\"\(token)\"" }
        return header
    }

    private static let transport = URLSession(configuration: .ephemeral, delegate: NoHTTPRedirect(), delegateQueue: nil)

    var selectedHTTPSRoute: HTTPSRoute? {
        get async { await HTTPSRoutes.shared.current(address) }
    }

    func url(_ path: String, _ query: [String: String]) -> URL {
        let target = path.split(separator: "/").reduce(address) { $0.appendingPathComponent(String($1)) }
        guard !query.isEmpty, var parts = URLComponents(url: target, resolvingAgainstBaseURL: true) else { return target }
        parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return parts.url ?? target
    }

    func request(_ path: String, query: [String: String] = [:], method: String = "GET",
                 body: Data? = nil, timeout: TimeInterval = 15, sendAuthorization: Bool = true) async throws -> Data {
        var request = URLRequest(url: url(path, query), timeoutInterval: timeout)
        request.httpMethod = method
        request.httpBody = body
        if sendAuthorization { request.setValue(authorization, forHTTPHeaderField: "Authorization") }
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (data, response): (Data, URLResponse)
        do {
            let session = await selectedHTTPSRoute?.session ?? Self.transport
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code != .cancelled {
            var endpoint = address.host ?? address.absoluteString
            if let port = address.port { endpoint += ":\(port)" }
            throw JellyfinError.connection(error.code, address: endpoint)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            DiagnosticLog.log(.warning, .network, "HTTP \(status) \(method) /\(path)")
            throw JellyfinError.response(status)
        }
        return data
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .custom { path in
            guard let last = path.last else { return JellyfinCodingKey(stringValue: "") }
            let key = last.stringValue
            return JellyfinCodingKey(stringValue: key.prefix(1).lowercased() + key.dropFirst())
        }
        return decoder
    }

    func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        try Self.makeDecoder().decode(type, from: data)
    }

    func serverInfo() async throws -> ServerInfo {
        let pool = HTTPSRoutes.shared
        let endpoint = url("System/Info/Public", [:])
        _ = await pool.prepare(address, publicURL: endpoint)
        let transientErrors: Set<URLError.Code> = [.secureConnectionFailed, .timedOut, .networkConnectionLost, .cannotConnectToHost]
        for delay in [Duration.milliseconds(400), .seconds(1)] {
            do {
                return try await publicServerInfo()
            } catch JellyfinError.connection(let code, _) where transientErrors.contains(code) {
                if let failed = await pool.current(address) { await pool.forget(address, route: failed) }
                _ = await pool.prepare(address, publicURL: endpoint, afterFailure: true)
                try await Task.sleep(for: delay)
            }
        }
        return try await publicServerInfo()
    }

    private func publicServerInfo() async throws -> ServerInfo {
        try decode(ServerInfo.self, await request("System/Info/Public", timeout: 6, sendAuthorization: false))
    }

    func login(name: String, password: String) async throws -> LoginResult {
        try decode(LoginResult.self, await request("Users/AuthenticateByName", method: "POST",
                                                    body: JSONEncoder().encode(LoginBody(Username: name, Pw: password))))
    }

    func initiateQuickConnect() async throws -> QuickCode {
        try decode(QuickCode.self, await request("QuickConnect/Initiate", method: "POST"))
    }

    func quickConnectStatus(secret: String) async throws -> QuickCode {
        try decode(QuickCode.self, await request("QuickConnect/Connect", query: ["secret": secret]))
    }

    func finishQuickConnect(secret: String) async throws -> LoginResult {
        try decode(LoginResult.self, await request("Users/AuthenticateWithQuickConnect", method: "POST",
                                                    body: JSONEncoder().encode(QuickBody(Secret: secret))))
    }

    func libraries() async throws -> [JellyfinItem] {
        try decode(ItemPage.self, await request("UserViews", query: ["userId": userID])).items
    }

    var itemFields: String { "Overview,Genres,OriginalTitle,ProviderIds,DateCreated,Width,Height" }
    var detailItemFields: String { "Overview,Genres,OriginalTitle,ProviderIds,DateCreated,People,Taglines,Width,Height,Trickplay" }

    func recent(library: String) async throws -> [JellyfinItem] {
        try decode([JellyfinItem].self, await request("Items/Latest", query: [
            "userId": userID, "parentId": library, "limit": "14", "fields": itemFields
        ]))
    }

    func resume() async throws -> [JellyfinItem] {
        try decode(ItemPage.self, await request("UserItems/Resume", query: [
            "userId": userID, "limit": "20", "mediaTypes": "Video", "fields": itemFields
        ])).items
    }

    func nextUp(series: String? = nil) async throws -> [JellyfinItem] {
        var query = ["userId": userID, "limit": series == nil ? "20" : "1", "fields": itemFields]
        if let series { query["seriesId"] = series }
        return try decode(ItemPage.self, await request("Shows/NextUp", query: query)).items
    }

    func items(parent: String? = nil, search: String? = nil, favorites: Bool = false, filter: String? = nil,
               genres: [String]? = nil, years: [Int]? = nil, is4K: Bool? = nil,
               includeItemTypes: String? = nil,
               sort: String = "DateCreated", order: String = "Descending", start: Int = 0, limit: Int = 60) async throws -> ItemPage {
        let types = includeItemTypes ?? (search == nil ? "Movie,Series" : "Movie,Series,Episode,Person")
        var query = ["userId": userID, "limit": "\(limit)", "startIndex": "\(start)", "sortBy": sort,
                     "sortOrder": order, "recursive": "true", "includeItemTypes": types,
                     "fields": itemFields, "enableTotalRecordCount": "true"]
        query["parentId"] = parent
        query["searchTerm"] = search
        var filters = favorites ? ["IsFavorite"] : []
        if let filter, !filter.isEmpty { filters.append(filter) }
        if !filters.isEmpty { query["filters"] = filters.joined(separator: ",") }
        if let genres, !genres.isEmpty { query["genres"] = genres.joined(separator: "|") }
        if let years, !years.isEmpty { query["years"] = years.map(String.init).joined(separator: ",") }
        if is4K == true { query["is4K"] = "true" }
        return try decode(ItemPage.self, await request("Items", query: query))
    }

    func item(id: String) async throws -> JellyfinItem {
        try decode(JellyfinItem.self, await request("Items/\(id)", query: [
            "userId": userID, "fields": detailItemFields
        ]))
    }

    func similar(item: String, limit: Int = 12) async throws -> [JellyfinItem] {
        try decode(ItemPage.self, await request("Items/\(item)/Similar", query: [
            "userId": userID, "limit": "\(limit)", "fields": itemFields
        ])).items
    }

    func items(personID: String, limit: Int = 120) async throws -> ItemPage {
        try decode(ItemPage.self, await request("Items", query: [
            "userId": userID,
            "personIds": personID,
            "recursive": "true",
            "includeItemTypes": "Movie,Series",
            "sortBy": "ProductionYear,SortName",
            "sortOrder": "Descending",
            "limit": "\(limit)",
            "fields": itemFields,
            "enableTotalRecordCount": "true"
        ]))
    }

    func collections(limit: Int = 60) async throws -> [JellyfinItem] {
        try decode(ItemPage.self, await request("Items", query: [
            "userId": userID, "includeItemTypes": "BoxSet", "recursive": "true",
            "sortBy": "DateCreated,SortName", "sortOrder": "Descending", "limit": "\(limit)", "fields": itemFields
        ])).items
    }

    func collectionItems(id: String) async throws -> [JellyfinItem] {
        try decode(ItemPage.self, await request("Items", query: [
            "userId": userID, "parentId": id, "recursive": "true",
            "sortBy": "ProductionYear,SortName", "sortOrder": "Ascending", "fields": itemFields
        ])).items
    }

    func seasons(series: String) async throws -> [JellyfinItem] {
        try decode(ItemPage.self, await request("Shows/\(series)/Seasons", query: ["userId": userID])).items
    }

    func episodes(series: String, season: String) async throws -> [JellyfinItem] {
        try decode(ItemPage.self, await request("Shows/\(series)/Episodes", query: [
            "userId": userID, "seasonId": season, "fields": itemFields
        ])).items
    }

    func mark(_ id: String, favorite: Bool? = nil, watched: Bool? = nil) async throws {
        if let favorite {
            _ = try await request("UserFavoriteItems/\(id)", query: ["userId": userID], method: favorite ? "POST" : "DELETE")
        }
        if let watched {
            _ = try await request("UserPlayedItems/\(id)", query: ["userId": userID], method: watched ? "POST" : "DELETE")
        }
    }

    /// Jellyfin 10.10+ Media Segments API (Intro / Outro / Recap). Silently returns [] when unsupported.
    func mediaSegments(item: String) async -> [MediaSegment] {
        guard let data = try? await request("MediaSegments/\(item)", query: ["includeSegmentTypes": "Intro,Outro"], timeout: 6),
              let page = try? decode(MediaSegmentPage.self, data) else {
            return []
        }
        return page.items ?? []
    }

    /// Best-effort server-side HideFromResume (Jellyfin 10.9+); callers still persist local hide state.
    func hideFromResume(item: String, hide: Bool = true) async {
        _ = try? await request(
            "UserItems/\(item)/HideFromResume",
            query: ["userId": userID, "hide": hide ? "true" : "false"],
            method: "POST",
            timeout: 8
        )
    }

    func playbackInfo(
        item: String,
        policy: PlaybackPolicy,
        source: String? = nil,
        useCache: Bool = true
    ) async throws -> PlaybackInfo {
        let cacheKey = PlaybackInfoCache.Key(
            server: address.absoluteString,
            userID: userID,
            itemID: item,
            policy: policy,
            sourceID: source
        )
        if useCache, let cached = await PlaybackInfoCache.shared.get(cacheKey) {
            return cached
        }
        let profile = PlaybackRequest.Profile(policy: policy)
        let body = PlaybackRequest(UserId: userID, MediaSourceId: source, EnableDirectStream: policy != .direct,
                                   EnableTranscoding: policy == .compatible, MaxStreamingBitrate: profile.MaxStreamingBitrate,
                                   DeviceProfile: profile)
        let info = try decode(PlaybackInfo.self, await request("Items/\(item)/PlaybackInfo", method: "POST",
                                                               body: JSONEncoder().encode(body)))
        if useCache, !(info.mediaSources ?? []).isEmpty {
            await PlaybackInfoCache.shared.set(info, for: cacheKey)
        }
        return info
    }

    func streamURL(item: String, source: MediaSource, session: String?, policy: PlaybackPolicy) throws -> (URL, String) {
        var parameters = ["mediaSourceId": source.id, "deviceId": deviceID]
        parameters["playSessionId"] = session
        if source.canUseAdvertisedDirectPlay || (policy == .direct && source.canReadOriginalFile) {
            // Jellyfin's static file path returns the source bytes without starting FFmpeg.
            parameters["static"] = "true"
            return (url("Videos/\(item)/stream", parameters), "DirectPlay")
        }
        let canCopy = source.supportsDirectStream == true || (policy == .remux && PlaybackCapabilities.canRemux(source))
        if policy != .direct, canCopy {
            parameters.merge(["static": "false", "videoCodec": "copy", "audioCodec": "copy",
                              "allowVideoStreamCopy": "true", "allowAudioStreamCopy": "true"], uniquingKeysWith: { _, new in new })
            return (url("Videos/\(item)/stream.mkv", parameters), "DirectStream")
        }
        if policy == .compatible, source.supportsTranscoding == true, let path = source.transcodingUrl,
           let result = URL(string: path.trimmingCharacters(in: CharacterSet(charactersIn: "/")),
                            relativeTo: url("", [:]).appendingPathComponent("", isDirectory: true))?.absoluteURL {
            guard result.host == address.host, result.scheme == address.scheme, result.port == address.port,
                  result.user == nil, result.password == nil else { throw JellyfinError.unsafeStream }
            if source.isOpticalDisc, var parts = URLComponents(url: result, resolvingAgainstBaseURL: false),
               let query = parts.queryItems,
               query.contains(where: { $0.name.lowercased() == "subtitlemethod" && $0.value?.lowercased() == "encode" }) {
                // A disc playlist may expose a different PGS stream order from the scanned metadata.
                parts.queryItems = query.filter {
                    let key = $0.name.lowercased()
                    return key != "subtitlestreamindex" && key != "subtitlemethod"
                } + [URLQueryItem(name: "SubtitleStreamIndex", value: "-1")]
                guard let withoutBurnIn = parts.url else { throw JellyfinError.unsafeStream }
                return (withoutBurnIn, "Transcode")
            }
            return (result, "Transcode")
        }
        throw JellyfinError.noSource
    }

    func imageURL(item: String, type: String, tag: String, width: Int) -> URL {
        url("Items/\(item)/Images/\(type)", ["tag": tag, "maxWidth": "\(width)", "quality": "85"])
    }

    func artwork(at url: URL) async throws -> Data {
        guard url.host == address.host, url.scheme == address.scheme, url.port == address.port else {
            throw JellyfinError.unsafeStream
        }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        let session = await selectedHTTPSRoute?.session ?? Self.transport
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    struct SubtitleFormat: Equatable {
        let serverExtension: String
        let fileExtension: String

        init(codec: String?) {
            let codec = codec?.lowercased() ?? ""
            switch codec {
            case "pgssub", "hdmv_pgs_subtitle", "pgs", "sup":
                serverExtension = "pgssub"
                fileExtension = "sup"
            case "vobsub", "dvdsub", "dvd_subtitle", "idx":
                serverExtension = "vobsub"
                fileExtension = "mks"
            case "ass", "ssa":
                serverExtension = codec
                fileExtension = serverExtension
            case "vtt", "webvtt":
                serverExtension = "vtt"
                fileExtension = "vtt"
            default:
                serverExtension = "srt"
                fileExtension = "srt"
            }
        }
    }

    func subtitleURL(item: String, source: String, index: Int, codec: String?) -> URL {
        let format = SubtitleFormat(codec: codec)
        return url("Videos/\(item)/\(source)/Subtitles/\(index)/0/Stream.\(format.serverExtension)", [:])
    }

    func downloadSubtitle(item: String, source: String, track: MediaSource.Stream, route: HTTPSRoute?) async throws -> URL {
        let format = SubtitleFormat(codec: track.codec)
        let endpoint = subtitleURL(item: item, source: source, index: track.index, codec: track.codec)
        let isBitmap = format.fileExtension == "sup" || format.fileExtension == "mks"
        var request = URLRequest(url: endpoint, timeoutInterval: isBitmap ? 420 : 60)
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        let session = await selectedHTTPSRoute?.session ?? route?.session ?? Self.transport
        let (temporaryFile, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: temporaryFile) }
        try Task.checkCancellation()
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw JellyfinError.response(status) }
        let size = try temporaryFile.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0 else { throw URLError(.zeroByteResource) }
        let localFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("vesper-subtitle-\(UUID().uuidString)")
            .appendingPathExtension(format.fileExtension)
        try FileManager.default.moveItem(at: temporaryFile, to: localFile)
        let normalized = try SubtitleTranscoder.normalize(localFile)
        if normalized != localFile { try? FileManager.default.removeItem(at: localFile) }
        return normalized
    }

    func report(_ action: String, _ report: PlaybackReport) async throws {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .custom { path in
            guard let last = path.last else { return JellyfinCodingKey(stringValue: "") }
            let key = last.stringValue
            return JellyfinCodingKey(stringValue: key.prefix(1).uppercased() + key.dropFirst())
        }
        _ = try await request("Sessions/Playing\(action)", method: "POST", body: encoder.encode(report))
    }
}

private struct JellyfinCodingKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

/// Short-TTL in-memory cache preventing duplicate `Items/{id}/PlaybackInfo` POST roundtrips
/// when the user clicks Play right after viewing a Detail page or switching episodes.
actor PlaybackInfoCache {
    static let shared = PlaybackInfoCache()
    static let defaultTTL: TimeInterval = 45

    struct Key: Hashable, Sendable {
        let server: String
        let userID: String
        let itemID: String
        let policy: PlaybackPolicy
        let sourceID: String?
    }

    private struct Entry {
        let info: PlaybackInfo
        let storedAt: Date
    }

    private var entries: [Key: Entry] = [:]
    private let maxEntries: Int

    init(maxEntries: Int = 24) {
        self.maxEntries = maxEntries
    }

    func get(_ key: Key, now: Date = Date(), ttl: TimeInterval = PlaybackInfoCache.defaultTTL) -> PlaybackInfo? {
        guard let entry = entries[key] else { return nil }
        guard now.timeIntervalSince(entry.storedAt) <= ttl else {
            entries.removeValue(forKey: key)
            return nil
        }
        return entry.info
    }

    func set(_ info: PlaybackInfo, for key: Key, now: Date = Date()) {
        entries[key] = Entry(info: info, storedAt: now)
        if entries.count > maxEntries {
            let overflow = entries.count - maxEntries
            let oldestKeys = entries
                .sorted { $0.value.storedAt < $1.value.storedAt }
                .prefix(overflow)
                .map(\.key)
            for oldKey in oldestKeys {
                entries.removeValue(forKey: oldKey)
            }
        }
    }

    func invalidateAll() {
        entries.removeAll()
    }

    func invalidate(server: String, userID: String) {
        entries = entries.filter { $0.key.server != server || $0.key.userID != userID }
    }
}

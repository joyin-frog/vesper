import Foundation
import Observation

@MainActor @Observable
final class OnlineSubtitleSearch {
    var keyword = ""
    var languages = "zh-cn,zh-tw,en"
    var results: [OpenSubtitle] = []
    var busy = false
    var message: String?
    var needsKey = false
    var downloadingID: Int?
    var downloadedTitle: String?
    @ObservationIgnored var task: Task<Void, Never>?
    @ObservationIgnored var generation = UUID()

    func cancel() {
        task?.cancel()
        task = nil
        generation = UUID()
        busy = false
        downloadingID = nil
        message = "已取消字幕请求。"
    }

    func reset() {
        task?.cancel()
        task = nil
        generation = UUID()
        results = []
        keyword = ""
        busy = false
        message = nil
        needsKey = false
        downloadingID = nil
        downloadedTitle = nil
    }

    func search(request: PlaybackSession.Request, movieHash: String? = nil) {
        task?.cancel()
        generation = UUID()
        let currentGen = generation
        let manualKeyword = keyword
        let selectedLanguages = languages
        busy = true
        needsKey = false
        downloadedTitle = nil
        message = "正在搜索 OpenSubtitles…"
        results = []
        task = Task { [weak self] in
            guard let self else { return }
            defer { if generation == currentGen { busy = false } }
            do {
                let key = await OpenSubtitlesCredentials.readAPIKey() ?? ""
                guard !key.isEmpty else { throw OpenSubtitlesError.missingKey }
                try Task.checkCancellation()
                var seriesItem: JellyfinItem? = nil
                if request.item?.type == "Episode",
                   let seriesID = request.item?.seriesId,
                   let client = request.client {
                    seriesItem = try? await client.item(id: seriesID)
                }
                let resolvedHash: String?
                if let movieHash {
                    resolvedHash = movieHash
                } else if request.item == nil && request.url.isFileURL {
                    let fileURL = request.url
                    resolvedHash = await Task.detached(priority: .utility) { try? OpenSubtitlesHash.compute(fileURL) }.value
                } else {
                    resolvedHash = nil
                }
                try Task.checkCancellation()
                let client = OpenSubtitlesClient(apiKey: key)
                let query = OpenSubtitlesQuery.media(
                    item: request.item,
                    series: seriesItem,
                    filename: request.url.deletingPathExtension().lastPathComponent,
                    movieHash: resolvedHash,
                    keyword: manualKeyword,
                    languages: selectedLanguages
                )
                let found = try await client.search(query)
                guard generation == currentGen, !Task.isCancelled else { return }
                results = found
                needsKey = false
                message = found.isEmpty ? "未找到匹配字幕，可尝试输入英文原名关键词或切换语言。" : nil
            } catch {
                guard generation == currentGen, !Task.isCancelled else { return }
                needsKey = (error as? OpenSubtitlesError) == .missingKey
                message = error.localizedDescription
            }
        }
    }

    func search(item: JellyfinItem, series: JellyfinItem? = nil) {
        task?.cancel()
        generation = UUID()
        let currentGen = generation
        let manualKeyword = keyword
        let selectedLanguages = languages
        busy = true
        needsKey = false
        downloadedTitle = nil
        message = "正在搜索 OpenSubtitles…"
        results = []
        task = Task { [weak self] in
            guard let self else { return }
            defer { if generation == currentGen { busy = false } }
            do {
                let key = await OpenSubtitlesCredentials.readAPIKey() ?? ""
                guard !key.isEmpty else { throw OpenSubtitlesError.missingKey }
                try Task.checkCancellation()
                let client = OpenSubtitlesClient(apiKey: key)
                let query = OpenSubtitlesQuery.media(
                    item: item,
                    series: series,
                    keyword: manualKeyword,
                    languages: selectedLanguages
                )
                let found = try await client.search(query)
                guard generation == currentGen, !Task.isCancelled else { return }
                results = found
                needsKey = false
                message = found.isEmpty ? "未找到匹配字幕，可尝试输入英文原名关键词或切换语言。" : nil
            } catch {
                guard generation == currentGen, !Task.isCancelled else { return }
                needsKey = (error as? OpenSubtitlesError) == .missingKey
                message = error.localizedDescription
            }
        }
    }

    func download(
        _ subtitle: OpenSubtitle,
        scope: SubtitleCacheScope,
        cache: SubtitleCache = .shared,
        onSaved: ((SubtitleCache.Cached) -> Void)? = nil
    ) {
        guard !busy else { return }
        task?.cancel()
        generation = UUID()
        let currentGen = generation
        busy = true
        downloadingID = subtitle.id
        message = "正在下载并转码字幕…"
        task = Task { [weak self] in
            guard let self else { return }
            defer {
                if generation == currentGen {
                    busy = false
                    downloadingID = nil
                }
            }
            do {
                let key = await OpenSubtitlesCredentials.readAPIKey() ?? ""
                guard !key.isEmpty else { throw OpenSubtitlesError.missingKey }
                try Task.checkCancellation()
                let client = OpenSubtitlesClient(apiKey: key)
                let data = try await client.download(subtitle)
                guard generation == currentGen, !Task.isCancelled else { return }
                let cached = try await cache.save(
                    data,
                    extension: URL(fileURLWithPath: subtitle.filename).pathExtension,
                    title: subtitle.title,
                    language: subtitle.language,
                    remoteID: subtitle.id,
                    scope: scope
                )
                guard generation == currentGen, !Task.isCancelled else { return }
                downloadedTitle = subtitle.title
                message = "已保存字幕，播放时将自动加载。"
                onSaved?(cached)
            } catch {
                guard generation == currentGen, !Task.isCancelled else { return }
                needsKey = (error as? OpenSubtitlesError) == .missingKey
                message = error.localizedDescription
            }
        }
    }
}

extension PlaybackSession {
    func subtitleIdentity(for request: Request) async -> (SubtitleCacheScope, String?)? {
        if let server = request.serverID, let user = request.client?.userID, let item = request.item {
            return (.remote(server: server, user: user, item: item.id), nil)
        }
        guard request.url.isFileURL else { return nil }
        let url = request.url
        let hash = await Task.detached(priority: .utility) { try? OpenSubtitlesHash.compute(url) }.value
        if let hash { return (.local(hash: hash), hash) }
        let digest = await Task.detached(priority: .utility) { () -> String? in
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count < 131_072 else { return nil }
            return SubtitleCacheScope.local(hash: data.base64EncodedString()).key
        }.value
        return digest.map { (.local(hash: $0), nil) }
    }

    func restoreCachedSubtitle(_ request: Request) {
        let token = currentID
        cachedSubtitleTask?.cancel()
        cachedSubtitleTask = Task { [weak self] in
            guard let self, let (scope, _) = await subtitleIdentity(for: request) else { return }
            let items = await subtitleCache.all(scope: scope)
            let active = await subtitleCache.selected(scope: scope)
            guard !items.isEmpty else { return }
            while currentID == token, !videoReady, failure == nil, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard currentID == token, !Task.isCancelled, failure == nil else { return }
            for entry in items where entry.file != active?.file {
                surface.selectExternalSubtitle(path: entry.url.path, title: entry.title, language: entry.language, select: false) { _ in }
            }
            if let active, !manualSubtitleSelection {
                mountCachedSubtitle(active)
            } else if let active {
                surface.selectExternalSubtitle(path: active.url.path, title: active.title, language: active.language, select: false) { _ in }
            }
        }
    }

    func mountCachedSubtitle(_ cached: SubtitleCache.Cached) {
        cancelSubtitleSelection()
        manualSubtitleSelection = true
        let selection = subtitleSelectionID
        surface.selectExternalSubtitle(path: cached.url.path, title: cached.title, language: cached.language, select: true) { [weak self] success in
            Task { @MainActor in
                guard let self, self.subtitleSelectionID == selection else { return }
                self.subtitleNotice = success ? nil : "无法挂载已下载的字幕。"
            }
        }
    }

    func removeCachedSubtitle(_ cached: SubtitleCache.Cached, scope: SubtitleCacheScope) async {
        surface.removeExternalSubtitle(path: cached.url.path)
        await subtitleCache.remove(scope: scope, file: cached.file)
    }
}

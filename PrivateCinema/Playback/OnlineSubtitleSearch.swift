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
        message = "正在搜索字幕源…"
        results = []
        task = Task { [weak self] in
            guard let self else { return }
            defer { if generation == currentGen { busy = false } }
            do {
                async let osKeyTask = OpenSubtitlesCredentials.readAPIKey()
                async let assrtTokenTask = AssrtCredentials.readToken()
                let osKey = (await osKeyTask ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let assrtToken = (await assrtTokenTask ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !osKey.isEmpty || !assrtToken.isEmpty else { throw OpenSubtitlesError.missingKey }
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

                let releaseHint = SubtitleCandidateScorer.ReleaseHint.detect(
                    from: request.source,
                    fallbackName: request.url.deletingPathExtension().lastPathComponent
                )
                let wantsChinese = selectedLanguages.lowercased().contains("zh") || selectedLanguages.isEmpty
                let assrtQueryText: String = {
                    let trimmed = manualKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { return trimmed }
                    if let item = request.item {
                        return SubtitleCandidateScorer.buildSearchQuery(for: item, series: seriesItem)
                    }
                    return TMDBQueryNormalizer.normalize(
                        title: request.url.deletingPathExtension().lastPathComponent,
                        year: nil
                    ).query
                }()

                var assrtItems: [OpenSubtitle] = []
                var osItems: [OpenSubtitle] = []
                var firstError: Error?

                async let assrtFetch: Result<[OpenSubtitle], Error> = {
                    guard !assrtToken.isEmpty, wantsChinese, !assrtQueryText.isEmpty,
                          let assrtClient = try? AssrtClient(token: assrtToken) else {
                        return .success([])
                    }
                    do {
                        let raw = try await assrtClient.search(query: assrtQueryText, limit: 15)
                        let ranked = SubtitleCandidateScorer.rankAssrt(raw, preferredLanguage: "chi", releaseHint: releaseHint)
                        return .success(ranked.map { sub in
                            OpenSubtitle(
                                id: -abs(sub.id),
                                title: sub.displayTitle,
                                language: sub.languages.isEmpty ? "zh" : sub.languages.joined(separator: "/"),
                                filename: sub.filename ?? sub.displayTitle,
                                provider: .assrt
                            )
                        })
                    } catch {
                        return .failure(error)
                    }
                }()

                async let osFetch: Result<[OpenSubtitle], Error> = {
                    guard !osKey.isEmpty else { return .success([]) }
                    do {
                        let client = OpenSubtitlesClient(apiKey: osKey)
                        let query = OpenSubtitlesQuery.media(
                            item: request.item,
                            series: seriesItem,
                            filename: request.url.deletingPathExtension().lastPathComponent,
                            movieHash: resolvedHash,
                            keyword: manualKeyword,
                            languages: selectedLanguages
                        )
                        let found = try await client.search(query)
                        let ranked = SubtitleCandidateScorer.rankOpenSubtitles(
                            found,
                            preferredLanguage: selectedLanguages,
                            releaseHint: releaseHint
                        )
                        return .success(ranked)
                    } catch {
                        return .failure(error)
                    }
                }()

                switch await assrtFetch {
                case .success(let list): assrtItems = list
                case .failure(let err): firstError = firstError ?? err
                }
                switch await osFetch {
                case .success(let list): osItems = list
                case .failure(let err): firstError = firstError ?? err
                }

                guard generation == currentGen, !Task.isCancelled else { return }
                let combined = wantsChinese ? (assrtItems + osItems) : (osItems + assrtItems)
                if combined.isEmpty, let firstError {
                    throw firstError
                }
                results = combined
                needsKey = false
                message = combined.isEmpty ? "未找到匹配字幕，可尝试输入英文原名关键词或切换语言。" : nil
            } catch {
                guard generation == currentGen, !Task.isCancelled else { return }
                needsKey = (error as? OpenSubtitlesError) == .missingKey || (error as? AssrtError) == .missingToken
                message = needsKey
                    ? "请先在「设置 → 媒体」填写伪射手 Token 或 OpenSubtitles API Key。"
                    : error.localizedDescription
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
                let data: Data
                let fileExtension: String
                let displayTitle: String
                let resolvedLang: String?

                switch subtitle.provider {
                case .assrt:
                    let token = await AssrtCredentials.readToken() ?? ""
                    let assrt = try AssrtClient(token: token)
                    try Task.checkCancellation()
                    guard let detail = try await assrt.detail(id: abs(subtitle.id)) else {
                        throw AssrtError.invalidResponse
                    }
                    let downloaded = try await assrt.downloadBestSubtitle(from: detail, preferredLanguage: "chi")
                    data = downloaded.data
                    fileExtension = downloaded.ext
                    displayTitle = "[伪射手] \(detail.displayTitle)"
                    resolvedLang = "chi"
                case .openSubtitles:
                    let key = await OpenSubtitlesCredentials.readAPIKey() ?? ""
                    guard !key.isEmpty else { throw OpenSubtitlesError.missingKey }
                    try Task.checkCancellation()
                    let client = OpenSubtitlesClient(apiKey: key)
                    data = try await client.download(subtitle)
                    fileExtension = URL(fileURLWithPath: subtitle.filename).pathExtension
                    displayTitle = subtitle.title
                    resolvedLang = subtitle.language
                }
                guard generation == currentGen, !Task.isCancelled else { return }
                let cached = try await cache.save(
                    data,
                    extension: fileExtension,
                    title: displayTitle,
                    language: resolvedLang,
                    remoteID: subtitle.id,
                    scope: scope
                )
                guard generation == currentGen, !Task.isCancelled else { return }
                downloadedTitle = displayTitle
                message = "已保存字幕，播放时将自动加载。"
                onSaved?(cached)
            } catch {
                guard generation == currentGen, !Task.isCancelled else { return }
                needsKey = (error as? OpenSubtitlesError) == .missingKey || (error as? AssrtError) == .missingToken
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
            for entry in items where entry.file != active?.file && !entry.title.hasPrefix("[自动英文]") {
                surface.selectExternalSubtitle(path: entry.url.path, title: entry.title, language: entry.language, select: false) { _ in }
            }
            if let active, !active.title.hasPrefix("[自动英文]") {
                let savedPref = savedTrackPreference(for: request)
                let prefExplicitlyChoseOtherTrack: Bool = {
                    guard let savedPref else { return false }
                    if savedPref.subtitleDisabled { return true }
                    guard let savedTitle = savedPref.subtitleTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !savedTitle.isEmpty else {
                        return savedPref.subtitleTrackID != nil
                    }
                    return savedTitle.caseInsensitiveCompare(active.title) != .orderedSame
                }()
                let alreadyInSmartBilingual = activeMergedBilingualPath != nil || smartSubtitleStatus == .smartBilingual

                if !manualSubtitleSelection && !prefExplicitlyChoseOtherTrack && !alreadyInSmartBilingual {
                    mountCachedSubtitle(active, rememberForMedia: false)
                } else {
                    surface.selectExternalSubtitle(path: active.url.path, title: active.title, language: active.language, select: false) { [weak self] _ in
                        Task { @MainActor in
                            guard let self, self.currentID == token else { return }
                            // If the user explicitly remembered a cached subtitle as secondary, re-match once mounted.
                            if self.secondarySubtitleID == nil,
                               let savedPref,
                               !savedPref.secondarySubtitleDisabled,
                               let secTitle = savedPref.secondarySubtitleTitle,
                               secTitle.caseInsensitiveCompare(active.title) == .orderedSame {
                                self.poll()
                            }
                        }
                    }
                }
            }
        }
    }

    func mountCachedSubtitle(_ cached: SubtitleCache.Cached, rememberForMedia: Bool = true) {
        cancelSubtitleSelection()
        resetSubtitleDelaySilently()
        surface.dispatchCommand(["set", "secondary-sid", "no"])
        if activeMergedBilingualPath != nil {
            removeMergedBilingualTrackFromMPV()
            applySubtitleScaleSettings()
        }
        if rememberForMedia {
            manualSubtitleSelection = true
        }
        let selection = subtitleSelectionID
        let savedSecondaryID = secondarySubtitleID
        surface.selectExternalSubtitle(path: cached.url.path, title: cached.title, language: cached.language, select: true) { [weak self] success in
            Task { @MainActor in
                guard let self, self.subtitleSelectionID == selection else { return }
                self.subtitleNotice = success ? nil : "无法挂载已下载的字幕。"
                if success {
                    if rememberForMedia {
                        self.rememberSubtitle(
                            TrackSelector.SubtitleCandidate(
                                id: "",
                                title: cached.title,
                                language: cached.language,
                                codec: cached.url.pathExtension.lowercased(),
                                isDefault: false,
                                isForced: false,
                                isSDH: false,
                                isExternal: true
                            ),
                            disabled: false
                        )
                    }
                    if let matched = self.rawMPVTracks.first(where: { $0.externalFilename == cached.url.path }) {
                        self.primarySubtitleID = matched.id
                        if savedSecondaryID != nil, self.secondarySubtitleID != nil {
                            self.syncBilingualPipeline()
                        } else if !rememberForMedia && self.autoBilingualSubtitles {
                            self.runSmartSubtitleEngineIfNeeded(primaryID: matched.id)
                        }
                    } else {
                        self.primarySubtitleID = "external:\(cached.url.path)"
                        self.poll()
                    }
                    self.scheduleAutoAlignForExternalSubtitle(
                        fileURL: cached.url,
                        title: cached.title,
                        language: cached.language
                    )
                }
            }
        }
    }

    func removeCachedSubtitle(_ cached: SubtitleCache.Cached, scope: SubtitleCacheScope) async {
        surface.removeExternalSubtitle(path: cached.url.path)
        await subtitleCache.remove(scope: scope, file: cached.file)
    }
}

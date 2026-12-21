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
    @ObservationIgnored private var candidatesByID: [Int: SubtitleSearchCandidate] = [:]
    @ObservationIgnored private let aggregator: SubtitleAggregator

    init(aggregator: SubtitleAggregator = .shared) {
        self.aggregator = aggregator
    }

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
        candidatesByID = [:]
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
        candidatesByID = [:]
        task = Task { [weak self] in
            guard let self else { return }
            defer { if generation == currentGen { busy = false } }
            do {
                let configuredKinds = await Self.resolveConfiguredKinds(aggregator: aggregator)
                guard !configuredKinds.isEmpty else { throw ProviderError.unconfigured }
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
                let searchRequest = SubtitleSearchRequest(
                    item: request.item,
                    series: seriesItem,
                    filename: request.url.deletingPathExtension().lastPathComponent,
                    movieHash: resolvedHash,
                    keyword: manualKeyword,
                    languages: selectedLanguages,
                    preferredLanguage: selectedLanguages.lowercased().contains("zh") || selectedLanguages.isEmpty ? "chi" : selectedLanguages,
                    releaseHint: releaseHint,
                    requireStrongReleaseMatch: false,
                    englishCompanionOnly: false
                )
                let aggregated = await aggregator.searchAll(request: searchRequest, configuredKinds: configuredKinds)
                guard generation == currentGen, !Task.isCancelled else { return }

                if aggregated.candidates.isEmpty, let firstError = aggregated.firstError {
                    throw firstError
                }
                var map: [Int: SubtitleSearchCandidate] = [:]
                let mapped = aggregated.candidates.map { candidate -> OpenSubtitle in
                    let display = candidate.openSubtitleRepresentation
                    map[display.id] = candidate
                    return display
                }
                candidatesByID = map
                results = mapped
                needsKey = false
                message = mapped.isEmpty ? "未找到匹配字幕，可尝试输入英文原名关键词或切换语言。" : nil
            } catch {
                guard generation == currentGen, !Task.isCancelled else { return }
                let missing = (error as? ProviderError) == .unconfigured
                    || (error as? OpenSubtitlesError) == .missingKey
                    || (error as? AssrtError) == .missingToken
                needsKey = missing
                message = missing
                    ? "请先在「设置 → 媒体」填写伪射手 Token、OpenSubtitles API Key，或开启内置公共源。"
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
        message = "正在搜索字幕源…"
        results = []
        candidatesByID = [:]
        task = Task { [weak self] in
            guard let self else { return }
            defer { if generation == currentGen { busy = false } }
            do {
                let configuredKinds = await Self.resolveConfiguredKinds(aggregator: aggregator)
                guard !configuredKinds.isEmpty else { throw ProviderError.unconfigured }
                try Task.checkCancellation()

                let searchRequest = SubtitleSearchRequest(
                    item: item,
                    series: series,
                    keyword: manualKeyword,
                    languages: selectedLanguages,
                    preferredLanguage: selectedLanguages.lowercased().contains("zh") || selectedLanguages.isEmpty ? "chi" : selectedLanguages
                )
                let aggregated = await aggregator.searchAll(request: searchRequest, configuredKinds: configuredKinds)
                guard generation == currentGen, !Task.isCancelled else { return }

                if aggregated.candidates.isEmpty, let firstError = aggregated.firstError {
                    throw firstError
                }
                var map: [Int: SubtitleSearchCandidate] = [:]
                let mapped = aggregated.candidates.map { candidate -> OpenSubtitle in
                    let display = candidate.openSubtitleRepresentation
                    map[display.id] = candidate
                    return display
                }
                candidatesByID = map
                results = mapped
                needsKey = false
                message = mapped.isEmpty ? "未找到匹配字幕，可尝试输入英文原名关键词或切换语言。" : nil
            } catch {
                guard generation == currentGen, !Task.isCancelled else { return }
                let missing = (error as? ProviderError) == .unconfigured
                needsKey = missing
                message = missing
                    ? "请先在「设置 → 媒体」填写伪射手 Token、OpenSubtitles API Key，或开启内置公共源。"
                    : error.localizedDescription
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
        let resolvedCandidate = candidatesByID[subtitle.id] ?? SubtitleSearchCandidate(
            id: "\(subtitle.provider.rawValue):\(abs(subtitle.id))",
            providerID: subtitle.provider.rawValue,
            providerKind: subtitle.provider,
            remoteID: abs(subtitle.id),
            title: subtitle.title,
            language: subtitle.language,
            filename: subtitle.filename,
            score: 0,
            isStrongReleaseMatch: false
        )
        task = Task { [weak self] in
            guard let self else { return }
            defer {
                if generation == currentGen {
                    busy = false
                    downloadingID = nil
                }
            }
            do {
                let result = await aggregator.downloadCandidate(resolvedCandidate, preferredLanguage: "chi")
                guard generation == currentGen, !Task.isCancelled else { return }
                switch result {
                case .hit(let payload):
                    let cached = try await cache.save(
                        payload.data,
                        extension: payload.fileExtension,
                        title: payload.title,
                        language: payload.language,
                        remoteID: payload.remoteID,
                        scope: scope
                    )
                    guard generation == currentGen, !Task.isCancelled else { return }
                    downloadedTitle = payload.title
                    message = "已保存字幕，播放时将自动加载。"
                    onSaved?(cached)
                case .miss:
                    throw ProviderError.invalidOutput
                case .failure(let error):
                    throw error
                }
            } catch {
                guard generation == currentGen, !Task.isCancelled else { return }
                needsKey = (error as? ProviderError) == .unconfigured
                    || (error as? OpenSubtitlesError) == .missingKey
                    || (error as? AssrtError) == .missingToken
                message = error.localizedDescription
            }
        }
    }

    private static func resolveConfiguredKinds(aggregator: SubtitleAggregator) async -> Set<SubtitleProviderKind> {
        async let osKeyTask = OpenSubtitlesCredentials.readAPIKey()
        async let assrtTokenTask = AssrtCredentials.readToken()
        async let builtinEnabledTask = aggregator.isProviderEnabled(.builtinPublic)
        let osKey = (await osKeyTask ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let assrtToken = (await assrtTokenTask ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let builtinEnabled = await builtinEnabledTask
        var kinds: Set<SubtitleProviderKind> = []
        if !assrtToken.isEmpty { kinds.insert(.assrt) }
        if !osKey.isEmpty { kinds.insert(.openSubtitles) }
        if builtinEnabled { kinds.insert(.builtinPublic) }
        return kinds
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

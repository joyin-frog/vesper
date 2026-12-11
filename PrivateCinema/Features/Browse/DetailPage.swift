import AppKit
import SwiftUI

struct DetailPage: View {
    @ObservedObject var store: VesperStore
    let initial: JellyfinItem
    var refreshToken: UUID = UUID()
    let play: (JellyfinItem, String?, Bool) -> Void
    var show: ((JellyfinItem) -> Void)? = nil
    var showPerson: ((JellyfinItem.Person) -> Void)? = nil
    @StateObject private var model = DetailModel()
    @StateObject private var castShelfController = HorizontalShelfController()
    @StateObject private var similarShelfController = HorizontalShelfController()

    private var item: JellyfinItem { model.item ?? initial }
    private var primaryPlayTarget: JellyfinItem {
        item.isSeries ? (model.selectedEpisode ?? model.nextUpEpisode ?? item) : item
    }
    private var selectedSourceID: String? {
        model.sourceID.isEmpty ? nil : model.sourceID
    }
    private var activeSource: MediaSource? {
        model.sources.first(where: { $0.id == model.sourceID }) ?? model.sources.first
    }
    private var canPlay: Bool {
        store.client != nil || store.demo
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                header
                VStack(alignment: .leading, spacing: 26) {
                    if !canPlay {
                        offlineBanner
                    }
                    if let error = model.error {
                        Label(error, systemImage: "exclamationmark.circle")
                            .foregroundStyle(Cinema.amber)
                            .font(.callout)
                    }
                    if item.isSeries {
                        episodeSection
                    }
                    if let overview = item.overview, overview.count > 72 {
                        overviewSection(overview)
                    }
                    if let people = item.people, !people.isEmpty {
                        let uniquePeople = Self.deduplicatedPeople(people, limit: 24)
                        if !uniquePeople.isEmpty {
                            castSection(uniquePeople)
                        }
                    }
                    if !model.similar.isEmpty {
                        similarSection(model.similar)
                    }
                }
                .padding(.horizontal, Cinema.sidePadding)
            }
            .padding(.bottom, 100)
            .background(alignment: .top) {
                BrowseScrollOffsetReader(coordinateSpaceName: "detailScroll")
            }
        }
        .coordinateSpace(name: "detailScroll")
        .scrollIndicators(.hidden)
        .task(id: initial.id) { await load(preserveSelection: false) }
        .onChange(of: refreshToken) { _, _ in
            Task { await load(preserveSelection: true) }
        }
        .task(id: model.seasonID) { await loadEpisodes() }
        .task(id: model.selectedEpisode?.id) { await loadSelectedEpisodeSources() }
    }

    // MARK: - Full-Bleed Obsidian Ambient Header

    private var header: some View {
        let isWatched = item.userData?.played == true
        let isFavorite = item.userData?.isFavorite == true
        let canResume = primaryPlayTarget.progress > 0 && primaryPlayTarget.userData?.played != true

        return ZStack(alignment: .bottomLeading) {
            MediaArtwork(item: item, client: store.client, cacheServerAddress: store.cacheServerAddress, wide: true)
            LinearGradient(
                colors: [Cinema.background.opacity(0.95), Cinema.background.opacity(0.60), .clear],
                startPoint: .leading,
                endPoint: .trailing
            )
            LinearGradient(
                colors: [.black.opacity(0.28), Cinema.background.opacity(0.32), Cinema.background],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 11) {
                if hasLogo {
                    MediaLogo(item: item, client: store.client)
                    Text(item.title)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Cinema.text)
                        .lineLimit(1)
                } else {
                    if let original = item.originalTitle, !original.isEmpty, original != item.title {
                        Text(original.uppercased())
                            .font(.system(size: 11, weight: .medium))
                            .tracking(2.2)
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                    }
                    Text(item.title)
                        .font(.system(size: 34, weight: .bold))
                        .foregroundStyle(Cinema.text)
                        .lineLimit(2)
                }

                metadataRow

                if let tagline = item.taglines?.first, !tagline.isEmpty {
                    Text("“\(tagline)”")
                        .font(.system(size: 12, weight: .regular))
                        .italic()
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(1)
                }

                if let overview = item.overview, !overview.isEmpty {
                    Text(overview)
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.74))
                        .lineLimit(2)
                        .frame(maxWidth: 580, alignment: .leading)
                }

                HStack(spacing: 10) {
                    Button {
                        play(primaryPlayTarget, selectedSourceID, false)
                    } label: {
                        Label(primaryPlayLabel(canResume: canResume), systemImage: "play.fill")
                    }
                    .buttonStyle(CinemaButtonStyle(primary: true))
                    .disabled(!canPlay)

                    if primaryPlayTarget.progress > 0 {
                        Button {
                            play(primaryPlayTarget, selectedSourceID, true)
                        } label: {
                            Label("从头播放", systemImage: "arrow.counterclockwise")
                        }
                        .buttonStyle(CinemaButtonStyle())
                        .disabled(!canPlay)
                    }

                    Button {
                        Task { model.item = await store.mark(item, favorite: !isFavorite) ?? item }
                    } label: {
                        Label(isFavorite ? "已收藏" : "收藏", systemImage: isFavorite ? "heart.fill" : "heart")
                    }
                    .buttonStyle(CinemaButtonStyle())
                    .disabled(!canPlay)

                    Button {
                        Task { model.item = await store.mark(item, watched: !isWatched) ?? item }
                    } label: {
                        Label(isWatched ? "已观看" : "标为已看", systemImage: isWatched ? "checkmark" : "eye")
                    }
                    .buttonStyle(CinemaButtonStyle())
                    .focusEffectDisabled()
                    .disabled(!canPlay)

                    if !model.sources.isEmpty {
                        Button {
                            model.showingSpecs.toggle()
                        } label: {
                            Label(model.sources.count > 1 ? "片源与规格" : "规格", systemImage: "info.circle")
                        }
                        .buttonStyle(CinemaButtonStyle())
                        .focusEffectDisabled()
                        .help("查看片源与媒体规格")
                        .popover(isPresented: $model.showingSpecs, arrowEdge: .bottom) {
                            mediaSpecsPopover
                        }
                    }
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, Cinema.sidePadding)
            .padding(.top, 64)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: item.isSeries ? 335 : 385)
        .clipped()
    }

    private var hasLogo: Bool {
        guard store.client != nil else { return false }
        return item.imageTags?["Logo"] != nil || (item.parentLogoItemId != nil && item.parentLogoImageTag != nil)
    }

    private var metadataRow: some View {
        HStack(spacing: 8) {
            if let year = item.productionYear {
                Text(String(year))
                    .fontWeight(.medium)
                    .foregroundStyle(Cinema.text)
            }
            if let genres = item.genres?.prefix(2).joined(separator: " / "), !genres.isEmpty {
                metadataDot
                Text(genres)
            }
            if item.isSeries, !model.seasons.isEmpty {
                metadataDot
                Text("共 \(model.seasons.count) 季")
            } else if item.seconds > 0 {
                metadataDot
                Text(Self.formattedDuration(seconds: item.seconds))
            }
            if let rating = item.communityRating {
                metadataDot
                Text("评分 \(rating.formatted(.number.precision(.fractionLength(1))))")
            }
            if let officialRating = item.officialRating, !officialRating.isEmpty {
                Text(officialRating)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: Cinema.radiusXS))
                    .overlay {
                        RoundedRectangle(cornerRadius: Cinema.radiusXS)
                            .strokeBorder(.white.opacity(0.14), lineWidth: Cinema.hairlineWidth)
                    }
            }
        }
        .font(.system(size: 12).monospacedDigit())
        .foregroundStyle(.white.opacity(0.72))
    }

    private var metadataDot: some View {
        Text("·").foregroundStyle(.white.opacity(0.35))
    }

    private func primaryPlayLabel(canResume: Bool) -> String {
        if canResume {
            if item.isSeries, let code = Self.shortEpisodeCode(primaryPlayTarget) {
                return "继续观看 \(code)"
            }
            let pct = Int(primaryPlayTarget.progress * 100)
            return pct > 0 ? "继续观看 (\(pct)%)" : "继续观看"
        }
        if primaryPlayTarget.userData?.played == true {
            return "重新播放"
        }
        if item.isSeries, let code = Self.shortEpisodeCode(primaryPlayTarget) {
            return "播放 \(code)"
        }
        return "立即播放"
    }

    private var offlineBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
            Text("离线浏览模式 · 连接服务器后可播放或查看完整剧集、媒体规格与演职员。")
                .font(.system(size: 12))
                .foregroundStyle(Cinema.secondary)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .modifier(TonalPanel(radius: 12, color: Cinema.surface))
    }

    // MARK: - Series Season Switcher & Episode List

    private var episodeSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                if !model.seasons.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(model.seasons) { season in
                                let active = model.seasonID == season.id
                                Button {
                                    model.seasonID = season.id
                                } label: {
                                    Text(season.name)
                                        .font(.system(size: 12, weight: active ? .semibold : .medium))
                                        .foregroundStyle(active ? Cinema.background : .white.opacity(0.72))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 7)
                                        .background(active ? Color.white : Color.white.opacity(0.07), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .focusEffectDisabled()
                            }
                        }
                        .hideHorizontalScrollBar()
                    }
                    .scrollIndicators(.hidden)
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("季与剧集")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Cinema.text)
                }
                Spacer(minLength: 8)
                if !model.episodes.isEmpty {
                    Text("\(model.episodes.count) 集")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(1)
                }
            }

            if model.episodes.isEmpty {
                Text(model.loadingEpisodes ? "正在载入剧集……" : "本季暂无剧集")
                    .font(.system(size: 13))
                    .foregroundStyle(Cinema.secondary)
                    .padding(.vertical, 8)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(model.episodes) { episode in
                        EpisodeListRow(
                            episode: episode,
                            client: store.client,
                            isSelected: model.selectedEpisode?.id == episode.id,
                            isExpanded: model.expandedEpisodeID == episode.id,
                            isNextUp: model.nextUpEpisode?.id == episode.id,
                            canPlay: canPlay,
                            episodeCode: Self.shortEpisodeCode(episode),
                            expandedSpecLine: (model.expandedEpisodeID == episode.id && model.selectedEpisode?.id == episode.id)
                                ? activeSource.map(Self.compactSpecLine)
                                : nil,
                            onPlay: {
                                let source = (model.selectedEpisode?.id == episode.id) ? selectedSourceID : nil
                                model.selectedEpisode = episode
                                play(episode, source, false)
                            },
                            onRestart: {
                                let source = (model.selectedEpisode?.id == episode.id) ? selectedSourceID : nil
                                model.selectedEpisode = episode
                                play(episode, source, true)
                            },
                            onToggleExpand: {
                                model.selectedEpisode = episode
                                model.expandedEpisodeID = (model.expandedEpisodeID == episode.id) ? nil : episode.id
                            },
                            onToggleWatched: {
                                let isWatched = episode.userData?.played == true
                                Task {
                                    if let updated = await store.mark(episode, watched: !isWatched),
                                       let index = model.episodes.firstIndex(where: { $0.id == episode.id }) {
                                        model.episodes[index] = updated
                                        if model.selectedEpisode?.id == episode.id { model.selectedEpisode = updated }
                                        if !model.seasonID.isEmpty {
                                            await store.saveCachedEpisodes(model.episodes, seriesID: item.id, seasonID: model.seasonID)
                                        }
                                    }
                                }
                            }
                        )
                    }
                }
            }
        }
    }

    // MARK: - Multi-Version & Media Specs Popover (Progressive Disclosure)

    private var mediaSpecsPopover: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.sources.count > 1 {
                VStack(alignment: .leading, spacing: 8) {
                    Text("版本与片源")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.55))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            versionPill(title: "自动选择", tag: "")
                            ForEach(model.sources) { source in
                                versionPill(title: source.name ?? source.container?.uppercased() ?? "媒体源", tag: source.id)
                            }
                        }
                        .hideHorizontalScrollBar()
                    }
                    .scrollIndicators(.hidden)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Divider().overlay(.white.opacity(0.08))
            }

            if let source = activeSource {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(item.isSeries ? "当前剧集规格" : "媒体规格")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Cinema.text)
                        if let container = source.container, !container.isEmpty {
                            Text(container.uppercased())
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.60))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(.white.opacity(0.08), in: Capsule())
                        }
                        Spacer()
                    }

                    ScrollView {
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(source.mediaStreams ?? [], id: \.index) { stream in
                                let title = stream.displayTitle ?? stream.codec?.uppercased() ?? "–"
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Text(Self.streamTypeLabel(stream.type))
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.45))
                                        .frame(width: 28, alignment: .leading)
                                    Text(title)
                                        .font(.system(size: 12))
                                        .foregroundStyle(.white.opacity(0.88))
                                        .lineLimit(2)
                                    if let range = stream.videoRangeType,
                                       !range.isEmpty,
                                       stream.type == "Video",
                                       !title.localizedCaseInsensitiveContains(range) {
                                        Text(range)
                                            .font(.system(size: 10).monospacedDigit())
                                            .foregroundStyle(.white.opacity(0.55))
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .frame(maxHeight: 260)
                }
            }
        }
        .padding(16)
        .frame(width: 400)
        .background(Cinema.popover)
        .preferredColorScheme(.dark)
    }

    private func versionPill(title: String, tag: String) -> some View {
        let active = model.sourceID == tag
        return Button {
            model.sourceID = tag
        } label: {
            Text(title)
                .font(.system(size: 12, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Cinema.background : .white.opacity(0.75))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(active ? Color.white : Color.white.opacity(0.06), in: Capsule())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }

    // MARK: - Overview

    private func overviewSection(_ overview: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("剧情简介")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Cinema.text)
            Text(overview)
                .font(.system(size: 13))
                .foregroundStyle(Cinema.secondary)
                .lineSpacing(4)
                .textSelection(.enabled)
        }
    }

    // MARK: - Cast & Crew Strip

    private func castSection(_ people: [JellyfinItem.Person]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("演职员")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Cinema.text)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(people) { person in
                        PersonChipCard(
                            person: person,
                            subtitle: Self.personSubtitle(person),
                            client: store.client,
                            onSelect: showPerson.map { handler in { handler(person) } }
                        )
                    }
                }
                .padding(.vertical, 4)
                .hideHorizontalScrollBar(controller: castShelfController)
            }
            .scrollIndicators(.hidden)
            .fixedSize(horizontal: false, vertical: true)
            .shelfEdgeControls(
                controller: castShelfController,
                buttonOffsetY: -18,
                buttonSize: 34,
                edgeInset: 6
            )
        }
    }

    // MARK: - Similar Recommendations Strip

    private func similarSection(_ items: [JellyfinItem]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("相似推荐")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Cinema.text)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(items) { similar in
                        SimilarPosterCard(
                            item: similar,
                            client: store.client,
                            onSelect: { show?(similar) },
                            onPlay: { play(similar, nil, false) }
                        )
                    }
                }
                .padding(.vertical, 6)
                .hideHorizontalScrollBar(controller: similarShelfController)
            }
            .scrollIndicators(.hidden)
            .fixedSize(horizontal: false, vertical: true)
            .shelfEdgeControls(
                controller: similarShelfController,
                buttonOffsetY: -20,
                buttonSize: 40,
                edgeInset: 10
            )
        }
    }

    // MARK: - Loading & Helpers

    private func load(preserveSelection: Bool) async {
        if store.demo {
            if !preserveSelection {
                model.error = nil
                model.sources = []
                model.sourceID = ""
                model.seasons = []
                model.episodes = []
                model.selectedEpisode = nil
                model.nextUpEpisode = nil
                model.expandedEpisodeID = nil
            }
            model.item = initial
            model.similar = Array(
                store.shelves.flatMap(\.items)
                    .filter { $0.id != initial.id }
                    .prefix(8)
            )
            return
        }

        let targetID = (initial.type == "Episode" ? initial.seriesId : nil) ?? initial.id
        let cached = await store.cachedDetail(itemID: targetID)
        guard !Task.isCancelled else { return }

        if let cached {
            model.error = nil
            model.item = cached.item
            model.similar = cached.similar
            model.seasons = cached.seasons
            model.nextUpEpisode = cached.nextUp
            store.prefetchDetailArtwork(item: cached.item, similar: cached.similar)
            if cached.item.isSeries {
                let focusedEpisode = initial.type == "Episode" ? initial : cached.nextUp
                if !preserveSelection || model.seasonID.isEmpty {
                    model.preferredEpisodeID = focusedEpisode?.id
                    let targetSeason = Self.preferredSeasonID(seasons: cached.seasons, nextUp: focusedEpisode) ?? ""
                    if !targetSeason.isEmpty,
                       let cachedEps = await store.cachedEpisodes(seriesID: cached.item.id, seasonID: targetSeason),
                       !Task.isCancelled {
                        model.episodes = cachedEps.episodes
                        model.selectedEpisode = Self.preferredEpisode(
                            in: cachedEps.episodes,
                            preferredID: model.preferredEpisodeID
                        )
                    }
                    model.seasonID = targetSeason
                }
            } else if !preserveSelection {
                model.seasons = []
                model.episodes = []
                model.selectedEpisode = nil
                model.expandedEpisodeID = nil
            }
        } else if !preserveSelection {
            model.error = nil
            model.sources = []
            model.sourceID = ""
            model.seasons = []
            model.episodes = []
            model.selectedEpisode = nil
            model.nextUpEpisode = nil
            model.expandedEpisodeID = nil
            model.similar = []
            model.item = initial
        }

        guard let client = store.client else {
            if cached == nil { model.item = initial }
            return
        }

        // Fresh cached detail: avoid redundant metadata network requests on repeat navigation.
        if !preserveSelection, let cached, MetadataCache.isFresh(cached.cachedAt, ttl: MetadataCache.detailTTL) {
            if !cached.item.isSeries && model.sources.isEmpty {
                if let sources = try? await client.playbackInfo(item: cached.item.id, policy: store.policy).mediaSources,
                   !Task.isCancelled {
                    model.sources = sources
                }
            }
            return
        }

        do {
            async let itemTask = client.item(id: targetID)
            async let similarTask = try? client.similar(item: targetID)
            let (fresh, similarItems) = (try await itemTask, await similarTask ?? [])
            guard !Task.isCancelled else { return }
            model.error = nil
            model.item = fresh
            model.similar = similarItems
            store.prefetchDetailArtwork(item: fresh, similar: similarItems)

            if fresh.isSeries {
                async let seasonsTask = client.seasons(series: fresh.id)
                async let nextUpTask = try? client.nextUp(series: fresh.id).first
                let (seasons, nextUp) = (try await seasonsTask, await nextUpTask)
                guard !Task.isCancelled else { return }
                model.seasons = seasons
                model.nextUpEpisode = nextUp
                await store.saveCachedDetail(
                    MetadataCache.ItemDetailEntry(
                        item: fresh,
                        similar: similarItems,
                        seasons: seasons,
                        nextUp: nextUp,
                        cachedAt: Date()
                    ),
                    itemID: targetID
                )
                let focusedEpisode = initial.type == "Episode" ? initial : nextUp
                if !preserveSelection || model.seasonID.isEmpty {
                    model.preferredEpisodeID = focusedEpisode?.id
                    model.seasonID = Self.preferredSeasonID(seasons: seasons, nextUp: focusedEpisode) ?? ""
                } else {
                    await loadEpisodes(forceRefresh: true)
                }
            } else {
                await store.saveCachedDetail(
                    MetadataCache.ItemDetailEntry(
                        item: fresh,
                        similar: similarItems,
                        seasons: [],
                        nextUp: nil,
                        cachedAt: Date()
                    ),
                    itemID: targetID
                )
                let sources = try await client.playbackInfo(item: fresh.id, policy: store.policy).mediaSources ?? []
                guard !Task.isCancelled else { return }
                model.sources = sources
            }
        } catch {
            if !Task.isCancelled && cached == nil { model.error = error.localizedDescription }
        }
    }

    private func loadEpisodes(forceRefresh: Bool = false) async {
        guard !model.seasonID.isEmpty else { return }
        let season = model.seasonID
        let previouslySelectedID = model.selectedEpisode?.id

        let cached = await store.cachedEpisodes(seriesID: item.id, seasonID: season)
        guard model.seasonID == season, !Task.isCancelled else { return }
        if let cached {
            model.episodes = cached.episodes
            model.selectedEpisode = Self.preferredEpisode(
                in: cached.episodes,
                preferredID: model.preferredEpisodeID ?? previouslySelectedID
            )
            model.preferredEpisodeID = nil
            if !forceRefresh, MetadataCache.isFresh(cached.cachedAt, ttl: MetadataCache.episodesTTL) {
                return
            }
        }

        guard let client = store.client else { return }
        model.loadingEpisodes = model.episodes.isEmpty
        defer { if model.seasonID == season { model.loadingEpisodes = false } }
        do {
            let episodes = try await client.episodes(series: item.id, season: season)
            guard model.seasonID == season, !Task.isCancelled else { return }
            model.episodes = episodes
            model.selectedEpisode = Self.preferredEpisode(
                in: episodes,
                preferredID: model.preferredEpisodeID ?? previouslySelectedID
            )
            model.preferredEpisodeID = nil
            await store.saveCachedEpisodes(episodes, seriesID: item.id, seasonID: season)
        } catch {
            if !Task.isCancelled && cached == nil { model.error = error.localizedDescription }
        }
    }

    private func loadSelectedEpisodeSources() async {
        guard item.isSeries, let episode = model.selectedEpisode, let client = store.client else { return }
        model.sourceID = ""
        model.sources = []
        do {
            let sources = try await client.playbackInfo(item: episode.id, policy: store.policy).mediaSources ?? []
            guard !Task.isCancelled, model.selectedEpisode?.id == episode.id else { return }
            model.sources = sources
        } catch {
            if !Task.isCancelled, model.selectedEpisode?.id == episode.id { model.sources = [] }
        }
    }

    nonisolated static func preferredSeasonID(seasons: [JellyfinItem], nextUp: JellyfinItem?) -> String? {
        if let seasonID = nextUp?.seasonId, seasons.contains(where: { $0.id == seasonID }) {
            return seasonID
        }
        if let parentIndex = nextUp?.parentIndexNumber,
           let matched = seasons.first(where: { $0.indexNumber == parentIndex }) {
            return matched.id
        }
        if let firstRegular = seasons.first(where: { ($0.indexNumber ?? 1) > 0 }) {
            return firstRegular.id
        }
        return seasons.first?.id
    }

    static func preferredEpisode(in episodes: [JellyfinItem], preferredID: String?) -> JellyfinItem? {
        if let preferredID, let matched = episodes.first(where: { $0.id == preferredID }) {
            return matched
        }
        if let firstUnwatched = episodes.first(where: { $0.userData?.played != true }) {
            return firstUnwatched
        }
        return episodes.first
    }

    private static func shortEpisodeCode(_ episode: JellyfinItem) -> String? {
        if let season = episode.parentIndexNumber, let number = episode.indexNumber {
            return String(format: "S%dE%02d", season, number)
        }
        if let number = episode.indexNumber {
            return String(format: "E%02d", number)
        }
        return nil
    }

    private static func formattedDuration(seconds: Double) -> String {
        let totalMinutes = max(Int(seconds / 60), 1)
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours > 0 {
            return "\(hours) 小时 \(minutes) 分"
        }
        return "\(totalMinutes) 分钟"
    }

    private static func streamTypeLabel(_ type: String?) -> String {
        switch type {
        case "Video": "视频"
        case "Audio": "音轨"
        case "Subtitle": "字幕"
        default: type ?? "流"
        }
    }

    private static func compactSpecLine(for source: MediaSource) -> String {
        var parts: [String] = []
        if let container = source.container, !container.isEmpty {
            parts.append(container.uppercased())
        }
        if let video = source.mediaStreams?.first(where: { $0.type == "Video" }) {
            let label = video.displayTitle ?? video.codec?.uppercased() ?? ""
            if !label.isEmpty { parts.append(label) }
            if let range = video.videoRangeType, !range.isEmpty { parts.append(range) }
        }
        if let audio = source.mediaStreams?.first(where: { $0.type == "Audio" }) {
            let label = audio.displayTitle ?? audio.codec?.uppercased() ?? ""
            if !label.isEmpty { parts.append(label) }
        }
        return parts.joined(separator: " · ")
    }

    private static func deduplicatedPeople(_ people: [JellyfinItem.Person], limit: Int) -> [JellyfinItem.Person] {
        var seen: Set<String> = []
        var output: [JellyfinItem.Person] = []
        for person in people where seen.insert(person.id).inserted {
            output.append(person)
            if output.count >= limit { break }
        }
        return output
    }

    private static func personSubtitle(_ person: JellyfinItem.Person) -> String? {
        if let role = person.role?.trimmingCharacters(in: .whitespacesAndNewlines), !role.isEmpty {
            return role
        }
        switch person.type {
        case "Director": return "导演"
        case "Writer": return "编剧"
        case "Producer": return "制片"
        case "Actor": return "演员"
        case "Composer": return "配乐"
        default: return person.type
        }
    }
}

// MARK: - Episode List Row (Click Row to Play Immediately, Disclosure Button for Full Synopsis/Specs)

private struct EpisodeListRow: View {
    let episode: JellyfinItem
    let client: JellyfinClient?
    let isSelected: Bool
    let isExpanded: Bool
    let isNextUp: Bool
    let canPlay: Bool
    let episodeCode: String?
    let expandedSpecLine: String?
    let onPlay: () -> Void
    let onRestart: () -> Void
    let onToggleExpand: () -> Void
    let onToggleWatched: () -> Void

    @StateObject private var hover = HoverState()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isWatched: Bool { episode.userData?.played == true }
    private var isInProgress: Bool { episode.progress > 0 && !isWatched }
    private var showNextUpBadge: Bool { isNextUp && !isInProgress }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Button(action: onPlay) {
                    HStack(spacing: 14) {
                        // 16:9 Episode Still with luminous hover play badge
                        ZStack {
                            MediaArtwork(item: episode, client: client, wide: true)
                                .frame(width: 128, height: 72)
                                .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusSM))

                            if hover.active && canPlay {
                                Color.black.opacity(0.38)
                                Image(systemName: "play.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Cinema.background)
                                    .offset(x: 1)
                                    .frame(width: 34, height: 34)
                                    .background(Color.white.opacity(0.95), in: Circle())
                                    .shadow(color: .black.opacity(0.45), radius: 8, y: 3)
                                    .transition(reduceMotion ? .identity : .opacity)
                            }

                            if isWatched && !hover.active {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.92))
                                    .frame(width: 20, height: 20)
                                    .background(.black.opacity(0.58), in: Circle())
                                    .overlay {
                                        Circle().strokeBorder(.white.opacity(0.14), lineWidth: Cinema.hairlineWidth)
                                    }
                                    .padding(6)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                                    .accessibilityLabel("已观看")
                            }

                            if isInProgress {
                                VStack {
                                    Spacer()
                                    ZStack(alignment: .bottom) {
                                        LinearGradient(
                                            colors: [.clear, .black.opacity(0.85)],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                        .frame(height: 20)
                                        GeometryReader { geo in
                                            Capsule()
                                                .fill(.white.opacity(0.25))
                                                .overlay(alignment: .leading) {
                                                    Capsule()
                                                        .fill(.white.opacity(0.95))
                                                        .frame(width: geo.size.width * episode.progress)
                                                }
                                        }
                                        .frame(height: 2.5)
                                        .padding(.horizontal, 6)
                                        .padding(.bottom, 6)
                                    }
                                }
                            }
                        }
                        .frame(width: 128, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusSM))
                        .overlay {
                            RoundedRectangle(cornerRadius: Cinema.radiusSM)
                                .strokeBorder(
                                    LinearGradient(colors: [.white.opacity(hover.active ? 0.18 : 0.10), .clear], startPoint: .top, endPoint: .bottom),
                                    lineWidth: Cinema.hairlineWidth
                                )
                        }

                        // Episode Metadata
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 7) {
                                if let code = episodeCode {
                                    Text(code)
                                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                                        .foregroundStyle(.white.opacity(0.50))
                                        .fixedSize()
                                }
                                Text(episode.name)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(Cinema.text)
                                    .lineLimit(1)
                                if isInProgress {
                                    Text("正在观看 · \(Int(episode.progress * 100))%")
                                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                                        .foregroundStyle(.white.opacity(0.92))
                                        .lineLimit(1)
                                        .fixedSize()
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(.white.opacity(0.14), in: Capsule())
                                } else if showNextUpBadge {
                                    Text("下一集")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.75))
                                        .lineLimit(1)
                                        .fixedSize()
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(.white.opacity(0.08), in: Capsule())
                                }
                            }

                            if let overview = episode.overview, !overview.isEmpty {
                                Text(overview)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Cinema.secondary)
                                    .lineLimit(isExpanded ? nil : 2)
                                    .lineSpacing(2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .disabled(!canPlay)
                .accessibilityLabel("播放 \(episode.name)")

                // Duration + Secondary Disclosure Button for Synopsis / Specs
                HStack(spacing: 10) {
                    if episode.seconds > 0 {
                        Text("\(max(Int(episode.seconds / 60), 1)) 分钟")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    Button(action: onToggleExpand) {
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(isExpanded ? 0.86 : 0.48))
                            .frame(width: 28, height: 28)
                            .background(.white.opacity(isExpanded ? 0.12 : 0.05), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .help(isExpanded ? "收起简介与规格" : "展开完整简介与规格")
                    .accessibilityLabel(isExpanded ? "收起简介与规格" : "展开完整简介与规格")
                }
            }
            .padding(10)

            if isExpanded, let specLine = expandedSpecLine, !specLine.isEmpty {
                Divider()
                    .overlay(.white.opacity(0.07))
                    .padding(.horizontal, 12)
                HStack(spacing: 12) {
                    Text(specLine)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }
        }
        .modifier(TonalPanel(radius: Cinema.radiusLG, color: (isSelected || hover.active) ? Cinema.raised : Cinema.surface))
        .overlay {
            if isSelected || hover.active {
                RoundedRectangle(cornerRadius: Cinema.radiusLG)
                    .strokeBorder(.white.opacity(isSelected ? 0.18 : 0.12), lineWidth: Cinema.borderWidth)
                    .allowsHitTesting(false)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hover.active)
        .onHover { hover.active = $0 }
        .contextMenu {
            Button("立即播放", action: onPlay)
            if episode.progress > 0 {
                Button("从头播放", action: onRestart)
            }
            Button(isExpanded ? "收起简介与规格" : "展开简介与规格", action: onToggleExpand)
            Divider()
            Button(isWatched ? "标为未看" : "标为已看", action: onToggleWatched)
        }
    }
}

// MARK: - Cast Portrait View

private struct PersonChipCard: View {
    let person: JellyfinItem.Person
    let subtitle: String?
    let client: JellyfinClient?
    let onSelect: (() -> Void)?

    @StateObject private var hover = HoverState()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            onSelect?()
        } label: {
            VStack(spacing: 8) {
                PersonAvatar(person: person, client: client, size: 64, highlighted: hover.active && onSelect != nil)
                VStack(spacing: 2) {
                    Text(person.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(hover.active ? Cinema.text : .white.opacity(0.88))
                        .lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(Cinema.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(width: 88)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .disabled(onSelect == nil)
        .offset(y: reduceMotion || !hover.active || onSelect == nil ? 0 : -2)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hover.active)
        .onHover { hover.active = $0 }
        .help(onSelect != nil ? "查看 \(person.name) 的全部作品" : person.name)
        .accessibilityLabel(onSelect != nil ? "查看 \(person.name) 的作品" : person.name)
    }
}

struct PersonAvatar: View {
    let person: JellyfinItem.Person
    let client: JellyfinClient?
    var size: CGFloat = 64
    var highlighted = false

    private var loaded = State<(URL, NSImage)?>(wrappedValue: nil)

    private var imageURL: URL? {
        guard let client, let tag = person.primaryImageTag, !tag.isEmpty else { return nil }
        return client.imageURL(item: person.id, type: "Primary", tag: tag, width: size > 72 ? 320 : 200)
    }

    private var monogram: String {
        let trimmed = person.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "?" }
        return String(first).uppercased()
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(.white.opacity(0.08))
            if let url = imageURL, let client {
                let resolved = (loaded.wrappedValue?.0 == url ? loaded.wrappedValue?.1 : nil)
                    ?? ArtworkCache.shared.cachedImage(for: url)
                Group {
                    if let image = resolved {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        monogramView
                    }
                }
                .task(id: url) {
                    if let cached = ArtworkCache.shared.cachedImage(for: url) {
                        loaded.wrappedValue = (url, cached)
                        return
                    }
                    guard let image = await ArtworkCache.shared.image(for: url, client: client),
                          !Task.isCancelled else { return }
                    loaded.wrappedValue = (url, image)
                }
            } else {
                monogramView
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay {
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(highlighted ? 0.34 : 0.14), .white.opacity(highlighted ? 0.12 : 0.03)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: highlighted ? Cinema.borderWidth : Cinema.hairlineWidth
                )
        }
        .accessibilityHidden(true)
    }

    private var monogramView: some View {
        Text(monogram)
            .font(.system(size: size > 72 ? 28 : 18, weight: .semibold))
            .foregroundStyle(.white.opacity(0.78))
    }
}

// MARK: - Similar Recommendation Card

private struct SimilarPosterCard: View {
    let item: JellyfinItem
    let client: JellyfinClient?
    let onSelect: () -> Void
    let onPlay: () -> Void
    @StateObject private var hover = HoverState()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button(action: onSelect) {
                MediaArtwork(item: item, client: client)
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: Cinema.cardRadius))
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityLabel(item.title)
            .overlay(alignment: .topTrailing) {
                if item.userData?.played == true && !hover.active {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.90))
                        .frame(width: 20, height: 20)
                        .background(.black.opacity(0.55), in: Circle())
                        .overlay {
                            Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.75)
                        }
                        .padding(8)
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                if hover.active {
                    ZStack {
                        LinearGradient(
                            colors: [.black.opacity(0.70), .black.opacity(0.12), .clear],
                            startPoint: .bottom,
                            endPoint: .top
                        )
                        .clipShape(RoundedRectangle(cornerRadius: Cinema.cardRadius))
                        .allowsHitTesting(false)

                        Button(action: onPlay) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Cinema.background)
                                .offset(x: 1)
                                .frame(width: 38, height: 38)
                                .background(.white.opacity(0.95), in: Circle())
                                .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .help("播放 \(item.title)")
                        .accessibilityLabel("播放 \(item.title)")
                    }
                    .transition(reduceMotion ? .identity : .opacity)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: Cinema.cardRadius)
                    .strokeBorder(
                        LinearGradient(colors: [.white.opacity(hover.active ? 0.14 : 0.075), .clear], startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.75
                    )
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(hover.active ? 0.55 : 0.35), radius: hover.active ? 18 : 10, y: hover.active ? 10 : 6)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Cinema.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 2)
        }
        .frame(width: 146)
        .offset(y: reduceMotion || !hover.active ? 0 : -4)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hover.active)
        .onHover { hover.active = $0 }
        .contextMenu {
            Button("查看详情", action: onSelect)
            Button("立即播放", action: onPlay)
        }
    }

    private var subtitle: String {
        let kind = item.isSeries ? "剧集" : "电影"
        if let year = item.productionYear { return "\(year) · \(kind)" }
        return kind
    }
}

@MainActor private final class DetailModel: ObservableObject {
    @Published var item: JellyfinItem?
    @Published var seasons: [JellyfinItem] = []
    @Published var episodes: [JellyfinItem] = []
    @Published var selectedEpisode: JellyfinItem?
    @Published var nextUpEpisode: JellyfinItem?
    @Published var expandedEpisodeID: String?
    @Published var seasonID = ""
    @Published var sources: [MediaSource] = []
    @Published var sourceID = ""
    @Published var similar: [JellyfinItem] = []
    @Published var loadingEpisodes = false
    @Published var showingSpecs = false
    @Published var error: String?
    var preferredEpisodeID: String?
}

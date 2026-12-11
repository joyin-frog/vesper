import AppKit
import SwiftUI

struct DetailPage: View {
    @ObservedObject var store: VesperStore
    let initial: JellyfinItem
    var refreshToken: UUID = UUID()
    let play: (JellyfinItem, String?, Bool) -> Void
    var show: ((JellyfinItem) -> Void)? = nil
    var showPerson: ((JellyfinItem.Person) -> Void)? = nil
    @StateObject var model = DetailModel()
    @StateObject var castShelfController = HorizontalShelfController()
    @StateObject var similarShelfController = HorizontalShelfController()

    var item: JellyfinItem { model.item ?? initial }
    var primaryPlayTarget: JellyfinItem {
        item.isSeries ? (model.selectedEpisode ?? model.nextUpEpisode ?? item) : item
    }
    var selectedSourceID: String? {
        model.sourceID.isEmpty ? nil : model.sourceID
    }
    var activeSource: MediaSource? {
        model.sources.first(where: { $0.id == model.sourceID }) ?? model.sources.first
    }
    var canPlay: Bool {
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

    var header: some View {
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

                    Button {
                        Task { model.item = await store.mark(item, favorite: !isFavorite) ?? item }
                    } label: {
                        Image(systemName: isFavorite ? "heart.fill" : "heart")
                            .foregroundStyle(isFavorite ? Color.red.opacity(0.88) : Cinema.text)
                    }
                    .buttonStyle(CinemaButtonStyle(iconOnly: true))
                    .disabled(!canPlay)
                    .opacity(canPlay ? 1 : 0.35)
                    .help(isFavorite ? "取消收藏" : "收藏")
                    .accessibilityLabel(isFavorite ? "取消收藏" : "收藏")

                    Button {
                        Task { model.item = await store.mark(item, watched: !isWatched) ?? item }
                    } label: {
                        Image(systemName: isWatched ? "checkmark" : "eye")
                            .foregroundStyle(isWatched ? Cinema.text : Color.white.opacity(0.76))
                    }
                    .buttonStyle(CinemaButtonStyle(iconOnly: true))
                    .disabled(!canPlay)
                    .opacity(canPlay ? 1 : 0.35)
                    .help(isWatched ? "已观看（点击标为未看）" : "标为已看")
                    .accessibilityLabel(isWatched ? "标为未看" : "标为已看")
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

    var hasLogo: Bool {
        guard store.client != nil else { return false }
        return item.imageTags?["Logo"] != nil || (item.parentLogoItemId != nil && item.parentLogoImageTag != nil)
    }

    var metadataRow: some View {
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
            if let source = activeSource {
                let tags = Self.specSummaryTags(for: source)
                Button {
                    model.showingSpecs.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Text(tags.joined(separator: " · "))
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.82))
                        if model.sources.count > 1 {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.45))
                        }
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: Cinema.radiusXS))
                    .overlay {
                        RoundedRectangle(cornerRadius: Cinema.radiusXS)
                            .strokeBorder(.white.opacity(0.14), lineWidth: Cinema.hairlineWidth)
                            .allowsHitTesting(false)
                    }
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help(model.sources.count > 1 ? "切换版本或查看媒体规格" : "查看完整媒体规格")
                .accessibilityLabel("媒体规格 \(tags.joined(separator: " "))")
                .popover(isPresented: $model.showingSpecs, arrowEdge: .bottom) {
                    mediaSpecsPopover
                }
            }
        }
        .font(.system(size: 12).monospacedDigit())
        .foregroundStyle(.white.opacity(0.72))
    }

    var metadataDot: some View {
        Text("·").foregroundStyle(.white.opacity(0.35))
    }

    func primaryPlayLabel(canResume: Bool) -> String {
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

    var offlineBanner: some View {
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

    var episodeSection: some View {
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

    var mediaSpecsPopover: some View {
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

    func versionPill(title: String, tag: String) -> some View {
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

    func overviewSection(_ overview: String) -> some View {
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

    func castSection(_ people: [JellyfinItem.Person]) -> some View {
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

    func similarSection(_ items: [JellyfinItem]) -> some View {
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

}

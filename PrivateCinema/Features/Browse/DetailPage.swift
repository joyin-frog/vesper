import AppKit
import SwiftUI

struct DetailPage: View {
    @ObservedObject var store: VesperStore
    let initial: JellyfinItem
    var refreshToken: UUID = UUID()
    let play: (JellyfinItem, String?, Bool) -> Void
    var show: ((JellyfinItem) -> Void)? = nil
    var showPerson: ((JellyfinItem.Person) -> Void)? = nil
    var showDiscover: ((DiscoverFacet) -> Void)? = nil
    @StateObject var model = DetailModel()
    @StateObject var castShelfController = HorizontalShelfController()
    @StateObject var similarShelfController = HorizontalShelfController()
    @Environment(\.colorScheme) var colorScheme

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
            .overlayVerticalScrollBar()
        }
        .coordinateSpace(name: "detailScroll")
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

        let isLight = colorScheme == .light

        return ZStack(alignment: .bottomLeading) {
            MediaArtwork(item: item, client: store.client, cacheServerAddress: store.cacheServerAddress, wide: true)

            // Apple TV-inspired crystal-clear backdrop: right & center stay 100% sharp and unmuddied,
            // with localized feather-soft text protection on the left and clean framing at top/bottom.
            LinearGradient(
                stops: [
                    .init(color: Color.black.opacity(0.56), location: 0.0),
                    .init(color: Color.black.opacity(0.26), location: 0.32),
                    .init(color: .clear, location: 0.58)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            if isLight {
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.24), location: 0.0),
                        .init(color: .clear, location: 0.20),
                        .init(color: .clear, location: 0.64),
                        .init(color: Color.black.opacity(0.46), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.26), location: 0.0),
                        .init(color: .clear, location: 0.20),
                        .init(color: .clear, location: 0.58),
                        .init(color: Cinema.darkCanvas.opacity(0.78), location: 0.88),
                        .init(color: Cinema.darkCanvas, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }

            VStack(alignment: .leading, spacing: 11) {
                if hasLogo {
                    MediaLogo(item: item, client: store.client)
                    Text(item.title)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .shadow(color: .black.opacity(0.55), radius: 8, y: 1)
                        .lineLimit(1)
                } else {
                    if let original = item.originalTitle, !original.isEmpty, original != item.title {
                        Text(original.uppercased())
                            .font(.system(size: 11, weight: .medium))
                            .tracking(2.2)
                            .foregroundStyle(Color.white.opacity(0.76))
                            .shadow(color: .black.opacity(0.55), radius: 6, y: 1)
                            .lineLimit(1)
                    }
                    Text(item.title)
                        .font(.system(size: 34, weight: .bold))
                        .foregroundStyle(Color.white)
                        .shadow(color: .black.opacity(0.55), radius: 12, y: 2)
                        .lineLimit(2)
                }

                metadataRow
                    .shadow(color: .black.opacity(0.55), radius: 6, y: 1)

                if let tagline = item.taglines?.first, !tagline.isEmpty {
                    Text("“\(tagline)”")
                        .font(.system(size: 12, weight: .regular))
                        .italic()
                        .foregroundStyle(Color.white.opacity(0.80))
                        .shadow(color: .black.opacity(0.55), radius: 6, y: 1)
                        .lineLimit(1)
                }

                if let overview = item.overview, !overview.isEmpty {
                    Text(overview)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.white.opacity(0.88))
                        .shadow(color: .black.opacity(0.55), radius: 6, y: 1)
                        .lineLimit(2)
                        .frame(maxWidth: 580, alignment: .leading)
                }

                if !directors.isEmpty {
                    HStack(spacing: 6) {
                        Text("导演")
                            .foregroundStyle(Color.white.opacity(0.68))
                        Text("·")
                            .foregroundStyle(Color.white.opacity(0.45))
                        ForEach(Array(directors.prefix(3).enumerated()), id: \.element.id) { index, director in
                            if index > 0 {
                                Text("/")
                                    .foregroundStyle(Color.white.opacity(0.45))
                            }
                            DetailMetadataLink(label: director.name) {
                                showPerson?(director)
                            }
                            .help("浏览导演「\(director.name)」的作品")
                            .accessibilityLabel("导演 \(director.name)")
                        }
                    }
                    .font(.system(size: 12))
                    .shadow(color: .black.opacity(0.55), radius: 6, y: 1)
                }

                HStack(spacing: 10) {
                    if canResume {
                        let pct = Int((primaryPlayTarget.progress * 100).rounded())
                        Button {
                            play(primaryPlayTarget, selectedSourceID, false)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                Text(primaryPlayLabel(canResume: true))
                                if let remaining = primaryResumeRemainingText {
                                    Text("·")
                                        .opacity(0.45)
                                    Text(remaining)
                                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                                        .opacity(0.76)
                                }
                            }
                        }
                        .buttonStyle(CinemaResumeButtonStyle(progress: primaryPlayTarget.progress))
                        .disabled(!canPlay)
                        .opacity(canPlay ? 1 : 0.45)
                        .help("已观看 \(pct)%")
                        .accessibilityValue("已观看 \(pct)%")
                    } else {
                        Button {
                            play(primaryPlayTarget, selectedSourceID, false)
                        } label: {
                            Label(primaryPlayLabel(canResume: false), systemImage: "play.fill")
                        }
                        .buttonStyle(CinemaButtonStyle(primary: true, overArtwork: true))
                        .disabled(!canPlay)
                    }

                    Button {
                        Task { model.item = await store.mark(item, favorite: !isFavorite) ?? item }
                    } label: {
                        Image(systemName: isFavorite ? "heart.fill" : "heart")
                            .foregroundStyle(isFavorite ? Color.red.opacity(0.92) : Color.white)
                    }
                    .buttonStyle(CinemaButtonStyle(iconOnly: true, overArtwork: true))
                    .disabled(!canPlay)
                    .opacity(canPlay ? 1 : 0.35)
                    .help(isFavorite ? "取消收藏" : "收藏")
                    .accessibilityLabel(isFavorite ? "取消收藏" : "收藏")

                    Button {
                        Task { model.item = await store.mark(item, watched: !isWatched) ?? item }
                    } label: {
                        Image(systemName: isWatched ? "checkmark" : "eye")
                            .foregroundStyle(Color.white.opacity(isWatched ? 0.98 : 0.88))
                    }
                    .buttonStyle(CinemaButtonStyle(iconOnly: true, overArtwork: true))
                    .disabled(!canPlay)
                    .opacity(canPlay ? 1 : 0.35)
                    .help(isWatched ? "已看（点击标为未看）" : "标为已看")
                    .accessibilityLabel(isWatched ? "标为未看" : "标为已看")
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, Cinema.sidePadding)
            .padding(.top, 64)
            .padding(.bottom, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.colorScheme, .dark)
        }
        .frame(minHeight: item.isSeries ? 335 : 385)
        .clipped()
        .overlay(alignment: .bottom) {
            if isLight {
                Rectangle()
                    .fill(Cinema.cardBorder(0.10))
                    .frame(height: 1)
                    .allowsHitTesting(false)
            }
        }
    }

    var hasLogo: Bool {
        guard store.client != nil else { return false }
        return item.imageTags?["Logo"] != nil || (item.parentLogoItemId != nil && item.parentLogoImageTag != nil)
    }

    var directors: [JellyfinItem.Person] {
        guard let people = item.people else { return [] }
        var seen: Set<String> = []
        return people.filter {
            $0.type?.caseInsensitiveCompare("Director") == .orderedSame && seen.insert($0.id).inserted
        }
    }

    var metadataRow: some View {
        HStack(spacing: 8) {
            if let year = item.productionYear {
                DetailMetadataLink(label: String(year), emphasized: true) {
                    showDiscover?(.year(year))
                }
                .help("浏览 \(year) 年出品的影片")
                .accessibilityLabel("年份 \(year)")
            }
            let genres = Array((item.genres ?? []).prefix(3))
            if !genres.isEmpty {
                metadataDot
                HStack(spacing: 5) {
                    ForEach(Array(genres.enumerated()), id: \.element) { index, genre in
                        if index > 0 {
                            Text("/")
                                .foregroundStyle(Cinema.ink(0.35))
                        }
                        DetailMetadataLink(label: genre) {
                            showDiscover?(.genre(genre))
                        }
                        .help("浏览「\(genre)」类型影片")
                        .accessibilityLabel("类型 \(genre)")
                    }
                }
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
                    .foregroundStyle(Cinema.ink(0.75))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Cinema.ink(0.08), in: RoundedRectangle(cornerRadius: Cinema.radiusXS))
                    .overlay {
                        RoundedRectangle(cornerRadius: Cinema.radiusXS)
                            .strokeBorder(Cinema.cardBorder(0.14), lineWidth: Cinema.hairlineWidth)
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
                            .foregroundStyle(Cinema.ink(0.82))
                        if model.sources.count > 1 {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(Cinema.ink(0.45))
                        }
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Cinema.ink(0.08), in: RoundedRectangle(cornerRadius: Cinema.radiusXS))
                    .overlay {
                        RoundedRectangle(cornerRadius: Cinema.radiusXS)
                            .strokeBorder(Cinema.cardBorder(0.14), lineWidth: Cinema.hairlineWidth)
                            .allowsHitTesting(false)
                    }
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help(model.sources.count > 1 ? "切换版本或查看媒体规格" : "查看完整媒体规格")
                .accessibilityLabel("媒体规格 \(tags.joined(separator: " "))")
                .popover(isPresented: $model.showingSpecs, arrowEdge: .bottom) {
                    mediaSpecsPopover
                        .environment(\.colorScheme, colorScheme)
                }
            }
        }
        .font(.system(size: 12).monospacedDigit())
        .foregroundStyle(Cinema.ink(0.72))
    }

    var metadataDot: some View {
        Text("·").foregroundStyle(Cinema.ink(0.35))
    }

    func primaryPlayLabel(canResume: Bool) -> String {
        if canResume {
            if item.isSeries, let code = Self.shortEpisodeCode(primaryPlayTarget) {
                return "继续观看 \(code)"
            }
            return "继续观看"
        }
        if primaryPlayTarget.userData?.played == true {
            return "重新播放"
        }
        if item.isSeries, let code = Self.shortEpisodeCode(primaryPlayTarget) {
            return "播放 \(code)"
        }
        return "立即播放"
    }

    var primaryResumeRemainingText: String? {
        guard primaryPlayTarget.seconds > 0,
              primaryPlayTarget.progress > 0,
              primaryPlayTarget.progress < 0.99 else { return nil }
        let remainingSeconds = max(primaryPlayTarget.seconds - primaryPlayTarget.position, 60)
        return "剩 \(StageTimeFormatter.formatMinutes(Int(remainingSeconds / 60)))"
    }

    var offlineBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Cinema.secondary)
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
                                        .foregroundStyle(active ? Cinema.primaryText : Cinema.ink(0.72))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 7)
                                        .background(active ? Cinema.primaryFill : Cinema.tonalFill, in: Capsule())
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
                        .foregroundStyle(Cinema.muted)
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
                        .foregroundStyle(Cinema.secondary)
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
                Divider().overlay(Cinema.sidebarDivider)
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
                                .foregroundStyle(Cinema.secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Cinema.tonalFill, in: Capsule())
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
                                        .foregroundStyle(Cinema.muted)
                                        .frame(width: 28, alignment: .leading)
                                    Text(title)
                                        .font(.system(size: 12))
                                        .foregroundStyle(Cinema.ink(0.88))
                                        .lineLimit(2)
                                    if let range = stream.videoRangeType,
                                       !range.isEmpty,
                                       stream.type == "Video",
                                       !title.localizedCaseInsensitiveContains(range) {
                                        Text(range)
                                            .font(.system(size: 10).monospacedDigit())
                                            .foregroundStyle(Cinema.secondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                        .overlayVerticalScrollBar()
                    }
                    .frame(maxHeight: 260)
                }
            }
        }
        .padding(16)
        .frame(width: 400)
        .background(Cinema.popover)
    }

    func versionPill(title: String, tag: String) -> some View {
        let active = model.sourceID == tag
        return Button {
            model.sourceID = tag
        } label: {
            Text(title)
                .font(.system(size: 12, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Cinema.primaryText : Cinema.ink(0.75))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(active ? Cinema.primaryFill : Cinema.tonalFill, in: Capsule())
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
        VStack(alignment: .leading, spacing: 4) {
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
                .padding(.top, 12)
                .padding(.bottom, 16)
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

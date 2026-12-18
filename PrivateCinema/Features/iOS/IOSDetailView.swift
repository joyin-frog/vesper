#if os(iOS)
import SwiftUI

struct IOSDetailView: View {
    @ObservedObject var store: VesperStore
    let initial: JellyfinItem
    var refreshToken: UUID = UUID()
    let onPlay: (JellyfinItem, String?, Bool) -> Void
    let onNavigate: (IOSDestination) -> Void

    @StateObject private var model = DetailModel()
    @ObservedObject private var enrichment = EnrichmentCoordinator.shared
    @ObservedObject private var personalRatings = PersonalRatingStore.shared
    @ObservedObject private var externalRatings = ExternalRatingsCoordinator.shared
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var colorScheme
    private var overviewExpandedState = State(wrappedValue: false)

    private var overviewExpanded: Bool {
        get { overviewExpandedState.wrappedValue }
        nonmutating set { overviewExpandedState.wrappedValue = newValue }
    }
    private var isRegular: Bool { horizontalSizeClass == .regular }
    private var sidePadding: CGFloat { IOSGridLayout.sidePadding(isRegular: isRegular) }
    private var isLightMode: Bool { colorScheme == .light }
    private var canPlay: Bool { store.client != nil || store.demo }
    private var selectedSourceID: String? { model.sourceID.isEmpty ? nil : model.sourceID }
    private var activeSource: MediaSource? {
        model.sources.first(where: { $0.id == model.sourceID }) ?? model.sources.first
    }
    private var item: JellyfinItem {
        let base = model.item ?? initial
        return EnrichmentCoordinator.mergeMissingFields(into: base, using: enrichment.enriched(for: base.id))
    }
    private var primaryPlayTarget: JellyfinItem {
        item.isSeries ? (model.selectedEpisode ?? model.nextUpEpisode ?? item) : item
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                heroHeader
                VStack(alignment: .leading, spacing: 24) {
                    if !canPlay { offlineBanner }
                    if let error = model.error {
                        Label(error, systemImage: "exclamationmark.circle")
                            .font(.system(size: 13))
                            .foregroundStyle(Cinema.amber)
                    }
                    // Fixed section order per DESIGN.md: 剧情简介 → 演职员 → 分季与分集 → 相似推荐
                    if let overview = item.overview?.trimmingCharacters(in: .whitespacesAndNewlines), !overview.isEmpty {
                        overviewSection(overview)
                    } else if let record = personalRatings.record(for: item.id), record.hasNote {
                        quietNoteLine(record: record) { model.showingItemNote = true }
                    }
                    if let people = item.people, !people.isEmpty {
                        let uniquePeople = DetailLogic.deduplicatedPeople(people, limit: 24)
                        if !uniquePeople.isEmpty { castSection(uniquePeople) }
                    }
                    if item.isSeries { episodeSection }
                    if !model.similar.isEmpty { similarSection(model.similar) }
                }
                .padding(.horizontal, sidePadding)
            }
            .padding(.bottom, 108)
            .overlayVerticalScrollBar()
        }
        .background(Cinema.background.ignoresSafeArea())
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: initial.id) {
            await load(preserveSelection: false)
            let resolved = model.item ?? initial
            enrichment.enrichOnDemandIfNeeded(resolved)
            await externalRatings.fetchIfNeeded(for: resolved)
        }
        .onChange(of: refreshToken) { _, _ in Task { await load(preserveSelection: true) } }
        .task(id: model.seasonID) { await loadEpisodes() }
        .task(id: model.selectedEpisode?.id) { await loadSelectedEpisodeSources() }
        .sheet(isPresented: $model.showingSpecs) {
            mediaSpecsSheet.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $model.showingExternalRatings) {
            if let ratings = externalRatings.ratings(for: item.id) {
                NavigationStack {
                    ScrollView {
                        ExternalRatingsPopoverView(ratings: ratings)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 8)
                            .overlayVerticalScrollBar()
                    }
                    .background(Cinema.background.ignoresSafeArea())
                    .navigationTitle("外部评分")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("完成") { model.showingExternalRatings = false }
                        }
                    }
                }
                .presentationDetents([.medium]).presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $model.showingItemNote) {
            personalRatingSheet(
                navTitle: "我的评分与感想",
                noteTitle: item.isSeries ? "整剧观影感想" : "观影感想",
                target: item,
                parentSeries: nil
            ) { model.showingItemNote = false }
        }
        .sheet(isPresented: $model.showingSeasonNote) {
            if let activeSeason = model.seasons.first(where: { $0.id == model.seasonID }) {
                personalRatingSheet(
                    navTitle: "\(activeSeason.name) 评分",
                    noteTitle: "\(activeSeason.name) 感想",
                    target: activeSeason,
                    parentSeries: item
                ) { model.showingSeasonNote = false }
            }
        }
    }

    private func personalRatingSheet(
        navTitle: String,
        noteTitle: String,
        target: JellyfinItem,
        parentSeries: JellyfinItem?,
        onDismiss: @escaping () -> Void
    ) -> some View {
        let record = personalRatings.record(for: target.id)
        return NavigationStack {
            VStack(spacing: 16) {
                PersonalStarRatingStrip(
                    rating10: record?.rating10,
                    hasNote: record?.hasNote == true,
                    starSize: 20,
                    onDarkBackdrop: false,
                    compact: false,
                    onRate: { personalRatings.setRating($0, for: target, parentSeries: parentSeries) },
                    onToggleNote: {}
                )
                PersonalNotePopoverView(
                    title: noteTitle,
                    rating10: record?.rating10,
                    initialNote: record?.note ?? "",
                    onSave: {
                        personalRatings.setNote($0, for: target, parentSeries: parentSeries)
                        onDismiss()
                    },
                    onClear: {
                        personalRatings.setNote("", for: target, parentSeries: parentSeries)
                        onDismiss()
                    },
                    onCancel: onDismiss
                )
                Spacer(minLength: 0)
            }
            .padding(.top, 16)
            .frame(maxWidth: .infinity)
            .background(Cinema.background.ignoresSafeArea())
            .navigationTitle(navTitle)
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }

    // MARK: - Hero Header

    private var heroHeader: some View {
        let isWatched = item.userData?.played == true
        let isFavorite = item.userData?.isFavorite == true
        let canResume = primaryPlayTarget.progress > 0 && primaryPlayTarget.userData?.played != true
        let myRecord = personalRatings.record(for: item.id)

        return ZStack(alignment: .bottomLeading) {
            MediaArtwork(item: item, client: store.client, cacheServerAddress: store.cacheServerAddress, wide: true)
            LinearGradient(
                stops: [
                    .init(color: Color.black.opacity(0.25), location: 0.0),
                    .init(color: .clear, location: 0.25),
                    .init(color: Color.black.opacity(0.45), location: 0.56),
                    .init(color: isLightMode ? Color.black.opacity(0.72) : Cinema.darkCanvas.opacity(0.88), location: 0.86),
                    .init(color: isLightMode ? Color.black.opacity(0.82) : Cinema.darkCanvas, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 11) {
                MediaLogo(item: item, client: store.client, showTitleFallback: true)
                metadataRow.shadow(color: .black.opacity(0.55), radius: 6, y: 1)

                HStack(spacing: 10) {
                    if canResume {
                        Button { onPlay(primaryPlayTarget, selectedSourceID, false) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "play.fill").font(.system(size: 11, weight: .semibold))
                                Text(primaryPlayLabel(canResume: true))
                                if let remaining = primaryResumeRemainingText {
                                    Text("·").opacity(0.45)
                                    Text(remaining).font(.system(size: 12, weight: .medium).monospacedDigit()).opacity(0.78)
                                }
                            }
                        }
                        .buttonStyle(CinemaResumeButtonStyle(progress: primaryPlayTarget.progress))
                        .disabled(!canPlay)
                        .opacity(canPlay ? 1 : 0.45)
                    } else {
                        Button { onPlay(primaryPlayTarget, selectedSourceID, false) } label: {
                            Label(primaryPlayLabel(canResume: false), systemImage: "play.fill")
                        }
                        .buttonStyle(CinemaButtonStyle(primary: true, overArtwork: true))
                        .disabled(!canPlay)
                    }

                    Button {
                        Task { model.item = await store.mark(item, favorite: !isFavorite) ?? item }
                    } label: {
                        Image(systemName: isFavorite ? "heart.fill" : "heart")
                            .foregroundStyle(isFavorite ? Color.red.opacity(0.92) : Color.white) // cinema-dark-surface
                    }
                    .buttonStyle(CinemaButtonStyle(iconOnly: true, overArtwork: true))
                    .disabled(!canPlay).opacity(canPlay ? 1 : 0.4)
                    .accessibilityLabel(isFavorite ? "取消收藏" : "收藏")

                    Button {
                        Task { model.item = await store.mark(item, watched: !isWatched) ?? item }
                    } label: {
                        Image(systemName: isWatched ? "checkmark" : "eye")
                            .foregroundStyle(Color.white) // cinema-dark-surface
                    }
                    .buttonStyle(CinemaButtonStyle(iconOnly: true, overArtwork: true))
                    .disabled(!canPlay).opacity(canPlay ? 1 : 0.4)
                    .accessibilityLabel(isWatched ? "标为未看" : "标为已看")

                    if item.type != "BoxSet" {
                        Button { model.showingItemNote = true } label: {
                            HStack(spacing: 4) {
                                Image(systemName: (myRecord?.rating10 ?? 0) > 0 ? "star.fill" : "star")
                                    .foregroundStyle((myRecord?.rating10 ?? 0) > 0 ? RatingPalette.starActive : Color.white) // cinema-dark-surface
                                if let stars = myRecord?.formattedStars {
                                    Text(stars)
                                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(Color.white) // cinema-dark-surface
                                }
                            }
                        }
                        .buttonStyle(CinemaButtonStyle(iconOnly: myRecord?.formattedStars == nil, overArtwork: true))
                        .accessibilityLabel("个人评分与观影感想")
                    }
                }
                .padding(.top, 2)
            }
            .padding(.horizontal, sidePadding)
            .padding(.top, 56)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.colorScheme, .dark)
        }
        .frame(minHeight: isRegular ? 380 : 320)
        .clipped()
    }

    private var metadataRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                if let year = item.productionYear {
                    Button { onNavigate(.discover(.year(year))) } label: {
                        Text(String(year)).fontWeight(.semibold).foregroundStyle(Color.white.opacity(0.95)) // cinema-dark-surface
                    }
                    .buttonStyle(.plain).focusEffectDisabled().accessibilityLabel("浏览 \(year) 年作品")
                }

                let genres = Array((item.genres ?? []).prefix(3))
                if !genres.isEmpty {
                    metaDot
                    ForEach(Array(genres.enumerated()), id: \.element) { idx, genre in
                        if idx > 0 { Text("/").foregroundStyle(Color.white.opacity(0.4)) } // cinema-dark-surface
                        Button { onNavigate(.discover(.genre(genre))) } label: {
                            Text(genre).foregroundStyle(Color.white.opacity(0.84)) // cinema-dark-surface
                        }
                        .buttonStyle(.plain).focusEffectDisabled().accessibilityLabel("浏览 \(genre) 类型")
                    }
                }

                if item.isSeries, !model.seasons.isEmpty {
                    metaDot
                    Text("\(model.seasons.count) 季").foregroundStyle(Color.white.opacity(0.82)) // cinema-dark-surface
                } else if item.seconds > 0 {
                    metaDot
                    Text(DetailLogic.formattedDuration(seconds: item.seconds)).foregroundStyle(Color.white.opacity(0.82)) // cinema-dark-surface
                }

                if let fetched = externalRatings.ratings(for: item.id), !fetched.isEmpty {
                    metaDot
                    Button { model.showingExternalRatings = true } label: {
                        HStack(spacing: 8) {
                            ForEach(fetched.heroEntries.prefix(3)) { entry in
                                HStack(spacing: 4) {
                                    ExternalRatingBrandMark(source: entry.source)
                                    Text(entry.compactDisplayValue)
                                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(Color.white.opacity(0.94)) // cinema-dark-surface
                                }
                            }
                        }
                    }
                    .buttonStyle(.plain).focusEffectDisabled().accessibilityLabel("查看外部评分")
                } else if let rating = item.communityRating {
                    metaDot
                    Text("★ \(rating.formatted(.number.precision(.fractionLength(1))))")
                        .foregroundStyle(Color.white.opacity(0.88)) // cinema-dark-surface
                }

                if let source = activeSource {
                    let tags = DetailLogic.specSummaryTags(for: source)
                    Button { model.showingSpecs = true } label: {
                        HStack(spacing: 4) {
                            Text(tags.joined(separator: " · "))
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color.white.opacity(0.88)) // cinema-dark-surface
                            if model.sources.count > 1 {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8, weight: .semibold))
                                    .foregroundStyle(Color.white.opacity(0.60)) // cinema-dark-surface
                            }
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: Cinema.radiusXS, style: .continuous)) // cinema-dark-surface
                    }
                    .buttonStyle(.plain).focusEffectDisabled().accessibilityLabel("查看媒体规格与片源")
                }
            }
            .font(.system(size: 12).monospacedDigit())
            .hideHorizontalScrollBar()
        }
        .scrollIndicators(.hidden)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var metaDot: some View {
        Text("·").foregroundStyle(Color.white.opacity(0.42)) // cinema-dark-surface
    }

    private var offlineBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "wifi.slash").font(.system(size: 13, weight: .medium)).foregroundStyle(Cinema.secondary)
            Text("离线模式 · 连接服务器后可播放").font(.system(size: 12)).foregroundStyle(Cinema.secondary)
            Spacer()
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .modifier(TonalPanel(radius: Cinema.radiusMD, color: Cinema.surface))
    }

    // MARK: - Sections (剧情简介 → 演职员 → 分季与分集 → 相似推荐)

    private func overviewSection(_ overview: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("剧情简介").font(.system(size: 15, weight: .semibold)).foregroundStyle(Cinema.text)
            Text(overview)
                .font(.system(size: 13)).foregroundStyle(Cinema.secondary)
                .lineSpacing(4).lineLimit(overviewExpanded ? nil : 4)
            if overview.count > 110 {
                Button(overviewExpanded ? "收起" : "展开全部") { overviewExpanded.toggle() }
                    .buttonStyle(.plain).focusEffectDisabled()
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Cinema.text)
                    .accessibilityLabel(overviewExpanded ? "收起剧情简介" : "展开全部剧情简介")
            }
            if let record = personalRatings.record(for: item.id), record.hasNote {
                quietNoteLine(record: record) { model.showingItemNote = true }
            }
        }
    }

    private func quietNoteLine(record: PersonalRatingRecord, onTap: @escaping () -> Void) -> some View {
        Button(action: onTap) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Rectangle().fill(Cinema.cardBorder(0.28)).frame(width: 2)
                Text("“\(record.trimmedNote)”")
                    .font(.system(size: 12)).foregroundStyle(Cinema.secondary)
                    .lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text(record.ratedAt.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits)))
                    .font(.system(size: 11).monospacedDigit()).foregroundStyle(Cinema.muted)
            }
            .fixedSize(horizontal: false, vertical: true).contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled().accessibilityLabel("编辑我的观影感想")
    }

    private func castSection(_ people: [JellyfinItem.Person]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("演职员").font(.system(size: 15, weight: .semibold)).foregroundStyle(Cinema.text)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(people) { person in
                        IOSPersonCard(
                            person: person,
                            subtitle: DetailLogic.personSubtitle(person),
                            client: store.client,
                            fallbackAvatarURL: enrichment.fallbackPersonAvatarURL(for: person, in: item.id)
                        ) { onNavigate(.person(person)) }
                    }
                }
                .padding(.vertical, 2).hideHorizontalScrollBar()
            }
            .scrollIndicators(.hidden).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var episodeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                Text("分季与分集").font(.system(size: 15, weight: .semibold)).foregroundStyle(Cinema.text)
                Spacer(minLength: 8)
                if let activeSeason = model.seasons.first(where: { $0.id == model.seasonID }) {
                    let rec = personalRatings.record(for: activeSeason.id)
                    Button { model.showingSeasonNote = true } label: {
                        HStack(spacing: 4) {
                            Image(systemName: (rec?.rating10 ?? 0) > 0 ? "star.fill" : "star")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle((rec?.rating10 ?? 0) > 0 ? RatingPalette.starActive : Cinema.secondary)
                            Text(rec?.formattedStars ?? "季评")
                                .font(.system(size: 11, weight: .medium).monospacedDigit())
                                .foregroundStyle(Cinema.secondary)
                        }
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Cinema.tonalFill, in: Capsule())
                    }
                    .buttonStyle(.plain).focusEffectDisabled().accessibilityLabel("为 \(activeSeason.name) 评分")
                }
                if !model.episodes.isEmpty {
                    Text("\(model.episodes.count) 集").font(.system(size: 12).monospacedDigit()).foregroundStyle(Cinema.muted)
                }
            }

            if !model.seasons.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(model.seasons) { season in
                            let active = model.seasonID == season.id
                            Button { model.seasonID = season.id } label: {
                                Text(season.name)
                                    .font(.system(size: 12, weight: active ? .semibold : .medium))
                                    .foregroundStyle(active ? Cinema.primaryText : Cinema.ink(0.76))
                                    .padding(.horizontal, 14).padding(.vertical, 7)
                                    .background(active ? Cinema.primaryFill : Cinema.tonalFill, in: Capsule())
                            }
                            .buttonStyle(.plain).focusEffectDisabled().accessibilityLabel(season.name)
                        }
                    }
                    .hideHorizontalScrollBar()
                }
                .scrollIndicators(.hidden).fixedSize(horizontal: false, vertical: true)
            }

            if model.episodes.isEmpty {
                Text(model.loadingEpisodes ? "正在载入剧集……" : "本季暂无剧集")
                    .font(.system(size: 13)).foregroundStyle(Cinema.secondary).padding(.vertical, 8)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(model.episodes) { episode in
                        IOSEpisodeCard(
                            episode: episode,
                            client: store.client,
                            cacheServerAddress: store.cacheServerAddress,
                            isNextUp: model.nextUpEpisode?.id == episode.id,
                            canPlay: canPlay,
                            onPlay: {
                                let source = (model.selectedEpisode?.id == episode.id) ? selectedSourceID : nil
                                model.selectedEpisode = episode
                                onPlay(episode, source, false)
                            },
                            onRestart: {
                                let source = (model.selectedEpisode?.id == episode.id) ? selectedSourceID : nil
                                model.selectedEpisode = episode
                                onPlay(episode, source, true)
                            },
                            onToggleWatched: {
                                let isWatched = episode.userData?.played == true
                                Task {
                                    if let updated = await store.mark(episode, watched: !isWatched),
                                       let idx = model.episodes.firstIndex(where: { $0.id == episode.id }) {
                                        model.episodes[idx] = updated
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

    private func similarSection(_ items: [JellyfinItem]) -> some View {
        let cardWidth = IOSGridLayout.shelfPosterWidth(isRegular: isRegular)
        return VStack(alignment: .leading, spacing: 10) {
            Text("相似推荐").font(.system(size: 15, weight: .semibold)).foregroundStyle(Cinema.text)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(items) { similar in
                        IOSPosterCard(
                            item: similar,
                            client: store.client,
                            cacheServerAddress: store.cacheServerAddress,
                            onSelect: { onNavigate(IOSDestination.forItem(similar)) },
                            onPlay: { onPlay(similar, nil, false) },
                            onMark: { fav, watched in Task { _ = await store.mark(similar, favorite: fav, watched: watched) } }
                        )
                        .frame(width: cardWidth)
                    }
                }
                .padding(.vertical, 4).hideHorizontalScrollBar()
            }
            .scrollIndicators(.hidden).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Media Specs Sheet & Loading

    private var mediaSpecsSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if model.sources.count > 1 {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("版本与片源").font(.system(size: 12, weight: .semibold)).foregroundStyle(Cinema.secondary)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    versionPill(title: "自动选择", tag: "")
                                    ForEach(model.sources) { source in
                                        versionPill(title: source.name ?? source.container?.uppercased() ?? "媒体源", tag: source.id)
                                    }
                                }
                                .hideHorizontalScrollBar()
                            }
                            .scrollIndicators(.hidden).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if let source = activeSource {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Text(item.isSeries ? "当前剧集规格" : "媒体规格")
                                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Cinema.text)
                                if let container = source.container, !container.isEmpty {
                                    Text(container.uppercased())
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(Cinema.secondary)
                                        .padding(.horizontal, 7).padding(.vertical, 2)
                                        .background(Cinema.tonalFill, in: Capsule())
                                }
                            }
                            ForEach(source.mediaStreams ?? [], id: \.index) { stream in
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Text(DetailLogic.streamTypeLabel(stream.type))
                                        .font(.system(size: 11, weight: .medium)).foregroundStyle(Cinema.muted)
                                        .frame(width: 30, alignment: .leading)
                                    Text(stream.displayTitle ?? stream.codec?.uppercased() ?? "–")
                                        .font(.system(size: 12)).foregroundStyle(Cinema.text).lineLimit(2)
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 4)
                            }
                        }
                        .padding(14).modifier(TonalPanel(radius: Cinema.radiusMD, color: Cinema.surface))
                    }
                }
                .padding(18).overlayVerticalScrollBar()
            }
            .background(Cinema.background.ignoresSafeArea())
            .navigationTitle("媒体规格").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { model.showingSpecs = false } } }
        }
    }

    private func versionPill(title: String, tag: String) -> some View {
        let active = model.sourceID == tag
        return Button { model.sourceID = tag } label: {
            Text(title)
                .font(.system(size: 12, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Cinema.primaryText : Cinema.ink(0.78))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(active ? Cinema.primaryFill : Cinema.tonalFill, in: Capsule())
        }
        .buttonStyle(.plain).focusEffectDisabled().accessibilityLabel("选择版本 \(title)")
    }

    private func primaryPlayLabel(canResume: Bool) -> String {
        if canResume {
            if item.isSeries, let code = DetailLogic.shortEpisodeCode(primaryPlayTarget) { return "继续观看 \(code)" }
            return "继续观看"
        }
        if primaryPlayTarget.userData?.played == true { return "重新播放" }
        if item.isSeries, let code = DetailLogic.shortEpisodeCode(primaryPlayTarget) { return "播放 \(code)" }
        return "立即播放"
    }

    private var primaryResumeRemainingText: String? {
        guard primaryPlayTarget.seconds > 0, primaryPlayTarget.progress > 0, primaryPlayTarget.progress < 0.99 else { return nil }
        return "剩 \(StageTimeFormatter.formatMinutes(Int(max(primaryPlayTarget.seconds - primaryPlayTarget.position, 60) / 60)))"
    }

    private func load(preserveSelection: Bool) async {
        if store.demo {
            if !preserveSelection {
                model.error = nil; model.sources = []; model.sourceID = ""; model.seasons = []
                model.episodes = []; model.selectedEpisode = nil; model.nextUpEpisode = nil
            }
            model.item = initial
            model.similar = Array(store.shelves.flatMap(\.items).filter { $0.id != initial.id }.prefix(8))
            return
        }

        let targetID = (initial.type == "Episode" ? initial.seriesId : nil) ?? initial.id
        let cached = await store.cachedDetail(itemID: targetID)
        guard !Task.isCancelled else { return }

        if let cached {
            model.error = nil; model.item = cached.item; model.similar = cached.similar
            model.seasons = cached.seasons; model.nextUpEpisode = cached.nextUp
            store.prefetchDetailArtwork(item: cached.item, similar: cached.similar)
            if cached.item.isSeries, (!preserveSelection || model.seasonID.isEmpty) {
                let focused = initial.type == "Episode" ? initial : cached.nextUp
                model.preferredEpisodeID = focused?.id
                let targetSeason = DetailLogic.preferredSeasonID(seasons: cached.seasons, nextUp: focused) ?? ""
                if !targetSeason.isEmpty,
                   let cachedEps = await store.cachedEpisodes(seriesID: cached.item.id, seasonID: targetSeason),
                   !Task.isCancelled {
                    model.episodes = cachedEps.episodes
                    model.selectedEpisode = DetailLogic.preferredEpisode(in: cachedEps.episodes, preferredID: model.preferredEpisodeID)
                }
                model.seasonID = targetSeason
            }
        } else if !preserveSelection {
            model.item = initial
        }

        guard let client = store.client else { return }
        if !preserveSelection, let cached, MetadataCache.isFresh(cached.cachedAt, ttl: MetadataCache.detailTTL) {
            if !cached.item.isSeries && model.sources.isEmpty,
               let sources = try? await client.playbackInfo(item: cached.item.id, policy: store.policy).mediaSources,
               !Task.isCancelled {
                model.sources = sources
            }
            return
        }

        do {
            async let itemTask = client.item(id: targetID)
            async let similarTask = try? client.similar(item: targetID)
            let (fresh, similarItems) = (try await itemTask, await similarTask ?? [])
            guard !Task.isCancelled else { return }
            model.error = nil; model.item = fresh; model.similar = similarItems
            store.prefetchDetailArtwork(item: fresh, similar: similarItems)

            if fresh.isSeries {
                async let seasonsTask = client.seasons(series: fresh.id)
                async let nextUpTask = try? client.nextUp(series: fresh.id).first
                let (seasons, nextUp) = (try await seasonsTask, await nextUpTask)
                guard !Task.isCancelled else { return }
                model.seasons = seasons; model.nextUpEpisode = nextUp
                await store.saveCachedDetail(
                    MetadataCache.ItemDetailEntry(item: fresh, similar: similarItems, seasons: seasons, nextUp: nextUp, cachedAt: Date()),
                    itemID: targetID
                )
                let focused = initial.type == "Episode" ? initial : nextUp
                if !preserveSelection || model.seasonID.isEmpty {
                    model.preferredEpisodeID = focused?.id
                    model.seasonID = DetailLogic.preferredSeasonID(seasons: seasons, nextUp: focused) ?? ""
                } else {
                    await loadEpisodes(forceRefresh: true)
                }
            } else {
                await store.saveCachedDetail(
                    MetadataCache.ItemDetailEntry(item: fresh, similar: similarItems, seasons: [], nextUp: nil, cachedAt: Date()),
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
        let previousSelected = model.selectedEpisode?.id
        let cached = await store.cachedEpisodes(seriesID: item.id, seasonID: season)
        guard model.seasonID == season, !Task.isCancelled else { return }
        if let cached {
            model.episodes = cached.episodes
            model.selectedEpisode = DetailLogic.preferredEpisode(in: cached.episodes, preferredID: model.preferredEpisodeID ?? previousSelected)
            model.preferredEpisodeID = nil
            if !forceRefresh, MetadataCache.isFresh(cached.cachedAt, ttl: MetadataCache.episodesTTL) { return }
        }
        guard let client = store.client else { return }
        model.loadingEpisodes = model.episodes.isEmpty
        defer { if model.seasonID == season { model.loadingEpisodes = false } }
        do {
            let episodes = try await client.episodes(series: item.id, season: season)
            guard model.seasonID == season, !Task.isCancelled else { return }
            model.episodes = episodes
            model.selectedEpisode = DetailLogic.preferredEpisode(in: episodes, preferredID: model.preferredEpisodeID ?? previousSelected)
            model.preferredEpisodeID = nil
            await store.saveCachedEpisodes(episodes, seriesID: item.id, seasonID: season)
        } catch {
            if !Task.isCancelled && cached == nil { model.error = error.localizedDescription }
        }
    }

    private func loadSelectedEpisodeSources() async {
        guard item.isSeries, let episode = model.selectedEpisode, let client = store.client else { return }
        model.sourceID = ""; model.sources = []
        do {
            let sources = try await client.playbackInfo(item: episode.id, policy: store.policy).mediaSources ?? []
            guard !Task.isCancelled, model.selectedEpisode?.id == episode.id else { return }
            model.sources = sources
        } catch {
            if !Task.isCancelled, model.selectedEpisode?.id == episode.id { model.sources = [] }
        }
    }
}
#endif

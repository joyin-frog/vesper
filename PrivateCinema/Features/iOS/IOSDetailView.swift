#if os(iOS)
import SwiftUI

struct IOSDetailView: View {
    @ObservedObject var store: VesperStore
    let initial: JellyfinItem
    var refreshToken: UUID = UUID()
    var ambientTint: AmbientTint = .neutral
    let onPlay: (JellyfinItem, String?, Bool) -> Void
    let onNavigate: (IOSDestination) -> Void
    var onAmbientImage: ((PlatformImage, String) -> Void)? = nil

    @StateObject private var model = DetailModel()
    @ObservedObject private var enrichment = EnrichmentCoordinator.shared
    @ObservedObject private var personalRatings = PersonalRatingStore.shared
    @ObservedObject private var externalRatings = ExternalRatingsCoordinator.shared
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var colorScheme

    @State private var overviewExpanded = false
    @State private var scrollOffset: CGFloat = 0

    private var isRegular: Bool { horizontalSizeClass == .regular }
    private var sidePadding: CGFloat { IOSGridLayout.sidePadding(isRegular: isRegular) }
    private var isLightMode: Bool { colorScheme == .light }
    private var navBarVisible: Bool { scrollOffset > 180 }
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
        GeometryReader { proxy in
            let topInset = proxy.safeAreaInsets.top
            let heroHeight: CGFloat = isRegular
                ? min(max((proxy.size.width * 0.44).rounded(), 440), 540)
                : min(max((proxy.size.height * 0.54 + topInset * 0.4).rounded(), 420), 520)

            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    heroHeader(height: heroHeight)
                        .background(BrowseScrollOffsetReader(coordinateSpaceName: "iosDetailScroll"))

                    VStack(alignment: .leading, spacing: 28) {
                        if let error = model.error {
                            Label(error, systemImage: "exclamationmark.circle")
                                .font(.footnote)
                                .foregroundStyle(Cinema.amber)
                        }

                        if let overview = item.overview?.trimmingCharacters(in: .whitespacesAndNewlines), !overview.isEmpty {
                            overviewSection(overview)
                        } else if let record = personalRatings.record(for: item.id), record.hasNote {
                            quietNoteLine(record: record) { model.showingItemNote = true }
                        }

                        if item.isSeries { episodeSection }

                        if let people = item.people, !people.isEmpty {
                            let uniquePeople = DetailLogic.deduplicatedPeople(people, limit: 24)
                            if !uniquePeople.isEmpty { castSection(uniquePeople) }
                        }

                        if !model.similar.isEmpty { similarSection(model.similar) }
                    }
                    .padding(.horizontal, sidePadding)
                }
                .padding(.bottom, 48)
            }
            .coordinateSpace(name: "iosDetailScroll")
            .onPreferenceChange(BrowseScrollOffsetKey.self) { offset in
                scrollOffset = offset
            }
            .ignoresSafeArea(edges: .top)
        }
        .background(Color.clear)
        .navigationTitle(navBarVisible ? item.title : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(navBarVisible ? .visible : .hidden, for: .navigationBar)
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
                            .padding(.top, 10)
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
                navTitle: "评分与感想",
                noteTitle: "感想",
                target: item,
                parentSeries: nil
            ) { model.showingItemNote = false }
        }
        .sheet(isPresented: $model.showingSeasonNote) {
            if let activeSeason = model.seasons.first(where: { $0.id == model.seasonID }) {
                personalRatingSheet(
                    navTitle: activeSeason.name,
                    noteTitle: "感想",
                    target: activeSeason,
                    parentSeries: item
                ) { model.showingSeasonNote = false }
            }
        }
    }

    // MARK: - Full-Bleed Edge-to-Edge Hero

    private func heroHeader(height: CGFloat) -> some View {
        let isWatched = item.userData?.played == true
        let isFavorite = item.userData?.isFavorite == true
        let canResume = primaryPlayTarget.progress > 0 && primaryPlayTarget.userData?.played != true
        let myRecord = personalRatings.record(for: item.id)
        let hasBackdrop = !(item.backdropImageTags ?? []).isEmpty || item.id.hasPrefix("demo-")

        let useWideArtwork = isRegular || hasBackdrop

        return ZStack(alignment: isRegular ? .bottomLeading : .bottom) {
            AmbientDiffractionBackdrop(
                item: item,
                client: store.client,
                cacheServerAddress: store.cacheServerAddress,
                wide: useWideArtwork,
                tint: ambientTint,
                sharpHeightRatio: 0.86,
                blurRadius: 62,
                bottomBlend: .continuousImmersion,
                leftReadabilityScrim: isRegular,
                onImageLoaded: { image in
                    onAmbientImage?(image, "\(item.id)-\(useWideArtwork ? "wide" : "poster")")
                }
            )

            if isRegular {
                regularHeroOverlay(isWatched: isWatched, isFavorite: isFavorite, canResume: canResume, myRecord: myRecord)
            } else {
                compactHeroOverlay(isWatched: isWatched, isFavorite: isFavorite, canResume: canResume, myRecord: myRecord)
            }
        }
        .frame(height: height)
        .clipped()
    }

    private func compactHeroOverlay(
        isWatched: Bool,
        isFavorite: Bool,
        canResume: Bool,
        myRecord: PersonalRatingRecord?
    ) -> some View {
        VStack(spacing: 14) {
            MediaLogo(
                item: item,
                client: store.client,
                showTitleFallback: true,
                alignment: .center,
                maxWidth: 280,
                maxHeight: 68,
                titleSize: 30
            )
            .padding(.horizontal, 12)

            metadataStrip(centered: true)
                .shadow(color: .black.opacity(0.55), radius: 6, y: 1)

            primaryPlayButton(canResume: canResume, fullWidth: true)

            HStack(spacing: 12) {
                Button {
                    IOSHaptics.light()
                    Task { model.item = await store.mark(item, favorite: !isFavorite) ?? item }
                } label: {
                    Image(systemName: isFavorite ? "heart.fill" : "heart")
                        .foregroundStyle(isFavorite ? Color.red.opacity(0.95) : Color.white)
                }
                .buttonStyle(IOSGlassCircleButtonStyle(size: 46, overArtwork: true))
                .disabled(!canPlay).opacity(canPlay ? 1 : 0.4)
                .accessibilityLabel(isFavorite ? "取消收藏" : "收藏")

                Button {
                    IOSHaptics.light()
                    Task { model.item = await store.mark(item, watched: !isWatched) ?? item }
                } label: {
                    Image(systemName: isWatched ? "checkmark" : "eye")
                }
                .buttonStyle(IOSGlassCircleButtonStyle(size: 46, overArtwork: true))
                .disabled(!canPlay).opacity(canPlay ? 1 : 0.4)
                .accessibilityLabel(isWatched ? "标为未看" : "标为已看")

                if item.type != "BoxSet" {
                    if let stars = myRecord?.formattedStars {
                        Button {
                            IOSHaptics.light()
                            model.showingItemNote = true
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "star.fill")
                                    .foregroundStyle(RatingPalette.starActive)
                                Text(stars).monospacedDigit()
                            }
                        }
                        .buttonStyle(IOSSecondaryCTAStyle(overArtwork: true))
                        .accessibilityLabel("评分 \(stars)")
                    } else {
                        Button {
                            IOSHaptics.light()
                            model.showingItemNote = true
                        } label: {
                            Image(systemName: "star")
                        }
                        .buttonStyle(IOSGlassCircleButtonStyle(size: 46, overArtwork: true))
                        .accessibilityLabel("评分")
                    }
                }

                if activeSource != nil {
                    if model.sources.count > 1 {
                        Button {
                            IOSHaptics.light()
                            model.showingSpecs = true
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "film.stack")
                                Text("\(model.sources.count)").monospacedDigit()
                            }
                        }
                        .buttonStyle(IOSSecondaryCTAStyle(overArtwork: true))
                        .accessibilityLabel("版本与规格")
                    } else {
                        Button {
                            IOSHaptics.light()
                            model.showingSpecs = true
                        } label: {
                            Image(systemName: "film.stack")
                        }
                        .buttonStyle(IOSGlassCircleButtonStyle(size: 46, overArtwork: true))
                        .accessibilityLabel("媒体规格")
                    }
                }
            }
        }
        .padding(.horizontal, sidePadding)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity)
        .environment(\.colorScheme, .dark)
    }

    private func regularHeroOverlay(
        isWatched: Bool,
        isFavorite: Bool,
        canResume: Bool,
        myRecord: PersonalRatingRecord?
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            MediaLogo(
                item: item,
                client: store.client,
                showTitleFallback: true,
                alignment: .leading,
                maxWidth: 420,
                maxHeight: 84,
                titleSize: 38
            )

            metadataStrip(centered: false)
                .shadow(color: .black.opacity(0.55), radius: 6, y: 1)

            HStack(spacing: 12) {
                primaryPlayButton(canResume: canResume, fullWidth: false)

                Button {
                    IOSHaptics.light()
                    Task { model.item = await store.mark(item, favorite: !isFavorite) ?? item }
                } label: {
                    Image(systemName: isFavorite ? "heart.fill" : "heart")
                        .foregroundStyle(isFavorite ? Color.red.opacity(0.95) : Color.white)
                }
                .buttonStyle(IOSGlassCircleButtonStyle(size: 50, overArtwork: true))
                .disabled(!canPlay).opacity(canPlay ? 1 : 0.4)
                .accessibilityLabel(isFavorite ? "取消收藏" : "收藏")

                Button {
                    IOSHaptics.light()
                    Task { model.item = await store.mark(item, watched: !isWatched) ?? item }
                } label: {
                    Image(systemName: isWatched ? "checkmark" : "eye")
                }
                .buttonStyle(IOSGlassCircleButtonStyle(size: 50, overArtwork: true))
                .disabled(!canPlay).opacity(canPlay ? 1 : 0.4)
                .accessibilityLabel(isWatched ? "标为未看" : "标为已看")

                if item.type != "BoxSet" {
                    if let stars = myRecord?.formattedStars {
                        Button {
                            IOSHaptics.light()
                            model.showingItemNote = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "star.fill")
                                    .foregroundStyle(RatingPalette.starActive)
                                Text(stars).monospacedDigit()
                            }
                        }
                        .buttonStyle(IOSSecondaryCTAStyle(overArtwork: true))
                        .accessibilityLabel("评分 \(stars)")
                    } else {
                        Button {
                            IOSHaptics.light()
                            model.showingItemNote = true
                        } label: {
                            Image(systemName: "star")
                        }
                        .buttonStyle(IOSGlassCircleButtonStyle(size: 50, overArtwork: true))
                        .accessibilityLabel("评分")
                    }
                }

                if activeSource != nil {
                    if model.sources.count > 1 {
                        Button {
                            IOSHaptics.light()
                            model.showingSpecs = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "film.stack")
                                Text("\(model.sources.count)").monospacedDigit()
                            }
                        }
                        .buttonStyle(IOSSecondaryCTAStyle(overArtwork: true))
                        .accessibilityLabel("版本与规格")
                    } else {
                        Button {
                            IOSHaptics.light()
                            model.showingSpecs = true
                        } label: {
                            Image(systemName: "film.stack")
                        }
                        .buttonStyle(IOSGlassCircleButtonStyle(size: 50, overArtwork: true))
                        .accessibilityLabel("媒体规格")
                    }
                }
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, sidePadding)
        .padding(.bottom, 26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private func primaryPlayButton(canResume: Bool, fullWidth: Bool) -> some View {
        if !canPlay {
            Button {} label: {
                Label("离线", systemImage: "wifi.slash")
            }
            .buttonStyle(IOSSecondaryCTAStyle(overArtwork: true, fullWidth: fullWidth))
            .disabled(true)
            .opacity(0.65)
        } else if canResume {
            Button {
                IOSHaptics.medium()
                onPlay(primaryPlayTarget, selectedSourceID, false)
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "play.fill").font(.subheadline.weight(.bold))
                    Text(primaryPlayLabel(canResume: true))
                    if let remaining = primaryResumeRemainingText {
                        Text("·").opacity(0.45)
                        Text(remaining).font(.subheadline.weight(.medium).monospacedDigit()).opacity(0.82)
                    }
                }
            }
            .buttonStyle(IOSResumeCTAStyle(progress: primaryPlayTarget.progress, fullWidth: fullWidth))
        } else {
            Button {
                IOSHaptics.medium()
                onPlay(primaryPlayTarget, selectedSourceID, false)
            } label: {
                Label(primaryPlayLabel(canResume: false), systemImage: "play.fill")
            }
            .buttonStyle(IOSPrimaryCTAStyle(overArtwork: true, fullWidth: fullWidth))
        }
    }

    private func metadataStrip(centered: Bool) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                if let year = item.productionYear {
                    Button { onNavigate(.discover(.year(year))) } label: {
                        Text(String(year)).fontWeight(.semibold).foregroundStyle(Color.white.opacity(0.96))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("浏览 \(year) 年作品")
                }

                let genres = Array((item.genres ?? []).prefix(3))
                if !genres.isEmpty {
                    metaDot
                    ForEach(Array(genres.enumerated()), id: \.element) { idx, genre in
                        if idx > 0 { Text("/").foregroundStyle(Color.white.opacity(0.45)) }
                        Button { onNavigate(.discover(.genre(genre))) } label: {
                            Text(genre).foregroundStyle(Color.white.opacity(0.86))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("浏览 \(genre) 类型")
                    }
                }

                if item.isSeries, !model.seasons.isEmpty {
                    metaDot
                    Text("\(model.seasons.count) 季").foregroundStyle(Color.white.opacity(0.84))
                } else if item.seconds > 0 {
                    metaDot
                    Text(DetailLogic.formattedDuration(seconds: item.seconds)).foregroundStyle(Color.white.opacity(0.84))
                }

                if let fetched = externalRatings.ratings(for: item.id), !fetched.isEmpty {
                    metaDot
                    Button { model.showingExternalRatings = true } label: {
                        HStack(spacing: 8) {
                            ForEach(fetched.heroEntries.prefix(3)) { entry in
                                HStack(spacing: 4) {
                                    ExternalRatingBrandMark(source: entry.source)
                                    Text(entry.compactDisplayValue)
                                        .font(.footnote.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(Color.white.opacity(0.96))
                                }
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("查看外部评分")
                } else if let rating = item.communityRating {
                    metaDot
                    Text("★ \(rating.formatted(.number.precision(.fractionLength(1))))")
                        .foregroundStyle(Color.white.opacity(0.90))
                }

                if let source = activeSource {
                    let tags = DetailLogic.specSummaryTags(for: source)
                    Button { model.showingSpecs = true } label: {
                        Text(tags.joined(separator: " · "))
                            .font(.caption2.weight(.semibold).monospaced())
                            .foregroundStyle(Color.white.opacity(0.92))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: Cinema.radiusXS, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("查看媒体规格与片源")
                }
            }
            .font(.footnote.monospacedDigit())
            .frame(minWidth: centered ? nil : 0)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var metaDot: some View {
        Text("·").foregroundStyle(Color.white.opacity(0.45))
    }

    // MARK: - Editorial Sections

    private func overviewSection(_ overview: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(overview)
                .font(.callout)
                .foregroundStyle(Cinema.secondary)
                .lineSpacing(5)
                .lineLimit(overviewExpanded ? nil : 4)
                .onTapGesture {
                    if overview.count > 100 {
                        withAnimation(.easeOut(duration: 0.2)) { overviewExpanded.toggle() }
                    }
                }

            if overview.count > 100 {
                Button(overviewExpanded ? "收起" : "展开") {
                    withAnimation(.easeOut(duration: 0.2)) { overviewExpanded.toggle() }
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Cinema.text)
                .frame(minHeight: 32)
            }

            if let record = personalRatings.record(for: item.id), record.hasNote {
                quietNoteLine(record: record) { model.showingItemNote = true }
            }
        }
    }

    private func quietNoteLine(record: PersonalRatingRecord, onTap: @escaping () -> Void) -> some View {
        Button(action: onTap) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Rectangle().fill(Cinema.cardBorder(0.32)).frame(width: 2.5)
                Text("“\(record.trimmedNote)”")
                    .font(.footnote).foregroundStyle(Cinema.secondary)
                    .lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text(record.ratedAt.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits)))
                    .font(.caption.monospacedDigit()).foregroundStyle(Cinema.muted)
            }
            .padding(.vertical, 6)
            .fixedSize(horizontal: false, vertical: true)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("编辑我的观影感想")
    }

    private var episodeSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                Text("剧集")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Cinema.text)
                Spacer(minLength: 8)
                if let activeSeason = model.seasons.first(where: { $0.id == model.seasonID }) {
                    let rec = personalRatings.record(for: activeSeason.id)
                    Button {
                        IOSHaptics.light()
                        model.showingSeasonNote = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: (rec?.rating10 ?? 0) > 0 ? "star.fill" : "star")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle((rec?.rating10 ?? 0) > 0 ? RatingPalette.starActive : Cinema.secondary)
                            Text(rec?.formattedStars ?? "季评")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(Cinema.secondary)
                        }
                        .padding(.horizontal, 12).frame(height: 32)
                        .background(Cinema.tonalFill, in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("为 \(activeSeason.name) 评分")
                }
                if !model.episodes.isEmpty {
                    Text("\(model.episodes.count) 集")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(Cinema.muted)
                }
            }

            if !model.seasons.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(model.seasons) { season in
                            let active = model.seasonID == season.id
                            Button {
                                IOSHaptics.selection()
                                model.seasonID = season.id
                            } label: {
                                Text(season.name)
                                    .font(.subheadline.weight(active ? .semibold : .medium))
                                    .foregroundStyle(active ? Cinema.primaryText : Cinema.text)
                                    .padding(.horizontal, 16)
                                    .frame(height: 36)
                                    .background(active ? Cinema.primaryFill : Cinema.surface, in: Capsule())
                                    .overlay {
                                        if !active {
                                            Capsule().strokeBorder(Cinema.cardBorder(0.12), lineWidth: Cinema.hairlineWidth)
                                        }
                                    }
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(season.name)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }

            if model.episodes.isEmpty {
                if model.loadingEpisodes {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                } else {
                    Text("暂无剧集")
                        .font(.subheadline)
                        .foregroundStyle(Cinema.secondary)
                        .padding(.vertical, 12)
                }
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(model.episodes.enumerated()), id: \.element.id) { idx, episode in
                        if idx > 0 {
                            Divider().overlay(Cinema.cardBorder(0.08))
                        }
                        IOSEpisodeRow(
                            episode: episode,
                            client: store.client,
                            cacheServerAddress: store.cacheServerAddress,
                            isNextUp: model.nextUpEpisode?.id == episode.id,
                            canPlay: canPlay,
                            isRegular: isRegular,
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

    private func castSection(_ people: [JellyfinItem.Person]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("演职员")
                .font(.title3.weight(.bold))
                .foregroundStyle(Cinema.text)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(people) { person in
                        IOSPersonCard(
                            person: person,
                            subtitle: DetailLogic.personSubtitle(person),
                            client: store.client,
                            fallbackAvatarURL: enrichment.fallbackPersonAvatarURL(for: person, in: item.id)
                        ) { onNavigate(.person(person)) }
                    }
                }
                .padding(.vertical, 2)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func similarSection(_ items: [JellyfinItem]) -> some View {
        let cardWidth = IOSGridLayout.shelfPosterWidth(isRegular: isRegular)
        return VStack(alignment: .leading, spacing: 14) {
            Text("相似推荐")
                .font(.title3.weight(.bold))
                .foregroundStyle(Cinema.text)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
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
                .scrollTargetLayout()
                .padding(.vertical, 2)
            }
            .scrollTargetBehavior(.viewAligned)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Sheets

    private func personalRatingSheet(
        navTitle: String,
        noteTitle: String,
        target: JellyfinItem,
        parentSeries: JellyfinItem?,
        onDismiss: @escaping () -> Void
    ) -> some View {
        let record = personalRatings.record(for: target.id)
        return NavigationStack {
            VStack(spacing: 18) {
                PersonalStarRatingStrip(
                    rating10: record?.rating10,
                    hasNote: record?.hasNote == true,
                    starSize: 24,
                    onDarkBackdrop: false,
                    compact: false,
                    onRate: { personalRatings.setRating($0, for: target, parentSeries: parentSeries) },
                    onToggleNote: {}
                )
                PersonalNotePopoverView(
                    title: noteTitle,
                    rating10: record?.rating10,
                    initialNote: record?.note ?? "",
                    showHeader: false,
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
            .padding(.top, 20)
            .frame(maxWidth: .infinity)
            .background(Cinema.background.ignoresSafeArea())
            .navigationTitle(navTitle)
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }

    private var mediaSpecsSheet: some View {
        NavigationStack {
            List {
                if model.sources.count > 1 {
                    Section("版本") {
                        versionRow(title: "自动", tag: "")
                        ForEach(model.sources) { source in
                            versionRow(title: source.name ?? source.container?.uppercased() ?? "媒体源", tag: source.id)
                        }
                    }
                    .listRowBackground(Cinema.surface)
                }

                if let source = activeSource {
                    Section(source.container?.uppercased() ?? "流") {
                        ForEach(source.mediaStreams ?? [], id: \.index) { stream in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(DetailLogic.streamTypeLabel(stream.type))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Cinema.muted)
                                    .frame(width: 36, alignment: .leading)
                                Text(stream.displayTitle ?? stream.codec?.uppercased() ?? "–")
                                    .font(.subheadline)
                                    .foregroundStyle(Cinema.text)
                            }
                        }
                    }
                    .listRowBackground(Cinema.surface)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Cinema.background.ignoresSafeArea())
            .navigationTitle("媒体规格")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { model.showingSpecs = false } } }
        }
    }

    private func versionRow(title: String, tag: String) -> some View {
        Button {
            IOSHaptics.selection()
            model.sourceID = tag
        } label: {
            HStack {
                Text(title).font(.body).foregroundStyle(Cinema.text)
                Spacer()
                if model.sourceID == tag {
                    Image(systemName: "checkmark").font(.subheadline.weight(.semibold)).foregroundStyle(Cinema.text)
                }
            }
        }
    }

    // MARK: - Helpers & Loading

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

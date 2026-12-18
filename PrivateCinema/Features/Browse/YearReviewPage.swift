#if os(macOS)
import SwiftUI

struct YearReviewPage: View {
    @ObservedObject var store: VesperStore
    let show: (JellyfinItem) -> Void
    var onReconnect: (() -> Void)? = nil
    @StateObject private var model = YearReviewModel()
    @ObservedObject private var personalRatings = PersonalRatingStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum FilterKind: String, CaseIterable, Hashable {
        case all = "全部"
        case movies = "电影"
        case series = "剧集"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                headerRow
                    .padding(.top, Cinema.toolbarHeight + 16)

                if let exportMessage = model.exportMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Cinema.online)
                        Text(exportMessage)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Cinema.text)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .modifier(TonalPanel(radius: Cinema.radiusMD, color: Cinema.surface))
                }

                if model.loading && model.summary == nil {
                    VStack(spacing: 12) {
                        ProgressView()
                            .controlSize(.regular)
                            .tint(.white)
                        Text("正在读取 Jellyfin 观影记录…")
                            .font(.system(size: 13))
                            .foregroundStyle(Cinema.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 96)
                } else if let error = model.error {
                    ContentUnavailableView {
                        Label("无法载入年度回顾", systemImage: "exclamationmark.circle")
                    } description: {
                        Text(error)
                    } actions: {
                        HStack(spacing: 10) {
                            Button("重试") { Task { await load() } }
                                .buttonStyle(CinemaButtonStyle())
                            if let onReconnect {
                                Button("重新登录", action: onReconnect)
                                    .buttonStyle(CinemaButtonStyle(primary: true))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 64)
                } else if let summary = model.summary {
                    if summary.isEmpty {
                        ContentUnavailableView {
                            Label("\(String(summary.year)) 年暂无已看记录", systemImage: "sparkles.rectangle.stack")
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 72)
                    } else {
                        statsGrid(summary)
                        if !summary.topRated.isEmpty {
                            topRatedSection(summary.topRated, hasPersonal: summary.hasPersonalTopRated)
                        }
                        if !summary.personalNotes.isEmpty {
                            personalNotesSection(summary.personalNotes)
                        }
                        posterWallSection(summary)
                    }
                }
            }
            .frame(maxWidth: 1080, alignment: .leading)
            .padding(.horizontal, Cinema.sidePadding)
            .padding(.bottom, 96)
            .frame(maxWidth: .infinity, alignment: .center)
            .background(alignment: .top) {
                BrowseScrollOffsetReader(coordinateSpaceName: "yearReviewScroll")
            }
            .overlayVerticalScrollBar()
        }
        .coordinateSpace(name: "yearReviewScroll")
        .task(id: "\(store.connected)-\(store.demo)-\(store.session?.userID ?? "")") {
            await load()
        }
        .onChange(of: model.selectedYear) { _, _ in
            model.rebuildSummary(personalRatings: personalRatings.records)
        }
        .onChange(of: personalRatings.records) { _, newRecords in
            model.rebuildSummary(personalRatings: newRecords)
        }
    }

    private var headerRow: some View {
        HStack(alignment: .bottom, spacing: 14) {
            Text("\(String(model.selectedYear)) 年度观影回顾")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(Cinema.text)

            Spacer(minLength: 12)

            if !model.availableYears.isEmpty {
                Picker("年份", selection: $model.selectedYear) {
                    ForEach(model.availableYears, id: \.self) { year in
                        Text("\(String(year)) 年").tag(year)
                    }
                }
                .pickerStyle(.menu)
                .fixedSize()
            }

            if let summary = model.summary, !summary.isEmpty {
                Button {
                    export(summary: summary, format: .longPoster)
                } label: {
                    Label(model.exporting ? "导出中…" : "导出长图", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(CinemaButtonStyle(primary: true))
                .disabled(model.exporting)

                Button {
                    export(summary: summary, format: .wallpaper16x9)
                } label: {
                    Label("16:9 壁纸", systemImage: "photo")
                }
                .buttonStyle(CinemaButtonStyle())
                .disabled(model.exporting)
            }
        }
    }

    private func statsGrid(_ summary: YearReviewSummary) -> some View {
        let topGenreText = summary.topGenres.first?.name ?? "暂无"
        let secondaryGenres = summary.topGenres.dropFirst().map(\.name).joined(separator: " / ")
        return HStack(spacing: 12) {
            statCard(title: "看过电影", value: "\(summary.movies.count)", detail: "部")
            statCard(title: "看过剧集", value: "\(summary.series.count)", detail: "部")
            statCard(title: "累计单集", value: "\(summary.totalEpisodesWatched)", detail: "集")
            statCard(title: "偏爱类型", value: topGenreText, detail: secondaryGenres.isEmpty ? "年度 Top" : secondaryGenres)
        }
    }

    private func statCard(title: String, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Cinema.muted)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value)
                    .font(.system(size: 24, weight: .bold, design: .monospaced))
                    .foregroundStyle(Cinema.text)
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(Cinema.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(TonalPanel(radius: Cinema.radiusLG, color: Cinema.surface))
    }

    private func topRatedSection(_ entries: [YearReviewEntry], hasPersonal: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(hasPersonal ? "年度挚爱" : "年度高分精选")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Cinema.text)

            HStack(spacing: 12) {
                ForEach(entries) { entry in
                    Button {
                        show(entry.item)
                    } label: {
                        HStack(spacing: 12) {
                            MediaArtwork(
                                item: entry.item,
                                client: store.client,
                                cacheServerAddress: store.cacheServerAddress,
                                wide: false
                            )
                            .frame(width: 48, height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusXS, style: .continuous))

                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.item.title)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Cinema.text)
                                    .lineLimit(1)
                                if let personalStars = entry.formattedPersonalStars {
                                    Text("★ \(personalStars)")
                                        .font(.system(size: 11, weight: .semibold, design: .monospaced).monospacedDigit())
                                        .foregroundStyle(RatingPalette.starActive)
                                } else if let rating = entry.item.communityRating {
                                    Text("评分 \(rating.formatted(.number.precision(.fractionLength(1))))")
                                        .font(.system(size: 11, weight: .semibold, design: .monospaced).monospacedDigit())
                                        .foregroundStyle(Cinema.ink(0.84))
                                }
                                if let note = entry.personalNote, !note.isEmpty {
                                    Text("“\(note)”")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Cinema.secondary)
                                        .lineLimit(1)
                                } else if let genres = entry.item.genres?.prefix(2).joined(separator: " / "), !genres.isEmpty {
                                    Text(genres)
                                        .font(.system(size: 11))
                                        .foregroundStyle(Cinema.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .modifier(TonalPanel(radius: Cinema.radiusMD, color: Cinema.surface))
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .accessibilityLabel(entry.item.title)
                }
            }
        }
    }

    private func personalNotesSection(_ notes: [PersonalRatingRecord]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("年度影评摘录")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Cinema.text)

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 260, maximum: 520), spacing: 12)],
                spacing: 12
            ) {
                ForEach(notes) { record in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(record.displayTitle)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Cinema.text)
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            if let stars = record.formattedStars {
                                Text("★ \(stars)")
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced).monospacedDigit())
                                    .foregroundStyle(RatingPalette.starActive)
                            }
                        }
                        Text("“\(record.trimmedNote)”")
                            .font(.system(size: 12))
                            .foregroundStyle(Cinema.secondary)
                            .lineLimit(3)
                            .lineSpacing(3)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .modifier(TonalPanel(radius: Cinema.radiusMD, color: Cinema.surface))
                }
            }
        }
    }

    private func posterWallSection(_ summary: YearReviewSummary) -> some View {
        let displayed: [YearReviewEntry] = switch model.filter {
        case .all: summary.allEntries
        case .movies: summary.movies
        case .series: summary.series
        }

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("年度海报墙")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Cinema.text)

                HStack(spacing: 6) {
                    ForEach(FilterKind.allCases, id: \.self) { kind in
                        let active = model.filter == kind
                        Button {
                            model.filter = kind
                        } label: {
                            Text(kind.rawValue)
                                .font(.system(size: 12, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? Cinema.primaryText : Cinema.ink(0.72))
                                .padding(.horizontal, 12)
                                .frame(height: 28)
                                .background(active ? Cinema.primaryFill : Cinema.tonalFill, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                    }
                }

                Spacer()

                Text("\(displayed.count) 部")
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(Cinema.muted)
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 132, maximum: 172), spacing: 16)],
                alignment: .leading,
                spacing: 20
            ) {
                ForEach(displayed) { entry in
                    YearReviewPosterTile(
                        entry: entry,
                        client: store.client,
                        cacheServerAddress: store.cacheServerAddress,
                        reduceMotion: reduceMotion,
                        onSelect: { show(entry.item) }
                    )
                }
            }
        }
    }

    private func export(summary: YearReviewSummary, format: YearReviewExportFormat) {
        model.exporting = true
        model.exportMessage = nil
        Task {
            let message = await YearReviewExporter.export(summary: summary, format: format, store: store)
            model.exporting = false
            model.exportMessage = message
        }
    }

    private func load() async {
        model.loading = true
        model.error = nil
        model.exportMessage = nil
        defer { model.loading = false }

        if store.demo {
            let nowISO = ISO8601DateFormatter().string(from: Date())
            var demoMovies: [JellyfinItem] = []
            var demoEpisodes: [JellyfinItem] = []
            var lookup: [String: JellyfinItem] = [:]
            for item in VesperDemo.items {
                var copy = item
                var ud = copy.userData ?? .init()
                ud.played = true
                ud.lastPlayedDate = nowISO
                copy.userData = ud
                if copy.isSeries {
                    lookup[copy.id] = copy
                    let ep = JellyfinItem(
                        id: "\(copy.id)-ep1",
                        name: "第 1 集",
                        type: "Episode",
                        productionYear: copy.productionYear,
                        communityRating: copy.communityRating,
                        genres: copy.genres,
                        seriesName: copy.name,
                        seriesId: copy.id,
                        imageTags: copy.imageTags,
                        userData: ud
                    )
                    demoEpisodes.append(ep)
                } else {
                    demoMovies.append(copy)
                }
            }
            model.applyLoaded(
                movies: demoMovies,
                episodes: demoEpisodes,
                seriesLookup: lookup,
                personalRatings: personalRatings.records
            )
            return
        }

        guard let client = store.client else {
            model.error = "请先连接 Jellyfin 服务器以读取年度观影记录。"
            return
        }

        do {
            async let moviesPage = client.playedItems(includeItemTypes: "Movie", start: 0, limit: 400)
            async let episodesPage = client.playedItems(includeItemTypes: "Episode", start: 0, limit: 600)
            let (movies, episodes) = (try await moviesPage.items, try await episodesPage.items)

            var lookup: [String: JellyfinItem] = [:]
            for item in store.indexedLibraryItems where item.isSeries {
                lookup[item.id] = item
            }

            // Fill missing series metadata for played episodes not yet present in the local index.
            let missingSeriesIDs = Set(episodes.compactMap(\.seriesId)).filter { lookup[$0] == nil }
            for seriesID in missingSeriesIDs.prefix(24) {
                if let detail = try? await client.item(id: seriesID) {
                    lookup[seriesID] = detail
                }
            }

            model.applyLoaded(
                movies: movies,
                episodes: episodes,
                seriesLookup: lookup,
                personalRatings: personalRatings.records
            )
        } catch {
            model.error = error.localizedDescription
        }
    }
}

private struct YearReviewPosterTile: View {
    let entry: YearReviewEntry
    let client: JellyfinClient?
    let cacheServerAddress: URL?
    let reduceMotion: Bool
    let onSelect: () -> Void
    @StateObject private var hover = HoverState()
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 7) {
                MediaArtwork(
                    item: entry.item,
                    client: client,
                    cacheServerAddress: cacheServerAddress,
                    wide: false
                )
                .aspectRatio(2.0 / 3.0, contentMode: .fill)
                .clipShape(RoundedRectangle(cornerRadius: Cinema.cardRadius, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if entry.watchedEpisodeCount > 0 {
                        Text("\(entry.watchedEpisodeCount) 集")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Cinema.text)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Cinema.capsule, in: Capsule())
                            .padding(8)
                            .allowsHitTesting(false)
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: Cinema.cardRadius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Cinema.cardBorder(hover.active ? 0.24 : 0.10), .clear],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: Cinema.hairlineWidth
                        )
                        .allowsHitTesting(false)
                }
                .shadow(
                    color: .black.opacity(Cinema.cardShadow(isLight: colorScheme == .light, hovered: hover.active).opacity),
                    radius: Cinema.cardShadow(isLight: colorScheme == .light, hovered: hover.active).radius,
                    y: Cinema.cardShadow(isLight: colorScheme == .light, hovered: hover.active).y
                )
                .offset(y: hover.active && !reduceMotion ? -4 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hover.active)

                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.item.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Cinema.text)
                        .lineLimit(1)
                    Text(Self.dateFormatter.string(from: entry.playedDate))
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(Cinema.secondary)
                        .lineLimit(1)
                }
            }
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hover.active = $0 }
    }

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "M 月 d 日看过"
        return df
    }()
}

@MainActor
private final class YearReviewModel: ObservableObject {
    @Published var selectedYear: Int = Calendar.current.component(.year, from: Date())
    @Published var availableYears: [Int] = []
    @Published var summary: YearReviewSummary?
    @Published var filter: YearReviewPage.FilterKind = .all
    @Published var loading = false
    @Published var error: String?
    @Published var exporting = false
    @Published var exportMessage: String?

    private var movies: [JellyfinItem] = []
    private var episodes: [JellyfinItem] = []
    private var seriesLookup: [String: JellyfinItem] = [:]

    func applyLoaded(
        movies: [JellyfinItem],
        episodes: [JellyfinItem],
        seriesLookup: [String: JellyfinItem],
        personalRatings: [String: PersonalRatingRecord] = [:]
    ) {
        self.movies = movies
        self.episodes = episodes
        self.seriesLookup = seriesLookup
        let currentYear = Calendar.current.component(.year, from: Date())
        let years = YearReviewLogic.availableYears(movies: movies, episodes: episodes, currentYear: currentYear)
        availableYears = years
        if !years.contains(selectedYear), let first = years.first {
            selectedYear = first
        }
        rebuildSummary(personalRatings: personalRatings)
    }

    func rebuildSummary(personalRatings: [String: PersonalRatingRecord] = [:]) {
        summary = YearReviewLogic.build(
            year: selectedYear,
            movies: movies,
            episodes: episodes,
            seriesLookup: seriesLookup,
            personalRatings: personalRatings
        )
    }
}
#endif

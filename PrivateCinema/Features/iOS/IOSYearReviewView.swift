#if os(iOS)
import SwiftUI
import UIKit

private final class IOSPhotoAlbumSaver: NSObject, @unchecked Sendable {
    private let completion: @MainActor @Sendable (Error?) -> Void

    init(completion: @escaping @MainActor @Sendable (Error?) -> Void) {
        self.completion = completion
    }

    @MainActor
    func save(_ image: UIImage) {
        UIImageWriteToSavedPhotosAlbum(image, self, #selector(handleSave(_:didFinishSavingWithError:contextInfo:)), nil)
    }

    @objc private func handleSave(
        _ image: UIImage,
        didFinishSavingWithError error: Error?,
        contextInfo: UnsafeRawPointer?
    ) {
        let cb = completion
        let capturedError = error
        Task { @MainActor in cb(capturedError) }
    }
}

@MainActor
private final class IOSYearReviewState: ObservableObject {
    @Published var selectedYear = Calendar.current.component(.year, from: Date())
    @Published var availableYears: [Int] = []
    @Published var summary: YearReviewSummary?
    @Published var filterIndex = 0
    @Published var loading = false
    @Published var error: String?
    @Published var exporting = false
    @Published var exportedURL: URL?
    @Published var statusMessage: String?

    private var movies: [JellyfinItem] = []
    private var episodes: [JellyfinItem] = []
    private var seriesLookup: [String: JellyfinItem] = [:]
    var activePhotoSaver: IOSPhotoAlbumSaver?

    func apply(
        movies: [JellyfinItem],
        episodes: [JellyfinItem],
        seriesLookup: [String: JellyfinItem],
        personalRatings: [String: PersonalRatingRecord]
    ) {
        self.movies = movies
        self.episodes = episodes
        self.seriesLookup = seriesLookup
        let currentYear = Calendar.current.component(.year, from: Date())
        availableYears = YearReviewLogic.availableYears(movies: movies, episodes: episodes, currentYear: currentYear)
        if !availableYears.contains(selectedYear), let first = availableYears.first {
            selectedYear = first
        }
        rebuild(personalRatings: personalRatings)
    }

    func rebuild(personalRatings: [String: PersonalRatingRecord]) {
        exportedURL = nil
        summary = YearReviewLogic.build(
            year: selectedYear,
            movies: movies,
            episodes: episodes,
            seriesLookup: seriesLookup,
            personalRatings: personalRatings
        )
    }
}

struct IOSYearReviewView: View {
    @ObservedObject var store: VesperStore
    let onNavigate: (IOSDestination) -> Void

    @StateObject private var model = IOSYearReviewState()
    @ObservedObject private var personalRatings = PersonalRatingStore.shared
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var isRegular: Bool { horizontalSizeClass == .regular }
    private var sidePadding: CGFloat { IOSGridLayout.sidePadding(isRegular: isRegular) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let msg = model.statusMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Cinema.online)
                        Text(msg)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Cinema.text)
                        Spacer()
                    }
                    .padding(12)
                    .modifier(TonalPanel(radius: Cinema.radiusMD, color: Cinema.surface))
                }

                if model.loading && model.summary == nil {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在读取 Jellyfin 观影记录…")
                            .font(.system(size: 13))
                            .foregroundStyle(Cinema.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80)
                } else if let error = model.error {
                    ContentUnavailableView {
                        Label("无法载入年度回顾", systemImage: "exclamationmark.circle")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("重试") { Task { await load() } }
                            .buttonStyle(CinemaButtonStyle())
                    }
                    .padding(.top, 56)
                } else if let summary = model.summary {
                    if summary.isEmpty {
                        ContentUnavailableView("\(String(summary.year)) 年暂无已看记录", systemImage: "sparkles.rectangle.stack")
                            .padding(.top, 64)
                    } else {
                        exportActionsRow(summary)
                        statsGrid(summary)
                        if !summary.topRated.isEmpty {
                            topRatedSection(summary.topRated, hasPersonal: summary.hasPersonalTopRated)
                        }
                        if !summary.personalNotes.isEmpty {
                            personalNotesSection(summary.personalNotes)
                        }
                        posterWall(summary)
                    }
                }
            }
            .padding(.horizontal, sidePadding)
            .padding(.top, 12)
            .padding(.bottom, 108)
            .overlayVerticalScrollBar()
        }
        .background(Cinema.background.ignoresSafeArea())
        .navigationTitle("\(String(model.selectedYear)) 年度回顾")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            if !model.availableYears.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("年份", selection: $model.selectedYear) {
                            ForEach(model.availableYears, id: \.self) { year in
                                Text("\(String(year)) 年").tag(year)
                            }
                        }
                    } label: {
                        Text("\(String(model.selectedYear)) 年")
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    }
                }
            }
        }
        .task(id: "\(store.connected)-\(store.demo)-\(store.session?.userID ?? "")") {
            await load()
        }
        .onChange(of: model.selectedYear) { _, _ in
            model.rebuild(personalRatings: personalRatings.records)
        }
    }

    private func exportActionsRow(_ summary: YearReviewSummary) -> some View {
        HStack(spacing: 10) {
            Button {
                Task { await renderExport(summary: summary, saveToPhotos: true) }
            } label: {
                Label(model.exporting ? "生成中…" : "存到相册", systemImage: "photo.badge.arrow.down")
            }
            .buttonStyle(CinemaButtonStyle(primary: true))
            .disabled(model.exporting)

            if let url = model.exportedURL {
                ShareLink(item: url) {
                    Label("分享海报", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(CinemaButtonStyle())
            } else {
                Button {
                    Task { await renderExport(summary: summary, saveToPhotos: false) }
                } label: {
                    Label("生成分享图", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(CinemaButtonStyle())
                .disabled(model.exporting)
            }
            Spacer(minLength: 0)
        }
    }

    private func statsGrid(_ summary: YearReviewSummary) -> some View {
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return LazyVGrid(columns: columns, spacing: 10) {
            statCard(title: "看过电影", value: "\(summary.movies.count)", unit: "部")
            statCard(title: "看过剧集", value: "\(summary.series.count)", unit: "部")
            statCard(title: "累计单集", value: "\(summary.totalEpisodesWatched)", unit: "集")
            statCard(title: "偏爱类型", value: summary.topGenres.first?.name ?? "多元", unit: "")
        }
    }

    private func statCard(title: String, value: String, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Cinema.muted)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 22, weight: .bold, design: .monospaced).monospacedDigit())
                    .foregroundStyle(Cinema.text)
                    .lineLimit(1)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 11))
                        .foregroundStyle(Cinema.secondary)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(TonalPanel(radius: Cinema.radiusMD, color: Cinema.surface))
    }

    private func topRatedSection(_ entries: [YearReviewEntry], hasPersonal: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(hasPersonal ? "年度挚爱" : "年度高分精选")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Cinema.text)

            VStack(spacing: 10) {
                ForEach(entries) { entry in
                    Button {
                        onNavigate(IOSDestination.forItem(entry.item))
                    } label: {
                        HStack(spacing: 12) {
                            MediaArtwork(item: entry.item, client: store.client, cacheServerAddress: store.cacheServerAddress, wide: false)
                                .frame(width: 44, height: 66)
                                .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusXS, style: .continuous))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.item.title)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Cinema.text)
                                    .lineLimit(1)
                                if let stars = entry.formattedPersonalStars {
                                    Text("★ \(stars)")
                                        .font(.system(size: 12, weight: .semibold, design: .monospaced).monospacedDigit())
                                        .foregroundStyle(RatingPalette.starActive)
                                } else if let rating = entry.item.communityRating {
                                    Text("评分 \(rating.formatted(.number.precision(.fractionLength(1))))")
                                        .font(.system(size: 12, weight: .semibold, design: .monospaced).monospacedDigit())
                                        .foregroundStyle(Cinema.secondary)
                                }
                            }
                            Spacer()
                        }
                        .padding(10)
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
        VStack(alignment: .leading, spacing: 10) {
            Text("年度影评摘录")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Cinema.text)

            VStack(spacing: 8) {
                ForEach(notes) { record in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(record.displayTitle)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Cinema.text)
                                .lineLimit(1)
                            Spacer()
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
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .modifier(TonalPanel(radius: Cinema.radiusMD, color: Cinema.surface))
                }
            }
        }
    }

    private func posterWall(_ summary: YearReviewSummary) -> some View {
        let entries: [YearReviewEntry] = switch model.filterIndex {
        case 1: summary.movies
        case 2: summary.series
        default: summary.allEntries
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("年度海报墙")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Cinema.text)
                Spacer()
                Text("\(entries.count) 部")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(Cinema.muted)
            }

            HStack(spacing: 8) {
                yearFilterPill("全部", index: 0)
                yearFilterPill("电影", index: 1)
                yearFilterPill("剧集", index: 2)
            }

            LazyVGrid(columns: IOSGridLayout.posterColumns(isRegular: isRegular), spacing: 16) {
                ForEach(entries) { entry in
                    IOSPosterCard(
                        item: entry.item,
                        client: store.client,
                        cacheServerAddress: store.cacheServerAddress,
                        onSelect: { onNavigate(IOSDestination.forItem(entry.item)) },
                        onPlay: { onNavigate(IOSDestination.forItem(entry.item)) },
                        onMark: { favorite, watched in
                            Task { _ = await store.mark(entry.item, favorite: favorite, watched: watched) }
                        }
                    )
                }
            }
        }
    }

    private func yearFilterPill(_ title: String, index: Int) -> some View {
        let active = model.filterIndex == index
        return Button {
            model.filterIndex = index
        } label: {
            Text(title)
                .font(.system(size: 12, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Cinema.primaryText : Cinema.ink(0.76))
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(active ? Cinema.primaryFill : Cinema.tonalFill, in: Capsule())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(title)
    }

    private func load() async {
        model.loading = true
        model.error = nil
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
                    demoEpisodes.append(JellyfinItem(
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
                    ))
                } else {
                    demoMovies.append(copy)
                }
            }
            model.apply(movies: demoMovies, episodes: demoEpisodes, seriesLookup: lookup, personalRatings: personalRatings.records)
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
            for item in store.indexedLibraryItems where item.isSeries { lookup[item.id] = item }
            let missing = Set(episodes.compactMap(\.seriesId)).filter { lookup[$0] == nil }
            for sid in missing.prefix(24) {
                if let detail = try? await client.item(id: sid) { lookup[sid] = detail }
            }
            model.apply(movies: movies, episodes: episodes, seriesLookup: lookup, personalRatings: personalRatings.records)
        } catch {
            model.error = error.localizedDescription
        }
    }

    private func renderExport(summary: YearReviewSummary, saveToPhotos: Bool) async {
        model.exporting = true
        model.statusMessage = nil
        defer { model.exporting = false }

        var posters: [String: PlatformImage] = [:]
        for entry in summary.allEntries.prefix(24) {
            let item = entry.item
            if item.id.hasPrefix("demo-"), let img = UIImage(named: "art-\(item.id)") {
                posters[item.id] = img
            } else if let client = store.client, let tag = item.imageTags?["Primary"], !tag.isEmpty {
                let url = client.imageURL(item: item.id, type: "Primary", tag: tag, width: 360)
                if let img = await store.artworkCache.image(for: url, client: client) {
                    posters[item.id] = img
                }
            }
        }

        let canvas = IOSYearReviewExportCanvas(summary: summary, posters: posters)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: canvas)
        renderer.scale = 2.0
        guard let uiImage = renderer.uiImage, let pngData = uiImage.vesperPNGData() else {
            model.statusMessage = "生成图像失败，请稍后重试。"
            return
        }

        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("Vesper_\(summary.year)_年度观影回顾.png")
        try? pngData.write(to: fileURL, options: .atomic)
        model.exportedURL = fileURL

        if saveToPhotos {
            let stateModel = model
            let saver = IOSPhotoAlbumSaver { error in
                stateModel.activePhotoSaver = nil
                if let error {
                    stateModel.statusMessage = "保存失败：\(error.localizedDescription)"
                } else {
                    stateModel.statusMessage = "已保存年度观影长图到系统相册。"
                }
            }
            model.activePhotoSaver = saver
            saver.save(uiImage)
        } else {
            model.statusMessage = "已生成分享图，点击「分享海报」即可发送。"
        }
    }
}

private struct IOSYearReviewExportCanvas: View {
    let summary: YearReviewSummary
    let posters: [String: PlatformImage]

    var body: some View {
        let displayed = Array(summary.allEntries.prefix(24))
        let rows = stride(from: 0, to: displayed.count, by: 4).map {
            Array(displayed[$0..<min($0 + 4, displayed.count)])
        }

        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text("VESPER · ANNUAL ARCHIVE")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.60)) // cinema-dark-surface
                Spacer()
                Text(String(summary.year))
                    .font(.system(size: 13, weight: .bold, design: .monospaced).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.80)) // cinema-dark-surface
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("\(String(summary.year)) 年度观影回顾")
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(Color.white) // cinema-dark-surface
                Text("共点亮 \(summary.allEntries.count) 部 · \(summary.movies.count) 部电影 · \(summary.series.count) 部剧集（\(summary.totalEpisodesWatched) 集）")
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.72)) // cinema-dark-surface
            }

            VStack(spacing: 12) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 12) {
                        ForEach(row) { entry in
                            Group {
                                if let image = posters[entry.item.id] {
                                    Image(platformImage: image)
                                        .resizable()
                                        .scaledToFill()
                                } else {
                                    Cinema.raised
                                }
                            }
                            .frame(width: 150, height: 225)
                            .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
                        }
                        if row.count < 4 {
                            ForEach(0..<(4 - row.count), id: \.self) { _ in
                                Color.clear.frame(width: 150, height: 225)
                            }
                        }
                    }
                }
            }

            Text("Generated by Vesper for Jellyfin")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.42)) // cinema-dark-surface
        }
        .padding(32)
        .frame(width: 700, alignment: .leading)
        .background(Cinema.darkCanvas)
    }
}
#endif

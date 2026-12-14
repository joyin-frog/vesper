import SwiftUI

enum TonightPickerLogic {
    enum MediaFilter: String, CaseIterable, Hashable {
        case all = "全部"
        case movie = "电影"
        case series = "剧集"

        var jellyfinTypes: String {
            switch self {
            case .all: "Movie,Series"
            case .movie: "Movie"
            case .series: "Series"
            }
        }
    }

    static func candidates(
        from pool: [JellyfinItem],
        mediaFilter: MediaFilter,
        unwatchedOnly: Bool,
        genre: String
    ) -> [JellyfinItem] {
        var seen: Set<String> = []
        return pool.filter { item in
            guard seen.insert(item.id).inserted else { return false }
            switch mediaFilter {
            case .all:
                guard item.type == "Movie" || item.type == "Series" else { return false }
            case .movie:
                guard item.type == "Movie" else { return false }
            case .series:
                guard item.type == "Series" else { return false }
            }
            if unwatchedOnly && item.userData?.played == true {
                return false
            }
            if !genre.isEmpty {
                let matchesGenre = (item.genres ?? []).contains { $0.caseInsensitiveCompare(genre) == .orderedSame }
                guard matchesGenre else { return false }
            }
            return true
        }
    }

    static func pick(
        from pool: [JellyfinItem],
        mediaFilter: MediaFilter,
        unwatchedOnly: Bool,
        genre: String,
        excluding: Set<String> = [],
        count: Int = 3
    ) -> (picks: [JellyfinItem], totalMatching: Int) {
        let matching = candidates(
            from: pool,
            mediaFilter: mediaFilter,
            unwatchedOnly: unwatchedOnly,
            genre: genre
        )
        guard !matching.isEmpty else { return ([], 0) }
        let fresh = matching.filter { !excluding.contains($0.id) }.shuffled()
        if fresh.count >= count {
            return (Array(fresh.prefix(count)), matching.count)
        }
        let remainder = matching.filter { excluding.contains($0.id) }.shuffled()
        return (Array((fresh + remainder).prefix(count)), matching.count)
    }
}

struct TonightPickerOverlay: View {
    @ObservedObject var store: VesperStore
    let dismiss: () -> Void
    let select: (JellyfinItem) -> Void
    let play: (JellyfinItem) -> Void
    @StateObject private var model = TonightPickerModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .center) {
            Color.black.opacity(0.62)
                .ignoresSafeArea()
                .onTapGesture { dismiss() }

            VStack(alignment: .leading, spacing: 16) {
                headerRow
                filterRow
                Rectangle()
                    .fill(Color.white.opacity(0.06))
                    .frame(height: 1)
                contentArea
                footerRow
            }
            .padding(20)
            .frame(maxWidth: 660)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Cinema.radiusOverlay, style: .continuous))
            .background(Cinema.popover, in: RoundedRectangle(cornerRadius: Cinema.radiusOverlay, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Cinema.radiusOverlay, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.14), .white.opacity(0.04), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: Cinema.borderWidth
                    )
                    .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusOverlay, style: .continuous))
            .shadow(color: .black.opacity(0.75), radius: 30, y: 14)
            .padding(.horizontal, 24)
            .padding(.vertical, 28)
        }
        .onAppear {
            Task { await roll(resetHistory: true) }
        }
        .onChange(of: model.mediaFilter) { _, _ in
            Task { await roll(resetHistory: true) }
        }
        .onChange(of: model.unwatchedOnly) { _, _ in
            Task { await roll(resetHistory: true) }
        }
        .onChange(of: model.genre) { _, _ in
            Task { await roll(resetHistory: true) }
        }
        .onKeyPress(.escape) {
            dismiss()
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "rR")) { _ in
            Task { await roll(resetHistory: false) }
            return .handled
        }
    }

    private var headerRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "dice")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Cinema.text)
            VStack(alignment: .leading, spacing: 2) {
                Text("今晚看什么")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Cinema.text)
                Text("优先从片库未看影片中随机抽取 3 部候选")
                    .font(.system(size: 11))
                    .foregroundStyle(Cinema.secondary)
            }
            Spacer(minLength: 8)
            Button {
                dismiss()
            } label: {
                Text("ESC")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.62))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help("关闭 (Esc)")
            .accessibilityLabel("关闭今晚看什么")
        }
    }

    private var filterRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                ForEach(TonightPickerLogic.MediaFilter.allCases, id: \.self) { option in
                    let active = model.mediaFilter == option
                    Button {
                        model.mediaFilter = option
                    } label: {
                        Text(option.rawValue)
                            .font(.system(size: 12, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? Cinema.background : Color.white.opacity(0.74))
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                            .background(active ? Color.white : Cinema.tonalFill, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                }
            }

            Button {
                model.unwatchedOnly.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: model.unwatchedOnly ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 11, weight: .semibold))
                    Text("仅未观看")
                        .font(.system(size: 12, weight: model.unwatchedOnly ? .semibold : .medium))
                }
                .foregroundStyle(model.unwatchedOnly ? Cinema.background : Color.white.opacity(0.76))
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(model.unwatchedOnly ? Color.white : Cinema.tonalFill, in: Capsule())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityLabel("仅抽取未观看影片")

            Spacer(minLength: 6)

            let genres = store.availableGenresFromIndex
            if !genres.isEmpty {
                Picker("类型", selection: $model.genre) {
                    Text("全部类型").tag("")
                    ForEach(genres, id: \.self) { genre in
                        Text(genre).tag(genre)
                    }
                }
                .pickerStyle(.menu)
                .fixedSize()
            }
        }
    }

    @ViewBuilder
    private var contentArea: some View {
        if model.loading && model.picks.isEmpty {
            VStack(spacing: 10) {
                ProgressView()
                    .controlSize(.regular)
                    .tint(.white)
                Text("正在片库中挑片…")
                    .font(.system(size: 12))
                    .foregroundStyle(Cinema.secondary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 286)
        } else if model.picks.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "film.stack")
                    .font(.system(size: 28))
                    .foregroundStyle(Cinema.muted)
                Text(model.unwatchedOnly ? "当前条件下没有未观看影片" : "当前条件下未找到匹配影片")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Cinema.text)
                HStack(spacing: 10) {
                    if model.unwatchedOnly {
                        Button("包含已观看影片") {
                            model.unwatchedOnly = false
                        }
                        .buttonStyle(CinemaButtonStyle(primary: true))
                    }
                    if !model.genre.isEmpty || model.mediaFilter != .all {
                        Button("重置条件") {
                            model.mediaFilter = .all
                            model.genre = ""
                        }
                        .buttonStyle(CinemaButtonStyle())
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 286)
        } else {
            HStack(alignment: .top, spacing: 14) {
                ForEach(model.picks) { item in
                    TonightCandidateCard(
                        item: item,
                        client: store.client,
                        cacheServerAddress: store.cacheServerAddress,
                        reduceMotion: reduceMotion,
                        onSelect: { select(item) },
                        onPlay: { play(item) }
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.picks.map(\.id))
        }
    }

    private var footerRow: some View {
        HStack(spacing: 12) {
            if model.totalMatching > 0 {
                Text("候选池共 \(model.totalMatching) 部")
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(Cinema.muted)
            } else if let error = model.error {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(Cinema.amber)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                Task { await roll(resetHistory: false) }
            } label: {
                Label("换一批", systemImage: "dice")
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(CinemaButtonStyle(primary: true))
            .disabled(model.loading)
            .help("重新随机抽取（快捷键 R）")
            .accessibilityLabel("换一批随机候选")
        }
    }

    private func roll(resetHistory: Bool) async {
        let token = UUID()
        model.requestID = token
        model.error = nil
        if resetHistory {
            model.seenIDs.removeAll()
        }

        let localPool = store.indexedLibraryItems
        let hasFullLocal = store.demo || !store.indexedLibraryRecords.isEmpty
        if hasFullLocal || !store.connected {
            let result = TonightPickerLogic.pick(
                from: localPool,
                mediaFilter: model.mediaFilter,
                unwatchedOnly: model.unwatchedOnly,
                genre: model.genre,
                excluding: model.seenIDs,
                count: 3
            )
            if result.picks.count < 3 && result.totalMatching >= 3 {
                model.seenIDs.removeAll()
            }
            model.picks = result.picks
            model.totalMatching = result.totalMatching
            model.seenIDs.formUnion(result.picks.map(\.id))
            model.loading = false
            return
        }

        // Fallback to server-side random query before the first background index sync finishes.
        guard let client = store.client else { return }
        model.loading = true
        do {
            let remote = try await client.randomItems(
                mediaTypes: model.mediaFilter.jellyfinTypes,
                unwatchedOnly: model.unwatchedOnly,
                genre: model.genre.isEmpty ? nil : model.genre,
                limit: 12
            )
            guard !Task.isCancelled, model.requestID == token else { return }
            let result = TonightPickerLogic.pick(
                from: remote,
                mediaFilter: model.mediaFilter,
                unwatchedOnly: model.unwatchedOnly,
                genre: model.genre,
                excluding: model.seenIDs,
                count: 3
            )
            model.picks = result.picks
            model.totalMatching = result.totalMatching
            model.seenIDs.formUnion(result.picks.map(\.id))
            model.loading = false
        } catch {
            guard !Task.isCancelled, model.requestID == token else { return }
            let fallback = TonightPickerLogic.pick(
                from: localPool,
                mediaFilter: model.mediaFilter,
                unwatchedOnly: model.unwatchedOnly,
                genre: model.genre,
                excluding: model.seenIDs,
                count: 3
            )
            model.picks = fallback.picks
            model.totalMatching = fallback.totalMatching
            model.error = fallback.picks.isEmpty ? error.localizedDescription : nil
            model.loading = false
        }
    }
}

private struct TonightCandidateCard: View {
    let item: JellyfinItem
    let client: JellyfinClient?
    let cacheServerAddress: URL?
    let reduceMotion: Bool
    let onSelect: () -> Void
    let onPlay: () -> Void
    @StateObject private var hover = HoverState()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                MediaArtwork(item: item, client: client, cacheServerAddress: cacheServerAddress, wide: false)
                    .aspectRatio(2.0 / 3.0, contentMode: .fill)
                    .clipShape(RoundedRectangle(cornerRadius: Cinema.cardRadius, style: .continuous))
            }
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                RoundedRectangle(cornerRadius: Cinema.cardRadius, style: .continuous)
                    .fill(Color.black.opacity(hover.active ? 0.36 : 0))
                    .allowsHitTesting(false)
            }
            .overlay {
                if hover.active {
                    Button(action: onPlay) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Cinema.background)
                            .frame(width: 40, height: 40)
                            .background(Color.white, in: Circle())
                            .shadow(color: .black.opacity(0.45), radius: 12, y: 4)
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .accessibilityLabel("播放 \(item.title)")
                }
            }
            .overlay(alignment: .topTrailing) {
                if let rating = item.communityRating, rating > 0 {
                    Text(rating.formatted(.number.precision(.fractionLength(1))))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Cinema.text)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Cinema.capsule, in: RoundedRectangle(cornerRadius: Cinema.radiusXS, style: .continuous))
                        .padding(8)
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: Cinema.cardRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(hover.active ? 0.24 : 0.10), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: Cinema.hairlineWidth
                    )
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(hover.active ? 0.55 : 0.35), radius: hover.active ? 16 : 10, y: hover.active ? 8 : 5)
            .offset(y: hover.active && !reduceMotion ? -3 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hover.active)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Cinema.text)
                    .lineLimit(1)

                Text(subtitle)
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(Cinema.secondary)
                    .lineLimit(1)

                if let overview = item.overview?.trimmingCharacters(in: .whitespacesAndNewlines), !overview.isEmpty {
                    Text(overview)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.50))
                        .lineLimit(2)
                        .frame(minHeight: 28, alignment: .topLeading)
                } else {
                    Spacer(minLength: 28)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { hover.active = $0 }
        .onTapGesture(perform: onSelect)
    }

    private var subtitle: String {
        var parts: [String] = []
        if let year = item.productionYear { parts.append(String(year)) }
        if let genres = item.genres?.prefix(2).joined(separator: " / "), !genres.isEmpty {
            parts.append(genres)
        } else {
            parts.append(item.isSeries ? "剧集" : "电影")
        }
        return parts.joined(separator: " · ")
    }
}

@MainActor
private final class TonightPickerModel: ObservableObject {
    @Published var mediaFilter: TonightPickerLogic.MediaFilter = .all
    @Published var unwatchedOnly = true
    @Published var genre = ""
    @Published var picks: [JellyfinItem] = []
    @Published var totalMatching = 0
    @Published var loading = false
    @Published var error: String?
    var seenIDs: Set<String> = []
    var requestID = UUID()
}

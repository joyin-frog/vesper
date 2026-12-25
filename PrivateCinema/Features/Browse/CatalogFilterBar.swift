import SwiftUI

#if os(macOS)
struct CatalogFilterBar: View {
    @ObservedObject var model: CatalogModel
    let availableGenres: [String]
    let showGenrePicker: Bool
    let showYearPicker: Bool
    let onChanged: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            watchedStatusSegmentedControl

            if showGenrePicker {
                Picker("类型", selection: $model.genre) {
                    Text("全部类型").tag("")
                    ForEach(availableGenres, id: \.self) { genre in
                        Text(genre).tag(genre)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .accessibilityLabel("类型")
                .onChange(of: model.genre) { _, _ in onChanged() }
            }

            if showYearPicker {
                Picker("年份", selection: $model.yearFilter) {
                    ForEach(CatalogYearFilter.menuOptions(), id: \.self) { option in
                        Text(option.label).tag(option)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .accessibilityLabel("年份")
                .onChange(of: model.yearFilter) { _, _ in onChanged() }
            }

            Button {
                model.only4K.toggle()
                onChanged()
            } label: {
                HStack(spacing: 5) {
                    Text("4K")
                        .font(.system(size: 12, weight: model.only4K ? .semibold : .medium))
                }
                .foregroundStyle(model.only4K ? Cinema.primaryText : Cinema.ink(0.76))
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(model.only4K ? Cinema.primaryFill : Cinema.tonalFill, in: Capsule())
                .overlay {
                    if !model.only4K {
                        Capsule()
                            .strokeBorder(Cinema.specularHighlight, lineWidth: Cinema.hairlineWidth)
                            .allowsHitTesting(false)
                    }
                }
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityLabel("仅看 4K 影片")

            Spacer(minLength: 8)

            if model.activeFilterCount > 0 {
                Button {
                    model.resetAllFilters()
                    onChanged()
                } label: {
                    Label("重置", systemImage: "arrow.counterclockwise")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Cinema.secondary)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(Cinema.tonalFill, in: Capsule())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityLabel("重置全部筛选")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .modifier(TonalPanel(radius: Cinema.radiusMD, color: Cinema.surface.opacity(0.90)))
    }

    private var watchedStatusSegmentedControl: some View {
        HStack(spacing: 2) {
            ForEach([("全部", ""), ("未看", "IsUnplayed"), ("已看", "IsPlayed")], id: \.1) { title, value in
                let active = model.filter == value
                Button {
                    model.filter = value
                    onChanged()
                } label: {
                    Text(title)
                        .font(.system(size: 12, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? Cinema.primaryText : Cinema.ink(0.72))
                        .padding(.horizontal, 11)
                        .frame(height: 26)
                        .background(active ? Cinema.primaryFill : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
        }
        .padding(2)
        .background(Cinema.tonalFill, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(Cinema.cardBorder(0.10), lineWidth: Cinema.hairlineWidth)
                .allowsHitTesting(false)
        }
    }
}

struct BatchPillButtonStyle: ButtonStyle {
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: primary ? .semibold : .medium))
            .foregroundStyle(primary ? Cinema.primaryText : Cinema.text)
            .padding(.horizontal, primary ? 14 : 11)
            .frame(height: 30)
            .background(
                primary
                    ? Cinema.primaryFill.opacity(configuration.isPressed ? 0.80 : 1.0)
                    : Cinema.ink(configuration.isPressed ? 0.18 : 0.09),
                in: Capsule()
            )
            .focusEffectDisabled()
    }
}
#endif

enum CatalogSort {
    static let defaultKey = "DateCreated"

    static func sortOrder(for sortKey: String) -> String {
        sortKey == "SortName" ? "Ascending" : "Descending"
    }

    static func sorted(_ items: [JellyfinItem], by sortKey: String) -> [JellyfinItem] {
        switch sortKey {
        case "SortName":
            return items.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
        case "CommunityRating":
            return items.sorted { lhs, rhs in
                let lRating = lhs.communityRating ?? -1
                let rRating = rhs.communityRating ?? -1
                if lRating != rRating { return lRating > rRating }
                return lhs.name.localizedCompare(rhs.name) == .orderedAscending
            }
        case "ProductionYear":
            return items.sorted { lhs, rhs in
                let lYear = lhs.productionYear ?? 0
                let rYear = rhs.productionYear ?? 0
                if lYear != rYear { return lYear > rYear }
                return lhs.name.localizedCompare(rhs.name) == .orderedAscending
            }
        default:
            return items.sorted { lhs, rhs in
                let lDate = lhs.dateCreated.flatMap(PlaybackLogic.parseJellyfinDate)
                let rDate = rhs.dateCreated.flatMap(PlaybackLogic.parseJellyfinDate)
                if let lDate, let rDate, lDate != rDate {
                    return lDate > rDate
                }
                if (lDate != nil) != (rDate != nil) {
                    return lDate != nil
                }
                let lYear = lhs.productionYear ?? 0
                let rYear = rhs.productionYear ?? 0
                if lYear != rYear { return lYear > rYear }
                return lhs.name.localizedCompare(rhs.name) == .orderedAscending
            }
        }
    }

    static func applyLocalFilters(
        _ items: [JellyfinItem],
        filter: String,
        genre: String,
        yearFilter: CatalogYearFilter,
        only4K: Bool
    ) -> [JellyfinItem] {
        var result = items
        if filter == "IsPlayed" { result = result.filter { $0.userData?.played == true } }
        if filter == "IsUnplayed" { result = result.filter { $0.userData?.played != true } }
        if !genre.isEmpty {
            result = result.filter { ($0.genres ?? []).contains { $0.caseInsensitiveCompare(genre) == .orderedSame } }
        }
        if yearFilter.isActive {
            result = result.filter { yearFilter.matches(productionYear: $0.productionYear) }
        }
        if only4K {
            result = result.filter(\.is4K)
        }
        return result
    }
}

struct CatalogLoadKey: Hashable {
    let query: String
    let searchLibraryID: String
    let sort: String
    let filter: String
    let genre: String
    let yearFilter: CatalogYearFilter
    let only4K: Bool
    let refresh: UUID
    let connected: Bool
    let demo: Bool
    let offlineCache: Bool
    let collectionsCount: Int
    let server: String?
    let user: String?
}

@MainActor final class CatalogModel: ObservableObject {
    @Published var items: [JellyfinItem] = []
    @Published var total = 0
    @Published var loading = false
    @Published var error: String?
    @Published var pagingError: String?
    @Published var query = ""
    @Published var searchLibraryID = ""
    @Published var sort = CatalogSort.defaultKey
    @Published var filter = ""
    @Published var genre = ""
    @Published var yearFilter: CatalogYearFilter = .all
    @Published var only4K = false
    @Published var filterBarExpanded = false
    @Published var availableGenres: [String] = []
    @Published var scrollID: String?
    @Published var selecting = false
    @Published var selectedIDs: Set<String> = []
    @Published var batchWorking = false
    var preferencesHydrated = false
    var genresLoaded = false
    var completedKey: CatalogLoadKey?
    var request = UUID()

    var preference: CatalogPreference {
        CatalogPreference(
            sort: sort,
            filter: filter,
            genre: genre,
            yearFilter: yearFilter,
            only4K: only4K
        )
    }

    var activeFilterCount: Int {
        preference.activeFilterCount
    }

    var advancedFilterCount: Int {
        preference.advancedFilterCount
    }

    func applyPreference(_ pref: CatalogPreference) {
        sort = pref.sort
        filter = pref.filter
        genre = pref.genre
        yearFilter = pref.yearFilter
        only4K = pref.only4K
        preferencesHydrated = true
    }

    func resetAdvancedFilters() {
        genre = ""
        yearFilter = .all
        only4K = false
    }

    func resetAllFilters() {
        filter = ""
        genre = ""
        yearFilter = .all
        only4K = false
    }
}

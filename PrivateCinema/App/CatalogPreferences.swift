import Foundation

enum CatalogYearFilter: Codable, Hashable, Sendable {
    case all
    case year(Int)
    case decade(Int)   // e.g. 2020 -> 2020...2029
    case before(Int)   // e.g. 1990 -> <= 1989

    var label: String {
        switch self {
        case .all: "全部年份"
        case .year(let y): "\(y) 年"
        case .decade(let start): "\(start)s"
        case .before(let cutoff): "\(cutoff) 年前"
        }
    }

    var isActive: Bool {
        self != .all
    }

    /// Resolves concrete years for Jellyfin `/Items?years=...` query parameter.
    func queryYears(referenceYear: Int = Calendar.current.component(.year, from: Date())) -> [Int]? {
        switch self {
        case .all:
            return nil
        case .year(let y):
            return [y]
        case .decade(let start):
            let end = min(start + 9, max(referenceYear + 1, start + 9))
            return Array(start...end)
        case .before(let cutoff):
            let lower = max(1920, cutoff - 70)
            guard lower < cutoff else { return nil }
            return Array(lower...(cutoff - 1))
        }
    }

    func matches(productionYear: Int?) -> Bool {
        switch self {
        case .all:
            return true
        case .year(let y):
            return productionYear == y
        case .decade(let start):
            guard let productionYear else { return false }
            return productionYear >= start && productionYear <= start + 9
        case .before(let cutoff):
            guard let productionYear else { return false }
            return productionYear < cutoff
        }
    }

    static func menuOptions(referenceYear: Int = Calendar.current.component(.year, from: Date())) -> [CatalogYearFilter] {
        var options: [CatalogYearFilter] = [.all]
        for offset in 0..<5 {
            options.append(.year(referenceYear - offset))
        }
        options.append(contentsOf: [.decade(2020), .decade(2010), .decade(2000), .decade(1990), .before(1990)])
        return options
    }
}

struct CatalogPreference: Codable, Equatable, Sendable {
    var sort: String = CatalogSort.defaultKey
    var filter: String = ""
    var genre: String = ""
    var yearFilter: CatalogYearFilter = .all
    var only4K: Bool = false

    var activeFilterCount: Int {
        var count = 0
        if !filter.isEmpty { count += 1 }
        if !genre.isEmpty { count += 1 }
        if yearFilter.isActive { count += 1 }
        if only4K { count += 1 }
        return count
    }

    var advancedFilterCount: Int {
        var count = 0
        if !genre.isEmpty { count += 1 }
        if yearFilter.isActive { count += 1 }
        if only4K { count += 1 }
        return count
    }

    var hasActiveFilters: Bool {
        activeFilterCount > 0
    }

    var hasAdvancedFilters: Bool {
        advancedFilterCount > 0
    }

    mutating func resetAdvancedFilters() {
        genre = ""
        yearFilter = .all
        only4K = false
    }

    mutating func resetAllFilters() {
        filter = ""
        genre = ""
        yearFilter = .all
        only4K = false
    }

    static func scopeKey(for route: BrowseRoute) -> String? {
        switch route {
        case .library(let id, _): "library:\(id)"
        case .favorites: "favorites"
        case .collection(let id, _): "collection:\(id)"
        default: nil
        }
    }
}

extension VesperStore {
    func catalogPreference(for route: BrowseRoute) -> CatalogPreference {
        guard let scope = CatalogPreference.scopeKey(for: route),
              let session, !demo else {
            return CatalogPreference()
        }
        let key = browsingKey("catalogPreferences", for: session)
        guard let data = defaults.data(forKey: key),
              let map = try? JSONDecoder().decode([String: CatalogPreference].self, from: data),
              let stored = map[scope] else {
            return CatalogPreference()
        }
        return stored
    }

    func saveCatalogPreference(_ pref: CatalogPreference, for route: BrowseRoute) {
        guard let scope = CatalogPreference.scopeKey(for: route),
              let session, !demo else { return }
        let key = browsingKey("catalogPreferences", for: session)
        var map: [String: CatalogPreference] = [:]
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([String: CatalogPreference].self, from: data) {
            map = decoded
        }
        map[scope] = pref
        if let encoded = try? JSONEncoder().encode(map) {
            defaults.set(encoded, forKey: key)
        }
    }
}

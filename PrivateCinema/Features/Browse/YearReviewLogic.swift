import Foundation

struct YearReviewEntry: Identifiable, Equatable, Sendable {
    let item: JellyfinItem
    let playedDate: Date
    let watchedEpisodeCount: Int
    var personalRating10: Int? = nil
    var personalNote: String? = nil

    var id: String { item.id }
    var isSeries: Bool { item.isSeries || watchedEpisodeCount > 0 }
    var formattedPersonalStars: String? {
        guard let personalRating10, (1...10).contains(personalRating10) else { return nil }
        return String(format: "%.1f", Double(personalRating10) / 2.0)
    }
}

struct YearReviewGenreStat: Equatable, Hashable, Sendable {
    let name: String
    let count: Int
}

struct YearReviewSummary: Equatable, Sendable {
    let year: Int
    let movies: [YearReviewEntry]
    let series: [YearReviewEntry]
    let allEntries: [YearReviewEntry]
    let totalEpisodesWatched: Int
    let topGenres: [YearReviewGenreStat]
    let topRated: [YearReviewEntry]
    var personalNotes: [PersonalRatingRecord] = []

    var isEmpty: Bool { allEntries.isEmpty }
    var hasPersonalTopRated: Bool { topRated.contains { $0.personalRating10 != nil } }
}

enum YearReviewLogic {
    static func availableYears(
        movies: [JellyfinItem],
        episodes: [JellyfinItem],
        currentYear: Int = Calendar.current.component(.year, from: Date()),
        calendar: Calendar = .current
    ) -> [Int] {
        var years: Set<Int> = [currentYear]
        for item in movies where item.userData?.played == true {
            if let date = item.userData?.lastPlayedDate.flatMap(PlaybackLogic.parseJellyfinDate) {
                years.insert(calendar.component(.year, from: date))
            }
        }
        for episode in episodes where episode.userData?.played == true {
            if let date = episode.userData?.lastPlayedDate.flatMap(PlaybackLogic.parseJellyfinDate) {
                years.insert(calendar.component(.year, from: date))
            }
        }
        return years.sorted(by: >)
    }

    static func build(
        year: Int,
        movies: [JellyfinItem],
        episodes: [JellyfinItem],
        seriesLookup: [String: JellyfinItem] = [:],
        personalRatings: [String: PersonalRatingRecord] = [:],
        calendar: Calendar = .current
    ) -> YearReviewSummary {
        var movieEntries: [YearReviewEntry] = []
        var seenMovies: Set<String> = []

        for movie in movies where movie.userData?.played == true {
            guard seenMovies.insert(movie.id).inserted,
                  let playedDate = movie.userData?.lastPlayedDate.flatMap(PlaybackLogic.parseJellyfinDate),
                  calendar.component(.year, from: playedDate) == year else {
                continue
            }
            let record = personalRatings[movie.id]
            movieEntries.append(
                YearReviewEntry(
                    item: movie,
                    playedDate: playedDate,
                    watchedEpisodeCount: 0,
                    personalRating10: record?.rating10,
                    personalNote: record?.hasNote == true ? record?.trimmedNote : nil
                )
            )
        }
        movieEntries.sort { $0.playedDate > $1.playedDate }

        struct SeriesBucket {
            var latestDate: Date
            var episodeIDs: Set<String>
            var sampleEpisode: JellyfinItem
        }

        var buckets: [String: SeriesBucket] = [:]
        for episode in episodes where episode.userData?.played == true {
            guard let playedDate = episode.userData?.lastPlayedDate.flatMap(PlaybackLogic.parseJellyfinDate),
                  calendar.component(.year, from: playedDate) == year else {
                continue
            }
            let seriesKey = episode.seriesId ?? episode.id
            if var existing = buckets[seriesKey] {
                if playedDate > existing.latestDate {
                    existing.latestDate = playedDate
                    existing.sampleEpisode = episode
                }
                existing.episodeIDs.insert(episode.id)
                buckets[seriesKey] = existing
            } else {
                buckets[seriesKey] = SeriesBucket(
                    latestDate: playedDate,
                    episodeIDs: [episode.id],
                    sampleEpisode: episode
                )
            }
        }

        var seriesEntries: [YearReviewEntry] = []
        var totalEpisodes = 0
        for (seriesID, bucket) in buckets {
            totalEpisodes += bucket.episodeIDs.count
            let resolvedItem: JellyfinItem
            if let known = seriesLookup[seriesID] {
                resolvedItem = known
            } else {
                let sample = bucket.sampleEpisode
                resolvedItem = JellyfinItem(
                    id: seriesID,
                    name: sample.seriesName ?? sample.name,
                    type: "Series",
                    originalTitle: sample.originalTitle,
                    overview: sample.overview,
                    productionYear: sample.productionYear,
                    communityRating: sample.communityRating,
                    genres: sample.genres,
                    imageTags: sample.imageTags,
                    backdropImageTags: sample.backdropImageTags,
                    userData: sample.userData
                )
            }
            let record = personalRatings[resolvedItem.id]
            seriesEntries.append(
                YearReviewEntry(
                    item: resolvedItem,
                    playedDate: bucket.latestDate,
                    watchedEpisodeCount: bucket.episodeIDs.count,
                    personalRating10: record?.rating10,
                    personalNote: record?.hasNote == true ? record?.trimmedNote : nil
                )
            )
        }
        seriesEntries.sort { $0.playedDate > $1.playedDate }

        let allEntries = (movieEntries + seriesEntries).sorted { $0.playedDate > $1.playedDate }

        var genreCounts: [String: Int] = [:]
        for entry in allEntries {
            for genre in entry.item.genres ?? [] where !genre.isEmpty {
                genreCounts[genre, default: 0] += 1
            }
        }
        let topGenres = genreCounts
            .map { YearReviewGenreStat(name: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.name.localizedCompare(rhs.name) == .orderedAscending
            }
            .prefix(3)

        let topRated = allEntries
            .filter { ($0.personalRating10 ?? 0) > 0 || ($0.item.communityRating ?? 0) > 0 }
            .sorted { lhs, rhs in
                let lp = lhs.personalRating10 ?? -1
                let rp = rhs.personalRating10 ?? -1
                if lp != rp { return lp > rp }
                let l = lhs.item.communityRating ?? 0
                let r = rhs.item.communityRating ?? 0
                if l != r { return l > r }
                return lhs.playedDate > rhs.playedDate
            }
            .prefix(3)

        let personalNotes = personalRatings.values
            .filter { $0.hasNote && calendar.component(.year, from: $0.ratedAt) == year }
            .sorted { lhs, rhs in
                if lhs.ratedAt != rhs.ratedAt { return lhs.ratedAt > rhs.ratedAt }
                return lhs.id < rhs.id
            }
            .prefix(6)

        return YearReviewSummary(
            year: year,
            movies: movieEntries,
            series: seriesEntries,
            allEntries: allEntries,
            totalEpisodesWatched: totalEpisodes,
            topGenres: Array(topGenres),
            topRated: Array(topRated),
            personalNotes: Array(personalNotes)
        )
    }
}

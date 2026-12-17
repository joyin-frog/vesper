import Foundation
import XCTest
@testable import Vesper

final class RatingsTests: XCTestCase {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vesper-ratings-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }
        return dir
    }

    @MainActor
    func testPersonalRatingStorePersistsAcrossSessionResetAndIsolatesAccounts() throws {
        let dir = try makeTempDirectory()
        let store = PersonalRatingStore(directory: dir)
        let movie = JellyfinItem(
            id: "movie-dune-2",
            name: "沙丘 2",
            type: "Movie",
            providerIds: ["Imdb": "tt15239678", "Tmdb": "693134"],
            productionYear: 2024
        )
        let series = JellyfinItem(
            id: "series-sev",
            name: "人生切割术",
            type: "Series",
            providerIds: ["Imdb": "tt11280740", "Tmdb": "95396"],
            productionYear: 2022
        )
        let season1 = JellyfinItem(
            id: "season-sev-1",
            name: "第 1 季",
            type: "Season",
            indexNumber: 1
        )

        store.hydrate(serverID: "srv-a", userID: "user-1")
        store.setRating(9, for: movie)
        store.setNote("沙漠光影与配乐封神。", for: movie)
        store.setRating(10, for: season1, parentSeries: series)

        XCTAssertEqual(store.record(for: movie.id)?.formattedStars, "4.5")
        XCTAssertEqual(store.record(for: movie.id)?.imdbId, "tt15239678")
        XCTAssertEqual(store.record(for: season1.id)?.parentTitle, "人生切割术")
        XCTAssertEqual(store.record(for: season1.id)?.imdbId, "tt11280740")
        XCTAssertEqual(store.record(for: season1.id)?.seasonNumber, 1)

        // Sign-out clears in-memory state but preserves disk records.
        store.resetActiveSession()
        XCTAssertNil(store.record(for: movie.id))

        // Different account sees empty records.
        store.hydrate(serverID: "srv-a", userID: "user-2")
        XCTAssertNil(store.record(for: movie.id))

        // Re-hydrating original account restores everything.
        store.hydrate(serverID: "srv-a", userID: "user-1")
        XCTAssertEqual(store.record(for: movie.id)?.rating10, 9)
        XCTAssertEqual(store.record(for: movie.id)?.trimmedNote, "沙漠光影与配乐封神。")
        XCTAssertEqual(store.record(for: season1.id)?.rating10, 10)

        // Clearing both rating and note deletes the record cleanly.
        store.setRating(nil, for: movie)
        XCTAssertNotNil(store.record(for: movie.id))
        store.setNote("   ", for: movie)
        XCTAssertNil(store.record(for: movie.id))
    }

    @MainActor
    func testPersonalRatingStoreJSONAndMarkdownBackupRoundTrip() throws {
        let dir = try makeTempDirectory()
        let source = PersonalRatingStore(directory: dir)
        source.hydrate(serverID: "srv", userID: "u1")

        let movie = JellyfinItem(
            id: "m-1",
            name: "银翼杀手 2049",
            type: "Movie",
            providerIds: ["Imdb": "tt1856101"],
            productionYear: 2017
        )
        let olderDate = Date(timeIntervalSince1970: 1_700_000_000)
        let newerDate = Date(timeIntervalSince1970: 1_700_100_000)
        source.setRating(10, for: movie, now: olderDate)
        source.setNote("雨雪与霓虹的孤独感无可替代。", for: movie, now: newerDate)

        let json = try source.exportJSON(now: newerDate)
        let markdown = source.exportMarkdown()
        XCTAssertTrue(markdown.contains("## 银翼杀手 2049 (2017)"))
        XCTAssertTrue(markdown.contains("★ 5.0 / 5.0"))
        XCTAssertTrue(markdown.contains("> 雨雪与霓虹的孤独感无可替代。"))

        let target = PersonalRatingStore(directory: try makeTempDirectory())
        target.hydrate(serverID: "srv", userID: "u2")
        let importedCount = try target.importJSON(json)
        XCTAssertEqual(importedCount, 1)
        XCTAssertEqual(target.record(for: "m-1")?.rating10, 10)
        XCTAssertEqual(target.record(for: "m-1")?.imdbId, "tt1856101")
    }

    func testMDBListLookupURLAndResponseDecoding() throws {
        let movie = JellyfinItem(
            id: "m-dune",
            name: "Dune: Part Two",
            type: "Movie",
            providerIds: ["Imdb": "tt15239678", "Tmdb": "693134"]
        )
        let imdbURL = MDBListClient.lookupURL(for: movie, apiKey: "test-key")
        XCTAssertEqual(imdbURL?.path, "/imdb/movie/tt15239678")

        let tmdbOnlySeries = JellyfinItem(
            id: "s-sev",
            name: "Severance",
            type: "Series",
            providerIds: ["Tmdb": "95396"]
        )
        let tmdbURL = MDBListClient.lookupURL(for: tmdbOnlySeries, apiKey: "test-key")
        XCTAssertEqual(tmdbURL?.path, "/tmdb/show/95396")
        XCTAssertNil(MDBListClient.lookupURL(for: movie, apiKey: "   "))

        let payload = """
        {
          "type": "movie",
          "imdbid": "tt15239678",
          "tmdbid": 693134,
          "ratings": [
            { "source": "metacritic", "value": 79, "score": 79, "votes": 62 },
            { "source": "imdb", "value": 8.5, "score": 85, "votes": 562104, "url": "/title/tt15239678" },
            { "source": "tomatoes", "value": 92, "score": 92, "votes": 448 },
            { "source": "popcorn", "value": 95, "score": 95, "votes": 25000 },
            { "source": "trakt", "value": 84, "score": 84, "votes": 38420 },
            { "source": "letterboxd", "value": 4.4, "score": 88, "votes": 2100000 }
          ]
        }
        """
        let decoded = try MDBListClient.decodeRatings(from: Data(payload.utf8))
        XCTAssertEqual(decoded.entries.map(\.source), [.imdb, .tomatoes, .tomatoesAudience, .trakt, .metacritic, .letterboxd])
        XCTAssertEqual(decoded.heroEntries.map(\.source), [.imdb, .tomatoes, .tomatoesAudience, .trakt])
        XCTAssertEqual(decoded.entries.first?.compactDisplayValue, "8.5")
        XCTAssertEqual(decoded.entries.first?.destinationURL?.absoluteString, "https://www.imdb.com/title/tt15239678")

        // Mixed-type defensive payload (boolean url, string tmdbid, float score, null value).
        let resilientPayload = """
        {
          "type": "movie",
          "ids": { "imdb": "tt35511966", "tmdb": "1422041" },
          "ratings": [
            { "source": "imdb", "value": "7.8", "score": 78.0, "votes": 1200, "url": false },
            { "source": "trakt", "value": null, "score": 81, "votes": null, "url": null }
          ]
        }
        """
        let resilientDecoded = try MDBListClient.decodeRatings(from: Data(resilientPayload.utf8))
        XCTAssertEqual(resilientDecoded.entries.map(\.source), [.imdb, .trakt])
        XCTAssertEqual(resilientDecoded.entries.first?.compactDisplayValue, "7.8")
        XCTAssertEqual(resilientDecoded.entries.last?.compactDisplayValue, "81%")
        XCTAssertEqual(MDBListClient.lookupURLs(for: movie, apiKey: "test-key").map(\.path), ["/imdb/movie/tt15239678", "/tmdb/movie/693134"])

        // Batch POST array decoding keyed by IMDb ID.
        let batchPayload = """
        [
          {
            "type": "movie",
            "ids": { "imdb": "tt15239678", "tmdb": 693134 },
            "ratings": [
              { "source": "imdb", "value": 8.5, "votes": 500000 },
              { "source": "popcorn", "value": 95, "votes": 25000 }
            ]
          },
          {
            "type": "movie",
            "imdbid": "tt0111161",
            "ratings": [
              { "source": "imdb", "value": 9.3, "votes": 2900000 }
            ]
          }
        ]
        """
        let batchDecoded = try MDBListClient.decodeBatchRatings(from: Data(batchPayload.utf8), provider: .imdb)
        XCTAssertEqual(batchDecoded.count, 2)
        XCTAssertEqual(batchDecoded["tt15239678"]?.heroEntries.map(\.source), [.imdb, .tomatoesAudience])
        XCTAssertEqual(batchDecoded["tt0111161"]?.entries.first?.compactDisplayValue, "9.3")
    }

    func testYearReviewPrioritizesPersonalStarRatingsAndCollectsNotes() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let highPublicMovie = JellyfinItem(
            id: "m-public",
            name: "高公共分电影",
            type: "Movie",
            communityRating: 9.2,
            userData: .init(playbackPositionTicks: nil, playedPercentage: nil, played: true, isFavorite: nil, lastPlayedDate: "2026-06-10T12:00:00Z")
        )
        let personalFavoriteMovie = JellyfinItem(
            id: "m-personal",
            name: "我的最爱电影",
            type: "Movie",
            communityRating: 7.4,
            userData: .init(playbackPositionTicks: nil, playedPercentage: nil, played: true, isFavorite: nil, lastPlayedDate: "2026-07-01T12:00:00Z")
        )

        let ratedDate = calendar.date(from: DateComponents(year: 2026, month: 7, day: 1))!
        let personalRecord = PersonalRatingRecord(
            id: "m-personal",
            itemType: "Movie",
            title: "我的最爱电影",
            rating10: 10,
            note: "今年最难忘的一次深夜观影。",
            ratedAt: ratedDate,
            updatedAt: ratedDate
        )

        let summary = YearReviewLogic.build(
            year: 2026,
            movies: [highPublicMovie, personalFavoriteMovie],
            episodes: [],
            personalRatings: [personalRecord.id: personalRecord],
            calendar: calendar
        )

        XCTAssertTrue(summary.hasPersonalTopRated)
        XCTAssertEqual(summary.topRated.first?.id, "m-personal")
        XCTAssertEqual(summary.topRated.first?.formattedPersonalStars, "5.0")
        XCTAssertEqual(summary.personalNotes.count, 1)
        XCTAssertEqual(summary.personalNotes.first?.trimmedNote, "今年最难忘的一次深夜观影。")
    }
}

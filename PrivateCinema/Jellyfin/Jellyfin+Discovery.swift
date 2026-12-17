import Foundation

extension JellyfinClient {
    /// Lightweight page query used by `LibrarySearchIndex` to build a local
    /// full-library index of Movies and Series without heavy People/MediaStreams payloads.
    func indexItems(start: Int = 0, limit: Int = 200) async throws -> ItemPage {
        try decode(ItemPage.self, await request("Items", query: [
            "userId": userID,
            "recursive": "true",
            "includeItemTypes": "Movie,Series",
            "sortBy": "DateCreated",
            "sortOrder": "Descending",
            "startIndex": "\(start)",
            "limit": "\(limit)",
            "fields": "Overview,Genres,OriginalTitle,ProviderIds,DateCreated,Width,Height",
            "enableTotalRecordCount": "true"
        ], timeout: 20))
    }

    /// Lists available genre names for a specific library or globally.
    func genres(parent: String? = nil) async throws -> [String] {
        var query = [
            "userId": userID,
            "recursive": "true",
            "includeItemTypes": "Movie,Series",
            "sortBy": "SortName",
            "sortOrder": "Ascending"
        ]
        query["parentId"] = parent
        let page = try decode(ItemPage.self, await request("Genres", query: query))
        return page.items.map(\.name)
    }

    /// Server-side random fallback for "今晚看什么" when local index is not yet ready.
    func randomItems(
        mediaTypes: String = "Movie,Series",
        unwatchedOnly: Bool = true,
        genre: String? = nil,
        limit: Int = 12
    ) async throws -> [JellyfinItem] {
        var query = [
            "userId": userID,
            "recursive": "true",
            "includeItemTypes": mediaTypes,
            "sortBy": "Random",
            "limit": "\(limit)",
            "fields": itemFields
        ]
        if unwatchedOnly {
            query["filters"] = "IsUnplayed"
        }
        if let genre, !genre.isEmpty {
            query["genres"] = genre
        }
        return try decode(ItemPage.self, await request("Items", query: query)).items
    }

    /// Queries played items sorted by most recently played for Year in Review aggregation.
    func playedItems(
        includeItemTypes: String,
        start: Int = 0,
        limit: Int = 300
    ) async throws -> ItemPage {
        try decode(ItemPage.self, await request("Items", query: [
            "userId": userID,
            "recursive": "true",
            "includeItemTypes": includeItemTypes,
            "filters": "IsPlayed",
            "sortBy": "DatePlayed",
            "sortOrder": "Descending",
            "startIndex": "\(start)",
            "limit": "\(limit)",
            "fields": "Genres,OriginalTitle,DateCreated,Overview",
            "enableTotalRecordCount": "true"
        ], timeout: 20))
    }

    /// Constructs the Jellyfin 10.9+ Trickplay tile sprite URL.
    func trickplayTileURL(item: String, width: Int, index: Int, mediaSourceID: String? = nil) -> URL {
        var query: [String: String] = [:]
        if let mediaSourceID, !mediaSourceID.isEmpty {
            query["mediaSourceId"] = mediaSourceID
        }
        return url("Videos/\(item)/Trickplay/\(width)/\(index).jpg", query)
    }
}

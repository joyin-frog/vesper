import Foundation

enum DetailLogic {
    static func preferredSeasonID(seasons: [JellyfinItem], nextUp: JellyfinItem?) -> String? {
        if let seasonID = nextUp?.seasonId, seasons.contains(where: { $0.id == seasonID }) {
            return seasonID
        }
        if let parentIndex = nextUp?.parentIndexNumber,
           let matched = seasons.first(where: { $0.indexNumber == parentIndex }) {
            return matched.id
        }
        if let firstRegular = seasons.first(where: { ($0.indexNumber ?? 1) > 0 }) {
            return firstRegular.id
        }
        return seasons.first?.id
    }

    static func preferredEpisode(in episodes: [JellyfinItem], preferredID: String?) -> JellyfinItem? {
        if let preferredID, let matched = episodes.first(where: { $0.id == preferredID }) {
            return matched
        }
        if let firstUnwatched = episodes.first(where: { $0.userData?.played != true }) {
            return firstUnwatched
        }
        return episodes.first
    }

    static func shortEpisodeCode(_ episode: JellyfinItem) -> String? {
        if let season = episode.parentIndexNumber, let number = episode.indexNumber {
            return String(format: "S%dE%02d", season, number)
        }
        if let number = episode.indexNumber {
            return String(format: "E%02d", number)
        }
        return nil
    }

    static func formattedDuration(seconds: Double) -> String {
        let totalMinutes = max(Int(seconds / 60), 1)
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours > 0 {
            return "\(hours) 小时 \(minutes) 分"
        }
        return "\(totalMinutes) 分钟"
    }

    static func streamTypeLabel(_ type: String?) -> String {
        switch type {
        case "Video": "视频"
        case "Audio": "音轨"
        case "Subtitle": "字幕"
        default: type ?? "流"
        }
    }

    static func specSummaryTags(for source: MediaSource) -> [String] {
        var tags: [String] = []
        if let video = source.mediaStreams?.first(where: { $0.type == "Video" }) {
            let w = video.width ?? 0
            let h = video.height ?? 0
            if w >= 3200 || h >= 1600 { tags.append("4K") }
            else if w >= 1800 || h >= 900 { tags.append("1080p") }
            else if h >= 600 { tags.append("720p") }

            if let range = video.videoRangeType?.trimmingCharacters(in: .whitespacesAndNewlines), !range.isEmpty {
                let upper = range.uppercased()
                if upper.contains("DOVI") || upper.contains("DOLBY") { tags.append("DV") }
                else if upper.contains("HDR10+") || upper.contains("HDR10PLUS") { tags.append("HDR10+") }
                else if upper.contains("HDR") { tags.append("HDR") }
                else if upper.contains("HLG") { tags.append("HLG") }
            }
        }
        let audioStreams = source.mediaStreams?.filter { $0.type == "Audio" } ?? []
        if let audio = audioStreams.first(where: { $0.isDefault == true }) ?? audioStreams.first {
            let combined = [audio.displayTitle, audio.title, audio.profile].compactMap { $0 }.joined(separator: " ")
            let codec = (audio.codec ?? "").lowercased()
            if combined.localizedCaseInsensitiveContains("atmos") { tags.append("Atmos") }
            else if codec == "truehd" { tags.append("TrueHD") }
            else if codec.contains("dts") { tags.append("DTS") }
            else if codec == "eac3" { tags.append("DD+") }
            else if codec == "ac3" { tags.append("DD") }
            else if codec == "flac" { tags.append("FLAC") }
        }
        if tags.isEmpty, let container = source.container, !container.isEmpty {
            tags.append(container.uppercased())
        }
        return tags.isEmpty ? ["规格"] : tags
    }

    static func compactSpecLine(for source: MediaSource) -> String {
        var parts: [String] = []
        if let container = source.container, !container.isEmpty {
            parts.append(container.uppercased())
        }
        if let video = source.mediaStreams?.first(where: { $0.type == "Video" }) {
            let label = video.displayTitle ?? video.codec?.uppercased() ?? ""
            if !label.isEmpty { parts.append(label) }
            if let range = video.videoRangeType, !range.isEmpty { parts.append(range) }
        }
        if let audio = source.mediaStreams?.first(where: { $0.type == "Audio" }) {
            let label = audio.displayTitle ?? audio.codec?.uppercased() ?? ""
            if !label.isEmpty { parts.append(label) }
        }
        return parts.joined(separator: " · ")
    }

    static func deduplicatedPeople(_ people: [JellyfinItem.Person], limit: Int) -> [JellyfinItem.Person] {
        var seen: Set<String> = []
        var output: [JellyfinItem.Person] = []
        for person in people where seen.insert(person.id).inserted {
            output.append(person)
            if output.count >= limit { break }
        }
        return output
    }

    static func personSubtitle(_ person: JellyfinItem.Person) -> String? {
        if let role = person.role?.trimmingCharacters(in: .whitespacesAndNewlines), !role.isEmpty {
            return role
        }
        switch person.type {
        case "Director": return "导演"
        case "Writer": return "编剧"
        case "Producer": return "制片"
        case "Actor": return "演员"
        case "Composer": return "配乐"
        default: return person.type
        }
    }
}

#if os(macOS)
import AppKit
import SwiftUI
extension DetailPage {
    func load(preserveSelection: Bool) async {
        if store.demo {
            if !preserveSelection {
                model.error = nil
                model.sources = []
                model.sourceID = ""
                model.seasons = []
                model.episodes = []
                model.selectedEpisode = nil
                model.nextUpEpisode = nil
                model.expandedEpisodeID = nil
            }
            model.item = initial
            model.similar = Array(
                store.shelves.flatMap(\.items)
                    .filter { $0.id != initial.id }
                    .prefix(8)
            )
            return
        }

        let targetID = (initial.type == "Episode" ? initial.seriesId : nil) ?? initial.id
        let cached = await store.cachedDetail(itemID: targetID)
        guard !Task.isCancelled else { return }

        if let cached {
            model.error = nil
            model.item = cached.item
            model.similar = cached.similar
            model.seasons = cached.seasons
            model.nextUpEpisode = cached.nextUp
            store.prefetchDetailArtwork(item: cached.item, similar: cached.similar)
            if cached.item.isSeries {
                let focusedEpisode = initial.type == "Episode" ? initial : cached.nextUp
                if !preserveSelection || model.seasonID.isEmpty {
                    model.preferredEpisodeID = focusedEpisode?.id
                    let targetSeason = Self.preferredSeasonID(seasons: cached.seasons, nextUp: focusedEpisode) ?? ""
                    if !targetSeason.isEmpty,
                       let cachedEps = await store.cachedEpisodes(seriesID: cached.item.id, seasonID: targetSeason),
                       !Task.isCancelled {
                        model.episodes = cachedEps.episodes
                        model.selectedEpisode = Self.preferredEpisode(
                            in: cachedEps.episodes,
                            preferredID: model.preferredEpisodeID
                        )
                    }
                    model.seasonID = targetSeason
                }
            } else if !preserveSelection {
                model.seasons = []
                model.episodes = []
                model.selectedEpisode = nil
                model.expandedEpisodeID = nil
            }
        } else if !preserveSelection {
            model.error = nil
            model.sources = []
            model.sourceID = ""
            model.seasons = []
            model.episodes = []
            model.selectedEpisode = nil
            model.nextUpEpisode = nil
            model.expandedEpisodeID = nil
            model.similar = []
            model.item = initial
        }

        guard let client = store.client else {
            if cached == nil { model.item = initial }
            return
        }

        // Fresh cached detail: avoid redundant metadata network requests on repeat navigation.
        if !preserveSelection, let cached, MetadataCache.isFresh(cached.cachedAt, ttl: MetadataCache.detailTTL) {
            if !cached.item.isSeries && model.sources.isEmpty {
                if let sources = try? await client.playbackInfo(item: cached.item.id, policy: store.policy).mediaSources,
                   !Task.isCancelled {
                    model.sources = sources
                }
            }
            return
        }

        do {
            async let itemTask = client.item(id: targetID)
            async let similarTask = try? client.similar(item: targetID)
            let (fresh, similarItems) = (try await itemTask, await similarTask ?? [])
            guard !Task.isCancelled else { return }
            model.error = nil
            model.item = fresh
            model.similar = similarItems
            store.prefetchDetailArtwork(item: fresh, similar: similarItems)

            if fresh.isSeries {
                async let seasonsTask = client.seasons(series: fresh.id)
                async let nextUpTask = try? client.nextUp(series: fresh.id).first
                let (seasons, nextUp) = (try await seasonsTask, await nextUpTask)
                guard !Task.isCancelled else { return }
                model.seasons = seasons
                model.nextUpEpisode = nextUp
                await store.saveCachedDetail(
                    MetadataCache.ItemDetailEntry(
                        item: fresh,
                        similar: similarItems,
                        seasons: seasons,
                        nextUp: nextUp,
                        cachedAt: Date()
                    ),
                    itemID: targetID
                )
                let focusedEpisode = initial.type == "Episode" ? initial : nextUp
                if !preserveSelection || model.seasonID.isEmpty {
                    model.preferredEpisodeID = focusedEpisode?.id
                    model.seasonID = Self.preferredSeasonID(seasons: seasons, nextUp: focusedEpisode) ?? ""
                } else {
                    await loadEpisodes(forceRefresh: true)
                }
            } else {
                await store.saveCachedDetail(
                    MetadataCache.ItemDetailEntry(
                        item: fresh,
                        similar: similarItems,
                        seasons: [],
                        nextUp: nil,
                        cachedAt: Date()
                    ),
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

    func loadEpisodes(forceRefresh: Bool = false) async {
        guard !model.seasonID.isEmpty else { return }
        let season = model.seasonID
        let previouslySelectedID = model.selectedEpisode?.id

        let cached = await store.cachedEpisodes(seriesID: item.id, seasonID: season)
        guard model.seasonID == season, !Task.isCancelled else { return }
        if let cached {
            model.episodes = cached.episodes
            model.selectedEpisode = Self.preferredEpisode(
                in: cached.episodes,
                preferredID: model.preferredEpisodeID ?? previouslySelectedID
            )
            model.preferredEpisodeID = nil
            if !forceRefresh, MetadataCache.isFresh(cached.cachedAt, ttl: MetadataCache.episodesTTL) {
                return
            }
        }

        guard let client = store.client else { return }
        model.loadingEpisodes = model.episodes.isEmpty
        defer { if model.seasonID == season { model.loadingEpisodes = false } }
        do {
            let episodes = try await client.episodes(series: item.id, season: season)
            guard model.seasonID == season, !Task.isCancelled else { return }
            model.episodes = episodes
            model.selectedEpisode = Self.preferredEpisode(
                in: episodes,
                preferredID: model.preferredEpisodeID ?? previouslySelectedID
            )
            model.preferredEpisodeID = nil
            await store.saveCachedEpisodes(episodes, seriesID: item.id, seasonID: season)
        } catch {
            if !Task.isCancelled && cached == nil { model.error = error.localizedDescription }
        }
    }

    func loadSelectedEpisodeSources() async {
        guard item.isSeries, let episode = model.selectedEpisode, let client = store.client else { return }
        model.sourceID = ""
        model.sources = []
        do {
            let sources = try await client.playbackInfo(item: episode.id, policy: store.policy).mediaSources ?? []
            guard !Task.isCancelled, model.selectedEpisode?.id == episode.id else { return }
            model.sources = sources
        } catch {
            if !Task.isCancelled, model.selectedEpisode?.id == episode.id { model.sources = [] }
        }
    }

    nonisolated static func preferredSeasonID(seasons: [JellyfinItem], nextUp: JellyfinItem?) -> String? {
        DetailLogic.preferredSeasonID(seasons: seasons, nextUp: nextUp)
    }

    static func preferredEpisode(in episodes: [JellyfinItem], preferredID: String?) -> JellyfinItem? {
        DetailLogic.preferredEpisode(in: episodes, preferredID: preferredID)
    }

    static func shortEpisodeCode(_ episode: JellyfinItem) -> String? {
        DetailLogic.shortEpisodeCode(episode)
    }

    static func formattedDuration(seconds: Double) -> String {
        DetailLogic.formattedDuration(seconds: seconds)
    }

    static func streamTypeLabel(_ type: String?) -> String {
        DetailLogic.streamTypeLabel(type)
    }

    static func specSummaryTags(for source: MediaSource) -> [String] {
        DetailLogic.specSummaryTags(for: source)
    }

    static func compactSpecLine(for source: MediaSource) -> String {
        DetailLogic.compactSpecLine(for: source)
    }

    static func deduplicatedPeople(_ people: [JellyfinItem.Person], limit: Int) -> [JellyfinItem.Person] {
        DetailLogic.deduplicatedPeople(people, limit: limit)
    }

    static func personSubtitle(_ person: JellyfinItem.Person) -> String? {
        DetailLogic.personSubtitle(person)
    }
}
#endif

import Foundation
import MediaPlayer

#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

struct SystemMediaMetadata: Equatable, Sendable {
    let title: String
    let artist: String?
    let albumTitle: String?
    let duration: Double
    let elapsedTime: Double
    let playbackRate: Double
    let isPlaying: Bool
    let canSkipPrevious: Bool
    let canSkipNext: Bool

    static func build(
        title fallbackTitle: String,
        item: JellyfinItem?,
        position: Double,
        duration: Double,
        paused: Bool,
        ended: Bool,
        playbackSpeed: String,
        hasPrevious: Bool,
        hasNext: Bool
    ) -> SystemMediaMetadata {
        let resolvedTitle: String
        let resolvedArtist: String?
        let resolvedAlbum: String?

        if let item {
            if item.type == "Episode" {
                let series = item.seriesName?.trimmingCharacters(in: .whitespacesAndNewlines)
                let code = episodeCode(season: item.parentIndexNumber, episode: item.indexNumber)
                if let series, !series.isEmpty {
                    resolvedTitle = code.map { "\(series) · \($0)" } ?? series
                    resolvedArtist = item.name
                    resolvedAlbum = series
                } else {
                    resolvedTitle = item.name
                    resolvedArtist = code
                    resolvedAlbum = "Vesper"
                }
            } else {
                resolvedTitle = item.name
                var parts: [String] = []
                if let year = item.productionYear { parts.append(String(year)) }
                if let genres = item.genres, !genres.isEmpty {
                    parts.append(genres.prefix(2).joined(separator: " / "))
                }
                resolvedArtist = parts.isEmpty ? "Vesper" : parts.joined(separator: " · ")
                resolvedAlbum = "Vesper"
            }
        } else {
            resolvedTitle = fallbackTitle
            resolvedArtist = "本地文件"
            resolvedAlbum = "Vesper"
        }

        let safeDuration = (duration.isFinite && duration > 0) ? duration : 0
        let rawElapsed = (position.isFinite && position > 0) ? position : 0
        let safeElapsed = safeDuration > 0 ? min(rawElapsed, safeDuration) : rawElapsed
        let playing = !paused && !ended
        let numericSpeed = Double(playbackSpeed).flatMap { ($0.isFinite && $0 > 0) ? $0 : nil } ?? 1.0

        return SystemMediaMetadata(
            title: resolvedTitle,
            artist: resolvedArtist,
            albumTitle: resolvedAlbum,
            duration: safeDuration,
            elapsedTime: safeElapsed,
            playbackRate: playing ? numericSpeed : 0.0,
            isPlaying: playing,
            canSkipPrevious: hasPrevious,
            canSkipNext: hasNext
        )
    }

    private static func episodeCode(season: Int?, episode: Int?) -> String? {
        if let season, let episode {
            return String(format: "S%dE%02d", season, episode)
        }
        if let episode {
            return String(format: "E%02d", episode)
        }
        return nil
    }
}

@MainActor
final class SystemMediaController {
    struct Handlers {
        let onPlay: @MainActor () -> Void
        let onPause: @MainActor () -> Void
        let onTogglePlayPause: @MainActor () -> Void
        let onStop: @MainActor () -> Void
        let onSkipForward: @MainActor (Double) -> Void
        let onSkipBackward: @MainActor (Double) -> Void
        let onSeek: @MainActor (Double) -> Void
        let onNextTrack: @MainActor () -> Void
        let onPreviousTrack: @MainActor () -> Void
        let onChangeRate: @MainActor (Double) -> Void
    }

    private let enabled: Bool
    private var handlers: Handlers?
    private var registered = false
    private var lastMetadata: SystemMediaMetadata?
    private var lastPushDate = Date.distantPast
    private var artworkItemID: String?
    private var artworkTask: Task<Void, Never>?
    private var cachedArtwork: MPMediaItemArtwork?

    init(enabled: Bool = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil) {
        self.enabled = enabled
    }

    deinit {
        artworkTask?.cancel()
    }

    func configure(handlers: Handlers) {
        self.handlers = handlers
        guard enabled, !registered else { return }
        registered = true
        registerCommands()
    }

    func update(
        metadata: SystemMediaMetadata,
        item: JellyfinItem?,
        client: JellyfinClient?,
        force: Bool = false
    ) {
        guard enabled else { return }

        let targetArtworkID = item?.id
        if targetArtworkID != artworkItemID {
            artworkTask?.cancel()
            artworkTask = nil
            artworkItemID = targetArtworkID
            cachedArtwork = nil
            if let item, let client {
                loadArtwork(for: item, client: client)
            }
        }

        let shouldPush: Bool
        if force || lastMetadata == nil {
            shouldPush = true
        } else if let prev = lastMetadata {
            let structuralChange =
                prev.title != metadata.title ||
                prev.artist != metadata.artist ||
                prev.albumTitle != metadata.albumTitle ||
                prev.isPlaying != metadata.isPlaying ||
                prev.playbackRate != metadata.playbackRate ||
                prev.canSkipPrevious != metadata.canSkipPrevious ||
                prev.canSkipNext != metadata.canSkipNext ||
                abs(prev.duration - metadata.duration) > 0.5
            let elapsedSincePush = Date().timeIntervalSince(lastPushDate)
            let expectedElapsed = prev.isPlaying
                ? prev.elapsedTime + elapsedSincePush * prev.playbackRate
                : prev.elapsedTime
            let driftExceeded = abs(metadata.elapsedTime - expectedElapsed) > 2.5
            shouldPush = structuralChange || driftExceeded || elapsedSincePush >= 5.0
        } else {
            shouldPush = true
        }

        guard shouldPush else { return }
        lastMetadata = metadata
        lastPushDate = Date()
        pushToSystem(metadata)
    }

    func clear() {
        artworkTask?.cancel()
        artworkTask = nil
        artworkItemID = nil
        cachedArtwork = nil
        lastMetadata = nil
        lastPushDate = .distantPast
        guard enabled else { return }
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = nil
        center.playbackState = .stopped
        let commands = MPRemoteCommandCenter.shared()
        commands.playCommand.isEnabled = false
        commands.pauseCommand.isEnabled = false
        commands.togglePlayPauseCommand.isEnabled = false
        commands.stopCommand.isEnabled = false
        commands.skipForwardCommand.isEnabled = false
        commands.skipBackwardCommand.isEnabled = false
        commands.changePlaybackPositionCommand.isEnabled = false
        commands.nextTrackCommand.isEnabled = false
        commands.previousTrackCommand.isEnabled = false
        commands.changePlaybackRateCommand.isEnabled = false
    }

    nonisolated private func registerCommands() {
        let commands = MPRemoteCommandCenter.shared()

        commands.playCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.handlers?.onPlay() }
            return .success
        }
        commands.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.handlers?.onPause() }
            return .success
        }
        commands.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.handlers?.onTogglePlayPause() }
            return .success
        }
        commands.stopCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.handlers?.onStop() }
            return .success
        }

        commands.skipForwardCommand.preferredIntervals = [15]
        commands.skipForwardCommand.addTarget { [weak self] event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? 15
            Task { @MainActor [weak self] in self?.handlers?.onSkipForward(interval) }
            return .success
        }

        commands.skipBackwardCommand.preferredIntervals = [15]
        commands.skipBackwardCommand.addTarget { [weak self] event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? 15
            Task { @MainActor [weak self] in self?.handlers?.onSkipBackward(interval) }
            return .success
        }

        commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let target = positionEvent.positionTime
            Task { @MainActor [weak self] in self?.handlers?.onSeek(target) }
            return .success
        }

        commands.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.handlers?.onNextTrack() }
            return .success
        }

        commands.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.handlers?.onPreviousTrack() }
            return .success
        }

        commands.changePlaybackRateCommand.supportedPlaybackRates = [0.75, 1.0, 1.25, 1.5, 2.0]
        commands.changePlaybackRateCommand.addTarget { [weak self] event in
            guard let rateEvent = event as? MPChangePlaybackRateCommandEvent else {
                return .commandFailed
            }
            let rate = Double(rateEvent.playbackRate)
            Task { @MainActor [weak self] in self?.handlers?.onChangeRate(rate) }
            return .success
        }
    }

    private func pushToSystem(_ metadata: SystemMediaMetadata) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: metadata.title,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: metadata.elapsedTime,
            MPNowPlayingInfoPropertyPlaybackRate: metadata.playbackRate,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue
        ]
        if let artist = metadata.artist, !artist.isEmpty {
            info[MPMediaItemPropertyArtist] = artist
        }
        if let album = metadata.albumTitle, !album.isEmpty {
            info[MPMediaItemPropertyAlbumTitle] = album
        }
        if metadata.duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = metadata.duration
        }
        if let artwork = cachedArtwork {
            info[MPMediaItemPropertyArtwork] = artwork
        }

        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = info
        center.playbackState = metadata.isPlaying ? .playing : .paused

        let commands = MPRemoteCommandCenter.shared()
        commands.playCommand.isEnabled = true
        commands.pauseCommand.isEnabled = true
        commands.togglePlayPauseCommand.isEnabled = true
        commands.stopCommand.isEnabled = true
        commands.skipForwardCommand.isEnabled = true
        commands.skipBackwardCommand.isEnabled = true
        commands.changePlaybackPositionCommand.isEnabled = metadata.duration > 0
        commands.nextTrackCommand.isEnabled = metadata.canSkipNext
        commands.previousTrackCommand.isEnabled = metadata.canSkipPrevious
        commands.changePlaybackRateCommand.isEnabled = true
    }

    private func loadArtwork(for item: JellyfinItem, client: JellyfinClient) {
        let targetID = item.id
        let artworkURL: URL?
        if let tag = item.imageTags?["Primary"] {
            artworkURL = client.imageURL(item: item.id, type: "Primary", tag: tag, width: 600)
        } else if let backdrop = item.backdropImageTags?.first {
            artworkURL = client.imageURL(item: item.id, type: "Backdrop", tag: backdrop, width: 600)
        } else if let seriesID = item.seriesId, let tag = item.parentLogoImageTag {
            artworkURL = client.imageURL(item: seriesID, type: "Logo", tag: tag, width: 600)
        } else {
            artworkURL = nil
        }
        guard let artworkURL else { return }

        artworkTask = Task { [weak self] in
            guard let image = await ArtworkCache.shared.image(for: artworkURL, client: client),
                  !Task.isCancelled,
                  let self,
                  self.artworkItemID == targetID else { return }
            let size = image.size
            #if os(macOS)
            let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            let tiffData = cgImage == nil ? image.tiffRepresentation : nil
            guard let artwork = Self.makeNonisolatedArtwork(size: size, cgImage: cgImage, tiffData: tiffData) else {
                return
            }
            #elseif os(iOS)
            let cgImage = image.vesperCGImage
            let pngData = cgImage == nil ? image.vesperPNGData() : nil
            guard let artwork = Self.makeNonisolatedArtwork(size: size, cgImage: cgImage, imageData: pngData) else {
                return
            }
            #endif
            self.cachedArtwork = artwork
            if let metadata = self.lastMetadata {
                self.pushToSystem(metadata)
            }
        }
    }

    /// Creates `MPMediaItemArtwork` outside `@MainActor` isolation because MediaPlayer invokes
    /// the requestHandler on its internal background `accessQueue` (Swift 6 would otherwise trap).
    #if os(macOS)
    nonisolated static func makeNonisolatedArtwork(
        size: CGSize,
        cgImage: CGImage?,
        tiffData: Data?
    ) -> MPMediaItemArtwork? {
        let safeSize = (size.width > 0 && size.height > 0) ? size : CGSize(width: 300, height: 300)
        if let cgImage {
            return MPMediaItemArtwork(boundsSize: safeSize) { _ in
                NSImage(cgImage: cgImage, size: safeSize)
            }
        }
        if let tiffData {
            return MPMediaItemArtwork(boundsSize: safeSize) { _ in
                NSImage(data: tiffData) ?? NSImage(size: safeSize)
            }
        }
        return nil
    }
    #elseif os(iOS)
    nonisolated static func makeNonisolatedArtwork(
        size: CGSize,
        cgImage: CGImage?,
        imageData: Data?
    ) -> MPMediaItemArtwork? {
        let safeSize = (size.width > 0 && size.height > 0) ? size : CGSize(width: 300, height: 300)
        if let cgImage {
            return MPMediaItemArtwork(boundsSize: safeSize) { _ in
                UIImage(cgImage: cgImage)
            }
        }
        if let imageData {
            return MPMediaItemArtwork(boundsSize: safeSize) { _ in
                UIImage(data: imageData) ?? UIImage()
            }
        }
        return nil
    }
    #endif
}

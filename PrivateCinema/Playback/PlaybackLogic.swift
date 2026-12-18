import Foundation

enum PlaybackLogic {
    static let defaultSeekStep: Double = 15
    static let coarseSeekStep: Double = 30

    enum SeekDirection: Equatable, Sendable {
        case backward
        case forward
    }

    enum OSDAutoHidePolicy {
        static let canvasIdleDelayMs = 1800
        static let controlsIdleDelayMs = 3000

        static func hideDelayMs(
            hoveringControls: Bool,
            hoveringTopBar: Bool,
            volumePopoverVisible: Bool
        ) -> Int {
            (hoveringControls || hoveringTopBar || volumePopoverVisible)
                ? controlsIdleDelayMs
                : canvasIdleDelayMs
        }

        static func canAutoHide(
            seeking: Bool,
            volumeDragging: Bool,
            hasActivePopover: Bool
        ) -> Bool {
            !seeking && !volumeDragging && !hasActivePopover
        }
    }

    /// Formats the progress-bar hover tooltip text while keeping long chapter titles compact.
    static func formatProgressTooltip(timeText: String, chapterTitle: String?, maxChapterCharacters: Int = 18) -> String {
        guard let raw = chapterTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return timeText
        }
        if raw.count > maxChapterCharacters {
            return "\(timeText) · \(raw.prefix(maxChapterCharacters))…"
        }
        return "\(timeText) · \(raw)"
    }

    /// Deterministic state machine ensuring a movie switch never exposes stale Metal frames
    /// or misattributes queued libmpv events from the previous file to the newly requested movie.
    struct LoadTransitionState: Equatable, Sendable {
        static let settleDurationSeconds: TimeInterval = 0.12

        private(set) var awaitingStartFile = false
        private(set) var activePlaylistEntryID: Int64?
        private(set) var fileLoaded = false
        private(set) var videoReconfigured = false
        private(set) var playbackRestarted = false
        private(set) var videoReady = false
        private var readyCandidateSince: TimeInterval?
        private var readyCandidatePosition: Double?

        mutating func beginLoad() {
            awaitingStartFile = true
            activePlaylistEntryID = nil
            fileLoaded = false
            videoReconfigured = false
            playbackRestarted = false
            videoReady = false
            readyCandidateSince = nil
            readyCandidatePosition = nil
        }

        mutating func reset() {
            awaitingStartFile = false
            activePlaylistEntryID = nil
            fileLoaded = false
            videoReconfigured = false
            playbackRestarted = false
            videoReady = false
            readyCandidateSince = nil
            readyCandidatePosition = nil
        }

        mutating func handleStartFile(playlistEntryID: Int64) {
            awaitingStartFile = false
            activePlaylistEntryID = playlistEntryID
            fileLoaded = false
            videoReconfigured = false
            playbackRestarted = false
            videoReady = false
            readyCandidateSince = nil
            readyCandidatePosition = nil
        }

        /// Returns `true` when the event belongs to the active movie load.
        @discardableResult
        mutating func handleFileLoaded() -> Bool {
            guard !awaitingStartFile else { return false }
            fileLoaded = true
            return true
        }

        @discardableResult
        mutating func handleVideoReconfig() -> Bool {
            guard !awaitingStartFile else { return false }
            videoReconfigured = true
            return true
        }

        @discardableResult
        mutating func handlePlaybackRestart() -> Bool {
            guard !awaitingStartFile else { return false }
            playbackRestarted = true
            return true
        }

        func matchesActiveFile(playlistEntryID: Int64) -> Bool {
            guard !awaitingStartFile else { return false }
            if let active = activePlaylistEntryID {
                return active == playlistEntryID
            }
            return true
        }

        /// Evaluates whether the newly loaded file has genuinely decoded and presented
        /// a fresh frame to the Metal swapchain, making it safe to unhide the video surface.
        @discardableResult
        mutating func evaluateVideoReady(
            hasVideoTrack: Bool,
            voConfigured: Bool,
            seeking: Bool,
            pausedForCache: Bool,
            coreIdle: Bool,
            paused: Bool = false,
            position: Double?,
            nowSeconds: TimeInterval
        ) -> Bool {
            if videoReady { return true }
            guard !awaitingStartFile, fileLoaded, playbackRestarted,
                  !seeking, !pausedForCache, let position, position.isFinite else {
                readyCandidateSince = nil
                readyCandidatePosition = nil
                return false
            }
            if !hasVideoTrack {
                videoReady = true
                return true
            }
            guard videoReconfigured, voConfigured, (!coreIdle || paused) else {
                readyCandidateSince = nil
                readyCandidatePosition = nil
                return false
            }
            if let initialPos = readyCandidatePosition, abs(position - initialPos) >= 0.015 {
                videoReady = true
                return true
            }
            if let since = readyCandidateSince {
                if nowSeconds - since >= Self.settleDurationSeconds {
                    videoReady = true
                    return true
                }
            } else {
                readyCandidateSince = nowSeconds
                readyCandidatePosition = position
            }
            return false
        }
    }

    struct LocalCheckpoint: Codable, Equatable {
        let position: Double
        let savedAt: Date
    }

    struct RawSubtitleTrack: Equatable {
        let id: String
        let title: String?
        let language: String?
        let selected: Bool
        var secondarySelected: Bool = false
        var codec: String? = nil
        let externalFilename: String?
    }

    struct ExternalSubtitleSource: Equatable {
        let index: Int
        let title: String
        let url: String
        var codec: String? = nil
    }

    struct Chapter: Identifiable, Equatable, Sendable {
        let index: Int
        let title: String
        let startTime: Double
        var id: Int { index }
    }

    struct SkipSegment: Equatable, Sendable {
        enum Kind: String, Equatable, Sendable {
            case intro, outro
        }
        let kind: Kind
        let start: Double
        let end: Double

        var label: String {
            switch kind {
            case .intro: "跳过片头"
            case .outro: "跳过片尾"
            }
        }
    }

    static func currentChapter(at position: Double, in chapters: [Chapter]) -> Chapter? {
        guard !chapters.isEmpty, position.isFinite else { return nil }
        return chapters.last { $0.startTime <= position + 0.5 }
    }

    /// Resolves an active skip segment from verified Jellyfin MediaSegments first,
    /// falling back to clearly named MKV chapters (OP / Opening / Intro / ED / Ending / Outro).
    /// Never guesses or fabricates segments when no reliable metadata exists.
    static func activeSkipSegment(
        at position: Double,
        duration: Double,
        segments: [MediaSegment],
        chapters: [Chapter]
    ) -> SkipSegment? {
        guard position.isFinite, position >= 0 else { return nil }

        for segment in segments {
            let start = segment.startSeconds
            let end = segment.endSeconds
            guard end > start + 5 else { continue }
            guard position >= start && position < end - 1.5 else { continue }
            switch segment.type.lowercased() {
            case "intro":
                return SkipSegment(kind: .intro, start: start, end: end)
            case "outro":
                return SkipSegment(kind: .outro, start: start, end: end)
            default:
                continue
            }
        }

        guard !chapters.isEmpty, duration > 0 else { return nil }
        for idx in chapters.indices {
            let chapter = chapters[idx]
            let start = max(chapter.startTime, 0)
            let end = idx + 1 < chapters.count ? chapters[idx + 1].startTime : duration
            let length = end - start
            guard length >= 15, length <= 240 else { continue }
            guard position >= start && position < end - 1.5 else { continue }
            let lower = chapter.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if isIntroChapterTitle(lower) {
                return SkipSegment(kind: .intro, start: start, end: end)
            }
            if isOutroChapterTitle(lower) {
                return SkipSegment(kind: .outro, start: start, end: end)
            }
        }
        return nil
    }

    private static func isIntroChapterTitle(_ title: String) -> Bool {
        guard !title.isEmpty else { return false }
        let exact: Set<String> = ["op", "opening", "intro", "opening theme", "opening credits", "片头", "片头曲", "序幕"]
        if exact.contains(title) { return true }
        return title.hasPrefix("op ") || title.hasPrefix("op:") || title.hasPrefix("opening ")
            || title.hasPrefix("intro ") || title.contains("片头")
    }

    private static func isOutroChapterTitle(_ title: String) -> Bool {
        guard !title.isEmpty else { return false }
        let exact: Set<String> = ["ed", "ending", "outro", "credits", "end credits", "ending theme", "片尾", "片尾曲"]
        if exact.contains(title) { return true }
        return title.hasPrefix("ed ") || title.hasPrefix("ed:") || title.hasPrefix("ending ")
            || title.hasPrefix("outro ") || title.contains("片尾")
    }

    struct NextEpisodeCountdown: Equatable, Sendable {
        static let defaultDuration = 10

        private(set) var remaining: Int?
        private(set) var cancelledForCurrentEpisode = false

        var isActive: Bool { remaining != nil }

        @discardableResult
        mutating func start(
            seconds: Int = defaultDuration,
            enabled: Bool,
            hasNextEpisode: Bool
        ) -> Bool {
            guard enabled, hasNextEpisode, !cancelledForCurrentEpisode, seconds > 0 else {
                remaining = nil
                return false
            }
            remaining = seconds
            return true
        }

        /// Advances by 1 second. Returns `true` when the countdown reaches 0 and should trigger auto-play.
        mutating func tick() -> Bool {
            guard let current = remaining else { return false }
            if current <= 1 {
                remaining = nil
                return true
            }
            remaining = current - 1
            return false
        }

        mutating func cancel(suppressForCurrentEpisode: Bool = true) {
            remaining = nil
            if suppressForCurrentEpisode {
                cancelledForCurrentEpisode = true
            }
        }

        mutating func reset() {
            remaining = nil
            cancelledForCurrentEpisode = false
        }
    }

    struct SpeedBoostState: Equatable, Sendable {
        static let boostRate = "2"

        private(set) var isActive = false
        private(set) var restoredSpeed: String?

        mutating func begin(currentSpeed: String) -> String? {
            guard !isActive else { return nil }
            let trimmed = currentSpeed.trimmingCharacters(in: .whitespacesAndNewlines)
            let baseline = trimmed.isEmpty ? "1" : trimmed
            restoredSpeed = baseline
            isActive = true
            if let numeric = Double(baseline), numeric >= 2.0 {
                return baseline
            }
            return Self.boostRate
        }

        mutating func end() -> String? {
            guard isActive else { return nil }
            let target = restoredSpeed ?? "1"
            isActive = false
            restoredSpeed = nil
            return target
        }

        mutating func reset() {
            isActive = false
            restoredSpeed = nil
        }
    }

    struct SeekHUDAccumulator: Equatable, Sendable {
        private(set) var totalSeconds: Int = 0

        @discardableResult
        mutating func add(_ deltaSeconds: Double) -> Int {
            let rounded = Int(deltaSeconds.rounded())
            guard rounded != 0 else { return totalSeconds }
            if (totalSeconds > 0 && rounded < 0) || (totalSeconds < 0 && rounded > 0) {
                totalSeconds = rounded
            } else {
                totalSeconds += rounded
            }
            return totalSeconds
        }

        mutating func reset() {
            totalSeconds = 0
        }

        var formattedLabel: String {
            if totalSeconds > 0 { return "+\(totalSeconds) 秒" }
            if totalSeconds < 0 { return "\(totalSeconds) 秒" }
            return "0 秒"
        }
    }

    static func bufferedProgress(
        position: Double,
        duration: Double,
        cacheTime: Double?,
        cacheDuration: Double?
    ) -> Double {
        guard duration.isFinite, duration > 0 else { return 0 }
        let safePosition = (position.isFinite && position > 0) ? position : 0
        let timeCandidate = cacheTime.flatMap { ($0.isFinite && $0 >= 0) ? $0 : nil }
        let durationCandidate = cacheDuration.flatMap { ($0.isFinite && $0 >= 0) ? (safePosition + $0) : nil }
        let bufferedEnd: Double
        switch (timeCandidate, durationCandidate) {
        case let (t?, d?):
            bufferedEnd = max(t, d)
        case let (t?, nil):
            bufferedEnd = t
        case let (nil, d?):
            bufferedEnd = d
        case (nil, nil):
            return 0
        }
        guard bufferedEnd.isFinite, bufferedEnd >= 0 else { return 0 }
        return min(max(bufferedEnd / duration, 0), 1)
    }

    static func resolveStartPosition(
        itemID: String,
        sourceID: String,
        serverPosition: Double,
        serverPlayed: Bool,
        serverLastPlayed: Date?,
        localCheckpoint: LocalCheckpoint?,
        restart: Bool = false
    ) -> Double {
        if restart { return 0 }
        let canUseServer = normalizeID(sourceID) == normalizeID(itemID)
        if !canUseServer {
            return localCheckpoint?.position ?? 0
        }
        if let local = localCheckpoint, let remoteDate = serverLastPlayed, local.savedAt > remoteDate {
            return local.position
        }
        if serverPlayed {
            return 0
        }
        return serverPosition > 0 ? serverPosition : (localCheckpoint?.position ?? 0)
    }

    static func shouldApplyPendingReport(
        remotePositionTicks: Int64,
        remotePlayed: Bool,
        remoteLastPlayed: Date?,
        pendingPositionTicks: Int64,
        pendingSavedAt: Date
    ) -> Bool {
        guard !remotePlayed else { return false }
        let isNewer = remoteLastPlayed.map { $0 < pendingSavedAt } ?? false
        return remotePositionTicks == 0 || remotePositionTicks == pendingPositionTicks || isNewer
    }

    static func mergeSubtitles(
        mpvTracks: [RawSubtitleTrack],
        externalSources: [ExternalSubtitleSource],
        loadedExternalURLs: [Int: String],
        overriddenPrimaryID: String? = nil,
        overriddenSecondaryID: String? = nil
    ) -> [PlaybackSession.Track] {
        let externalByURL = Dictionary(
            externalSources.map { ($0.url, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let loadedPathToServerID: [String: String] = Dictionary(
            loadedExternalURLs.map { ($0.value, "server-\($0.key)") },
            uniquingKeysWith: { first, _ in first }
        )
        var loadedURLs = Set<String>()
        var result: [PlaybackSession.Track] = []

        for track in mpvTracks {
            if BilingualSubtitleMerger.isMergedTrackFilename(track.externalFilename) {
                continue
            }
            var displayTitle = track.title ?? track.language ?? "轨道 \(track.id)"
            var serverAlias: String?
            if let filename = track.externalFilename {
                loadedURLs.insert(filename)
                if let matched = externalByURL[filename] {
                    displayTitle = matched.title
                }
                serverAlias = loadedPathToServerID[filename]
            }
            let isPrimary: Bool
            if let overriddenPrimaryID {
                isPrimary = track.id == overriddenPrimaryID || (serverAlias != nil && serverAlias == overriddenPrimaryID)
            } else {
                isPrimary = track.selected
            }
            let isSecondary: Bool
            if let overriddenSecondaryID {
                isSecondary = track.id == overriddenSecondaryID || (serverAlias != nil && serverAlias == overriddenSecondaryID)
            } else {
                isSecondary = track.secondarySelected
            }
            result.append(PlaybackSession.Track(
                id: track.id,
                title: displayTitle,
                selected: isPrimary,
                secondarySelected: isSecondary,
                isBitmap: TrackSelector.isBitmapCodec(track.codec)
            ))
        }

        for external in externalSources {
            if loadedURLs.contains(external.url) { continue }
            if let loaded = loadedExternalURLs[external.index], loadedURLs.contains(loaded) { continue }
            let extID = "server-\(external.index)"
            result.append(PlaybackSession.Track(
                id: extID,
                title: external.title,
                selected: overriddenPrimaryID == extID,
                secondarySelected: overriddenSecondaryID == extID,
                isBitmap: TrackSelector.isBitmapCodec(external.codec)
            ))
        }
        // Keep text subtitles (SRT/ASS/VTT) cleanly above bitmap tracks (PGS/VobSub) so users find
        // crisp stylable subtitles immediately while preserving relative order inside each group.
        let textTracks = result.filter { !$0.isBitmap }
        let bitmapTracks = result.filter(\.isBitmap)
        return textTracks + bitmapTracks
    }

    static func parseJellyfinDate(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }

    static func isSubtitleFile(_ url: URL) -> Bool {
        let extensions: Set<String> = ["srt", "ass", "ssa", "vtt", "sub", "sup", "idx", "mks", "smi"]
        return extensions.contains(url.pathExtension.lowercased())
    }

    private static func normalizeID(_ id: String) -> String {
        id.replacingOccurrences(of: "-", with: "").lowercased()
    }
}

final class SleepPreventer: @unchecked Sendable {
    private let lock = NSLock()
    private var token: NSObjectProtocol?

    var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return token != nil
    }

    func setActive(_ active: Bool) {
        lock.lock()
        defer { lock.unlock() }
        if active {
            guard token == nil else { return }
            token = ProcessInfo.processInfo.beginActivity(
                options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled, .userInitiated],
                reason: "Vesper video playback"
            )
        } else if let current = token {
            ProcessInfo.processInfo.endActivity(current)
            token = nil
        }
    }

    deinit {
        if let current = token {
            ProcessInfo.processInfo.endActivity(current)
        }
    }
}

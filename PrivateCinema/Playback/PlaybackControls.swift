import Foundation

/// Value state makes per-item vs app-session reset boundaries and skip precedence independently testable.
struct PlaybackControls: Equatable {
    struct Notice: Equatable {
        let id = UUID()
        let text: String
    }

    var subtitleDelay: Double = 0
    var audioDelay: Double = 0
    private(set) var skippedIntros: Set<String> = []
    private(set) var skippedOutros: Set<String> = []

    mutating func resetItem() {
        subtitleDelay = 0
        skippedIntros = []
        skippedOutros = []
    }

    enum SegmentAction: Equatable { case none, seek(Double), next }

    mutating func segmentAction(
        _ segment: PlaybackLogic.SkipSegment,
        automatic: Bool,
        autoIntro: Bool,
        outroNext: Bool,
        isEpisode: Bool,
        hasNext: Bool
    ) -> SegmentAction {
        let key = "\(segment.start):\(segment.end)"
        switch segment.kind {
        case .intro:
            if automatic {
                guard autoIntro, !skippedIntros.contains(key) else { return .none }
            }
            skippedIntros.insert(key)
            return .seek(segment.end)
        case .outro:
            if automatic {
                guard outroNext, isEpisode, hasNext, !skippedOutros.contains(key) else { return .none }
            }
            skippedOutros.insert(key)
            if outroNext && isEpisode && hasNext { return .next }
            return .seek(segment.end)
        }
    }
}

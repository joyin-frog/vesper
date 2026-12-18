import Foundation

/// A single subtitle display interval in milliseconds, extracted without OCR or text decoding.
struct SubtitleTimeSpan: Equatable, Sendable {
    let startMs: Int
    let endMs: Int

    var durationMs: Int { max(0, endMs - startMs) }
}

/// Pure Swift `alass`-inspired subtitle timestamp alignment solver.
///
/// Aligns an external or downloaded text subtitle track against frame-accurate reference intervals
/// (such as embedded Blu-ray PGS packet timestamps or an embedded text track) without OCR by
/// maximizing interval overlap (Dice/F1) over constant offsets (`±30s`) and standard film/PAL
/// framerate drift ratios (`23.976 ↔ 25.0 ↔ 24.0 fps`), guarded by a strict peak-sharpness gate.
enum SubtitleAutoAligner {
    struct AlignmentResult: Equatable, Sendable {
        let offsetMs: Int
        let speedFactor: Double
        let confidence: Double
        let baselineScore: Double
        let matchedCueRatio: Double

        var isConstantShiftOnly: Bool { abs(speedFactor - 1.0) < 0.0001 }
        var offsetSeconds: Double { Double(offsetMs) / 1000.0 }
    }

    static let ntscFilmFPS = 24_000.0 / 1001.0
    static let palFPS = 25.0
    static let true24FPS = 24.0

    private static let minimumSpanCount = 8
    private static let maxOffsetMs = 30_000
    private static let coarseStepMs = 200
    private static let mediumHalfWindowMs = 250
    private static let mediumStepMs = 25
    private static let fineHalfWindowMs = 35
    private static let fineStepMs = 5

    private static let minConfidenceF1 = 0.35
    private static let minMatchedCueRatio = 0.30
    private static let minF1GainOverBaseline = 0.12
    private static let minPeakSharpnessOverMedian = 0.15
    private static let minConstantShiftMs = 80
    private static let minFramerateImprovementF1 = 0.08

    private struct FlattenedSpans {
        let starts: [Int]
        let ends: [Int]
        let totalDurationMs: Int

        var count: Int { starts.count }
        var spanRangeMs: Int {
            guard let first = starts.first, let last = ends.last else { return 0 }
            return max(0, last - first)
        }
    }

    private struct CandidateSearchResult {
        let offsetMs: Int
        let speedFactor: Double
        let f1: Double
        let medianCoarseF1: Double
    }

    /// Measures unaligned interval overlap (Dice/F1 in `0...1`) between `target` cues and `reference` spans.
    /// Useful to confirm an external subtitle is already well-synced (`>= 0.40`) before pairing.
    static func baselineOverlapScore(
        reference: [SubtitleTimeSpan],
        target: [BilingualSubtitleMerger.Cue]
    ) -> Double {
        let dialogueSpans = target
            .filter { !$0.isPositionedOverlay }
            .map { SubtitleTimeSpan(startMs: $0.startMs, endMs: $0.endMs) }
        let ref = flatten(reference)
        let tgt = flatten(dialogueSpans)
        guard ref.count >= minimumSpanCount, tgt.count >= minimumSpanCount else { return 0 }
        return evaluateF1(ref: ref, tgt: tgt, offsetMs: 0)
    }

    /// Computes a high-confidence alignment from `target` cues onto `reference` intervals, or returns `nil`
    /// if the tracks are already aligned, too short, or do not share a clear synchronization peak.
    static func align(
        reference: [SubtitleTimeSpan],
        target: [BilingualSubtitleMerger.Cue]
    ) -> AlignmentResult? {
        let dialogueSpans = target
            .filter { !$0.isPositionedOverlay }
            .map { SubtitleTimeSpan(startMs: $0.startMs, endMs: $0.endMs) }
        return align(reference: reference, targetSpans: dialogueSpans)
    }

    static func align(
        reference: [SubtitleTimeSpan],
        targetSpans: [SubtitleTimeSpan]
    ) -> AlignmentResult? {
        let ref = flatten(reference)
        let tgt = flatten(targetSpans)
        guard ref.count >= minimumSpanCount, tgt.count >= minimumSpanCount,
              ref.totalDurationMs > 0, tgt.totalDurationMs > 0 else {
            return nil
        }

        let baselineF1 = evaluateF1(ref: ref, tgt: tgt, offsetMs: 0)
        var best = searchBestOffset(ref: ref, tgt: tgt, speedFactor: 1.0)

        let totalSpanMs = min(ref.spanRangeMs, tgt.spanRangeMs)
        var framerateCandidates: [(factor: Double, minDurationMs: Int)] = []
        framerateCandidates.append((palFPS / ntscFilmFPS, 300_000))      // 25fps sub on 23.976fps video
        framerateCandidates.append((ntscFilmFPS / palFPS, 300_000))      // 23.976fps sub on 25fps video
        framerateCandidates.append((true24FPS / ntscFilmFPS, 900_000))   // 24fps sub on 23.976fps video
        framerateCandidates.append((ntscFilmFPS / true24FPS, 900_000))   // 23.976fps sub on 24fps video

        let constantBestF1 = best.f1
        for (factor, minDurationMs) in framerateCandidates where totalSpanMs >= minDurationMs {
            let scaled = scale(tgt, factor: factor)
            let candidate = searchBestOffset(ref: ref, tgt: scaled, speedFactor: factor)
            if candidate.f1 >= constantBestF1 + minFramerateImprovementF1 && candidate.f1 > best.f1 {
                best = candidate
            }
        }

        let finalTgt = abs(best.speedFactor - 1.0) < 0.0001 ? tgt : scale(tgt, factor: best.speedFactor)
        let matchedRatio = evaluateMatchedRatio(ref: ref, tgt: finalTgt, offsetMs: best.offsetMs)

        let isSignificant = abs(best.offsetMs) >= minConstantShiftMs || abs(best.speedFactor - 1.0) >= 0.0005
        guard isSignificant,
              best.f1 >= minConfidenceF1,
              matchedRatio >= minMatchedCueRatio,
              (best.f1 - baselineF1) >= minF1GainOverBaseline,
              (best.f1 - best.medianCoarseF1) >= minPeakSharpnessOverMedian else {
            return nil
        }

        return AlignmentResult(
            offsetMs: best.offsetMs,
            speedFactor: best.speedFactor,
            confidence: best.f1,
            baselineScore: baselineF1,
            matchedCueRatio: matchedRatio
        )
    }

    /// Transforms cue timestamps using the solved `(speedFactor, offsetMs)` while preserving text & overlays.
    static func apply(
        _ result: AlignmentResult,
        to cues: [BilingualSubtitleMerger.Cue]
    ) -> [BilingualSubtitleMerger.Cue] {
        cues.compactMap { cue in
            let rawStart = Int((Double(cue.startMs) * result.speedFactor).rounded()) + result.offsetMs
            let rawEnd = Int((Double(cue.endMs) * result.speedFactor).rounded()) + result.offsetMs
            let start = max(0, rawStart)
            let end = max(start + 80, rawEnd)
            guard rawEnd > 0 else { return nil }
            return BilingualSubtitleMerger.Cue(
                startMs: start,
                endMs: end,
                text: cue.text,
                isPositionedOverlay: cue.isPositionedOverlay
            )
        }
    }

    /// Formats aligned cues into a clean UTF-8 SRT string so libmpv renders them with full user styling.
    static func formatSRT(cues: [BilingualSubtitleMerger.Cue]) -> String {
        var lines: [String] = []
        lines.reserveCapacity(cues.count * 4)
        var index = 1
        for cue in cues where !cue.isPositionedOverlay {
            let body = cue.text
                .replacingOccurrences(of: "\\N", with: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty, cue.endMs > cue.startMs else { continue }
            lines.append("\(index)")
            lines.append("\(formatSRTTimestamp(cue.startMs)) --> \(formatSRTTimestamp(cue.endMs))")
            lines.append(body)
            lines.append("")
            index += 1
        }
        return lines.joined(separator: "\n")
    }

    static func writeTemporaryAlignedSRT(cues: [BilingualSubtitleMerger.Cue]) throws -> URL {
        let srt = formatSRT(cues: cues)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("vesper-aligned-\(UUID().uuidString).srt")
        try Data(srt.utf8).write(to: url, options: .atomic)
        return url
    }

    // MARK: - Private Interval Sweep & Coarse-to-Fine Peak Search

    private static func flatten(_ spans: [SubtitleTimeSpan]) -> FlattenedSpans {
        var cleaned: [(Int, Int)] = []
        cleaned.reserveCapacity(spans.count)
        for span in spans {
            guard span.endMs > span.startMs, span.startMs >= 0 else { continue }
            let dur = min(max(span.endMs - span.startMs, 80), 15_000)
            cleaned.append((span.startMs, span.startMs + dur))
        }
        guard !cleaned.isEmpty else {
            return FlattenedSpans(starts: [], ends: [], totalDurationMs: 0)
        }
        cleaned.sort { lhs, rhs in
            if lhs.0 != rhs.0 { return lhs.0 < rhs.0 }
            return lhs.1 < rhs.1
        }
        var starts: [Int] = []
        var ends: [Int] = []
        starts.reserveCapacity(cleaned.count)
        ends.reserveCapacity(cleaned.count)
        var curStart = cleaned[0].0
        var curEnd = cleaned[0].1
        var total = 0
        for idx in 1..<cleaned.count {
            let (s, e) = cleaned[idx]
            if s <= curEnd {
                if e > curEnd { curEnd = e }
            } else {
                starts.append(curStart)
                ends.append(curEnd)
                total += (curEnd - curStart)
                curStart = s
                curEnd = e
            }
        }
        starts.append(curStart)
        ends.append(curEnd)
        total += (curEnd - curStart)
        return FlattenedSpans(starts: starts, ends: ends, totalDurationMs: total)
    }

    private static func scale(_ spans: FlattenedSpans, factor: Double) -> FlattenedSpans {
        var scaled: [SubtitleTimeSpan] = []
        scaled.reserveCapacity(spans.count)
        for i in 0..<spans.count {
            let s = max(0, Int((Double(spans.starts[i]) * factor).rounded()))
            let e = max(s + 80, Int((Double(spans.ends[i]) * factor).rounded()))
            scaled.append(SubtitleTimeSpan(startMs: s, endMs: e))
        }
        return flatten(scaled)
    }

    private static func searchBestOffset(
        ref: FlattenedSpans,
        tgt: FlattenedSpans,
        speedFactor: Double
    ) -> CandidateSearchResult {
        var coarseScores: [(offset: Int, f1: Double)] = []
        coarseScores.reserveCapacity((maxOffsetMs * 2 / coarseStepMs) + 1)

        var offset = -maxOffsetMs
        while offset <= maxOffsetMs {
            let f1 = evaluateF1(ref: ref, tgt: tgt, offsetMs: offset)
            coarseScores.append((offset, f1))
            offset += coarseStepMs
        }

        let sortedValues = coarseScores.map(\.f1).sorted()
        let medianF1 = sortedValues.isEmpty ? 0 : sortedValues[sortedValues.count / 2]

        // Pick top 4 well-separated coarse peaks to avoid getting trapped in a local harmonic.
        let ranked = coarseScores.sorted { $0.f1 > $1.f1 }
        var peaks: [Int] = []
        for entry in ranked {
            if peaks.allSatisfy({ abs($0 - entry.offset) >= 600 }) {
                peaks.append(entry.offset)
                if peaks.count >= 4 { break }
            }
        }
        if peaks.isEmpty { peaks = [0] }

        var bestOffset = 0
        var bestF1 = -1.0

        for peak in peaks {
            var medBestOffset = peak
            var medBestF1 = -1.0
            let medStart = max(-maxOffsetMs, peak - mediumHalfWindowMs)
            let medEnd = min(maxOffsetMs, peak + mediumHalfWindowMs)
            var cur = medStart
            while cur <= medEnd {
                let f1 = evaluateF1(ref: ref, tgt: tgt, offsetMs: cur)
                if f1 > medBestF1 {
                    medBestF1 = f1
                    medBestOffset = cur
                }
                cur += mediumStepMs
            }

            let fineStart = max(-maxOffsetMs, medBestOffset - fineHalfWindowMs)
            let fineEnd = min(maxOffsetMs, medBestOffset + fineHalfWindowMs)
            cur = fineStart
            while cur <= fineEnd {
                let f1 = evaluateF1(ref: ref, tgt: tgt, offsetMs: cur)
                if f1 > bestF1 {
                    bestF1 = f1
                    bestOffset = cur
                }
                cur += fineStepMs
            }
        }

        return CandidateSearchResult(
            offsetMs: bestOffset,
            speedFactor: speedFactor,
            f1: max(bestF1, 0),
            medianCoarseF1: medianF1
        )
    }

    private static func evaluateF1(ref: FlattenedSpans, tgt: FlattenedSpans, offsetMs: Int) -> Double {
        let denom = ref.totalDurationMs + tgt.totalDurationMs
        guard denom > 0 else { return 0 }
        let rStarts = ref.starts
        let rEnds = ref.ends
        let tStarts = tgt.starts
        let tEnds = tgt.ends
        let rCount = rStarts.count
        let tCount = tStarts.count

        var i = 0
        var j = 0
        var overlap = 0
        while i < rCount && j < tCount {
            let rs = rStarts[i]
            let re = rEnds[i]
            let ts = tStarts[j] + offsetMs
            let te = tEnds[j] + offsetMs
            let lo = rs > ts ? rs : ts
            let hi = re < te ? re : te
            if hi > lo {
                overlap += (hi - lo)
            }
            if re < te {
                i += 1
            } else {
                j += 1
            }
        }
        return (2.0 * Double(overlap)) / Double(denom)
    }

    private static func evaluateMatchedRatio(ref: FlattenedSpans, tgt: FlattenedSpans, offsetMs: Int) -> Double {
        guard tgt.count > 0 else { return 0 }
        let rStarts = ref.starts
        let rEnds = ref.ends
        let tStarts = tgt.starts
        let tEnds = tgt.ends
        let rCount = rStarts.count
        let tCount = tStarts.count

        var rIdx = 0
        var matched = 0
        for j in 0..<tCount {
            let ts = tStarts[j] + offsetMs
            let te = tEnds[j] + offsetMs
            while rIdx < rCount && rEnds[rIdx] <= ts {
                rIdx += 1
            }
            var overlap = 0
            var k = rIdx
            while k < rCount && rStarts[k] < te {
                let lo = rStarts[k] > ts ? rStarts[k] : ts
                let hi = rEnds[k] < te ? rEnds[k] : te
                if hi > lo { overlap += (hi - lo) }
                k += 1
            }
            let minNeeded = min(200, max(50, (te - ts) / 3))
            if overlap >= minNeeded {
                matched += 1
            }
        }
        return Double(matched) / Double(tCount)
    }

    private static func formatSRTTimestamp(_ ms: Int) -> String {
        let safe = max(ms, 0)
        let millis = safe % 1000
        let totalSeconds = safe / 1000
        let seconds = totalSeconds % 60
        let minutes = (totalSeconds / 60) % 60
        let hours = totalSeconds / 3600
        return String(format: "%02d:%02d:%02d,%03d", hours, minutes, seconds, millis)
    }
}

import Foundation

#if canImport(Libavformat) && canImport(Libavcodec) && canImport(Libavutil)
import Libavcodec
import Libavformat
import Libavutil
#endif

/// Extracts embedded text subtitle cues from a local media container (e.g. MKV / MP4) in a single
/// demux pass with video/audio packets discarded, enabling zero-overlap bottom-stacked bilingual ASS
/// for local files without external binaries.
enum EmbeddedSubtitleExtractor {
    /// Extracts text subtitle cues for the given 1-based container subtitle ordinals (matching mpv's
    /// embedded `sid` numbering). Returns an empty dictionary for non-file URLs or unsupported streams.
    static func extractTextSubtitles(
        from fileURL: URL,
        subtitleOrdinals: Set<Int>
    ) -> [Int: [BilingualSubtitleMerger.Cue]] {
        guard fileURL.isFileURL, !subtitleOrdinals.isEmpty else { return [:] }
        #if canImport(Libavformat) && canImport(Libavcodec) && canImport(Libavutil)
        var fmtCtx: UnsafeMutablePointer<AVFormatContext>?
        guard avformat_open_input(&fmtCtx, fileURL.path, nil, nil) == 0, let fmtCtx else {
            return [:]
        }
        defer {
            var mutable: UnsafeMutablePointer<AVFormatContext>? = fmtCtx
            avformat_close_input(&mutable)
        }
        guard avformat_find_stream_info(fmtCtx, nil) >= 0 else { return [:] }

        struct TargetStream {
            let ordinal: Int
            let streamIndex: Int32
            let timeBase: AVRational
            var codecCtx: UnsafeMutablePointer<AVCodecContext>
        }

        let streamCount = Int(fmtCtx.pointee.nb_streams)
        var targetsByStreamIndex: [Int32: TargetStream] = [:]
        var subtitleOrdinal = 0

        for idx in 0..<streamCount {
            guard let stream = fmtCtx.pointee.streams[idx],
                  let codecpar = stream.pointee.codecpar else { continue }
            if codecpar.pointee.codec_type == AVMEDIA_TYPE_SUBTITLE {
                subtitleOrdinal += 1
                if subtitleOrdinals.contains(subtitleOrdinal),
                   isTextCodecID(codecpar.pointee.codec_id),
                   let decoder = avcodec_find_decoder(codecpar.pointee.codec_id),
                   let ctx = avcodec_alloc_context3(decoder) {
                    if avcodec_parameters_to_context(ctx, codecpar) >= 0,
                       avcodec_open2(ctx, decoder, nil) >= 0 {
                        targetsByStreamIndex[Int32(idx)] = TargetStream(
                            ordinal: subtitleOrdinal,
                            streamIndex: Int32(idx),
                            timeBase: stream.pointee.time_base,
                            codecCtx: ctx
                        )
                        continue
                    } else {
                        var mutableCtx: UnsafeMutablePointer<AVCodecContext>? = ctx
                        avcodec_free_context(&mutableCtx)
                    }
                }
            }
            stream.pointee.discard = AVDISCARD_ALL
        }

        defer {
            for target in targetsByStreamIndex.values {
                var mutableCtx: UnsafeMutablePointer<AVCodecContext>? = target.codecCtx
                avcodec_free_context(&mutableCtx)
            }
        }
        guard !targetsByStreamIndex.isEmpty else { return [:] }

        var results: [Int: [BilingualSubtitleMerger.Cue]] = [:]
        for target in targetsByStreamIndex.values {
            results[target.ordinal] = []
        }

        guard let packet = av_packet_alloc() else { return [:] }
        defer {
            var mutablePacket: UnsafeMutablePointer<AVPacket>? = packet
            av_packet_free(&mutablePacket)
        }

        while av_read_frame(fmtCtx, packet) >= 0 {
            defer { av_packet_unref(packet) }
            guard !Task.isCancelled else { return [:] }
            guard let target = targetsByStreamIndex[packet.pointee.stream_index] else { continue }

            var sub = AVSubtitle()
            var gotSub: Int32 = 0
            let decoded = avcodec_decode_subtitle2(target.codecCtx, &sub, &gotSub, packet)
            guard decoded >= 0, gotSub != 0 else { continue }
            defer { avsubtitle_free(&sub) }

            let baseMs = timestampToMs(packet.pointee.pts, timeBase: target.timeBase)
                ?? timestampToMs(packet.pointee.dts, timeBase: target.timeBase)
                ?? 0
            let startMs = max(0, baseMs + Int(sub.start_display_time))
            let durationMs: Int
            if sub.end_display_time > sub.start_display_time {
                durationMs = Int(sub.end_display_time - sub.start_display_time)
            } else if packet.pointee.duration > 0,
                      let packetDur = durationToMs(packet.pointee.duration, timeBase: target.timeBase),
                      packetDur > 0 {
                durationMs = packetDur
            } else {
                durationMs = 3_000
            }
            let endMs = startMs + max(durationMs, 100)

            var lines: [String] = []
            let rectCount = Int(sub.num_rects)
            if rectCount > 0, let rects = sub.rects {
                for rIdx in 0..<rectCount {
                    guard let rect = rects[rIdx] else { continue }
                    if rect.pointee.type == SUBTITLE_ASS, let rawASS = rect.pointee.ass {
                        let assLine = String(cString: rawASS)
                        let body = extractASSPayloadText(assLine)
                        if !body.isEmpty { lines.append(body) }
                    } else if rect.pointee.type == SUBTITLE_TEXT, let rawText = rect.pointee.text {
                        let plain = String(cString: rawText)
                        let body = sanitizeExtractedText(plain)
                        if !body.isEmpty { lines.append(body) }
                    }
                }
            }

            let joined = lines.joined(separator: "\\N")
            if !joined.isEmpty {
                results[target.ordinal, default: []].append(
                    BilingualSubtitleMerger.Cue(startMs: startMs, endMs: endMs, text: joined)
                )
            }
        }
        return results
        #else
        return [:]
        #endif
    }

    /// Extracts frame-accurate cue display intervals (`[SubtitleTimeSpan]`) for any embedded subtitle
    /// stream — including Blu-ray PGS (`AV_CODEC_ID_HDMV_PGS_SUBTITLE`), VobSub, and text tracks —
    /// directly from container packet timestamps without image decoding or OCR.
    static func extractSubtitleTimestamps(
        from fileURL: URL,
        subtitleOrdinal: Int
    ) -> [SubtitleTimeSpan] {
        guard fileURL.isFileURL, subtitleOrdinal > 0 else { return [] }
        #if canImport(Libavformat) && canImport(Libavcodec) && canImport(Libavutil)
        var fmtCtx: UnsafeMutablePointer<AVFormatContext>?
        guard avformat_open_input(&fmtCtx, fileURL.path, nil, nil) == 0, let fmtCtx else {
            return []
        }
        defer {
            var mutable: UnsafeMutablePointer<AVFormatContext>? = fmtCtx
            avformat_close_input(&mutable)
        }
        guard avformat_find_stream_info(fmtCtx, nil) >= 0 else { return [] }

        let streamCount = Int(fmtCtx.pointee.nb_streams)
        var targetStreamIndex: Int32 = -1
        var targetTimeBase = AVRational(num: 1, den: 1000)
        var targetCodecID = AV_CODEC_ID_NONE
        var currentOrdinal = 0

        for idx in 0..<streamCount {
            guard let stream = fmtCtx.pointee.streams[idx],
                  let codecpar = stream.pointee.codecpar else { continue }
            if codecpar.pointee.codec_type == AVMEDIA_TYPE_SUBTITLE {
                currentOrdinal += 1
                if currentOrdinal == subtitleOrdinal {
                    targetStreamIndex = Int32(idx)
                    targetTimeBase = stream.pointee.time_base
                    targetCodecID = codecpar.pointee.codec_id
                    continue
                }
            }
            stream.pointee.discard = AVDISCARD_ALL
        }
        guard targetStreamIndex >= 0 else { return [] }

        guard let packet = av_packet_alloc() else { return [] }
        defer {
            var mutablePacket: UnsafeMutablePointer<AVPacket>? = packet
            av_packet_free(&mutablePacket)
        }

        let isPGS = targetCodecID == AV_CODEC_ID_HDMV_PGS_SUBTITLE
        var spans: [SubtitleTimeSpan] = []
        var openPGSStartMs: Int?
        var pendingFallbackStartMs: Int?

        while av_read_frame(fmtCtx, packet) >= 0 {
            defer { av_packet_unref(packet) }
            guard !Task.isCancelled else { return [] }
            guard packet.pointee.stream_index == targetStreamIndex else { continue }
            guard let ptsMs = timestampToMs(packet.pointee.pts, timeBase: targetTimeBase)
                ?? timestampToMs(packet.pointee.dts, timeBase: targetTimeBase) else {
                continue
            }

            if isPGS {
                let objectCount: Int?
                if let data = packet.pointee.data, packet.pointee.size > 0 {
                    let buffer = UnsafeBufferPointer(start: data, count: Int(packet.pointee.size))
                    objectCount = parsePGSPCSObjectCount(from: buffer)
                } else {
                    objectCount = nil
                }
                guard let objectCount else { continue }
                if objectCount > 0 {
                    if let prev = openPGSStartMs, ptsMs > prev {
                        spans.append(SubtitleTimeSpan(startMs: prev, endMs: min(ptsMs, prev + 6_000)))
                    }
                    openPGSStartMs = ptsMs
                } else if let prev = openPGSStartMs {
                    if ptsMs > prev {
                        spans.append(SubtitleTimeSpan(startMs: prev, endMs: min(ptsMs, prev + 12_000)))
                    }
                    openPGSStartMs = nil
                }
                continue
            }

            if let durationMs = durationToMs(packet.pointee.duration, timeBase: targetTimeBase), durationMs > 0 {
                if let prev = pendingFallbackStartMs, ptsMs > prev {
                    spans.append(SubtitleTimeSpan(startMs: prev, endMs: min(ptsMs, prev + 3_000)))
                    pendingFallbackStartMs = nil
                }
                spans.append(SubtitleTimeSpan(startMs: ptsMs, endMs: ptsMs + min(durationMs, 15_000)))
            } else {
                if let prev = pendingFallbackStartMs, ptsMs > prev {
                    spans.append(SubtitleTimeSpan(startMs: prev, endMs: min(ptsMs, prev + 3_000)))
                }
                pendingFallbackStartMs = ptsMs
            }
        }

        if let open = openPGSStartMs {
            spans.append(SubtitleTimeSpan(startMs: open, endMs: open + 3_000))
        }
        if let pending = pendingFallbackStartMs {
            spans.append(SubtitleTimeSpan(startMs: pending, endMs: pending + 3_000))
        }
        return spans
        #else
        return []
        #endif
    }

    /// Parses Blu-ray PGS Presentation Composition Segment (`0x16`) headers directly from raw packet bytes
    /// (supporting both Matroska segment payloads and `.sup` `PG`-prefixed packets) to determine whether
    /// the display set shows objects (`> 0`) or clears the screen (`0`), without bitmap decoding or OCR.
    static func parsePGSPCSObjectCount(from bytes: UnsafeBufferPointer<UInt8>) -> Int? {
        let count = bytes.count
        guard count >= 3 else { return nil }
        var offset = 0
        while offset + 3 <= count {
            // Skip `.sup` 10-byte framing header (`'P' 'G' + 4B pts + 4B dts`) when present.
            if offset + 13 <= count, bytes[offset] == 0x50, bytes[offset + 1] == 0x47 {
                offset += 10
            }
            guard offset + 3 <= count else { break }
            let segType = bytes[offset]
            let segLen = (Int(bytes[offset + 1]) << 8) | Int(bytes[offset + 2])
            let payloadStart = offset + 3
            let payloadEnd = payloadStart + segLen
            guard payloadEnd <= count else { break }
            // Presentation Composition Segment (`0x16`): byte 10 of payload is `num_composition_objects`.
            if segType == 0x16, segLen >= 11 {
                return Int(bytes[payloadStart + 10])
            }
            offset = payloadEnd
        }
        return nil
    }

    #if canImport(Libavformat) && canImport(Libavcodec) && canImport(Libavutil)
    private static func isTextCodecID(_ codecID: AVCodecID) -> Bool {
        switch codecID {
        case AV_CODEC_ID_SUBRIP, AV_CODEC_ID_SRT, AV_CODEC_ID_ASS, AV_CODEC_ID_SSA,
             AV_CODEC_ID_WEBVTT, AV_CODEC_ID_MOV_TEXT, AV_CODEC_ID_TEXT,
             AV_CODEC_ID_SAMI, AV_CODEC_ID_MICRODVD, AV_CODEC_ID_TTML:
            return true
        default:
            return false
        }
    }

    private static func timestampToMs(_ pts: Int64, timeBase: AVRational) -> Int? {
        guard pts != Int64.min, timeBase.den > 0 else { return nil }
        let seconds = Double(pts) * Double(timeBase.num) / Double(timeBase.den)
        guard seconds.isFinite, seconds >= 0 else { return nil }
        return Int((seconds * 1000.0).rounded())
    }

    private static func durationToMs(_ duration: Int64, timeBase: AVRational) -> Int? {
        guard duration > 0, timeBase.den > 0 else { return nil }
        let seconds = Double(duration) * Double(timeBase.num) / Double(timeBase.den)
        guard seconds.isFinite, seconds > 0 else { return nil }
        return Int((seconds * 1000.0).rounded())
    }
    #endif

    /// FFmpeg `SUBTITLE_ASS` emits `ReadOrder,Layer,Style,Name,MarginL,MarginR,MarginV,Effect,Text`.
    private static func extractASSPayloadText(_ raw: String) -> String {
        var cursor = raw.startIndex
        var commas = 0
        while commas < 8, let next = raw[cursor...].firstIndex(of: ",") {
            commas += 1
            cursor = raw.index(after: next)
        }
        let body = commas == 8 ? String(raw[cursor...]) : raw
        if body.range(of: #"\\p[1-9]"#, options: .regularExpression) != nil { return "" }
        return sanitizeExtractedText(body)
    }

    private static func sanitizeExtractedText(_ raw: String) -> String {
        let stripped = raw
            .replacingOccurrences(of: #"\{[^}]*\}"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\\N", with: "\n")
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\h", with: " ")
        let lines = stripped
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return lines.joined(separator: "\\N")
            .replacingOccurrences(of: "{", with: "(")
            .replacingOccurrences(of: "}", with: ")")
    }
}

import Foundation

#if os(macOS)
import CoreAudio
#elseif os(iOS)
import AVFoundation
#endif

enum TrackSelector {
    struct AudioCandidate: Equatable {
        let id: String
        let title: String?
        let language: String?
        let codec: String?
        let channels: Int?
        let isDefault: Bool
    }

    struct SubtitleCandidate: Equatable {
        let id: String
        let title: String?
        let language: String?
        let codec: String?
        let isDefault: Bool
        let isForced: Bool
        let isSDH: Bool
        let isExternal: Bool
    }

    /// Semantic track preference remembered per TV series (never stores raw episode track IDs).
    struct SeriesTrackPreference: Codable, Equatable, Sendable {
        var audioLanguage: String?
        var audioTitle: String?
        var subtitleLanguage: String?
        var subtitleTitle: String?
        var subtitleDisabled: Bool
        var updatedAt: Date

        init(
            audioLanguage: String? = nil,
            audioTitle: String? = nil,
            subtitleLanguage: String? = nil,
            subtitleTitle: String? = nil,
            subtitleDisabled: Bool = false,
            updatedAt: Date = Date()
        ) {
            self.audioLanguage = audioLanguage
            self.audioTitle = audioTitle
            self.subtitleLanguage = subtitleLanguage
            self.subtitleTitle = subtitleTitle
            self.subtitleDisabled = subtitleDisabled
            self.updatedAt = updatedAt
        }
    }

    enum SubtitleSelectionResult: Equatable {
        case disable
        case track(SubtitleCandidate)
        case keepCurrent
    }

    /// Matches a remembered per-series audio preference semantically before falling back to smart default.
    static func selectPreferredAudio(
        from tracks: [AudioCandidate],
        preference: SeriesTrackPreference?
    ) -> AudioCandidate? {
        guard !tracks.isEmpty else { return nil }
        if let pref = preference, (pref.audioLanguage != nil || pref.audioTitle != nil) {
            let prefLang = normalizeLanguage(pref.audioLanguage)
            let prefTitle = normalizedHint(pref.audioTitle)
            if let exact = tracks.enumerated().max(by: { lhs, rhs in
                let ls = rememberedAudioScore(lhs.element, prefLang: prefLang, prefTitle: prefTitle)
                let rs = rememberedAudioScore(rhs.element, prefLang: prefLang, prefTitle: prefTitle)
                if ls != rs { return ls < rs }
                return lhs.offset > rhs.offset
            }), rememberedAudioScore(exact.element, prefLang: prefLang, prefTitle: prefTitle) >= 1000 {
                return exact.element
            }
        }
        return selectDefaultAudio(from: tracks)
    }

    /// Matches a remembered per-series subtitle preference semantically before falling back to smart default.
    static func selectPreferredSubtitle(
        from tracks: [SubtitleCandidate],
        preference: SeriesTrackPreference?
    ) -> SubtitleSelectionResult {
        if let pref = preference {
            if pref.subtitleDisabled {
                return .disable
            }
            if pref.subtitleLanguage != nil || pref.subtitleTitle != nil {
                let prefLang = normalizeLanguage(pref.subtitleLanguage)
                let prefTitle = normalizedHint(pref.subtitleTitle)
                let prefTier = subtitlePreferenceTier(title: prefTitle ?? "", lang: prefLang ?? "")
                if let matched = tracks.enumerated().max(by: { lhs, rhs in
                    let ls = rememberedSubtitleScore(lhs.element, prefLang: prefLang, prefTitle: prefTitle, prefTier: prefTier)
                    let rs = rememberedSubtitleScore(rhs.element, prefLang: prefLang, prefTitle: prefTitle, prefTier: prefTier)
                    if ls != rs { return ls < rs }
                    return lhs.offset > rhs.offset
                }), rememberedSubtitleScore(matched.element, prefLang: prefLang, prefTitle: prefTitle, prefTier: prefTier) >= 1000 {
                    return .track(matched.element)
                }
            }
        }
        if let fallback = selectDefaultSubtitle(from: tracks) {
            return .track(fallback)
        }
        return .keepCurrent
    }

    /// Selects the preferred audio track following PRD FR-07.02:
    /// original language first, higher quality main track within the same language,
    /// avoiding commentary / audio-description tracks unless no main track exists.
    static func selectDefaultAudio(
        from tracks: [AudioCandidate],
        preferredLanguage: String? = nil
    ) -> AudioCandidate? {
        guard !tracks.isEmpty else { return nil }
        let nonCommentary = tracks.filter { !isCommentaryOrAD($0.title) }
        let pool = nonCommentary.isEmpty ? tracks : nonCommentary

        let targetLang: String?
        if let preferred = normalizeLanguage(preferredLanguage) {
            targetLang = preferred
        } else if let explicitOriginal = pool.first(where: { isExplicitOriginal($0.title) }),
                  let lang = normalizeLanguage(explicitOriginal.language) {
            targetLang = lang
        } else if let defaultMain = pool.first(where: { $0.isDefault }),
                  let lang = normalizeLanguage(defaultMain.language) {
            targetLang = lang
        } else {
            targetLang = pool.compactMap { normalizeLanguage($0.language) }.first
        }

        return pool.enumerated().max { lhs, rhs in
            let leftScore = audioScore(lhs.element, targetLanguage: targetLang)
            let rightScore = audioScore(rhs.element, targetLanguage: targetLang)
            if leftScore != rightScore { return leftScore < rightScore }
            return lhs.offset > rhs.offset
        }?.element
    }

    /// Selects the preferred subtitle track following PRD FR-06.02:
    /// single-track Chinese+English bilingual first -> Simplified Chinese -> Traditional Chinese -> English.
    /// Avoids forced-only and SDH tracks when clean full tracks exist in the same tier.
    static func selectDefaultSubtitle(from tracks: [SubtitleCandidate]) -> SubtitleCandidate? {
        guard !tracks.isEmpty else { return nil }
        let scored = tracks.enumerated().compactMap { offset, track -> (Int, Int, SubtitleCandidate)? in
            guard let score = subtitleScore(track) else { return nil }
            return (score, offset, track)
        }
        let preferred = scored.max { lhs, rhs in
            if lhs.0 != rhs.0 { return lhs.0 < rhs.0 }
            return lhs.1 > rhs.1
        }?.2
        return preferred ?? tracks.first { $0.isDefault && !$0.isForced }
            ?? tracks.first { !$0.isForced } ?? tracks.first
    }

    // MARK: - Audio Scoring

    private static func audioScore(_ track: AudioCandidate, targetLanguage: String?) -> Int {
        var score = 0
        if let targetLanguage, normalizeLanguage(track.language) == targetLanguage {
            score += 10_000
        }
        if isExplicitOriginal(track.title) {
            score += 2_000
        }
        score += audioCodecTier(track.codec, title: track.title) * 100
        score += min(track.channels ?? 0, 16) * 10
        if track.isDefault {
            score += 5
        }
        return score
    }

    private static func audioCodecTier(_ codec: String?, title: String?) -> Int {
        let combined = "\(codec ?? "") \(title ?? "")".lowercased()
        if combined.contains("truehd") || combined.contains("mlp") || combined.contains("dts-hd ma")
            || combined.contains("dts_hd_ma") || combined.contains("dts-hd.ma") || combined.contains("dtshd_ma")
            || combined.contains("flac") || combined.contains("pcm") || combined.contains("alac") {
            return 4
        }
        if combined.contains("dts-hd") || combined.contains("dts") || combined.contains("eac3")
            || combined.contains("ec-3") || combined.contains("e-ac-3") {
            return 3
        }
        if combined.contains("ac3") || combined.contains("ac-3") || combined.contains("opus") {
            return 2
        }
        if combined.contains("aac") || combined.contains("mp3") || combined.contains("vorbis") {
            return 1
        }
        return 0
    }

    static func isCommentaryOrAD(_ title: String?) -> Bool {
        guard let lower = title?.lowercased(), !lower.isEmpty else { return false }
        let keywords = [
            "commentary", "director", "cast", "audio description", "visually impaired",
            "descriptive", "narration", "评论", "解说", "导演", "幕后", "旁白", "口述影像"
        ]
        if keywords.contains(where: { lower.contains($0) }) { return true }
        return lower == "ad" || lower.contains(" (ad)") || lower.contains("[ad]")
    }

    private static func isExplicitOriginal(_ title: String?) -> Bool {
        guard let lower = title?.lowercased(), !lower.isEmpty else { return false }
        return lower.contains("original") || lower.contains("原声") || lower.contains("原音")
    }

    // MARK: - Subtitle Scoring

    private static func subtitleScore(_ track: SubtitleCandidate) -> Int? {
        let title = (track.title ?? "").lowercased()
        let lang = (track.language ?? "").lowercased()
        let isSDH = track.isSDH || title.contains("sdh") || title.contains("cc") || title.contains("hearing impaired")
            || title.contains("听障")
        let isForced = track.isForced || title.contains("forced") || title.contains("强制") || title.contains("特效字幕仅")
        let isSignsOnly = title.contains("signs") || title.contains("songs") || title.contains("屏幕字")

        let tier: Int
        if isBilingualZhEn(title: title, lang: lang) {
            tier = 40_000 + (isTraditional(title: title, lang: lang) ? 0 : 1_000)
        } else if isSimplifiedChinese(title: title, lang: lang) {
            tier = 30_000
        } else if isTraditionalChinese(title: title, lang: lang) {
            tier = 20_000
        } else if isGenericChinese(title: title, lang: lang) {
            tier = 28_000
        } else if isEnglish(title: title, lang: lang) {
            tier = 10_000
        } else {
            return nil
        }

        var score = tier
        if isForced || isSignsOnly { score -= 5_000 }
        if isSDH { score -= 1_500 }
        let codec = (track.codec ?? "").lowercased()
        if codec == "ass" || codec == "ssa" { score += 300 }
        else if codec == "subrip" || codec == "srt" || codec == "webvtt" || codec == "vtt" { score += 200 }
        else if codec.contains("pgs") || codec.contains("vobsub") || codec.contains("dvd") { score += 50 }
        if track.isDefault { score += 100 }
        return score
    }

    private static func isBilingualZhEn(title: String, lang: String) -> Bool {
        let bilingualKeywords = [
            "双语", "雙語", "中英", "简英", "簡英", "繁英", "英中", "bilingual",
            "chs&eng", "cht&eng", "chs+eng", "cht+eng", "sc&en", "tc&en",
            "zh&en", "zh+en", "chi+eng", "chi&eng", "简体&英文", "繁体&英文", "中/英"
        ]
        if bilingualKeywords.contains(where: { title.contains($0) }) { return true }
        let hasChinese = title.contains("简") || title.contains("繁") || title.contains("中")
            || title.contains("chs") || title.contains("cht") || isGenericChinese(title: title, lang: lang)
        let hasEnglish = title.contains("eng") || title.contains("英文") || title.contains("英语") || title.contains("english")
        return hasChinese && hasEnglish
    }

    private static func isSimplifiedChinese(title: String, lang: String) -> Bool {
        let markers = ["简体", "简中", "chs", "zh-cn", "zh-hans", "zh_cn", "zh_hans", "simplified"]
        if markers.contains(where: { title.contains($0) || lang.contains($0) }) { return true }
        return title.contains(" sc") || title.hasPrefix("sc ") || title == "sc" || title.contains("[sc]") || title.contains("(sc)")
    }

    private static func isTraditionalChinese(title: String, lang: String) -> Bool {
        let markers = ["繁体", "繁體", "繁中", "cht", "zh-tw", "zh-hk", "zh-hant", "zh_tw", "zh_hk", "zh_hant", "traditional"]
        if markers.contains(where: { title.contains($0) || lang.contains($0) }) { return true }
        return title.contains(" tc") || title.hasPrefix("tc ") || title == "tc" || title.contains("[tc]") || title.contains("(tc)")
    }

    private static func isTraditional(title: String, lang: String) -> Bool {
        isTraditionalChinese(title: title, lang: lang) || title.contains("繁")
    }

    private static func isGenericChinese(title: String, lang: String) -> Bool {
        let langs: Set<String> = ["chi", "zho", "zh", "cmn", "chinese"]
        return langs.contains(lang) || title.contains("中文") || title.contains("chinese")
    }

    private static func isEnglish(title: String, lang: String) -> Bool {
        let langs: Set<String> = ["eng", "en", "english"]
        return langs.contains(lang) || title.contains("english") || title.contains("英文") || title.contains("英语")
    }

    static func normalizeLanguage(_ raw: String?) -> String? {
        guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !value.isEmpty, value != "und", value != "unknown" else { return nil }
        switch value {
        case "en", "eng", "english": return "eng"
        case "zh", "chi", "zho", "cmn", "zh-cn", "zh-tw", "zh-hk", "zh-hans", "zh-hant", "chinese": return "zho"
        case "ja", "jpn", "japanese": return "jpn"
        case "ko", "kor", "korean": return "kor"
        case "fr", "fra", "fre", "french": return "fra"
        case "de", "deu", "ger", "german": return "deu"
        case "es", "spa", "spanish": return "spa"
        case "it", "ita", "italian": return "ita"
        case "ru", "rus", "russian": return "rus"
        default: return value
        }
    }

    private static func normalizedHint(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private static func rememberedAudioScore(
        _ track: AudioCandidate,
        prefLang: String?,
        prefTitle: String?
    ) -> Int {
        var score = 0
        let trackLang = normalizeLanguage(track.language)
        let trackTitle = normalizedHint(track.title)
        if let prefLang, trackLang == prefLang {
            score += 2_000
        }
        if let prefTitle, let trackTitle {
            if trackTitle == prefTitle {
                score += 1_500
            } else if trackTitle.contains(prefTitle) || prefTitle.contains(trackTitle) {
                score += 800
            }
        }
        if score > 0 {
            if !isCommentaryOrAD(track.title) { score += 200 }
            score += audioCodecTier(track.codec, title: track.title) * 20
            score += min(track.channels ?? 0, 16) * 2
        }
        return score
    }

    private static func subtitlePreferenceTier(title: String, lang: String) -> String? {
        if isBilingualZhEn(title: title, lang: lang) { return "bilingual" }
        if isSimplifiedChinese(title: title, lang: lang) { return "chs" }
        if isTraditionalChinese(title: title, lang: lang) { return "cht" }
        if isGenericChinese(title: title, lang: lang) { return "zho" }
        if isEnglish(title: title, lang: lang) { return "eng" }
        return nil
    }

    private static func rememberedSubtitleScore(
        _ track: SubtitleCandidate,
        prefLang: String?,
        prefTitle: String?,
        prefTier: String?
    ) -> Int {
        var score = 0
        let trackLang = normalizeLanguage(track.language)
        let trackTitle = normalizedHint(track.title) ?? ""
        let trackTier = subtitlePreferenceTier(title: trackTitle, lang: track.language?.lowercased() ?? "")
        if let prefTitle, !trackTitle.isEmpty {
            if trackTitle == prefTitle {
                score += 2_500
            } else if trackTitle.contains(prefTitle) || prefTitle.contains(trackTitle) {
                score += 1_400
            }
        }
        if let prefTier, trackTier == prefTier {
            score += 1_800
        }
        if let prefLang, trackLang == prefLang {
            score += 1_200
        }
        if score > 0 {
            if track.isForced { score -= 500 }
            if track.isSDH { score -= 200 }
            if track.isDefault { score += 40 }
        }
        return score
    }
}

#if os(macOS)
final class AudioOutputMonitor: @unchecked Sendable {
    private static let queueKey = DispatchSpecificKey<UUID>()
    private let queueID = UUID()
    private let queue = DispatchQueue(label: "vesper.audio-output-monitor")
    private var listenerBlock: AudioObjectPropertyListenerBlock?
    private var lastDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var started = false

    init() {
        queue.setSpecific(key: Self.queueKey, value: queueID)
    }

    func start(onDeviceChanged: @escaping @Sendable () -> Void) {
        queue.async { [weak self] in
            guard let self, !self.started else { return }
            self.lastDeviceID = Self.currentDefaultOutputDevice()
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                guard let self else { return }
                let next = Self.currentDefaultOutputDevice()
                guard next != kAudioObjectUnknown, next != self.lastDeviceID else { return }
                self.lastDeviceID = next
                onDeviceChanged()
            }
            let status = AudioObjectAddPropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                self.queue,
                block
            )
            if status == noErr {
                self.listenerBlock = block
                self.started = true
            }
        }
    }

    func stop() {
        let teardown = {
            guard self.started, let block = self.listenerBlock else { return }
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                self.queue,
                block
            )
            self.listenerBlock = nil
            self.started = false
        }
        if DispatchQueue.getSpecific(key: Self.queueKey) == queueID {
            teardown()
        } else {
            queue.sync(execute: teardown)
        }
    }

    deinit {
        stop()
    }

    static func currentOutputName() -> String {
        let device = currentDefaultOutputDevice()
        guard device != kAudioObjectUnknown else { return "系统默认输出" }
        var address = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                                mScope: kAudioObjectPropertyScopeGlobal,
                                                mElement: kAudioObjectPropertyElementMain)
        var name: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name)
        return status == noErr ? name as String : "系统默认输出"
    }

    private static func currentDefaultOutputDevice() -> AudioDeviceID {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        return status == noErr ? deviceID : kAudioObjectUnknown
    }
}
#elseif os(iOS)
final class AudioOutputMonitor: @unchecked Sendable {
    func start(onDeviceChanged: @escaping @Sendable () -> Void) {}
    func stop() {}

    static func currentOutputName() -> String {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        if let name = outputs.first?.portName, !name.isEmpty {
            return name
        }
        return "系统默认输出"
    }
}
#endif

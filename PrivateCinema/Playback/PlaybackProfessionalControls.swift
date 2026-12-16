import AppKit
import Foundation

extension PlaybackSession {
    func showControlNotice(_ text: String) {
        controlNotice = PlaybackControls.Notice(text: text)
    }

    func setSubtitleDelay(_ value: Double) {
        guard value.isFinite else { return }
        let rounded = min(max((value * 10).rounded() / 10, -60), 60)
        controls.subtitleDelay = rounded == 0 ? 0 : rounded
        surface.dispatchCommand(["set", "sub-delay", String(controls.subtitleDelay)])
        showControlNotice(String(format: "字幕延迟 %+.1f 秒", controls.subtitleDelay))
    }

    func setAudioDelay(_ value: Double) {
        guard value.isFinite else { return }
        let rounded = min(max((value * 20).rounded() / 20, -10), 10)
        controls.audioDelay = rounded == 0 ? 0 : rounded
        surface.dispatchCommand(["set", "audio-delay", String(controls.audioDelay)])
    }

    func applyItemControls() {
        surface.dispatchCommand(["set", "sub-delay", String(controls.subtitleDelay)])
        surface.dispatchCommand(["set", "audio-delay", String(controls.audioDelay)])
    }

    func handleSegment(_ segment: PlaybackLogic.SkipSegment, automatic: Bool) {
        let action = controls.segmentAction(
            segment,
            automatic: automatic,
            autoIntro: autoSkipIntro,
            outroNext: skipOutroToNext,
            isEpisode: item?.type == "Episode",
            hasNext: next != nil
        )
        switch action {
        case .none: return
        case .seek(let target): seek(target, intent: .precise)
        case .next:
            guard let store = activeStore, let next else { return }
            Task { await open(next, store: store, automatic: true) }
        }
        dismissedSkipSegments.insert(skipSegmentKey(segment))
        activeSkipSegment = nil
        if automatic {
            showControlNotice(segment.kind == .intro ? "已自动跳过片头" : "已跳过片尾")
        }
    }

    func takeScreenshot(directory: URL? = nil, pasteboard: NSPasteboard = .general) {
        guard videoReady, !loading, !ended, !screenshotInFlight else { return }
        do {
            let desktop = try directory ?? FileManager.default.url(for: .desktopDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let file = try ScreenshotFile.reserve(title: title ?? "Vesper", position: position, directory: desktop)
            screenshotInFlight = true
            let token = currentID
            let pasteboardName = pasteboard.name.rawValue
            surface.screenshot(to: file) { [weak self] success in
                Task { @MainActor in
                    guard let self else { return }
                    self.screenshotInFlight = false
                    guard success, let png = try? Data(contentsOf: file), !png.isEmpty else {
                        try? FileManager.default.removeItem(at: file)
                        self.showControlNotice("截图失败，请检查桌面写入权限后重试")
                        return
                    }
                    guard self.currentID == token else { return }
                    let pasteboard = NSPasteboard(name: NSPasteboard.Name(rawValue: pasteboardName))
                    pasteboard.clearContents()
                    let copied = pasteboard.setData(png, forType: .png)
                    self.showControlNotice(copied ? "已保存纯净截图到桌面并复制" : "已保存截图到桌面，但无法写入剪贴板")
                }
            }
        } catch {
            showControlNotice("无法保存截图，请检查桌面写入权限")
        }
    }
}

enum ScreenshotFile {
    static func reserve(title: String, position: Double, directory: URL) throws -> URL {
        let forbidden = CharacterSet(charactersIn: "/:\\?*\"<>|").union(.controlCharacters)
        var sanitized = title.components(separatedBy: forbidden).joined(separator: "_")
        while sanitized.contains("..") {
            sanitized = sanitized.replacingOccurrences(of: "..", with: "_")
        }
        let safe = String(sanitized.prefix(80))
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        let seconds = position.isFinite ? Int(min(max(position, 0), 999_999_999)) : 0
        let base = "\(safe.isEmpty ? "Vesper" : safe)_" + String(format: "%02d-%02d-%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
        for index in 0..<10_000 {
            let file = directory.appendingPathComponent(base + (index == 0 ? "" : "_\(index)") + ".png")
            do {
                try Data().write(to: file, options: .withoutOverwriting)
                return file
            } catch CocoaError.fileWriteFileExists { continue }
        }
        throw CocoaError(.fileWriteFileExists)
    }
}

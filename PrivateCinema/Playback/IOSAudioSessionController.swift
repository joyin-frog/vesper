#if os(iOS)
import AVFoundation
import Foundation
import UIKit

/// Manages iOS/iPadOS `AVAudioSession` playback lifecycle, audio interruptions,
/// headphone route disconnects, and screen idle-timer suppression on `@MainActor`.
@MainActor
final class IOSAudioSessionController {
    struct Handlers {
        let onInterruptionBegan: @MainActor () -> Void
        let onInterruptionEnded: @MainActor (_ shouldResume: Bool) -> Void
        let onRouteOldDeviceUnavailable: @MainActor () -> Void
    }

    private let enabled: Bool
    private var handlers: Handlers?
    nonisolated(unsafe) private var isAudioSessionActive = false
    nonisolated(unsafe) private var isIdleTimerDisabled = false
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

    init(enabled: Bool = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil) {
        self.enabled = enabled
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        if enabled {
            if isIdleTimerDisabled {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        UIApplication.shared.isIdleTimerDisabled = false
                    }
                }
            }
            if isAudioSessionActive {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
    }

    func configure(handlers: Handlers) {
        self.handlers = handlers
        guard enabled, observers.isEmpty else { return }
        let center = NotificationCenter.default

        let interruptionObserver = center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            let typeRaw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optionsRaw = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            MainActor.assumeIsolated {
                self?.handleInterruption(typeRaw: typeRaw, optionsRaw: optionsRaw)
            }
        }

        let routeObserver = center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            let reasonRaw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            MainActor.assumeIsolated {
                self?.handleRouteChange(reasonRaw: reasonRaw)
            }
        }

        observers = [interruptionObserver, routeObserver]
    }

    func activateIfNeeded() {
        guard enabled else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
            try session.setActive(true)
            isAudioSessionActive = true
        } catch {
            DiagnosticLog.log(.warning, .playback, "Failed to activate AVAudioSession: \(error.localizedDescription)")
        }
    }

    func deactivateIfNeeded() {
        setIdleTimerDisabled(false)
        guard enabled, isAudioSessionActive else { return }
        isAudioSessionActive = false
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            DiagnosticLog.log(.warning, .playback, "Failed to deactivate AVAudioSession: \(error.localizedDescription)")
        }
    }

    func setIdleTimerDisabled(_ disabled: Bool) {
        guard isIdleTimerDisabled != disabled else { return }
        isIdleTimerDisabled = disabled
        guard enabled else { return }
        UIApplication.shared.isIdleTimerDisabled = disabled
    }

    private func handleInterruption(typeRaw: UInt?, optionsRaw: UInt?) {
        guard let typeRaw, let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
        switch type {
        case .began:
            isAudioSessionActive = false
            handlers?.onInterruptionBegan()
        case .ended:
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw ?? 0)
            handlers?.onInterruptionEnded(options.contains(.shouldResume))
        @unknown default:
            break
        }
    }

    private func handleRouteChange(reasonRaw: UInt?) {
        guard let reasonRaw,
              let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw),
              reason == .oldDeviceUnavailable else { return }
        handlers?.onRouteOldDeviceUnavailable()
    }
}
#endif

import CryptoKit
import Foundation
import Security
import SwiftUI
final class WarmingPauseFlag: @unchecked Sendable {
    let lock = NSLock()
    var paused = false

    func setPaused(_ value: Bool) {
        lock.lock()
        paused = value
        lock.unlock()
    }

    var isPaused: Bool {
        lock.lock()
        defer { lock.unlock() }
        return paused
    }
}

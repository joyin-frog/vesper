import AppKit
import Foundation
import SwiftUI
extension PlaybackSession {

    func checkpoint() {
        guard let current, lastLoadedState else { return }
        lastCheckpoint = Date()
        if current.url.isFileURL {
            defaults.set(ended ? 0 : position, forKey: "local:" + current.url.standardizedFileURL.path)
        } else if let server = current.serverID, let user = current.client?.userID, let item = current.item, let source = current.source {
            let checkpoint = Checkpoint(position: ended ? 0 : position, savedAt: Date())
            defaults.set(try? JSONEncoder().encode(checkpoint), forKey: checkpointKey(server, user, item.id, source.id))
        }
    }

    func checkpointKey(_ server: String, _ user: String, _ item: String, _ source: String) -> String {
        "progress:\(server):\(user):\(item):\(source)"
    }

    func finishCurrent() {
        checkpoint()
        if reportedStart {
            sendReport(action: "/Stopped", notifyWhenDone: true)
            reportedStart = false
        }
    }

    func sendReport(action: String, notifyWhenDone: Bool = false) {
        guard let current, let client = current.client, let item = current.item, let source = current.source,
              let method = current.method, let server = current.serverID else { return }
        lastReport = Date()
        let report = PlaybackReport(itemId: item.id, mediaSourceId: source.id, playSessionId: current.session,
                                    playMethod: method, positionTicks: Int64(max(position, 0) * 10_000_000), isPaused: paused)
        let pending = Pending(account: "\(server)/\(client.userID)", savedAt: Date(), report: report)
        let key = entryKey(pending)
        if report.positionTicks > 0 {
            var outbox = pendingReports
            outbox[key] = pending
            saveReports(outbox, publish: false)
        }
        let prior = reportQueue
        reportQueue = Task {
            await prior?.value
            do {
                try await client.report(action, report)
                var outbox = pendingReports
                if outbox[key]?.savedAt ?? .distantFuture <= pending.savedAt {
                    outbox.removeValue(forKey: key)
                    saveReports(outbox)
                }
            } catch {
                var outbox = pendingReports
                if report.positionTicks > 0, outbox[key]?.savedAt ?? .distantPast <= pending.savedAt {
                    outbox[key] = pending
                    saveReports(outbox)
                }
            }
            if notifyWhenDone {
                sessionFinishedToken = UUID()
            }
        }
    }

    func retryPending(client: JellyfinClient, session: ServerSession) async {
        guard retryTask == nil else { return }
        let account = "\(session.serverID)/\(session.userID)"
        let task = Task {
            await reportQueue?.value
            for (key, pending) in pendingReports where pending.account == account {
                do {
                    let item = try await client.item(id: pending.report.itemId)
                    let remote = item.userData?.playbackPositionTicks ?? 0
                    let remoteDate = item.userData?.lastPlayedDate.flatMap(PlaybackLogic.parseJellyfinDate)
                    if PlaybackLogic.shouldApplyPendingReport(
                        remotePositionTicks: remote,
                        remotePlayed: item.userData?.played == true,
                        remoteLastPlayed: remoteDate,
                        pendingPositionTicks: pending.report.positionTicks,
                        pendingSavedAt: pending.savedAt
                    ) {
                        try await client.report("/Stopped", pending.report)
                    }
                    var updated = pendingReports
                    if updated[key]?.savedAt == pending.savedAt {
                        updated.removeValue(forKey: key)
                        saveReports(updated)
                    }
                } catch { break }
            }
        }
        retryTask = task
        await task.value
        retryTask = nil
    }

    var pendingReports: [String: Pending] {
        guard let data = defaults.data(forKey: "pendingReports") else { return [:] }
        return (try? JSONDecoder().decode([String: Pending].self, from: data)) ?? [:]
    }
    func entryKey(_ pending: Pending) -> String {
        "\(pending.account)/\(pending.report.itemId)/\(pending.report.mediaSourceId)"
    }
    func saveReports(_ outbox: [String: Pending], publish: Bool = true) {
        defaults.set(try? JSONEncoder().encode(outbox), forKey: "pendingReports")
        if publish { syncPending = !outbox.isEmpty }
    }
}

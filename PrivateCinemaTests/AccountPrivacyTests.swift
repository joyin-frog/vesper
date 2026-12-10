import Foundation
import XCTest
@testable import Vesper

@MainActor
final class AccountPrivacyTests: XCTestCase {
    private let identityPrefix = UUID().uuidString
    func testBrowsingRecordsPersistOnlyForTheSameServerAndUser() throws {
        try withDefaults { defaults in
            let alice = session(server: "server-a", user: "alice")
            let bob = session(server: "server-a", user: "bob")
            let anotherServer = session(server: "server-b", user: "alice")
            let item = JellyfinItem(id: "same-item-id", name: "Fixture")

            let first = try store(for: alice, defaults: defaults)
            first.recordSearchHistory("Alice search")
            first.hideFromContinueWatching(item)

            let second = try store(for: bob, defaults: defaults)
            XCTAssertTrue(second.searchHistory.isEmpty)
            XCTAssertTrue(second.hiddenContinueWatchingIDs.isEmpty)
            second.recordSearchHistory("Bob search")

            let other = try store(for: anotherServer, defaults: defaults)
            XCTAssertTrue(other.searchHistory.isEmpty)
            XCTAssertTrue(other.hiddenContinueWatchingIDs.isEmpty)

            let restored = try store(for: alice, defaults: defaults)
            XCTAssertEqual(restored.searchHistory, ["Alice search"])
            XCTAssertEqual(restored.hiddenContinueWatchingIDs, [item.id])
            XCTAssertEqual(try store(for: bob, defaults: defaults).searchHistory, ["Bob search"])
        }
    }

    func testSignOutClearsCurrentAccountRecordsAndPreservesOtherAccounts() throws {
        try withDefaults { defaults in
            let alice = session(server: "server", user: "alice")
            let bob = session(server: "server", user: "bob")
            let item = JellyfinItem(id: "item", name: "Fixture")
            let bobStore = try store(for: bob, defaults: defaults)
            bobStore.recordSearchHistory("Bob search")
            bobStore.hideFromContinueWatching(item)
            let aliceStore = try store(for: alice, defaults: defaults)
            aliceStore.recordSearchHistory("Alice search")
            aliceStore.hideFromContinueWatching(item)

            aliceStore.signOut()
            XCTAssertNil(aliceStore.session)
            XCTAssertTrue(aliceStore.searchHistory.isEmpty)
            XCTAssertTrue(aliceStore.hiddenContinueWatchingIDs.isEmpty)
            XCTAssertNil(defaults.data(forKey: "serverSession"))
            let signedOut = VesperStore(defaults: defaults)
            XCTAssertTrue(signedOut.searchHistory.isEmpty)
            XCTAssertTrue(signedOut.hiddenContinueWatchingIDs.isEmpty)

            let returned = try store(for: alice, defaults: defaults)
            XCTAssertTrue(returned.searchHistory.isEmpty)
            XCTAssertTrue(returned.hiddenContinueWatchingIDs.isEmpty)
            let untouched = try store(for: bob, defaults: defaults)
            XCTAssertEqual(untouched.searchHistory, ["Bob search"])
            XCTAssertEqual(untouched.hiddenContinueWatchingIDs, [item.id])
        }
    }

    func testLegacyGlobalRecordsAreDiscardedWithoutAttributingThemToAnAccount() throws {
        try withDefaults { defaults in
            defaults.set(["Unowned search"], forKey: "searchHistory")
            defaults.set(["unowned-item"], forKey: "hiddenContinueWatchingIDs")
            let current = try store(for: session(server: "server", user: "alice"), defaults: defaults)
            XCTAssertTrue(current.searchHistory.isEmpty)
            XCTAssertTrue(current.hiddenContinueWatchingIDs.isEmpty)
            XCTAssertNil(defaults.object(forKey: "searchHistory"))
            XCTAssertNil(defaults.object(forKey: "hiddenContinueWatchingIDs"))
        }
    }

    func testPreviewAndGuestActivityNeverOverwriteAccountRecords() throws {
        try withDefaults { defaults in
            let account = session(server: "server", user: "alice")
            let current = try store(for: account, defaults: defaults)
            let item = JellyfinItem(id: "account-item", name: "Fixture")
            current.recordSearchHistory("Account search")
            current.hideFromContinueWatching(item)

            current.setDemo(true)
            XCTAssertTrue(current.searchHistory.isEmpty)
            XCTAssertTrue(current.hiddenContinueWatchingIDs.isEmpty)
            current.recordSearchHistory("Preview search")
            current.hideFromContinueWatching(JellyfinItem(id: "preview-item", name: "Preview"))
            current.setDemo(false)
            XCTAssertEqual(current.searchHistory, ["Account search"])
            XCTAssertEqual(current.hiddenContinueWatchingIDs, [item.id])
            current.setDemo(true)
            XCTAssertTrue(current.searchHistory.isEmpty)
            XCTAssertTrue(current.hiddenContinueWatchingIDs.isEmpty)

            defaults.removeObject(forKey: "serverSession")
            let guest = VesperStore(defaults: defaults)
            guest.recordSearchHistory("Guest search")
            guest.hideFromContinueWatching(item)
            let nextGuest = VesperStore(defaults: defaults)
            XCTAssertTrue(nextGuest.searchHistory.isEmpty)
            XCTAssertTrue(nextGuest.hiddenContinueWatchingIDs.isEmpty)
            XCTAssertEqual(try store(for: account, defaults: defaults).searchHistory, ["Account search"])
        }
    }

    func testClearingAndRestoringBrowsingListsPersistsForCurrentAccount() async throws {
        let suite = "vesper.test.privacy.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let account = session(server: "server", user: "alice")
        let current = try store(for: account, defaults: defaults)
        current.recordSearchHistory("First")
        current.recordSearchHistory("Second")
        current.removeSearchHistory("First")
        XCTAssertEqual(try store(for: account, defaults: defaults).searchHistory, ["Second"])
        current.clearSearchHistory()
        current.hideFromContinueWatching(JellyfinItem(id: "item", name: "Fixture"))
        await current.restoreHiddenContinueWatching()
        let restored = try store(for: account, defaults: defaults)
        XCTAssertTrue(restored.searchHistory.isEmpty)
        XCTAssertTrue(restored.hiddenContinueWatchingIDs.isEmpty)
    }

    private func session(server: String, user: String) -> ServerSession {
        ServerSession(address: URL(string: "https://media.example.test")!, alternateAddress: nil,
                      serverID: "\(identityPrefix)-\(server)", userID: "test-\(user)", userName: user, serverName: server)
    }

    private func store(for session: ServerSession, defaults: UserDefaults) throws -> VesperStore {
        defaults.set(try JSONEncoder().encode(session), forKey: "serverSession")
        // Initializing a store loads local preferences without restoring credentials
        // or contacting a real server. Logout cleanup uses this isolated directory.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return VesperStore(defaults: defaults, catalogCache: OfflineCatalogCache(directory: directory),
                           artworkCache: ArtworkCache(directory: directory.appendingPathComponent("Artwork")))
    }

    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let suite = "vesper.test.privacy.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(defaults)
    }
}

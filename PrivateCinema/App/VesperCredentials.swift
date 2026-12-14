import CryptoKit
import Foundation
import Security
import SwiftUI
extension VesperStore {
    func browsingKey(_ name: String, for session: ServerSession) -> String {
        // A length prefix prevents collisions between server/user pairs containing
        // separators. Hashing keeps identifiers out of UserDefaults key names.
        let identity = "\(session.serverID.utf8.count):\(session.serverID)\(session.userID)"
        let digest = SHA256.hash(data: Data(identity.utf8))
            .map { String(format: "%02x", $0) }.joined()
        return "browsing.v1.\(digest).\(name)"
    }

    func loadBrowsingPreferences() {
        guard let session, !demo else {
            searchHistory = []
            hiddenContinueWatchingIDs = []
            return
        }
        searchHistory = defaults.stringArray(forKey: browsingKey("searchHistory", for: session)) ?? []
        hiddenContinueWatchingIDs = Set(defaults.stringArray(forKey: browsingKey("hiddenContinueWatchingIDs", for: session)) ?? [])
    }

    func persistBrowsingPreference(_ values: [String], name: String) {
        // Guest and preview activity lasts only for the current in-memory scope.
        guard let session, !demo else { return }
        let key = browsingKey(name, for: session)
        if values.isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(values, forKey: key)
        }
    }

    func localSearch(_ query: String, limit: Int = 15) -> [JellyfinItem] {
        if !demo && !indexedLibraryRecords.isEmpty {
            let indexedHits = LocalSearch.filter(indexed: indexedLibraryRecords, query: query, limit: limit)
            let indexedIDs = Set(indexedLibraryRecords.map(\.item.id))
            var seen: Set<String> = []
            let supplementalPool = (continueWatching + shelves.flatMap(\.items) + collections)
                .filter { !indexedIDs.contains($0.id) && seen.insert($0.id).inserted }
            guard !supplementalPool.isEmpty else { return indexedHits }
            let extraHits = LocalSearch.filter(supplementalPool, query: query, limit: limit)
            return LocalSearch.merge(local: indexedHits, remote: extraHits, limit: limit)
        }
        var seen: Set<String> = []
        let pool = (continueWatching + shelves.flatMap(\.items) + collections)
            .filter { seen.insert($0.id).inserted }
        return LocalSearch.filter(pool, query: query, limit: limit)
    }

    func account(_ session: ServerSession) -> String { "\(session.serverID)/\(session.userID)" }

    nonisolated static func keychainQuery(service: String, account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    func credential(for session: ServerSession) async -> String? {
        let service = keychainService
        let account = account(session)
        return await Task.detached(priority: .userInitiated) {
            var query = Self.keychainQuery(service: service, account: account)
            query[kSecReturnData as String] = true
            var result: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
                  let data = result as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        }.value
    }

    func saveCredential(_ token: String, for session: ServerSession) async -> OSStatus {
        let service = keychainService
        let account = account(session)
        return await Task.detached(priority: .userInitiated) {
            let query = Self.keychainQuery(service: service, account: account)
            let payload = [kSecValueData as String: Data(token.utf8)]
            var status = SecItemUpdate(query as CFDictionary, payload as CFDictionary)
            if status == errSecItemNotFound {
                let item = query.merging(payload) { _, value in value }
                status = SecItemAdd(item as CFDictionary, nil)
                if status == errSecDuplicateItem {
                    status = SecItemUpdate(query as CFDictionary, payload as CFDictionary)
                }
            }
            return status
        }.value
    }

    func deleteCredential(for session: ServerSession) {
        let service = keychainService
        let account = account(session)
        Task.detached(priority: .utility) {
            let query = Self.keychainQuery(service: service, account: account)
            SecItemDelete(query as CFDictionary)
        }
    }
}

import CryptoKit
import Foundation
import Security
import SwiftUI

@MainActor
final class VesperStore: ObservableObject {
    @Published private(set) var session: ServerSession?
    @Published private(set) var connected = false
    @Published private(set) var libraries: [JellyfinItem] = []
    @Published private(set) var shelves: [Shelf] = []
    @Published private(set) var continueWatching: [JellyfinItem] = []
    @Published private(set) var collections: [JellyfinItem] = []
    @Published private(set) var hiddenContinueWatchingIDs: Set<String> = []
    @Published private(set) var searchHistory: [String] = []
    @Published private(set) var showingOfflineCache = false
    @Published private(set) var cachedAt: Date?
    @Published private(set) var loading = false
    @Published private(set) var restoring = false
    @Published private(set) var restoreAttempted = false
    @Published private(set) var demo = false
    @Published var alert: String?
    @Published private(set) var credentialNotice: String?
    @Published var policy: PlaybackPolicy {
        didSet { defaults.set(policy.rawValue, forKey: "playbackPolicy") }
    }
    @Published var useVibrancy: Bool {
        didSet { defaults.set(useVibrancy, forKey: "useVibrancy") }
    }

    struct Shelf: Identifiable, Codable, Equatable, Sendable {
        let title: String
        let libraryID: String
        let items: [JellyfinItem]
        var id: String { libraryID }
    }

    private let defaults: UserDefaults
    private let catalogCache: OfflineCatalogCache
    private let artworkCache: ArtworkCache
    private let device: String
    private var connection: JellyfinClient?
    private let keychainService = "local.privatecinema.macos.jellyfin"
    private var generation = UUID()

    init(defaults: UserDefaults = .standard, catalogCache: OfflineCatalogCache = .shared,
         artworkCache: ArtworkCache = .shared) {
        self.defaults = defaults
        self.catalogCache = catalogCache
        self.artworkCache = artworkCache
        let device = defaults.string(forKey: "deviceID") ?? UUID().uuidString
        self.device = device
        defaults.set(device, forKey: "deviceID")
        policy = PlaybackPolicy(rawValue: defaults.string(forKey: "playbackPolicy") ?? "") ?? .direct
        useVibrancy = defaults.bool(forKey: "useVibrancy")
        // Legacy global records have no reliable account owner. Do not assign them
        // to whichever account happens to be signed in during an upgrade.
        defaults.removeObject(forKey: "hiddenContinueWatchingIDs")
        defaults.removeObject(forKey: "searchHistory")
        if let data = defaults.data(forKey: "serverSession") {
            session = try? JSONDecoder().decode(ServerSession.self, from: data)
        }
        loadBrowsingPreferences()
    }

    var client: JellyfinClient? { connected ? connection : nil }

    var hasPendingSessionRestore: Bool {
        !demo && !connected && !showingOfflineCache && session != nil && (restoring || !restoreAttempted)
    }

    func restore(reportFailure: Bool = true) async {
        guard !restoring else { return }
        guard let session, !demo else {
            restoreAttempted = true
            return
        }
        restoring = true
        defer {
            restoring = false
            restoreAttempted = true
        }
        let generation = generation
        let token: String?
        if let existing = connection?.token {
            token = existing
        } else {
            token = await credential(for: session)
        }
        guard self.generation == generation, !demo else { return }
        guard let token else {
            await loadOfflineSnapshotIfAvailable(for: session, generation: generation)
            return
        }
        var candidates = [session.address]
        if let alternate = session.alternateAddress { candidates.append(alternate) }
        for address in candidates {
            let publicClient = JellyfinClient(address: address, deviceID: device)
            if (try? await publicClient.serverInfo().id) == session.serverID, self.generation == generation {
                connection = JellyfinClient(address: address, token: token, deviceID: device, userID: session.userID)
                connected = true
                showingOfflineCache = false
                await reload()
                return
            }
        }
        if self.generation == generation {
            connected = false
            let loadedCache = await loadOfflineSnapshotIfAvailable(for: session, generation: generation)
            if !loadedCache && reportFailure {
                alert = "无法连接到已保存的 Jellyfin 服务器。"
            }
        }
    }

    @discardableResult
    private func loadOfflineSnapshotIfAvailable(for session: ServerSession, generation: UUID) async -> Bool {
        let snapshot = await catalogCache.load(serverID: session.serverID, userID: session.userID)
        guard self.generation == generation else { return false }
        if let snapshot {
            libraries = snapshot.libraries
            continueWatching = snapshot.continueWatching.filter { !hiddenContinueWatchingIDs.contains($0.seriesId ?? $0.id) }
            shelves = snapshot.shelves
            collections = snapshot.collections
            cachedAt = snapshot.cachedAt
            showingOfflineCache = true
            return true
        }
        showingOfflineCache = false
        cachedAt = nil
        return false
    }

    func keepConnectionAvailable() async {
        guard let session, !demo else { return }
        let generation = generation
        if let address = client?.address {
            let probe = JellyfinClient(address: address, deviceID: device)
            if (try? await probe.serverInfo().id) == session.serverID { return }
        }
        guard !Task.isCancelled, generation == self.generation else { return }
        connected = false
        await restore(reportFailure: false)
    }

    func publicClient(address: String) throws -> JellyfinClient {
        JellyfinClient(address: try JellyfinClient.parseAddress(address), deviceID: device)
    }

    func probeLatency(for address: URL) async -> Int? {
        let probe = JellyfinClient(address: address, deviceID: device)
        let started = ContinuousClock.now
        guard (try? await probe.serverInfo()) != nil else { return nil }
        let elapsed = started.duration(to: .now)
        return max(Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000), 1)
    }

    func signIn(address: String, alternate: String, username: String, password: String) async throws {
        let primary = try publicClient(address: address)
        let info = try await primary.serverInfo()
        let second = try await verifyAlternate(alternate, serverID: info.id)
        let result = try await primary.login(name: username, password: password)
        try await establish(primary, alternate: second, info: info, result: result)
    }

    func finishQuickConnect(client: JellyfinClient, alternate: String, secret: String) async throws {
        let info = try await client.serverInfo()
        let second = try await verifyAlternate(alternate, serverID: info.id)
        let result = try await client.finishQuickConnect(secret: secret)
        try await establish(client, alternate: second, info: info, result: result)
    }

    private func verifyAlternate(_ value: String, serverID: String) async throws -> URL? {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let client = try publicClient(address: value)
        guard try await client.serverInfo().id == serverID else { throw JellyfinError.wrongServer }
        return client.address
    }

    private func establish(_ client: JellyfinClient, alternate: URL?, info: ServerInfo,
                           result: JellyfinClient.LoginResult) async throws {
        let newSession = ServerSession(address: client.address, alternateAddress: alternate, serverID: info.id,
                                       userID: result.user.id, userName: result.user.name, serverName: info.serverName.isEmpty ? "Jellyfin" : info.serverName)
        try Task.checkCancellation()
        let serialized = try JSONEncoder().encode(newSession)
        let status = await saveCredential(result.accessToken, for: newSession)
        if status == errSecSuccess {
            if let old = session, account(old) != account(newSession) {
                deleteCredential(for: old)
            }
            defaults.set(serialized, forKey: "serverSession")
            credentialNotice = nil
        } else {
            // Keep the authenticated session usable without writing its token outside Keychain.
            defaults.removeObject(forKey: "serverSession")
            let reason = SecCopyErrorMessageString(status, nil) as String?
            let detail = reason.map { " \($0)" } ?? ""
            credentialNotice = "本次已登录。系统钥匙串未能保存登录凭证（\(status)）。\(detail) 退出应用后需重新登录。"
        }
        generation = UUID()
        loading = false
        session = newSession
        demo = false
        loadBrowsingPreferences()
        libraries = []
        shelves = []
        continueWatching = []
        collections = []
        showingOfflineCache = false
        cachedAt = nil
        connection = JellyfinClient(address: client.address, token: result.accessToken, deviceID: device, userID: result.user.id)
        connected = true
        restoreAttempted = true
        await reload()
    }

    func signOut() {
        generation = UUID()
        if let session {
            defaults.removeObject(forKey: browsingKey("searchHistory", for: session))
            defaults.removeObject(forKey: browsingKey("hiddenContinueWatchingIDs", for: session))
            deleteCredential(for: session)
            let cache = catalogCache
            let serverID = session.serverID
            let userID = session.userID
            Task.detached(priority: .utility) {
                await cache.clear(serverID: serverID, userID: userID)
            }
        }
        defaults.removeObject(forKey: "serverSession")
        artworkCache.clear()
        credentialNotice = nil
        session = nil
        connection = nil
        connected = false
        loading = false
        restoreAttempted = true
        demo = false
        loadBrowsingPreferences()
        libraries = []
        shelves = []
        continueWatching = []
        collections = []
        showingOfflineCache = false
        cachedAt = nil
    }

    func reload() async {
        guard !loading, let client else { return }
        let generation = generation
        loading = true
        defer { if self.generation == generation { loading = false } }
        do {
            let libraries = try await client.libraries()
            guard self.generation == generation else { return }
            self.libraries = libraries
            async let resumed = try? client.resume()
            async let upcoming = try? client.nextUp()
            async let fetchedCollections = try? client.collections()
            let shelves = try await withThrowingTaskGroup(of: (Int, Shelf).self) { group in
                for (index, library) in libraries.enumerated() {
                    group.addTask {
                        let items = try await client.recent(library: library.id)
                        return (index, Shelf(title: "最近添加 · \(library.name)", libraryID: library.id, items: items))
                    }
                }
                var output: [(Int, Shelf)] = []
                for try await shelf in group { output.append(shelf) }
                return output.sorted { $0.0 < $1.0 }.map(\.1)
            }
            let (resumable, nextEpisodes, boxSets) = await (resumed, upcoming, fetchedCollections)
            let combined = (resumable ?? []) + (nextEpisodes ?? [])
            var seen: Set<String> = []
            guard self.generation == generation else { return }
            let deduplicatedResume = combined.filter { seen.insert($0.seriesId ?? $0.id).inserted }
            continueWatching = deduplicatedResume.filter { !hiddenContinueWatchingIDs.contains($0.seriesId ?? $0.id) }
            self.shelves = shelves
            collections = boxSets ?? []
            showingOfflineCache = false
            let now = Date()
            cachedAt = now
            if let session {
                let snapshot = OfflineCatalogCache.Snapshot(
                    libraries: libraries,
                    continueWatching: deduplicatedResume,
                    shelves: shelves,
                    collections: collections,
                    cachedAt: now
                )
                await catalogCache.save(snapshot, serverID: session.serverID, userID: session.userID)
            }
        } catch {
            guard self.generation == generation, !Task.isCancelled else { return }
            if case JellyfinError.response(401) = error {
                connected = false
                connection = nil
                credentialNotice = "登录状态已失效（HTTP 401），请重新登录。"
            }
            alert = "无法刷新媒体库。\(error.localizedDescription)"
        }
    }

    func refreshCacheMetadata() async {
        guard cachedAt == nil, let session else { return }
        cachedAt = await catalogCache.cachedDate(serverID: session.serverID, userID: session.userID)
    }

    func clearCaches() async {
        await artworkCache.clearSync()
        await catalogCache.clearAll()
        cachedAt = nil
        if !connected && showingOfflineCache {
            showingOfflineCache = false
            libraries = []
            shelves = []
            continueWatching = []
            collections = []
        }
    }

    func setDemo(_ enabled: Bool) {
        generation = UUID()
        loading = false
        demo = enabled
        loadBrowsingPreferences()
        libraries = []
        shelves = []
        continueWatching = []
        collections = []
        showingOfflineCache = false
        cachedAt = nil
        if enabled {
            connected = false
            libraries = VesperDemo.libraries
            shelves = [Shelf(title: "最近添加", libraryID: "demo-library", items: VesperDemo.items)]
            continueWatching = VesperDemo.items.filter { $0.position > 0 }
        }
    }

    func mark(_ item: JellyfinItem, favorite: Bool? = nil, watched: Bool? = nil) async -> JellyfinItem? {
        var changed = item
        if demo {
            changed.userData = .init(playbackPositionTicks: item.userData?.playbackPositionTicks,
                                     playedPercentage: item.userData?.playedPercentage, played: watched ?? item.userData?.played,
                                     isFavorite: favorite ?? item.userData?.isFavorite)
        } else {
            guard let client else { return nil }
            do {
                try await client.mark(item.id, favorite: favorite, watched: watched)
                changed = try await client.item(id: item.id)
            } catch {
                alert = error.localizedDescription
                return nil
            }
        }
        shelves = shelves.map { shelf in
            Shelf(title: shelf.title, libraryID: shelf.libraryID, items: shelf.items.map { $0.id == item.id ? changed : $0 })
        }
        continueWatching = continueWatching.map { $0.id == item.id ? changed : $0 }
        collections = collections.map { $0.id == item.id ? changed : $0 }
        return changed
    }

    func hideFromContinueWatching(_ item: JellyfinItem) {
        let key = item.seriesId ?? item.id
        hiddenContinueWatchingIDs.insert(key)
        persistBrowsingPreference(Array(hiddenContinueWatchingIDs), name: "hiddenContinueWatchingIDs")
        continueWatching.removeAll { ($0.seriesId ?? $0.id) == key }
        if let client, !demo {
            let itemID = item.id
            Task { await client.hideFromResume(item: itemID, hide: true) }
        }
    }

    func unhideFromContinueWatching(_ item: JellyfinItem) {
        let key = item.seriesId ?? item.id
        guard hiddenContinueWatchingIDs.contains(key) else { return }
        hiddenContinueWatchingIDs.remove(key)
        persistBrowsingPreference(Array(hiddenContinueWatchingIDs), name: "hiddenContinueWatchingIDs")
        if let client, !demo {
            let itemID = item.id
            Task { await client.hideFromResume(item: itemID, hide: false) }
        }
    }

    func restoreHiddenContinueWatching() async {
        hiddenContinueWatchingIDs.removeAll()
        persistBrowsingPreference([], name: "hiddenContinueWatchingIDs")
        if connected {
            await reload()
        }
    }

    func recordSearchHistory(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var updated = searchHistory.filter { $0.caseInsensitiveCompare(trimmed) != .orderedSame }
        updated.insert(trimmed, at: 0)
        searchHistory = Array(updated.prefix(10))
        persistBrowsingPreference(searchHistory, name: "searchHistory")
    }

    func removeSearchHistory(_ entry: String) {
        searchHistory.removeAll { $0 == entry }
        persistBrowsingPreference(searchHistory, name: "searchHistory")
    }

    func clearSearchHistory() {
        searchHistory.removeAll()
        persistBrowsingPreference([], name: "searchHistory")
    }

    private func browsingKey(_ name: String, for session: ServerSession) -> String {
        // A length prefix prevents collisions between server/user pairs containing
        // separators. Hashing keeps identifiers out of UserDefaults key names.
        let identity = "\(session.serverID.utf8.count):\(session.serverID)\(session.userID)"
        let digest = SHA256.hash(data: Data(identity.utf8))
            .map { String(format: "%02x", $0) }.joined()
        return "browsing.v1.\(digest).\(name)"
    }

    private func loadBrowsingPreferences() {
        guard let session, !demo else {
            searchHistory = []
            hiddenContinueWatchingIDs = []
            return
        }
        searchHistory = defaults.stringArray(forKey: browsingKey("searchHistory", for: session)) ?? []
        hiddenContinueWatchingIDs = Set(defaults.stringArray(forKey: browsingKey("hiddenContinueWatchingIDs", for: session)) ?? [])
    }

    private func persistBrowsingPreference(_ values: [String], name: String) {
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
        var seen: Set<String> = []
        let pool = (continueWatching + shelves.flatMap(\.items) + collections)
            .filter { seen.insert($0.id).inserted }
        return LocalSearch.filter(pool, query: query, limit: limit)
    }

    private func account(_ session: ServerSession) -> String { "\(session.serverID)/\(session.userID)" }

    private nonisolated static func keychainQuery(service: String, account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    private func credential(for session: ServerSession) async -> String? {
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

    private func saveCredential(_ token: String, for session: ServerSession) async -> OSStatus {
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

    private func deleteCredential(for session: ServerSession) {
        let service = keychainService
        let account = account(session)
        Task.detached(priority: .utility) {
            let query = Self.keychainQuery(service: service, account: account)
            SecItemDelete(query as CFDictionary)
        }
    }
}

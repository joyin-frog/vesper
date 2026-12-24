#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

private enum IOSTab: Hashable {
    case home, libraries, search, settings
}

private enum IOSSidebarSelection: Hashable {
    case home
    case favorites
    case library(id: String, name: String)
    case collections
    case search
    case yearReview
    case settings
}

struct IOSRootView: View {
    @ObservedObject var store: VesperStore
    let player: PlaybackSession

    @State private var selectedTab: IOSTab = .home
    @State private var sidebarSelection: IOSSidebarSelection? = .home
    @State private var columnVisibility: NavigationSplitViewVisibility = .automatic
    @State private var homePath: [IOSDestination] = []
    @State private var libraryPath: [IOSDestination] = []
    @State private var searchPath: [IOSDestination] = []
    @State private var settingsPath: [IOSDestination] = []
    @State private var splitPath: [IOSDestination] = []
    @State private var showingConnectSheet = false
    @State private var showingFileImporter = false
    @State private var refreshID = UUID()
    @State private var securityScopedAccess = IOSSecurityScopedAccess()

    @StateObject private var ambient = AmbientStageModel()
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private var isRegular: Bool { horizontalSizeClass == .regular }
    private var hasBrowseContent: Bool {
        store.demo || store.connected || store.showingOfflineCache || store.hasCachedHomeContent
    }
    private var showMiniPlayer: Bool {
        player.title != nil && !player.isPresented && !(player.ended && player.next == nil)
    }

    private var connectionStatusColor: Color {
        if store.demo { return Cinema.secondary }
        if store.connected { return store.credentialNotice == nil ? Cinema.online : Cinema.amber }
        if store.showingOfflineCache { return Cinema.amber }
        return Cinema.muted
    }

    private var isImmersionActive: Bool {
        if isRegular {
            if let last = splitPath.last {
                if case .detail = last { return true }
                return false
            }
            return (sidebarSelection ?? .home) == .home
        }
        switch selectedTab {
        case .home:
            if let last = homePath.last {
                if case .detail = last { return true }
                return false
            }
            return true
        case .libraries:
            if case .detail = libraryPath.last { return true }
            return false
        case .search:
            if case .detail = searchPath.last { return true }
            return false
        case .settings:
            return false
        }
    }

    var body: some View {
        ZStack {
            Cinema.background
                .ignoresSafeArea()

            if !player.isPresented && hasBrowseContent {
                AmbientGlowLayer(
                    tint: ambient.tint,
                    intensity: isImmersionActive ? 1.0 : 0.45,
                    artwork: isImmersionActive ? ambient.artwork : nil,
                    style: isImmersionActive ? .fullImmersion : .subtleTop
                )
            }

            Group {
                if hasBrowseContent {
                    if isRegular {
                        regularSplitShell
                    } else {
                        compactTabShell
                    }
                } else if store.hasPendingSessionRestore {
                    pendingRestoreView
                } else {
                    onboardingView
                }
            }

            // Full-screen player kept mounted while minimized so MPVMetalSurface stays intact.
            if player.title != nil {
                IOSPlayerView(store: store, player: player)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .opacity(player.isPresented ? 1 : 0)
                    .offset(y: player.isPresented ? 0 : 28)
                    .allowsHitTesting(player.isPresented)
                    .zIndex(player.isPresented ? 40 : -1)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.90), value: player.isPresented)
        .tint(Cinema.text)
        .sheet(isPresented: $showingConnectSheet) {
            IOSConnectionSheet(store: store)
        }
        .fileImporter(
            isPresented: $showingFileImporter,
            allowedContentTypes: [.movie, .mpeg4Movie, .quickTimeMovie, .avi, .video]
        ) { result in
            switch result {
            case .success(let url):
                _ = securityScopedAccess.activate(url)
                player.openLocal(url)
            case .failure(let error):
                store.alert = error.localizedDescription
            }
        }
        .alert("Vesper", isPresented: Binding(
            get: { store.alert != nil },
            set: {
                if !$0 {
                    store.alert = nil
                    player.dismissCompatibleRetry()
                }
            }
        )) {
            if let retry = player.compatibleRetry {
                Button("仅本次兼容播放") {
                    Task { await player.playCompatibleOnce(retry, store: store) }
                }
                Button("取消", role: .cancel) {}
            } else {
                Button("好") { store.alert = nil }
            }
        } message: {
            Text(store.alert ?? "")
        }
        .task {
            guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
            await store.restore()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                if !Task.isCancelled { await store.keepConnectionAvailable() }
            }
        }
        .task(id: store.connected) {
            guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
            while !Task.isCancelled, let client = store.client, let session = store.session {
                await player.retryPending(client: client, session: session)
                try? await Task.sleep(for: .seconds(30))
                if !Task.isCancelled,
                   scenePhase == .active,
                   !player.isPresented,
                   player.title == nil || player.paused,
                   await store.syncIfStale(minInterval: 300) {
                    refreshID = UUID()
                }
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active,
                  ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
                  !player.isPresented,
                  player.title == nil || player.paused,
                  store.connected,
                  !store.demo else { return }
            Task {
                if await store.syncIfStale(minInterval: 30) {
                    refreshID = UUID()
                }
            }
        }
        .onChange(of: store.session) { oldSession, newSession in
            if oldSession?.serverID != newSession?.serverID || oldSession?.userID != newSession?.userID {
                resetNavigation()
                ambient.reset()
            }
        }
        .onChange(of: player.sessionFinishedToken) { _, _ in
            if player.title == nil || player.current?.url != securityScopedAccess.currentURL {
                securityScopedAccess.release()
            }
            if store.connected {
                Task {
                    await store.reload()
                    refreshID = UUID()
                }
            }
        }
        .onChange(of: player.paused) { _, _ in
            store.setBackgroundWarmingPaused(player.title != nil && !player.paused)
        }
        .onChange(of: player.title) { _, newTitle in
            store.setBackgroundWarmingPaused(newTitle != nil && !player.paused)
            if newTitle == nil || player.current?.url != securityScopedAccess.currentURL {
                securityScopedAccess.release()
            }
        }
    }

    // MARK: - Compact iPhone Tab Shell

    private var compactTabShell: some View {
        TabView(selection: $selectedTab) {
            NavigationStack(path: $homePath) {
                IOSHomeView(
                    store: store,
                    ambientTint: ambient.tint,
                    isPlaybackActive: player.isPresented || (player.title != nil && !player.paused),
                    onNavigate: { homePath.append($0) },
                    onPlay: { play($0) },
                    onConnect: { showingConnectSheet = true },
                    onAmbientImage: { img, key in ambient.update(from: img, key: key) },
                    onAmbientItem: { item in ambient.update(for: item, client: store.client, wide: false) }
                )
                .navigationDestination(for: IOSDestination.self) { dest in
                    destinationView(dest, push: { homePath.append($0) })
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { miniPlayerInset }
            .tabItem {
                Label("首页", systemImage: selectedTab == .home ? "house.fill" : "house")
            }
            .tag(IOSTab.home)

            NavigationStack(path: $libraryPath) {
                IOSLibrariesHubView(
                    store: store,
                    onNavigate: { libraryPath.append($0) },
                    onOpenLocal: { showingFileImporter = true },
                    onConnect: { showingConnectSheet = true }
                )
                .navigationDestination(for: IOSDestination.self) { dest in
                    destinationView(dest, push: { libraryPath.append($0) })
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { miniPlayerInset }
            .tabItem {
                Label("片库", systemImage: selectedTab == .libraries ? "rectangle.stack.fill" : "rectangle.stack")
            }
            .tag(IOSTab.libraries)

            NavigationStack(path: $searchPath) {
                IOSSearchView(
                    store: store,
                    onNavigate: { searchPath.append($0) },
                    onPlay: { play($0) }
                )
                .navigationDestination(for: IOSDestination.self) { dest in
                    destinationView(dest, push: { searchPath.append($0) })
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { miniPlayerInset }
            .tabItem {
                Label("搜索", systemImage: "magnifyingglass")
            }
            .tag(IOSTab.search)

            NavigationStack(path: $settingsPath) {
                IOSSettingsView(
                    store: store,
                    player: player,
                    onOpenLocal: { showingFileImporter = true },
                    onOpenYearReview: { settingsPath.append(.yearReview) }
                )
                .navigationDestination(for: IOSDestination.self) { dest in
                    destinationView(dest, push: { settingsPath.append($0) })
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { miniPlayerInset }
            .tabItem {
                Label("设置", systemImage: selectedTab == .settings ? "gearshape.fill" : "gearshape")
            }
            .tag(IOSTab.settings)
        }
    }

    // MARK: - Regular iPad Native Split Shell

    private var regularSplitShell: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(selection: $sidebarSelection) {
                Section {
                    Label("首页", systemImage: "house")
                        .tag(IOSSidebarSelection.home)
                    Label("搜索", systemImage: "magnifyingglass")
                        .tag(IOSSidebarSelection.search)
                    Label("我的收藏", systemImage: "heart")
                        .tag(IOSSidebarSelection.favorites)
                }

                if !store.libraries.isEmpty || !store.collections.isEmpty {
                    Section("媒体库") {
                        ForEach(store.libraries) { library in
                            Label(library.name, systemImage: LibraryIconResolver.symbol(for: library))
                                .tag(IOSSidebarSelection.library(id: library.id, name: library.name))
                        }
                        if !store.collections.isEmpty {
                            Label("合集", systemImage: "square.stack.3d.up")
                                .tag(IOSSidebarSelection.collections)
                        }
                    }
                }

                Section("更多") {
                    Label("年度回顾", systemImage: "sparkles.rectangle.stack")
                        .tag(IOSSidebarSelection.yearReview)

                    Button {
                        showingFileImporter = true
                    } label: {
                        Label("打开本地视频", systemImage: "folder")
                            .foregroundStyle(Cinema.text)
                    }

                    HStack {
                        Label("设置", systemImage: "gearshape")
                        Spacer()
                        Circle()
                            .fill(connectionStatusColor)
                            .frame(width: 7, height: 7)
                    }
                    .tag(IOSSidebarSelection.settings)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .background(Cinema.sidebar.ignoresSafeArea())
            .navigationTitle("Vesper")
            .onChange(of: sidebarSelection) { _, _ in
                splitPath.removeAll()
            }
        } detail: {
            NavigationStack(path: $splitPath) {
                splitRootContent
                    .navigationDestination(for: IOSDestination.self) { dest in
                        destinationView(dest, push: { splitPath.append($0) })
                    }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { miniPlayerInset }
        }
        .navigationSplitViewStyle(.balanced)
    }

    @ViewBuilder
    private var miniPlayerInset: some View {
        if showMiniPlayer {
            IOSMiniPlayerBar(player: player, onExpand: { player.present() })
                .padding(.horizontal, isRegular ? 28 : 14)
                .padding(.bottom, isRegular ? 16 : 8)
                .padding(.top, 4)
                .transition(reduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity))
        }
    }

    @ViewBuilder
    private var splitRootContent: some View {
        switch sidebarSelection ?? .home {
        case .home:
            IOSHomeView(
                store: store,
                ambientTint: ambient.tint,
                isPlaybackActive: player.isPresented || (player.title != nil && !player.paused),
                onNavigate: { splitPath.append($0) },
                onPlay: { play($0) },
                onConnect: { showingConnectSheet = true },
                onAmbientImage: { img, key in ambient.update(from: img, key: key) },
                onAmbientItem: { item in ambient.update(for: item, client: store.client, wide: true) }
            )
        case .favorites:
            IOSFavoritesView(
                store: store,
                refreshID: refreshID,
                onNavigate: { splitPath.append($0) },
                onPlay: { play($0) },
                onConnect: { showingConnectSheet = true }
            )
        case .library(let id, let name):
            IOSCatalogView(
                store: store,
                route: .library(id, name),
                refreshID: refreshID,
                onNavigate: { splitPath.append($0) },
                onPlay: { play($0) },
                onConnect: { showingConnectSheet = true }
            )
            .id(id)
        case .collections:
            IOSCatalogView(
                store: store,
                route: .collections,
                refreshID: refreshID,
                onNavigate: { splitPath.append($0) },
                onPlay: { play($0) },
                onConnect: { showingConnectSheet = true }
            )
        case .search:
            IOSSearchView(
                store: store,
                onNavigate: { splitPath.append($0) },
                onPlay: { play($0) }
            )
        case .yearReview:
            IOSYearReviewView(
                store: store,
                onNavigate: { splitPath.append($0) }
            )
        case .settings:
            IOSSettingsView(
                store: store,
                player: player,
                onOpenLocal: { showingFileImporter = true },
                onOpenYearReview: { sidebarSelection = .yearReview }
            )
        }
    }

    // MARK: - Shared Destination Routing

    @ViewBuilder
    private func destinationView(_ destination: IOSDestination, push: @escaping (IOSDestination) -> Void) -> some View {
        switch destination {
        case .detail(let item):
            IOSDetailView(
                store: store,
                initial: item,
                refreshToken: refreshID,
                ambientTint: ambient.tint,
                onPlay: { target, sourceID, restart in
                    play(target, sourceID: sourceID, restart: restart)
                },
                onNavigate: push,
                onAmbientImage: { img, key in ambient.update(from: img, key: key) }
            )
            .onAppear {
                ambient.update(for: item, client: store.client, wide: true)
            }
        case .person(let person):
            IOSPersonView(
                store: store,
                person: person,
                onNavigate: push,
                onPlay: { play($0) }
            )
        case .library(let id, let name):
            IOSCatalogView(
                store: store,
                route: .library(id, name),
                refreshID: refreshID,
                onNavigate: push,
                onPlay: { play($0) },
                onConnect: { showingConnectSheet = true }
            )
        case .favorites:
            IOSFavoritesView(
                store: store,
                refreshID: refreshID,
                onNavigate: push,
                onPlay: { play($0) },
                onConnect: { showingConnectSheet = true }
            )
        case .collections:
            IOSCatalogView(
                store: store,
                route: .collections,
                refreshID: refreshID,
                onNavigate: push,
                onPlay: { play($0) },
                onConnect: { showingConnectSheet = true }
            )
        case .collection(let id, let name):
            IOSCatalogView(
                store: store,
                route: .collection(id, name),
                refreshID: refreshID,
                onNavigate: push,
                onPlay: { play($0) },
                onConnect: { showingConnectSheet = true }
            )
        case .discover(let facet):
            IOSCatalogView(
                store: store,
                route: .discover(facet),
                refreshID: refreshID,
                onNavigate: push,
                onPlay: { play($0) },
                onConnect: { showingConnectSheet = true }
            )
        case .yearReview:
            IOSYearReviewView(store: store, onNavigate: push)
        }
    }

    // MARK: - Onboarding & Pending Restore

    private var pendingRestoreView: some View {
        VStack(spacing: 16) {
            ProgressView()
                .controlSize(.large)
                .tint(Cinema.text)
            Text("正在连接 \(store.session?.serverName ?? "Jellyfin")…")
                .font(.subheadline)
                .foregroundStyle(Cinema.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var onboardingView: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 32)

            VStack(spacing: 18) {
                Image("BrandMark")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 84, height: 84)
                    .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
                    .accessibilityHidden(true)

                VStack(spacing: 8) {
                    Text("Vesper")
                        .font(.largeTitle.weight(.bold))
                        .foregroundStyle(Cinema.text)
                    Text("连接你的 Jellyfin 私人影院")
                        .font(.subheadline)
                        .foregroundStyle(Cinema.secondary)
                        .multilineTextAlignment(.center)
                }
            }

            Spacer(minLength: 40)

            VStack(spacing: 12) {
                Button {
                    IOSHaptics.medium()
                    showingConnectSheet = true
                } label: {
                    Label("连接 Jellyfin 服务器", systemImage: "server.rack")
                }
                .buttonStyle(IOSPrimaryCTAStyle(fullWidth: true))

                HStack(spacing: 12) {
                    Button("体验预览片库") {
                        IOSHaptics.light()
                        store.setDemo(true)
                    }
                    .buttonStyle(IOSSecondaryCTAStyle(fullWidth: true))

                    Button("打开本地视频") {
                        IOSHaptics.light()
                        showingFileImporter = true
                    }
                    .buttonStyle(IOSSecondaryCTAStyle(fullWidth: true))
                }
            }
            .frame(maxWidth: 420)
            .padding(.bottom, 28)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RadialGradient(
                colors: [Cinema.raised.opacity(0.70), Cinema.background],
                center: .top,
                startRadius: 20,
                endRadius: 520
            )
            .ignoresSafeArea()
        )
    }

    // MARK: - Helpers

    private func resetNavigation() {
        homePath.removeAll()
        libraryPath.removeAll()
        searchPath.removeAll()
        settingsPath.removeAll()
        splitPath.removeAll()
        sidebarSelection = .home
    }

    private func play(_ item: JellyfinItem, sourceID: String? = nil, restart: Bool = false) {
        Task {
            _ = await player.open(item, store: store, sourceID: sourceID, restart: restart)
        }
    }
}
#endif

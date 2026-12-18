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

@MainActor
private final class IOSRootModel: ObservableObject {
    @Published var selectedTab: IOSTab = .home
    @Published var sidebarSelection: IOSSidebarSelection = .home
    @Published var homePath: [IOSDestination] = []
    @Published var libraryPath: [IOSDestination] = []
    @Published var searchPath: [IOSDestination] = []
    @Published var settingsPath: [IOSDestination] = []
    @Published var splitPath: [IOSDestination] = []
    @Published var showingConnectSheet = false
    @Published var showingFileImporter = false
    @Published var refreshID = UUID()

    let securityScopedAccess = IOSSecurityScopedAccess()

    func resetNavigation() {
        homePath.removeAll()
        libraryPath.removeAll()
        searchPath.removeAll()
        settingsPath.removeAll()
        splitPath.removeAll()
        sidebarSelection = .home
    }
}

struct IOSRootView: View {
    @ObservedObject var store: VesperStore
    let player: PlaybackSession

    @StateObject private var model = IOSRootModel()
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

    var body: some View {
        ZStack {
            Cinema.background
                .ignoresSafeArea()

            if !player.isPresented && hasBrowseContent {
                AmbientGlowLayer(tint: ambient.tint, intensity: 0.65)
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
            .overlay(alignment: .bottom) {
                if showMiniPlayer {
                    IOSMiniPlayerBar(player: player, onExpand: { player.present() })
                        .padding(.horizontal, isRegular ? 24 : 12)
                        .padding(.bottom, isRegular ? 16 : 58)
                        .transition(reduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: showMiniPlayer)

            // Full-screen player kept mounted behind browse while minimized so MPVMetalSurface stays intact.
            if player.title != nil {
                IOSPlayerView(store: store, player: player)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .opacity(player.isPresented ? 1 : 0)
                    .allowsHitTesting(player.isPresented)
                    .zIndex(player.isPresented ? 40 : -1)
                    .transition(reduceMotion ? .identity : .opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: player.isPresented)
        .tint(Cinema.text)
        .sheet(isPresented: $model.showingConnectSheet) {
            IOSConnectionSheet(store: store)
        }
        .fileImporter(
            isPresented: $model.showingFileImporter,
            allowedContentTypes: [.movie, .mpeg4Movie, .quickTimeMovie, .avi, .video]
        ) { result in
            switch result {
            case .success(let url):
                _ = model.securityScopedAccess.activate(url)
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
                    model.refreshID = UUID()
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
                    model.refreshID = UUID()
                }
            }
        }
        .onChange(of: store.session) { oldSession, newSession in
            if oldSession?.serverID != newSession?.serverID || oldSession?.userID != newSession?.userID {
                model.resetNavigation()
                ambient.reset()
            }
        }
        .onChange(of: player.sessionFinishedToken) { _, _ in
            if player.title == nil || player.current?.url != model.securityScopedAccess.currentURL {
                model.securityScopedAccess.release()
            }
            if store.connected {
                Task {
                    await store.reload()
                    model.refreshID = UUID()
                }
            }
        }
        .onChange(of: player.paused) { _, _ in
            store.setBackgroundWarmingPaused(player.title != nil && !player.paused)
        }
        .onChange(of: player.title) { _, newTitle in
            store.setBackgroundWarmingPaused(newTitle != nil && !player.paused)
            if newTitle == nil || player.current?.url != model.securityScopedAccess.currentURL {
                model.securityScopedAccess.release()
            }
        }
    }

    // MARK: - Compact iPhone Tab Shell

    private var compactTabShell: some View {
        TabView(selection: $model.selectedTab) {
            NavigationStack(path: $model.homePath) {
                IOSHomeView(
                    store: store,
                    isPlaybackActive: player.isPresented || (player.title != nil && !player.paused),
                    showCompactShortcuts: true,
                    onNavigate: { model.homePath.append($0) },
                    onPlay: { play($0) },
                    onConnect: { model.showingConnectSheet = true },
                    onAmbientImage: { img, key in ambient.update(from: img, key: key) },
                    onAmbientItem: { item in ambient.update(for: item, client: store.client, wide: true) }
                )
                .navigationDestination(for: IOSDestination.self) { dest in
                    destinationView(dest, push: { model.homePath.append($0) })
                }
            }
            .tabItem {
                Label("首页", systemImage: model.selectedTab == .home ? "house.fill" : "house")
            }
            .tag(IOSTab.home)

            NavigationStack(path: $model.libraryPath) {
                IOSLibrariesHubView(
                    store: store,
                    onNavigate: { model.libraryPath.append($0) },
                    onOpenLocal: { model.showingFileImporter = true },
                    onConnect: { model.showingConnectSheet = true }
                )
                .navigationDestination(for: IOSDestination.self) { dest in
                    destinationView(dest, push: { model.libraryPath.append($0) })
                }
            }
            .tabItem {
                Label("片库", systemImage: model.selectedTab == .libraries ? "rectangle.stack.fill" : "rectangle.stack")
            }
            .tag(IOSTab.libraries)

            NavigationStack(path: $model.searchPath) {
                IOSSearchView(
                    store: store,
                    onNavigate: { model.searchPath.append($0) },
                    onPlay: { play($0) }
                )
                .navigationDestination(for: IOSDestination.self) { dest in
                    destinationView(dest, push: { model.searchPath.append($0) })
                }
            }
            .tabItem {
                Label("搜索", systemImage: "magnifyingglass")
            }
            .tag(IOSTab.search)

            NavigationStack(path: $model.settingsPath) {
                IOSSettingsView(
                    store: store,
                    player: player,
                    onOpenLocal: { model.showingFileImporter = true },
                    onOpenYearReview: { model.settingsPath.append(.yearReview) }
                )
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Circle()
                            .fill(connectionStatusColor)
                            .frame(width: 6, height: 6)
                            .accessibilityLabel(store.connected ? "已连接" : "未连接")
                    }
                }
                .navigationDestination(for: IOSDestination.self) { dest in
                    destinationView(dest, push: { model.settingsPath.append($0) })
                }
            }
            .tabItem {
                Label("设置", systemImage: model.selectedTab == .settings ? "gearshape.fill" : "gearshape")
            }
            .tag(IOSTab.settings)
        }
    }

    // MARK: - Regular iPad Split Shell

    private var regularSplitShell: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image("BrandMark")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 20, height: 20)
                        .accessibilityHidden(true)
                    Text("Vesper")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Cinema.text)
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 10)

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 4) {
                            sidebarButton(.home, title: "首页", icon: "house", selectedIcon: "house.fill")
                            sidebarButton(.favorites, title: "收藏", icon: "heart", selectedIcon: "heart.fill")
                            sidebarButton(.search, title: "搜索", icon: "magnifyingglass")
                        }

                        if !store.libraries.isEmpty || !store.collections.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("媒体库")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Cinema.muted)
                                    .padding(.horizontal, 12)
                                    .padding(.bottom, 2)

                                ForEach(store.libraries) { library in
                                    sidebarButton(
                                        .library(id: library.id, name: library.name),
                                        title: library.name,
                                        icon: LibraryIconResolver.symbol(for: library)
                                    )
                                }
                                if !store.collections.isEmpty {
                                    sidebarButton(.collections, title: "合集", icon: "square.stack.3d.up")
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            sidebarButton(.yearReview, title: "年度回顾", icon: "sparkles.rectangle.stack")
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .overlayVerticalScrollBar()
                }

                Divider().overlay(Cinema.sidebarDivider)

                Button {
                    model.splitPath.removeAll()
                    model.sidebarSelection = .settings
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: model.sidebarSelection == .settings ? "gearshape.fill" : "gearshape")
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(model.sidebarSelection == .settings ? Cinema.text : Cinema.secondary)
                            .frame(width: 20)
                        Text("设置")
                            .font(.system(size: 14, weight: model.sidebarSelection == .settings ? .semibold : .regular))
                            .foregroundStyle(Cinema.text)
                        Spacer()
                        Circle()
                            .fill(connectionStatusColor)
                            .frame(width: 6, height: 6)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(
                        model.sidebarSelection == .settings ? Cinema.tonalFillHover : Color.clear,
                        in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityLabel("设置")
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .background(Cinema.sidebar.ignoresSafeArea())
            .navigationBarHidden(true)
        } detail: {
            NavigationStack(path: $model.splitPath) {
                splitRootContent
                    .navigationDestination(for: IOSDestination.self) { dest in
                        destinationView(dest, push: { model.splitPath.append($0) })
                    }
            }
        }
    }

    private func sidebarButton(
        _ item: IOSSidebarSelection,
        title: String,
        icon: String,
        selectedIcon: String? = nil
    ) -> some View {
        let active = model.sidebarSelection == item
        return Button {
            model.splitPath.removeAll()
            model.sidebarSelection = item
        } label: {
            HStack(spacing: 10) {
                Image(systemName: active ? (selectedIcon ?? icon) : icon)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(active ? Cinema.text : Cinema.secondary)
                    .frame(width: 20)
                Text(title)
                    .font(.system(size: 14, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? Cinema.text : Cinema.ink(0.76))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(
                active ? Cinema.tonalFillHover : Color.clear,
                in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(title)
    }

    @ViewBuilder
    private var splitRootContent: some View {
        switch model.sidebarSelection {
        case .home:
            IOSHomeView(
                store: store,
                isPlaybackActive: player.isPresented || (player.title != nil && !player.paused),
                showCompactShortcuts: false,
                onNavigate: { model.splitPath.append($0) },
                onPlay: { play($0) },
                onConnect: { model.showingConnectSheet = true },
                onAmbientImage: { img, key in ambient.update(from: img, key: key) },
                onAmbientItem: { item in ambient.update(for: item, client: store.client, wide: true) }
            )
        case .favorites:
            IOSFavoritesView(
                store: store,
                refreshID: model.refreshID,
                onNavigate: { model.splitPath.append($0) },
                onPlay: { play($0) },
                onConnect: { model.showingConnectSheet = true }
            )
        case .library(let id, let name):
            IOSCatalogView(
                store: store,
                route: .library(id, name),
                refreshID: model.refreshID,
                onNavigate: { model.splitPath.append($0) },
                onPlay: { play($0) },
                onConnect: { model.showingConnectSheet = true }
            )
            .id(id)
        case .collections:
            IOSCatalogView(
                store: store,
                route: .collections,
                refreshID: model.refreshID,
                onNavigate: { model.splitPath.append($0) },
                onPlay: { play($0) },
                onConnect: { model.showingConnectSheet = true }
            )
        case .search:
            IOSSearchView(
                store: store,
                onNavigate: { model.splitPath.append($0) },
                onPlay: { play($0) }
            )
        case .yearReview:
            IOSYearReviewView(
                store: store,
                onNavigate: { model.splitPath.append($0) }
            )
        case .settings:
            IOSSettingsView(
                store: store,
                player: player,
                onOpenLocal: { model.showingFileImporter = true },
                onOpenYearReview: { model.sidebarSelection = .yearReview }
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
                refreshToken: model.refreshID,
                onPlay: { target, sourceID, restart in
                    play(target, sourceID: sourceID, restart: restart)
                },
                onNavigate: push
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
                refreshID: model.refreshID,
                onNavigate: push,
                onPlay: { play($0) },
                onConnect: { model.showingConnectSheet = true }
            )
        case .favorites:
            IOSFavoritesView(
                store: store,
                refreshID: model.refreshID,
                onNavigate: push,
                onPlay: { play($0) },
                onConnect: { model.showingConnectSheet = true }
            )
        case .collections:
            IOSCatalogView(
                store: store,
                route: .collections,
                refreshID: model.refreshID,
                onNavigate: push,
                onPlay: { play($0) },
                onConnect: { model.showingConnectSheet = true }
            )
        case .collection(let id, let name):
            IOSCatalogView(
                store: store,
                route: .collection(id, name),
                refreshID: model.refreshID,
                onNavigate: push,
                onPlay: { play($0) },
                onConnect: { model.showingConnectSheet = true }
            )
        case .discover(let facet):
            IOSCatalogView(
                store: store,
                route: .discover(facet),
                refreshID: model.refreshID,
                onNavigate: push,
                onPlay: { play($0) },
                onConnect: { model.showingConnectSheet = true }
            )
        case .yearReview:
            IOSYearReviewView(store: store, onNavigate: push)
        }
    }

    // MARK: - Onboarding & Pending Restore

    private var pendingRestoreView: some View {
        VStack(spacing: 14) {
            ProgressView()
                .tint(Cinema.text)
            Text("正在连接 \(store.session?.serverName ?? "Jellyfin")…")
                .font(.system(size: 13))
                .foregroundStyle(Cinema.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var onboardingView: some View {
        VStack(spacing: 20) {
            Image("BrandMark")
                .resizable()
                .scaledToFit()
                .frame(width: 72, height: 72)
                .accessibilityHidden(true)

            Text("连接你的私人影院")
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(Cinema.text)
                .multilineTextAlignment(.center)

            VStack(spacing: 12) {
                Button("连接 Jellyfin") {
                    model.showingConnectSheet = true
                }
                .buttonStyle(CinemaButtonStyle(primary: true))

                HStack(spacing: 10) {
                    Button("体验预览片库") {
                        store.setDemo(true)
                    }
                    .buttonStyle(CinemaButtonStyle())

                    Button("打开本地视频") {
                        model.showingFileImporter = true
                    }
                    .buttonStyle(CinemaButtonStyle())
                }
            }
            .padding(.top, 6)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RadialGradient(
                colors: [Cinema.raised.opacity(0.65), Cinema.background],
                center: .center,
                startRadius: 0,
                endRadius: 420
            )
            .ignoresSafeArea()
        )
    }

    private func play(_ item: JellyfinItem, sourceID: String? = nil, restart: Bool = false) {
        Task {
            _ = await player.open(item, store: store, sourceID: sourceID, restart: restart)
        }
    }
}
#endif

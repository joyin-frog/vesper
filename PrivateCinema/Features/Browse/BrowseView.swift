#if os(macOS)
import SwiftUI

struct BrowseView: View {
    @ObservedObject var store: VesperStore
    let player: PlaybackSession
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.colorScheme) var colorScheme
    @StateObject var navigation = BrowseNavigation()
    @StateObject var ambient = AmbientStageModel()

    var isFullBleedRoute: Bool {
        switch navigation.route {
        case .home, .detail: true
        case .search, .favorites, .library, .collections, .collection, .discover, .person, .yearReview, .settings: false
        }
    }

    var isDetailRoute: Bool {
        if case .detail = navigation.route { return true }
        return false
    }

    var showToolbarTitle: Bool {
        if navigation.toolbarFrosted { return true }
        switch navigation.route {
        case .person, .search, .collection, .discover:
            return true
        case .home, .detail, .library, .favorites, .collections, .settings, .yearReview:
            return false
        }
    }

    var showMiniPlayer: Bool {
        player.title != nil && !player.isPresented && !navigation.catalogSelecting && !(player.ended && player.next == nil)
    }

    var body: some View {
        GeometryReader { geometry in
            let sidebarWidth = Cinema.sidebarWidth(for: geometry.size.width)
            ZStack {
                WindowChromeConfigurator(
                    syncTrigger: player.isPresented,
                    hideTrafficLights: player.isPresented && !navigation.playerControlsVisible,
                    appearanceMode: store.appearanceMode
                )
                .frame(width: 0, height: 0)

                Cinema.background
                    .ignoresSafeArea()

                if !player.isPresented {
                    AmbientGlowLayer(
                        tint: ambient.tint,
                        intensity: isDetailRoute ? 1.0 : 0.28,
                        artwork: isDetailRoute ? ambient.artwork : nil,
                        style: isDetailRoute ? .fullImmersion : .subtleTop
                    )
                }

                HStack(spacing: 0) {
                    if navigation.sidebarVisible {
                        sidebar
                            .frame(width: sidebarWidth)
                            .transition(reduceMotion ? .identity : .move(edge: .leading).combined(with: .opacity))
                    }

                    ZStack(alignment: .top) {
                        page
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .onPreferenceChange(BrowseScrollOffsetKey.self) { offset in
                                let shouldFrost = offset > 28
                                if navigation.toolbarFrosted != shouldFrost {
                                    navigation.toolbarFrosted = shouldFrost
                                }
                            }

                        toolbar
                    }
                    .overlay(alignment: .bottom) {
                        if showMiniPlayer {
                            MiniPlayer(player: player, client: store.client)
                                .padding(.bottom, 18)
                                .padding(.horizontal, 16)
                                .transition(reduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .clipped()
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: navigation.sidebarVisible)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: showMiniPlayer)

                // Full-window integrated Cinema Player (kept full-size behind Browse when minimized so CAMetalLayer never collapses)
                if player.title != nil {
                    PlayerView(
                        player: player,
                        store: store,
                        onOSDVisibilityChanged: { visible in
                            if navigation.playerControlsVisible != visible {
                                navigation.playerControlsVisible = visible
                            }
                        }
                    )
                    .environment(\.colorScheme, .dark)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .opacity(player.isPresented ? 1 : 0)
                        .allowsHitTesting(player.isPresented)
                        .zIndex(player.isPresented ? 40 : -1)
                        .transition(reduceMotion ? .identity : .opacity)
                }

                // Spotlight Command Search Overlay (⌘K)
                if navigation.searchOpen && !player.isPresented {
                    CommandSearchOverlay(
                        store: store,
                        dismiss: { navigation.searchOpen = false },
                        select: { item in
                            navigation.searchOpen = false
                            show(item)
                        }
                    )
                    .zIndex(50)
                    .transition(reduceMotion ? .identity : .opacity)
                }
            }
            .ignoresSafeArea(.all, edges: .top)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: player.isPresented)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: navigation.searchOpen)
            .foregroundStyle(Cinema.text)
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
                   NSApp.isActive,
                   !player.isPresented,
                   player.title == nil || player.paused,
                   await store.syncIfStale(minInterval: 300) {
                    navigation.refreshID = UUID()
                }
            }
        }
        .onChange(of: navigation.route) { _, newRoute in
            navigation.toolbarFrosted = false
            navigation.catalogSelecting = false
            switch newRoute {
            case .detail(let item):
                ambient.update(for: item, client: store.client, wide: true)
            case .home:
                break
            case .search, .favorites, .library, .collections, .collection, .discover, .person, .yearReview, .settings:
                ambient.reset()
            }
        }
        .onChange(of: store.session) { oldSession, newSession in
            if oldSession?.serverID != newSession?.serverID || oldSession?.userID != newSession?.userID {
                navigation.reset()
                ambient.reset()
            }
        }
        .onChange(of: player.sessionFinishedToken) { _, _ in
            if store.connected {
                Task {
                    await store.reload()
                    navigation.refreshID = UUID()
                }
            }
        }
        .onChange(of: player.paused) { _, _ in
            store.setBackgroundWarmingPaused(player.title != nil && !player.paused)
        }
        .onChange(of: player.title) { _, _ in
            store.setBackgroundWarmingPaused(player.title != nil && !player.paused)
        }
        .sheet(isPresented: $navigation.connecting) {
            ConnectionView(store: store)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { _ in
            navigation.isFullScreen = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in
            navigation.isFullScreen = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { _ in
            navigation.isFullScreen = false
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in
            navigation.isFullScreen = false
        }
        .onReceive(NotificationCenter.default.publisher(for: .vesperOpenSettings)) { _ in
            navigation.searchOpen = false
            if player.isPresented {
                player.minimize()
            }
            navigation.go(.settings)
        }
        .onReceive(NotificationCenter.default.publisher(for: .vesperRefreshLibrary)) { _ in
            guard !player.isPresented else { return }
            Task {
                if store.showingOfflineCache && !store.connected {
                    await store.restore()
                } else {
                    await store.reload(forceIndexSync: true)
                }
                navigation.refreshID = UUID()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .vesperToggleSidebar)) { _ in
            guard !player.isPresented else { return }
            navigation.sidebarVisible.toggle()
        }
        .onReceive(NotificationCenter.default.publisher(for: .vesperOpenSearch)) { _ in
            guard !player.isPresented else { return }
            navigation.searchOpen = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .vesperNavigateBack)) { _ in
            guard !player.isPresented, navigation.canGoBack else { return }
            navigation.move(-1)
        }
        .onReceive(NotificationCenter.default.publisher(for: .vesperNavigateForward)) { _ in
            guard !player.isPresented, navigation.canGoForward else { return }
            navigation.move(1)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
                  !player.isPresented,
                  player.title == nil || player.paused,
                  store.connected,
                  !store.demo else { return }
            Task {
                if await store.syncIfStale(minInterval: 30) {
                    navigation.refreshID = UUID()
                }
            }
        }
        .onAppear {
            navigation.isFullScreen = NSApp.keyWindow?.styleMask.contains(.fullScreen) == true
        }
        .alert("Vesper", isPresented: Binding(get: { store.alert != nil }, set: {
            if !$0 {
                store.alert = nil
                player.dismissCompatibleRetry()
            }
        })) {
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
    }

    var toolbarOverHero: Bool {
        isFullBleedRoute && !navigation.toolbarFrosted && (store.demo || store.connected || store.showingOfflineCache || store.hasCachedHomeContent)
    }

    var toolbar: some View {
        let leadingPad: CGFloat = (!navigation.sidebarVisible && !navigation.isFullScreen) ? 92 : 20
        let overHero = toolbarOverHero
        return HStack(spacing: 8) {
            toolbarIcon("sidebar.left", label: "显示或隐藏侧栏 (⌃⌘S)", overHero: overHero) {
                guard !player.isPresented else { return }
                navigation.sidebarVisible.toggle()
            }

            HStack(spacing: 2) {
                toolbarIcon("chevron.left", label: "后退 (⌘[)", overHero: overHero) {
                    guard !player.isPresented else { return }
                    navigation.move(-1)
                }
                .disabled(!navigation.canGoBack)
                .opacity(navigation.canGoBack ? 1 : 0.30)
                toolbarIcon("chevron.right", label: "前进 (⌘])", overHero: overHero) {
                    guard !player.isPresented else { return }
                    navigation.move(1)
                }
                .disabled(!navigation.canGoForward)
                .opacity(navigation.canGoForward ? 1 : 0.30)
            }

            Text(navigation.route.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(overHero ? Color.white : Cinema.text)
                .lineLimit(1)
                .padding(.leading, 4)
                .opacity(showToolbarTitle ? 1 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: showToolbarTitle)

            WindowDragArea()
                .frame(minWidth: 40, maxWidth: .infinity, minHeight: 36, maxHeight: 36)

            toolbarIcon("magnifyingglass", label: "搜索 (⌘K)", overHero: overHero) {
                guard !player.isPresented else { return }
                navigation.searchOpen = true
            }

            toolbarIcon("folder", label: "打开本地文件 (⌘O)", overHero: overHero, action: openLocal)
        }
        .padding(.leading, leadingPad)
        .padding(.trailing, 20)
        .frame(height: Cinema.toolbarHeight)
        .background {
            ZStack {
                if navigation.toolbarFrosted {
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .overlay(Cinema.toolbarFrosted)
                        .overlay(alignment: .bottom) {
                            Rectangle()
                                .fill(Cinema.sidebarDivider)
                                .frame(height: 1)
                        }
                } else if overHero {
                    LinearGradient(
                        colors: [Color.black.opacity(0.32), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                } else {
                    Color.clear
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: navigation.toolbarFrosted)
        }
    }

    var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Flush 52pt header locking traffic lights, Vesper mark, right toolbar, and player topBar on the exact 26pt axis.
            // In fullscreen (no traffic lights), BrandMark + Vesper smoothly left-aligns with nav items below.
            ZStack {
                WindowDragArea()
                HStack(spacing: 7) {
                    if !navigation.isFullScreen {
                        Spacer(minLength: 74)
                    }
                    Image("BrandMark")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 17, height: 17)
                        .accessibilityHidden(true)
                    Text("Vesper")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Cinema.text.opacity(0.92))
                    if navigation.isFullScreen {
                        Spacer(minLength: 0)
                    }
                }
                .padding(.leading, navigation.isFullScreen ? 18 : 14)
                .padding(.trailing, 16)
            }
            .frame(height: Cinema.toolbarHeight)

            // Clean monochrome navigation list without redundant section labels
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        navRow(.home, "house", selectedIcon: "house.fill")
                        navRow(.favorites, "heart", selectedIcon: "heart.fill")
                    }

                    if !store.libraries.isEmpty || !store.collections.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("媒体库")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Cinema.ink(0.38))
                                .padding(.horizontal, 10)
                                .padding(.top, 2)
                                .padding(.bottom, 3)

                            ForEach(store.libraries) { library in
                                navRow(.library(library.id, library.name), LibraryIconResolver.symbol(for: library))
                            }
                            if !store.collections.isEmpty {
                                navRow(.collections, "square.stack.3d.up")
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 2)
                .overlayVerticalScrollBar()
            }

            Spacer(minLength: 0)

            // Single unified settings footer with quiet 6pt connection dot (eliminates duplicate Settings + hostname noise)
            SidebarSettingsFooter(
                selected: navigation.route == .settings,
                statusColor: connectionStatusColor,
                tooltip: store.credentialNotice ?? (store.connected ? (store.session?.serverName ?? "已连接") : "未连接")
            ) {
                if store.session == nil && !store.demo {
                    navigation.connecting = true
                } else {
                    navigation.go(.settings)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 12)
        }
        .background {
            ZStack {
                Cinema.sidebar.opacity(0.88)
                Rectangle().fill(.ultraThinMaterial.opacity(0.32))
            }
            .ignoresSafeArea()
        }
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Cinema.sidebarDivider)
                .frame(width: 1)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
    }

    var connectionStatusColor: Color {
        if store.demo { return Cinema.secondary }
        if store.connected {
            return store.credentialNotice == nil ? Cinema.online : Cinema.amber
        }
        if store.showingOfflineCache { return Cinema.amber }
        return Cinema.muted
    }

    func navRow(_ route: BrowseRoute, _ icon: String, selectedIcon: String? = nil) -> some View {
        let selected = navigation.route == route
        return Button {
            navigation.go(route)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: selected ? (selectedIcon ?? icon) : icon)
                    .font(.system(size: 13, weight: .regular))
                    .frame(width: 18)
                    .foregroundStyle(selected ? Cinema.text : Cinema.ink(0.60))
                Text(route.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Cinema.text : Cinema.ink(0.68))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 33)
            .background(selected ? Cinema.tonalFillHover : .clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder var page: some View {
        switch navigation.route {
        case .home:
            if store.demo || store.connected || store.showingOfflineCache || store.hasCachedHomeContent {
                HomePage(
                    store: store,
                    carousel: navigation.carousel,
                    ambientTint: ambient.tint,
                    isPlaybackActive: player.isPresented || (player.title != nil && !player.paused),
                    show: show,
                    play: { play($0) },
                    openLibrary: { id, name in
                        navigation.go(.library(id, name))
                    },
                    openYearReview: {
                        navigation.go(.yearReview)
                    },
                    onAmbientImage: { image, key in
                        ambient.update(from: image, key: key)
                    },
                    onAmbientItem: { item in
                        ambient.update(for: item, client: store.client, wide: true)
                    }
                )
            } else if store.hasPendingSessionRestore {
                VStack(spacing: 14) {
                    ProgressView()
                        .controlSize(.regular)
                        .tint(Cinema.text)
                    Text("正在连接 \(store.session?.serverName ?? "Jellyfin")…")
                        .font(.system(size: 13))
                        .foregroundStyle(Cinema.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 18) {
                    Image("BrandMark")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 72, height: 72)
                        .accessibilityHidden(true)
                    Text("连接你的私人影院")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(Cinema.text)
                    HStack(spacing: 10) {
                        Button("连接 Jellyfin") { navigation.connecting = true }
                            .buttonStyle(CinemaButtonStyle(primary: true))
                        Button("看预览片库") { store.setDemo(true) }
                            .buttonStyle(CinemaButtonStyle())
                        Button("打开本地文件", action: openLocal)
                            .buttonStyle(CinemaButtonStyle())
                    }
                    .padding(.top, 4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RadialGradient(
                        colors: [Cinema.raised.opacity(0.7), Cinema.background],
                        center: .center,
                        startRadius: 0,
                        endRadius: 480
                    )
                )
            }
        case .search, .favorites, .library, .collections, .collection, .discover:
            CatalogPage(
                store: store,
                route: navigation.route,
                refreshID: navigation.refreshID,
                model: navigation.catalog(for: navigation.route, store: store),
                show: show,
                play: { play($0) },
                onOpenCollection: { item in
                    navigation.go(.collection(item.id, item.name))
                },
                onSelectingChanged: { selecting in
                    if navigation.catalogSelecting != selecting {
                        navigation.catalogSelecting = selecting
                    }
                },
                onReconnect: { navigation.connecting = true }
            )
            .id(navigation.route)
        case .detail(let item):
            DetailPage(
                store: store,
                initial: item,
                refreshToken: navigation.refreshID,
                ambientTint: ambient.tint,
                play: { play($0, source: $1, restart: $2) },
                show: show,
                showPerson: { person in navigation.go(.person(person)) },
                showDiscover: { facet in navigation.go(.discover(facet)) },
                onAmbientImage: { image, key in
                    ambient.update(from: image, key: key)
                }
            )
            .id(item.id)
        case .person(let person):
            PersonPage(
                store: store,
                person: person,
                refreshToken: navigation.refreshID,
                show: show,
                play: { play($0) },
                onReconnect: { navigation.connecting = true }
            )
            .id(person.id)
        case .yearReview:
            YearReviewPage(
                store: store,
                show: show,
                onReconnect: { navigation.connecting = true }
            )
        case .settings:
            VesperSettings(store: store, player: player, openYearReview: {
                navigation.go(.yearReview)
            })
        }
    }

    func toolbarIcon(_ symbol: String, label: String, overHero: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(overHero ? Color.white.opacity(0.90) : Cinema.ink(0.80))
                .frame(width: 30, height: 30)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(label)
        .help(label)
    }

}

private struct SidebarSettingsFooter: View {
    let selected: Bool
    let statusColor: Color
    let tooltip: String
    let action: () -> Void

    @StateObject private var hover = HoverState()

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "gearshape")
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Cinema.text : Cinema.secondary)
                    .frame(width: 18)

                Text("设置")
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Cinema.text : Cinema.ink(0.82))

                Spacer(minLength: 0)

                Circle()
                    .fill(statusColor)
                    .frame(width: 6, height: 6)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                selected ? Cinema.ink(0.08) : (hover.active ? Cinema.ink(0.05) : Color.clear),
                in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hover.active = $0 }
        .help(tooltip)
    }
}
#endif

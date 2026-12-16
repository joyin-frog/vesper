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

    var showToolbarTitle: Bool {
        navigation.toolbarFrosted || !isFullBleedRoute
    }

    var showMiniPlayer: Bool {
        player.title != nil && !player.isPresented && !navigation.catalogSelecting
    }

    var body: some View {
        GeometryReader { geometry in
            let sidebarWidth = Cinema.sidebarWidth(for: geometry.size.width)
            ZStack {
                WindowChromeConfigurator(
                    trafficLightLeading: 20,
                    trafficLightCenterY: 26,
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
                        intensity: isFullBleedRoute ? 1.0 : 0.35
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

                        if showMiniPlayer {
                            MiniPlayer(player: player, client: store.client)
                                .padding(.bottom, 18)
                                .padding(.horizontal, 16)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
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

                // "今晚看什么" Random Blind-Box Picker Overlay
                if navigation.tonightPickerOpen && !player.isPresented {
                    TonightPickerOverlay(
                        store: store,
                        dismiss: { navigation.tonightPickerOpen = false },
                        select: { item in
                            navigation.tonightPickerOpen = false
                            show(item)
                        },
                        play: { item in
                            navigation.tonightPickerOpen = false
                            play(item)
                        }
                    )
                    .zIndex(50)
                    .transition(reduceMotion ? .identity : .opacity)
                }
            }
            .ignoresSafeArea(.all, edges: .top)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: player.isPresented)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: navigation.searchOpen)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: navigation.tonightPickerOpen)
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
            while !Task.isCancelled, let client = store.client, let session = store.session {
                await player.retryPending(client: client, session: session)
                try? await Task.sleep(for: .seconds(30))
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
            navigation.tonightPickerOpen = false
            if player.isPresented {
                player.minimize()
            }
            navigation.go(.settings)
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
            .keyboardShortcut("s", modifiers: [.control, .command])

            HStack(spacing: 2) {
                toolbarIcon("chevron.left", label: "后退 (⌘[)", overHero: overHero) {
                    guard !player.isPresented else { return }
                    navigation.move(-1)
                }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!navigation.canGoBack)
                .opacity(navigation.canGoBack ? 1 : 0.30)
                toolbarIcon("chevron.right", label: "前进 (⌘])", overHero: overHero) {
                    guard !player.isPresented else { return }
                    navigation.move(1)
                }
                .keyboardShortcut("]", modifiers: .command)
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

            Button {
                guard !player.isPresented else { return }
                navigation.tonightPickerOpen = false
                navigation.searchOpen = true
            } label: {
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12, weight: .semibold))
                        Text("搜索…")
                            .font(.system(size: 12, weight: .regular))
                    }
                    .foregroundStyle(overHero ? Color.white.opacity(0.84) : Cinema.secondary)

                    Spacer(minLength: 4)

                    Text("⌘K")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(overHero ? Color.white.opacity(0.60) : Cinema.muted)
                }
                .padding(.horizontal, 12)
                .frame(width: 210, height: 30, alignment: .leading)
                .background(.ultraThinMaterial, in: Capsule())
                .background(
                    (overHero ? Color.black.opacity(0.30) : Cinema.capsule.opacity(0.82)),
                    in: Capsule()
                )
                .overlay {
                    Capsule()
                        .strokeBorder(
                            overHero ? Color.white.opacity(0.18) : Cinema.specularHighlight,
                            lineWidth: 0.75
                        )
                        .allowsHitTesting(false)
                }
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .keyboardShortcut("k", modifiers: .command)
            .accessibilityLabel("搜索媒体")

            toolbarIcon("folder", label: "打开本地文件 (⌘O)", overHero: overHero, action: openLocal)
        }
        .background {
            Button {
                guard !player.isPresented else { return }
                Task {
                    if store.showingOfflineCache && !store.connected {
                        await store.restore()
                    } else {
                        await store.reload()
                    }
                    navigation.refreshID = UUID()
                }
            } label: {
                EmptyView()
            }
            .keyboardShortcut("r", modifiers: .command)
            .frame(width: 0, height: 0)
            .opacity(0)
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

            // Clean monochrome navigation list
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 3) {
                        navRow(.home, "house")
                    }

                    if !store.libraries.isEmpty || !store.collections.isEmpty {
                        navGroup("媒体库") {
                            ForEach(store.libraries) { library in
                                navRow(.library(library.id, library.name), libraryIcon(for: library))
                            }
                            if !store.collections.isEmpty {
                                navRow(.collections, "square.stack.3d.up")
                            }
                        }
                    }

                    navGroup("我的") {
                        navRow(.favorites, "heart")
                        navRow(.settings, "gearshape")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 2)
                .overlayVerticalScrollBar()
            }

            Spacer(minLength: 0)

            // Bottom account & server capsule
            let settingsSelected = navigation.route == .settings
            Button {
                if store.session == nil && !store.demo {
                    navigation.connecting = true
                } else {
                    navigation.go(.settings)
                }
            } label: {
                HStack(spacing: 10) {
                    ZStack(alignment: .bottomTrailing) {
                        Circle()
                            .fill(Cinema.ink(0.12))
                            .frame(width: 28, height: 28)
                            .overlay {
                                if let initial = accountInitial {
                                    Text(initial)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(Cinema.text)
                                } else {
                                    Image(systemName: "server.rack")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(Cinema.text.opacity(0.85))
                                }
                            }

                        Circle()
                            .fill(connectionStatusColor)
                            .frame(width: 7, height: 7)
                            .overlay {
                                Circle().stroke(Cinema.sidebar, lineWidth: 1.5)
                            }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.demo ? "预览片库" : (store.session?.serverName ?? "连接 Jellyfin"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Cinema.text)
                            .lineLimit(1)
                        Text(serverSubtitle)
                            .font(.system(size: 11))
                            .foregroundStyle((store.credentialNotice == nil && !store.showingOfflineCache) || store.demo ? Cinema.secondary : Cinema.amber)
                            .lineLimit(1)
                            .help(store.credentialNotice ?? "")
                    }

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(settingsSelected ? Cinema.text : Cinema.muted)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .modifier(TonalPanel(radius: Cinema.sidebarCardRadius, color: settingsSelected ? Cinema.tonalFillHover : Cinema.tonalFill))
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .padding(.horizontal, 12)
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

    var accountInitial: String? {
        if store.demo { return "V" }
        guard let name = store.session?.userName.trimmingCharacters(in: .whitespacesAndNewlines),
              let first = name.first else { return nil }
        return String(first).uppercased()
    }

    var connectionStatusColor: Color {
        if store.demo { return Cinema.secondary }
        if store.connected {
            return store.credentialNotice == nil ? Cinema.online : Cinema.amber
        }
        if store.showingOfflineCache { return Cinema.amber }
        return Cinema.muted
    }

    var serverSubtitle: String {
        if store.demo { return "设计预览" }
        if store.connected {
            if store.credentialNotice != nil { return "仅本次登录" }
            if let user = store.session?.userName, !user.isEmpty { return "\(user) · 已连接" }
            return "已连接"
        }
        if store.showingOfflineCache {
            if let user = store.session?.userName, !user.isEmpty { return "\(user) · 离线缓存" }
            return "离线缓存"
        }
        return store.session == nil ? "未连接" : "离线"
    }

    func libraryIcon(for library: JellyfinItem) -> String {
        switch library.collectionType?.lowercased() {
        case "tvshows": "tv"
        case "boxsets": "square.stack.3d.up"
        default: "film"
        }
    }

    func navGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Cinema.muted)
                .padding(.leading, 10)
                .padding(.bottom, 2)
            content()
        }
    }

    func navRow(_ route: BrowseRoute, _ icon: String) -> some View {
        let selected = navigation.route == route
        return Button {
            navigation.go(route)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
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
                    Text("使用 Jellyfin 账户访问媒体库，或直接打开本地影片。")
                        .font(.system(size: 14))
                        .foregroundStyle(Cinema.secondary)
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
                refreshToken: player.sessionFinishedToken,
                play: { play($0, source: $1, restart: $2) },
                show: show,
                showPerson: { person in navigation.go(.person(person)) },
                showDiscover: { facet in navigation.go(.discover(facet)) }
            )
            .id(item.id)
        case .person(let person):
            PersonPage(
                store: store,
                person: person,
                refreshToken: player.sessionFinishedToken,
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
                .foregroundStyle(overHero ? Color.white.opacity(0.92) : Cinema.ink(0.84))
                .frame(width: 30, height: 30)
                .background {
                    if overHero {
                        Circle()
                            .fill(.ultraThinMaterial)
                            .overlay(Circle().fill(Color.black.opacity(0.28)))
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75))
                    } else {
                        Circle()
                            .fill(Cinema.ink(navigation.toolbarFrosted ? 0.06 : 0.08))
                    }
                }
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(label)
        .help(label)
    }

}

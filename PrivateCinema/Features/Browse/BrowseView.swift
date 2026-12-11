import SwiftUI

struct BrowseView: View {
    @ObservedObject var store: VesperStore
    let player: PlaybackSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var navigation = BrowseNavigation()
    @StateObject private var ambient = AmbientStageModel()

    private var isFullBleedRoute: Bool {
        switch navigation.route {
        case .home, .detail: true
        case .search, .favorites, .library, .collections, .collection, .person, .settings: false
        }
    }

    private var showToolbarTitle: Bool {
        navigation.toolbarFrosted || !isFullBleedRoute
    }

    private var showMiniPlayer: Bool {
        player.title != nil && !player.isPresented && !navigation.catalogSelecting
    }

    var body: some View {
        GeometryReader { geometry in
            let sidebarWidth = Cinema.sidebarWidth(for: geometry.size.width)
            ZStack {
                WindowChromeConfigurator(
                    trafficLightLeading: 20,
                    trafficLightCenterY: 26,
                    syncTrigger: player.isPresented
                )
                .frame(width: 0, height: 0)

                (store.useVibrancy ? Cinema.sidebar : Cinema.background)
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
                    PlayerView(player: player, store: store)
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
            case .search, .favorites, .library, .collections, .collection, .person, .settings:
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

    private var toolbar: some View {
        let leadingPad: CGFloat = (!navigation.sidebarVisible && !navigation.isFullScreen) ? 92 : 20
        return HStack(spacing: 8) {
            toolbarIcon("sidebar.left", label: "显示或隐藏侧栏 (⌃⌘S)") {
                guard !player.isPresented else { return }
                navigation.sidebarVisible.toggle()
            }
            .keyboardShortcut("s", modifiers: [.control, .command])

            HStack(spacing: 2) {
                toolbarIcon("chevron.left", label: "后退 (⌘[)") {
                    guard !player.isPresented else { return }
                    navigation.move(-1)
                }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!navigation.canGoBack)
                .opacity(navigation.canGoBack ? 1 : 0.30)
                toolbarIcon("chevron.right", label: "前进 (⌘])") {
                    guard !player.isPresented else { return }
                    navigation.move(1)
                }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!navigation.canGoForward)
                .opacity(navigation.canGoForward ? 1 : 0.30)
            }

            Text(navigation.route.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Cinema.text)
                .lineLimit(1)
                .padding(.leading, 4)
                .opacity(showToolbarTitle ? 1 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: showToolbarTitle)

            WindowDragArea()
                .frame(minWidth: 40, maxWidth: .infinity, minHeight: 36, maxHeight: 36)

            Button {
                guard !player.isPresented else { return }
                navigation.searchOpen = true
            } label: {
                HStack(spacing: 12) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12, weight: .semibold))
                        Text("搜索片名、演职员…")
                            .font(.system(size: 12, weight: .regular))
                    }
                    .foregroundStyle(Cinema.secondary)

                    Text("⌘K")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.48))
                }
                .padding(.horizontal, 12)
                .frame(minWidth: 204, minHeight: 32, alignment: .leading)
                .background(.ultraThinMaterial, in: Capsule())
                .background(Cinema.capsule.opacity(0.68), in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(Cinema.specularHighlight, lineWidth: 0.75)
                        .allowsHitTesting(false)
                }
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .keyboardShortcut("k", modifiers: .command)
            .accessibilityLabel("搜索媒体")

            toolbarIcon("folder", label: "打开本地文件 (⌘O)", action: openLocal)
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
                                .fill(Color.white.opacity(0.06))
                                .frame(height: 1)
                        }
                } else {
                    LinearGradient(
                        colors: [Cinema.background.opacity(0.55), Cinema.background.opacity(0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: navigation.toolbarFrosted)
        }
    }

    private var sidebar: some View {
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
                            if !store.collections.isEmpty || store.connected || store.showingOfflineCache {
                                navRow(.collections, "square.stack.3d.up")
                            }
                        }
                    }

                    navGroup("我的") {
                        navRow(.favorites, "heart")
                        if store.libraries.isEmpty && store.collections.isEmpty {
                            navRow(.collections, "square.stack.3d.up")
                        }
                        navRow(.settings, "gearshape")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 2)
            }
            .scrollIndicators(.hidden)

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
                            .fill(Color.white.opacity(0.14))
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
                Cinema.sidebar
                if store.useVibrancy {
                    Rectangle().fill(.ultraThinMaterial.opacity(0.22))
                }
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

    private var accountInitial: String? {
        if store.demo { return "V" }
        guard let name = store.session?.userName.trimmingCharacters(in: .whitespacesAndNewlines),
              let first = name.first else { return nil }
        return String(first).uppercased()
    }

    private var connectionStatusColor: Color {
        if store.demo { return Color.white.opacity(0.65) }
        if store.connected {
            return store.credentialNotice == nil ? Cinema.online : Cinema.amber
        }
        if store.showingOfflineCache { return Cinema.amber }
        return Cinema.muted
    }

    private var serverSubtitle: String {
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

    private func libraryIcon(for library: JellyfinItem) -> String {
        switch library.collectionType?.lowercased() {
        case "tvshows": "tv"
        case "boxsets": "square.stack.3d.up"
        default: "film"
        }
    }

    private func navGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Cinema.muted)
                .padding(.leading, 10)
                .padding(.bottom, 2)
            content()
        }
    }

    private func navRow(_ route: BrowseRoute, _ icon: String) -> some View {
        let selected = navigation.route == route
        return Button {
            navigation.go(route)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .frame(width: 18)
                    .foregroundStyle(selected ? Cinema.text : Color.white.opacity(0.60))
                Text(route.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Cinema.text : Color.white.opacity(0.65))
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

    @ViewBuilder private var page: some View {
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
                        .tint(.white)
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
        case .search, .favorites, .library, .collections, .collection:
            CatalogPage(
                store: store,
                route: navigation.route,
                refreshID: navigation.refreshID,
                model: navigation.catalog(for: navigation.route),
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
                showPerson: { person in navigation.go(.person(person)) }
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
        case .settings:
            VesperSettings(store: store, player: player)
        }
    }

    private func toolbarIcon(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.82))
                .frame(width: 30, height: 30)
                .background(Color.white.opacity(navigation.toolbarFrosted ? 0.06 : 0.08), in: Circle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(label)
        .help(label)
    }

    private func show(_ item: JellyfinItem) {
        if item.type == "BoxSet" {
            navigation.go(.collection(item.id, item.name))
        } else if item.type == "Person" {
            let person = JellyfinItem.Person(
                id: item.id,
                name: item.name,
                role: nil,
                type: nil,
                primaryImageTag: item.imageTags?["Primary"]
            )
            navigation.go(.person(person))
        } else {
            navigation.go(.detail(item))
        }
    }

    private func play(_ item: JellyfinItem, source: String? = nil, restart: Bool = false) {
        Task {
            _ = await player.open(item, store: store, sourceID: source, restart: restart)
        }
    }

    private func openLocal() {
        if let url = FilePicker.video() {
            player.openLocal(url)
        }
    }
}

private struct MiniPlayer: View {
    let player: PlaybackSession
    let client: JellyfinClient?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { player.present() } label: {
                    HStack(spacing: 10) {
                        Group {
                            if let item = player.item {
                                MediaArtwork(item: item, client: client, wide: true)
                            } else {
                                Image(systemName: "film")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Cinema.secondary)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(Cinema.raised)
                            }
                        }
                        .frame(width: 40, height: 32)
                        .clipShape(RoundedRectangle(cornerRadius: 9))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(player.title ?? "")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Cinema.text)
                                .lineLimit(1)
                            MiniPlayerSubtitle(player: player)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityLabel("展开播放器")
                .help("展开播放器")

                HStack(spacing: 4) {
                    miniControl("gobackward.15", label: "后退 15 秒") { player.skip(-15) }

                    Button { player.toggle() } label: {
                        Image(systemName: player.paused ? "play.fill" : "pause.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Cinema.text)
                            .frame(width: 32, height: 32)
                            .background(Color.white.opacity(0.16), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .accessibilityLabel(player.paused ? "播放" : "暂停")
                    .help(player.paused ? "播放" : "暂停")

                    miniControl("goforward.15", label: "快进 15 秒") { player.skip(15) }
                }

                HStack(spacing: 2) {
                    miniControl("arrow.up.left.and.arrow.down.right", label: "展开播放器") {
                        player.present()
                    }

                    Button {
                        player.close()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.55))
                            .frame(width: 28, height: 28)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .accessibilityLabel("关闭播放")
                    .help("关闭播放")
                }
            }
            .padding(.horizontal, 10)
            .frame(maxHeight: .infinity)

            MiniPlayerProgress(player: player)
            .frame(height: 2)
            .padding(.horizontal, 20)
            .padding(.bottom, 1)
        }
        .frame(maxWidth: 520)
        .frame(height: 54)
        .background(.ultraThinMaterial, in: Capsule())
        .background(Cinema.capsule, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.13), .white.opacity(0.03)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: Cinema.hairlineWidth
                )
                .allowsHitTesting(false)
        }
        .clipShape(Capsule())
        .shadow(color: .black.opacity(0.55), radius: 16, y: 6)
    }

    private func miniControl(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.78))
                .frame(width: 30, height: 30)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct MiniPlayerProgress: View {
    let player: PlaybackSession

    var body: some View {
        GeometryReader { line in
            Capsule()
                .fill(Cinema.progressTrack)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(Cinema.progressPlayed)
                        .frame(width: line.size.width * min(max(player.progress, 0), 1))
                }
        }
    }
}

private struct MiniPlayerSubtitle: View {
    let player: PlaybackSession

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .monospacedDigit()
            .foregroundStyle((player.syncPending || player.failure != nil) ? Cinema.amber : Color.white.opacity(0.55))
            .lineLimit(1)
    }

    private var text: String {
        if player.failure != nil { return "播放失败 · 点击展开重试" }
        if let seconds = player.nextEpisodeCountdown { return "\(seconds) 秒后自动播放下一集" }
        if player.ended { return "播放结束" }
        if player.syncPending { return "观看进度待同步" }
        if player.duration > 0 {
            let remaining = max(Int((player.duration - player.position) / 60), 0)
            if remaining >= 60 {
                return "剩 \(remaining / 60) 小时 \(remaining % 60) 分"
            } else if remaining > 0 {
                return "剩 \(remaining) 分钟"
            }
        }
        return player.method ?? "本地文件"
    }
}

enum BrowseRoute: Hashable {
    case home, search, favorites, collections, library(String, String), collection(String, String), detail(JellyfinItem), person(JellyfinItem.Person), settings

    var title: String {
        switch self {
        case .home: "首页"
        case .search: "搜索"
        case .favorites: "我的收藏"
        case .collections: "合集"
        case .library(_, let title): title
        case .collection(_, let title): title
        case .detail(let item): item.name
        case .person(let person): person.name
        case .settings: "设置"
        }
    }
}

@MainActor
private final class BrowseNavigation: ObservableObject {
    @Published var route: BrowseRoute = .home
    @Published var sidebarVisible = true
    @Published var isFullScreen = false
    @Published var connecting = false
    @Published var searchOpen = false
    @Published var refreshID = UUID()
    @Published var toolbarFrosted = false
    @Published var catalogSelecting = false

    let carousel = CarouselModel()
    private var catalogs: [BrowseRoute: CatalogModel] = [:]

    func catalog(for route: BrowseRoute) -> CatalogModel {
        if let existing = catalogs[route] { return existing }
        let catalog = CatalogModel()
        catalogs[route] = catalog
        return catalog
    }

    private var history: [BrowseRoute] = [.home]
    private var index = 0
    var canGoBack: Bool { index > 0 }
    var canGoForward: Bool { index + 1 < history.count }

    func go(_ target: BrowseRoute) {
        guard target != route else { return }
        history = Array(history.prefix(index + 1)) + [target]
        index += 1
        route = target
    }

    func move(_ offset: Int) {
        let target = index + offset
        guard history.indices.contains(target) else { return }
        index = target
        route = history[index]
    }

    func reset() {
        history = [.home]
        index = 0
        route = .home
        catalogs.removeAll()
        toolbarFrosted = false
        catalogSelecting = false
        searchOpen = false
    }
}

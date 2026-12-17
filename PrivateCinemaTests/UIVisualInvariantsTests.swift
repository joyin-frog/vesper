import AppKit
import SwiftUI
import XCTest
@testable import Vesper

final class UIVisualInvariantsTests: XCTestCase {

    // MARK: - WCAG Luminance & Contrast Helpers

    private func resolveSRGB(_ color: Color, appearanceName: NSAppearance.Name) -> (r: Double, g: Double, b: Double, a: Double) {
        let nsColor = NSColor(color)
        let appearance = NSAppearance(named: appearanceName)!
        var resolved = NSColor.black
        appearance.performAsCurrentDrawingAppearance {
            resolved = nsColor.usingColorSpace(.sRGB) ?? nsColor
        }
        return (
            Double(resolved.redComponent),
            Double(resolved.greenComponent),
            Double(resolved.blueComponent),
            Double(resolved.alphaComponent)
        )
    }

    private func blend(_ fg: (r: Double, g: Double, b: Double, a: Double), over bg: (r: Double, g: Double, b: Double, a: Double)) -> (r: Double, g: Double, b: Double) {
        let a = fg.a
        return (
            fg.r * a + bg.r * (1 - a),
            fg.g * a + bg.g * (1 - a),
            fg.b * a + bg.b * (1 - a)
        )
    }

    private func relativeLuminance(_ rgb: (r: Double, g: Double, b: Double)) -> Double {
        func linearize(_ c: Double) -> Double {
            c <= 0.03928 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(rgb.r) + 0.7152 * linearize(rgb.g) + 0.0722 * linearize(rgb.b)
    }

    private func contrastRatio(fg: Color, bg: Color, appearance: NSAppearance.Name) -> Double {
        let bgRGBA = resolveSRGB(bg, appearanceName: appearance)
        let fgRGBA = resolveSRGB(fg, appearanceName: appearance)
        let compositedFG = blend(fgRGBA, over: bgRGBA)
        let l1 = relativeLuminance(compositedFG)
        let l2 = relativeLuminance((bgRGBA.r, bgRGBA.g, bgRGBA.b))
        let lighter = max(l1, l2)
        let darker = min(l1, l2)
        return (lighter + 0.05) / (darker + 0.05)
    }

    // MARK: - 1. Light & Dark Mode Contrast Properties (Hero Washout & Play Icon Regression Guard)

    func testAdaptiveTokensMaintainAccessibleContrastInBothLightAndDarkModes() {
        for appearance: NSAppearance.Name in [.darkAqua, .aqua] {
            let label = appearance == .darkAqua ? "Dark" : "Light"

            XCTAssertGreaterThanOrEqual(
                contrastRatio(fg: Cinema.text, bg: Cinema.background, appearance: appearance),
                12.0,
                "\(label): primary text must have AAA contrast on background"
            )
            XCTAssertGreaterThanOrEqual(
                contrastRatio(fg: Cinema.text, bg: Cinema.surface, appearance: appearance),
                12.0,
                "\(label): primary text must have AAA contrast on surface"
            )
            XCTAssertGreaterThanOrEqual(
                contrastRatio(fg: Cinema.secondary, bg: Cinema.background, appearance: appearance),
                4.5,
                "\(label): secondary text must satisfy WCAG AA (>= 4.5)"
            )
            XCTAssertGreaterThanOrEqual(
                contrastRatio(fg: Cinema.primaryText, bg: Cinema.primaryFill, appearance: appearance),
                12.0,
                "\(label): primary CTA text must have crisp contrast on primary button fill"
            )
            XCTAssertGreaterThanOrEqual(
                contrastRatio(fg: Cinema.amber, bg: Cinema.background, appearance: appearance),
                4.5,
                "\(label): warning amber must satisfy WCAG AA (>= 4.5)"
            )
            XCTAssertGreaterThanOrEqual(
                contrastRatio(fg: Cinema.online, bg: Cinema.background, appearance: appearance),
                4.5,
                "\(label): online status green must satisfy WCAG AA (>= 4.5)"
            )

            // Artwork play triangle (Cinema.darkCanvas on white circle) must NEVER wash out in Light Mode.
            XCTAssertGreaterThanOrEqual(
                contrastRatio(fg: Cinema.darkCanvas, bg: Color.white, appearance: appearance),
                15.0,
                "\(label): white play circle triangle must remain dark-on-white"
            )

            // Hero artwork scrim (Cinema.darkCanvas) must stay dark in BOTH modes so white Hero icons stay visible.
            let darkScrimRGB = resolveSRGB(Cinema.darkCanvas, appearanceName: appearance)
            XCTAssertLessThan(
                relativeLuminance((darkScrimRGB.r, darkScrimRGB.g, darkScrimRGB.b)),
                0.01,
                "\(label): hero darkCanvas scrim must stay dark and never turn light"
            )
            XCTAssertGreaterThanOrEqual(
                contrastRatio(fg: Color.white, bg: Cinema.darkCanvas, appearance: appearance),
                15.0,
                "\(label): white hero icons/text must remain crisp over darkCanvas scrim"
            )
        }
    }

    // MARK: - 2. Card Shadow & Shelf Padding Geometry Property (Prevents Dirty Light Shadows & Clipping)

    func testCardShadowsAdaptToColorSchemeAndNeverExceedShelfPadding() {
        let lightRest = Cinema.cardShadow(isLight: true, hovered: false)
        let lightHover = Cinema.cardShadow(isLight: true, hovered: true)
        let darkRest = Cinema.cardShadow(isLight: false, hovered: false)
        let darkHover = Cinema.cardShadow(isLight: false, hovered: true)

        // Light mode shadows must stay airy and strictly softer than Dark mode.
        XCTAssertLessThanOrEqual(lightRest.opacity, 0.12)
        XCTAssertLessThanOrEqual(lightHover.opacity, 0.20)
        XCTAssertLessThan(lightRest.opacity, darkRest.opacity)
        XCTAssertLessThan(lightHover.opacity, darkHover.opacity)

        // Hover state always elevates above resting state.
        XCTAssertGreaterThan(lightHover.radius, lightRest.radius)
        XCTAssertGreaterThan(darkHover.radius, darkRest.radius)

        // Shelf vertical padding must accommodate light hover shadow + upward lift without slicing a grey bar.
        XCTAssertGreaterThanOrEqual(Cinema.shelfVerticalPaddingTop, lightHover.radius)
        XCTAssertGreaterThanOrEqual(Cinema.shelfVerticalPaddingBottom, lightHover.radius + lightHover.y)
    }

    // MARK: - 3. Settings Width & Tab Alignment Property (Prevents Header Shifting Left on Tall Tabs)

    func testSettingsContentWidthIsBoundedMonotonicAndTabInvariant() {
        var previous: CGFloat = 0
        for rawWidth in stride(from: CGFloat(320), through: CGFloat(2560), by: 37) {
            let resolved = Cinema.settingsContentWidth(for: rawWidth)
            XCTAssertGreaterThanOrEqual(resolved, 320)
            XCTAssertLessThanOrEqual(resolved, 780)
            XCTAssertGreaterThanOrEqual(resolved, previous)
            previous = resolved
        }
        // Invalid widths fall back safely without NaN or negative layout frames.
        XCTAssertEqual(Cinema.settingsContentWidth(for: .nan), 780)
        XCTAssertEqual(Cinema.settingsContentWidth(for: 0), 780)
    }

    @MainActor
    func testSettingsViewMaintainsConsistentWidthAcrossAllTabs() {
        let suiteName = "vesper.ui.invariants.settings.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = VesperStore(defaults: defaults)
        let player = PlaybackSession(defaults: defaults)
        let hostSize = NSSize(width: 1020, height: 700)

        var renderedWidths: [CGFloat] = []
        for tab in SettingsTab.allCases {
            store.settingsTab = tab
            let hosting = NSHostingView(rootView: VesperSettings(store: store, player: player))
            hosting.frame = NSRect(origin: .zero, size: hostSize)
            hosting.layoutSubtreeIfNeeded()
            renderedWidths.append(hosting.bounds.width)
        }
        XCTAssertEqual(Set(renderedWidths), [hostSize.width])
    }

    // MARK: - 4. Subtitle & Audio Popover Adaptive Height Property (Prevents Empty Dead Void)

    func testPopoverTrackScrollThresholdProperty() {
        for count in 0...30 {
            XCTAssertEqual(
                PlayerView.shouldScrollTracks(count: count),
                count > PlayerView.maxInlineTrackRows,
                "Unexpected scroll threshold behavior for count=\(count)"
            )
        }
    }

    @MainActor
    func testSubtitlePopoverCompactHeightScalesWithRowCountAndNeverLeavesDeadVoid() {
        let suiteName = "vesper.ui.invariants.popover.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = VesperStore(defaults: defaults)
        let player = PlaybackSession(defaults: defaults)

        func measureSubtitlePopoverHeight(trackCount: Int) -> CGFloat {
            player.subtitles = (0..<trackCount).map { idx in
                PlaybackSession.Track(id: "\(idx + 1)", title: "Track \(idx + 1)", selected: idx == 0)
            }
            let view = PlayerView(player: player, store: store).osdPopoverPanel(.subtitles)
            let hosting = NSHostingView(rootView: view)
            hosting.layoutSubtreeIfNeeded()
            return hosting.fittingSize.height
        }

        let height2 = measureSubtitlePopoverHeight(trackCount: 2)
        let height5 = measureSubtitlePopoverHeight(trackCount: 5)
        let height12 = measureSubtitlePopoverHeight(trackCount: 12)

        XCTAssertLessThan(height2, height5, "2-track subtitle popover must be shorter than 5-track popover (no fixed empty void)")
        XCTAssertLessThan(height2, 260, "2-track subtitle popover must stay compact")
        XCTAssertLessThanOrEqual(height12, 420, "12-track subtitle popover must cap height and scroll")
    }

    // MARK: - 5. Toolbar Alignment, Timeline Typography & Track Labels

    func testToolbarMetricsAndCopyHygieneInvariants() {
        XCTAssertEqual(Cinema.controlHeight, 30)
        XCTAssertGreaterThanOrEqual(Cinema.searchPillWidth, 180)
        XCTAssertLessThanOrEqual(Cinema.searchPillWidth, 240)
        XCTAssertEqual(BrowseRoute.favorites.title, "收藏")
        XCTAssertEqual(Set(AppearanceMode.allCases.map(\.symbol)).count, 3)
        XCTAssertNil(AppearanceMode.system.colorScheme)
        XCTAssertEqual(AppearanceMode.light.colorScheme, .light)
        XCTAssertEqual(AppearanceMode.dark.colorScheme, .dark)
        XCTAssertFalse(Cinema.showsShelfEdgeFade(isLight: true), "Light mode must not paint milky white edge fade over posters")
        XCTAssertTrue(Cinema.showsShelfEdgeFade(isLight: false), "Dark mode keeps subtle darkroom edge fade")
    }

    func testTimelineRemainingFormattingUsesTypographicMinusAcrossRandomDurations() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<100 {
            let seconds = Double.random(in: 0...18_000, using: &rng)
            let formatted = PlayerTimeline.formatRemaining(seconds)
            XCTAssertTrue(formatted.hasPrefix("−"), "Remaining time must use typographic minus U+2212, got \(formatted)")
            XCTAssertFalse(formatted.hasPrefix("-"), "Remaining time must not use ASCII hyphen")
        }
        XCTAssertEqual(PlayerTimeline.formatTime(.nan), "0:00")
        XCTAssertEqual(PlayerTimeline.formatTime(-5), "0:00")
        XCTAssertEqual(PlayerTimeline.formatTime(3661), "1:01:01")
    }

    func testDisplayTrackTitleHumanizesBareISOCodesAndPreservesCustomTitles() {
        let expected: [(String, String)] = [
            ("en", "English"),
            ("ENG", "English"),
            ("zh", "中文"),
            ("zh-CN", "简体中文"),
            ("zh-TW", "繁体中文"),
            ("ja", "日本語"),
            ("ko", "한국어"),
            ("fr", "Français"),
            ("es", "Español"),
            ("de", "Deutsch")
        ]
        for (raw, label) in expected {
            XCTAssertEqual(PlayerView.displayTrackTitle(raw), label)
        }
        let custom = "双语特效 · 简体&英文"
        XCTAssertEqual(PlayerView.displayTrackTitle(custom), custom)
    }

    // MARK: - 6. Window Traffic-Light Auto-Hide Exhaustive Truth Table

    func testTrafficLightAutoHideTruthTable() {
        for isPlayerActive in [false, true] {
            for hideTrafficLights in [false, true] {
                for isFullScreen in [false, true] {
                    let result = WindowChromeHostView.shouldHideTrafficLights(
                        isPlayerActive: isPlayerActive,
                        hideTrafficLights: hideTrafficLights,
                        isFullScreen: isFullScreen
                    )
                    let expected = !isFullScreen && isPlayerActive && hideTrafficLights
                    XCTAssertEqual(result, expected)
                }
            }
        }
    }

    // MARK: - 7. Vertical Scrollbar Overlay Style & Gutter Reclamation

    @MainActor
    func testOverlayVerticalScrollProbeRemovesLegacyGutterWhileKeepingDraggableScroller() {
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 960, height: 620))
        scrollView.scrollerStyle = .legacy
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = false
        scrollView.drawsBackground = true
        scrollView.contentView.drawsBackground = true
        scrollView.tile()

        let legacyContentWidth = scrollView.contentView.frame.width
        XCTAssertLessThan(legacyContentWidth, scrollView.bounds.width, "Legacy vertical scroller reserves a right-edge gutter")

        let documentView = NSView(frame: NSRect(x: 0, y: 0, width: 960, height: 1800))
        let probe = OverlayVerticalScrollProbeView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
        documentView.addSubview(probe)
        scrollView.documentView = documentView

        probe.bindEnclosingScrollView()

        XCTAssertEqual(scrollView.scrollerStyle, .overlay)
        XCTAssertTrue(scrollView.hasVerticalScroller, "Vertical scrollbar must stay enabled for dragging")
        XCTAssertTrue(scrollView.autohidesScrollers)
        XCTAssertFalse(scrollView.drawsBackground)
        XCTAssertFalse(scrollView.contentView.drawsBackground)
        XCTAssertEqual(scrollView.contentView.frame.width, scrollView.bounds.width, accuracy: 0.5)
        XCTAssertEqual(scrollView.verticalScroller?.scrollerStyle, .overlay)

        // Simulate macOS switching back to legacy scroller style when an external mouse connects.
        scrollView.scrollerStyle = .legacy
        NotificationCenter.default.post(name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))

        XCTAssertEqual(scrollView.scrollerStyle, .overlay)
        XCTAssertTrue(scrollView.hasVerticalScroller)
        XCTAssertEqual(scrollView.contentView.frame.width, scrollView.bounds.width, accuracy: 0.5)
    }

    // MARK: - 8. Detail Resume Button Progress Fill Bounds

    func testCinemaResumeButtonNormalizedFillFractionClampsSafely() {
        XCTAssertEqual(CinemaResumeButtonStyle.normalizedFillFraction(for: 0), 0)
        XCTAssertEqual(CinemaResumeButtonStyle.normalizedFillFraction(for: -0.5), 0)
        XCTAssertEqual(CinemaResumeButtonStyle.normalizedFillFraction(for: .nan), 0)
        XCTAssertEqual(CinemaResumeButtonStyle.normalizedFillFraction(for: .infinity), 0)
        XCTAssertEqual(CinemaResumeButtonStyle.normalizedFillFraction(for: 0.01), 0.04, accuracy: 0.0001)
        XCTAssertEqual(CinemaResumeButtonStyle.normalizedFillFraction(for: 0.42), 0.42, accuracy: 0.0001)
        XCTAssertEqual(CinemaResumeButtonStyle.normalizedFillFraction(for: 0.995), 0.98, accuracy: 0.0001)
        XCTAssertEqual(CinemaResumeButtonStyle.normalizedFillFraction(for: 1.5), 0.98, accuracy: 0.0001)
    }

    // MARK: - 9. Sidebar Library Semantic Icons

    func testLibraryIconResolverDifferentiatesCommonCategoriesAndRespectsTokenBoundaries() {
        XCTAssertEqual(LibraryIconResolver.symbol(name: "电影", collectionType: "movies"), "film")
        XCTAssertEqual(LibraryIconResolver.symbol(name: "电视剧", collectionType: "tvshows"), "play.tv")
        XCTAssertEqual(LibraryIconResolver.symbol(name: "动漫", collectionType: "tvshows"), "paintpalette")
        XCTAssertEqual(LibraryIconResolver.symbol(name: "纪录片", collectionType: "tvshows"), "video")
        XCTAssertEqual(LibraryIconResolver.symbol(name: "综艺", collectionType: "tvshows"), "theatermasks")
        XCTAssertEqual(LibraryIconResolver.symbol(name: "4K 电影", collectionType: "movies"), "4k.tv")
        XCTAssertEqual(LibraryIconResolver.symbol(name: "BBC Documentary", collectionType: "tvshows"), "video")
        XCTAssertEqual(LibraryIconResolver.symbol(name: "Live Concerts", collectionType: "movies"), "music.note")
        XCTAssertEqual(LibraryIconResolver.symbol(name: "Nova", collectionType: "movies"), "film")
        XCTAssertEqual(LibraryIconResolver.symbol(name: "Alive", collectionType: "tvshows"), "play.tv")
        XCTAssertEqual(LibraryIconResolver.symbol(name: "自定义片库", collectionType: "boxsets"), "square.stack.3d.up")
        XCTAssertEqual(LibraryIconResolver.symbol(name: "未分类", collectionType: nil), "rectangle.stack")
    }

    // MARK: - 10. Movie EOF Auto-Close vs Episode Next-Up Retention

    @MainActor
    func testMovieEOFAutoClosesSessionWhileEpisodeWithNextRemainsOpen() {
        let suiteName = "vesper.ui.invariants.eof.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let player = PlaybackSession(defaults: defaults)
        let movie = JellyfinItem(id: "movie-1", name: "测试电影", type: "Movie")
        let movieRequest = PlaybackSession.Request(
            title: "测试电影",
            url: URL(fileURLWithPath: "/tmp/test-movie.mkv"),
            item: movie,
            client: nil,
            source: nil,
            session: nil,
            method: "直连播放",
            serverID: nil,
            route: nil,
            start: 0
        )
        player.current = movieRequest
        player.title = movieRequest.title
        player.item = movie
        player.duration = 7200
        player.isPresented = true

        let eofSnapshot = MPVMetalSurface.Snapshot(
            loaded: true,
            videoReady: true,
            ended: true,
            failure: nil,
            paused: true,
            pausedForCache: false,
            seeking: false,
            seekRevision: 0,
            position: 7200,
            duration: 7200,
            cacheTime: nil,
            cacheDuration: nil,
            tracks: [],
            chapters: [],
            diagnostics: nil,
            decoderDroppedFrames: nil,
            voDroppedFrames: nil,
            logMessages: []
        )

        player.applySnapshot(eofSnapshot, current: movieRequest)
        XCTAssertFalse(player.isPresented, "Movie reaching EOF must dismiss player back to browse")
        XCTAssertNil(player.title, "Movie reaching EOF must close session so MiniPlayer does not linger")
        XCTAssertNil(player.current)

        // Episode with a known next episode must stay open to show next-up / auto-play countdown.
        let ep1 = JellyfinItem(id: "ep-1", name: "第一集", type: "Episode", seriesName: "剧集", seriesId: "series-1", indexNumber: 1, parentIndexNumber: 1)
        let ep2 = JellyfinItem(id: "ep-2", name: "第二集", type: "Episode", seriesName: "剧集", seriesId: "series-1", indexNumber: 2, parentIndexNumber: 1)
        let epRequest = PlaybackSession.Request(
            title: "第一集",
            url: URL(fileURLWithPath: "/tmp/test-ep1.mkv"),
            item: ep1,
            client: nil,
            source: nil,
            session: nil,
            method: "直连播放",
            serverID: nil,
            route: nil,
            start: 0
        )
        player.current = epRequest
        player.title = epRequest.title
        player.item = ep1
        player.next = ep2
        player.duration = 2700
        player.isPresented = true
        player.autoPlayNextEpisode = false

        player.applySnapshot(eofSnapshot, current: epRequest)
        XCTAssertTrue(player.ended)
        XCTAssertTrue(player.isPresented, "Episode with a next episode should remain open for next-up card")
        XCTAssertEqual(player.next?.id, "ep-2")
        player.close()
    }
}

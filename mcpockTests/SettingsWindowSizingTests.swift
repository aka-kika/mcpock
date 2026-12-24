import XCTest
import SwiftUI
@testable import mcpock

/// Regression guard for the Settings-window crash (2026-08-03).
///
/// `SettingsLauncher` once set `hosting.sizingOptions = [.intrinsicContentSize,
/// .preferredContentSize]`, so **every** content-size change resized the window.
/// With a flexible dimension that closes a feedback loop — taller content →
/// taller window → content re-lays out → new intrinsic height → resize again —
/// until AppKit's loop guard throws `-[NSWindow _postWindowNeedsUpdateConstraints]`
/// and the process aborts. Adding icons to the Settings labels was enough to trip it.
///
/// The fix is a *fixed* content size in both dimensions, with each pane scrolling
/// its own overflow. These tests pin that invariant: if someone reintroduces
/// `minWidth`/`minHeight`, the size stops being constant across differing
/// content and the first test fails.
@MainActor
final class SettingsWindowSizingTests: XCTestCase {
    private func fittingSize(minHeight: CGFloat) -> CGSize {
        let root = SettingsView(monitor: nil, selection: SettingsSelection())
            .frame(width: SettingsMetrics.width)
            .frame(minHeight: minHeight)
        let hosting = NSHostingController(rootView: root)
        hosting.sizingOptions = [.intrinsicContentSize, .preferredContentSize]
        return hosting.view.fittingSize
    }

    /// Width must be the pinned constant, and must not drift when the height
    /// constraint changes — that independence is what breaks the loop.
    func testContentWidthIsFixedRegardlessOfHeight() {
        let narrow = fittingSize(minHeight: 300)
        let tall = fittingSize(minHeight: 900)
        XCTAssertEqual(narrow.width, SettingsMetrics.width, accuracy: 0.5)
        XCTAssertEqual(tall.width, SettingsMetrics.width, accuracy: 0.5)
        XCTAssertEqual(narrow.width, tall.width, accuracy: 0.5,
                       "Settings width must not vary with content — see SettingsLauncher.open()")
    }

    /// The view pins its own height too, so a monitor that populates later can't
    /// change what the hosting view asks for.
    func testContentHeightIsFixed() {
        let hosting = NSHostingController(rootView: SettingsView(monitor: nil, selection: SettingsSelection()))
        let size = hosting.view.fittingSize
        XCTAssertEqual(size.width, SettingsMetrics.width, accuracy: 0.5)
        XCTAssertEqual(size.height, SettingsMetrics.height, accuracy: 0.5)
    }

    /// Kika's design manual, 23 Dec 2026: the same window in all of her apps.
    func testTheWindowIsTheManuals() {
        XCTAssertEqual([SettingsMetrics.width, SettingsMetrics.height], [480, 540])
        XCTAssertEqual([SettingsMetrics.stripHeight, SettingsMetrics.paneHeight], [100, 440])
        XCTAssertEqual([SettingsMetrics.tabsTop, SettingsMetrics.tabWidth, SettingsMetrics.tabHeight], [48, 72, 44])
        XCTAssertEqual(SettingsMetrics.rowHeight, 44)
    }

    /// General should fit under the tab strip without scrolling — the page's
    /// own scrolling is a safety net for a bigger font, not the normal state.
    /// This lays the page out at its real size and compares its scroll view's
    /// document with the visible area.
    func testGeneralPaneFitsWithoutScrolling() throws {
        try checkGeneralFits(notificationsOff: false)
    }

    /// The line that says notifications are off, with its button, takes the
    /// quiet line's place: the page still fits (25 Dec 2026).
    func testGeneralPaneFitsWithNotificationsOff() throws {
        try checkGeneralFits(notificationsOff: true)
    }

    private func checkGeneralFits(notificationsOff: Bool) throws {
        let available = SettingsMetrics.paneHeight
        let pane = SettingsGeneralPane(monitor: nil, theme: ThemeColors.resolve(.dark), scheme: .dark,
                                       readNotificationsOff: { notificationsOff })
            .frame(width: SettingsMetrics.width, height: available)
        let hosting = NSHostingView(rootView: pane)
        hosting.frame = NSRect(x: 0, y: 0, width: SettingsMetrics.width, height: available)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        // Closed by the test, released by ARC: not by AppKit too.
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        defer { window.close() }
        hosting.layoutSubtreeIfNeeded()
        for _ in 0..<6 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        let scroll = try XCTUnwrap(Self.scrollViews(in: hosting).first, "the page has a scroll view")
        let document = scroll.documentView?.frame.height ?? 0
        let visible = scroll.contentView.bounds.height
        XCTAssertGreaterThan(document, 100, "the page laid out")
        XCTAssertLessThanOrEqual(
            document, visible + 1,
            "General is \(document)pt but the pane shows \(visible)pt — it would open scrolled. "
            + "Trim a row: the window keeps its size."
        )
    }

    private static func scrollViews(in view: NSView) -> [NSScrollView] {
        var found: [NSScrollView] = []
        if let scroll = view as? NSScrollView { found.append(scroll) }
        for subview in view.subviews { found += scrollViews(in: subview) }
        return found
    }

    /// The real repro: open the actual Settings window and pump the run loop so the
    /// display cycle runs. The abort was thrown from
    /// `-[NSWindow _postWindowNeedsUpdateConstraints]` during that cycle, so a test
    /// that only builds the view can't catch it — this one can. If the safe-area
    /// loop returns, this test takes the whole runner down with SIGABRT, which is
    /// exactly the signal we want.
    func testOpeningSettingsSurvivesTheDisplayCycle() {
        SettingsLauncher.open()
        pumpRunLoop()

        let settingsWindow = try? XCTUnwrap(NSApp.windows.first { $0.title == "mcpock Settings" })
        XCTAssertNotNil(settingsWindow, "Settings window should exist after open()")
        if let settingsWindow {
            XCTAssertEqual(settingsWindow.frame.width, SettingsMetrics.width, accuracy: 1.0)
            settingsWindow.close()
        }
    }

    /// v1.5: switching panes swaps the whole content under the tab strip (the
    /// Servers table is a very different height from General). The window must
    /// not move a point for any of them, and the pane asked for must be the one
    /// showing — including on a window that is already open.
    func testSwitchingTabsKeepsTheWindowSize() {
        SettingsLauncher.open(tab: .general)
        pumpRunLoop()
        guard let settingsWindow = NSApp.windows.first(where: { $0.title == "mcpock Settings" }) else {
            return XCTFail("Settings window should exist after open()")
        }
        defer { settingsWindow.close() }

        for tab in [SettingsTab.agents, .about, .general] {
            SettingsLauncher.open(tab: tab)
            pumpRunLoop()
            XCTAssertEqual(SettingsLauncher.selection.tab, tab)
            let content = settingsWindow.contentView?.frame.size ?? .zero
            XCTAssertEqual(content.width, SettingsMetrics.width, accuracy: 1.0,
                           "content width changed on the \(tab.title) pane")
            XCTAssertEqual(content.height, SettingsMetrics.height, accuracy: 1.0,
                           "content height changed on the \(tab.title) pane")
            XCTAssertEqual(settingsWindow.frame.size, CGSize(width: SettingsMetrics.width, height: SettingsMetrics.height),
                           "the window changed on the \(tab.title) page")
        }
    }

    /// Several turns: the loop guard trips during window layout, not on open().
    private func pumpRunLoop() {
        for _ in 0..<8 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
    }

    /// The manual's place for the traffic lights: 26 from the side and the top.
    func testTrafficLightsAreWhereTheManualPutsThem() throws {
        SettingsLauncher.open()
        pumpRunLoop()
        let window = try XCTUnwrap(NSApp.windows.first { $0.title == "mcpock Settings" })
        defer { window.close() }
        let close = try XCTUnwrap(window.standardWindowButton(.closeButton))
        let place = close.convert(close.bounds, to: nil)
        XCTAssertEqual(place.midX, SettingsMetrics.lights, accuracy: 1)
        XCTAssertEqual(window.frame.height - place.midY, SettingsMetrics.lights, accuracy: 1)
    }
}

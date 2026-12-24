import AppKit
import XCTest
@testable import mcpock

/// mcpock's own panel on macOS 27+ (`GlassPanelController`): for Glass since
/// 1.8, for every look since 1.21.1. The window itself needs a real menu bar;
/// these cover the pure parts.
final class GlassPanelTests: XCTestCase {
    /// Review 2026-10-17 #15: opened with ⌃⌥M, a click on the item closes it.
    func testItemClickClosesAPanelOpenedByTheShortcut() {
        XCTAssertTrue(GlassPanelStyle.itemClickCloses(isShown: true, hasSession: false))
        XCTAssertFalse(GlassPanelStyle.itemClickCloses(isShown: false, hasSession: false), "closed: the click opens it")
    }

    /// 25 Dec 2026: a click on the item closed a panel the shortcut had
    /// opened and opened it again. That click is the item's, not an outside one.
    func testAClickOnTheItemIsNotAnOutsideClick() {
        let item = NSRect(x: 1000, y: 1056, width: 40, height: 24)
        XCTAssertTrue(GlassPanelStyle.isOnItem(NSPoint(x: 1020, y: 1068), item: item))
        XCTAssertTrue(GlassPanelStyle.isOnItem(NSPoint(x: 1020, y: 1085), item: item), "pushed against the screen's top")
        XCTAssertFalse(GlassPanelStyle.isOnItem(NSPoint(x: 1041, y: 1068), item: item), "the next icon")
        XCTAssertFalse(GlassPanelStyle.isOnItem(NSPoint(x: 1020, y: 1050), item: item), "under the menu bar")
    }

    /// 25 Dec 2026: ⌃⌥M did nothing in Dark, Light and System on macOS 27.3,
    /// which no longer opens a MenuBarExtra from code. Every look uses the own
    /// panel there; before macOS 27 none does.
    func testEveryLookUsesTheOwnPanelOnMacOS27() {
        #if compiler(>=6.4)
        if #available(macOS 27.0, *) {
            XCTAssertTrue(GlassPanelStyle.usesOwnPanel)
        } else {
            XCTAssertFalse(GlassPanelStyle.usesOwnPanel)
        }
        #else
        XCTAssertFalse(GlassPanelStyle.usesOwnPanel, "no macOS 27 SDK, no own panel")
        #endif
    }

    /// The shortcut asks the own panel first, whatever the look, and clicks
    /// no menu bar item when it answered.
    @MainActor
    func testTheShortcutOpensTheOwnPanel() {
        let before = PanelToggle.ownPanelToggle
        defer { PanelToggle.ownPanelToggle = before }
        var presses = 0
        PanelToggle.ownPanelToggle = { presses += 1; return true }
        XCTAssertTrue(PanelToggle.toggle())
        XCTAssertEqual(presses, 1)
    }

    /// Centered under the item, the top edge a small gap below it.
    func testFrameSitsCenteredUnderTheItem() {
        let anchor = NSRect(x: 1000, y: 1056, width: 40, height: 24)
        let visible = NSRect(x: 0, y: 0, width: 1920, height: 1050)
        let frame = GlassPanelStyle.frame(anchor: anchor, visible: visible, width: 380, height: 560)
        XCTAssertEqual(frame.midX, anchor.midX)
        XCTAssertEqual(frame.maxY, anchor.minY - GlassPanelStyle.menuBarGap)
        XCTAssertEqual(frame.size, NSSize(width: 380, height: 560))
    }

    /// An item near the right edge keeps the panel on screen, with a margin.
    func testFrameStaysInsideTheScreen() {
        let visible = NSRect(x: 0, y: 0, width: 1920, height: 1050)
        let right = GlassPanelStyle.frame(
            anchor: NSRect(x: 1890, y: 1056, width: 24, height: 24), visible: visible, width: 380, height: 560)
        XCTAssertEqual(right.maxX, visible.maxX - GlassPanelStyle.screenMargin)
        let left = GlassPanelStyle.frame(
            anchor: NSRect(x: 4, y: 1056, width: 24, height: 24), visible: visible, width: 380, height: 560)
        XCTAssertEqual(left.minX, visible.minX + GlassPanelStyle.screenMargin)
    }

    /// ⌃⌥M (1.10) opens the panel on the screen the pointer is on: the item's
    /// copy there sits as far from that screen's right edge as the real one.
    func testShortcutAnchorMovesToTheOtherScreensMenuBar() {
        let home = NSRect(x: -320, y: 900, width: 1920, height: 1080)
        let target = NSRect(x: 0, y: 0, width: 1600, height: 900)
        let button = NSRect(x: 1151, y: 1950, width: 38, height: 30)
        let moved = GlassPanelStyle.anchor(button, movedFrom: home, to: target, top: 870)
        XCTAssertEqual(home.maxX - button.midX, target.maxX - moved.midX, "same distance from the right edge")
        XCTAssertEqual(moved.minY, 870, "just under the target's menu bar")
        XCTAssertEqual(moved.size, button.size)
    }
}

/// Escape in mcpock's own panel: card, compare and search come first, then the
/// panel itself closes through `requestClose`.
@MainActor
final class PanelEscapeTests: XCTestCase {
    func testEscapeClosesThePanelOnlyWhenNothingElseWantsIt() {
        let suite = "mcpock.tests.escape.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.retireSuite(named: suite) }
        let state = PanelState(monitor: HealthMonitor(defaults: defaults), defaults: defaults)
        var closed = 0
        state.requestClose = { closed += 1 }

        state.openSearch()
        XCTAssertTrue(state.handleEscape())
        XCTAssertEqual(closed, 0, "the first Escape closes the search")
        XCTAssertTrue(state.handleEscape())
        XCTAssertEqual(closed, 1, "the next one closes the panel")
    }

    /// Under MenuBarExtra there is no `requestClose`: the Escape travels on,
    /// and the MenuBarExtra window closes itself.
    func testEscapeWithoutCloseRequestIsNotHandled() {
        let suite = "mcpock.tests.escape.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.retireSuite(named: suite) }
        let state = PanelState(monitor: HealthMonitor(defaults: defaults), defaults: defaults)
        XCTAssertFalse(state.handleEscape())
    }
}

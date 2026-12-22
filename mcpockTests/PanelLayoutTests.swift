import SwiftUI
import XCTest
@testable import mcpock

/// The MenuBarExtra window is sized once and never resizes, and SwiftUI clips an
/// over-tall child instead of compressing it. So the panel is a fixed
/// 380 × 588 built from fixed-height blocks, and the list gets exactly what the
/// rest leaves. If a block grows without the list shrinking, rows fall off the
/// bottom of the panel; these catch that.
final class PanelLayoutTests: XCTestCase {
    func testThePanelHasOneSize() {
        XCTAssertEqual(MenuBarPanelView.panelWidth, 380)
        XCTAssertEqual(MenuBarPanelView.panelHeight, 588)
    }

    /// The list gets what the top, its heading, the footer and the rule leave, and
    /// keeps enough room every way: search open or closed, calls or none.
    func testTheListGetsWhatIsLeftAndKeepsEnough() {
        for open in [false, true] {
            for calls in [false, true] {
                let list = MenuBarPanelView.serverListHeight(searchOpen: open, hasCalls: calls)
                XCTAssertEqual(PanelTopView.height(hasCalls: calls) + (open ? MenuBarPanelView.searchHeight : 0)
                               + PanelListHeader.height + MenuBarPanelView.footerHeight + MenuBarPanelView.dividersHeight + list,
                               MenuBarPanelView.panelHeight)
                XCTAssertGreaterThanOrEqual(list, MenuBarPanelView.listMinHeight)
            }
        }
    }

    /// What stands side by side is on one line (Kika's marks, 22 Dec 2026):
    /// both strips start under the same top, SERVERS is one block under the
    /// calls, and the closed list shows whole rows.
    func testTheTwoWindowsShareTheirLines() {
        let strip = WindowTop<EmptyView>.stripTop
        XCTAssertEqual(strip, 78)
        XCTAssertEqual(PanelTopView.height(hasCalls: true), strip + CallsStrip.height)
        XCTAssertEqual(PanelListHeader.line, PanelTopView.height(hasCalls: true) + PanelListHeader.height - 8 - 7)
        // Two facts under the health dots end on that line.
        let details = strip + HealthStrip.troubleHeight + Tokens.spaceBlock
        XCTAssertEqual(details + 1.5 * FactRow<EmptyView>.height, PanelListHeader.line)
        let rows = MenuBarPanelView.serverListHeight(searchOpen: false, hasCalls: true) + Tokens.rowGap
        XCTAssertEqual(rows.truncatingRemainder(dividingBy: Tokens.heightRow + Tokens.rowGap), 3, "13 rows and 3 pt")
    }

    /// The footer's glyphs are as big as its words.
    func testTheFooterIsOneSize() {
        XCTAssertEqual(Tokens.iconFooter, Tokens.typeNote)
        XCTAssertEqual(FooterGlyphButton.trailingInset + (FooterGlyphButton.size - Tokens.iconFooter) / 2, Tokens.edge)
    }

    /// One icon box and one distance to the name in both lists (1.19,
    /// Kika: "in agents the icons ratio with the text font size is great").
    /// A server's glyph is drawn as tall as its name (18 Dec, Kika: "can you
    /// make the servers icons bit smaller? feels too big").
    func testServerAndAgentIconsShareOneBox() {
        XCTAssertEqual(Tokens.iconBox, 20)
        XCTAssertEqual(Tokens.iconRow, 15)
        XCTAssertEqual(Tokens.iconServer, Tokens.typeRow)
        XCTAssertLessThan(Tokens.iconServer, Tokens.iconRow)
        XCTAssertEqual(Tokens.iconBox * AgentBadgeView.logoScale, Tokens.iconRow, accuracy: 0.001)
    }

    /// Text starts where a row's content does: the row's inset plus its own padding.
    func testOneEdgeForTextAndOneForFills() {
        XCTAssertEqual(Tokens.rowInset + Tokens.rowPadding, Tokens.edge)
    }

    /// Three footer glyphs plus the summary fit the 380pt row, with room left
    /// for the compact summary text.
    func testFooterGlyphsLeaveRoomForTheSummary() {
        let glyphs = 3 * FooterGlyphButton.size
        let padding: CGFloat = Tokens.edge + FooterGlyphButton.trailingInset + 6
        XCTAssertGreaterThanOrEqual(MenuBarPanelView.panelWidth - glyphs - padding, 230)
    }
}

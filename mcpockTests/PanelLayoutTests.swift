import XCTest
@testable import mcpock

/// The MenuBarExtra window is sized once and never resizes, and SwiftUI clips an
/// over-tall child instead of compressing it. So the v1.5 panel is a fixed
/// 380 × 560 built from fixed-height blocks, and the list gets exactly what the
/// chrome leaves. If a block grows without the list shrinking, rows fall off the
/// bottom of the panel; these catch that.
final class PanelLayoutTests: XCTestCase {
    func testPanelIsThreeEightyByFiveSixty() {
        XCTAssertEqual(MenuBarPanelView.panelWidth, 380)
        XCTAssertEqual(MenuBarPanelView.panelHeight, 560)
    }

    func testChromePlusListFillsThePanelExactlyEveryWay() {
        for open in [false, true] {
            for needs in [false, true] {
                XCTAssertEqual(
                    MenuBarPanelView.chromeHeight(searchOpen: open, needsYou: needs)
                        + MenuBarPanelView.listHeight(searchOpen: open, needsYou: needs),
                    MenuBarPanelView.panelHeight,
                    "search open \(open), needs you \(needs): the blocks must add up to the fixed panel height"
                )
            }
        }
    }

    func testListKeepsItsMinimumEveryWay() {
        for open in [false, true] {
            for needs in [false, true] {
                XCTAssertGreaterThanOrEqual(
                    MenuBarPanelView.listHeight(searchOpen: open, needsYou: needs), MenuBarPanelView.listMinHeight,
                    "search open \(open), needs you \(needs): chrome must never squeeze the list below its minimum"
                )
            }
        }
    }

    /// Opening the search takes exactly its own height from the list.
    func testSearchTakesItsHeightFromTheList() {
        XCTAssertEqual(
            MenuBarPanelView.listHeight(searchOpen: false) - MenuBarPanelView.listHeight(searchOpen: true),
            MenuBarPanelView.searchHeight
        )
    }

    /// The "2 need you" line (1.19) is there only with something to do, and
    /// takes its height from the list too: one row and the gap over it.
    func testTheNeedsYouLineTakesItsHeightFromTheList() {
        XCTAssertEqual(
            MenuBarPanelView.listHeight(searchOpen: false, needsYou: false)
                - MenuBarPanelView.listHeight(searchOpen: false, needsYou: true),
            Tokens.spaceLabel + Tokens.heightRow
        )
    }

    /// The tabs, the three numbers (1.19: no boxes) with their thin bars
    /// (1.21: 14 pt more), the thin footer and two rules are all the chrome
    /// there is while the search is closed.
    func testClosedChromeIsTabsNumbersFooterAndRules() {
        XCTAssertEqual(MenuBarPanelView.chromeHeight(searchOpen: false), 38 + 94 + 30 + 2)
        XCTAssertEqual(MenuBarPanelView.listHeight(searchOpen: false), 396)
        XCTAssertEqual(OverviewView.barsHeight, 14)
    }

    /// The numbers' block: a line's room over it, label, number, grey line,
    /// and a line's room under it.
    func testTheNumbersFitTheirBlock() {
        XCTAssertEqual(OverviewView.height(needsYou: false), Tokens.spaceDivider * 2 + OverviewView.numbersHeight)
    }

    /// One icon box and one distance to the name in both lists (1.19,
    /// Kika: "in agents the icons ratio with the text font size is great").
    /// A server's glyph is drawn as tall as its name (18 Dec, Kika: "can you
    /// make the servers icons bit smaller? feels too big").
    func testServerAndAgentIconsShareOneBox() {
        XCTAssertEqual(Tokens.iconBox, 20)
        XCTAssertEqual(Tokens.iconRow, 14.5)
        XCTAssertEqual(Tokens.iconServer, Tokens.typeRow)
        XCTAssertLessThan(Tokens.iconServer, Tokens.iconRow)
        XCTAssertEqual(Tokens.iconBox * AgentBadgeView.logoScale, Tokens.iconRow, accuracy: 0.11)
        XCTAssertEqual(ServerRowView.noteIndent, Tokens.iconBox + Tokens.iconGap)
        XCTAssertEqual(ServerRowView.minHeight, Tokens.heightRow)
    }

    /// Text starts where a row's content does: the row's inset plus its own padding.
    func testOneEdgeForTextAndOneForFills() {
        XCTAssertEqual(Tokens.rowInset + Tokens.rowPadding, Tokens.edge)
    }

    /// Four footer glyphs plus the summary fit the 380pt row, with room left for
    /// the compact summary text.
    func testFooterGlyphsLeaveRoomForTheSummary() {
        let glyphs = 4 * FooterGlyphButton.size + 3 * 4
        let padding: CGFloat = Tokens.edge + Tokens.rowInset + 6
        XCTAssertGreaterThanOrEqual(MenuBarPanelView.panelWidth - glyphs - padding, 230)
    }
}

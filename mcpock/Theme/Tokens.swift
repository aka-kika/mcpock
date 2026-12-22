import AppKit
import SwiftUI

/// The sizes, gaps and corners the panel and the card are drawn with
/// (1.19, the polish round): one name per job, so the two windows can't
/// drift. Colours stay in `ThemeColors`.
enum Tokens {
    // MARK: Type

    /// A window's own name: "All fine", the server's name on its card.
    static let typeField: CGFloat = 16
    /// The one big number in each window's corner.
    static let typeNumber: CGFloat = 22
    /// Body and row text.
    static let typeRow: CGFloat = 12.5
    /// A row's value on the right ("5/7 tools"), buttons.
    static let typeValue: CGFloat = 12
    /// Second lines and notes.
    static let typeNote: CGFloat = 11
    /// Section headings: semibold capitals.
    static let typeLabel: CGFloat = 10.5
    /// Paths.
    static let typeCode: CGFloat = 10

    // MARK: Space

    /// Between two rows of a list.
    static let rowGap: CGFloat = 2
    /// Under a heading, before its rows.
    static let spaceLabel: CGFloat = 10
    /// Over and under a line.
    static let spaceDivider: CGFloat = 14
    /// Between two blocks of a window.
    static let spaceBlock: CGFloat = 20
    /// An icon is drawn about this much inside its box. A row's icon moves
    /// left by it, so the drawing starts on the edge, not the empty box.
    static let iconInset: CGFloat = 3
    /// A row's hover fill starts this far from the window's edge.
    static let rowInset: CGFloat = 10
    /// The one left edge, and its mirror on the right (22 Dec 2026): every
    /// title, heading, icon and line starts here, every number, switch and
    /// glyph ends on the other side. The same in both windows.
    static let edge: CGFloat = 20
    /// Inside a row: from its fill's edge to its content (`edge - rowInset`).
    static let rowPadding: CGFloat = 10
    static let heightRow: CGFloat = 28
    /// A row with a second line: an agent on the card.
    static let heightTallRow: CGFloat = 40
    /// The small switch at the end of a row; a row with none leaves its room,
    /// so the numbers before it stay in one column.
    static let switchWidth: CGFloat = 28

    // MARK: Corners and lines

    static let radiusRow: CGFloat = 6
    static let radiusCard: CGFloat = 9
    /// Both windows: the panel (when mcpock draws it) and the card.
    static let radiusWindow: CGFloat = 13
    static let hairline: CGFloat = 1

    // MARK: Icons

    /// What an agent's logo is drawn in (`AgentBadgeView.logoScale` of its box).
    static let iconRow: CGFloat = 15
    /// What a server's icon is drawn in: the size of the name beside it
    /// (18 Dec, Kika: "can you make the servers icons bit smaller? feels too
    /// big"). Its box stays `iconBox`, so names still line up.
    static let iconServer: CGFloat = 12.5
    /// The box that icon sits in, so names line up in both lists.
    static let iconBox: CGFloat = 20
    /// From the icon's box to the name.
    static let iconGap: CGFloat = 10
    /// A footer's glyphs: the size of the words beside them (Kika, 22 Dec
    /// 2026: "smaller icons so they fit the text size").
    static let iconFooter: CGFloat = typeNote

    // MARK: Hover

    static let hoverIn: TimeInterval = 0.12
    static let hoverOut: TimeInterval = 0.22

    // MARK: Fonts

    static let rowFont = Font.system(size: typeRow)
    static let noteFont = Font.system(size: typeNote)
    static let labelFont = Font.system(size: typeLabel, weight: .semibold)
    /// Values are digits: they keep their width as they change.
    static let valueFont = Font.system(size: typeValue).monospacedDigit()
    /// The same font for AppKit, to measure a column before it is drawn.
    static let valueNSFont = NSFont.monospacedDigitSystemFont(ofSize: typeValue, weight: .regular)

    /// The widest of `strings` in the value font, rounded up: a column's
    /// width, so every row's digits end on one line.
    static func valueWidth(_ strings: [String]) -> CGFloat {
        let attributes: [NSAttributedString.Key: Any] = [.font: valueNSFont]
        let widest = strings.map { ($0 as NSString).size(withAttributes: attributes).width }.max() ?? 0
        return widest.rounded(.up)
    }
}

extension View {
    /// Hover by the rules: colour only, quick in and slower out.
    func tokenHover(_ isHovered: Binding<Bool>) -> some View {
        onHover { inside in
            withAnimation(.easeOut(duration: inside ? Tokens.hoverIn : Tokens.hoverOut)) {
                isHovered.wrappedValue = inside
            }
        }
    }
}

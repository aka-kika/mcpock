import SwiftUI

/// The top of the panel, on both tabs (the polish round, 1.19, Kika's pick
/// from three mockups, 12 Dec): three numbers, Servers, Tools on and Calls,
/// in three equal cells over the whole width. Everything in a cell is
/// centred, a thin line stands between two cells, and the space left of the
/// first cell is the space right of the last. Each cell has the same rhythm:
/// a small label, the number, one grey line of about the same length.
///
/// The list's two value columns stand under the third cell
/// (`ServerColumns`), so the block and the list share their lines.
///
/// What needs her is not a number here any more. With nothing to do there is
/// nothing to read; with something, one line under the numbers says how many
/// and what kind, with the worst state's mark, and a click shows only those.
struct OverviewView: View {
    let overview: PanelOverview
    let theme: ThemeColors
    /// The attention toggle is on: the line's click goes back to all.
    var showsOnlyNeeds = false
    /// Flips the attention toggle, as the footer's glyph does.
    var toggleNeeds: () -> Void = {}

    /// Label, number, grey line, and the thin bar under them (1.21).
    static let numbersHeight: CGFloat = 52 + barsHeight
    /// The thin bars: a gap, then 10 pt for the tallest day.
    static let barsHeight: CGFloat = 4 + sparkHeight
    static let sparkHeight: CGFloat = 10
    static let barWidth: CGFloat = 74
    static let barThickness: CGFloat = 3
    /// The thin line between two cells.
    static let ruleHeight: CGFloat = 36
    /// The "2 need you" line, with the gap over it.
    static let needsHeight: CGFloat = Tokens.spaceLabel + Tokens.heightRow

    static func height(needsYou: Bool) -> CGFloat {
        Tokens.spaceDivider + numbersHeight + (needsYou ? needsHeight : 0) + Tokens.spaceDivider
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Three cells of one third each (116 pt in the 380 pt panel); the
            // rules lie on the cells' edges and take no room of their own,
            // so the edges stay on the grid.
            HStack(alignment: .center, spacing: 0) {
                number("Servers", value: "\(overview.inUse)", line: overview.inUseLine) {
                    shareBar(overview.fineShare).help(overview.fineHelp)
                }
                number("Tools on", value: "\(overview.toolsOn)", line: overview.toolsOnLine,
                       spoken: overview.toolsOnSpoken) {
                    shareBar(overview.toolsOnShare).help(overview.toolsOnHelp)
                }
                .overlay(alignment: .leading) { rule }
                number("Calls", value: overview.callsText, line: overview.callsLine,
                       quiet: overview.calls == nil) {
                    spark(overview.callsPerDay).help(overview.callsPerDayHelp)
                }
                .overlay(alignment: .leading) { rule }
            }
            .frame(height: Self.numbersHeight)
            .padding(.horizontal, Tokens.edge)
            if let title = overview.needYouTitle {
                NeedsYouLine(title: title, detail: overview.needLine,
                             state: overview.hasBroken ? .broken : .degraded,
                             isOn: showsOnlyNeeds, theme: theme, action: toggleNeeds)
                    .padding(.horizontal, Tokens.rowInset)
                    .padding(.top, Tokens.spaceLabel)
            }
        }
        .padding(.vertical, Tokens.spaceDivider)
    }

    private var rule: some View {
        Rectangle()
            .fill(theme.divider)
            .frame(width: Tokens.hairline, height: Self.ruleHeight)
            .accessibilityHidden(true)
    }

    /// A thin bar: how much of the whole (1.21, Kika's pick: "thin bars
    /// under the numbers"). Greys only: the state's color stays on the rows.
    private func shareBar(_ share: Double?) -> some View {
        ZStack(alignment: .leading) {
            Capsule().fill(theme.divider)
            if let share {
                Capsule().fill(theme.textSecondary)
                    .frame(width: max(Self.barThickness, Self.barWidth * min(max(share, 0), 1)))
            }
        }
        .frame(width: Self.barWidth, height: Self.barThickness)
        .opacity(share == nil ? 0 : 1)
        .frame(height: Self.sparkHeight, alignment: .bottom)
        .contentShape(Rectangle())
    }

    /// One thin bar per day, the tallest day 10 pt high, a day with no call
    /// a 1 pt stub.
    private func spark(_ days: [Int]) -> some View {
        let top = max(days.max() ?? 0, 1)
        return HStack(alignment: .bottom, spacing: days.count > 10 ? 1 : 3) {
            ForEach(days.indices, id: \.self) { index in
                RoundedRectangle(cornerRadius: 0.75, style: .continuous)
                    .fill(theme.textTertiary)
                    .frame(height: max(1, Self.sparkHeight * CGFloat(days[index]) / CGFloat(top)))
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(width: Self.barWidth, height: Self.sparkHeight, alignment: .bottom)
        .contentShape(Rectangle())
    }

    private func number<Bar: View>(_ label: String, value: String, line: String, quiet: Bool = false,
                                   spoken: String? = nil, @ViewBuilder bar: () -> Bar) -> some View {
        VStack(alignment: .center, spacing: 0) {
            Text(label)
                .font(Tokens.noteFont)
                .foregroundStyle(theme.textTertiary)
                .lineLimit(1)
                .frame(height: 14, alignment: .top)
            Text(value)
                .font(.system(size: Tokens.typeNumber, weight: .semibold).monospacedDigit())
                .foregroundStyle(quiet ? theme.textTertiary : theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(height: 24, alignment: .center)
            Text(line.isEmpty ? " " : line)
                .font(Tokens.noteFont)
                .foregroundStyle(theme.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(height: 14, alignment: .bottom)
            bar()
                .padding(.top, Self.barsHeight - Self.sparkHeight)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([label, spoken ?? value, line].filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

/// "2 need you   1 broken · 1 sign-in": there only when something needs her.
/// The mark carries the colour, the words stay in the text greys (her pick
/// for Light, 10 Nov). One row, like a list row: a click shows only what
/// needs her, a second click shows everything again.
private struct NeedsYouLine: View {
    let title: String
    let detail: String
    let state: HealthState
    let isOn: Bool
    let theme: ThemeColors
    let action: () -> Void
    @State private var isHovered = false

    private var help: String {
        isOn ? "Showing what needs you. Click to show everything" : "Show only what needs you"
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: Tokens.iconGap) {
                HealthMark(state: state, theme: theme)
                    .frame(width: Tokens.iconBox, height: Tokens.iconBox)
                Text(title)
                    .font(.system(size: Tokens.typeRow, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                Text(detail)
                    .font(Tokens.valueFont)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, Tokens.rowPadding)
            .frame(height: Tokens.heightRow)
            .background {
                RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous)
                    .fill(isOn ? theme.rowSelected : (isHovered ? theme.rowHighlight : .clear))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tokenHover($isHovered)
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, detail].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityHint(help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

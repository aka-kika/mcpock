import SwiftUI

/// The top of the panel, on both tabs (the polish round, 1.19, Kika's pick):
/// three numbers with no boxes around them, Servers, Tools on and Calls. Each
/// has the same rhythm: a small label, the number, one grey line. Space keeps
/// them apart, not outlines.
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

    /// Label, number, grey line.
    static let numbersHeight: CGFloat = 52
    /// The "2 need you" line, with the gap over it.
    static let needsHeight: CGFloat = Tokens.spaceLabel + Tokens.heightRow

    static func height(needsYou: Bool) -> CGFloat {
        Tokens.spaceDivider + numbersHeight + (needsYou ? needsHeight : 0) + Tokens.spaceDivider
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                number("Servers", value: "\(overview.inUse)", line: overview.inUseLine)
                number("Tools on", value: "\(overview.toolsOn)", line: overview.toolsOnLine,
                       spoken: overview.toolsOnSpoken)
                number("Calls", value: overview.callsText, line: overview.callsLine,
                       quiet: overview.calls == nil)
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

    private func number(_ label: String, value: String, line: String, quiet: Bool = false,
                        spoken: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 0) {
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
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

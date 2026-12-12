import SwiftUI

/// What a row can ask the panel to do. One value instead of five closures;
/// `PanelState.rowActions(for:)` builds it for both tabs.
struct ServerRowActions {
    let select: () -> Void
    let checkAgain: () -> Void
    let hide: () -> Void
    let togglePause: () -> Void
    /// "Allow this file" for a row waiting on a scan-only file's OK (r3 f9f2).
    let allowFile: () -> Void
    let togglePin: () -> Void
    /// "Mark as Intended" (true) / "Unmark as Intended" (false) (1.5.2).
    let setIntended: (Bool) -> Void
    /// "Ask an Agent" (1.5.3): a prompt that asks an agent to investigate and advise.
    let askAgent: () -> Void
}

/// One server in the list (premium look, 22 Nov; the polish round, 1.19): its
/// mono icon, which also carries the state, the name, pin, and on the right
/// its calls in the Usage window and its tool count, each in its own column;
/// for a row that needs you, a short reason in the state's colour underneath.
/// Tools and the full error are on the detail card, so the row never expands.
struct ServerRowView: View {
    let group: ServerGroup
    let theme: ThemeColors
    let isPinned: Bool
    let isSelected: Bool
    /// Being re-checked on its own (Check again): the health mark spins.
    var isChecking = false
    /// An agent asks about this server (1.16): a small dot after the name.
    var asksYou = false
    /// The row's values: "312 calls" and "5/7 tools".
    var counts = RowCounts(tools: 0)
    /// The list's two columns, so every row's digits end on one line.
    var columns = ServerColumns()
    let actions: ServerRowActions
    @State private var isHovered = false

    /// Where the second line starts: under the name, past the icon and its gap.
    static let noteIndent: CGFloat = Tokens.iconBox + Tokens.iconGap

    var body: some View {
        Button(action: actions.select) {
            VStack(alignment: .leading, spacing: Tokens.rowGap) {
                HStack(spacing: Tokens.iconGap) {
                    // The icon carries the state (22 Nov): no dot on a fine server.
                    ServerIconView(icon: ServerIcons.icon(for: group), theme: theme,
                                   badge: ServerIconView.badgeState(for: HealthMark.markState(for: group)),
                                   checking: isChecking, word: HealthMark.word(for: group))

                    Text(group.name)
                        .font(Tokens.rowFont)
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if asksYou {
                        Circle()
                            .fill(theme.textSecondary)
                            .frame(width: 6, height: 6)
                            .help("An agent asks you about this server: open its card")
                            .accessibilityLabel("An agent asks you about it")
                    }

                    if isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(theme.textTertiary)
                            .accessibilityLabel("Pinned")
                    }

                    Spacer(minLength: 6)

                    // A row that needs you shows Check again under the pointer:
                    // before, it lived only on the card, the right-click menu
                    // and Cmd-R (open loop 2026-10-10, r3 50f1).
                    if isHovered && PanelSections.needsYou(group) {
                        Button(action: actions.checkAgain) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: Tokens.typeNote, weight: .medium))
                                .foregroundStyle(theme.textSecondary)
                                .frame(width: 18, height: 18)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(CardAction.checkAgain.title)
                        .accessibilityLabel(CardAction.checkAgain.title)
                    }

                    // Two values (1.19, Kika: "im missing where we have the
                    // numbers of calls per server"): the calls, then the tools.
                    ServerRowValues(counts: counts, columns: columns, theme: theme,
                                    noTools: Self.showsNoTools(group), extraHelp: Self.usedBy(group))
                }
                .frame(height: Tokens.iconBox)

                if let note = ShortReason.line(for: group) {
                    Text(note)
                        .font(Tokens.noteFont)
                        .foregroundStyle(noteColor)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.leading, Self.noteIndent)
                }
            }
            .padding(.horizontal, Tokens.rowPadding)
            .padding(.vertical, (Self.minHeight - Tokens.iconBox) / 2)
            .frame(maxWidth: .infinity, minHeight: Self.minHeight, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous)
                    .fill(fill)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tokenHover($isHovered)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(named: CardAction.checkAgain.title, actions.checkAgain)
        .contextMenu { ServerContextMenu(group: group, isPinned: isPinned, actions: actions) }
    }

    /// Every row is at least this tall, so one-line rows line up.
    static let minHeight: CGFloat = Tokens.heightRow

    /// A broken server that never gave its tools reads "No tools" (22 Nov,
    /// Kika's pick), where a lone dim call count used to stand.
    static func showsNoTools(_ group: ServerGroup) -> Bool {
        group.state == .broken && group.tools.isEmpty
    }

    /// "Used by Claude Code, Cursor": the tooltip's second line, now that the
    /// agent icons left the row.
    static func usedBy(_ group: ServerGroup) -> String? {
        let agents = group.agents.map(AgentBadge.displayLabel)
        return agents.isEmpty ? nil : "Used by " + agents.joined(separator: ", ")
    }

    private var fill: Color {
        if isSelected { return theme.rowSelected }
        return isHovered ? theme.rowHighlight : .clear
    }

    private var noteColor: Color {
        // Not checked here is calm, like its dash (r3 b964, 5f42).
        if group.notCheckedHere { return theme.textSecondary }
        switch group.state {
        case .broken: return theme.badText
        case .degraded: return theme.warnText
        // "Off in Cursor" is her choice, not a warning.
        case .healthy: return group.attentionWhileHealthy ? theme.warnText : theme.textTertiary
        case .unknown, .selfManaged, .paused, .off: return theme.textTertiary
        case .needsApp: return theme.textSecondary
        }
    }

}

/// The Servers list's two value columns (1.19), measured once for the whole
/// list: each number is set flush right in its column and each word starts
/// on one line under the other, so 45 rows read as a table without a grid.
struct ServerColumns: Equatable {
    /// The calls column's number width; nil leaves the column out (Usage
    /// off, or nothing counted yet).
    var callsNumber: CGFloat? = nil
    /// The tools column's number width ("28/30").
    var toolsNumber: CGFloat = 0

    static let callsUnit = Tokens.valueWidth(["calls"])
    static let toolsUnit = Tokens.valueWidth(["tools"])
    /// Between a number and its word.
    static let unitGap: CGFloat = 3
    /// Between the two columns.
    static let gap: CGFloat = 12

    /// The whole tools column, for "No tools".
    var toolsWidth: CGFloat { toolsNumber + Self.unitGap + Self.toolsUnit }

    static func measure(_ counts: [RowCounts]) -> ServerColumns {
        let calls = counts.compactMap(\.callsNumber)
        return ServerColumns(
            callsNumber: calls.isEmpty ? nil : Tokens.valueWidth(calls + [RowCounts.noCount]),
            toolsNumber: Tokens.valueWidth(counts.compactMap(\.toolsNumber))
        )
    }
}

/// A server row's right side: "312 calls" and "5/7 tools", each number and
/// each word in its own fixed column. A server whose agents keep no record
/// shows a dash where the calls would be, never a 0.
struct ServerRowValues: View {
    let counts: RowCounts
    let columns: ServerColumns
    let theme: ThemeColors
    /// "No tools", in the broken text tone, in place of the tool count.
    var noTools = false
    /// A second tooltip line ("Used by Claude Code, Cursor").
    var extraHelp: String? = nil

    private var help: String {
        var lines = [noTools ? "No tools: it never answered" : counts.toolsHelp]
        if columns.callsNumber != nil || counts.calls != nil { lines.append(counts.callsHelp) }
        lines.append(extraHelp ?? "")
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    var body: some View {
        HStack(spacing: ServerColumns.gap) {
            if let width = columns.callsNumber {
                cell(number: counts.callsNumber ?? RowCounts.noCount, unit: counts.callsNumber == nil ? "" : counts.callsUnit,
                     numberWidth: width, unitWidth: ServerColumns.callsUnit,
                     numberColor: counts.callsNumber == nil ? theme.textDim : theme.textSecondary)
            }
            if noTools {
                Text("No tools")
                    .font(Tokens.valueFont)
                    .foregroundStyle(theme.badText)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(width: columns.toolsWidth, alignment: .trailing)
            } else {
                cell(number: counts.toolsNumber ?? "", unit: counts.toolsNumber == nil ? "" : counts.toolsUnit,
                     numberWidth: columns.toolsNumber, unitWidth: ServerColumns.toolsUnit,
                     numberColor: theme.textSecondary)
            }
        }
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(help)
    }

    private func cell(number: String, unit: String, numberWidth: CGFloat, unitWidth: CGFloat,
                      numberColor: Color) -> some View {
        HStack(spacing: ServerColumns.unitGap) {
            Text(number)
                .foregroundStyle(numberColor)
                .lineLimit(1)
                .fixedSize()
                .frame(width: numberWidth, alignment: .trailing)
            Text(unit)
                .foregroundStyle(theme.textTertiary)
                .lineLimit(1)
                .fixedSize()
                .frame(width: unitWidth, alignment: .leading)
        }
        .font(Tokens.valueFont)
    }
}

/// A row's one value on the Agents tab (premium look, 22 Nov, Kika's picks):
/// the count in words, "5/7 tools", "29 servers", or "No tools" for a broken
/// server that never gave any. One view for the agents' own rows and the
/// servers inside them; the calls are in the tooltip there. The Servers list
/// has two columns instead (`ServerRowValues`).
struct RowCountsLabel: View {
    let counts: RowCounts
    let theme: ThemeColors
    var size: CGFloat = Tokens.typeValue
    /// "No tools", in the broken text tone, in place of the count.
    var noTools = false
    /// A second tooltip line ("Used by Claude Code, Cursor").
    var extraHelp: String? = nil

    private var help: String {
        [noTools ? "No tools: it never answered" : counts.help, extraHelp ?? ""]
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    var body: some View {
        if let text = noTools ? "No tools" : counts.words {
            Text(text)
                .font(.system(size: size).monospacedDigit())
                .foregroundStyle(noTools ? theme.badText : theme.textSecondary)
                .lineLimit(1)
                .fixedSize()
                .help(help)
                .accessibilityLabel(help)
        }
    }
}

/// A server's right-click menu, the same in the Servers tab, inside an open
/// agent and on the card's title (round 5). Kept from v1.4: pause, hide, copy;
/// round 5 added Check again (the card's button, so it spins there too).
/// 1.13: Copy Errors (only with an error) and Ask an Agent (only for a row
/// that needs you); Copy All Problems lives on the agent rows and the footer.
/// A row marked as intended offers only Unmark as Intended, never Mark again.
struct ServerContextMenu: View {
    let group: ServerGroup
    let isPinned: Bool
    let actions: ServerRowActions

    var body: some View {
        if group.awaitsFileOK {
            Button(action: actions.allowFile) {
                Label(CardAction.allowFile.title, systemImage: CardAction.allowFile.systemImage)
            }
        }
        if group.state == .paused {
            if group.isPausedByUser {
                Button(action: actions.togglePause) { Label("Resume checks", systemImage: "play.circle") }
            }
        } else {
            Button(action: actions.checkAgain) { Label("Check again", systemImage: "arrow.clockwise") }
            Button(action: actions.togglePause) { Label("Pause checks", systemImage: "pause.circle") }
        }
        Button(action: actions.togglePin) {
            if isPinned {
                Label("Unpin", systemImage: "pin.slash")
            } else {
                Label("Pin to top", systemImage: "pin")
            }
        }
        Button(action: actions.hide) { Label("Hide this server", systemImage: "eye.slash") }
        if let item = MenuText.intendedItem(for: group) {
            Button { actions.setIntended(item.marks) } label: {
                Label(item.title, systemImage: item.systemImage)
            }
        }
        if MenuText.copyError(for: group) != nil || ServerReport.canAskAgent(group) {
            Divider()
        }
        if let errors = MenuText.copyError(for: group) {
            Button { PanelState.copyToPasteboard(errors) } label: {
                Label(MenuText.copyErrorsTitle, systemImage: "exclamationmark.bubble")
            }
        }
        if ServerReport.canAskAgent(group) {
            Button(action: actions.askAgent) {
                Label(MenuText.askAgentTitle, systemImage: "text.bubble")
            }
        }
    }
}

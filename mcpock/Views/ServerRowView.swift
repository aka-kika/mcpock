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
    /// True when the prompt went on the clipboard.
    let askAgent: () -> Bool
    /// Opens the card on "Compare setups" (1.21, the row's button).
    var compare: () -> Void = {}

    /// Runs a row's next step (`RowStep`). True when it copied something.
    @discardableResult
    func run(_ step: RowStep) -> Bool {
        switch step {
        case .allowFile: allowFile()
        case .checkAgain: checkAgain()
        case .askAgent: return askAgent()
        case .compare: compare()
        }
        return false
    }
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

                    Spacer(minLength: 8)

                    let step = RowStep.step(for: group)
                    // A row that needs you shows Check again under the pointer:
                    // before, it lived only on the card, the right-click menu
                    // and Cmd-R (open loop 2026-10-10, r3 50f1). Not beside a
                    // button that says the same.
                    if isHovered && PanelSections.needsYou(group) && step != .checkAgain {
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

                    if let step {
                        // Its next step, in place of the numbers (1.21,
                        // Kika's pick: "a button on the row").
                        RowStepButton(step: step, busy: isChecking, theme: theme) { actions.run(step) }
                    } else {
                        // Two values (1.19, Kika: "im missing where we have the
                        // numbers of calls per server"): the calls, then the tools.
                        ServerRowValues(counts: counts, columns: columns, theme: theme,
                                        noTools: Self.showsNoTools(group), extraHelp: Self.usedBy(group))
                    }
                }
                .frame(height: Tokens.iconBox)

                if let note = ShortReason.line(for: group) {
                    NoteLine(note: note, color: noteColor)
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

/// A needs-you row's next step: a small neutral button, never the accent.
/// "Ask an agent" says "Copied" for a moment after it put the prompt on the
/// clipboard.
struct RowStepButton: View {
    let step: RowStep
    /// The row is being checked: Check again waits.
    var busy = false
    let theme: ThemeColors
    /// The one main action where it stands (Needs you): ink on the paper's colour.
    var prominent = false
    /// Runs the step; true when it copied something.
    let action: () -> Bool
    @State private var isHovered = false
    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    static let height: CGFloat = 20

    var body: some View {
        Button {
            guard action() else { return }
            copied = true
            resetTask?.cancel()
            resetTask = Task {
                try? await Task.sleep(for: .seconds(1.6))
                guard !Task.isCancelled else { return }
                copied = false
            }
        } label: {
            Text(copied ? RowStep.copiedTitle : step.title)
                .font(.system(size: Tokens.typeNote, weight: .medium))
                .foregroundStyle(busy ? theme.textTertiary : (prominent ? theme.background : theme.textPrimary))
                .lineLimit(1)
                .padding(.horizontal, 9)
                .frame(height: Self.height)
                // Soft, with no frame (the mocks, 22 Dec 2026); the main one in ink.
                .background {
                    RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous)
                        .fill(prominent && !busy ? theme.textPrimary : Color.primary.opacity(isHovered && !busy ? 0.13 : 0.085))
                        .opacity(prominent && isHovered ? 0.85 : 1)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy && step == .checkAgain)
        .tokenHover($isHovered)
        .fixedSize()
        .help(step.help)
        .accessibilityLabel(step.title)
        .onDisappear { resetTask?.cancel() }
    }
}

/// The Servers list's two value columns (1.19), measured once for the whole
/// list: every value ("312 calls", "5/7 tools") ends on the same line as the
/// ones above and below it, so 45 rows read as a table without a grid.
struct ServerColumns: Equatable {
    /// The calls column's width; nil leaves the column out (Usage off, or
    /// nothing counted yet).
    var calls: CGFloat? = nil
    /// The tools column's width ("28/30 tools", and never less than "No tools").
    var tools: CGFloat = 0

    /// Between the two columns.
    static let gap: CGFloat = 8
    /// The tools column is never narrower than half a cell of the three
    /// numbers on top (`OverviewView`): with the gap, both columns then
    /// stand under the third cell (Kika's pick, 12 Dec).
    static let toolsMinimum: CGFloat = 58

    static func measure(_ counts: [RowCounts]) -> ServerColumns {
        let calls = counts.compactMap { row in row.callsNumber.map { "\($0) \(row.callsUnit)" } }
        let tools = counts.compactMap { row in row.toolsNumber.map { "\($0) \(row.toolsUnit)" } }
        return ServerColumns(
            calls: calls.isEmpty ? nil : Tokens.valueWidth(calls),
            tools: max(Tokens.valueWidth(tools + [ServerRowValues.noToolsText]), toolsMinimum)
        )
    }
}

/// A server row's right side: "312 calls" and "5/7 tools", each flush right
/// in its own column, the number a step darker than its word. A cell with
/// nothing to say holds a dash, never a 0 and never a gap: no call record,
/// or no tool list yet (slow, signed out, paused).
struct ServerRowValues: View {
    let counts: RowCounts
    let columns: ServerColumns
    let theme: ThemeColors
    /// "No tools", in the broken text tone, in place of the tool count.
    var noTools = false
    /// A second tooltip line ("Used by Claude Code, Cursor").
    var extraHelp: String? = nil

    static let noToolsText = "No tools"

    private var help: String {
        var lines = [noTools ? "No tools: it never answered" : (counts.toolsNumber == nil ? "No tool list yet" : counts.toolsHelp)]
        if columns.calls != nil || counts.calls != nil { lines.append(counts.callsHelp) }
        if !noTools { lines.append(counts.sizeHelp) }
        lines.append(extraHelp ?? "")
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    var body: some View {
        HStack(spacing: ServerColumns.gap) {
            if let width = columns.calls {
                cell(number: counts.callsNumber, unit: counts.callsUnit, width: width)
            }
            if noTools {
                Text(Self.noToolsText)
                    .font(Tokens.valueFont)
                    .foregroundStyle(theme.badText)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(width: columns.tools, alignment: .trailing)
            } else {
                cell(number: counts.toolsNumber, unit: counts.toolsUnit, width: columns.tools)
            }
        }
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(help)
    }

    /// One value, or the dash when there is none.
    private func cell(number: String?, unit: String, width: CGFloat) -> some View {
        Group {
            if let number {
                Text(number).foregroundStyle(theme.textSecondary)
                    + Text(" \(unit)").foregroundStyle(theme.textTertiary)
            } else {
                Text(RowCounts.noCount).foregroundStyle(theme.textDim)
            }
        }
        .font(Tokens.valueFont)
        .lineLimit(1)
        .fixedSize()
        .frame(width: width, alignment: .trailing)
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
            Button { _ = actions.askAgent() } label: {
                Label(MenuText.askAgentTitle, systemImage: "text.bubble")
            }
        }
    }
}

/// The small line under a row's name. A folder in it is a folder icon and
/// the bare name ("[folder] shop"), no longer the words "In folder shop"
/// (18 Dec, Kika: "maybe a folder icon. now its just more text"). The whole
/// sentence is the tooltip and what VoiceOver reads.
struct NoteLine: View {
    let note: String
    let color: Color

    var body: some View {
        let parts = ShortReason.parts(of: note)
        Group {
            if let folders = parts.folders {
                let lead = parts.text.map { $0 + ShortReason.noteSeparator } ?? ""
                Text("\(Text(verbatim: lead))\(Image(systemName: "folder")) \(Text(verbatim: folders))")
                    .help(note)
            } else {
                Text(verbatim: note)
            }
        }
        .font(Tokens.noteFont)
        .foregroundStyle(color)
        .lineLimit(1)
        .truncationMode(.tail)
        .accessibilityLabel(note)
    }
}

import SwiftUI

/// Hiding tools as one grid (redesign, 22 Dec 2026, Kika's lean in the mock:
/// "one grid, all agents"): the server's tools down, the agents that can
/// hide single tools across, a dot where they meet. A full dot: that agent
/// sees the tool; an empty one: it is hidden there. A press changes the dot
/// but writes nothing: the change waits in the bar under the card until
/// Review, which opens the same plan sheet as always, one agent at a time.
/// A change leaves the bar once the agent's file says the same.
struct ToolGridColumn: Identifiable, Equatable {
    /// The declaration (`GroupSource.configID`).
    let id: String
    let agent: String
    let label: String
}

extension PanelState {
    /// The columns: every declaration of the server whose agent can hide single tools.
    func toolGridColumns(for group: ServerGroup) -> [ToolGridColumn] {
        let hidden = hiddenTools(for: group.name)
        var seen = Set<String>()
        return group.sources.compactMap { source in
            guard hidden[source.configID] != nil, !source.isOff, seen.insert(source.configID).inserted else { return nil }
            return ToolGridColumn(id: source.configID, agent: source.agent, label: source.label)
        }
    }

    /// Hidden in that declaration: the draft when she changed it, else the file.
    func toolIsHidden(_ tool: String, column: String, server: String) -> Bool {
        if let draft = toolDraft[server]?[ToolDraft.key(column, tool)] { return draft }
        return hiddenTools(for: server)[column]?.contains(tool) ?? false
    }

    /// A press on a dot: the other way round, in the draft only.
    func flipToolInDraft(_ tool: String, column: String, server: String) {
        let draft = ToolDraft.flipped(toolDraft[server] ?? [:], tool: tool, column: column, onFile: hiddenTools(for: server))
        toolDraft[server] = draft.isEmpty ? nil : draft
    }

    /// The draft's changes that the files do not say yet, by declaration.
    func pendingToolChanges(server: String) -> [String: (hide: [String], show: [String])] {
        ToolDraft.pending(toolDraft[server] ?? [:], onFile: hiddenTools(for: server))
    }

    func pendingToolChangeCount(server: String) -> Int {
        pendingToolChanges(server: server).values.reduce(0) { $0 + $1.hide.count + $1.show.count }
    }

    /// Review: the plan sheet for the first agent with changes.
    func reviewToolDraft(server: String, order: [ToolGridColumn]) {
        let pending = pendingToolChanges(server: server)
        guard let column = order.first(where: { pending[$0.id] != nil }), let change = pending[column.id] else { return }
        askToolSwitch(server, hide: change.hide, show: change.show, configIDs: [column.id])
    }

    func undoToolDraft(server: String) { toolDraft[server] = nil }
}

/// The grid's draft, pure (`ToolDraftTests`): by "declaration\u{1F}tool", true hides.
enum ToolDraft {
    static func flipped(_ draft: [String: Bool], tool: String, column: String,
                        onFile: [String: Set<String>]) -> [String: Bool] {
        let key = key(column, tool)
        let fileHides = onFile[column]?.contains(tool) ?? false
        let now = draft[key] ?? fileHides
        var out = draft
        // Back to what the file says: nothing left to save for it.
        out[key] = !now == fileHides ? nil : !now
        return out
    }

    /// What the files do not say yet: a change the file already has (saved,
    /// or made in the agent) drops out by itself.
    static func pending(_ draft: [String: Bool], onFile: [String: Set<String>]) -> [String: (hide: [String], show: [String])] {
        var out: [String: (hide: [String], show: [String])] = [:]
        for (key, hide) in draft {
            let (column, tool) = split(key)
            guard (onFile[column]?.contains(tool) ?? false) != hide else { continue }
            var entry = out[column] ?? ([], [])
            if hide { entry.hide.append(tool) } else { entry.show.append(tool) }
            out[column] = entry
        }
        return out.mapValues { ($0.hide.sorted(), $0.show.sorted()) }
    }

    static func key(_ column: String, _ tool: String) -> String { column + "\u{1F}" + tool }
    static func split(_ key: String) -> (String, String) {
        let parts = key.components(separatedBy: "\u{1F}")
        return (parts.first ?? "", parts.dropFirst().joined(separator: "\u{1F}"))
    }
}

/// The grid's top line: "26 tools", then each agent's badge with how many it sees.
struct ToolGridHeader: View {
    let columns: [ToolGridColumn]
    let tools: [String]
    let server: String
    @Bindable var state: PanelState
    let theme: ThemeColors

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            Text("Seen by")
                .font(Tokens.noteFont)
                .foregroundStyle(theme.textTertiary)
            Spacer(minLength: 4)
            ForEach(columns) { column in
                let seen = tools.filter { !state.toolIsHidden($0, column: column.id, server: server) }.count
                VStack(spacing: 2) {
                    AgentBadgeView(badge: AgentBadge.forLabel(column.agent), theme: theme, size: 16)
                    Text("\(seen)")
                        .font(.system(size: Tokens.typeCode).monospacedDigit())
                        .foregroundStyle(theme.textTertiary)
                }
                .frame(width: ToolGridRow.columnWidth)
                .help("\(AgentBadge.displayLabel(column.label)) sees \(seen) of \(tools.count) tools")
            }
        }
    }
}

/// One tool: its name and calls, then a dot per agent.
struct ToolGridRow: View {
    let row: CardText.ToolRow
    let columns: [ToolGridColumn]
    let server: String
    @Bindable var state: PanelState
    let theme: ThemeColors

    static let columnWidth: CGFloat = 32
    static let dot: CGFloat = 13

    var body: some View {
        HStack(spacing: 0) {
            Text(row.tool.name)
                .font(.system(size: Tokens.typeCode, design: .monospaced))
                .foregroundStyle(theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(row.tool.description.isEmpty ? row.tool.name : row.tool.description)
            Spacer(minLength: 6)
            if let calls = row.calls, calls > 0 {
                Text(RowCounts.grouped(calls))
                    .font(.system(size: Tokens.typeCode).monospacedDigit())
                    .foregroundStyle(theme.textTertiary)
                    .help("\(calls) call\(calls == 1 ? "" : "s")")
            }
            ForEach(columns) { column in
                dot(column)
                    .frame(width: Self.columnWidth)
            }
        }
        .frame(minHeight: 24)
        .textSelection(.enabled)
    }

    private func dot(_ column: ToolGridColumn) -> some View {
        let hidden = state.toolIsHidden(row.tool.name, column: column.id, server: server)
        let onFile = state.hiddenTools(for: server)[column.id]?.contains(row.tool.name) ?? false
        let changed = hidden != onFile
        let agent = AgentBadge.displayLabel(column.label)
        return Button { state.flipToolInDraft(row.tool.name, column: column.id, server: server) } label: {
            Circle()
                .fill(hidden ? Color.clear : (changed ? theme.statusDegraded : theme.textSecondary))
                .overlay {
                    Circle().strokeBorder(changed ? theme.statusDegraded : (hidden ? theme.controlStroke : theme.textSecondary),
                                          lineWidth: 1.5)
                }
                .frame(width: Self.dot, height: Self.dot)
                .frame(width: Self.columnWidth, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(changed ? "\(hidden ? "Hide from" : "Show to") \(agent): not saved yet"
            : "\(hidden ? "Hidden from" : "Seen by") \(agent). Press to \(hidden ? "show it" : "hide it")")
        .accessibilityLabel("\(row.tool.name) in \(agent)")
        .accessibilityValue(hidden ? "hidden" : "seen")
    }
}

/// Under the card while the grid has changes the files do not say yet.
struct ToolDraftBar: View {
    let server: String
    let columns: [ToolGridColumn]
    @Bindable var state: PanelState
    let theme: ThemeColors

    static let height: CGFloat = 44

    var body: some View {
        let count = state.pendingToolChangeCount(server: server)
        let agents = state.pendingToolChanges(server: server).count
        VStack(spacing: 0) {
            Rectangle().fill(theme.divider).frame(height: Tokens.hairline)
            HStack(spacing: 8) {
                Circle().fill(theme.statusDegraded).frame(width: 7, height: 7)
                Text(count == 1 ? "1 change, not saved" : "\(count) changes, not saved")
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.textPrimary)
                Spacer()
                CardButton(title: "Undo", help: "Forget these changes", theme: theme) {
                    state.undoToolDraft(server: server)
                }
                .fixedSize()
                CardButton(title: agents > 1 ? "Review (\(agents) agents)" : "Review",
                           help: "See what changes in each agent's file, then save it", theme: theme) {
                    state.reviewToolDraft(server: server, order: columns)
                }
                .fixedSize()
            }
            .padding(.horizontal, 16)
            .frame(maxHeight: .infinity)
        }
        .frame(height: Self.height)
    }
}

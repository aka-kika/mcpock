import SwiftUI

/// Under the map (redesign, 22 Dec 2026, Kika's lean from the mocks: "one at
/// a time"): what needs her, one thing at a time with arrows, its next step
/// and Copy, wherever it comes from (a server, a claude.ai connector, an
/// address typed for an agent managed online). A press on it opens its card
/// and lights it up on the map. With nothing to do: a calm line and what
/// changed this week.
struct MapNeedsView: View {
    let model: MapModel
    let groupsByName: [String: ServerGroup]
    @Bindable var panel: PanelState
    let theme: ThemeColors
    @State private var index = 0

    /// Its fixed height in the panel's budget (`MenuBarPanelView`).
    static let height: CGFloat = 140

    var body: some View {
        Group {
            if model.needs.isEmpty {
                calm
            } else {
                pager
            }
        }
        .padding(.horizontal, Tokens.rowInset)
        .padding(.top, 10)
        .frame(height: Self.height, alignment: .top)
        .onChange(of: model.needs) { _, needs in index = min(index, max(needs.count - 1, 0)) }
    }

    // MARK: - One at a time

    private var pager: some View {
        let needs = model.needs
        let current = min(index, needs.count - 1)
        let id = needs[current]
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("NEEDS YOU")
                    .font(Tokens.labelFont)
                    .tracking(0.6)
                    .foregroundStyle(theme.textTertiary)
                Text("\(current + 1) of \(needs.count)")
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.textTertiary)
                Spacer()
                FooterGlyphButton(systemImage: "chevron.left", title: "Previous", theme: theme) {
                    index = max(0, current - 1)
                }
                .opacity(current == 0 ? 0.35 : 1)
                .disabled(current == 0)
                FooterGlyphButton(systemImage: "chevron.right", title: "Next", theme: theme) {
                    index = min(needs.count - 1, current + 1)
                }
                .opacity(current == needs.count - 1 ? 0.35 : 1)
                .disabled(current == needs.count - 1)
            }
            .padding(.leading, Tokens.rowPadding)
            if let square = model.squares[id] {
                NeedsCard(square: square, model: model, group: groupsByName[square.name], panel: panel, theme: theme,
                          isSelected: panel.mapSelection == .square(id))
                    .id(id)
            }
        }
    }

    // MARK: - Nothing to do

    private var calm: some View {
        let changed = panel.changedRows()
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                HealthMark(state: .healthy, theme: theme)
                Text(MapNeedsText.calmTitle(servers: model.squares.values.filter { $0.kind == .server }.count))
                    .font(Tokens.rowFont)
                    .foregroundStyle(theme.textPrimary)
            }
            .padding(.horizontal, Tokens.rowPadding)
            .frame(height: Tokens.heightRow)
            if !changed.isEmpty {
                Text(ChangeLogText.title(count: changed.count).uppercased())
                    .font(Tokens.labelFont)
                    .tracking(0.6)
                    .foregroundStyle(theme.textTertiary)
                    .padding(.horizontal, Tokens.rowPadding)
                    .padding(.top, 4)
                ForEach(Array(changed.prefix(2))) { row in
                    let group = groupsByName[row.server]
                    ChangedRow(row: row, group: group, theme: theme,
                               select: group == nil ? nil : { panel.selectOnMap(.square(MapModel.serverID(row.server))) })
                }
            }
        }
    }
}

/// The one thing in Needs you: what, where, the next step, its button and Copy.
private struct NeedsCard: View {
    let square: MapModel.Square
    let model: MapModel
    let group: ServerGroup?
    @Bindable var panel: PanelState
    let theme: ThemeColors
    let isSelected: Bool
    @State private var isHovered = false
    @State private var copied = false

    private var connector: ClaudeConnector? {
        square.kind == .connector ? panel.connectors.first { MapModel.connectorID($0.name) == square.id } : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                HealthMark(state: square.state, theme: theme)
                ServerIconView(icon: group.map(ServerIcons.icon(for:)) ?? ServerIcons.icon(name: square.name, targets: square.targets),
                               theme: theme, size: 16, glyphSize: 11)
                Text(square.name)
                    .font(.system(size: Tokens.typeRow, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                    .layoutPriority(1)
                Text(MapNeedsText.place(square, model: model))
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 6)
                Text(word)
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.word(for: square.state))
                    .lineLimit(1)
                    .fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) {
                if let what {
                    Text(what)
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Text(step)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(what == nil ? 2 : 1)
                    .truncationMode(.tail)
                    .help(step)
            }
            .font(Tokens.noteFont)
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                if let group, let rowStep = RowStep.step(for: group) {
                    RowStepButton(step: rowStep, busy: panel.isChecking(group.name), theme: theme) {
                        panel.rowActions(for: group.name).run(rowStep)
                    }
                } else if let connector, connector.needsYou {
                    RowStepButton(step: .askAgent, theme: theme) {
                        PanelState.copyToPasteboard(ConnectorText.askAgentText(connector))
                        return true
                    }
                }
                copyButton
                Spacer()
            }
        }
        .padding(10)
        .background {
            RoundedRectangle(cornerRadius: Tokens.radiusCard, style: .continuous)
                .fill(isHovered || isSelected ? theme.rowSelected : theme.rowHighlight)
        }
        .contentShape(Rectangle())
        .onTapGesture { panel.selectOnMap(isSelected ? nil : .square(square.id)) }
        .tokenHover($isHovered)
        .help(isSelected ? "Its card is open beside the panel" : "Open its card")
        .contextMenu {
            if let group {
                ServerContextMenu(group: group, isPinned: panel.monitor.isPinned(group.name),
                                  actions: panel.rowActions(for: group.name))
            } else if let connector {
                ConnectorMenu(connector: connector)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(square.name): \(word)")
    }

    private var copyButton: some View {
        Button { _ = copy() } label: {
            Label(copied ? "Copied" : "Copy", systemImage: "doc.on.doc")
                .font(.system(size: Tokens.typeNote, weight: .medium))
                .foregroundStyle(theme.textPrimary)
                .padding(.horizontal, 8)
                .frame(height: RowStepButton.height)
                .background {
                    RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous).fill(theme.rowHighlight)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous)
                        .strokeBorder(theme.controlStroke, lineWidth: Tokens.hairline)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Copy what is wrong and what to do")
    }

    @discardableResult
    private func copy() -> Bool {
        let text: String
        if let group {
            text = group.copyText + (NextStep.line(for: group).map { "\n\nWhat to do: \($0)" } ?? "")
        } else if let connector {
            text = ConnectorText.copyText(connector)
        } else {
            text = MapText.onlineCopyText(square, agent: model.agents.first { $0.id == square.agents.first }?.name, reason: nil)
        }
        PanelState.copyToPasteboard(text)
        copied = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            copied = false
        }
        return true
    }

    private var word: String {
        if let group { return HealthMark.word(for: group) }
        if let connector { return connector.word ?? "Needs you" }
        return MapText.onlineWord(square)
    }

    /// What happened, in the row's own short words ("Could not start: command not found").
    private var what: String? {
        if let group { return ShortReason.line(for: group, toolNote: false) }
        if let connector { return connector.said }
        return nil
    }

    private var step: String {
        if let group {
            // The card's step points at the error over it; here the error is the line above.
            let line = NextStep.line(for: group) ?? HealthMark.word(for: group)
            return line.replacingOccurrences(of: "Read its error above: ", with: "Check the error: ")
        }
        if let connector { return ConnectorText.step(for: connector) ?? "" }
        return MapText.onlineChecked
    }
}

enum MapNeedsText {
    static func calmTitle(servers: Int) -> String {
        servers == 1 ? "Nothing needs you. The server answers." : "Nothing needs you. All \(servers) servers answer."
    }

    /// "in Codex", "in ISRAEL", "claude.ai connector", "in 4 agents".
    static func place(_ square: MapModel.Square, model: MapModel) -> String {
        switch square.kind {
        case .connector: return "claude.ai connector"
        case .online: return "in " + (model.agents.first { $0.id == square.agents.first }?.name ?? "an agent online")
        case .server:
            if !square.folders.isEmpty { return "in " + square.folders.map(MapModel.folderName).joined(separator: ", ") }
            let names = square.agents.compactMap { id in model.agents.first { $0.id == id }?.name }
            return names.count > 2 ? "in \(names.count) agents" : "in " + names.joined(separator: ", ")
        }
    }
}

import SwiftUI

/// The live map (redesign, 22 Dec 2026): agents on the left, every server a
/// small logo square on the right, a line from an agent to each server it has.
/// With nothing pressed only the lines to what needs her show, dashed in its
/// colour. Press an agent, a square or a block's title: its card opens beside
/// the panel and its lines light up; the rest steps back. Press the empty
/// map or Esc to let go. `MapModel` says what is there, `MapLayout` where.
struct MapView: View {
    let model: MapModel
    let layout: MapLayout
    let selection: MapSelection?
    /// What matches the search, by agent and square id; nil while she does not search.
    var matches: (agents: Set<String>, squares: Set<String>)? = nil
    let theme: ThemeColors
    let groupsByName: [String: ServerGroup]
    @Bindable var panel: PanelState
    let select: (MapSelection?) -> Void

    private var lit: (agents: Set<String>, squares: Set<String>)? { model.lit(selection) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // The empty map lets go of what is pressed.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { select(nil) }
            lines
                .allowsHitTesting(false)
            ForEach(layout.labels, id: \.group) { label in
                blockTitle(label)
            }
            ForEach(model.agents) { agent in
                if let point = layout.agents[agent.id] { agentNode(agent, at: point) }
            }
            ForEach(model.orderedSquares) { square in
                if let point = layout.squares[square.id] { squareNode(square, at: point) }
            }
        }
        .frame(width: MenuBarPanelView.panelWidth, height: layout.height, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Map of agents and servers")
    }

    // MARK: - Lines

    private var lines: some View {
        let lines = model.lines(for: selection)
        let pressed = selection != nil
        return Canvas { context, _ in
            for line in lines {
                guard let from = layout.agents[line.agent], let to = layout.squares[line.square],
                      let square = model.squares[line.square] else { continue }
                let start = CGPoint(x: from.x + MapLayout.agentBadge / 2, y: from.y)
                let end = CGPoint(x: MapLayout.lineEndX, y: to.y)
                var path = Path()
                path.move(to: start)
                path.addCurve(to: end,
                              control1: CGPoint(x: start.x + 60, y: start.y),
                              control2: CGPoint(x: end.x - 60, y: end.y))
                let problem = square.needsYou
                let color: Color = problem && !line.lit ? statusColor(square.state) : theme.textPrimary
                let opacity: Double = line.lit ? 0.7 : (pressed ? 0.08 : 0.75)
                context.stroke(path, with: .color(color.opacity(opacity)),
                               style: StrokeStyle(lineWidth: line.lit ? 1.4 : 1, lineCap: .round,
                                                  dash: problem && !line.lit ? [3, 3] : []))
            }
        }
        .frame(width: MenuBarPanelView.panelWidth, height: layout.height)
    }

    /// A problem's colour: red when broken, amber for every other thing
    /// that needs her (a healthy server set up differently included).
    private func statusColor(_ state: HealthState) -> Color {
        state == .broken ? theme.statusBroken : theme.statusDegraded
    }

    private func ring(_ state: HealthState, needsYou: Bool, selected: Bool) -> Color? {
        if needsYou { return statusColor(state) }
        return selected ? theme.textPrimary : nil
    }

    // MARK: - Agents

    private func agentNode(_ agent: MapModel.Agent, at point: CGPoint) -> some View {
        let selected = selection == .agent(agent.id)
        let on = lit.map { $0.agents.contains(agent.id) } ?? true
        let matched = matches.map { $0.agents.contains(agent.id) } ?? true
        let width = point.x - Tokens.edge + MapLayout.agentBadge / 2
        return Button { select(selected ? nil : .agent(agent.id)) } label: {
            HStack(spacing: 7) {
                Text(agent.name)
                    .font(.system(size: Tokens.typeNote))
                    .foregroundStyle(selected ? theme.textPrimary : theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                AgentBadgeView(badge: AgentBadge.forLabel(agent.badgeLabel), theme: theme, size: 13)
                    .frame(width: MapLayout.agentBadge, height: MapLayout.agentBadge)
                    .background(Circle().fill(theme.fieldFill))
                    // No colour on an agent (color-60-30-10, 22 Dec 2026): its
                    // problem lines already carry it. Ink only while pressed.
                    .overlay {
                        if selected { Circle().strokeBorder(theme.textPrimary, lineWidth: 1.5) }
                    }
            }
            .frame(width: width, height: MapLayout.agentBadge, alignment: .trailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(on && matched ? 1 : 0.3)
        .help(agentHelp(agent))
        .accessibilityLabel("\(agent.name), \(agent.squares.count) servers")
        .position(x: Tokens.edge + width / 2, y: point.y)
        .animation(.easeOut(duration: Tokens.hoverOut), value: on)
    }

    private func agentHelp(_ agent: MapModel.Agent) -> String {
        let count = agent.squares.count
        let needs = agent.squares.filter { model.squares[$0]?.needsYou == true }.count
        let servers = "\(count) server\(count == 1 ? "" : "s")"
        return needs > 0 ? "\(agent.name): \(servers), \(needs) need\(needs == 1 ? "s" : "") you" : "\(agent.name): \(servers)"
    }

    // MARK: - Squares

    private func squareNode(_ square: MapModel.Square, at point: CGPoint) -> some View {
        let selected = selection == .square(square.id)
        let on = lit.map { $0.squares.contains(square.id) } ?? true
        let matched = matches.map { $0.squares.contains(square.id) } ?? true
        let group = square.kind == .server ? groupsByName[square.name] : nil
        let icon = group.map(ServerIcons.icon(for:)) ?? ServerIcons.icon(name: square.name, targets: square.targets)
        return Button { select(selected ? nil : .square(square.id)) } label: {
            ServerIconView(icon: icon, theme: theme, badge: nil, size: MapLayout.square, glyphSize: 11)
                .frame(width: MapLayout.square, height: MapLayout.square)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(theme.fieldFill))
                .overlay {
                    if let color = ring(square.state, needsYou: square.needsYou, selected: selected) {
                        RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(color, lineWidth: 1.5)
                    }
                }
                .opacity(square.state == .off || square.state == .paused ? 0.45 : 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(on && matched ? 1 : 0.25)
        .help(squareHelp(square, group: group))
        .accessibilityLabel(squareHelp(square, group: group))
        .contextMenu {
            if let group {
                ServerContextMenu(group: group, isPinned: panel.monitor.isPinned(group.name),
                                  actions: panel.rowActions(for: group.name))
            }
        }
        .position(point)
    }

    private func squareHelp(_ square: MapModel.Square, group: ServerGroup?) -> String {
        let word: String
        if let group {
            word = HealthMark.word(for: group)
        } else if square.needsYou {
            word = square.state == .broken ? "Not answering" : "Needs sign-in"
        } else {
            word = square.state == .healthy ? "Fine" : HealthMark.word(for: square.state)
        }
        let folders = square.folders.map(MapModel.folderName)
        let place = folders.isEmpty ? "" : " \u{00B7} only in \(folders.joined(separator: ", "))"
        return "\(square.name): \(word)\(place)"
    }

    // MARK: - Block titles

    private func blockTitle(_ label: MapLayout.Label) -> some View {
        let group = model.groups.first { $0.id == label.group }
        let target: MapSelection? = {
            switch group?.kind {
            case .folder(let path)?: return .folder(path)
            case .account?: return .agent(MapModel.accountID)
            case .online(let agent)?: return .agent(MapModel.onlineAgentID(agent))
            default: return nil
            }
        }()
        let selected = target != nil && selection == target
        let symbol: String = {
            switch group?.kind {
            case .folder?: return "folder"
            case .account?, .online?: return "globe"
            default: return "square"
            }
        }()
        let dimmed = lit != nil && !selected && !(group?.squares.contains { lit?.squares.contains($0) == true } ?? false)
        return Button { select(selected ? nil : target) } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .light))
                Text(label.title)
                    .font(.system(size: 10))
                    .lineLimit(1)
            }
            .foregroundStyle(selected ? theme.textPrimary : theme.textTertiary)
            .frame(height: MapLayout.labelHeight - 2, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .opacity(dimmed ? 0.4 : 1)
        .help(blockHelp(group))
        .offset(x: label.origin.x, y: label.origin.y)
    }

    private func blockHelp(_ group: MapModel.Group?) -> String {
        guard let group else { return "" }
        switch group.kind {
        case .folder(let path):
            let count = model.squares(inFolder: path).count
            return "\(count) server\(count == 1 ? "" : "s") only in the folder \(MapModel.folderName(path)): an agent starts them only when it works there"
        case .account:
            return "Connectors of your claude.ai account, as Claude Code lists them"
        case .online:
            return "The names you typed for \(group.title ?? "this agent") in Settings"
        case .everywhere:
            return ""
        }
    }
}

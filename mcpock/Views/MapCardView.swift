import SwiftUI

/// The card beside the panel for what the map holds besides a server
/// (redesign, 22 Dec 2026): an agent, a project folder, a claude.ai
/// connector, or a name typed for an agent managed online. A server opens
/// the server card (`DetailCardView`) as before. One card at a time: a name
/// pressed inside it opens that thing's card in its place and the map lights
/// it up; never a card inside a card (Kika: "rabbit hole").
struct MapCardView: View {
    let selection: MapSelection
    @Bindable var state: PanelState
    let theme: ThemeColors
    let onHeight: (CGFloat) -> Void
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        let model = state.mapModel
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: Tokens.spaceDivider) {
                content(model)
            }
            .padding(16)
            .frame(width: DetailCardPresenter.width, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .panelScrollIndicators()
        .onChange(of: contentHeight) { _, height in onHeight(height) }
        .onAppear { if contentHeight > 0 { onHeight(contentHeight) } }
    }

    @ViewBuilder
    private func content(_ model: MapModel) -> some View {
        switch selection {
        case .agent(let id):
            if let agent = model.agents.first(where: { $0.id == id }) {
                switch agent.kind {
                case .local: LocalAgentCard(agent: agent, model: model, state: state, theme: theme)
                case .account: AccountCard(agent: agent, model: model, state: state, theme: theme)
                case .online: OnlineAgentCard(agent: agent, model: model, state: state, theme: theme)
                }
            }
        case .folder(let path):
            FolderCard(path: path, model: model, state: state, theme: theme)
        case .square(let id):
            if let square = model.squares[id] {
                switch square.kind {
                case .connector:
                    if let connector = state.connectors.first(where: { MapModel.connectorID($0.name) == id }) {
                        ConnectorCard(connector: connector, state: state, theme: theme)
                    }
                case .online:
                    OnlineServerCard(square: square, model: model, state: state, theme: theme)
                case .server:
                    EmptyView()
                }
            }
        }
    }
}

// MARK: - Shared parts

/// The card's first line: its mark or logo, its name, a word on the right,
/// and the close button.
struct MapCardTitle<Icon: View>: View {
    let title: String
    var word: String? = nil
    var wordColor: Color? = nil
    let theme: ThemeColors
    @Bindable var state: PanelState
    @ViewBuilder var icon: () -> Icon

    var body: some View {
        HStack(spacing: Tokens.iconGap) {
            icon()
            Text(title)
                .font(.system(size: Tokens.typeField, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: 8)
            if let word {
                Text(word)
                    .font(.system(size: Tokens.typeNote, weight: .semibold))
                    .foregroundStyle(wordColor ?? theme.textSecondary)
                    .fixedSize()
            }
        }
    }
}

/// The x that closes the card, like Esc.
struct MapCardClose: View {
    @Bindable var state: PanelState
    let theme: ThemeColors
    @State private var isHovered = false

    var body: some View {
        Button { state.closeCard() } label: {
            Image(systemName: "xmark")
                .font(.system(size: Tokens.typeNote, weight: .medium))
                .foregroundStyle(isHovered ? theme.textSecondary : theme.textTertiary)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tokenHover($isHovered)
        .help("Close (Esc)")
        .accessibilityLabel("Close")
    }
}

/// A plain row inside a card: mark, logo, name, a word on the right. A press
/// opens that thing's card in this one's place.
struct MapCardRow: View {
    let state: HealthState
    let name: String
    var word: String? = nil
    var wordColor: Color? = nil
    var icon: ServerIcon? = nil
    var badgeLabel: String? = nil
    let theme: ThemeColors
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                HealthMark(state: state, theme: theme)
                if let icon {
                    ServerIconView(icon: icon, theme: theme, size: 16, glyphSize: 11)
                } else if let badgeLabel {
                    AgentBadgeView(badge: AgentBadge.forLabel(badgeLabel), theme: theme, size: 16)
                }
                Text(name)
                    .font(Tokens.rowFont)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                if let word {
                    Text(word)
                        .font(Tokens.noteFont)
                        .foregroundStyle(wordColor ?? theme.textTertiary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, Tokens.rowPadding)
            .frame(maxWidth: .infinity, minHeight: Tokens.heightRow, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous)
                    .fill(isHovered ? theme.rowHighlight : .clear)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tokenHover($isHovered)
    }
}

/// "EVERYWHERE · 24" over a card's list.
struct MapCardSection<Content: View>: View {
    let title: String
    let count: Int?
    let theme: ThemeColors
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.rowGap) {
            SectionHeader(title: title, count: count, theme: theme) { EmptyView() }
                .padding(.horizontal, Tokens.rowPadding)
                // With the row gap: the manual's 10 from a label to its first row.
                .padding(.bottom, Tokens.spaceLabel - Tokens.rowGap)
            content()
        }
    }
}

extension ThemeColors {
    /// A status word's colour: the problem's own, quiet otherwise.
    func word(for state: HealthState) -> Color {
        switch state {
        case .broken: return badText
        case .degraded: return warnText
        default: return textTertiary
        }
    }
}

// MARK: - An agent with a file on this Mac

private struct LocalAgentCard: View {
    let agent: MapModel.Agent
    let model: MapModel
    @Bindable var state: PanelState
    let theme: ThemeColors

    var body: some View {
        let section = state.allAgentSections.first { $0.agent == agent.id }
        let groups = Dictionary(state.monitor.visibleGroups.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let servers = section?.servers ?? []
        let inFolders = servers.filter { !(model.squares[MapModel.serverID($0.name)]?.folders.isEmpty ?? true) }
        let everywhere = servers.filter { server in !inFolders.contains { $0.name == server.name } }
        VStack(alignment: .leading, spacing: Tokens.spaceDivider) {
            VStack(alignment: .leading, spacing: 8) {
                MapCardTitle(title: agent.name, theme: theme, state: state) {
                    AgentBadgeView(badge: AgentBadge.forLabel(agent.badgeLabel), theme: theme, size: Tokens.iconBox)
                }
                if let section {
                    Text(MapText.agentLine(section))
                        .font(Tokens.noteFont)
                        .foregroundStyle(theme.textSecondary)
                        .padding(.leading, Tokens.iconBox + Tokens.iconGap)
                }
            }
            if let line = section?.emptyLine {
                Text(line).font(Theme.caption).foregroundStyle(theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !everywhere.isEmpty {
                MapCardSection(title: "Everywhere", count: everywhere.count, theme: theme) {
                    rows(everywhere, groups: groups)
                }
            }
            // Only in folders, by folder (Kika, 22 Dec: many of her servers live there).
            let byFolder = Dictionary(grouping: inFolders) { model.squares[MapModel.serverID($0.name)]?.folders.first ?? "" }
            ForEach(byFolder.keys.sorted(), id: \.self) { path in
                MapCardSection(title: "Only in \(MapModel.folderName(path))", count: byFolder[path]?.count, theme: theme) {
                    rows(byFolder[path] ?? [], groups: groups)
                }
            }
            if let section, !section.paths.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(section.paths, id: \.self) { path in
                        AgentPathLine(path: path, theme: theme)
                    }
                }
            }
        }
    }

    private func rows(_ servers: [AgentServer], groups: [String: ServerGroup]) -> some View {
        ForEach(servers) { server in
            AgentServerRow(
                server: server,
                group: groups[server.name],
                isPinned: state.monitor.isPinned(server.name),
                isSelected: false,
                isChecking: state.isChecking(server.name),
                actions: state.rowActions(for: server.name),
                theme: theme,
                usageStore: state.usageStore,
                hiddenTools: state.monitor.hiddenToolCount(
                    groupName: server.name,
                    configIDs: Set(groups[server.name]?.sources.filter { $0.agent == agent.id }.map(\.configID) ?? [])),
                usageAgent: AgentBadge.agentName(fromLabel: agent.id),
                usageRecordedAs: agent.id.contains(" · ") ? agent.id : nil
            )
        }
    }
}

// MARK: - A project folder

private struct FolderCard: View {
    let path: String
    let model: MapModel
    @Bindable var state: PanelState
    let theme: ThemeColors

    var body: some View {
        let squares = model.squares(inFolder: path)
        let groups = Dictionary(state.monitor.visibleGroups.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let agents = Array(Set(squares.flatMap(\.agents))).sorted()
        VStack(alignment: .leading, spacing: Tokens.spaceDivider) {
            VStack(alignment: .leading, spacing: 8) {
                MapCardTitle(title: MapModel.folderName(path), word: "\(squares.count) server\(squares.count == 1 ? "" : "s")",
                             theme: theme, state: state) {
                    Image(systemName: "folder")
                        .font(.system(size: Tokens.iconRow, weight: .light))
                        .foregroundStyle(theme.textSecondary)
                        .frame(width: Tokens.iconBox)
                }
                Text(MapText.folderLine(agents: agents.map(AgentBadge.displayLabel)))
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                AgentPathLine(path: path, theme: theme)
            }
            MapCardSection(title: "Servers", count: squares.count, theme: theme) {
                ForEach(squares) { square in
                    let group = groups[square.name]
                    MapCardRow(state: square.state, name: square.name,
                               word: group.map(HealthMark.word(for:)), wordColor: theme.word(for: square.state),
                               icon: group.map(ServerIcons.icon(for:)), theme: theme) {
                        state.selectOnMap(.square(square.id))
                    }
                    .contextMenu {
                        if let group {
                            ServerContextMenu(group: group, isPinned: state.monitor.isPinned(group.name),
                                              actions: state.rowActions(for: group.name))
                        }
                    }
                }
            }
        }
    }
}

// MARK: - The claude.ai account

private struct AccountCard: View {
    let agent: MapModel.Agent
    let model: MapModel
    @Bindable var state: PanelState
    let theme: ThemeColors

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.spaceDivider) {
            MapCardTitle(title: agent.name, word: "\(state.connectors.count) connector\(state.connectors.count == 1 ? "" : "s")",
                         theme: theme, state: state) {
                AgentBadgeView(badge: AgentBadge.forLabel(agent.badgeLabel), theme: theme, size: Tokens.iconBox)
            }
            MapCardSection(title: "Connectors", count: state.connectors.count, theme: theme) {
                ForEach(agent.squares.compactMap { model.squares[$0] }) { square in
                    let connector = state.connectors.first { MapModel.connectorID($0.name) == square.id }
                    MapCardRow(state: square.state, name: square.name,
                               word: connector?.word ?? "Connected", wordColor: theme.word(for: square.state),
                               icon: ServerIcons.icon(name: square.name, targets: square.targets), theme: theme) {
                        state.selectOnMap(.square(square.id))
                    }
                    .contextMenu {
                        if let connector { ConnectorMenu(connector: connector) }
                    }
                }
            }
            // A general note, set apart at the end, never under a row as if it
            // were its error (handoff 18 Dec, item 4).
            Text(state.connectorsNote ?? ClaudeConnectors.footnote)
                .font(Theme.caption)
                .foregroundStyle(theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - One connector (handoff 18 Dec: she could not copy it, and it did not say what to do)

private struct ConnectorCard: View {
    let connector: ClaudeConnector
    @Bindable var state: PanelState
    let theme: ThemeColors

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.spaceDivider) {
            VStack(alignment: .leading, spacing: 8) {
                MapCardTitle(title: connector.name, word: connector.word ?? "Connected",
                             wordColor: theme.word(for: connector.mark), theme: theme, state: state) {
                    HealthMark(state: connector.mark, theme: theme)
                }
                Text(MapText.connectorSubLine(connector))
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.textSecondary)
                    .textSelection(.enabled)
                    .padding(.leading, HealthMark.boxSize + Tokens.iconGap)
            }
            VStack(alignment: .leading, spacing: 8) {
                if let said = connector.said, !said.isEmpty {
                    BoxLabel(title: "What Claude Code said", theme: theme)
                    Text(said)
                        .font(.system(size: Tokens.typeCode, design: .monospaced))
                        .foregroundStyle(theme.textSecondary)
                }
                if let step = ConnectorText.step(for: connector) {
                    BoxLabel(title: "What to do", theme: theme)
                    Text(step).font(Tokens.noteFont).foregroundStyle(theme.textPrimary)
                }
                HStack(spacing: 8) {
                    CardButton(title: "Open claude.ai", help: "Open your connectors on claude.ai to sign in", theme: theme,
                               prominent: connector.needsYou) {
                        if let url = URL(string: ConnectorText.settingsURL) { NSWorkspace.shared.open(url) }
                    }
                    CardButton(title: "Copy", help: "Copy its name, address, what Claude Code said and what to do", theme: theme) {
                        PanelState.copyToPasteboard(ConnectorText.copyText(connector))
                    }
                    if connector.needsYou {
                        CardButton(title: "Ask an agent", help: "Copy a prompt for an agent: what is wrong, and a request to look into it",
                                   theme: theme) {
                            PanelState.copyToPasteboard(ConnectorText.askAgentText(connector))
                        }
                    }
                }
            }
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            // The same box as the server card's: 16 across, the manual's 10 down.
            .padding(.horizontal, 16)
            .padding(.vertical, Tokens.spaceLabel)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Tokens.radiusCard, style: .continuous).fill(Color.primary.opacity(0.05)))
            if !connector.offProjects.isEmpty {
                Text("Off in \(CardText.list(connector.offProjects)).")
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.textTertiary)
            }
        }
        .contextMenu { ConnectorMenu(connector: connector) }
    }
}

/// Right-click on a connector: the same words the card's buttons copy.
struct ConnectorMenu: View {
    let connector: ClaudeConnector

    var body: some View {
        Button { PanelState.copyToPasteboard(ConnectorText.copyText(connector)) } label: {
            Label("Copy", systemImage: "doc.on.doc")
        }
        if connector.needsYou {
            Button { PanelState.copyToPasteboard(ConnectorText.askAgentText(connector)) } label: {
                Label("Ask an Agent", systemImage: "sparkles")
            }
        }
        Divider()
        Button { if let url = URL(string: ConnectorText.settingsURL) { NSWorkspace.shared.open(url) } } label: {
            Label("Open claude.ai Connectors", systemImage: "globe")
        }
    }
}

// MARK: - An agent managed online, and one of its typed names

private struct OnlineAgentCard: View {
    let agent: MapModel.Agent
    let model: MapModel
    @Bindable var state: PanelState
    let theme: ThemeColors

    var body: some View {
        let online = state.managedOnline.first { MapModel.onlineAgentID($0.id) == agent.id }
        VStack(alignment: .leading, spacing: Tokens.spaceDivider) {
            VStack(alignment: .leading, spacing: 8) {
                MapCardTitle(title: agent.name, theme: theme, state: state) {
                    AgentBadgeView(badge: AgentBadge.forLabel(agent.badgeLabel), theme: theme, size: Tokens.iconBox)
                }
                if let online {
                    Text(online.help)
                        .font(Tokens.noteFont)
                        .foregroundStyle(theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if agent.squares.isEmpty {
                Text(MapText.onlineEmpty)
                    .font(Theme.caption)
                    .foregroundStyle(theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                MapCardSection(title: "You listed", count: agent.squares.count, theme: theme) {
                    ForEach(agent.squares.compactMap { model.squares[$0] }) { square in
                        MapCardRow(state: square.state, name: square.name,
                                   word: MapText.onlineWord(square), wordColor: theme.word(for: square.state),
                                   icon: ServerIcons.icon(name: square.name, targets: square.targets), theme: theme) {
                            state.selectOnMap(.square(square.id))
                        }
                    }
                }
            }
            if let online {
                CardButton(title: "Open \(URL(string: online.url)?.host ?? online.url)", help: online.help, theme: theme) {
                    if let url = URL(string: online.url) { NSWorkspace.shared.open(url) }
                }
            }
        }
    }
}

private struct OnlineServerCard: View {
    let square: MapModel.Square
    let model: MapModel
    @Bindable var state: PanelState
    let theme: ThemeColors

    var body: some View {
        let agent = model.agents.first { $0.id == square.agents.first }
        let url = square.targets.first
        let check = url.flatMap { state.managedOnlineChecks[$0] }
        VStack(alignment: .leading, spacing: Tokens.spaceDivider) {
            VStack(alignment: .leading, spacing: 8) {
                MapCardTitle(title: square.name, word: MapText.onlineWord(square), wordColor: theme.word(for: square.state),
                             theme: theme, state: state) {
                    HealthMark(state: square.state, theme: theme)
                }
                Text([agent?.name, url.flatMap(ManagedOnlineServer.host(of:))].compactMap { $0 }.joined(separator: " \u{00B7} "))
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.textSecondary)
                    .textSelection(.enabled)
                    .padding(.leading, HealthMark.boxSize + Tokens.iconGap)
            }
            if let reason = check?.reason {
                Text(reason)
                    .font(.system(size: Tokens.typeCode, design: .monospaced))
                    .foregroundStyle(theme.textPrimary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(url == nil ? MapText.onlineNoAddress : MapText.onlineChecked)
                .font(Theme.caption)
                .foregroundStyle(theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            CardButton(title: "Copy", help: "Copy its name, the agent and what the address answered", theme: theme) {
                PanelState.copyToPasteboard(MapText.onlineCopyText(square, agent: agent?.name, reason: check?.reason))
            }
        }
    }
}

// MARK: - Words

enum MapText {
    /// "12 servers · 2 need you", "3 servers, all fine", "No servers".
    static func agentLine(_ section: AgentSection) -> String {
        let count = section.servers.count
        guard count > 0 else { return "No servers" }
        let servers = "\(count) server\(count == 1 ? "" : "s")"
        let needs = section.problems.count
        if needs > 0 { return "\(servers) \u{00B7} \(needs) need\(needs == 1 ? "s" : "") you" }
        return section.fineCount == count ? (count == 1 ? "1 server, fine" : "\(servers), all fine") : servers
    }

    static func folderLine(agents: [String]) -> String {
        let who = agents.isEmpty ? "An agent" : CardText.list(agents)
        return "\(who) start\(agents.count == 1 ? "s" : "") these only when working in this folder."
    }

    static let onlineEmpty = "Type the names of its servers in Settings > Agents to see them here. mcpock cannot read them from the website."
    static let onlineNoAddress = "A name you typed. mcpock has no address to check: add one in Settings > Agents."
    static let onlineChecked = "mcpock only asks whether the address answers. A sign-in stays with the agent."

    static func onlineWord(_ square: MapModel.Square) -> String {
        switch square.state {
        case .healthy: return "Answers"
        case .broken: return "Not answering"
        case .unknown: return "Checking"
        default: return "Listed"
        }
    }

    static func onlineCopyText(_ square: MapModel.Square, agent: String?, reason: String?) -> String {
        var lines = ["Server: \(square.name)"]
        if let agent { lines.append("Agent: \(agent) (managed online)") }
        if let host = square.targets.first.flatMap(ManagedOnlineServer.host(of:)) { lines.append("Address: \(host)") }
        lines.append("State: \(onlineWord(square))")
        if let reason { lines.append("The check said: \(reason)") }
        return lines.joined(separator: "\n")
    }

    /// "mcp.linear.app · claude.ai connector"
    static func connectorSubLine(_ connector: ClaudeConnector) -> String {
        [connector.host.isEmpty ? nil : connector.host, "claude.ai connector"].compactMap { $0 }.joined(separator: " \u{00B7} ")
    }
}


// MARK: - The server card's tabs (22 Dec 2026)

enum CardTab: Hashable { case about, tools }

/// About | Tools as two small icons in a soft track, the picked one a step
/// darker: the map's own switch (Kika's picture of the mock, 22 Dec 2026).
struct CardTabIcons: View {
    @Binding var selection: CardTab
    let toolCount: Int
    let theme: ThemeColors

    var body: some View {
        HStack(spacing: 2) {
            segment(.about, "info.circle", "About: health and who uses it")
            segment(.tools, "wrench.and.screwdriver", toolCount == 1 ? "Tools: 1 tool" : "Tools: \(toolCount) tools")
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.06)))
    }

    private func segment(_ tab: CardTab, _ symbol: String, _ help: String) -> some View {
        let on = selection == tab
        return Button { selection = tab } label: {
            Image(systemName: symbol)
                .font(.system(size: Tokens.typeNote, weight: .light))
                .foregroundStyle(on ? theme.textPrimary : theme.textTertiary)
                .frame(width: 26, height: 20)
                .background {
                    if on { RoundedRectangle(cornerRadius: 5, style: .continuous).fill(theme.background) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// "WHAT HAPPENED" over a box's part.
struct BoxLabel: View {
    let title: String
    let theme: ThemeColors

    var body: some View {
        Text(title.uppercased())
            .font(Tokens.labelFont)
            .tracking(0.6)
            .foregroundStyle(theme.textTertiary)
    }
}

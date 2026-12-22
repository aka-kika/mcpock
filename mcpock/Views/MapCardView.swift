import SwiftUI

/// The card beside the panel for a list row that is not a server (22 Dec
/// 2026): a claude.ai connector, or a name typed for an agent managed
/// online. A server opens the server card (`DetailCardView`). One card at a
/// time; never a card inside a card (Kika: "rabbit hole").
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
                    // One Copy (22 Dec 2026): the prompt for an agent when it needs her.
                    CardButton(title: "Copy", help: ConnectorText.copyHelp(connector), theme: theme) {
                        PanelState.copyToPasteboard(ConnectorText.copy(connector))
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
        Button { PanelState.copyToPasteboard(ConnectorText.copy(connector)) } label: {
            Label("Copy", systemImage: "doc.on.doc")
        }
        Divider()
        Button { if let url = URL(string: ConnectorText.settingsURL) { NSWorkspace.shared.open(url) } } label: {
            Label("Open claude.ai Connectors", systemImage: "globe")
        }
    }
}

// MARK: - An agent managed online, and one of its typed names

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

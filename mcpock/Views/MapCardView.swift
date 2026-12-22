import SwiftUI

/// The card beside the panel for a list row that is not a server (22 Dec
/// 2026): a claude.ai connector, or a name typed for an agent managed
/// online. A server opens the server card (`DetailCardView`). One card at a
/// time; never a card inside a card (Kika: "rabbit hole").
struct MapCardView: View {
    let selection: MapSelection
    @Bindable var state: PanelState
    let theme: ThemeColors

    var body: some View {
        let model = state.mapModel
        switch selection {
        case .square(let id):
            if let square = model.squares[id] {
                switch square.kind {
                case .connector:
                    if let connector = state.connectors.first(where: { MapModel.connectorID($0.name) == id }) {
                        ConnectorCard(connector: connector, theme: theme)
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

/// The same three parts as the server card: the top both windows share, what
/// there is to say, and the footer on the panel's own line with one Copy.
private struct MapCardFrame<Content: View>: View {
    let mark: HealthState
    let title: String
    let line: String
    /// It needs her: the line is read before the rest, as on a server's card.
    let needsYou: Bool
    /// The footer's words: who looks at this one.
    let source: String
    let copyHelp: String
    let theme: ThemeColors
    let copy: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            WindowTop(mark: mark, title: title, line: line, lineStands: needsYou, theme: theme)
                .padding(.horizontal, Tokens.edge)
                .padding(.top, Tokens.edge)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: Tokens.spaceBlock) { content() }
                    .padding(.horizontal, Tokens.edge)
                    .padding(.top, Tokens.spaceBlock)
                    .padding(.bottom, 12)
                    .frame(width: DetailCardPresenter.width, alignment: .leading)
            }
            .panelScrollIndicators()
            Rectangle().fill(theme.divider).frame(height: Tokens.hairline)
                .padding(.horizontal, Tokens.edge)
            HStack(spacing: 4) {
                Text(copied ? "Copied" : source)
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                FooterGlyphButton(systemImage: "doc.on.doc", title: copyHelp, theme: theme) {
                    copy()
                    copied = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.6))
                        copied = false
                    }
                }
            }
            .padding(.leading, Tokens.edge)
            .padding(.trailing, FooterGlyphButton.trailingInset)
            .frame(height: MenuBarPanelView.footerHeight)
        }
    }
}

// MARK: - An agent with a file on this Mac

private struct ConnectorCard: View {
    let connector: ClaudeConnector
    let theme: ThemeColors

    var body: some View {
        MapCardFrame(mark: connector.mark, title: connector.name, line: MapText.connectorLine(connector),
                     needsYou: connector.needsYou,
                     source: "Checked by Claude Code", copyHelp: ConnectorText.copyHelp(connector), theme: theme,
                     copy: { PanelState.copyToPasteboard(ConnectorText.copy(connector)) }) {
            // One Copy, in the footer like the server card's (22 Dec 2026).
            VStack(alignment: .leading, spacing: 8) {
                if let said = connector.said, !said.isEmpty {
                    BoxLabel(title: "What Claude Code said", theme: theme)
                    Text(said)
                        .font(.system(size: Tokens.typeCode, design: .monospaced))
                        .foregroundStyle(theme.textSecondary)
                }
                if let step = ConnectorText.step(for: connector) {
                    BoxLabel(title: "What to do", theme: theme)
                        .padding(.top, 2)
                    Text(step).font(Tokens.rowFont).foregroundStyle(theme.textPrimary)
                }
                CardButton(title: "Open claude.ai", help: "Open your connectors on claude.ai to sign in", theme: theme,
                           prominent: connector.needsYou) {
                    if let url = URL(string: ConnectorText.settingsURL) { NSWorkspace.shared.open(url) }
                }
                .padding(.top, 2)
            }
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .modifier(CardBox(theme: theme))
            if !connector.offProjects.isEmpty {
                Text("Off in \(CardText.list(connector.offProjects)).")
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.textSecondary)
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
        MapCardFrame(mark: square.state, title: square.name,
                     line: [MapText.onlineWord(square), agent?.name, url.flatMap(ManagedOnlineServer.host(of:))]
                         .compactMap { $0 }.joined(separator: " \u{00B7} "),
                     needsYou: square.needsYou,
                     source: url == nil ? "Not checked" : "Checked by mcpock",
                     copyHelp: "Copy its name, the agent and what the address answered", theme: theme,
                     copy: { PanelState.copyToPasteboard(MapText.onlineCopyText(square, agent: agent?.name, reason: check?.reason)) }) {
            if let reason = check?.reason {
                Text(reason)
                    .font(.system(size: Tokens.typeCode, design: .monospaced))
                    .foregroundStyle(theme.textPrimary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .modifier(CardBox(theme: theme))
            }
            Text(url == nil ? MapText.onlineNoAddress : MapText.onlineChecked)
                .font(Tokens.noteFont)
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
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

    /// Under its name: "Needs sign-in · mcp.linear.app", "Connected · …".
    static func connectorLine(_ connector: ClaudeConnector) -> String {
        [connector.word ?? "Connected", connector.host.isEmpty ? "claude.ai connector" : connector.host]
            .joined(separator: " \u{00B7} ")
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

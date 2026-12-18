import SwiftUI

/// The two sections under the agents (premium look, 22 Nov, Kika's picks):
/// "Claude account", the claude.ai connectors as Claude Code lists them, and
/// "Managed online", one row per agent whose servers live on the vendor's
/// site. Neither is checked by mcpock, so neither row opens a card: a
/// connector says what Claude Code said, a managed agent opens its page.
/// The one thing mcpock asks itself is an address she typed beside a name:
/// whether it answers.
struct AccountSectionsView: View {
    @Bindable var panel: PanelState
    let theme: ThemeColors
    @AppStorage(AppPreferences.usageWindowKey, store: AppPreferences.store) private var usageWindowRaw = UsageWindow.default.rawValue

    /// A connector's calls from Claude Code in the Usage window (22 Nov):
    /// nil with Usage off or before the first count.
    private func calls(_ connector: ClaudeConnector) -> (count: Int, window: UsageWindow)? {
        let window = UsageWindow(rawValue: usageWindowRaw) ?? .default
        guard window != .off, let store = panel.usageStore,
              let count = store.count(agent: AgentRegistry.claudeCodeLabel, server: ClaudeConnectors.usageName(connector.name),
                                      window: window)
        else { return nil }
        return (count, window)
    }

    /// With the attention toggle pressed only the connectors with a problem
    /// stay, and the links (never a problem) leave.
    private var connectors: [ClaudeConnector] {
        panel.filter == .problems ? panel.connectors.filter { $0.state == .failing || $0.state == .needsSignIn } : panel.connectors
    }

    private var managed: [ManagedOnlineAgent] {
        panel.filter == .problems ? [] : panel.managedOnline
    }

    var body: some View {
        let connectors = self.connectors
        let managed = self.managed
        VStack(alignment: .leading, spacing: 0) {
            if panel.includesConnectors, !connectors.isEmpty || (panel.connectorsNote != nil && panel.filter != .problems) {
                header("Claude account", count: connectors.isEmpty ? nil : connectors.count)
                ForEach(connectors) { connector in
                    ConnectorRow(connector: connector, theme: theme, calls: calls(connector))
                }
                Text(panel.connectorsNote ?? ClaudeConnectors.footnote)
                    .font(Theme.caption)
                    .foregroundStyle(theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, connectors.isEmpty ? Tokens.rowPadding : Tokens.rowPadding + Tokens.iconBox + Tokens.iconGap)
                    .padding(.trailing, Tokens.rowPadding)
                    .padding(.top, 4)
            }
            if !managed.isEmpty {
                header("Managed online", count: managed.count)
                ForEach(managed) { agent in
                    // A name with an address is a row of its own, under its
                    // agent, with what the address answered.
                    let servers = panel.managedOnlineServers(for: agent)
                    ManagedOnlineRow(agent: agent, names: servers.filter { $0.url == nil }.map(\.name), theme: theme)
                    ForEach(servers.filter { $0.url != nil }) { server in
                        ManagedServerRow(server: server, agent: agent.name,
                                         check: server.url.flatMap { panel.managedOnlineChecks[$0] },
                                         checking: server.url.map(panel.managedOnlineChecking.contains) ?? false,
                                         theme: theme)
                    }
                }
            }
        }
    }

    private func header(_ title: String, count: Int?) -> some View {
        SectionHeader(title: title, count: count, theme: theme)
            .padding(.horizontal, Tokens.rowPadding)
            .padding(.top, Tokens.spaceDivider)
            .padding(.bottom, 4)
    }
}

/// "● Gmail  gmail.mcp.claude.com            Off in shop".
private struct ConnectorRow: View {
    let connector: ClaudeConnector
    let theme: ThemeColors
    /// Its calls from Claude Code in the Usage window; nil when not counted.
    var calls: (count: Int, window: UsageWindow)? = nil

    private var help: String {
        var lines = ["\(connector.name), a claude.ai connector. Claude Code says: \(stateWords)."]
        if !connector.offProjects.isEmpty {
            lines.append("Switched off in: " + connector.offProjects.joined(separator: ", "))
        }
        if let calls {
            let span = calls.window.days.map { "in \($0) days" } ?? "all time"
            lines.append(calls.count > 0 ? "\(ClaudeConnectors.callsWord(calls.count) ?? "") from Claude Code \(span)."
                                         : "No calls from Claude Code \(span).")
        }
        return lines.joined(separator: "\n")
    }

    private var stateWords: String {
        switch connector.state {
        case .connected: return connector.offProjects.isEmpty ? "connected" : "connected, and switched off in a project"
        case .failing: return "it could not connect"
        case .needsSignIn: return "it needs a sign-in"
        case .off: return "switched off"
        case .unknown: return "nothing mcpock can read"
        }
    }

    var body: some View {
        HStack(spacing: Tokens.iconGap) {
            // In an icon's box, so the names stand under the agents' names.
            HealthMark(state: connector.mark, theme: theme, word: stateWords)
                .frame(width: Tokens.iconBox)
            Text(connector.name)
                .font(Tokens.rowFont)
                .foregroundStyle(theme.textPrimary)
                .lineLimit(1)
                .layoutPriority(1)
            if !connector.host.isEmpty {
                Text(connector.host)
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.textDim)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            // What it needs comes first; a connector with nothing to say shows its calls.
            if let word = connector.word {
                Text(word)
                    .font(Tokens.valueFont)
                    .foregroundStyle(connector.wordIsProblem ? theme.badText : theme.textSecondary)
                    .lineLimit(1)
                    .fixedSize()
            } else if let callsWord = ClaudeConnectors.callsWord(calls?.count) {
                Text(callsWord)
                    .font(Tokens.valueFont)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.horizontal, Tokens.rowPadding)
        .frame(height: Tokens.heightRow)
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(help)
    }
}

/// "● bridge  example.ts.net            Answers": a server she named with
/// its address, under its agent. Only the host shows: the rest of an address
/// can carry a key.
private struct ManagedServerRow: View {
    let server: ManagedOnlineServer
    let agent: String
    let check: ManagedOnlineCheck?
    let checking: Bool
    let theme: ThemeColors

    private var help: String {
        check?.help(server: server, agent: agent)
            ?? "\(server.name), a server \(agent) reaches\(server.host.map { " at \($0)" } ?? ""). Not asked yet."
    }

    var body: some View {
        HStack(spacing: Tokens.iconGap) {
            HealthMark(state: check?.mark ?? .unknown, theme: theme, checking: checking && check == nil,
                       word: check?.word ?? "Not asked yet")
                .frame(width: Tokens.iconBox)
            Text(server.name)
                .font(Tokens.rowFont)
                .foregroundStyle(theme.textPrimary)
                .lineLimit(1)
                .layoutPriority(1)
            if let host = server.host {
                Text(host)
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.textDim)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if let check {
                Text(check.word)
                    .font(Tokens.valueFont)
                    .foregroundStyle(check.isProblem ? theme.badText : theme.textSecondary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        // Under its agent's name, like a server in an open agent.
        .padding(.leading, Tokens.rowPadding + Tokens.iconBox + Tokens.iconGap)
        .padding(.trailing, Tokens.rowPadding)
        .frame(height: Tokens.heightRow)
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(help)
    }
}

/// "☁ ChatGPT  notion, canva            Managed online ↗": a link, not a check.
private struct ManagedOnlineRow: View {
    let agent: ManagedOnlineAgent
    let names: [String]
    let theme: ThemeColors
    @State private var isHovered = false

    var body: some View {
        Button {
            if let url = URL(string: agent.url) { NSWorkspace.shared.open(url) }
        } label: {
            HStack(spacing: Tokens.iconGap) {
                // A cloud where a checked server has its mark: mcpock can't check these.
                Image(systemName: "cloud")
                    .font(.system(size: Tokens.typeNote, weight: .light))
                    .foregroundStyle(theme.textTertiary)
                    .frame(width: Tokens.iconBox)
                    .accessibilityHidden(true)
                Text(agent.name)
                    .font(Tokens.rowFont)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                    .layoutPriority(1)
                if !names.isEmpty {
                    Text(names.joined(separator: ", "))
                        .font(Tokens.noteFont)
                        .foregroundStyle(theme.textDim)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 8)
                Text("Managed online")
                    .font(Tokens.valueFont)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
                    .fixedSize()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(theme.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Tokens.rowPadding)
            .frame(height: Tokens.heightRow)
            .background {
                RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous).fill(isHovered ? theme.rowHighlight : .clear)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tokenHover($isHovered)
        .help(agent.help)
        .accessibilityLabel("\(agent.name), managed online. \(agent.help)")
    }
}

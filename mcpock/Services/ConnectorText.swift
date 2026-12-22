import Foundation

/// What a claude.ai connector's card and its menu say and copy (handoff
/// 18 Dec 2026: "no way to even right click on it, no way to copy to ask
/// agent about it", and "Needs sign-in" did not say what to do). The steps
/// follow Claude Code's docs (code.claude.com/docs/en/mcp, "Use MCP servers
/// from Claude.ai", checked 22 Dec 2026): a connector is signed in on
/// claude.ai; `/mcp` in Claude Code lists it and re-enables one turned off
/// for a project. Pure, so `ConnectorTextTests` pins the words.
enum ConnectorText {
    /// Where claude.ai keeps the account's connectors.
    static let settingsURL = "https://claude.ai/customize/connectors"

    /// The next step, in plain words; nil while it is fine.
    static func step(for connector: ClaudeConnector) -> String? {
        switch connector.state {
        case .needsSignIn:
            return "Sign in to \(connector.name) again on claude.ai: Customize > Connectors. Then type /mcp in Claude Code to see it connected."
        case .failing:
            return "Claude Code could not reach \(connector.name). Look at it on claude.ai: Customize > Connectors. If it is connected there, reconnect it from /mcp in Claude Code."
        case .off:
            return "Turned off for this project. Turn it on again from /mcp in Claude Code."
        case .connected, .unknown:
            return connector.offProjects.isEmpty ? nil
                : "Off in \(CardText.list(connector.offProjects)). Turn it on there from /mcp in Claude Code."
        }
    }

    /// Copy: everything the card says, so it can go to an agent or a note.
    static func copyText(_ connector: ClaudeConnector) -> String {
        var lines = ["claude.ai connector: \(connector.name)"]
        if !connector.host.isEmpty { lines.append("Address: \(connector.host)") }
        lines.append("State: \(connector.word ?? "Connected")")
        if let said = connector.said, !said.isEmpty { lines.append("Claude Code said: \(said)") }
        if let step = step(for: connector) { lines.append("What to do: \(step)") }
        return lines.joined(separator: "\n")
    }

    /// Ask an agent: the same facts, framed as a request.
    static func askAgentText(_ connector: ClaudeConnector) -> String {
        """
        This is from mcpock, a macOS menu-bar app that checks the MCP servers my agents use. \
        Claude Code lists a connector of my claude.ai account that needs me. Please help me fix it.

        \(copyText(connector))
        """
    }

    /// The card's one Copy: a prompt for an agent while it needs her, its
    /// details otherwise (Kika, 22 Dec 2026: "just copy").
    static func copy(_ connector: ClaudeConnector) -> String {
        connector.needsYou ? askAgentText(connector) : copyText(connector)
    }

    static func copyHelp(_ connector: ClaudeConnector) -> String {
        connector.needsYou ? "Copy what is wrong and what to do, ready to paste to an agent"
            : "Copy its name, address and what Claude Code said"
    }
}

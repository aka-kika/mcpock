import Foundation

/// The button on a row that needs her (1.21, Kika's pick from the second
/// polish mock, 18 Dec: "a button on the row", in place of the row's
/// numbers): the row's next step, one click from where she sees the problem.
/// Before, the step was only in the right-click menu and on the card.
///
/// Every step is one the row's menu already had; nothing here changes a
/// config. Pure, so `RowStepTests` pins the table.
enum RowStep: Equatable, Sendable {
    /// A file the scan found waits for her OK.
    case allowFile
    /// Run the check again now.
    case checkAgain
    /// Copy a prompt that asks an agent to look into it.
    case askAgent
    /// Open the card on the two setups side by side.
    case compare

    static func step(for group: ServerGroup) -> RowStep? {
        // Not a problem, but the row waits for her all the same.
        if group.state == .paused { return group.waitsForFileOK ? .allowFile : nil }
        guard PanelSections.needsYou(group) else { return nil }
        switch group.state {
        // The fix is in the agent or in the config: an agent can do it.
        case .degraded:
            return (group.needsSignIn || group.incompleteConfig) && ServerReport.canAskAgent(group) ? .askAgent : .checkAgain
        case .broken:
            return .checkAgain
        case .healthy:
            // Lost in an open session: after /mcp there, a check clears it.
            return group.droppedInSession ? .checkAgain : .compare
        case .unknown, .selfManaged, .paused, .needsApp, .off:
            return nil
        }
    }

    var title: String {
        switch self {
        case .allowFile: return "Allow"
        case .checkAgain: return "Check again"
        case .askAgent: return "Ask an agent"
        case .compare: return "Compare"
        }
    }

    /// The button for a moment after it copied the prompt.
    static let copiedTitle = "Copied"

    var help: String {
        switch self {
        case .allowFile: return "Allow mcpock to check the servers in this file"
        case .checkAgain: return "Check this server again now"
        case .askAgent: return "Copy a prompt for an agent: what is wrong, and a request to look into it"
        case .compare: return "See how its setups differ"
        }
    }
}

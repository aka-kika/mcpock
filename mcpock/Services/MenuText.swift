import Foundation

/// What the right-click menus copy (round 5: "right-click everywhere"). Pure, so
/// `MenuTextTests` checks the texts without a menu.
enum MenuText {
    /// Three ways to copy, all told (1.13): the errors of a row that has them,
    /// "Ask an Agent" for a row that needs you, and "Copy All Problems" for an
    /// agent or, from the footer, the whole setup. Menu items use title case;
    /// the card's buttons say the same in sentence case (`CardText`).
    static let copyErrorsTitle = "Copy Errors"
    static let askAgentTitle = "Ask an Agent"

    /// "Copy Errors": the same report as ⌘C and the card's "Copy errors" for a
    /// broken or slow row; nil when the row has no error to copy, so the menu
    /// greys the item. A Not checked row has none: nothing is failing,
    /// though the report would say it is.
    static func copyError(for group: ServerGroup) -> String? {
        guard !group.notCheckedHere else { return nil }
        return (group.state == .broken || group.state == .degraded) ? group.copyText : nil
    }

    /// "Copy All Problems" on an agent row (2026-10-03: errors were copied
    /// one server at a time). Every server that needs this agent's attention in
    /// one paste-ready block: the agent and its config file(s), then each server
    /// with this agent's own errors (masked like "Copy Errors") or, for a server
    /// set up differently, the row's note. nil when the agent has no problem,
    /// so the menu leaves the item out.
    static let copyAllProblemsTitle = "Copy All Problems"

    static func agentProblems(_ section: AgentSection, groups: [String: ServerGroup]) -> String? {
        let problems = section.problems
        guard !problems.isEmpty else { return nil }
        var lines = [ServerGroup.reportPreamble(plural: problems.count > 1), "", "Agent: \(section.displayName)"]
        if !section.paths.isEmpty {
            lines.append((section.paths.count == 1 ? "Config: " : "Configs: ") + section.paths.joined(separator: ", "))
        }
        for server in problems {
            lines.append("")
            lines.append("MCP server: \(server.name)")
            lines.append("Status: \(server.state.rawValue)")
            // The agent's own declarations only: "Code" or "Code (MyProject)",
            // never another agent's error for the same server.
            let own = groups[server.name]?.issues.filter {
                $0.label == section.agent || $0.label.hasPrefix(section.agent + " (")
            } ?? []
            if own.isEmpty {
                lines.append("- \(server.note ?? server.state.rawValue)")
            }
            for issue in own {
                lines.append("- \(issue.label): \(issue.reason)")
                if !issue.command.isEmpty { lines.append("  command: \(issue.command)") }
            }
        }
        return lines.joined(separator: "\n")
    }

    /// "Mark as Intended" (1.5.2, renamed in 1.5.3): the right-click item on a
    /// row whose agents are set up differently, and the one that takes it back.
    enum IntendedItem: Equatable {
        case mark
        case unmark

        var title: String {
            switch self {
            case .mark: return MenuText.markAsIntendedTitle
            case .unmark: return MenuText.unmarkAsIntendedTitle
            }
        }

        var systemImage: String {
            switch self {
            case .mark: return "checkmark.circle"
            case .unmark: return "arrow.uturn.backward"
            }
        }

        /// What choosing it sets the row to: marked, or not.
        var marks: Bool { self == .mark }
    }

    static let markAsIntendedTitle = "Mark as Intended"
    static let unmarkAsIntendedTitle = "Unmark as Intended"

    /// Which of the two the menu offers for a row, or nil when neither applies
    /// (the agents agree). A fully marked row is only ever offered Unmark; a
    /// marked row where another agent now differs (1.9.0, per-agent marks)
    /// is offered Mark again, for that agent.
    static func intendedItem(for group: ServerGroup) -> IntendedItem? {
        if group.isDiffering { return .mark }
        return group.isDifferentOnPurpose ? .unmark : nil
    }

    /// An agent's config files, one full path per line.
    static func configPaths(_ paths: [String]) -> String {
        paths.joined(separator: "\n")
    }

    /// "Copy Path", or "Copy Paths" for an agent with two files (round 8: the
    /// same words as every other path menu).
    static func copyPathsTitle(count: Int) -> String {
        count == 1 ? copyPathTitle : "Copy Paths"
    }

    /// Config path menus (round 8): Settings > Agents, the card's "Used by", the Agents tab's paths and agent rows.
    /// One order everywhere: Show in Finder, Copy Path, a separator, then Open
    /// Config… last (it asks first; opening a config is the risky one).
    static let showInFinderTitle = "Show in Finder"
    static let copyPathTitle = "Copy Path"
    static let openConfigTitle = "Open Config"
    /// The status file isn't a config: same menu, its own word.
    static let openFileTitle = "Open File"

    /// The confirmation Open Config shows.
    static func openConfigQuestion(path: String) -> String {
        "Open \((path as NSString).lastPathComponent)?"
    }

    static let openConfigWarning = "One accidental change can stop an agent "
        + "from loading its servers, so edit it only if you know what you're changing. mcpock itself only reads it."

    /// The full path and the app it opens in, then the warning (r3 e2d0).
    static func openConfigDetails(path: String, appName: String?) -> String {
        let app = appName.map { "It opens in \($0)." } ?? "It opens in its default app."
        let textEdit = appName == "TextEdit" ? " TextEdit can turn straight quotes into curly ones, which breaks the file." : ""
        return path + "\n\n" + app + textEdit + " " + openConfigWarning
    }
    static let openConfigConfirm = "Open"

    /// Tooltip on a config path: the path, then the hint.
    static func configPathHelp(path: String) -> String {
        "\(path)\nRight-click for options"
    }
}

/// A server's right-click menu as data: what stands in it, in which order, and
/// what is grey. The order is the design manual's: what you do most, then this
/// server's special cases, then what to copy, and last, alone, the one that
/// takes it away. An item that can't be used is grey, never gone (Kika,
/// 23 Dec 2026), so each one is always in the same place.
enum ServerMenu {
    enum Item: Hashable, Sendable {
        case checkAgain, pause, resume, pin, unpin
        case allowFile, markIntended, unmarkIntended
        case copyErrors, askAgent
        case hide, show

        var title: String {
            switch self {
            case .checkAgain: return "Check Again"
            case .pause: return "Pause Checks"
            case .resume: return "Resume Checks"
            case .pin: return "Pin to Top"
            case .unpin: return "Unpin"
            case .allowFile: return "Allow This File"
            case .markIntended: return MenuText.markAsIntendedTitle
            case .unmarkIntended: return MenuText.unmarkAsIntendedTitle
            case .copyErrors: return MenuText.copyErrorsTitle
            case .askAgent: return MenuText.askAgentTitle
            case .hide: return "Hide This Server"
            case .show: return "Show in the List"
            }
        }

        var systemImage: String {
            switch self {
            case .checkAgain: return CardAction.checkAgain.systemImage
            case .pause: return "pause.circle"
            case .resume: return "play.circle"
            case .pin: return CardAction.pin.systemImage
            case .unpin: return CardAction.unpin.systemImage
            case .allowFile: return CardAction.allowFile.systemImage
            case .markIntended: return MenuText.IntendedItem.mark.systemImage
            case .unmarkIntended: return MenuText.IntendedItem.unmark.systemImage
            case .copyErrors: return "exclamationmark.bubble"
            case .askAgent: return "text.bubble"
            case .hide: return CardAction.hide.systemImage
            case .show: return "eye"
            }
        }
    }

    struct Entry: Equatable, Sendable {
        let item: Item
        let isUsable: Bool
    }

    /// A server that is off everywhere waits in its fold: a pin would do nothing there.
    static func groups(for group: ServerGroup, isPinned: Bool, isHidden: Bool) -> [[Entry]] {
        let isPaused = group.state == .paused
        // A row that waits for a file's OK is paused too, but not by her:
        // there is nothing to resume, and nothing to pause.
        let pause = isPaused && group.isPausedByUser
            ? Entry(item: .resume, isUsable: true) : Entry(item: .pause, isUsable: !isPaused)
        let intended = MenuText.intendedItem(for: group)
        return [
            [Entry(item: .checkAgain, isUsable: !isPaused), pause, Entry(item: isPinned ? .unpin : .pin, isUsable: isPinned || !group.isOffEverywhere)],
            [Entry(item: .allowFile, isUsable: group.awaitsFileOK),
             Entry(item: intended == .unmark ? .unmarkIntended : .markIntended, isUsable: intended != nil)],
            [Entry(item: .copyErrors, isUsable: MenuText.copyError(for: group) != nil),
             Entry(item: .askAgent, isUsable: ServerReport.canAskAgent(group))],
            [Entry(item: isHidden ? .show : .hide, isUsable: true)],
        ]
    }
}

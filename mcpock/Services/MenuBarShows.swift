import Foundation

/// What the menu bar item shows beside mcpock's icon (1.21, Kika's pick from
/// the polish mock, 18 Dec: "a setting for what the menu bar icon shows, with
/// a preview"). The icon and its small mark stay as they were in every case;
/// the number is in the bar's own text colour, never a status colour.
enum MenuBarShows: String, CaseIterable, Identifiable, Sendable {
    /// The icon alone: a mark on it when a server needs her (as before).
    case icon
    /// The icon, and how many servers need her; no number when none does.
    case needsYou
    /// The icon, and the servers that are fine of all in use: "4/6", always.
    case fine

    /// The number of what needs her, as in the map's mock (Kika, 22 Dec 2026).
    static let `default` = MenuBarShows.needsYou

    var id: String { rawValue }

    /// The segment's word in Settings.
    var title: String {
        switch self {
        case .icon: return "Icon"
        case .needsYou: return "Needs you"
        case .fine: return "Fine"
        }
    }

    /// The segment's tooltip: the whole sentence.
    var detail: String {
        switch self {
        case .icon: return "The icon only, with a small mark on it when a server needs you"
        case .needsYou: return "The icon and how many servers need you. No number when none does"
        case .fine: return "The icon and how many servers are fine, of all it checks. Always shown"
        }
    }

    /// The text beside the icon for the rows the panel lists, or nil for none.
    /// The counts are the panel's own: what needs her is the Needs you
    /// section's count.
    func text(for groups: [ServerGroup], others: Int = 0) -> String? {
        let needs = groups.filter(PanelSections.needsYou).count + others
        switch self {
        case .icon:
            return nil
        case .needsYou:
            return needs > 0 ? "\(needs)" : nil
        case .fine:
            // Fine is the status file's word: it answered. One that is paused,
            // waits for its app or is run by it is not checked, so it is on
            // neither side, and the two differ by what needs her.
            let fine = groups.filter { StatusSnapshot.statusWords($0) == "fine" }.count
            let checking = groups.filter { $0.state == .unknown }.count
            let checked = fine + groups.filter(PanelSections.needsYou).count
            return checked > 0 ? "\(fine)/\(checked + checking)" : nil
        }
    }

    /// The preview in Settings: a made-up Mac where 2 of 6 servers need her.
    var sampleText: String? {
        switch self {
        case .icon: return nil
        case .needsYou: return "2"
        case .fine: return "4/6"
        }
    }

    static let sampleHelp = "A sample: 2 of 6 servers need you"
    static let settingTitle = "Menu bar"

    /// VoiceOver, after the icon's own label: ", 2 need you", ", 4 of 6 fine".
    func spoken(for groups: [ServerGroup], others: Int = 0) -> String {
        guard let text = text(for: groups, others: others) else { return "" }
        switch self {
        case .icon: return ""
        case .needsYou: return ", \(text) need\(text == "1" ? "s" : "") you"
        case .fine: return ", \(text.replacingOccurrences(of: "/", with: " of ")) fine"
        }
    }
}

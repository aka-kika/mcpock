import Foundation

/// All servers, or only what needs her: how `AgentSections` can narrow an
/// agent's list. The panel's toggle for it left with the tabs (22 Dec 2026).
enum PanelFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case problems

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All"
        case .problems: return "Needs you"
        }
    }
}

/// What needs her, how much, and what a search matches: the rules the list,
/// the menu bar and the agent sections share. Pure, and nonisolated like
/// every static on a plain enum, so `PanelSectionsTests` covers it without a
/// view. (The sectioned list itself left with the tabs, 22 Dec 2026.)
enum PanelSections {
    /// Rank inside "Needs you": broken, then degraded, then differs. `nil` means
    /// the row doesn't need you. A broken row that also differs ranks as broken,
    /// the louder problem. Paused and self-managed rows never need you: the first
    /// is the user's own choice, the second lives inside its host app.
    ///
    /// **Unknown never needs you** (Phase 7): for the first ~20 s after launch every
    /// server is unknown, and ranking them here piled the whole list into Needs
    /// you as "Checking". A row that hasn't been checked yet stays in its normal
    /// section with the unknown ring, and the summary line starts with "Checking…".
    static func needsYouRank(_ group: ServerGroup) -> Int? {
        switch group.state {
        case .broken: return 0
        // A ${VAR} mcpock can't fill is nothing for her to fix here (r3 b964).
        // Unless another of its agents needs a sign-in: that one is hers, and
        // the widgets and the status tool count it (review 12 Dec, A6).
        case .degraded: return (group.notCheckedHere && !group.needsSignIn) ? nil : 1
        case .healthy: return group.attentionWhileHealthy ? 2 : nil
        // Waiting for a closed app is calm: not a problem to fix (2026-10-16).
        case .unknown, .selfManaged, .paused, .needsApp, .off: return nil
        }
    }

    static func needsYou(_ group: ServerGroup) -> Bool {
        needsYouRank(group) != nil
    }

    /// The worst rank among the rows that need you (0 broken, 1 degraded, 2
    /// differs), or nil when nothing does. Tints the footer's attention toggle.
    static func worstNeedsYouRank(_ groups: [ServerGroup]) -> Int? {
        groups.compactMap(needsYouRank).min()
    }

    /// Search: case- and diacritic-insensitive substring match on the server name,
    /// any source label (typing "cursor" finds everything Cursor declares) or any
    /// tool name (the field says "Search servers or tools"). Blank matches all.
    static func matches(_ group: ServerGroup, query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }
        if group.name.localizedStandardContains(needle) { return true }
        if group.sourceLabels.contains(where: {
            $0.localizedStandardContains(needle) || AgentBadge.displayLabel($0).localizedStandardContains(needle)
        }) { return true }
        return group.tools.contains { $0.name.localizedStandardContains(needle) }
    }
}

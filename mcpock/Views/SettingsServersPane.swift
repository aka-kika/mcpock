import SwiftUI

/// What Settings says with nothing to list. After the first pass it says
/// where mcpock looked, instead of "Still looking" forever (r3 ba40).
@MainActor
enum SettingsEmptyText {
    static let whereItLooked = "mcpock read the config files of the agents it knows and the hidden folders, "
        + "~/.config and Application Support in your home folder."

    static func servers(monitor: HealthMonitor?) -> String {
        guard let monitor else { return "No servers yet." }
        return monitor.hasCompletedFirstPass ? "No servers found. " + whereItLooked : "Still looking for servers\u{2026}"
    }

    static func agents(monitor: HealthMonitor?) -> String {
        guard let monitor else { return "No agents yet." }
        return monitor.hasCompletedFirstPass ? "No agents found. " + whereItLooked : "Still looking for agents\u{2026}"
    }
}

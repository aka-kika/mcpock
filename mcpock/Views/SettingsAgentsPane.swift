import SwiftUI

/// One agent as the Agents pane lists it: its name, how many servers it
/// declares, and the config file(s) those came from.
struct SettingsAgentEntry: Identifiable, Hashable, Sendable {
    /// The agent part of a source label ("Hermes" for "Hermes · scribe").
    let agent: String
    /// Distinct config paths, sorted. Usually one; a scanned agent may have one
    /// per folder.
    let paths: [String]
    /// Distinct servers (display rows) this agent declares.
    let serverCount: Int

    var id: String { agent }
}

/// The Agents pane (v1.5 spec, Phase 5; a grouped form since round 8): a
/// read-only list of the agents discovery found, with the config path each one
/// reads. Right-click a path for Show in Finder, Copy Path and, last, Open
/// Config…. mcpock never writes to these files.
struct SettingsAgentsPane: View {
    var monitor: HealthMonitor?
    let theme: ThemeColors

    static let intro = "Agents mcpock found on this Mac, with the config file each one reads. "
        + "Right-click a file for options; mcpock only reads it."

    private static let badgeSize: CGFloat = 24

    /// One entry per agent, from every group's sources. Agents are deduplicated
    /// by their label's agent part, so "Hermes" and "Hermes · scribe" are one
    /// row with two paths, and a server declared in three of Cursor's projects
    /// counts once. Pure, so `SettingsPanesTests` covers it without a monitor.
    /// `emptyAgents`: installed agents with no servers, listed too (1.12.1,
    /// Grok Bot; `HealthMonitor.serverlessAgents`).
    nonisolated static func entries(from groups: [ServerGroup], emptyAgents: [String] = []) -> [SettingsAgentEntry] {
        var paths: [String: Set<String>] = [:]
        var servers: [String: Set<String>] = [:]
        for agent in emptyAgents { servers[agent] = [] }
        for group in groups {
            for source in group.sources {
                let agent = AgentBadge.agentName(fromLabel: source.agent)
                guard !agent.isEmpty else { continue }
                servers[agent, default: []].insert(group.name)
                if !source.path.isEmpty {
                    paths[agent, default: []].insert(source.path)
                }
            }
        }
        return servers.keys
            .sorted { a, b in
                // aka last, as on the Agents tab (round 6).
                let (lastA, lastB) = (AgentSections.isAlwaysLast(a), AgentSections.isAlwaysLast(b))
                if lastA != lastB { return lastB }
                return a.localizedStandardCompare(b) == .orderedAscending
            }
            .map { agent in
                SettingsAgentEntry(
                    agent: agent,
                    paths: (paths[agent] ?? []).sorted(),
                    serverCount: servers[agent]?.count ?? 0
                )
            }
    }

    /// "14 agents · 16 config files", the pane's footer.
    nonisolated static func countText(_ entries: [SettingsAgentEntry]) -> String {
        let files = Set(entries.flatMap(\.paths)).count
        return "\(entries.count) agent\(entries.count == 1 ? "" : "s") · \(files) config file\(files == 1 ? "" : "s")"
    }

    private var entries: [SettingsAgentEntry] {
        Self.entries(from: monitor?.groups ?? [], emptyAgents: monitor?.serverlessAgents ?? [])
    }

    var body: some View {
        let entries = self.entries
        Form {
            Section {
                if entries.isEmpty {
                    Text(SettingsEmptyText.agents(monitor: monitor))
                        .foregroundStyle(theme.textTertiary)
                } else {
                    ForEach(entries) { entry in
                        row(entry)
                    }
                }
            } header: {
                SettingsFormHeader(title: "Where servers come from", text: Self.intro, theme: theme)
            } footer: {
                Text(Self.countText(entries))
                    .font(Theme.caption)
                    .foregroundStyle(theme.textTertiary)
            }
            onlineSection
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .panelScrollIndicators()
    }

    @AppStorage(AppPreferences.includeConnectorsKey, store: AppPreferences.store) private var includeConnectors = false
    @AppStorage(AppPreferences.showManagedOnlineKey, store: AppPreferences.store) private var showManagedOnline = true
    @State private var managedNames: [String: String] = AppPreferences.loadManagedOnlineNames()

    static let connectorsHelp = "Shows your Claude account's connectors under the agents. mcpock asks Claude Code for its list "
        + "(claude mcp list), at most every 30 minutes; Claude Code starts its servers to answer. "
        + ClaudeConnectors.footnote
    static let managedOnlineHelp = "One row for each agent that keeps its servers on its website: a link to that page. "
        + "mcpock can't read them. Type their names if you want them listed. "
        + "Put a server's address after its name (bridge https://example.com/mcp) and mcpock checks that it answers; "
        + "no key is needed and none is sent."

    /// Servers that are not in a file on this Mac (22 Nov).
    @ViewBuilder
    private var onlineSection: some View {
        Section {
            Toggle(isOn: $includeConnectors) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Include claude.ai connectors")
                        .foregroundStyle(theme.textPrimary)
                    Text(Self.connectorsHelp)
                        .font(Theme.caption)
                        .foregroundStyle(theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Toggle(isOn: $showManagedOnline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Show agents managed online")
                        .foregroundStyle(theme.textPrimary)
                    Text(Self.managedOnlineHelp)
                        .font(Theme.caption)
                        .foregroundStyle(theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if showManagedOnline {
                ForEach(ManagedOnline.all) { agent in
                    TextField(agent.name, text: Binding(
                        get: { managedNames[agent.id] ?? "" },
                        set: { value in
                            managedNames[agent.id] = value
                            AppPreferences.saveManagedOnlineNames(managedNames)
                        }
                    ), prompt: Text("Server names, with commas; a name can have its address"))
                }
            }
        } header: {
            Text("Not on this Mac")
        }
    }

    private func row(_ entry: SettingsAgentEntry) -> some View {
        HStack(alignment: .top, spacing: 10) {
            // The panel's badge view, so a later logo pass changes both at once.
            AgentBadgeView(badge: AgentBadge.forLabel(entry.agent), theme: theme, size: Self.badgeSize)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(AgentBadge.displayLabel(entry.agent))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                    Text("\(entry.serverCount) server\(entry.serverCount == 1 ? "" : "s")")
                        .font(Theme.caption)
                        .foregroundStyle(theme.textTertiary)
                }
                if entry.serverCount == 0, let line = AgentRegistry.listedWhenEmpty[entry.agent] {
                    Text("\(AgentRegistry.emptyStatus(for: entry.agent)). \(line)")
                        .font(Theme.caption)
                        .foregroundStyle(theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if entry.paths.isEmpty {
                    Text("Config path unknown")
                        .font(Theme.mono)
                        .foregroundStyle(theme.textTertiary)
                } else {
                    ForEach(entry.paths, id: \.self) { path in
                        ConfigPathRow(path: path, theme: theme)
                            .padding(.leading, -5)
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }
}

/// A grouped form's first section header (round 8): the pane's title and one
/// line of what it's for, in place of the old headers above the lists.
struct SettingsFormHeader: View {
    let title: String
    let text: String
    let theme: ThemeColors

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
            Text(text)
                .font(Theme.caption)
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .textCase(nil)
        .padding(.bottom, 2)
    }
}

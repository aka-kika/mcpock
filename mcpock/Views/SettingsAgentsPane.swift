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

/// One row of the Agents page: what discovery found about an agent, and what
/// mcpock knows about connecting it.
struct SettingsAgentRow: Identifiable, Sendable {
    /// As people read it: "Claude Code", not the label "Code".
    let name: String
    /// What its logo goes by.
    let badgeLabel: String
    let paths: [String]
    let serverCount: Int
    /// Set for an agent whose file mcpock can read its own entry in: the row
    /// says whether it is connected.
    var host: AgentHost?
    /// Set for an agent mcpock has a line for, but can't say more about.
    var target: ConnectSnippets.Target?

    var id: String { name }
}

/// The Agents page (one page since 23 Dec 2026, by Kika's design manual; before,
/// Agents and Connect listed the same agents twice). First "Let Claude set it
/// up", then one row per agent on this Mac: its logo, its name, its servers
/// and file, whether it has mcpock, and a menu. Then what is online, and how
/// agents read mcpock. Connect and Remove change one agent's file, only on her
/// press and only mcpock's own entry (`AgentConnector`); the line to paste by
/// hand, and Claude, do the same job.
struct SettingsAgentsPane: View {
    var monitor: HealthMonitor?
    let theme: ThemeColors
    var helperPath: String = ConnectSnippets.helperPath()
    /// The file `mcpock-mcp` reads.
    var statusFilePath: String = MCPockStatus.defaultDirectory()
        .appendingPathComponent(MCPockStatus.fileName).path

    /// Which copy button just ran, for its short "Copied" / checkmark state.
    @State private var copiedID: String?
    @State private var resetTask: Task<Void, Never>?
    /// Each agent: connected, not connected, or not on this Mac (read off the main thread).
    @State private var statuses: [String: AgentHost.Status] = [:]
    /// The agents with an entry of ours to remove, even a broken one.
    @State private var withEntry: Set<String> = []
    @State private var readCount = 0
    /// The agent whose file is being changed; the other buttons wait.
    @State private var working: String?
    /// What to do next, or why nothing happened, under the row it is about.
    @State private var after: (row: String, text: String)?

    // MARK: - The rows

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

    /// Every agent on this Mac, once: the ones discovery found, then the ones
    /// that are here with no servers yet, by name; aka last, and "Other
    /// agents" under everything. Pure, so `SettingsPanesTests` covers it.
    nonisolated static func rows(
        entries: [SettingsAgentEntry], hostsHere: [AgentHost], targetsHere: [ConnectSnippets.Target], home: URL
    ) -> [SettingsAgentRow] {
        var rows = entries.map { entry in
            let name = AgentBadge.displayLabel(entry.agent)
            return SettingsAgentRow(
                name: name, badgeLabel: entry.agent, paths: entry.paths, serverCount: entry.serverCount,
                // By the label too: Codex reads as "Codex / ChatGPT desktop".
                host: AgentHost.all.first { $0.name == name || $0.name == entry.agent },
                target: targetsHere.first { $0.name == name || $0.name == entry.agent }
            )
        }
        for host in hostsHere where !rows.contains(where: { $0.host?.id == host.id }) {
            let file = host.fileURL(home: home).path
            rows.append(SettingsAgentRow(
                name: AgentBadge.displayLabel(host.name), badgeLabel: host.name,
                paths: FileManager.default.fileExists(atPath: file) ? [file] : [], serverCount: 0, host: host
            ))
        }
        for target in targetsHere where !rows.contains(where: { $0.target == target }) {
            rows.append(SettingsAgentRow(name: target.name, badgeLabel: target.badgeLabel, paths: [],
                                         serverCount: 0, target: target))
        }
        func rank(_ row: SettingsAgentRow) -> Int {
            row.name == otherAgents ? 2 : AgentSections.isAlwaysLast(row.badgeLabel) ? 1 : 0
        }
        return rows.sorted { a, b in
            rank(a) != rank(b) ? rank(a) < rank(b) : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    nonisolated static let otherAgents = "Other agents"

    /// The row's second line: "5 servers \u{00B7} ~/.cursor/mcp.json".
    nonisolated static func line(_ row: SettingsAgentRow) -> String {
        if row.name == otherAgents { return "Anything else that reads JSON" }
        guard row.serverCount > 0 else {
            if AgentRegistry.listedWhenEmpty[row.badgeLabel] != nil { return AgentRegistry.emptyStatus(for: row.badgeLabel) }
            return "No servers yet"
        }
        let servers = "\(row.serverCount) server\(row.serverCount == 1 ? "" : "s")"
        switch row.paths.count {
        case 0: return servers
        case 1: return servers + " \u{00B7} " + CardText.shortPath(row.paths[0])
        default: return servers + " \u{00B7} \(row.paths.count) config files"
        }
    }

    /// The whole story behind that line: every file, or why there is none.
    nonisolated static func lineHelp(_ row: SettingsAgentRow) -> String {
        if row.serverCount == 0, let why = AgentRegistry.listedWhenEmpty[row.badgeLabel] { return why }
        return row.paths.isEmpty ? "" : row.paths.joined(separator: "\n") + "\nRight-click for options"
    }

    /// "14 agents · 16 config files", beside the heading.
    nonisolated static func countText(_ entries: [SettingsAgentEntry]) -> String {
        let files = Set(entries.flatMap(\.paths)).count
        return "\(entries.count) agent\(entries.count == 1 ? "" : "s") · \(files) config file\(files == 1 ? "" : "s")"
    }

    /// The agents without a status keep their line to copy.
    static var otherTargets: [ConnectSnippets.Target] {
        ConnectSnippets.targets.filter { target in !AgentHost.all.contains { $0.name == target.name } }
    }

    /// Only an agent that is on this Mac has a row (Kika, 22 Dec 2026); "Other
    /// agents" always has.
    static func isOnThisMac(_ target: ConnectSnippets.Target) -> Bool {
        switch target.name {
        case "Cline":
            return FileManager.default.fileExists(atPath: home
                .appendingPathComponent("Library/Application Support/Code/User/globalStorage/saoudrizwan.claude-dev").path)
        case "aka":
            return FileManager.default.fileExists(atPath: "/Applications/aka.app")
                || FileManager.default.fileExists(atPath: home.appendingPathComponent("Applications/aka.app").path)
        default:
            return true
        }
    }

    // MARK: - Words

    private static let claudeID = "claude"

    /// How long each button shows its "Copied" state.
    static let claudeCopiedSeconds: Double = 2
    static let rowCopiedSeconds: Double = 1.6

    static let claudeTitle = "Copy for Claude"
    /// Says the copies hold keys and the work goes file by file (r3 0177).
    static let claudeText = "Then your agents can answer \u{201C}check my mcpock\u{201D}. Paste it into Claude Code: "
        + "it adds mcpock to your agents one file at a time, and keeps a copy of each file beside it first. "
        + "The copies hold the same keys: delete them once all is well."
    static let copyLineTitle = "Copy the Line"
    static let connectTitle = "Connect"
    static let connectingTitle = "Connecting"
    static let removeTitle = "Remove"
    static let footerText = "Connect adds one entry, mcpock\u{2019}s own, and saves a copy of the file first. "
        + "The helper only reads mcpock\u{2019}s own status file."
    static let statusFileHelp = "The helper answers from this file. mcpock updates it after every check."

    /// Under the status file when its last write failed.
    static func statusFileErrorText(_ error: String) -> String {
        let reason = error.hasSuffix(".") ? error : error + "."
        return "Could not save it: \(reason) Your agents see the last results it saved."
    }

    static let connectorsNote = "Asks Claude Code for its list, at most every 30 minutes"
    static let connectorsHelp = "Shows your Claude account's connectors under the agents. mcpock asks Claude Code for its list "
        + "(claude mcp list), at most every 30 minutes; Claude Code starts its servers to answer. "
        + ClaudeConnectors.footnote
    static let managedOnlineNote = "They keep their servers on their own website"
    static let managedOnlineHelp = "One row for each agent that keeps its servers on its website: a link to that page. "
        + "mcpock can't read them. Type their names if you want them listed."
    static let managedNamesNote = "Type server names with commas. With an address after a name "
        + "(bridge https://example.com/mcp) mcpock checks that it answers; no key is sent."

    // MARK: - The page

    @AppStorage(AppPreferences.includeConnectorsKey, store: AppPreferences.store) private var includeConnectors = false
    @AppStorage(AppPreferences.showManagedOnlineKey, store: AppPreferences.store) private var showManagedOnline = true
    @State private var managedNames: [String: String] = AppPreferences.loadManagedOnlineNames()

    private var helperExists: Bool { FileManager.default.isExecutableFile(atPath: helperPath) }

    var body: some View {
        let entries = Self.entries(from: monitor?.groups ?? [], emptyAgents: monitor?.serverlessAgents ?? [])
        SettingsPage {
            claudeCard
            if ConnectSnippets.isTemporaryLocation(helperPath) {
                VStack(alignment: .leading, spacing: 4) {
                    SettingsHeading(title: ConnectSnippets.moveTitle, theme: theme)
                    SettingsNote(text: ConnectSnippets.moveText, color: theme.textPrimary)
                }
                .padding(.top, SettingsMetrics.group)
            }

            SettingsHeading(title: "On this Mac", value: entries.isEmpty ? nil : Self.countText(entries), theme: theme)
                .padding(.top, SettingsMetrics.group)
            // Only once read: before that the list would show an agent and drop it.
            if entries.isEmpty && statuses.isEmpty {
                SettingsNote(text: SettingsEmptyText.agents(monitor: monitor), color: theme.textSecondary)
                    .padding(.top, Tokens.spaceLabel)
            } else {
                SettingsGroup(theme: theme) {
                    ForEach(Self.rows(
                        entries: entries,
                        hostsHere: AgentHost.all.filter { statuses[$0.id].map { $0 != .notInstalled } ?? false },
                        targetsHere: Self.otherTargets.filter(Self.isOnThisMac), home: Self.home
                    )) { agentRow($0) }
                }
            }

            SettingsHeading(title: "Online", theme: theme)
                .padding(.top, SettingsMetrics.group)
            SettingsGroup(theme: theme) {
                SettingsSwitchRow(title: "Include claude.ai connectors", note: Self.connectorsNote,
                                  theme: theme, isOn: $includeConnectors)
                    .help(Self.connectorsHelp)
                SettingsSwitchRow(title: "Show agents managed online", note: Self.managedOnlineNote,
                                  theme: theme, isOn: $showManagedOnline)
                    .help(Self.managedOnlineHelp)
                if showManagedOnline {
                    ForEach(ManagedOnline.all) { agent in
                        SettingsRow(title: agent.name, theme: theme) {
                            SettingsField(prompt: "Server names", text: names(of: agent), theme: theme)
                                .accessibilityLabel("Servers of \(agent.name)")
                        }
                    }
                }
            }
            if showManagedOnline {
                SettingsNote(text: Self.managedNamesNote, color: theme.textSecondary)
                    .padding(.top, 8)
            }

            SettingsHeading(title: "How agents read mcpock", theme: theme)
                .padding(.top, SettingsMetrics.group)
            SettingsGroup(theme: theme) {
                SettingsRow(title: "Helper", theme: theme) {
                    if helperExists {
                        pathRow(helperPath, openTitle: nil)
                    } else {
                        Text("Missing from this copy of mcpock")
                            .font(Tokens.valueFont)
                            .foregroundStyle(theme.badText)
                    }
                }
                // Next to the helper that reads it (1.13, from General).
                SettingsRow(title: "Status file", theme: theme) {
                    pathRow(statusFilePath, openTitle: MenuText.openFileTitle)
                }
                .help(Self.statusFileHelp)
            }
            if let error = monitor?.statusFileError {
                SettingsNote(text: Self.statusFileErrorText(error), color: theme.badText)
                    .padding(.top, 8)
            }
            SettingsNote(text: Self.footerText, color: theme.textSecondary)
                .padding(.top, 8)
        }
        .onAppear { refreshStatuses() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in refreshStatuses() }
    }

    private func pathRow(_ path: String, openTitle: String?) -> some View {
        // Its hover fill reaches 5 past the words: they end on the page's edge.
        ConfigPathRow(path: path, theme: theme, openTitle: openTitle,
                      font: .system(size: Tokens.typeCode, design: .monospaced))
            .padding(.trailing, -5)
    }

    private func names(of agent: ManagedOnlineAgent) -> Binding<String> {
        Binding(
            get: { managedNames[agent.id] ?? "" },
            set: { value in
                managedNames[agent.id] = value
                AppPreferences.saveManagedOnlineNames(managedNames)
            }
        )
    }

    // MARK: - Let Claude set it up

    /// The main way: Claude Code does the whole setup. The button sits under
    /// the text, where the eye lands after reading it.
    private var claudeCard: some View {
        HStack(alignment: .top, spacing: Tokens.iconGap) {
            AgentBadgeView(badge: AgentBadge.forLabel(AgentRegistry.claudeCodeLabel), theme: theme, size: SettingsMetrics.badge)
                .padding(.leading, -SettingsMetrics.badgeInset)
                .padding(.top, -2)
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Let Claude set it up")
                        .font(.system(size: Tokens.typeRow, weight: .medium))
                        .foregroundStyle(theme.textHeading)
                    SettingsNote(text: Self.claudeText, color: theme.textSecondary)
                }
                claudeButton
            }
            Spacer(minLength: 0)
        }
        .padding(Tokens.spaceDivider)
        .background {
            RoundedRectangle(cornerRadius: Tokens.radiusCard, style: .continuous).fill(theme.fieldFill)
        }
    }

    /// The app's normal grey button. A copy fades in a Claude-orange capsule
    /// with "Copied" on top of it for 2 s, then eases back. An overlay, not a
    /// style swap: the native bezel and the width stay exactly as they are,
    /// and a click can't land on the overlay.
    private var claudeButton: some View {
        let copied = copiedID == Self.claudeID
        return Button {
            copy(ConnectSnippets.claudeSetupPrompt(path: helperPath), id: Self.claudeID,
                 for: Self.claudeCopiedSeconds)
        } label: {
            Label(Self.claudeTitle, systemImage: "doc.on.doc")
                .font(.system(size: Tokens.typeValue))
                .frame(minWidth: 124)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .overlay {
            ZStack {
                Capsule().fill(Theme.claudeOrange)
                Label("Copied", systemImage: "checkmark")
                    .font(.system(size: Tokens.typeValue, weight: .medium))
                    .foregroundStyle(.white)
            }
            .opacity(copied ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .help("Copy a prompt for Claude Code that connects mcpock to every agent on this Mac")
        .accessibilityLabel(copied ? "Copied" : Self.claudeTitle)
    }

    // MARK: - An agent

    private func agentRow(_ row: SettingsAgentRow) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Tokens.iconGap) {
                AgentBadgeView(badge: AgentBadge.forLabel(row.badgeLabel), theme: theme, size: SettingsMetrics.badge)
                    .padding(.leading, -SettingsMetrics.badgeInset)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name)
                        .font(Tokens.rowFont)
                        .foregroundStyle(theme.textPrimary)
                    Text(Self.line(row))
                        .font(Tokens.noteFont)
                        .foregroundStyle(theme.textSecondary)
                        .truncationMode(.middle)
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                status(row)
                AgentMoreMenu(isCopied: copiedID == row.id, name: row.name, theme: theme) { menuItems(row) }
            }
            .frame(height: SettingsMetrics.rowHeight)
            .contentShape(Rectangle())
            .help(Self.lineHelp(row))
            .contextMenu { menuItems(row) }
            // One line saying what to do next (Design Ops, agents.after).
            if let after, after.row == row.id {
                SettingsNote(text: after.text, color: theme.textPrimary)
                    .padding(.leading, SettingsMetrics.badge - SettingsMetrics.badgeInset + Tokens.iconGap)
                    .padding(.bottom, 12)
            }
        }
    }

    @ViewBuilder
    private func status(_ row: SettingsAgentRow) -> some View {
        if let host = row.host, statuses[host.id] == .notConnected {
            CardButton(title: working == host.id ? Self.connectingTitle : Self.connectTitle,
                       help: Self.connectHelp(host), theme: theme) { change(host, row: row, connect: true) }
                .disabled(working != nil || !canConnect)
                .fixedSize()
        } else if let host = row.host, let status = statuses[host.id] {
            HStack(spacing: 5) {
                switch status {
                case .connected:
                    Circle().fill(theme.statusHealthy).frame(width: 7, height: 7)
                    Text("Connected")
                case .turnedOff:
                    Text("Turned off")
                        .help("The mcpock entry is there but switched off in this file")
                case .notConnected, .notInstalled:
                    EmptyView()
                }
            }
            .font(Tokens.valueFont)
            .foregroundStyle(theme.textSecondary)
            .fixedSize()
        }
    }

    /// The same items for every agent, grey when this one has no use for them.
    @ViewBuilder
    private func menuItems(_ row: SettingsAgentRow) -> some View {
        Button(Self.copyLineTitle) { copyLine(row) }
            .disabled(row.host == nil && row.target == nil)
        Divider()
        if row.paths.count > 1 {
            ForEach(row.paths, id: \.self) { path in
                Menu(CardText.shortPath(path)) { ConfigPathMenuItems(path: path) }
            }
        } else {
            ConfigPathMenuItems(path: row.paths.first)
        }
        Divider()
        Button(Self.removeTitle) { if let host = row.host { change(host, row: row, connect: false) } }
            .disabled(working != nil || !(row.host.map { withEntry.contains($0.id) } ?? false))
    }

    // MARK: - Connect and Remove

    /// Not from the disk image: that helper is gone once it is ejected.
    private var canConnect: Bool { helperExists && !ConnectSnippets.isTemporaryLocation(helperPath) }

    /// "Adds mcpock to ~/.cursor/mcp.json. A copy of the file is saved first."
    nonisolated static func connectHelp(_ host: AgentHost) -> String {
        "Adds mcpock to \(CardText.shortPath(host.fileURL(home: home).path)). A copy of the file is saved first."
    }

    /// "Connected. Start a new Codex session. Then say “set up mcpock”."
    nonisolated static func doneText(_ host: AgentHost, connect: Bool) -> String {
        connect ? "Connected. \(host.after) Then say \u{201C}set\u{00A0}up\u{00A0}mcpock\u{201D}." : "Removed. \(host.spokenName) forgets it the next time it starts."
    }

    private func change(_ host: AgentHost, row: SettingsAgentRow, connect: Bool) {
        working = host.id
        after = nil
        let helper = helperPath
        Task { @MainActor in
            // The demo's agents are made up: only the picture changes.
            let isDemo = DemoData.isActiveForApp()
            let problem: AgentConnector.Problem? = isDemo ? nil : connect
                ? await AgentConnector.connect(host, helper: helper, home: Self.home)
                : await AgentConnector.remove(host, home: Self.home)
            working = nil
            after = (row.id, problem?.text ?? Self.doneText(host, connect: connect))
            guard isDemo else {
                refreshStatuses()
                if problem == nil { await monitor?.agentFileChanged() }
                return
            }
            statuses[host.id] = connect ? .connected : .notConnected
            if connect { withEntry.insert(host.id) } else { withEntry.remove(host.id) }
        }
    }

    private func copyLine(_ row: SettingsAgentRow) {
        if let host = row.host {
            copy(host.setup(helper: helperPath), id: row.id, for: Self.rowCopiedSeconds)
            let file = host.fileURL(home: Self.home).path
            let place = host.format.isClaudeCode ? "Run it in Terminal" : "It goes in \(CardText.shortPath(file))"
            after = (row.id, "Copied. \(place). Then: \(host.after)")
        } else if let target = row.target {
            copy(ConnectSnippets.snippet(target.format, path: helperPath), id: row.id, for: Self.rowCopiedSeconds)
            after = (row.id, "Copied. It goes in: \(target.destination).")
        }
    }

    // MARK: - Reading and copying

    nonisolated private static var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    /// Read again whenever Settings comes to the front, so a line pasted meanwhile shows.
    /// The newest read wins: an older one that ends later is dropped.
    private func refreshStatuses() {
        readCount += 1
        let read = readCount
        Task.detached {
            let home = Self.home
            let found = Dictionary(uniqueKeysWithValues: AgentHost.all.map { ($0.id, $0.status(home: home)) })
            let entries = Set(AgentHost.all.filter { $0.hasOwnEntry(home: home) }.map(\.id))
            await MainActor.run {
                guard read == readCount else { return }
                statuses = found
                withEntry = entries
            }
        }
    }

    private func copy(_ text: String, id: String, for seconds: Double) {
        PanelState.copyToPasteboard(text)
        withAnimation(.easeOut(duration: Tokens.hoverIn)) { copiedID = id }
        resetTask?.cancel()
        resetTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: Tokens.hoverOut)) { copiedID = nil }
        }
    }
}

/// The three dots at the end of an agent's row. Its drawing, not its box, ends
/// on the page's edge.
private struct AgentMoreMenu<Items: View>: View {
    let isCopied: Bool
    let name: String
    let theme: ThemeColors
    @ViewBuilder let items: Items
    @State private var isHovered = false

    private static var size: CGFloat { 24 }

    var body: some View {
        Menu { items } label: {
            Image(systemName: isCopied ? "checkmark" : "ellipsis")
                .font(.system(size: Tokens.typeValue, weight: .regular))
                .foregroundStyle(isCopied ? theme.statusHealthy : isHovered ? theme.glyphHover : theme.glyphRest)
                .frame(width: Self.size, height: Self.size)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .tokenHover($isHovered)
        .padding(.trailing, -(Self.size - Tokens.typeValue) / 2)
        .help("More for \(name)")
        .accessibilityLabel("More for \(name)")
    }
}

/// A text field on the right of a row, as wide in every row.
private struct SettingsField: View {
    let prompt: String
    @Binding var text: String
    let theme: ThemeColors

    var body: some View {
        TextField("", text: $text, prompt: Text(prompt).foregroundStyle(theme.textFaint))
            .textFieldStyle(.plain)
            .font(.system(size: Tokens.typeValue))
            .foregroundStyle(theme.textPrimary)
            .padding(.horizontal, 8)
            .frame(width: 280, height: 26)
            .background {
                RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous).fill(theme.fieldFill)
            }
    }
}

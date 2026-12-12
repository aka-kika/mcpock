import SwiftUI

/// The Agents tab (v1.5 spec, Phase 4): one row per agent, sorted by what needs
/// you. One line per agent since the premium look (22 Nov). One agent open at a time.
/// Round 5: the open agent lists all its servers (problems first) or, with the
/// footer's attention toggle pressed, only its problem servers. Clicking one
/// selects it and opens the same detail card as the Servers tab, staying here;
/// the arrow keys and Escape work as they do there. Round 8: every agent starts
/// closed; the one she opens stays open, also the next time the panel opens.
/// With the attention toggle pressed (round 9), agents with nothing wrong stay
/// in the list too, dimmed, below a thin divider, so the tab never looks half
/// empty; they open the same way as any other row.
struct AgentsListView: View {
    let sections: [AgentSection]
    @Bindable var panel: PanelState
    let theme: ThemeColors

    /// The first dimmed section's index, so a divider can mark where the
    /// agents that need you end and the fine ones begin. nil when nothing is
    /// dimmed, or when every section is (nothing needs you at all).
    private var firstDimmedIndex: Int? {
        guard panel.filter == .problems else { return nil }
        let index = sections.firstIndex { AgentSections.isDimmed($0, filter: panel.filter) }
        return (index ?? 0) > 0 ? index : nil
    }

    var body: some View {
        let open = panel.openAgent(in: sections)
        let groups = Dictionary(panel.monitor.visibleGroups.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let dividerBefore = firstDimmedIndex
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Tokens.rowGap) {
                    ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                        if index == dividerBefore {
                            Rectangle().fill(theme.divider).frame(height: Tokens.hairline)
                                .padding(.horizontal, Tokens.rowPadding)
                                .padding(.vertical, 4)
                        }
                        AgentRowView(
                            section: section,
                            isOpen: open == section.agent,
                            isDimmed: AgentSections.isDimmed(section, filter: panel.filter),
                            groups: groups,
                            panel: panel,
                            theme: theme,
                            toggle: { toggle(section.agent) }
                        )
                        .id(section.agent)
                    }
                    // Under the agents (22 Nov): the account's connectors and
                    // the agents managed online. Not while she searches: the
                    // search is for servers and agents mcpock checks.
                    if panel.query.trimmingCharacters(in: .whitespaces).isEmpty {
                        AccountSectionsView(panel: panel, theme: theme)
                    }
                }
                .padding(.horizontal, Tokens.rowInset)
                .padding(.bottom, 8)
            }
            // The first name's ink starts a line's room under the rule. A
            // margin, not padding: an agent opened low scrolls up to it, and
            // its fill must not end up against the line.
            .contentMargins(.top, 8, for: .scrollContent)
            .panelScrollIndicators()
            // An agent opened low in the list comes up to the top, so its
            // servers are on screen rather than under the footer.
            .onChange(of: panel.expandedAgent) { _, agent in
                guard let agent else { return }
                withAnimation(.easeInOut(duration: 0.15)) { proxy.scrollTo(agent, anchor: .top) }
            }
            // Back to the agent she left open, if the list reopened scrolled away.
            .onAppear {
                guard let open else { return }
                proxy.scrollTo(open, anchor: .top)
            }
            .onChange(of: panel.selectedName) { _, name in
                guard let name else { return }
                withAnimation(.easeInOut(duration: 0.12)) { proxy.scrollTo(AgentServerRow.scrollID(name)) }
            }
            .onChange(of: panel.selectedAgent) { _, agent in
                guard let agent else { return }
                withAnimation(.easeInOut(duration: 0.12)) { proxy.scrollTo(agent) }
            }
        }
    }

    private func toggle(_ agent: String) {
        // A click leaves no arrow-key mark behind on another row.
        panel.selectedAgent = nil
        withAnimation(.easeInOut(duration: 0.15)) {
            panel.toggleAgent(agent, in: sections)
        }
    }
}

private struct AgentRowView: View {
    let section: AgentSection
    let isOpen: Bool
    /// Nothing wrong with it; listed only to keep the tab from looking half
    /// empty while the attention toggle is on. Still fully interactive: opacity
    /// alone doesn't affect hit testing. Opening it lifts the dim, so its
    /// summary reads clearly.
    let isDimmed: Bool
    let groups: [String: ServerGroup]
    @Bindable var panel: PanelState
    let theme: ThemeColors
    let toggle: () -> Void
    @State private var isHovered = false

    static let badgeSize: CGFloat = Tokens.iconBox
    static let rowHeight: CGFloat = Tokens.heightRow
    /// Where the expanded content starts: its rows' marks stand under the
    /// agent's name (the row's inset, the badge, the gap, less a row's own inset).
    static let contentIndent: CGFloat = Tokens.iconBox + Tokens.iconGap

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                // One line (premium look, 22 Nov, Kika's picks): logo, name,
                // a mark when one of its servers needs you, one value in
                // words, chevron. No second line, no bar; the calls are in
                // the tooltip and on the open agent's first line.
                HStack(spacing: Tokens.iconGap) {
                    AgentBadgeView(badge: AgentBadge.forLabel(section.agent), theme: theme, size: Self.badgeSize)
                    Text(section.displayName)
                        .font(.system(size: Tokens.typeRow, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                        // The name keeps its room beside the value (review 12 Nov).
                        .layoutPriority(1)
                    Spacer(minLength: 8)
                    if let mark = AgentSections.mark(for: section) {
                        HealthMark(state: mark, theme: theme, word: AgentSections.problemText(section))
                            .help(AgentSections.problemText(section))
                    }
                    if section.servers.isEmpty {
                        Text("No servers")
                            .font(Tokens.valueFont)
                            .foregroundStyle(theme.textTertiary)
                    } else {
                        RowCountsLabel(counts: agentCounts, theme: theme,
                                       extraHelp: AgentSections.problemText(section))
                    }
                    Image(systemName: "chevron.forward")
                        .font(.system(size: Tokens.typeCode, weight: .semibold))
                        .foregroundStyle(theme.textTertiary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .padding(.horizontal, Tokens.rowPadding)
                .frame(height: Self.rowHeight)
                .background {
                    // The arrow keys are on this agent (1.10.4).
                    RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous)
                        .fill(panel.selectedAgent == section.agent ? theme.rowSelected : .clear)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .tokenHover($isHovered)
            .accessibilityAddTraits(isOpen ? .isSelected : [])
            .contextMenu { agentMenu }

            if isOpen {
                expanded
                    .padding(.leading, Self.contentIndent)
                    .padding(.bottom, Tokens.spaceLabel)
            }
        }
        .background {
            RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous)
                .fill(isOpen ? theme.rowHighlight : (isHovered ? theme.rowHighlight : .clear))
        }
        .opacity(isDimmed && !isOpen ? 0.45 : 1)
    }

    @AppStorage(AppPreferences.usageWindowKey, store: AppPreferences.store) private var usageWindowRaw = UsageWindow.default.rawValue

    /// The agent's own numbers: servers on of all, and its calls across them
    /// in the Usage window (nil with Usage off or for an agent that keeps no
    /// record, never a fake 0).
    private var agentCounts: RowCounts {
        let window = UsageWindow(rawValue: usageWindowRaw) ?? .default
        let calls: Int? = window == .off ? nil : panel.usageStore.flatMap { store in
            AgentSections.calls(for: section, store: store, window: window)
        }
        // Same tooltip as its server rows when the agent keeps no record.
        let noRecord = calls == nil && window != .off && panel.usageStore != nil && !section.servers.isEmpty
        return RowCounts(tools: section.servers.count, hidden: section.offCount, calls: calls,
                         noCallsReason: noRecord ? "No usage record for this agent" : nil,
                         window: window, unit: .servers)
    }

    /// Right-click on an agent (round 5, round 8): Copy All Problems first when
    /// it has any (2026-10-04), then the shared path menu, Show in Finder, Copy
    /// Path, then Open Config… last. Two files: Show in Finder and Open Config…
    /// are submenus naming the files; Copy Paths copies both.
    @ViewBuilder
    private var agentMenu: some View {
        if let report = MenuText.agentProblems(section, groups: groups) {
            Button(MenuText.copyAllProblemsTitle) { PanelState.copyToPasteboard(report) }
            Divider()
        }
        if section.paths.count == 1, let path = section.paths.first {
            ConfigPathMenuItems(path: path)
        } else if !section.paths.isEmpty {
            Menu(MenuText.showInFinderTitle) {
                ForEach(section.paths, id: \.self) { path in
                    Button(CardText.shortPath(path)) { ConfigFileActions.showInFinder(path) }
                }
            }
            Button(MenuText.copyPathsTitle(count: section.paths.count)) {
                PanelState.copyToPasteboard(MenuText.configPaths(section.paths))
            }
            Divider()
            Menu(MenuText.openConfigTitle) {
                ForEach(section.paths, id: \.self) { path in
                    Button(CardText.shortPath(path)) { ConfigFileActions.confirmAndOpen(path) }
                }
            }
        }
    }

    @ViewBuilder
    private var expanded: some View {
        let isFoldExpanded = panel.expandedFoldAgents.contains(section.agent)
        let fold = AgentSections.ServerFold.shown(section.listed, expanded: isFoldExpanded)
        VStack(alignment: .leading, spacing: Tokens.rowGap) {
            // The agent's calls, off the row since 22 Nov.
            if let calls = agentCounts.callsLine {
                Text(calls)
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.textTertiary)
                    .padding(.leading, Tokens.rowPadding)
                    .padding(.bottom, 2)
            }
            if let line = section.emptyLine {
                Text(line)
                    .font(Theme.caption)
                    .foregroundStyle(theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, Tokens.rowPadding)
                    .padding(.vertical, 2)
            }
            ForEach(fold.rows) { server in
                AgentServerRow(
                    server: server,
                    group: groups[server.name],
                    isPinned: panel.monitor.isPinned(server.name),
                    isSelected: panel.selectedName == server.name,
                    isChecking: panel.isChecking(server.name),
                    actions: panel.rowActions(for: server.name),
                    theme: theme,
                    usageStore: panel.usageStore,
                    hiddenTools: panel.monitor.hiddenToolCount(
                        groupName: server.name,
                        // Sections group by `GroupSource.agent`: a project's "Code (MyApp)" is in Claude Code's.
                        configIDs: Set(groups[server.name]?.sources.filter { $0.agent == section.agent }.map(\.configID) ?? [])),
                    usageAgent: AgentBadge.agentName(fromLabel: section.agent),
                    // A profile keeps its own counts ("Hermes · scribe"); a
                    // project-scoped Claude Code row counts under the agent.
                    usageRecordedAs: section.agent.contains(" · ") ? section.agent : nil
                )
                .id(AgentServerRow.scrollID(server.name))
            }
            // The fold (round X): more servers than fit fold away past
            // `ServerFold.limit`, problems first and never among them.
            if fold.hiddenCount > 0 || (isFoldExpanded && section.listed.count > AgentSections.ServerFold.limit) {
                ShowMoreRow(
                    title: isFoldExpanded ? CardText.showLessTitle : CardText.showMoreTitle(folded: fold.hiddenCount),
                    expanded: isFoldExpanded,
                    help: isFoldExpanded
                        ? "Show only the first \(AgentSections.ServerFold.limit)"
                        : AgentSections.ServerFold.showMoreHelp(folded: fold.hiddenCount),
                    theme: theme
                ) {
                    panel.toggleServerFold(for: section.agent)
                }
                // Lines up with the server names: the row's 6pt inset, the
                // mark, then the 8pt gap.
                .padding(.leading, Tokens.rowPadding + HealthMark.boxSize + 8)
            }
            // With the toggle pressed only the problems are listed; say what else
            // is there. With it off every server is listed already.
            if section.listed.count < section.servers.count {
                Text(AgentSections.restText(section))
                    .font(Theme.caption)
                    .foregroundStyle(theme.textTertiary)
                    .padding(.leading, Tokens.rowPadding + HealthMark.boxSize + 8)
                    .padding(.top, 4)
                    .padding(.bottom, 2)
            }
            if !section.paths.isEmpty {
                Rectangle().fill(theme.divider).frame(height: Tokens.hairline)
                    .padding(.top, 8)
                    .padding(.horizontal, Tokens.rowPadding)
            }
            // The config file(s), path only (round 8: no "Open config" button;
            // right-click has the shared menu, opening is its last item).
            ForEach(section.paths, id: \.self) { path in
                AgentPathLine(path: path, theme: theme)
                    .padding(.top, 8)
            }
        }
    }
}

/// One config path under an open agent: the path in small mono, a hover fill,
/// right-click for Show in Finder / Copy Path / Open Config….
private struct AgentPathLine: View {
    let path: String
    let theme: ThemeColors
    @State private var isHovered = false

    var body: some View {
        Text(CardText.shortPath(path))
            .font(.system(size: Tokens.typeCode, design: .monospaced))
            .foregroundStyle(theme.textTertiary)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, Tokens.rowPadding)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous)
                    .fill(isHovered ? theme.rowHighlight : .clear)
            }
            .tokenHover($isHovered)
            .configPathActions(path)
            .accessibilityAddTraits(.isButton)
            .configPathAccessibilityActions(path)
    }
}

/// A server inside an open agent. A click selects it and opens its detail card
/// beside the panel, as in the Servers tab; right-click has the same menu.
private struct AgentServerRow: View {
    let server: AgentServer
    /// The row's display group, for the right-click menu (nil only while a
    /// rescan is replacing it).
    let group: ServerGroup?
    let isPinned: Bool
    let isSelected: Bool
    /// Being re-checked on its own: the health mark spins (1.5.3).
    let isChecking: Bool
    let actions: ServerRowActions
    let theme: ThemeColors
    /// Usage counts (1.7): nil whenever the panel wasn't given a store (every
    /// test that builds this row for something else).
    let usageStore: UsageStore?
    /// Of the server's tools, how many this agent hides (4b6a).
    let hiddenTools: Int
    /// The agent's base label (a "· profile" or "(Project)" suffix already
    /// stripped by the caller), for the usage lookup.
    let usageAgent: String
    /// The label the reader filed this agent's calls under, when not the base
    /// agent (a Hermes profile).
    let usageRecordedAs: String?
    @State private var isHovered = false
    @AppStorage(AppPreferences.usageWindowKey, store: AppPreferences.store) private var usageWindowRaw = UsageWindow.default.rawValue

    /// Server rows share the scroll view with the agent rows, whose ids are the
    /// agent labels; a prefix keeps a server called "mcp" apart from the agent.
    static func scrollID(_ name: String) -> String { "server:" + name }

    private var usageWindow: UsageWindow { UsageWindow(rawValue: usageWindowRaw) ?? .default }

    var body: some View {
        Button(action: actions.select) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    HealthMark(state: server.mark ?? server.state, theme: theme, checking: isChecking)
                    Text(server.name)
                        .font(Tokens.rowFont)
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                    if isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(theme.textTertiary)
                            .accessibilityLabel("Pinned")
                    }
                    Spacer(minLength: 0)
                    RowCountsLabel(counts: counts, theme: theme, size: Tokens.typeNote,
                                   noTools: server.state == .broken && (group?.tools.isEmpty ?? true))
                }
                if let note = server.note {
                    Text(note)
                        .font(Tokens.noteFont)
                        .foregroundStyle(noteColor)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.leading, HealthMark.boxSize + 8)
                }
            }
            .padding(.horizontal, Tokens.rowPadding)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: Tokens.heightRow, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous)
                    .fill(isSelected ? theme.rowSelected : (isHovered ? theme.rowHighlight : .clear))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tokenHover($isHovered)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu {
            if let group {
                ServerContextMenu(group: group, isPinned: isPinned, actions: actions)
            }
        }
    }

    /// "24 tools · 130 calls", the same label as the Servers tab (11 Nov,
    /// 37f0): the server's tools, "70/100" when this agent hides some
    /// (4b6a), and this agent's calls in the Usage window. No call count with
    /// Usage off, or for an agent that keeps no record (the tooltip says so),
    /// never a fake 0.
    private var counts: RowCounts {
        let tools = group?.tools.count ?? 0
        let hidden = hiddenTools
        guard usageWindow != .off, let usageStore else {
            return RowCounts(tools: tools, hidden: hidden, calls: nil, window: usageWindow)
        }
        let calls = usageStore.count(agent: usageAgent, server: server.name, window: usageWindow, recordedAs: usageRecordedAs)
        return RowCounts(tools: tools, hidden: hidden, calls: calls,
                         noCallsReason: calls == nil ? "No usage record for this agent" : nil, window: usageWindow)
    }

    private var noteColor: Color {
        switch server.state {
        case .broken: return theme.badText
        case .degraded, .healthy: return theme.warnText
        case .unknown, .selfManaged, .paused, .off: return theme.textTertiary
        case .needsApp: return theme.textSecondary
        }
    }
}

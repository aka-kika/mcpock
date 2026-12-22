import SwiftUI

/// The menu-bar panel (v1.5, round 2): a dashboard you scan rather than a list
/// you read. Top: the `Servers | Agents` tabs, with the search field under
/// them while it's open, then three numbers (and a line when something needs
/// you). Then the sectioned list, and one thin footer row like 1.4.1: the
/// summary on the left, then the attention toggle, search, refresh and
/// settings glyphs.
///
/// One set of edges (1.19): text and icons start 16 pt from the window's
/// side, hover fills 10 pt, and the two lines run between the text's edges.
struct MenuBarPanelView: View {
    @Bindable var monitor: HealthMonitor
    @Bindable var panel: PanelState
    @AppStorage(AppPreferences.themeKey, store: AppPreferences.store) private var themeRaw = AppPreferences.defaultTheme.rawValue
    @AppStorage(AppPreferences.attentionColorKey, store: AppPreferences.store) private var attentionRaw = AttentionColor.default.rawValue
    @AppStorage(AppPreferences.usageWindowKey, store: AppPreferences.store) private var usageWindowRaw = UsageWindow.default.rawValue
    private var usageWindow: UsageWindow { UsageWindow(rawValue: usageWindowRaw) ?? .default }
    /// The span switch on the list's heading: saves her pick, and the counts follow at once.
    private var usageWindowBinding: Binding<UsageWindow> {
        Binding(get: { usageWindow }, set: { window in
            guard window != usageWindow else { return }
            usageWindowRaw = window.rawValue
            panel.usageStore?.usageWindowChanged(knownServers: MCPockApp.knownServerNames(monitor))
        })
    }
    @Environment(\.inGlassPanel) private var inGlassPanel
    @Environment(\.colorScheme) private var systemColorScheme
    @FocusState private var searchFocused: Bool
    /// "Copied 3 problems", in the footer's place for a moment.
    @State private var copiedNote: String?

    private var appTheme: AppTheme { AppTheme(rawValue: themeRaw) ?? .system }
    private var theme: ThemeColors {
        appTheme.resolvedColors(systemFallback: systemColorScheme)
    }

    // MARK: - Height budget
    //
    // MenuBarExtra sizes its window ONCE (at launch) and never resizes it, and
    // SwiftUI clips an over-tall child rather than compressing it. So the panel is
    // a fixed 380 × 560 and every block in it has a fixed height: the list gets
    // exactly what the chrome leaves (`listHeight(searchOpen:needsYou:)`), and
    // scrolls inside that. The search field, when open, and the "2 need you"
    // line, when there, take their height from the list.
    // `PanelLayoutTests` checks the blocks add up to the panel every way.

    nonisolated static let panelWidth: CGFloat = 380
    nonisolated static let panelHeight: CGFloat = 560
    /// The tabs: 10 above, then the control (24 pt segments in a 2 pt track).
    nonisolated static let headerHeight: CGFloat = 38
    /// The 8pt over the search field and the field (26pt), only while it's open.
    nonisolated static let searchHeight: CGFloat = 34
    /// One thin row, like 1.4.1.
    nonisolated static let footerHeight: CGFloat = 30
    /// The two 1pt rules: under the numbers and above the footer.
    nonisolated static let dividersHeight: CGFloat = 2
    /// The list must keep at least this much, or the panel stops being useful.
    nonisolated static let listMinHeight: CGFloat = 300

    /// The three numbers (1.19), with the "2 need you" line when it is there.
    static func overviewHeight(needsYou: Bool) -> CGFloat {
        OverviewView.height(needsYou: needsYou)
    }

    /// Chrome above and below the list. Both tabs share it.
    static func chromeHeight(searchOpen: Bool, needsYou: Bool = false) -> CGFloat {
        headerHeight + (searchOpen ? searchHeight : 0) + overviewHeight(needsYou: needsYou) + footerHeight + dividersHeight
    }

    static func listHeight(searchOpen: Bool, needsYou: Bool = false) -> CGFloat {
        panelHeight - chromeHeight(searchOpen: searchOpen, needsYou: needsYou)
    }

    /// The map's header line (redesign, 22 Dec 2026): what needs her, then how much is fine.
    nonisolated static let mapHeaderHeight: CGFloat = 44

    /// What the map gets: the panel less the header, the search field while
    /// open, Needs you, the footer and the two rules. It scrolls inside that.
    static func mapHeight(searchOpen: Bool) -> CGFloat {
        panelHeight - mapHeaderHeight - (searchOpen ? searchHeight : 0) - MapNeedsView.height - footerHeight - dividersHeight
    }

    var body: some View {
        let model = panel.mapModel
        let groupsByName = Dictionary(monitor.visibleGroups.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let mapHeight = Self.mapHeight(searchOpen: panel.isSearchOpen)
        let layout = MapLayout.compute(model, minHeight: mapHeight - 2 * MapLayout.top)
        return VStack(spacing: 0) {
            mapHeader(model)
                .frame(height: Self.mapHeaderHeight)
            if panel.isSearchOpen {
                searchField
                    .padding(.horizontal, Tokens.rowInset)
                    .padding(.bottom, 8)
                    .frame(height: Self.searchHeight)
            }
            VStack(spacing: 0) {
                ScrollView(.vertical) {
                    MapView(model: model, layout: layout, selection: panel.mapSelection,
                            matches: searchMatches(model, groups: groupsByName),
                            theme: theme, groupsByName: groupsByName, panel: panel) { selection in
                        panel.selectOnMap(selection)
                    }
                }
                .panelScrollIndicators()
                .frame(maxHeight: .infinity)
                if panel.showsUsageNote { usageNote }
                if panel.showsWelcome { welcomeLine }
            }
            .frame(height: mapHeight)
            rule
            MapNeedsView(model: model, groupsByName: groupsByName, panel: panel, theme: theme)
            rule
            footer
                .frame(height: Self.footerHeight)
        }
        // Fixed size, not a min/max range: MenuBarExtra sizes its window ONCE
        // (at launch, while the list is still empty → the minimum) and never
        // grows it, so flexible heights render a clipped panel forever.
        .frame(width: Self.panelWidth, height: Self.panelHeight)
        // Soft dark solid in Dark, solid light grey in Light, glass in Glass: one shared
        // backdrop so the panel, the detail card and Settings can't drift.
        .background {
            PanelBackdrop(
                scheme: appTheme.resolvedScheme(systemFallback: systemColorScheme),
                isGlass: appTheme == .glass,
                // The Glass panel's window is ours and rounded (1.8); the
                // MenuBarExtra window draws its own shape.
                cornerRadius: inGlassPanel ? GlassPanelStyle.cornerRadius : 0
            )
        }
        .background {
            WindowReader { panel.panelWindow = $0 }
        }
        .onChange(of: panel.searchFocusRequest) { _, _ in
            searchFocused = true
        }
        // Both ways, and on the count too: the jump to Needs you is undone when
        // the last problem clears, broken or not (review 2026-10-30, bc39).
        .onChange(of: hasBroken) { _, _ in panel.resultsChanged() }
        .onChange(of: panel.needsYouCount) { _, _ in panel.resultsChanged() }
        .onAppear { panel.panelOpened() }
        .onDisappear { panel.panelClosed() }
        // Rebuild when preference changes so MenuBarExtra cannot cache old colors.
        .id(themeRaw + "|" + attentionRaw)
        .applyAppTheme(appTheme, systemFallback: systemColorScheme)
    }

    /// A line is open: it runs between the edges the text keeps.
    private var rule: some View {
        Rectangle()
            .fill(theme.divider)
            .frame(height: Tokens.hairline)
            .padding(.horizontal, Tokens.edge)
    }

    /// The three numbers on top, the same on both tabs.
    private var overview: PanelOverview {
        PanelOverview.build(
            groups: monitor.visibleGroups,
            agentCount: panel.allAgentSections.filter { !$0.servers.isEmpty }.count,
            hiddenTools: { monitor.hiddenToolCount(groupName: $0.name) },
            checking: isChecking,
            connectors: panel.includesConnectors ? panel.connectors : [],
            window: usageWindow,
            calls: { panel.serverCalls($0, window: usageWindow) },
            daily: { groups, days in panel.usageStore?.daily(servers: groups.map(\.name), days: days) }
        )
    }

    // MARK: - The map's header

    /// "4 need you · 47 fine", "All fine · 48 servers", or how far the first check is.
    private func mapHeader(_ model: MapModel) -> some View {
        let servers = model.squares.values.filter { $0.kind == .server }
        let fine = servers.filter { $0.state == .healthy && !$0.needsYou }.count
        let needs = model.needs.count
        let title: String
        let detail: String
        if !monitor.hasCompletedFirstPass {
            title = "Checking"
            detail = PanelText.compactSummary(monitor.visibleGroups, checking: true)
        } else if needs > 0 {
            title = needs == 1 ? "1 needs you" : "\(needs) need you"
            detail = "\(fine) fine"
        } else {
            title = "All fine"
            detail = "\(servers.count) server\(servers.count == 1 ? "" : "s") \u{00B7} \(model.agents.count) agent\(model.agents.count == 1 ? "" : "s")"
        }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
            Text(detail)
                .font(Tokens.noteFont)
                .foregroundStyle(theme.textTertiary)
                .lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, Tokens.edge)
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// What the search keeps lit: servers whose name, agents or tools match,
    /// and agents whose name matches or that have such a server.
    private func searchMatches(_ model: MapModel, groups: [String: ServerGroup]) -> (agents: Set<String>, squares: Set<String>)? {
        let needle = panel.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return nil }
        var squares = Set<String>()
        for square in model.squares.values {
            let hit = square.name.localizedStandardContains(needle)
                || (groups[square.name].map { PanelSections.matches($0, query: needle) } ?? false)
            if hit { squares.insert(square.id) }
        }
        var agents = Set<String>()
        for agent in model.agents where agent.name.localizedStandardContains(needle) || agent.squares.contains(where: squares.contains) {
            agents.insert(agent.id)
        }
        return (agents, squares)
    }

    // MARK: - Search

    private var searchPlaceholder: String {
        "Search agents, servers or tools"
    }

    /// Opens from the footer's magnifier or ⌘F. Escape and Return (handled by
    /// `PanelState`'s key monitor, which sees them first) close and clear it.
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: Tokens.typeNote, weight: .light))
                .foregroundStyle(theme.textTertiary)

            TextField(searchPlaceholder, text: $panel.query)
                .textFieldStyle(.plain)
                .font(Tokens.rowFont)
                .foregroundStyle(theme.textPrimary)
                .focused($searchFocused)
                .accessibilityLabel(searchPlaceholder)
                // The field appears in the same update that asks for focus, so
                // the request can land before it exists; ask again once it does.
                .onAppear { searchFocused = true }

            if !panel.query.isEmpty {
                Button { panel.query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: Tokens.typeNote))
                        .foregroundStyle(theme.textTertiary)
                }
                .buttonStyle(.plain)
                .help("Clear search")
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, Tokens.rowPadding)
        .frame(maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous)
                .fill(theme.fieldFill)
        }
        .overlay {
            RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous)
                .strokeBorder(theme.controlStroke, lineWidth: Tokens.hairline)
        }
    }

    /// Drives the Needs you jump when results arrive with the panel open.
    private var hasBroken: Bool {
        monitor.visibleGroups.contains { $0.state == .broken }
    }

    // MARK: - List

    @ViewBuilder
    private var content: some View {
        switch panel.tab {
        case .servers:
            serverList
        case .agents:
            agentList
        }
    }

    @ViewBuilder
    private var agentList: some View {
        let sections = panel.agentSections
        if !sections.isEmpty {
            AgentsListView(sections: sections, panel: panel, theme: theme)
        } else if !panel.query.trimmingCharacters(in: .whitespaces).isEmpty {
            emptyState("Nothing matches \u{201C}\(panel.query)\u{201D}",
                       detail: "Search looks at agent names and the servers they declare.")
        } else {
            // The attention toggle no longer empties this list on its own (round
            // 9): an agent with nothing wrong stays, dimmed, instead of leaving
            // the tab looking half empty. This is reached only when there are no
            // agents at all.
            emptyState("No agents found",
                       detail: "mcpock lists an agent once it finds an MCP server in its config.")
        }
    }

    @ViewBuilder
    private var serverList: some View {
        let sections = panel.sections
        if sections.isEmpty {
            emptyServers
        } else {
            // Every row's numbers, counted once: the columns are as wide as
            // the widest of them, and each row is handed its own.
            let counts = Dictionary(sections.flatMap(\.groups).map { ($0.name, rowCounts($0)) },
                                    uniquingKeysWith: { first, _ in first })
            let columns = ServerColumns.measure(Array(counts.values))
            // The sort control sits on the first heading: it orders them all.
            let sortHeader = sections.first { $0.kind != .turnedOff }?.kind
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Tokens.rowGap) {
                        ForEach(sections) { section in
                            if section.kind == .turnedOff {
                                // 1.14: servers switched off everywhere wait
                                // behind one line (Kika's pick).
                                TurnedOffFold(count: section.count, isOpen: panel.turnedOffIsOpen, theme: theme) {
                                    panel.showsTurnedOff.toggle()
                                }
                            } else {
                                SectionHeader(title: section.title, count: section.count, theme: theme) {
                                    if section.kind == sortHeader {
                                        // The time span of the calls, beside the sort (1.21).
                                        if panel.canSortByCalls {
                                            SpanControl(window: usageWindowBinding, theme: theme)
                                                .padding(.trailing, 2)
                                        }
                                        SortControl(sort: $panel.sort, active: panel.activeSort,
                                                    canSortByCalls: panel.canSortByCalls, theme: theme)
                                    }
                                }
                                .padding(.horizontal, Tokens.rowPadding)
                                .padding(.top, Tokens.spaceDivider)
                                .padding(.bottom, 4)
                            }
                            if section.kind != .turnedOff || panel.turnedOffIsOpen {
                                ForEach(section.groups) { group in
                                    row(group, counts: counts[group.name] ?? rowCounts(group), columns: columns)
                                        .id(Self.rowID(section: section.kind, name: group.name))
                                }
                            }
                        }
                        // What was added, removed or changed in the last 7
                        // days, behind one line (1.21, Kika's pick).
                        let changed = panel.changedRows()
                        if !changed.isEmpty {
                            ChangedFold(count: changed.count, isOpen: panel.showsChanged, theme: theme,
                                        afterFold: sections.last?.kind == .turnedOff && !panel.turnedOffIsOpen) {
                                panel.showsChanged.toggle()
                            }
                            if panel.showsChanged {
                                ForEach(changed) { change in
                                    let group = monitor.visibleGroups.first {
                                        HealthMonitor.normalizedName($0.name) == change.id
                                    }
                                    ChangedRow(row: change, group: group, theme: theme,
                                               select: group.map { group in { panel.rowClicked(group.name) } })
                                        .id(Self.changedRowID(change.id))
                                }
                            }
                        }
                    }
                    .padding(.horizontal, Tokens.rowInset)
                    .padding(.bottom, 8)
                }
                .panelScrollIndicators()
                // Arriving from the Agents tab with a server already selected.
                .onAppear {
                    if let name = panel.selectedName, let id = Self.rowID(forName: name, in: sections) {
                        proxy.scrollTo(id)
                    }
                }
                .onChange(of: panel.selectedName) { _, name in
                    guard let name, let id = Self.rowID(forName: name, in: sections) else { return }
                    withAnimation(.easeInOut(duration: 0.12)) { proxy.scrollTo(id) }
                }
                // The fold is the last line of the list: opened, its rows
                // would sit under the footer, so bring them into view.
                .onChange(of: panel.showsChanged) { _, open in
                    guard open, let last = panel.changedRows().last else { return }
                    Task { @MainActor in
                        withAnimation(.easeInOut(duration: 0.16)) {
                            proxy.scrollTo(Self.changedRowID(last.id), anchor: .bottom)
                        }
                    }
                }
            }
        }
    }

    /// A row under "Changed this week": its own id, apart from the server's
    /// row in the list over it.
    static func changedRowID(_ name: String) -> String { "changed|\(name)" }

    /// A row's identity, section included (the stale-row fix). The two nested
    /// `ForEach`s (sections, then groups) flatten into one list of rows inside
    /// the single `LazyVStack`, so a server keyed only by its name carries the
    /// *same* id whichever section it's in. A server that moved sections while
    /// the panel was open (Everything else -> Needs you, or the reverse from
    /// "Mark as intended") kept its old row — old ring, no note — until a tab
    /// switch rebuilt the whole list from scratch. Folding the section into the
    /// id means a cross-section move is a different id: the old row is removed
    /// and the new one is built fresh from the current state, instead of the
    /// `LazyVStack` trying to update one row in place across the move.
    nonisolated static func rowID(section: PanelSection.Kind, name: String) -> String {
        "\(section.rawValue)|\(name)"
    }

    /// The id for a server by name, wherever it lives in `sections` right now.
    /// `scrollTo` must target the row where it actually is today, not where a
    /// stale caller thinks it is.
    nonisolated static func rowID(forName name: String, in sections: [PanelSection]) -> String? {
        for section in sections where section.groups.contains(where: { $0.name == name }) {
            return rowID(section: section.kind, name: name)
        }
        return nil
    }

    /// A server row's numbers: its tools (on of all) and its calls in the
    /// Usage window across its agents' records.
    private func rowCounts(_ group: ServerGroup) -> RowCounts {
        let calls = panel.serverCalls(group, window: usageWindow)
        return RowCounts(tools: group.tools.count, hidden: monitor.hiddenToolCount(groupName: group.name),
                         calls: calls,
                         noCallsReason: calls == nil && usageWindow != .off ? "No call count: its agents keep no record" : nil,
                         window: usageWindow, tokens: monitor.toolTokens(groupName: group.name))
    }

    private func row(_ group: ServerGroup, counts: RowCounts, columns: ServerColumns) -> some View {
        let name = group.name
        return ServerRowView(
            group: group,
            theme: theme,
            isPinned: monitor.isPinned(name),
            isSelected: panel.selectedName == name,
            isChecking: panel.isChecking(name),
            asksYou: !(panel.asks?.asks(for: name).isEmpty ?? true),
            counts: counts,
            columns: columns,
            actions: panel.rowActions(for: name)
        )
    }

    @ViewBuilder
    private var emptyServers: some View {
        if !panel.query.trimmingCharacters(in: .whitespaces).isEmpty {
            emptyState("Nothing matches \u{201C}\(panel.query)\u{201D}",
                       detail: "Search looks at server names, agents and tool names.")
        } else if monitor.groups.isEmpty && !monitor.hasCompletedFirstPass {
            emptyState("Looking for servers\u{2026}",
                       detail: "mcpock is reading your agents' config files.")
        } else if monitor.groups.isEmpty {
            emptyState("No MCP servers found",
                       detail: "Configure servers in Claude Code, Claude Desktop, Cursor or another agent.")
        } else if monitor.visibleGroups.isEmpty {
            emptyState("All servers hidden", detail: "Bring them back in Settings > Servers.")
        } else if panel.filter == .problems, panel.connectors.contains(where: \.needsYou) {
            // The need-you line counted a connector (review 12 Dec, A3): say
            // where it is, never "Nothing needs you".
            emptyState("No server needs you", detail: "A claude.ai connector does. It is on the Agents tab.",
                       action: ("Show the Agents tab", { panel.tab = .agents }))
        } else if panel.filter == .problems {
            emptyState("Nothing needs you", detail: "Every server answered normally.",
                       action: ("Show all servers", { panel.pickFilter(.all) }))
        } else {
            emptyState("No servers", detail: "")
        }
    }

    /// The first launch's one line (r3 ad7a), over the bottom of the list.
    private var welcomeLine: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(PanelState.welcomeText)
                .font(Theme.caption)
                .foregroundStyle(theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            QuietLinkButton(title: "OK", theme: theme, underlined: true) { panel.dismissWelcome() }
        }
        .padding(.horizontal, Tokens.rowPadding)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: Tokens.radiusCard, style: .continuous).fill(theme.fieldFill)
        }
        .padding(.horizontal, Tokens.rowInset)
        .padding(.vertical, 8)
    }

    private var usageNote: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(PanelState.usageNoteText)
                .font(Theme.caption)
                .foregroundStyle(theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 16) {
                Spacer(minLength: 0)
                QuietLinkButton(title: "Turn Off", theme: theme, underlined: true) { panel.dismissUsageNote(turnOff: true) }
                QuietLinkButton(title: "OK", theme: theme, underlined: true) { panel.dismissUsageNote(turnOff: false) }
            }
        }
        .padding(.horizontal, Tokens.rowPadding)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: Tokens.radiusCard, style: .continuous).fill(theme.fieldFill)
        }
        .padding(.horizontal, Tokens.rowInset)
        .padding(.vertical, 8)
    }

    private func emptyState(_ title: String, detail: String,
                            action: (title: String, perform: () -> Void)? = nil) -> some View {
        VStack(spacing: 8) {
            Text(title)
                .font(Tokens.rowFont)
                .foregroundStyle(theme.textSecondary)
                .multilineTextAlignment(.center)
            if !detail.isEmpty {
                Text(detail)
                    .font(Theme.caption)
                    .foregroundStyle(theme.textTertiary)
                    .multilineTextAlignment(.center)
            }
            // A way out of an empty Needs you (r3 1228).
            if let action {
                QuietLinkButton(title: action.title, theme: theme, underlined: true, action: action.perform)
                    .padding(.top, 2)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Footer

    /// Any check running, the first pass after launch included (discovery runs
    /// before the first probe cycle, so `isRefreshing` alone misses its start).
    private var isChecking: Bool {
        monitor.isRefreshing || !monitor.hasCompletedFirstPass
    }

    /// One thin row: the summary (or "Undo hide" for 5 s after a Hide) on the
    /// left, then attention (both tabs since round 5), search, refresh and settings.
    private var footer: some View {
        HStack(spacing: 4) {
            if panel.undoHideName != nil {
                FooterTextButton(title: "Undo hide", theme: theme) { panel.undoHide() }
            } else {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(copiedNote ?? footerText(now: context.date))
                        .font(Theme.caption)
                        .foregroundStyle(theme.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(footerTooltip(now: context.date))
                        .contentShape(Rectangle())
                        .contextMenu {
                            Button(MenuText.copyAllProblemsTitle, action: copyAllProblems)
                                // Asked on every redraw: answered from the rows, never by
                                // building the status snapshot, which reads config files
                                // (review 12 Dec, A5).
                                .disabled(!monitor.visibleGroups.contains(where: PanelSections.needsYou))
                        }
                }
            }
            Spacer(minLength: 8)
            FooterGlyphButton(
                systemImage: "magnifyingglass",
                title: panel.isSearchOpen ? "Close search" : "Search (\u{2318}F)",
                theme: theme,
                selected: panel.isSearchOpen
            ) {
                panel.toggleSearch()
            }
            FooterGlyphButton(
                systemImage: "arrow.clockwise",
                title: isChecking ? "Checking servers\u{2026}" : "Check all servers now",
                theme: theme,
                spinning: isChecking
            ) {
                // Not `.disabled` while checking: a dimmed glyph reads as "off",
                // and the spin must read as "working". A tap mid-check does nothing.
                guard !isChecking else { return }
                let check = monitor.startRefreshAll()   // spins at once, not after discovery
                // Her Refresh asks Claude Code again too, once mcpock's own
                // check is over: both start Claude Code's servers (review 22 Nov).
                Task { @MainActor in
                    await check.value
                    panel.refreshConnectorsIfDue(force: true)
                    panel.refreshManagedOnlineIfDue(force: true)
                }
            }
            FooterGlyphButton(systemImage: "gearshape", title: "Settings, updates and Quit", theme: theme) {
                StatusItemRightClick.showFromFooter()
            }
        }
        // The text keeps the list's edge; the last glyph's drawing ends on
        // its mirror (a 13.5 pt glyph in a 24 pt box, 10 pt from the side).
        .padding(.leading, Tokens.edge)
        .padding(.trailing, Tokens.rowInset)
        .frame(maxHeight: .infinity)
    }

    /// Pressed is Needs you (neutral fill, filled symbol), unpressed is All. Off
    /// while something needs you, the glyph takes the worst state's colour so it
    /// quietly signals; with nothing to show it stays plain.
    private var attentionToggle: some View {
        let on = panel.filter == .problems
        let count = panel.needsYouCount
        let title: String
        let what = panel.tab == .servers ? "servers" : "agents"
        if on {
            title = "Showing what needs you. Click to show all \(what)"
        } else if count > 0 {
            title = "Show only what needs you (\(count))"
        } else {
            title = "Show only what needs you. Nothing does right now"
        }
        return FooterGlyphButton(
            systemImage: on ? "exclamationmark.circle.fill" : "exclamationmark.circle",
            title: title,
            theme: theme,
            selected: on,
            tint: on ? nil : attentionTint
        ) {
            panel.toggleNeedsYou()
        }
        .accessibilityValue(on ? "Needs you" : "All")
    }

    private var attentionTint: Color? {
        switch panel.worstNeedsYouRank {
        case 0: return theme.statusBroken
        case 1, 2: return theme.statusDegraded
        default: return nil
        }
    }

    /// Right-click on the footer's summary: the whole setup's report, as Settings
    /// used to offer it. The summary says it worked, for a moment.
    private func copyAllProblems() {
        let count = panel.copyAllProblems()
        guard count > 0 else { return }
        copiedNote = "Copied \(count) problem\(count == 1 ? "" : "s")"
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            copiedNote = nil
        }
    }

    /// The footer's left side since the tiles carry the totals (22 Nov):
    /// "Checked 1 min ago · 2 hidden"; while a check runs, how far along it is.
    private func footerText(now: Date) -> String {
        guard !isChecking else { return footerSummary }
        return PanelText.footer(lastChecked: ServerGroup.newestCheck(monitor.groups),
                                hiddenCount: monitor.hiddenGroups.count, now: now)
    }

    private var footerSummary: String {
        panel.tab == .servers
            ? PanelText.compactSummary(monitor.visibleGroups, checking: isChecking)
            : AgentSections.compactSummary(panel.allAgentSections, checking: isChecking)
    }

    /// The full sentence, then "Checked 1 min ago · 2 hidden".
    private func footerTooltip(now: Date) -> String {
        let lastChecked = ServerGroup.newestCheck(monitor.groups)
        let hidden = monitor.hiddenGroups.count
        // The whole breakdown, on either tab: the footer itself says two numbers.
        return PanelText.footerTooltip(
            monitor.visibleGroups,
            firstPass: !monitor.hasCompletedFirstPass,
            lastChecked: lastChecked,
            hiddenCount: hidden,
            now: now
        )
    }
}

/// "Turned off · 2" with a chevron: the last line of the server list. A click
/// opens the servers switched off in every agent that has them (1.14).
/// "Changed this week · 3": the fold at the very end of the list (1.21).
/// Drawn like the Turned off fold over it; right under that fold it needs no
/// second rule.
struct ChangedFold: View {
    let count: Int
    let isOpen: Bool
    let theme: ThemeColors
    /// It stands right under the closed Turned off fold: one rule is enough.
    var afterFold = false
    let toggle: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: toggle) {
            HStack {
                Text(ChangeLogText.title(count: count))
                    .font(Tokens.rowFont)
                    .foregroundStyle(theme.textSecondary)
                Spacer()
                Image(systemName: "chevron.forward")
                    .font(.system(size: Tokens.typeCode, weight: .semibold))
                    .foregroundStyle(theme.textTertiary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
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
        .padding(.top, afterFold ? 0 : Tokens.spaceDivider * 2 - Tokens.rowGap)
        .overlay(alignment: .top) {
            if !afterFold {
                Rectangle().fill(theme.divider).frame(height: Tokens.hairline)
                    .padding(.horizontal, Tokens.rowPadding)
                    .padding(.top, Tokens.spaceDivider - Tokens.rowGap)
            }
        }
        .help(isOpen ? ChangeLogText.closeHelp : ChangeLogText.openHelp)
        .accessibilityLabel("Changed this week, \(count) server\(count == 1 ? "" : "s")")
        .accessibilityValue(isOpen ? "open" : "closed")
    }
}

/// One server under "Changed this week": its icon and name, what happened
/// under the name, the day on the right. A click opens its card; a server
/// no agent has any more is dimmed and opens nothing.
struct ChangedRow: View {
    let row: ChangeLog.Row
    /// The server's row in the list; nil when it is gone or hidden.
    let group: ServerGroup?
    let theme: ThemeColors
    let select: (() -> Void)?
    @State private var isHovered = false

    var body: some View {
        Button { select?() } label: {
            VStack(alignment: .leading, spacing: Tokens.rowGap) {
                HStack(spacing: Tokens.iconGap) {
                    ServerIconView(icon: group.map(ServerIcons.icon(for:)) ?? ServerIcons.icon(name: row.server, targets: []),
                                   theme: theme)
                    Text(row.server)
                        .font(Tokens.rowFont)
                        .foregroundStyle(group == nil ? theme.textSecondary : theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 8)
                    Text(row.day)
                        .font(Tokens.valueFont)
                        .foregroundStyle(theme.textTertiary)
                        .lineLimit(1)
                }
                .frame(height: Tokens.iconBox)
                Text(row.text)
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.leading, ServerRowView.noteIndent)
            }
            .padding(.horizontal, Tokens.rowPadding)
            .padding(.vertical, (ServerRowView.minHeight - Tokens.iconBox) / 2)
            .frame(maxWidth: .infinity, minHeight: ServerRowView.minHeight, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous)
                    .fill(isHovered && select != nil ? theme.rowHighlight : .clear)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tokenHover($isHovered)
        .help(select == nil ? ChangeLogText.goneHelp : "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ChangeLogText.spoken(row))
    }
}

struct TurnedOffFold: View {
    let count: Int
    let isOpen: Bool
    let theme: ThemeColors
    let toggle: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: toggle) {
            HStack {
                Text("Turned off \u{00B7} \(count)")
                    .font(Tokens.rowFont)
                    .foregroundStyle(theme.textSecondary)
                Spacer()
                Image(systemName: "chevron.forward")
                    .font(.system(size: Tokens.typeCode, weight: .semibold))
                    .foregroundStyle(theme.textTertiary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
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
        // The same room over the line as under it.
        .padding(.top, Tokens.spaceDivider * 2 - Tokens.rowGap)
        .overlay(alignment: .top) {
            Rectangle().fill(theme.divider).frame(height: Tokens.hairline)
                .padding(.horizontal, Tokens.rowPadding)
                .padding(.top, Tokens.spaceDivider - Tokens.rowGap)
        }
        .help(isOpen ? "Hide the servers that are turned off" : "Show the servers that are turned off")
        .accessibilityLabel("Turned off, \(count) server\(count == 1 ? "" : "s")")
        .accessibilityValue(isOpen ? "open" : "closed")
    }
}

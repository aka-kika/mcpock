import SwiftUI

/// Root of the card window: resolves the theme and finds the selected row. The
/// window is always as tall as the panel (Kika, 22 Dec 2026), so nothing in it
/// is measured: its top lines up with the panel's top, its footer with the
/// panel's footer, and what is between them scrolls.
struct DetailCardHost: View {
    @Bindable var state: PanelState
    @AppStorage(AppPreferences.themeKey, store: AppPreferences.store) private var themeRaw = AppPreferences.defaultTheme.rawValue
    @Environment(\.colorScheme) private var colorScheme

    private var appTheme: AppTheme { AppTheme(rawValue: themeRaw) ?? .system }

    var body: some View {
        let scheme = appTheme.resolvedScheme(systemFallback: colorScheme)
        let isGlass = appTheme == .glass
        let theme = ThemeColors.resolve(scheme, forGlass: isGlass)
        ZStack(alignment: .top) {
            PanelBackdrop(scheme: scheme, isGlass: isGlass, cornerRadius: DetailCardPresenter.cornerRadius)
            if state.mapShowsServer, let group = state.selectedGroup {
                DetailCardView(group: group, state: state, theme: theme)
                    // Fresh for each server and each opening: the window is
                    // only hidden when the card closes, so without the count
                    // an opened "+2 more" was still open the next time (M1
                    // check, 22 Dec 2026).
                    .id("\(group.name)|\(state.cardOpenings)")
            } else if let selection = state.mapSelection {
                MapCardView(selection: selection, state: state, theme: theme)
                    .id(selection)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: DetailCardPresenter.cornerRadius, style: .continuous)
                .strokeBorder(theme.divider, lineWidth: 1)
        }
        .environment(\.colorScheme, scheme)
        // The row went away under the open card (a rescan dropped it, or it was
        // hidden from its context menu): close rather than show an empty card.
        .onChange(of: state.selectedGroup == nil) { _, missing in
            if missing && state.mapShowsServer { state.closeCard() }
        }
    }
}

/// The detail card (v1.5 spec, Phase 3): what a row can't fit. On top its
/// state, its calls and its days (`WindowTop`, the same top as the panel's);
/// then what is wrong and what to do, a few facts, the agents that use it with
/// their switches, and its tools with theirs.
struct DetailCardView: View {
    let group: ServerGroup
    @Bindable var state: PanelState
    let theme: ThemeColors
    // Every fold of a card is open until the card closes: opening it again
    // starts it folded (Kika, 22 Dec 2026: "to reset go back and open again").
    /// "+n more" under the agents was clicked: list every agent.
    @State private var showsAllSources = false
    /// "+N more" under the tools was clicked: list every tool (1.5.3).
    @State private var showsAllTools = false
    /// The "Not used in 30 days" fold under the tools (Part 2).
    @State private var showsUnusedTools = false
    @AppStorage(AppPreferences.usageWindowKey, store: AppPreferences.store) private var usageWindowRaw = UsageWindow.default.rawValue
    private var usageWindow: UsageWindow { UsageWindow(rawValue: usageWindowRaw) ?? .default }
    /// How many days the health strip shows: 7 or 30, kept between cards.
    @AppStorage(AppPreferences.healthSpanKey, store: AppPreferences.store) private var healthSpan = HealthHistoryText.defaultSpan
    /// "Copied", for a moment, after the copy icon.
    @State private var copiedNote: String?
    /// The tools search lives on `PanelState` (`cardToolSearchOpen`,
    /// `cardToolQuery`): the card never takes the keyboard, so the panel
    /// types into it (review 22 Dec 2026).
    private var toolQuery: String { state.cardToolQuery }

    var body: some View {
        // The top, the footer and a sheet's buttons stay in view; only what is
        // between them scrolls. None of them has a fill of its own: the
        // card's one backdrop shows through (11 Nov, 3654: a white stripe on
        // glass).
        VStack(spacing: 0) {
            if let plan = state.pendingSwitch {
                scrolling { SwitchSheet(plan: plan, state: state, theme: theme) }
                SwitchSheetButtons(plan: plan, state: state, theme: theme)
            } else if state.isComparing {
                scrolling { compareSetups }
            } else {
                top
                scrolling { details }
                actions
            }
        }
        .animation(.easeOut(duration: Tokens.hoverIn), value: state.isComparing)
        .animation(.easeOut(duration: Tokens.hoverIn), value: state.pendingSwitch != nil)
    }

    private func scrolling<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView(.vertical) {
            content()
                .padding(.horizontal, Tokens.edge)
                .padding(.top, Tokens.spaceBlock)
                .padding(.bottom, 12)
                .frame(width: DetailCardPresenter.width, alignment: .leading)
        }
        .panelScrollIndicators()
        .transition(.opacity)
    }

    // MARK: - Top

    private var top: some View {
        let now = Date()
        let span = HealthHistoryText.spans.contains(healthSpan) ? healthSpan : HealthHistoryText.defaultSpan
        let history = state.monitor.healthHistory
        // Not there until the first check of this server is on record.
        let marks = history.hasRecord(for: group.name) ? history.marks(for: group.name, span: span, now: now) : []
        return WindowTop(
            // Set up differently is healthy and still needs her: the same
            // dot as on its row in the list.
            mark: group.attentionWhileHealthy ? .degraded : HealthMark.markState(for: group),
            checking: state.isChecking(group.name),
            title: group.name,
            line: HealthHistoryText.stateLine(word: HealthMark.word(for: group), state: group.state, marks: marks, now: now),
            // How many tools and how it is started, on hover: neither is
            // something to act on (22 Dec 2026).
            lineHelp: CardText.subLine(for: group, now: now),
            lineStands: needsYou,
            number: CardText.cornerNumber(calls: calls(in: usageWindow), window: usageWindow,
                                          firstDay: state.usageStore?.firstDay(server: group.name),
                                          tools: group.tools.count, now: now),
            theme: theme
        ) {
            if !marks.isEmpty { HealthStrip(marks: marks, theme: theme, now: now) }
        }
        .padding(.horizontal, Tokens.edge)
        .padding(.top, Tokens.edge)
        .contentShape(Rectangle())
        // The same server menu as the rows (1.5.3: "everywhere").
        .contextMenu {
            ServerContextMenu(
                group: group,
                isPinned: state.monitor.isPinned(group.name),
                isHidden: state.monitor.isHidden(group.name),
                actions: state.rowActions(for: group.name)
            )
        }
    }

    private var needsYou: Bool { group.state == .broken || group.state == .degraded || group.attentionWhileHealthy }

    /// Its calls, all agents together (1.19, Kika: "it can show also the total
    /// server call last 30 days and overall"); nil with Usage off or when none
    /// of its agents keeps a record.
    private func calls(in window: UsageWindow) -> Int? {
        guard usageWindow != .off, let store = state.usageStore else { return nil }
        return store.count(server: group.name, agents: group.sources.map { AgentBadge.agentName(fromLabel: $0.agent) }, window: window)
    }

    // MARK: - Details

    /// One window, no tabs (Kika, 22 Dec 2026: "merge to one window not 2
    /// tabs"): what happened, the facts, the agents, then the tools.
    /// While its tools are searched only they are there, so what is found is
    /// right under the field and never below the fold.
    private var details: some View {
        VStack(alignment: .leading, spacing: Tokens.spaceBlock) {
            if !state.cardToolSearchOpen {
                let problems = CardText.problems(for: group)
                let warning = CardText.plainHTTPWarning(for: group)
                if problems.contains(.why) { whyBox }
                if problems.contains(.differs) { differsBox }
                if let note = quietNote { noteBox(note) }
                if let warning { noteBox(warning) }
                askRows
                facts(marked: problems.contains(.marked),
                      first: !problems.contains(.why) && !problems.contains(.differs) && quietNote == nil
                          && warning == nil && !hasAsks && sharesTheLine)
                agents
            }
            tools
        }
    }

    private func noteBox(_ text: String) -> some View {
        Text(text)
            .font(Tokens.noteFont)
            .foregroundStyle(theme.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
            .modifier(CardBox(theme: theme))
    }

    /// The numbers the top has no room for, and the quiet trace of a row
    /// marked as intended, with the way back. That one replaces the "Set up
    /// differently" box, so Mark is never offered twice.
    ///
    /// `first`: nothing stands between the dots and them. Then the last of one
    /// or two facts is on the line of the panel's SERVERS, and AGENTS under it
    /// stays where it is from server to server; with no fact at all AGENTS is
    /// on that line itself (22 Dec 2026, Kika's guides through both windows).
    @ViewBuilder
    private func facts(marked: Bool, first: Bool) -> some View {
        let facts = CardText.facts(calls: calls(in: .allTime), inWindow: calls(in: usageWindow), window: usageWindow,
                                   firstDay: state.usageStore?.firstDay(server: group.name),
                                   size: ToolWatch.tokens(group.tools), saved: state.monitor.saved(in: group),
                                   slowStart: group.state == .healthy ? group.slowStartSeconds : nil)
        if marked || !facts.isEmpty {
            VStack(spacing: 0) {
                ForEach(facts) { fact in
                    FactRow(label: fact.label, help: fact.help, theme: theme) { Text(fact.value).monospacedDigit() }
                }
                if marked {
                    FactRow(label: CardText.markedLine, help: CardText.onPurposeSentence(for: group), theme: theme) {
                        QuietLinkButton(title: CardText.undoButton, theme: theme, underlined: true) {
                            state.setMarkedAsIntended(false, name: group.name)
                        }
                        .help("Unmark as intended: flag the differences again")
                    }
                }
            }
            .frame(minHeight: first ? Self.toLine + FactRow<EmptyView>.height / 2 : nil, alignment: .bottom)
        } else if first {
            Color.clear.frame(height: max(0, Self.toLine - Tokens.spaceBlock - CardHeading<EmptyView>.height / 2))
        }
    }

    /// From where the details start, under the health dots, down to the line
    /// of the panel's SERVERS.
    private static let toLine = PanelListHeader.line - (WindowTop<EmptyView>.stripTop + HealthStrip.troubleHeight + Tokens.spaceBlock)

    /// Both windows have their strip, so there is a line to share.
    private var sharesTheLine: Bool {
        state.drawsCallsStrip && state.monitor.healthHistory.hasRecord(for: group.name)
    }

    private var hasAsks: Bool {
        state.monitor.switchesEnabled && !(state.asks?.asks(for: group.name).isEmpty ?? true)
    }

    /// What agents asked about this server (1.16): Yes / No each.
    @ViewBuilder
    private var askRows: some View {
        let asks = state.asks?.asks(for: group.name) ?? []
        if state.monitor.switchesEnabled, !asks.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(asks, id: \.id) { ask in
                    AskRow(ask: ask, theme: theme) { state.answerAsk(ask, yes: $0) }
                }
            }
        }
    }

    /// Paused and self-managed rows aren't checked; an unknown row hasn't been yet.
    private var quietNote: String? {
        switch group.state {
        case .paused:
            return CardText.awaitingFileNote(for: group)
                ?? "Paused. mcpock won't launch this server until you resume it (right-click the row)."
        case .selfManaged:
            if let cloud = AgentRegistry.cloudHost(forAgents: group.agents) {
                return CardText.cloudNote(agents: group.agents, cloud: cloud)
            }
            let host = CardText.list(group.agents.map(AgentBadge.displayLabel))
            return "Built into \(host). It runs inside that app, so mcpock doesn't check it."
        case .off:
            return "Turned off in every agent that has it, so nothing starts it and mcpock doesn't check it."
        case .unknown:
            return "Waiting for the first check."
        case .needsApp:
            let app = group.needsAppName ?? "its app"
            return "Needs \(app) open. It belongs to \(app), which is closed, so it can't answer now. "
                + "mcpock checks it again once \(app) is running."
        case .healthy, .degraded, .broken:
            // Another source is checked, but one waits for its file's OK: say so.
            return CardText.sessionDropNote(group.droppedInSession ? group.sessionDrops : [], now: Date())
                ?? CardText.awaitingFileNote(for: group)
        }
    }

    private var whyBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            BoxLabel(title: "What happened", theme: theme)
            if let what = ShortReason.line(for: group, toolNote: false) {
                Text(what)
                    .font(Tokens.rowFont)
                    .foregroundStyle(theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(CardText.whyLines(for: group), id: \.self) { line in
                    Text(line)
                        .font(.system(size: Tokens.typeCode, design: .monospaced))
                        .foregroundStyle(theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .textSelection(.enabled)
            nextStepLine
            // A quiet way to the config, without the right-click and the
            // warning (r3 50f1): Finder only, mcpock never opens it for editing.
            if let path = CardText.failingConfigPath(for: group) {
                // A link in the text's own grey, underlined: the system's
                // blue was the one accent on a card that has none (1.19).
                QuietLinkButton(title: "Show \(CardText.shortPath(path)) in Finder", theme: theme, underlined: true) {
                    ConfigFileActions.showInFinder(path)
                }
                .lineLimit(1)
                .truncationMode(.middle)
            }
        }
        .modifier(CardBox(theme: theme))
    }

    /// "Next step: …" (1.13), the same words agents read in `mcpock_problems`.
    @ViewBuilder
    private var nextStepLine: some View {
        if let step = NextStep.line(for: group) {
            BoxLabel(title: "What to do", theme: theme)
                .padding(.top, 2)
            Text(step)
                .font(Tokens.rowFont)
                .foregroundStyle(theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    /// Gap between the problem boxes' buttons, across and down.
    private static let buttonGap: CGFloat = 8

    private var differsBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            BoxLabel(title: "What differs", theme: theme)
            Text(CardText.differsSentence(for: group))
                .font(Tokens.rowFont)
                .foregroundStyle(theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            nextStepLine
            // Every button the same height, nothing wraps; Ask an agent alone
            // carries the details and the errors (1.13: Copy details is gone).
            // One row, the main step first in ink (the mocks, 22 Dec 2026).
            HStack(spacing: Self.buttonGap) {
                CardButton(
                    title: CardText.compareButton,
                    help: "Compare each agent's setup side by side",
                    theme: theme,
                    prominent: true
                ) { state.isComparing = true }
                CardButton(
                    title: CardText.markAsIntendedButton,
                    help: "The agents are meant to differ. mcpock stops flagging it until a setup changes.",
                    theme: theme
                ) { state.setMarkedAsIntended(true, name: group.name) }
            }
        }
        .modifier(CardBox(theme: theme))
    }

    // MARK: - Agents

    /// Whether the card draws switches at all. Demo mode writes nothing, but
    /// its pictures show them.
    private var showsSwitches: Bool { state.monitor.switchesEnabled || state.monitor.demoHiddenTools != nil }

    private var agents: some View {
        let shown = CardText.usedByRows(for: group, expanded: showsAllSources)
        // One switch for every agent that has one ("All 5", 10 Nov; a button in 1.14).
        let everywhere = showsSwitches ? CardText.everywhereSwitch(for: group) : nil
        let hasSwitches = showsSwitches && group.sources.contains(where: \.canSwitch)
        return VStack(alignment: .leading, spacing: 0) {
            CardHeading(title: "Agents", theme: theme) {
                RowEnd(text: CardText.agentsOn(group), flip: everywhere.map { all in
                    RowEnd.Flip(isOn: !all.turnOn, help: all.actionTitle) { state.askSwitch(group.name, turnOn: all.turnOn) }
                }, theme: theme)
            }
            ForEach(shown.rows) { source in
                usedByRow(source, keepsSwitchRoom: hasSwitches)
            }
            if shown.folded > 0 {
                moreSourcesRow(folded: shown.folded)
            }
        }
    }

    /// "+5 more": expands the list in place.
    private func moreSourcesRow(folded: Int) -> some View {
        ShowMoreRow(
            title: "+\(folded) more", expanded: false,
            help: CardText.usedByOrder(for: group).dropFirst(CardText.usedByLimit)
                .map { AgentBadge.displayLabel($0.label) }.joined(separator: ", "),
            theme: theme, inset: Tokens.iconBox + Tokens.iconGap
        ) { showsAllSources = true }
        .accessibilityLabel("Show \(folded) more agents")
    }

    private func toolNote(for source: GroupSource) -> String? {
        guard !source.isOff else { return nil }
        let hidden = state.hiddenTools(for: group.name)
        let note = CardText.toolNote(canHide: hidden[source.configID] != nil, hiddenHere: hidden[source.configID]?.count ?? 0,
                                     anyHidden: hidden.values.contains { !$0.isEmpty }, toolCount: group.tools.count)
        // Hidden there by mcpock's filter, not by a setting of the agent's own (22 Nov).
        guard source.filter == .on else { return note }
        return CardText.filteredToolNote(note)
    }

    private func usedByRow(_ source: GroupSource, keepsSwitchRoom: Bool) -> some View {
        UsedByRow(
            source: source,
            differs: group.differs.contains { $0.label == source.label },
            theme: theme,
            note: state.switchNotes[source.configID],
            toolNote: toolNote(for: source),
            projectNote: state.projectOffNote(server: group.name, source: source),
            calls: agentCalls(source),
            window: usageWindow,
            keepsSwitchRoom: keepsSwitchRoom,
            flip: source.canSwitch && showsSwitches
                ? { state.askSwitch(group.name, source: source, turnOn: source.isOff) } : nil
        )
    }

    /// This agent's calls to the server in the Usage window (1.21). Nothing
    /// with Usage off, for an agent that has it off (its switch says so), and
    /// on an agent's second row; "not known" for one that keeps no record.
    private func agentCalls(_ source: GroupSource) -> UsedByRow.Calls? {
        guard usageWindow != .off, !source.isOff, let store = state.usageStore,
              CardText.showsAgentCalls(source, in: group.sources) else { return nil }
        let key = CardText.usageKey(for: source)
        return store.count(agent: key.agent, server: group.name, window: usageWindow, recordedAs: key.recordedAs)
            .map(UsedByRow.Calls.known) ?? .notKnown
    }

    // MARK: - Tools

    /// The tools used in the Usage window first, with their calls; the ones not
    /// used folded under one line with one switch (Kika, 22 Dec 2026). A
    /// switch beside each tool hides it from every agent that can hide tools
    /// ("just do toggles like it was before per tool"). A hidden tool stays
    /// where it is, its switch off. No switch writes: each opens the sheet
    /// that asks first.
    @ViewBuilder
    private var tools: some View {
        let hidden = state.hiddenTools(for: group.name)
        let canHide = showsSwitches && !hidden.isEmpty && group.state != .off
        // Where no agent that has it on keeps a record, "not used" is not known.
        let usage = state.usageStore.flatMap { store in
            store.countsCalls(of: group) ? store.toolUsage(server: group.name, window: usageWindow) : nil
        }
        let lists = CardText.toolLists(tools: group.tools, usage: usage, hidden: hidden,
                                       labels: Dictionary(group.sources.map { ($0.configID, $0.label) },
                                                          uniquingKeysWith: { first, _ in first }),
                                       query: toolQuery)
        let rows = lists.used + lists.unused
        VStack(alignment: .leading, spacing: 0) {
            CardHeading(title: "Tools", theme: theme) {
                if !group.tools.isEmpty, toolQuery.isEmpty {
                    RowEnd(text: CardText.toolsOn(count: rows.count, off: rows.filter(\.hiddenEverywhere).count,
                                                         partly: rows.filter { !$0.hiddenIn.isEmpty }.count), theme: theme)
                        .help(canHide ? CardText.toolSwitchNote : "")
                }
            }
            if state.cardToolSearchOpen {
                toolSearchField.padding(.bottom, 8)
            }
            // Its tool list changed since she last looked (18 Dec): what, and one OK.
            if !state.cardToolSearchOpen, let change = group.toolChange {
                FilterNotice(text: CardText.toolChangeText(change, tools: group.tools), button: CardText.toolChangeButton,
                             prominent: false, theme: theme, symbol: "arrow.triangle.2.circlepath") {
                    state.monitor.acknowledgeToolChange(group.name)
                }
                .help(CardText.toolChangeHelp)
                .padding(.vertical, 6)
            }
            // For agents that can't hide single tools (22 Nov, Kika's pick).
            if !state.cardToolSearchOpen, state.monitor.switchesEnabled, let notice = CardText.filterNotice(for: group) {
                FilterNotice(text: notice, button: "Set up", prominent: true, theme: theme) {
                    state.askFilter(group.name, setUp: true)
                }
                .padding(.vertical, 6)
            }
            if group.tools.isEmpty {
                Text(group.state == .unknown ? "Tools show up after the first check." : "No tools reported.")
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.textSecondary)
            } else {
                // Only when a tool is off and an agent sees it all the same.
                if !state.cardToolSearchOpen, let note = CardText.seesAllNote(for: group, hidden: hidden) {
                    Text(note)
                        .font(Tokens.noteFont)
                        .foregroundStyle(theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 6)
                }
                if !lists.used.isEmpty {
                    let (shown, folded) = CardText.toolRows(lists.used, expanded: showsAllTools || !toolQuery.isEmpty)
                    toolRows(shown, canHide: canHide)
                    if folded > 0 {
                        ShowMoreRow(title: CardText.showMoreTitle(folded: folded), expanded: false,
                                    help: CardText.showMoreHelp(folded: folded), theme: theme) { showsAllTools = true }
                    }
                }
                if !lists.unused.isEmpty {
                    let open = showsUnusedTools || !toolQuery.isEmpty
                    unusedFold(lists.unused, open: open, canHide: canHide)
                        .padding(.top, lists.used.isEmpty ? 0 : FoldHeading<EmptyView>.over)
                    // Before she hides them all: whose calls nobody can see.
                    if let note = CardText.uncountedNote(state.usageStore?.uncountedAgents(of: group) ?? []) {
                        Text(note)
                            .font(Tokens.noteFont)
                            .foregroundStyle(theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, 6)
                    }
                    if open { toolRows(lists.unused, canHide: canHide) }
                }
                if lists.used.isEmpty && lists.unused.isEmpty {
                    Text("No tool matches \u{201C}\(toolQuery)\u{201D}")
                        .font(Tokens.noteFont)
                        .foregroundStyle(theme.textSecondary)
                }
            }
            // The way back: the filter is hers to remove.
            if !state.cardToolSearchOpen, state.monitor.switchesEnabled, let line = CardText.filteredLine(for: group) {
                FilterNotice(text: line, button: "Remove", prominent: false, theme: theme) {
                    state.askFilter(group.name, setUp: false)
                }
                .padding(.top, 12)
            }
        }
        .task(id: "\(group.name)|\(group.tools.count)|\(group.sources.count)") { state.loadHiddenTools(for: group.name) }
    }

    private var toolSearchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: Tokens.typeNote, weight: .light))
                .foregroundStyle(theme.textTertiary)
            // What she types reaches it through the panel's key handler.
            TextField("Search \(group.tools.count) tools", text: $state.cardToolQuery)
                .textFieldStyle(.plain)
                .font(Tokens.rowFont)
                .foregroundStyle(theme.textPrimary)
                .allowsHitTesting(false)
            if !state.cardToolQuery.isEmpty {
                Button { state.cardToolQuery = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: Tokens.typeNote))
                        .foregroundStyle(theme.textTertiary)
                }
                .buttonStyle(.plain)
                .help("Clear search")
                .accessibilityLabel("Clear search")
            }
        }
        .modifier(SearchBox(theme: theme))
    }

    private func toolRows(_ rows: [CardText.ToolRow], canHide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                ToolSwitchRow(row: row, theme: theme, flip: canHide ? {
                    if row.hiddenEverywhere {
                        state.askToolSwitch(group.name, show: [row.tool.name])
                    } else {
                        state.askToolSwitch(group.name, hide: [row.tool.name])
                    }
                } : nil)
            }
        }
    }

    /// "NOT USED IN 30 DAYS >      19 off [switch]": a heading of its own, like
    /// AGENTS with its switch, never one more tool (Kika, 22 Dec 2026). It
    /// opens its tools in place; the switch hides them all, or shows them all
    /// again.
    private func unusedFold(_ rows: [CardText.ToolRow], open: Bool, canHide: Bool) -> some View {
        let hiddenNames = rows.filter(\.hiddenEverywhere).map(\.tool.name)
        let shownNames = rows.filter { !$0.hiddenEverywhere }.map(\.tool.name)
        let allOn = hiddenNames.isEmpty
        let title = CardText.unusedTitle(window: usageWindow)
        return FoldHeading(title: title, isOpen: open, help: open ? "Fold these tools" : "Show these tools",
                           spoken: "\(title), \(rows.count) tool\(rows.count == 1 ? "" : "s")", theme: theme) {
            showsUnusedTools.toggle()
        } trailing: {
            RowEnd(text: CardText.unusedCount(rows.count, off: hiddenNames.count,
                                              partly: rows.filter { !$0.hiddenIn.isEmpty }.count), flip: canHide ? RowEnd.Flip(
                isOn: allOn, help: allOn ? "Hide all \(rows.count) from every agent" : "Show them all again"
            ) {
                if allOn {
                    state.askToolSwitch(group.name, hide: shownNames)
                } else {
                    state.askToolSwitch(group.name, show: hiddenNames)
                }
            } : nil, theme: theme)
        }
    }

    /// The panel's footer, to the point (Kika, 22 Dec 2026: "same ... in
    /// height and spacing"): one rule, one row, when it was checked on the
    /// left, the icons on the right. Pin and Hide are in the right-click menu.
    private var actions: some View {
        VStack(spacing: 0) {
            Rectangle().fill(theme.divider).frame(height: Tokens.hairline)
                .padding(.horizontal, Tokens.edge)
            HStack(spacing: 0) {
                // "Checked just now" lives here, beside Check again (Kika, 22 Dec 2026).
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(copiedNote ?? CardText.checkedLine(for: group, now: context.date))
                        .font(Tokens.noteFont)
                        .foregroundStyle(theme.textFaint)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if group.awaitsFileOK {
                    iconButton(.allowFile, labeled: true) { state.allowFile(group.name) }
                }
                // Search, check again, copy: the panel footer's order (search first).
                if !group.tools.isEmpty {
                    FooterGlyphButton(systemImage: "magnifyingglass",
                                      title: state.cardToolSearchOpen ? "Close the tools search" : "Search tools",
                                      theme: theme, selected: state.cardToolSearchOpen) {
                        state.toggleCardToolSearch()
                    }
                }
                if group.state == .paused {
                    if group.isPausedByUser {
                        FooterGlyphButton(systemImage: CardAction.resume.systemImage, title: CardAction.resume.title, theme: theme) {
                            state.togglePause(group.name)
                        }
                    }
                } else if group.state != .off {
                    FooterGlyphButton(systemImage: "arrow.clockwise", title: "Check again now", theme: theme,
                                      spinning: state.isChecking(group.name)) {
                        guard !state.isChecking(group.name) else { return }
                        state.checkAgain(group.name)
                    }
                }
                FooterGlyphButton(systemImage: "doc.on.doc", title: CardText.copyHelp(for: group), theme: theme) {
                    PanelState.copyToPasteboard(state.askAgentText(group.name) ?? CardText.copyReport(for: group))
                    copiedNote = "Copied"
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.6))
                        copiedNote = nil
                    }
                }
            }
            .padding(.leading, Tokens.edge)
            .padding(.trailing, FooterGlyphButton.trailingInset)
            .frame(height: MenuBarPanelView.footerHeight)
        }
    }

    private func iconButton(
        _ action: CardAction,
        spinning: Bool = false,
        labeled: Bool = false,
        perform: @escaping () -> Void
    ) -> some View {
        CardButton(
            title: action.title,
            systemImage: action.systemImage,
            spinning: spinning,
            iconOnly: !labeled,
            theme: theme,
            action: perform
        )
    }

    // MARK: - Compare setups

    /// The small "sheet": every declaration's command or URL, one under the other,
    /// with env and header names but never their values. It replaces the card's
    /// content (a real sheet would take key status and close the panel).
    private var compareSetups: some View {
        VStack(alignment: .leading, spacing: Tokens.spaceBlock) {
            HStack(alignment: .top, spacing: 8) {
                SheetTitle(title: "Compare setups", line: group.name, theme: theme)
                Spacer(minLength: 8)
                CardButton(title: "Done", theme: theme) { state.isComparing = false }
            }
            // The odd one out first, as in "Used by".
            ForEach(CardText.usedByOrder(for: group)) { source in
                compareRow(source)
            }
            Text("Values of env variables and headers are hidden.")
                .font(Tokens.noteFont)
                .foregroundStyle(theme.textTertiary)
        }
    }

    private func compareRow(_ source: GroupSource) -> some View {
        let differs = group.differs.contains { $0.label == source.label }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: Tokens.iconGap) {
                AgentBadgeView(badge: AgentBadge.forLabel(source.agent), theme: theme, size: Tokens.iconBox)
                    .onLeftEdge()
                Text(AgentBadge.displayLabel(source.label))
                    .font(Tokens.rowFont)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                Text(source.transport.rawValue)
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.textTertiary)
                Spacer(minLength: 4)
                if differs {
                    Text("differs")
                        .font(Tokens.labelFont)
                        .foregroundStyle(theme.warnText)
                }
            }
            Text(source.target.isEmpty ? "(nothing set)" : CardText.shortTarget(source.target))
                .font(.system(size: Tokens.typeNote, design: .monospaced))
                .foregroundStyle(differs ? theme.warnText : theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            let secrets = CardText.maskedEnv(source.envKeys) + CardText.maskedHeaders(source.headerKeys)
            if !secrets.isEmpty {
                Text(secrets.joined(separator: "\n"))
                    .font(.system(size: Tokens.typeCode, design: .monospaced))
                    .foregroundStyle(theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .modifier(CardBox(theme: theme))
    }
}

// MARK: - Small pieces

/// What stands on top of a card that asks or compares: a title and one line,
/// where every window's own name and line are (`WindowTop`).
struct SheetTitle: View {
    let title: String
    let line: String?
    let theme: ThemeColors

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: Tokens.typeField, weight: .semibold))
                .foregroundStyle(theme.textHeading)
            if let line {
                Text(line)
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.textSecondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        // The big number pulls a window's name this much lower.
        .padding(.top, 3)
    }
}

/// A box on the card: one soft fill, no coloured frame (redesign, 22 Dec
/// 2026). The fill reaches out to where a row's hover fill does, so the words
/// in it keep the card's one left edge.
struct CardBox: ViewModifier {
    let theme: ThemeColors

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, Tokens.rowPadding)
            .padding(.vertical, Tokens.spaceLabel)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: Tokens.radiusCard, style: .continuous).fill(theme.fieldFill)
            }
            .padding(.horizontal, -Tokens.rowPadding)
    }
}

/// "AGENTS" over the card's rows, with what ends on the right edge.
struct CardHeading<Trailing: View>: View {
    let title: String
    let theme: ThemeColors
    @ViewBuilder var trailing: () -> Trailing

    static var height: CGFloat { 16 }

    var body: some View {
        SectionHeader(title: title, count: nil, theme: theme, trailing: trailing)
            .frame(height: Self.height)
            .padding(.bottom, 6)
    }
}

/// How every row of the card ends: a number, then a switch on the right edge.
/// With `keepsRoom` a row without a switch leaves its place empty, so the
/// numbers stay in one column.
struct RowEnd: View {
    struct Flip {
        let isOn: Bool
        let help: String
        let action: () -> Void
    }

    var text: String? = nil
    var help = ""
    var flip: Flip? = nil
    var keepsRoom = false
    let theme: ThemeColors

    var body: some View {
        HStack(spacing: 12) {
            if let text {
                Text(text)
                    .font(Tokens.valueFont.monospacedDigit())
                    .tracking(0)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
                    .fixedSize()
                    .help(help)
            }
            if let flip {
                MiniSwitch(isOn: flip.isOn, theme: theme, action: flip.action)
                    .help(flip.help)
                    .accessibilityLabel(flip.help)
            } else if keepsRoom {
                Color.clear.frame(width: Tokens.switchWidth, height: 1)
            }
        }
    }
}

/// A small bordered button for the card ("Compare", "Mark as intended"). With
/// `iconOnly` (round 6: Check again, Pin, Hide) it shows just the symbol in the
/// same frame and height; `title` becomes the tooltip and accessibility label.
/// With `fillsWidth` (1.5.3, the problem boxes' grid) it takes the width it is
/// offered, so buttons side by side share a row equally.
struct CardButton: View {
    let title: String
    var systemImage: String? = nil
    var spinning = false
    var iconOnly = false
    var fillsWidth = false
    /// Tooltip; the title when nil.
    var help: String? = nil
    let theme: ThemeColors
    /// The one main action of a box: ink on the paper's colour (the mocks, 22 Dec 2026).
    var prominent = false
    let action: () -> Void
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    /// Height of a text button (12pt text + 4pt padding each side), so icon and
    /// text buttons line up in one row.
    static let iconSide: CGFloat = 15

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if iconOnly, let systemImage {
                    SpinnableIcon(systemName: systemImage, spinning: spinning)
                        .font(.system(size: Tokens.typeValue, weight: .light))
                        .frame(width: Self.iconSide + 3, height: Self.iconSide)
                } else {
                    if let systemImage {
                        SpinnableIcon(systemName: systemImage, spinning: spinning)
                            .font(.system(size: Tokens.typeNote, weight: .light))
                    }
                    Text(title)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .font(.system(size: Tokens.typeValue, weight: prominent ? .medium : .regular))
            .foregroundStyle(prominent ? theme.background : (isEnabled ? theme.textPrimary : theme.textTertiary))
            .padding(.horizontal, iconOnly ? 4 : 9)
            .padding(.vertical, 4)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(prominent ? theme.textPrimary : (isHovered && isEnabled ? theme.selectedFill : theme.elevated))
                    .opacity(prominent && isHovered && isEnabled ? 0.85 : 1)
            }
            .contentShape(Rectangle())
            .opacity(prominent && !isEnabled ? 0.45 : 1)
        }
        .buttonStyle(.plain)
        .tokenHover($isHovered)
        .help(help ?? title)
        .accessibilityLabel(title)
    }
}

/// A borderless text button in the secondary colour ("Undo" on the card's
/// "Marked as intended" line): quiet until hovered. `underlined` keeps the
/// line under it at rest too, for a link that stands alone ("Show … in
/// Finder", the notes' OK): a link by its line, never by the accent colour.
struct QuietLinkButton: View {
    let title: String
    let theme: ThemeColors
    var underlined = false
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Tokens.noteFont)
                .foregroundStyle(isHovered ? theme.textPrimary : theme.textSecondary)
                .underline(underlined || isHovered)
                // 20 pt high to click, 14 to look at.
                .padding(.vertical, 3)
                .contentShape(Rectangle())
                .padding(.vertical, -3)
        }
        .buttonStyle(.plain)
        .tokenHover($isHovered)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isLink)
    }
}

/// A line that opens more rows in place ("+3 more", "Show the exact change"):
/// its words on the left edge and a small chevron right after them. Quieter
/// than the names over it, so it is not read as one more of them. A list's
/// "+3 more" is gone once it is open: no way back but closing the card (Kika,
/// 22 Dec 2026: "remove the show less").
struct ShowMoreRow: View {
    let title: String
    let expanded: Bool
    let help: String
    let theme: ThemeColors
    /// Under rows with an icon the words go on in the column of the names.
    var inset: CGFloat = 0
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(Tokens.rowFont)
                    .foregroundStyle(isHovered ? theme.textHeading : theme.textSecondary)
                    .lineLimit(1)
                Image(systemName: "chevron.forward")
                    .font(.system(size: Tokens.typeCode, weight: .semibold))
                    .foregroundStyle(theme.textSecondary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                Spacer(minLength: 0)
            }
            .padding(.leading, inset)
            .frame(height: ToolSwitchRow.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tokenHover($isHovered)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// One "Used by" row (round 7: no open glyph). With a config file behind it,
/// right-click offers the shared path menu (round 8: Show in Finder, Copy Path,
/// Open Config… last; no double-click); a faint hover fill says the row does
/// something.
/// One icon, one line, one button (the calm notice card): the tool filter's
/// offer above the tools, and its quiet "go through mcpock's filter" below.
private struct FilterNotice: View {
    let text: String
    let button: String
    /// The offer is a filled button; the way back is a plain one.
    let prominent: Bool
    let theme: ThemeColors
    var symbol = "line.3.horizontal.decrease"
    let action: () -> Void

    var body: some View {
        HStack(spacing: Tokens.iconGap) {
            Image(systemName: symbol)
                .font(.system(size: Tokens.typeNote, weight: .light))
                .foregroundStyle(theme.textSecondary)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous).fill(theme.rowHighlight))
                .accessibilityHidden(true)
            Text(text)
                .font(Tokens.noteFont)
                .foregroundStyle(prominent ? theme.textPrimary : theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(action: action) {
                Text(button)
                    .font(.system(size: Tokens.typeValue, weight: .medium))
                    .foregroundStyle(prominent ? theme.background : theme.textPrimary)
                    .padding(.horizontal, Tokens.spaceLabel)
                    .padding(.vertical, 4)
                    .background {
                        RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous)
                            .fill(prominent ? theme.textPrimary : theme.rowHighlight)
                    }
            }
            .buttonStyle(.plain)
            .fixedSize()
        }
        .modifier(CardBox(theme: theme))
        .accessibilityElement(children: .combine)
    }
}

/// An agent on the card: its logo, its name, one line under it, its calls and
/// its switch. The line is where its setup lives: the config file, or the
/// folder it has the server in (a folder icon and the path, its end always in
/// view: Kika, 22 Dec 2026). Something that just happened there comes first.
private struct UsedByRow: View {
    enum Calls: Equatable {
        case known(Int)
        /// The agent keeps no record mcpock can read.
        case notKnown
    }

    let source: GroupSource
    let differs: Bool
    let theme: ThemeColors
    /// "Off after Cursor reopens": what the last flip said, this session.
    var note: String? = nil
    /// "2 tools hidden" / "Sees all 26 tools: can't hide single tools" (Part 2).
    var toolNote: String? = nil
    /// "Off in one project: shop": a Claude Code project's own /mcp list (22 Nov).
    var projectNote: String? = nil
    /// This agent's calls in the Usage window (1.21); nil shows nothing.
    var calls: Calls? = nil
    var window: UsageWindow = .off
    /// Another agent of the card has a switch: leave its place empty here.
    var keepsSwitchRoom = false
    /// Flips this agent's switch (opens the sheet); nil when mcpock has no
    /// way to switch it there.
    var flip: (() -> Void)? = nil
    @State private var isHovered = false

    private var name: String { AgentBadge.displayLabel(source.label) }

    var body: some View {
        let row = HStack(spacing: Tokens.iconGap) {
            AgentBadgeView(badge: AgentBadge.forLabel(source.agent), theme: theme, size: Tokens.iconBox)
                .opacity(source.isOff ? 0.74 : 1)
                .onLeftEdge()
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(Tokens.rowFont)
                    .foregroundStyle(source.isOff ? theme.textSecondary : theme.textPrimary)
                    .lineLimit(1)
                secondLine
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(help)
            RowEnd(text: callsText, help: callsHelp, flip: flip.map { flip in
                RowEnd.Flip(isOn: !source.isOff, help: source.isOff ? "Turn on in \(name)" : "Turn off in \(name)", action: flip)
            }, keepsRoom: keepsSwitchRoom, theme: theme)
        }
        .padding(.horizontal, Tokens.rowPadding)
        .frame(height: Tokens.heightTallRow)
        .background {
            RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous)
                .fill(isHovered && !source.path.isEmpty ? theme.rowHighlight : .clear)
        }
        .padding(.horizontal, -Tokens.rowPadding)

        if source.path.isEmpty {
            row
        } else {
            // Right-click: the file's own actions (show in Finder, copy the path).
            row
                .tokenHover($isHovered)
                .configPathActions(source.path)
                .accessibilityElement(children: .combine)
                .configPathAccessibilityActions(source.path)
        }
    }

    @ViewBuilder
    private var secondLine: some View {
        if let line = CardText.switchLine(isOff: source.isOff && flip == nil, note: note) ?? projectNote {
            Text(line).font(Tokens.noteFont).truncationMode(.tail)
        } else if let folder = CardText.folderLine(for: source) {
            HStack(spacing: 4) {
                Image(systemName: "folder").font(.system(size: Tokens.typeCode, weight: .light))
                Text(folder).font(.system(size: Tokens.typeCode, design: .monospaced)).truncationMode(.head)
            }
        } else if !source.path.isEmpty {
            Text(CardText.shortPath(source.path))
                .font(.system(size: Tokens.typeCode, design: .monospaced))
                .truncationMode(.middle)
        }
    }

    private var callsText: String? {
        switch calls {
        case nil: return nil
        case .notKnown?: return PanelServerRow.callsText(nil)
        case .known(let count)?: return "\(RowCounts.grouped(count)) call\(count == 1 ? "" : "s")"
        }
    }

    private var callsHelp: String {
        switch calls {
        case nil: return ""
        case .notKnown?: return "\(name) keeps no record of its calls that mcpock can read."
        case .known(let count)?: return CardText.agentCallsHelp(count, agent: name, window: window)
        }
    }

    /// What the one line leaves out.
    private var help: String {
        [
            source.path.isEmpty ? nil : CardText.shortPath(source.path),
            source.folder.map { "This agent has the server only when it works in \($0)." },
            projectNote.map { $0 + ". Turned off with /mcp in Claude Code; mcpock only shows it." },
            differs ? "Set up differently here." : nil,
            toolNote,
        ].compactMap { $0 }.joined(separator: "\n")
    }
}

/// One tool on the card, on one line (Kika, 22 Dec 2026: "one line tool
/// rows"): its name, its calls, and a switch when an agent can hide it. The
/// description, the size and the last use are in the tooltip; a hidden tool
/// is said softer, its switch off.
struct ToolSwitchRow: View {
    let row: CardText.ToolRow
    let theme: ThemeColors
    /// Opens the sheet; nil when no agent of this server can hide tools.
    let flip: (() -> Void)?

    static let height: CGFloat = 30

    var body: some View {
        HStack(spacing: Tokens.iconGap) {
            Text(row.tool.displayName)
                .font(Tokens.rowFont)
                .foregroundStyle(row.hiddenEverywhere ? theme.textSecondary : theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            RowEnd(text: value, flip: flip.map { flip in
                RowEnd.Flip(isOn: !row.hiddenEverywhere,
                            help: row.hiddenEverywhere ? "Show \(row.tool.displayName) to your agents again"
                                : "Hide \(row.tool.displayName) from your agents",
                            action: flip)
            }, theme: theme)
        }
        .frame(height: Self.height)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(tooltip)
    }

    /// Hidden in only some agents says so first (review 22 Dec 2026): its
    /// switch is on, so the row must not look plainly on. The calls stay in
    /// the tooltip.
    private var value: String? {
        if let first = row.hiddenIn.first {
            return row.hiddenIn.count == 1 ? "Hidden in \(first)" : "Hidden in \(row.hiddenIn.count) agents"
        }
        guard let calls = row.calls, calls > 0 else { return nil }
        return calls == 1 ? "1 call" : "\(UsageText.compact(calls)) calls"
    }

    /// The description, then the numbers: what the row no longer shows.
    private var tooltip: String {
        let about = row.tool.description.isEmpty ? row.tool.displayName : SecretMask.scrub(row.tool.description)
        return [about, CardText.toolNumbersHelp(row)].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}

/// A tick on a tools sheet: the agent is changed when it is ticked. `action`
/// nil is a greyed box (an agent that can't hide tools).
struct TickBox: View {
    let isOn: Bool
    let theme: ThemeColors
    let action: (() -> Void)?

    var body: some View {
        Button { action?() } label: {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(isOn ? theme.textSecondary : .clear)
                .frame(width: 14, height: 14)
                .overlay {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(theme.controlStroke, lineWidth: isOn ? 0 : 1)
                }
                .overlay {
                    if isOn {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(theme.background)
                    }
                }
                .opacity(action == nil ? 0.4 : 1)
                .padding(.top, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(action == nil)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? "ticked" : "not ticked")
    }
}

/// The small on/off switch at the end of a row (1.14). A click never writes:
/// it opens the sheet that says what would change. Ink, not green (22 Dec
/// 2026): green means healthy, and a card full of green switches hid the one
/// dot that says so.
struct MiniSwitch: View {
    let isOn: Bool
    let theme: ThemeColors
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Capsule()
                .fill(isOn ? theme.textSecondary : theme.selectedFill)
                .frame(width: Tokens.switchWidth, height: 16)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle()
                        .fill(isOn ? theme.background : theme.knobOff)
                        .frame(width: 12, height: 12)
                        .padding(2)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? "on" : "off")
    }
}

/// What a flip of the switch would do, in place of the card's details (a real
/// sheet would take key and close the panel): each agent in plain words, when
/// it counts, the exact change one click away. Nothing is written until the
/// Turn Off / Turn On button (Kika's pick, 2026-11-10).
struct SwitchSheet: View {
    let plan: SwitchPlan
    @Bindable var state: PanelState
    let theme: ThemeColors

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.spaceLabel) {
            if let ask = state.pendingAsk {
                // The agent's ask that opened this sheet (1.16).
                HStack(alignment: .top, spacing: Tokens.iconGap) {
                    AgentBadgeView(badge: AgentBadge.forLabel(CardText.agentLabel(forDisplay: ask.agent)), theme: theme, size: Tokens.iconBox)
                        .onLeftEdge()
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(ask.agent) asked")
                            .font(Tokens.rowFont)
                            .foregroundStyle(theme.textPrimary)
                        Text(AskText.reason(ask))
                            .font(Tokens.noteFont)
                            .foregroundStyle(theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .modifier(CardBox(theme: theme))
            }
            SheetTitle(title: plan.isEmpty ? "Nothing to change" : plan.title,
                       line: plan.isEmpty ? nil : plan.reassuranceText, theme: theme)
            ForEach(plan.changes) { change in
                Rectangle().fill(theme.divider).frame(height: 1)
                changeRow(change)
            }
            if plan.tools != nil {
                ForEach(plan.skipped, id: \.self) { agent in
                    Rectangle().fill(theme.divider).frame(height: 1)
                    skippedRow(agent)
                }
            }
            if !plan.isEmpty {
                Rectangle().fill(theme.divider).frame(height: 1)
                ShowMoreRow(
                    title: state.switchShowsChange ? "Hide the exact change" : "Show the exact change in each file",
                    expanded: state.switchShowsChange,
                    help: "The lines that change, keys hidden",
                    theme: theme
                ) { state.switchShowsChange.toggle() }
            }
            ForEach(CardText.switchNotes(for: plan), id: \.self) { line in
                Text(line)
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error = state.switchError {
                Text(error)
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.badText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !plan.isEmpty {
                Text(SwitchPlan.backupLine)
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.textTertiary)
            }
        }
    }

    /// An agent that can't hide single tools, on a tools sheet: greyed, no tick.
    private func skippedRow(_ agent: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            TickBox(isOn: false, theme: theme, action: nil)
            AgentBadgeView(badge: AgentBadge.forLabel(CardText.agentLabel(forDisplay: agent)), theme: theme, size: Tokens.iconBox)
                .opacity(0.5)
            VStack(alignment: .leading, spacing: 2) {
                Text(agent)
                    .font(Tokens.rowFont)
                    .foregroundStyle(theme.textSecondary)
                Text("Can't hide single tools from its file. Use its own tool list, or turn \(plan.server) off there.")
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private func changeRow(_ change: SwitchChange) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if plan.tools != nil {
                let ticked = !state.untickedPaths.contains(change.path)
                TickBox(isOn: ticked, theme: theme) {
                    if ticked { state.untickedPaths.insert(change.path) } else { state.untickedPaths.remove(change.path) }
                }
                .help(ticked ? "Leave \(change.agents.first ?? "this agent") as it is" : "Change \(change.agents.first ?? "this agent") too")
                .accessibilityLabel("\(change.agents.joined(separator: ", "))")
            }
            // With no tick before it, the icon is what starts on the edge.
            AgentBadgeView(badge: AgentBadge.forLabel(CardText.agentLabel(forDisplay: change.agents.first ?? "")),
                           theme: theme, size: Tokens.iconBox)
                .padding(.leading, plan.tools == nil ? -Tokens.iconInset : 0)
                .padding(.trailing, plan.tools == nil ? Tokens.iconInset + 2 : 0)
            VStack(alignment: .leading, spacing: 2) {
                Text(change.agents.joined(separator: ", "))
                    .font(Tokens.rowFont)
                    .foregroundStyle(theme.textPrimary)
                Text(change.what)
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(change.when)
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if state.switchShowsChange {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(CardText.shortPath(change.path))
                            .foregroundStyle(theme.textTertiary)
                        ForEach(Array(change.diff.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .foregroundStyle(line.hasPrefix("+") ? theme.goodText
                                    : line.hasPrefix("-") ? theme.badText : theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .font(.system(size: Tokens.typeCode, design: .monospaced))
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(theme.fieldFill) }
                    .padding(.top, 4)
                }
            }
            Spacer(minLength: 0)
        }
        // Unticked: left as it is, so it reads quieter.
        .opacity(plan.tools != nil && state.untickedPaths.contains(change.path) ? 0.45 : 1)
    }
}

/// Cancel and Turn Off / Turn On, pinned under the sheet so they never
/// scroll out of view. No background of its own: it sits on the same
/// backdrop as the sheet above it (3654).
struct SwitchSheetButtons: View {
    let plan: SwitchPlan
    @Bindable var state: PanelState
    let theme: ThemeColors

    static let height: CGFloat = 47

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(theme.divider).frame(height: Tokens.hairline)
                .padding(.horizontal, Tokens.edge)
            HStack(spacing: 8) {
                CardButton(title: plan.isEmpty ? "Close" : "Cancel", fillsWidth: true, theme: theme) { state.cancelSwitch() }
                if !plan.isEmpty {
                    let ticked = PanelState.ticked(plan, unticked: state.untickedPaths).changes.count
                    CardButton(title: plan.tools != nil && ticked != plan.changes.count
                                   ? "\(plan.confirmTitle) in \(ticked) agent\(ticked == 1 ? "" : "s")" : plan.confirmTitle,
                               fillsWidth: true, theme: theme, prominent: true) {
                        state.confirmSwitch()
                    }
                    .disabled(state.isApplyingSwitch || ticked == 0)
                }
            }
            .padding(.horizontal, Tokens.edge)
            .padding(.vertical, Tokens.spaceLabel)
        }
        .frame(width: DetailCardPresenter.width, height: Self.height)
    }
}

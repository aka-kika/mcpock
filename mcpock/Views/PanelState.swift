import AppKit
import Observation

/// The panel's two tabs (v1.5 header segment).
enum PanelTab: String, CaseIterable, Identifiable {
    case servers
    case agents

    var id: String { rawValue }

    var title: String {
        switch self {
        case .servers: return "Servers"
        case .agents: return "Agents"
        }
    }
}

/// What the panel is showing and what is selected, shared by the list, the
/// keyboard handler and (Phase 3) the detail card window. It lives on the app, not
/// on `MenuBarPanelView`: the panel view is rebuilt on every theme change
/// (`.id(themeRaw)`), and a selection or an Undo offer must survive that.
@MainActor
@Observable
final class PanelState {
    let monitor: HealthMonitor
    /// Usage counts (1.7): set once at launch (`MCPockApp`); nil in every test
    /// that builds a `PanelState` for something else, and those never touch
    /// usage. `AgentServerRow` reads it directly.
    @ObservationIgnored var usageStore: UsageStore?
    /// What agents asked with mcpock_ask (1.16); nil in tests that don't use it.
    /// Observed: the Glass icon set up before it is reads it again once set.
    var asks: AskCenter?
    /// The ask whose Yes opened the sheet now showing; done once it is written.
    private(set) var pendingAskID: String?
    /// The server a notification asked to show, once the panel is up.
    @ObservationIgnored var serverToOpen: String?

    /// Agents first (1.5.4): the most telling view. Every time the panel
    /// opens it starts there (22 Nov, Kika: "opens on agents default not
    /// servers tab"); the tab she picks lasts while the panel stays open.
    var tab: PanelTab = .agents {
        // Each tab has its own list, so a selection (and its card) never carries
        // over: the Servers tab's row may not be in the open agent, and back.
        didSet {
            guard tab != oldValue else { return }
            closeCard()
            selectedName = nil
            selectedAgent = nil
        }
    }
    /// The footer's attention toggle: pressed is Needs you, unpressed is All.
    /// Remembered between opens and launches when she sets it by hand. Shared by
    /// both tabs (round 5): pressed, the Agents tab keeps only agents with a
    /// problem and lists only their problem servers.
    var filter: PanelFilter {
        didSet {
            guard !isAutoFiltering else { return }
            defaults.set(filter.rawValue, forKey: AppPreferences.panelFilterKey)
        }
    }
    /// The server list's order (1.19): by name as always, or the least
    /// called first. Hers to pick, and remembered.
    var sort: PanelSort {
        didSet {
            guard sort != oldValue else { return }
            defaults.set(sort.rawValue, forKey: AppPreferences.panelSortKey)
        }
    }
    /// The search text. Only ever non-empty while the search field is open: a
    /// closed field must never filter the list out of sight.
    var query = "" {
        didSet { if query != oldValue { dropRowsNoLongerListed() } }
    }
    /// The search field under the tabs. Closed by default; the footer's
    /// magnifier or ⌘F opens it, Escape or Return closes and clears it.
    private(set) var isSearchOpen = false
    /// The selected server row (by display name): in the Servers list, or among
    /// the open agent's servers in the Agents tab (round 5).
    var selectedName: String? {
        didSet {
            guard selectedName != oldValue else { return }
            if selectedName != nil { selectedAgent = nil }
            // The map follows a server picked any other way (a key, an agent's ask).
            if let name = selectedName, mapSelection != .square(MapModel.serverID(name)) {
                mapSelection = .square(MapModel.serverID(name))
            }
            isComparing = false
            cancelSwitch()
            // A server the arrow keys landed on but the fold is hiding: unfold
            // its agent so the row (and the scroll that follows) has something
            // to land on. A click can only ever hit a row already on screen,
            // so this is a no-op then.
            expandFoldIfHidden(selectedName)
        }
    }
    /// The agent row the arrow keys are on in the Agents tab (1.10.4). The tab
    /// starts with every agent closed, so the arrows walk the agents; Return or
    /// Right opens one and its servers join the walk, Left closes it. nil while
    /// a server row is selected (the two never show at once).
    var selectedAgent: String?
    /// True while the detail card shows the selected row.
    var isCardOpen = false
    /// The card is showing Compare ("Compare setups") instead of its details.
    var isComparing = false
    /// The card is showing what a flip of the switch would change (1.14).
    /// Nothing is written while it shows; Turn Off / Turn On writes it.
    private(set) var pendingSwitch: SwitchPlan?
    /// The declarations that sheet is about; nil is every one of the row's.
    private var pendingSwitchIDs: Set<String>?
    /// "Show the exact change in each file" is open on that sheet.
    var switchShowsChange = false
    /// Why the last write stopped, shown on the sheet.
    private(set) var switchError: String?
    private(set) var isApplyingSwitch = false
    /// "Off after Cursor reopens": what each flip said about when it counts,
    /// by declaration id, until mcpock quits.
    private(set) var switchNotes: [String: String] = [:]
    /// The open card's server: tools hidden per declaration id, read from
    /// the agents' files when the card opens and after each write (Part 2).
    private(set) var hiddenTools: [String: Set<String>] = [:]
    private var hiddenToolsGroup: String?
    /// Files she unticked on a tools sheet: left out of the write (Kika's
    /// pick, 2026-11-10: every agent, untick to keep).
    var untickedPaths: Set<String> = []

    /// The sheet's plan without the unticked files.
    nonisolated static func ticked(_ plan: SwitchPlan, unticked: Set<String>) -> SwitchPlan {
        guard plan.tools != nil, !unticked.isEmpty else { return plan }
        return SwitchPlan(server: plan.server, turnOn: plan.turnOn, changes: plan.changes.filter { !unticked.contains($0.path) },
                          skipped: plan.skipped, problems: plan.problems, tools: plan.tools)
    }
    /// The "Changed this week" fold at the end of the server list is open (1.21).
    var showsChanged = false
    /// The fold's rows: the last 7 days, newest first. Empty while she
    /// searches or looks only at what needs her: the fold is not a result.
    func changedRows(now: Date = Date()) -> [ChangeLog.Row] {
        guard filter == .all, query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        // A server she hid stays out of here too.
        let listed = Set(monitor.groups.map { HealthMonitor.normalizedName($0.name) })
        let shown = Set(monitor.visibleGroups.map { HealthMonitor.normalizedName($0.name) })
        return monitor.changeLog.week(now: now).filter { !listed.contains($0.id) || shown.contains($0.id) }
    }
    /// The Turned off fold at the end of the server list is open.
    var showsTurnedOff = false {
        didSet { if showsTurnedOff != oldValue { dropRowsNoLongerListed() } }
    }
    /// Bumped whenever the search opens (magnifier, ⌘F); the panel focuses its
    /// search field when it changes.
    var searchFocusRequest = 0
    /// The row hidden last, while its 5 s Undo is on offer in the footer.
    private(set) var undoHideName: String?
    /// Rows being re-checked on their own (the card's or the menu's "Check
    /// again"), by display name. Filled in the tap's own turn and emptied when
    /// that row's probe has finished: the card's button spins and the row's
    /// health mark turns into a spinning arc meanwhile (1.5.3), in both tabs.
    private(set) var checkingNames: Set<String> = []
    /// The open agent in the Agents tab. Round 8: every agent starts closed;
    /// the one she opens stays open while the panel is open and is still open
    /// the next time the panel opens (this app session only, never saved).
    var expandedAgent: String?

    /// Open agents whose server list shows every row rather than folding past
    /// `ServerFold.limit` (round X). Session-only, like `expandedAgent`
    /// — never saved, and never reset just by closing and reopening the agent.
    private(set) var expandedFoldAgents: Set<String> = []

    /// The "+N more" / "Show less" link under an open agent's servers.
    func toggleServerFold(for agent: String) {
        if expandedFoldAgents.contains(agent) {
            expandedFoldAgents.remove(agent)
        } else {
            expandedFoldAgents.insert(agent)
        }
    }

    /// If `name` is one of the open agent's servers but the fold is hiding it,
    /// unfold that agent so it's on screen.
    private func expandFoldIfHidden(_ name: String?) {
        guard tab == .agents, let name, let agent = openAgent(in: agentSections),
              !expandedFoldAgents.contains(agent),
              let section = agentSections.first(where: { $0.agent == agent })
        else { return }
        let shown = AgentSections.ServerFold.shown(section.listed, expanded: false)
        if !shown.rows.contains(where: { $0.name == name }) {
            expandedFoldAgents.insert(agent)
        }
    }

    /// The MenuBarExtra window, found through the panel's hosting view. The
    /// keyboard handler only answers events aimed at it (or at the card).
    @ObservationIgnored weak var panelWindow: NSWindow?
    /// Closes the panel on Escape once nothing else wants it (card, compare,
    /// search). Set by the Glass theme's own panel (`GlassPanelController`);
    /// nil under MenuBarExtra, which closes itself on an unhandled Escape.
    @ObservationIgnored var requestClose: (() -> Void)?
    @ObservationIgnored private var undoTask: Task<Void, Never>?
    @ObservationIgnored private var undoHideWasPinned = false
    @ObservationIgnored private var keyMonitor: Any?
    /// The detail card's window (Phase 3).
    @ObservationIgnored private let card = DetailCardPresenter()
    @ObservationIgnored private let defaults: UserDefaults
    /// Set while the panel switches the filter on its own, so that switch is not
    /// remembered as the user's choice.
    @ObservationIgnored private var isAutoFiltering = false
    /// True between `panelOpened` and `panelClosed`.
    @ObservationIgnored private(set) var isPanelOpen = false
    /// She pressed the attention toggle since the panel opened. From then on the
    /// panel never switches the filter for her, whatever the results say.
    @ObservationIgnored private(set) var userPickedFilter = false
    /// The panel switched itself to Needs you this open: once nothing needs
    /// her any more it switches back to All (r3 1228).
    @ObservationIgnored private var didJumpToNeedsYou = false

    /// The first launch on this Mac opens the panel once with a line saying
    /// where mcpock lives (r3 ad7a): before, nothing showed and nothing said so.
    var showsWelcome = false
    nonisolated static let welcomeShownKey = "welcomeShown"
    nonisolated static let welcomeText = "mcpock checks the MCP servers your agents use. A red diamond is broken, "
        + "an amber ring needs a look. Click the row to see why and what to do.\n"
        + "It lives in the menu bar: click its icon to open this panel; right-click it, or use the gear below, "
        + "for Settings and Quit."

    /// True once per Mac: never shown before, and no earlier mcpock ran here.
    nonisolated static func shouldWelcome(defaults: UserDefaults, ranBefore: Bool) -> Bool {
        !ranBefore && !defaults.bool(forKey: welcomeShownKey)
    }

    func dismissWelcome() {
        showsWelcome = false
    }

    /// Usage counts read the agents' chat history (r3 3da1): said once, on
    /// first launch or after the update, until she presses OK or Turn Off.
    /// Never while Usage is already off.
    var showsUsageNote = false
    nonisolated static let usageNoteShownKey = "usageNoteShown"
    nonisolated static let usageNoteText = "The call counts beside servers come from your agents' chat history "
        + "on this Mac, read only here. To stop it, turn Usage counts off in Settings > General."

    nonisolated static func shouldShowUsageNote(defaults: UserDefaults) -> Bool {
        !defaults.bool(forKey: usageNoteShownKey) && AppPreferences.loadUsageWindow(from: defaults) != .off
    }

    /// OK keeps Usage as it is; Turn Off sets it to Off, as Settings does.
    func dismissUsageNote(turnOff: Bool) {
        showsUsageNote = false
        defaults.set(true, forKey: Self.usageNoteShownKey)
        guard turnOff else { return }
        AppPreferences.saveUsageWindow(.off, to: defaults)
        usageStore?.usageWindowChanged(knownServers: Set(monitor.groups.map { HealthMonitor.normalizedName($0.name) }))
    }

    /// How long the footer offers "Undo" after a Hide.
    nonisolated static let undoSeconds: Double = 5

    init(monitor: HealthMonitor, defaults: UserDefaults = .standard) {
        self.monitor = monitor
        self.defaults = defaults
        filter = defaults.string(forKey: AppPreferences.panelFilterKey)
            .flatMap(PanelFilter.init(rawValue:)) ?? .all
        sort = defaults.string(forKey: AppPreferences.panelSortKey)
            .flatMap(PanelSort.init(rawValue:)) ?? .name
    }

    // MARK: - Derived

    var sections: [PanelSection] {
        PanelSections.build(
            groups: monitor.visibleGroups,
            pinned: monitor.pinnedNames,
            filter: filter,
            query: query,
            sort: activeSort,
            calls: { self.serverCalls($0) }
        )
    }

    /// The Usage window, as Settings > General saved it.
    var usageWindow: UsageWindow { AppPreferences.loadUsageWindow(from: defaults) }

    /// Calls can order the list only while they are counted: with Usage off
    /// the list keeps its name order, and her pick waits.
    var canSortByCalls: Bool { usageStore != nil && usageWindow != .off }
    var activeSort: PanelSort { canSortByCalls ? sort : .name }

    /// A server's calls in the Usage window, across its agents' records: the
    /// number on its row, the one the list sorts by and the one the top of
    /// the panel adds up. Nil with Usage off, before the first count, or when
    /// none of its agents keeps a record (never a fake 0).
    func serverCalls(_ group: ServerGroup, window: UsageWindow? = nil) -> Int? {
        usageStore?.count(server: group.name,
                          agents: group.sources.map { AgentBadge.agentName(fromLabel: $0.agent) },
                          window: window ?? usageWindow)
    }

    /// The Agents tab, built from the same visible rows, search text and
    /// attention toggle.
    var agentSections: [AgentSection] {
        AgentSections.build(groups: monitor.visibleGroups, query: query, filter: filter,
                            emptyAgents: monitor.serverlessAgentsOnPanel)
    }

    /// Every agent, whatever the toggle and the search say: the footer's summary
    /// and the toggle's count describe the whole setup.
    var allAgentSections: [AgentSection] {
        AgentSections.build(groups: monitor.visibleGroups, emptyAgents: monitor.serverlessAgentsOnPanel)
    }

    /// The open agent: the one she opened, while it is in the list. nil until
    /// she opens one (round 8: nothing starts open, not even the worst agent),
    /// when she closed it, or when it left the list (the attention toggle can
    /// take it out; it comes back open when the toggle lets it back in).
    func openAgent(in sections: [AgentSection]) -> String? {
        Self.openAgent(in: sections, expanded: expandedAgent)
    }

    nonisolated static func openAgent(in sections: [AgentSection], expanded: String?) -> String? {
        guard let expanded else { return nil }
        return sections.contains { $0.agent == expanded } ? expanded : nil
    }

    /// Rows in on-screen order, for the arrow keys: the server list, or the open
    /// agent's servers in the Agents tab.
    var orderedNames: [String] {
        switch tab {
        case .servers:
            return sections.filter { $0.kind != .turnedOff || turnedOffIsOpen }.flatMap { $0.groups.map(\.name) }
        case .agents:
            let agents = agentSections
            return Self.agentServerNames(in: agents, open: openAgent(in: agents))
        }
    }

    /// One place the arrow keys can stop on the Agents tab.
    enum AgentStop: Equatable {
        case agent(String)
        case server(String)
    }

    /// Every agent in order, with the open agent's servers right under it. Pure.
    nonisolated static func agentStops(in sections: [AgentSection], open: String?) -> [AgentStop] {
        sections.flatMap { section -> [AgentStop] in
            let servers = section.agent == open ? section.listed.map { AgentStop.server($0.name) } : []
            return [.agent(section.agent)] + servers
        }
    }

    /// The servers the open agent lists, in order. Pure.
    nonisolated static func agentServerNames(in sections: [AgentSection], open: String?) -> [String] {
        sections.first { $0.agent == open }?.listed.map(\.name) ?? []
    }

    /// The fold is open when she opened it, or while a search is on (a match
    /// in it must be seen).
    var turnedOffIsOpen: Bool {
        showsTurnedOff || !query.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var selectedGroup: ServerGroup? {
        guard let selectedName else { return nil }
        return monitor.groups.first { $0.name == selectedName }
    }

    /// Rows that need you, ignoring the search text: the attention toggle
    /// describes the whole setup while the list narrows. On the Agents tab,
    /// the agents that need you.
    var needsYouCount: Int {
        switch tab {
        case .servers: return monitor.visibleGroups.filter(PanelSections.needsYou).count
        case .agents: return allAgentSections.filter { !$0.problems.isEmpty }.count
        }
    }

    /// 0 broken, 1 degraded, 2 differs; nil when nothing needs you. Tints the
    /// attention toggle while it is off. On the Agents tab it follows the
    /// per-agent rule (1.5.3), like the count beside it.
    var worstNeedsYouRank: Int? {
        switch tab {
        case .servers: return PanelSections.worstNeedsYouRank(monitor.visibleGroups)
        case .agents: return AgentSections.worstRank(allAgentSections)
        }
    }

    func isChecking(_ name: String) -> Bool {
        checkingNames.contains(name)
    }

    // MARK: - Panel lifecycle

    /// The panel window just opened. Something broken jumps the list to Needs you
    /// (spec: the icon's diamond brought you here, so show the reason first).
    func panelOpened() {
        installKeyMonitor()
        isPanelOpen = true
        // Always the Agents tab on opening (22 Nov). A notification that
        // asked for a server's card switches to Servers further down.
        tab = .agents
        // A server an open session lost shows without waiting for the timer (1.12).
        Task { await monitor.refreshSessionDrops() }
        // The account's connectors, when she asked for them and the list is old.
        refreshConnectorsIfDue()
        refreshManagedOnlineIfDue()
        refreshClaudeProjectOff()
        userPickedFilter = false
        didJumpToNeedsYou = false
        // Start from her own saved choice: an earlier automatic jump to Needs
        // you is not remembered, so without this the panel stayed on it after
        // every server recovered (review 2026-10-16 #11).
        let saved = defaults.string(forKey: AppPreferences.panelFilterKey).flatMap(PanelFilter.init(rawValue:)) ?? .all
        if filter != saved {
            isAutoFiltering = true
            filter = saved
            isAutoFiltering = false
        }
        jumpToNeedsYouIfBroken()
        // The open agent is kept (round 8): she comes back to where she was.
        if let selectedName, !orderedNames.contains(selectedName) {
            self.selectedName = nil
        }
        dropStaleAgentSelection()
        // A notification asked for a server's card (1.16): once the panel's
        // window is there to hang it on.
        if serverToOpen != nil {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                self?.openAskedCard()
            }
        }
    }

    // MARK: - Off in one Claude Code project (22 Nov)

    /// Server name to the Claude Code projects that switched it off, read
    /// from `~/.claude.json` when the panel opens. Swapped in tests.
    private(set) var claudeProjectOff: [String: [String]] = [:]
    @ObservationIgnored var loadClaudeProjectOff: () -> [String: [String]] = {
        guard let agent = AgentRegistry.known.first(where: { $0.label == AgentRegistry.claudeCodeLabel }) else { return [:] }
        return ClaudeProjectOff.projects(byPath: ClaudeProjectOff.byPath(file: agent.path))
    }

    /// What replaces the two reads of Claude Code's own state (its connector
    /// list and `~/.claude.json`) outside a normal run. nil: the real reads.
    struct StandIns {
        let connectors: () async -> ClaudeConnectors.LoadResult
        let projectOff: () -> [String: [String]]
        /// The check of an address typed for an agent managed online: never
        /// the real network outside a normal run.
        var managedOnline: @Sendable (ManagedOnlineServer) async -> ManagedOnlineCheck? = { _ in nil }
    }

    nonisolated static func standIns(isDemo: Bool, isHostingTests: Bool) -> StandIns? {
        if isDemo { return StandIns(connectors: { .connectors(DemoData.connectors) }, projectOff: { [:] }) }
        if isHostingTests { return StandIns(connectors: { .unavailable("") }, projectOff: { [:] }) }
        return nil
    }

    func useStandIns(_ standIns: StandIns?) {
        guard let standIns else { return }
        loadConnectors = standIns.connectors
        loadClaudeProjectOff = standIns.projectOff
        checkManagedOnline = standIns.managedOnline
    }

    func refreshClaudeProjectOff() {
        Task { @MainActor [weak self] in
            guard let load = self?.loadClaudeProjectOff else { return }
            let found = await Task.detached(priority: .utility) { load() }.value
            self?.claudeProjectOff = found
        }
    }

    /// The card's line under Claude Code's own (user scope) row.
    func projectOffNote(server: String, source: GroupSource) -> String? {
        guard source.agent == AgentRegistry.claudeCodeLabel, source.label == source.agent, !source.isOff else { return nil }
        return ClaudeProjectOff.note(claudeProjectOff[server] ?? [])
    }

    // MARK: - Claude account connectors (22 Nov)

    /// What Claude Code lists as connectors of the account, problems first.
    /// Empty until she turns the setting on and Claude Code has answered.
    private(set) var connectors: [ClaudeConnector] = [] {
        didSet { countOtherNeeds() }
    }
    /// One grey line in the section's place: "Asking Claude Code…", or why
    /// there is no list, or how old the list is.
    private(set) var connectorsNote: String?
    @ObservationIgnored private var connectorsTask: Task<Void, Never>?
    /// Swapped in tests and in demo mode, which never start a process.
    @ObservationIgnored var loadConnectors: () async -> ClaudeConnectors.LoadResult = { await ClaudeConnectors.load() }

    var includesConnectors: Bool { AppPreferences.loadIncludeConnectors(from: defaults) }

    /// When Claude Code was last asked, and when it last answered with a
    /// list. Saved with the list (review 22 Nov): "at most every 30 minutes"
    /// has to hold across launches, since asking makes Claude Code start
    /// its servers.
    private static let connectorsAskedKey = "claudeConnectorsAskedAt"
    private static let connectorsListedKey = "claudeConnectorsListedAt"
    private static let connectorsListKey = "claudeConnectorsList"

    private var connectorsAskedAt: Date? {
        get { defaults.object(forKey: Self.connectorsAskedKey) as? Date }
        set { defaults.set(newValue, forKey: Self.connectorsAskedKey) }
    }

    private var connectorsListedAt: Date? {
        get { defaults.object(forKey: Self.connectorsListedKey) as? Date }
        set { defaults.set(newValue, forKey: Self.connectorsListedKey) }
    }

    /// The saved list, shown at once after a launch.
    private func loadSavedConnectors() {
        guard includesConnectors, connectors.isEmpty, let data = defaults.data(forKey: Self.connectorsListKey),
              let saved = try? JSONDecoder().decode([ClaudeConnector].self, from: data) else { return }
        connectors = saved
    }

    private func forgetConnectors() {
        connectors = []
        connectorsNote = nil
        for key in [Self.connectorsAskedKey, Self.connectorsListedKey, Self.connectorsListKey] { defaults.removeObject(forKey: key) }
    }

    /// "This list is from 14:02."
    nonisolated static func listAge(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "d MMM, HH:mm"
        return "This list is from \(formatter.string(from: date))."
    }

    /// Asks Claude Code again when the last ask is older than
    /// `ClaudeConnectors.refreshEvery`, or at once with `force` (the footer's
    /// Refresh). Off: the list is dropped. Never while mcpock's own check
    /// runs: both would start Claude Code's servers at the same moment.
    func refreshConnectorsIfDue(force: Bool = false, now: Date = Date()) {
        guard includesConnectors else {
            connectorsTask?.cancel()
            connectorsTask = nil
            if !connectors.isEmpty || connectorsNote != nil || connectorsAskedAt != nil { forgetConnectors() }
            return
        }
        loadSavedConnectors()
        guard connectorsTask == nil else { return }
        if !force, let asked = connectorsAskedAt, now.timeIntervalSince(asked) < ClaudeConnectors.refreshEvery,
           now >= asked { return }
        if connectors.isEmpty { connectorsNote = "Asking Claude Code\u{2026}" }
        connectorsTask = Task { @MainActor [weak self] in
            // Wait out a running check (bounded), then ask.
            var waited = 0
            while let self, self.monitor.isRefreshing, waited < 600, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                waited += 1
            }
            guard let load = self?.loadConnectors, !Task.isCancelled else { return }
            let result = await load()
            guard let self, !Task.isCancelled else { return }
            self.connectorsTask = nil
            self.connectorsAskedAt = Date()
            switch result {
            case .connectors(let list):
                self.connectors = list
                self.connectorsListedAt = Date()
                self.defaults.set(try? JSONEncoder().encode(list), forKey: Self.connectorsListKey)
                self.connectorsNote = list.isEmpty ? "Claude Code lists no claude.ai connectors." : nil
            case .unavailable(let reason):
                // The last list stays, with why it is not newer and how old it is.
                if self.connectors.isEmpty {
                    self.connectorsNote = reason
                } else {
                    self.connectorsNote = [reason, self.connectorsListedAt.map(Self.listAge)].compactMap { $0 }
                        .filter { !$0.isEmpty }.joined(separator: " ")
                }
            }
        }
    }

    /// The agents managed online to list: products with an agent on this Mac.
    var managedOnline: [ManagedOnlineAgent] {
        ManagedOnline.shown(localAgents: allAgentSections.map(\.agent),
                            enabled: AppPreferences.loadShowManagedOnline(from: defaults),
                            exists: managedOnlineMarkerExists)
    }

    /// Whether a product's app or folder is on this Mac (`installMarkers`).
    @ObservationIgnored var managedOnlineMarkerExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }

    func managedOnlineNames(for agent: ManagedOnlineAgent) -> [String] {
        ManagedOnline.names(AppPreferences.loadManagedOnlineNames(from: defaults)[agent.id] ?? "")
    }

    /// What she typed for an agent: names, some with an address.
    func managedOnlineServers(for agent: ManagedOnlineAgent) -> [ManagedOnlineServer] {
        ManagedOnline.servers(AppPreferences.loadManagedOnlineNames(from: defaults)[agent.id] ?? "")
    }

    // MARK: - Addresses typed for agents managed online

    /// What each typed address answered, by the address as typed. Kept only
    /// while mcpock runs.
    private(set) var managedOnlineChecks: [String: ManagedOnlineCheck] = [:] {
        didSet { countOtherNeeds() }
    }

    /// The menu bar's number counts what the map's Needs you lists.
    private func countOtherNeeds() {
        let model = mapModel
        let others = model.needs.filter { model.squares[$0]?.kind != .server }.count
        if monitor.otherNeedsYou != others { monitor.otherNeedsYou = others }
    }
    /// The addresses being asked right now.
    private(set) var managedOnlineChecking: Set<String> = []
    @ObservationIgnored private var managedOnlineCheckedAt: Date?
    @ObservationIgnored private var managedOnlineTask: Task<Void, Never>?
    @ObservationIgnored var checkManagedOnline: @Sendable (ManagedOnlineServer) async -> ManagedOnlineCheck? = {
        await ManagedOnline.check($0)
    }

    /// How old the answers may get before the panel asks again on opening.
    static let managedOnlineRefreshEvery: TimeInterval = 30 * 60

    /// Asks the addresses she typed for the agents shown: when one has no
    /// answer yet, when the answers are older than `managedOnlineRefreshEvery`,
    /// or at once with `force` (the footer's Refresh). An address she removed
    /// is forgotten. Nothing is asked with the section turned off.
    func refreshManagedOnlineIfDue(force: Bool = false, now: Date = Date()) {
        let servers = managedOnline.flatMap(managedOnlineServers(for:)).filter { $0.url != nil }
        let wanted = Set(servers.compactMap(\.url))
        if managedOnlineChecks.keys.contains(where: { !wanted.contains($0) }) {
            managedOnlineChecks = managedOnlineChecks.filter { wanted.contains($0.key) }
        }
        guard !servers.isEmpty, managedOnlineTask == nil else { return }
        let stale = managedOnlineCheckedAt.map { now.timeIntervalSince($0) >= Self.managedOnlineRefreshEvery || now < $0 } ?? true
        let due = force || stale ? servers : servers.filter { managedOnlineChecks[$0.url ?? ""] == nil }
        guard !due.isEmpty else { return }
        managedOnlineChecking = Set(due.compactMap(\.url))
        managedOnlineTask = Task { @MainActor [weak self] in
            guard let check = self?.checkManagedOnline else { return }
            await withTaskGroup(of: (String, ManagedOnlineCheck?).self) { group in
                for server in due {
                    guard let url = server.url else { continue }
                    group.addTask { (url, await check(server)) }
                }
                for await (url, answer) in group {
                    guard let self else { continue }
                    self.managedOnlineChecking.remove(url)
                    if let answer { self.managedOnlineChecks[url] = answer }
                }
            }
            guard let self else { return }
            self.managedOnlineChecking = []
            self.managedOnlineTask = nil
            if force || stale { self.managedOnlineCheckedAt = Date() }
        }
    }

    func panelClosed() {
        isPanelOpen = false
        closeCard()
        closeSearch()
    }

    /// A filter she chose. Remembered (the `filter` setter persists it) and it
    /// stops the panel from switching the filter on its own until it next opens.
    func pickFilter(_ newFilter: PanelFilter) {
        userPickedFilter = true
        filter = newFilter
        dropRowsNoLongerListed()
    }

    /// The search or the attention toggle took the selected row out of the list:
    /// its card goes with it, instead of staying open over a list that no
    /// longer shows it (review 2026-10-30, 462c).
    private func dropRowsNoLongerListed() {
        if let selectedName, !orderedNames.contains(selectedName) {
            closeCard()
            self.selectedName = nil
        }
        dropStaleAgentSelection()
    }

    /// The footer's attention toggle: Needs you on, or back to All.
    func toggleNeedsYou() {
        pickFilter(filter == .problems ? .all : .problems)
    }

    // MARK: - Search

    /// Open the search field (or focus it again when it's already open).
    func openSearch() {
        isSearchOpen = true
        searchFocusRequest += 1
    }

    /// Close the search field and clear what was typed, like 1.4.1's filter.
    func closeSearch() {
        isSearchOpen = false
        query = ""
    }

    /// The footer's magnifier.
    func toggleSearch() {
        if isSearchOpen { closeSearch() } else { openSearch() }
    }

    /// Results changed while the panel is open. On the first open after launch
    /// the panel appears before the first check has found anything, so the jump
    /// in `panelOpened` sees nothing broken; this makes it happen once the
    /// results arrive, as long as she hasn't pressed the toggle herself.
    func resultsChanged() {
        guard isPanelOpen else { return }
        jumpToNeedsYouIfBroken()
        // The last broken server is fixed: the jump is undone, rather than
        // leaving "Nothing needs you" with no way out.
        if Self.shouldReturnToAll(didJump: didJumpToNeedsYou, filter: filter,
                                  userPickedFilter: userPickedFilter, needsYouCount: needsYouCount) {
            isAutoFiltering = true
            filter = .all
            isAutoFiltering = false
            didJumpToNeedsYou = false
        }
    }

    /// Whether to undo the panel's own jump to Needs you. Pure.
    nonisolated static func shouldReturnToAll(didJump: Bool, filter: PanelFilter,
                                              userPickedFilter: Bool, needsYouCount: Int) -> Bool {
        didJump && filter == .problems && !userPickedFilter && needsYouCount == 0
    }

    private func jumpToNeedsYouIfBroken() {
        let hasBroken = monitor.visibleGroups.contains { $0.state == .broken }
        guard Self.shouldJumpToNeedsYou(hasBroken: hasBroken, filter: filter, userPickedFilter: userPickedFilter) else {
            return
        }
        isAutoFiltering = true
        filter = .problems
        isAutoFiltering = false
        didJumpToNeedsYou = true
        dropRowsNoLongerListed()
    }

    /// Whether the panel should switch itself to Needs you. Pure.
    nonisolated static func shouldJumpToNeedsYou(hasBroken: Bool, filter: PanelFilter, userPickedFilter: Bool) -> Bool {
        hasBroken && filter != .problems && !userPickedFilter
    }

    // MARK: - The map (redesign, 22 Dec 2026)

    /// What she pressed on the map: its card is open beside the panel. A
    /// server square also selects that server, so its card, the keys and the
    /// switches work as they always did.
    private(set) var mapSelection: MapSelection?

    /// The tool grid's changes that wait for Review, by server, then by
    /// declaration and tool ("configID\u{1F}tool"): true hides it.
    var toolDraft: [String: [String: Bool]] = [:]

    /// The map as the monitor, the account's connectors and the agents
    /// managed online have it now.
    var mapModel: MapModel {
        let online = managedOnline.map { agent in
            MapModel.OnlineInput(agent: agent, servers: managedOnlineServers(for: agent), checks: managedOnlineChecks)
        }
        return MapModel.build(groups: monitor.visibleGroups, sections: allAgentSections,
                              connectors: includesConnectors ? connectors : [], online: online)
    }

    /// A press on the map: the same thing again, the empty map or nil lets go.
    func selectOnMap(_ selection: MapSelection?) {
        guard let selection, selection != mapSelection else {
            closeCard()
            return
        }
        mapSelection = selection
        if case .square(let id) = selection, id.hasPrefix("s:") {
            selectedName = String(id.dropFirst(2))
        } else {
            selectedName = nil
        }
        openCard()
    }

    /// The server card's own subject, when the card shows a server.
    var mapShowsServer: Bool {
        if case .square(let id)? = mapSelection { return id.hasPrefix("s:") }
        return mapSelection == nil && selectedName != nil
    }

    // MARK: - Selection and card

    /// A click on a row: select it and open its card; a click on the row whose
    /// card is already open closes the card.
    func rowClicked(_ name: String) {
        if selectedName == name && isCardOpen {
            closeCard()
        } else {
            selectedName = name
            openCard()
        }
    }

    func openCard() {
        guard selectedName != nil || mapSelection != nil else { return }
        isCardOpen = true
        // Tests (and a panel that hasn't reported its window yet) have no window
        // to hang the card on; the state still says "open".
        if let panelWindow {
            card.show(state: self, parent: panelWindow)
        }
    }

    func closeCard() {
        isCardOpen = false
        if mapSelection != nil { mapSelection = nil }
        isComparing = false
        cancelSwitch()
        card.hide()
    }

    /// Arrow keys. With nothing selected, either key lands on the first row.
    func moveSelection(by delta: Int) {
        if tab == .agents {
            moveAgentStop(by: delta)
            return
        }
        if let next = Self.nextSelection(in: orderedNames, from: selectedName, by: delta) {
            selectedName = next
        }
    }

    /// The Agents tab's walk: agent rows, and the open agent's servers.
    private func moveAgentStop(by delta: Int) {
        let sections = agentSections
        let stops = Self.agentStops(in: sections, open: openAgent(in: sections))
        let current: AgentStop? = selectedName.map(AgentStop.server) ?? selectedAgent.map(AgentStop.agent)
        switch Self.nextSelection(in: stops, from: current, by: delta) {
        case .agent(let agent):
            closeCard()
            selectedName = nil
            selectedAgent = agent
        case .server(let name):
            selectedName = name
        case nil:
            break
        }
    }

    /// An agent row the list no longer shows (the filter or search left it
    /// out) keeps no arrow-key mark.
    private func dropStaleAgentSelection() {
        if let selectedAgent, !agentSections.contains(where: { $0.agent == selectedAgent }) {
            self.selectedAgent = nil
        }
    }

    /// Right (or Return on an agent row) opens the agent the arrows are on,
    /// Left closes the open one and puts the arrows back on its row. False
    /// when there was nothing to do, so the key travels on.
    func openAgentFromKeyboard(_ open: Bool) -> Bool {
        let sections = agentSections
        let current = openAgent(in: sections)
        if open {
            guard selectedName == nil, let agent = selectedAgent ?? sections.first?.agent,
                  current != agent else { return false }
            toggleAgent(agent, in: sections)
            selectedAgent = agent
        } else {
            guard let current else { return false }
            toggleAgent(current, in: sections)
            selectedName = nil
            selectedAgent = current
        }
        return true
    }

    /// The row the arrow keys land on: one step along the list, stopping at either
    /// end (no wrap, like a menu). A selection that is no longer in the list, or
    /// none at all, lands on the first row. Pure.
    nonisolated static func nextSelection<Item: Equatable>(in names: [Item], from current: Item?, by delta: Int) -> Item? {
        guard !names.isEmpty else { return nil }
        guard let current, let index = names.firstIndex(of: current) else { return names[0] }
        return names[min(max(index + delta, 0), names.count - 1)]
    }

    /// A click on an agent: open it, or close it when it's open. The selection
    /// (and its card) belonged to the agent that was open, so it goes.
    func toggleAgent(_ agent: String, in sections: [AgentSection]) {
        let wasOpen = openAgent(in: sections) == agent
        expandedAgent = wasOpen ? nil : agent
        if let selectedName, !Self.agentServerNames(in: sections, open: expandedAgent).contains(selectedName) {
            closeCard()
            self.selectedName = nil
        }
    }

    /// The row's actions, for both tabs' rows and their right-click menus.
    func rowActions(for name: String) -> ServerRowActions {
        ServerRowActions(
            select: { [weak self] in self?.rowClicked(name) },
            checkAgain: { [weak self] in self?.checkAgain(name) },
            hide: { [weak self] in self?.hide(name) },
            togglePause: { [weak self] in self?.togglePause(name) },
            allowFile: { [weak self] in self?.allowFile(name) },
            togglePin: { [weak self] in self?.togglePin(name) },
            setIntended: { [weak self] marked in self?.setMarkedAsIntended(marked, name: name) },
            askAgent: { [weak self] in self?.askAgent(name) ?? false },
            compare: { [weak self] in self?.compare(name) }
        )
    }

    /// The row's Compare button: its card, on the two setups side by side.
    func compare(_ name: String) {
        selectedName = name
        openCard()
        isComparing = true
    }

    // MARK: - Row actions

    /// Hide a row and offer Undo in the footer for `undoSeconds`.
    func hide(_ name: String) {
        // Hiding unpins; Undo pins it again (r3 40f5).
        undoHideWasPinned = monitor.isPinned(name)
        monitor.setHidden(true, name: name)
        if selectedName == name {
            closeCard()
            selectedName = nil
        }
        undoHideName = name
        undoTask?.cancel()
        undoTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.undoSeconds))
            guard !Task.isCancelled else { return }
            self?.undoHideName = nil
        }
    }

    func undoHide() {
        guard let name = undoHideName else { return }
        undoTask?.cancel()
        undoHideName = nil
        monitor.setHidden(false, name: name)
        if undoHideWasPinned { monitor.setPinned(true, name: name) }
    }

    func togglePin(_ name: String) {
        monitor.setPinned(!monitor.isPinned(name), name: name)
    }

    /// "Mark as intended" (true) on a row that is set up differently, or
    /// "Unmark as Intended" / Undo (false). Explicit rather than a toggle, so a
    /// double click on "Mark as intended" can never take the mark back.
    func setMarkedAsIntended(_ marked: Bool, name: String) {
        // The monitor ignores a repeat (same marks, or nothing to unmark).
        monitor.setDifferentOnPurpose(marked, name: name)
    }

    /// Pause or Resume, decided from what the row shows. Never gives a
    /// scan-only file its OK: a healthy row with a waiting source used to read
    /// "paused" here, so Pause approved and started the file (r3 f9f2).
    func togglePause(_ name: String) {
        let shownPaused = monitor.groups.first { $0.name == name }?.state == .paused
        monitor.setPaused(!shownPaused, name: name)
    }

    /// "Allow this file": the one way a scan-only file gets her OK; then the
    /// row is checked at once.
    func allowFile(_ name: String) {
        guard monitor.allowScanFiles(forGroup: name) else { return }
        checkAgain(name)
    }

    // MARK: - The server switch (1.14)

    /// A switch on the card was flipped: show what it would change. `source`
    /// nil is the row's "everywhere" button. Nothing is written here.
    func askSwitch(_ name: String, source: GroupSource? = nil, turnOn: Bool) {
        guard monitor.switchesEnabled else { return }
        isComparing = false
        switchError = nil
        switchShowsChange = false
        pendingSwitchIDs = source.map { [$0.configID] }
        pendingSwitch = monitor.switchPlan(groupName: name, configIDs: pendingSwitchIDs, turnOn: turnOn)
    }

    /// "Set up" on the card's filter notice, or "Remove": show what it would
    /// change in the agents that can't hide single tools. Nothing is written here.
    func askFilter(_ name: String, setUp: Bool) {
        guard monitor.switchesEnabled else { return }
        isComparing = false
        switchError = nil
        switchShowsChange = false
        untickedPaths = []
        pendingSwitchIDs = nil
        pendingSwitch = monitor.filterPlan(groupName: name, setUp: setUp)
    }

    /// A tool switch on the card was flipped, or "Hide all" pressed: show
    /// what it would change. Nothing is written here.
    func askToolSwitch(_ name: String, hide: [String] = [], show: [String] = [], configIDs: Set<String>? = nil) {
        guard monitor.switchesEnabled, !(hide.isEmpty && show.isEmpty) else { return }
        isComparing = false
        switchError = nil
        switchShowsChange = false
        untickedPaths = []
        pendingSwitchIDs = configIDs
        pendingSwitch = monitor.toolPlan(groupName: name, configIDs: configIDs, hide: hide, show: show)
    }

    /// Reads which tools each agent hides for `name` (the card opened, or a
    /// write landed).
    func loadHiddenTools(for name: String) {
        hiddenToolsGroup = name
        hiddenTools = monitor.hiddenTools(groupName: name)
        // The rows' "70/100 tools" follow what the card reads (4b6a).
        monitor.refreshHiddenTools()
    }

    /// Per declaration id of `name`: the tools hidden there. Empty until
    /// read for that server, and for agents that can't hide tools.
    func hiddenTools(for name: String) -> [String: Set<String>] {
        hiddenToolsGroup == name ? hiddenTools : [:]
    }

    func cancelSwitch() {
        guard !isApplyingSwitch else { return }
        pendingSwitch = nil
        switchError = nil
        // Closed without writing: the ask stays, she can still say No.
        pendingAskID = nil
    }

    // MARK: - Asks from agents (1.16)

    /// The ask that opened the sheet, for its "Claude Code asked" line.
    var pendingAsk: AgentAsk? {
        pendingAskID.flatMap { asks?.ask(id: $0) }
    }

    /// Yes opens the usual sheet for what the agent asked (nothing is written
    /// until she confirms there); No ends the ask, nothing changes.
    func answerAsk(_ ask: AgentAsk, yes: Bool) {
        guard yes else {
            asks?.answerNo(ask.id)
            return
        }
        switch ask.action {
        case .hideTool: askToolSwitch(ask.server, hide: [ask.tool].compactMap { $0 })
        case .showTool: askToolSwitch(ask.server, show: [ask.tool].compactMap { $0 })
        case .turnOff: askSwitch(ask.server, turnOn: false)
        case .turnOn: askSwitch(ask.server, turnOn: true)
        }
        guard let plan = pendingSwitch else { return }
        if plan.isEmpty, plan.problems.isEmpty, plan.skipped.isEmpty {
            // Already that way: nothing to write, the ask is done.
            pendingSwitch = nil
            asks?.completed(ask.id)
            return
        }
        pendingAskID = ask.id
    }

    /// A notification was clicked: the panel opens on that server's card.
    func showAsk(server: String) {
        guard let group = monitor.groups.first(where: { HealthMonitor.normalizedName($0.name) == HealthMonitor.normalizedName(server) })
        else { return }
        tab = .servers
        selectedName = group.name
        if isPanelOpen, panelWindow?.isVisible == true {
            openCard()
        } else {
            serverToOpen = group.name
        }
    }

    /// The panel came up: open the card a notification asked for.
    func openAskedCard() {
        guard let name = serverToOpen else { return }
        serverToOpen = nil
        tab = .servers
        selectedName = name
        openCard()
    }

    /// She pressed Turn Off / Turn On on the sheet.
    func confirmSwitch() {
        guard let shown = pendingSwitch, !isApplyingSwitch else { return }
        let plan = Self.ticked(shown, unticked: untickedPaths)
        guard !plan.isEmpty else { return }
        isApplyingSwitch = true
        Task {
            let outcome = await monitor.applySwitch(plan)
            isApplyingSwitch = false
            let whenByPath = Dictionary(plan.changes.map { ($0.path, $0.when) }, uniquingKeysWith: { first, _ in first })
            // A tool write: the agent's row says "1 tool hidden" instead (seen in the VM:
            // "Hidden in new sessions" there read like the server was off).
            for source in plan.tools == nil && plan.filter == nil ? monitor.groups.first(where: { $0.name == plan.server })?.sources ?? [] : [] {
                let path = source.agent == AgentRegistry.claudeCodeLabel ? monitor.claudeSettingsPath : source.path
                if outcome.written.contains(path), let when = whenByPath[path] { switchNotes[source.configID] = when }
            }
            if plan.tools != nil || plan.filter != nil { loadHiddenTools(for: plan.server) }
            if let error = outcome.error {
                switchError = Self.switchErrorText(error, plan: plan)
                // What was written is done; the sheet now shows what is left.
                if let setUp = plan.filter {
                    pendingSwitch = monitor.filterPlan(groupName: plan.server, setUp: setUp)
                } else if let tools = plan.tools {
                    pendingSwitch = monitor.toolPlan(groupName: plan.server, configIDs: pendingSwitchIDs,
                                                     hide: tools.hide, show: tools.show)
                } else {
                    pendingSwitch = monitor.switchPlan(groupName: plan.server, configIDs: pendingSwitchIDs, turnOn: plan.turnOn)
                }
            } else {
                pendingSwitch = nil
                if let id = pendingAskID {
                    pendingAskID = nil
                    asks?.completed(id)
                }
            }
        }
    }

    nonisolated static func switchErrorText(_ error: SwitchWriter.WriteError, plan: SwitchPlan) -> String {
        let agent: (String) -> String = { path in plan.changes.first { $0.path == path }?.agents.first ?? "A" }
        switch error {
        case .fileChanged(let path):
            return "\(agent(path))'s file changed while this was open, so it was not written. Look again and confirm."
        case .failed(let path):
            return "\(agent(path))'s file could not be written. Nothing in it changed."
        }
    }

    /// Re-probe one row, with the card's button spinning until it's done.
    func checkAgain(_ name: String) {
        guard !checkingNames.contains(name) else { return }
        checkingNames.insert(name)
        Task {
            await monitor.refresh(groupName: name)
            checkingNames.remove(name)
        }
    }

    /// ⌘C: the error report for a failing row (the menu's Copy Errors), the
    /// masked server details for anything else.
    static func copyText(for group: ServerGroup, servers: [ServerSnapshot] = [], now: Date = Date()) -> String {
        if let errors = MenuText.copyError(for: group) { return errors }
        return ServerReport.detailsText(ServerReport.entry(for: group, servers: servers), now: now)
    }

    // MARK: - Ask an Agent (1.5.3) and Copy All Problems

    /// The "Ask an Agent" prompt for a row; nil when the row is gone or has nothing
    /// to ask about.
    func askAgentText(_ name: String, now: Date = Date()) -> String? {
        guard let group = monitor.groups.first(where: { $0.name == name }),
              ServerReport.canAskAgent(group) else { return nil }
        return ServerReport.askAgentPrompt(
            ServerReport.entry(for: group, servers: monitor.servers),
            mcpockAgents: ServerReport.mcpockAgents(in: monitor.servers),
            now: now
        )
    }

    /// Copies the "Ask an Agent" prompt; false when there was nothing to copy.
    @discardableResult
    func askAgent(_ name: String) -> Bool {
        guard let text = askAgentText(name) else { return false }
        Self.copyToPasteboard(text)
        return true
    }

    /// Copy All Problems (the footer's right-click, 1.13): every server that
    /// needs her, in the report agents read. How many went on the clipboard; 0
    /// copies nothing.
    @discardableResult
    func copyAllProblems(now: Date = Date()) -> Int {
        let status = monitor.statusSnapshot(now: now)
        let count = ErrorExport.failing(status).count
        guard count > 0 else { return 0 }
        Self.copyToPasteboard(ErrorExport.markdown(from: status, now: now))
        return count
    }

    /// Where every copy in the app goes (this is the only write): the clipboard,
    /// except while hosting unit tests. The test host runs on the developer's own
    /// Mac, and a test that copied overwrote what she had just copied herself.
    static let pasteboard: NSPasteboard = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        ? NSPasteboard(name: NSPasteboard.Name("com.mcpock.tests")) : .general

    static func copyToPasteboard(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    // MARK: - Keyboard

    /// Arrow keys, Return, Escape, ⌘F, ⌘R and ⌘C for the panel. A local event monitor
    /// rather than SwiftUI focus: while the search field is open it holds the
    /// keyboard focus (so typing searches), and the monitor answers the navigation
    /// keys before the field sees them. Installed once; it only acts on events
    /// aimed at the panel window.
    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleKey(event) ? nil : event
        }
    }

    private enum KeyCode {
        static let escape: UInt16 = 53
        static let returnKey: UInt16 = 36
        static let enter: UInt16 = 76
        static let down: UInt16 = 125
        static let up: UInt16 = 126
        static let left: UInt16 = 123
        static let right: UInt16 = 124
    }

    /// Escape peels one layer at a time: compare, card, search, then (in the
    /// Glass panel only) the panel itself. False lets it travel on, so the
    /// MenuBarExtra window closes itself. Not private: the tests drive it.
    func handleEscape() -> Bool {
        if pendingSwitch != nil {
            cancelSwitch()
            return true
        }
        if isComparing {
            isComparing = false
            return true
        }
        if isCardOpen {
            closeCard()
            return true
        }
        if isSearchOpen || !query.isEmpty {
            closeSearch()
            return true
        }
        if let requestClose {
            requestClose()
            return true
        }
        return false
    }

    /// True when the event was handled and must not travel further.
    private func handleKey(_ event: NSEvent) -> Bool {
        guard let window = event.window, window === panelWindow || isCardWindow(window) else {
            return false
        }
        let command = event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
        let key = event.charactersIgnoringModifiers?.lowercased()

        if command && key == "f" {
            openSearch()
            return true
        }
        if command && key == "r" {
            // ⌘R (1.10): Check again on the selected row, right after a fix;
            // with nothing selected, the footer's Refresh (every server).
            if let name = selectedGroup?.name {
                checkAgain(name)
            } else if !monitor.isRefreshing {
                monitor.startRefreshAll()
            }
            return true
        }
        if command && key == "c" {
            // A text selection in the search field wins: that's an ordinary copy.
            if let editor = window.firstResponder as? NSTextView, editor.selectedRange().length > 0 {
                return false
            }
            guard let group = selectedGroup else { return false }
            Self.copyToPasteboard(Self.copyText(for: group, servers: monitor.servers))
            return true
        }
        guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else {
            return false
        }

        switch event.keyCode {
        case KeyCode.escape:
            return handleEscape()
        case KeyCode.down, KeyCode.up:
            moveSelection(by: event.keyCode == KeyCode.down ? 1 : -1)
            return true
        case KeyCode.left, KeyCode.right:
            // In the search field they move the text cursor.
            guard tab == .agents, !(window.firstResponder is NSTextView) else { return false }
            return openAgentFromKeyboard(event.keyCode == KeyCode.right)
        case KeyCode.returnKey, KeyCode.enter:
            // With the search open, Return closes and clears it (1.4.1). A row she
            // arrowed to in the results keeps its selection and opens its card:
            // clearing the search only widens the list, so the row stays in it.
            if isSearchOpen {
                closeSearch()
                if selectedName != nil { openCard() }
                return true
            }
            // On an agent row (Agents tab) Return opens or closes that agent.
            if tab == .agents, selectedName == nil {
                if let agent = selectedAgent {
                    let sections = agentSections
                    toggleAgent(agent, in: sections)
                    selectedAgent = agent
                } else {
                    moveSelection(by: 1)
                }
                return true
            }
            if selectedName == nil { moveSelection(by: 1) }
            openCard()
            return true
        default:
            return false
        }
    }

    private func isCardWindow(_ window: NSWindow) -> Bool {
        window === card.window
    }
}

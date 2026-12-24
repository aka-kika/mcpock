import AppKit
import Observation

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
            // The map follows a server picked any other way (a key, an agent's ask).
            if let name = selectedName, mapSelection != .square(MapModel.serverID(name)) {
                mapSelection = .square(MapModel.serverID(name))
            }
            isComparing = false
            cancelSwitch()
            closeCardToolSearch()
        }
    }
    /// True while the detail card shows the selected row.
    var isCardOpen = false {
        didSet { if isCardOpen && !oldValue { cardOpenings += 1 } }
    }
    /// How often the card opened: each opening starts with its folds closed
    /// (Kika, 22 Dec 2026: "to reset go back and open again").
    private(set) var cardOpenings = 0
    /// The card's tools search (22 Dec 2026), opened from the card's footer.
    /// The card never takes the keyboard (the menu bar panel would close), so
    /// the panel's key handler types into it while it is open.
    var cardToolSearchOpen = false
    var cardToolQuery = ""

    func toggleCardToolSearch() {
        cardToolSearchOpen.toggle()
        cardToolQuery = ""
    }

    private func closeCardToolSearch() {
        cardToolSearchOpen = false
        cardToolQuery = ""
    }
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
    /// True between `panelOpened` and `panelClosed`.
    @ObservationIgnored private(set) var isPanelOpen = false
    /// Open, and really on the screen.
    var isPanelShowing: Bool { isPanelOpen && panelWindow?.isVisible == true }
    /// The first launch on this Mac opens the panel once with a line saying
    /// where mcpock lives (r3 ad7a): before, nothing showed and nothing said so.
    var showsWelcome = false
    nonisolated static let welcomeShownKey = "welcomeShown"
    nonisolated static let welcomeText = "mcpock checks the MCP servers your agents use. What needs you is at the "
        + "top of the list, with a dot and a word. Click the row to see why and what to do.\n"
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
        listSort = AppPreferences.loadListSort(from: defaults)
    }

    // MARK: - Derived

    /// The Usage window, as Settings > General saved it.
    var usageWindow: UsageWindow { AppPreferences.loadUsageWindow(from: defaults) }

    /// A server's calls in the Usage window, across its agents' records: the
    /// number on its row and the one the top of the panel adds up. Nil with Usage off, before the first count, or when
    /// none of its agents keeps a record (never a fake 0).
    func serverCalls(_ group: ServerGroup, window: UsageWindow? = nil) -> Int? {
        usageStore?.count(server: group.name,
                          agents: group.sources.map { AgentBadge.agentName(fromLabel: $0.agent) },
                          window: window ?? usageWindow)
    }

    /// The panel has calls to draw, so its strip is there and SERVERS stands
    /// under it: the line a card's facts end on.
    var drawsCallsStrip: Bool {
        let window = usageWindow
        guard window != .off, let store = usageStore else { return false }
        let counted = monitor.visibleGroups.filter { !$0.isOffEverywhere && serverCalls($0, window: window) != nil }
        return store.daily(servers: counted.map(\.name), days: PanelOverview.barDays(window))?.contains { $0 > 0 } ?? false
    }

    /// Every agent and its servers: what the list's model is built from.
    var allAgentSections: [AgentSection] {
        AgentSections.build(groups: monitor.visibleGroups, emptyAgents: monitor.serverlessAgentsOnPanel)
    }

    var selectedGroup: ServerGroup? {
        guard let selectedName else { return nil }
        return monitor.groups.first { $0.name == selectedName }
    }

    func isChecking(_ name: String) -> Bool {
        checkingNames.contains(name)
    }

    // MARK: - Panel lifecycle

    /// The panel window just opened.
    func panelOpened() {
        installKeyMonitor()
        isPanelOpen = true
        // A server an open session lost shows without waiting for the timer (1.12).
        Task { await monitor.refreshSessionDrops() }
        // The account's connectors, when she asked for them and the list is old.
        refreshConnectorsIfDue()
        refreshManagedOnlineIfDue()
        refreshClaudeProjectOff()
        if let selectedName, !listIDs.contains(MapModel.serverID(selectedName)) {
            self.selectedName = nil
        }
        // An ask is on top of the list: the list starts there.
        if !asksOnTop.isEmpty { asksFocusRequest += 1 }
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

    /// The saved list, shown at once after a launch: the app calls it at
    /// launch, so the menu bar's number counts a connector that needs her
    /// before the panel was ever opened.
    func loadSavedConnectors() {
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

    /// The menu bar's number and the widget count what the panel's Needs you lists.
    private func countOtherNeeds() {
        let others = mapModel.otherProblems
        if monitor.otherProblems != others { monitor.otherProblems = others }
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

    /// The search took the open card's row out of the list: the card goes
    /// with it, instead of staying open over a list that no longer shows it
    /// (review 2026-10-30, 462c). A row still listed keeps its card.
    private func dropRowsNoLongerListed() {
        guard let id = currentSquareID, !listIDs.contains(id) else { return }
        closeCard()
        selectedName = nil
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


    // MARK: - The map (redesign, 22 Dec 2026)

    /// What she pressed on the map: its card is open beside the panel. A
    /// server square also selects that server, so its card, the keys and the
    /// switches work as they always did.
    private(set) var mapSelection: MapSelection?


    /// The map as the monitor, the account's connectors and the agents
    /// managed online have it now.
    var mapModel: MapModel {
        let online = managedOnline.map { agent in
            MapModel.OnlineInput(agent: agent, servers: managedOnlineServers(for: agent), checks: managedOnlineChecks)
        }
        return MapModel.build(groups: monitor.visibleGroups, sections: allAgentSections,
                              connectors: includesConnectors ? connectors : [], online: online)
    }

    /// The visible servers by name, as the list and its search look them up.
    var groupsByName: [String: ServerGroup] {
        Dictionary(monitor.visibleGroups.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// The Hidden fold at the end of the list is open.
    var showsHidden = false {
        didSet { if showsHidden != oldValue { dropRowsNoLongerListed() } }
    }

    /// What the list goes by, kept between launches (Kika, 22 Dec 2026).
    var listSort: ListSort = .name {
        didSet { if listSort != oldValue { AppPreferences.saveListSort(listSort, to: defaults) } }
    }

    /// The list's order as it is drawn and as the arrow keys walk it. With
    /// Usage off there is nothing to count, so it goes by name.
    func listOrder(_ model: MapModel, groups: [String: ServerGroup]) -> (needs: [PanelEntry], rest: [PanelEntry], off: [PanelEntry]) {
        let window = usageWindow
        return PanelEntry.order(model, groups: groups, pinned: monitor.isPinned,
                                calls: listSort == .calls && window != .off ? { self.serverCalls($0, window: window) } : nil)
    }

    /// The list's rows in on-screen order, as row ids, with the search the
    /// list has: what needs her, the rest, the turned-off ones while their
    /// fold is open, the hidden ones while theirs is. For the arrow keys, and
    /// to know when a search took the open card's row away.
    var listIDs: [String] {
        let model = mapModel
        let groups = groupsByName
        let order = listOrder(model, groups: groups)
        let matches = Self.searchMatches(model, groups: groups, query: query)
        let keep: (PanelEntry) -> Bool = { matches?.contains($0.id) ?? true }
        let off = showsTurnedOff || matches != nil ? order.off : []
        let shown = (order.needs + order.rest + off).filter(keep).map(\.id)
        let hidden = showsHidden || matches != nil ? Self.hiddenListed(monitor.hiddenGroups, query: query).map { MapModel.serverID($0.name) } : []
        return shown + hidden
    }

    /// The hidden servers the Hidden fold lists: by name, the search kept.
    nonisolated static func hiddenListed(_ groups: [ServerGroup], query: String) -> [ServerGroup] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return groups
            .filter { needle.isEmpty || $0.name.localizedStandardContains(needle) || PanelSections.matches($0, query: needle) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// What the search keeps: rows whose name, agents or tools match, an
    /// agent by the name the panel shows ("Claude Code", "ChatGPT") as well
    /// as its label. Nil with no search. Pure.
    nonisolated static func searchMatches(_ model: MapModel, groups: [String: ServerGroup], query: String) -> Set<String>? {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return nil }
        var squares = Set<String>()
        for square in model.squares.values {
            let hit = square.name.localizedStandardContains(needle)
                || (groups[square.name].map { PanelSections.matches($0, query: needle) } ?? false)
            if hit { squares.insert(square.id) }
        }
        for agent in model.agents where agent.name.localizedStandardContains(needle) {
            squares.formUnion(agent.squares)
        }
        return squares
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
        closeCardToolSearch()
        if mapSelection != nil { mapSelection = nil }
        isComparing = false
        cancelSwitch()
        card.hide()
    }

    /// Arrow keys: the next row of the list opens its card (the open card is
    /// the selection). With nothing open, either key lands on the first row.
    func moveSelection(by delta: Int) {
        guard let next = Self.nextSelection(in: listIDs, from: currentSquareID, by: delta) else { return }
        show(square: next)
    }

    /// The row the keys are on: the open card's, or the server picked last.
    var currentSquareID: String? {
        if case .square(let id)? = mapSelection { return id }
        return selectedName.map(MapModel.serverID)
    }

    /// Opens one row's card, by its id in the list.
    func show(square id: String) {
        if mapSelection != .square(id) { mapSelection = .square(id) }
        selectedName = id.hasPrefix("s:") ? String(id.dropFirst(2)) : nil
        openCard()
    }

    /// The row the arrow keys land on: one step along the list, stopping at either
    /// end (no wrap, like a menu). A selection that is no longer in the list, or
    /// none at all, lands on the first row. Pure.
    nonisolated static func nextSelection<Item: Equatable>(in names: [Item], from current: Item?, by delta: Int) -> Item? {
        guard !names.isEmpty else { return nil }
        guard let current, let index = names.firstIndex(of: current) else { return names[0] }
        return names[min(max(index + delta, 0), names.count - 1)]
    }

    /// The row's actions, for both tabs' rows and their right-click menus.
    func rowActions(for name: String) -> ServerRowActions {
        ServerRowActions(
            select: { [weak self] in self?.rowClicked(name) },
            checkAgain: { [weak self] in self?.checkAgain(name) },
            hide: { [weak self] in self?.hide(name) },
            unhide: { [weak self] in self?.unhide(name) },
            togglePause: { [weak self] in self?.togglePause(name) },
            allowFile: { [weak self] in self?.allowFile(name) },
            togglePin: { [weak self] in self?.togglePin(name) },
            setIntended: { [weak self] marked in self?.setMarkedAsIntended(marked, name: name) },
            askAgent: { [weak self] in self?.askAgent(name) ?? false }
        )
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

    /// "Show in the list" on a hidden server (22 Dec 2026): back where it was.
    func unhide(_ name: String) {
        monitor.setHidden(false, name: name)
        if undoHideName == name {
            undoTask?.cancel()
            undoHideName = nil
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

    /// The asks on top of the list, before every server (25 Dec 2026). Not
    /// while she searches, when she looks for a server; and not in demo mode,
    /// where no switch works.
    var asksOnTop: [AgentAsk] {
        guard monitor.switchesEnabled, query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        return asks?.waiting ?? []
    }

    /// How many agents wait for her answer: the panel's top line says it.
    var agentsAsking: Int {
        guard monitor.switchesEnabled else { return 0 }
        return Set((asks?.waiting ?? []).map(\.agent)).count
    }

    /// Bumped to bring the asks into view.
    private(set) var asksFocusRequest = 0

    /// She pressed "1 agent asks you": a search gives way to what is asked.
    func showAsks() {
        closeSearch()
        asksFocusRequest += 1
    }

    /// Set when an ask opened a card, so the list doesn't move to that
    /// server's row and take the ask out of sight.
    @ObservationIgnored private var listKeepsPlace = false

    /// The list asks once per new selection.
    func takeListKeepsPlace() -> Bool {
        defer { listKeepsPlace = false }
        return listKeepsPlace
    }

    /// Opens an asked server's card beside the ask; a hidden server's too.
    private func openCardForAsk(_ name: String) {
        let id = MapModel.serverID(name)
        listKeepsPlace = mapSelection != .square(id)
        show(square: id)
    }

    private func group(asked server: String) -> ServerGroup? {
        let key = HealthMonitor.normalizedName(server)
        return monitor.groups.first { HealthMonitor.normalizedName($0.name) == key }
    }

    /// Yes or No on top of the panel. The usual sheet shows on the server's
    /// card, so Yes opens that first.
    func answerAskOnTop(_ ask: AgentAsk, yes: Bool) {
        guard !isApplyingSwitch else { return }
        if yes, let group = group(asked: ask.server) { openCardForAsk(group.name) }
        answerAsk(ask, yes: yes)
    }

    /// The ask that opened the sheet, for its "Claude Code asked" line.
    var pendingAsk: AgentAsk? {
        pendingAskID.flatMap { asks?.ask(id: $0) }
    }

    /// Yes opens the usual sheet for what the agent asked (nothing is written
    /// until she confirms there); No ends the ask, nothing changes.
    func answerAsk(_ ask: AgentAsk, yes: Bool) {
        // Another ask's sheet is being written: this one's turn comes after,
        // or that write would count as this one's Yes.
        guard !isApplyingSwitch else { return }
        guard yes else {
            // Its sheet can be open beside the panel: No closes it too.
            if pendingAskID == ask.id { cancelSwitch() }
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
        guard let group = group(asked: server) else { return }
        if isPanelShowing {
            closeSearch()
            openCardForAsk(group.name)
        } else {
            selectedName = group.name
            serverToOpen = group.name
        }
    }

    /// The panel came up: open the card a notification asked for.
    func openAskedCard() {
        guard let name = serverToOpen else { return }
        serverToOpen = nil
        openCardForAsk(name)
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
        static let delete: UInt16 = 51
        static let returnKey: UInt16 = 36
        static let enter: UInt16 = 76
        static let down: UInt16 = 125
        static let up: UInt16 = 126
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
        if cardToolSearchOpen {
            closeCardToolSearch()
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
            if isCardOpen, let name = selectedGroup?.name {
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
            guard isCardOpen, let group = selectedGroup else { return false }
            Self.copyToPasteboard(Self.copyText(for: group, servers: monitor.servers))
            return true
        }
        guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else {
            return false
        }

        // The card's tools search is open and the panel's own field is not
        // being typed in: letters and Delete go to the card's search.
        if cardToolSearchOpen, isCardOpen, !(window.firstResponder is NSTextView), event.keyCode != KeyCode.escape {
            if event.keyCode == KeyCode.delete {
                if !cardToolQuery.isEmpty { cardToolQuery.removeLast() }
                return true
            }
            // Return keeps the search and its card as they are.
            if event.keyCode == KeyCode.returnKey || event.keyCode == KeyCode.enter { return true }
            if let typed = Self.typedText(event.characters) {
                cardToolQuery += typed
                return true
            }
        }

        switch event.keyCode {
        case KeyCode.escape:
            return handleEscape()
        case KeyCode.down, KeyCode.up:
            moveSelection(by: event.keyCode == KeyCode.down ? 1 : -1)
            return true
        case KeyCode.returnKey, KeyCode.enter:
            // With the search open, Return closes and clears it (1.4.1). A row she
            // arrowed to in the results keeps its card: clearing the search only
            // widens the list, so the row stays in it.
            if isSearchOpen {
                let id = currentSquareID
                closeSearch()
                if let id { show(square: id) }
                return true
            }
            // Return opens the row the keys are on, or closes its open card.
            if isCardOpen {
                closeCard()
            } else if let id = currentSquareID ?? listIDs.first {
                show(square: id)
            }
            return true
        default:
            return false
        }
    }

    /// Printable text from a key press: nil for arrows, Return, Tab and the
    /// like (their characters are control or function-key codes). Pure.
    nonisolated static func typedText(_ characters: String?) -> String? {
        guard let characters, !characters.isEmpty,
              characters.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && !(0xF700...0xF8FF).contains($0.value) })
        else { return nil }
        return characters
    }

    private func isCardWindow(_ window: NSWindow) -> Bool {
        window === card.window
    }
}

import Foundation

/// One server as one agent sees it: that agent's own declarations decide the
/// state, so a server broken only in Cursor doesn't show broken under Claude Code.
struct AgentServer: Identifiable, Hashable, Sendable {
    let name: String
    let state: HealthState
    /// The short line under a problem server ("Could not start: command not
    /// found", "Grok has a different setup"); nil when it's fine.
    let note: String?
    /// Rank inside the agent's problems (broken, slow, differs), as in
    /// the panel's Needs you. nil when the server doesn't need you.
    let rank: Int?
    /// The mark when it differs from `state`: the calm dash for a server mcpock
    /// could not check (a `${VAR}` to fill, r3 b964).
    var mark: HealthState? = nil

    var id: String { name }
    var needsYou: Bool { rank != nil }
}

/// One agent in the Agents tab: its config file(s) and every server it declares.
struct AgentSection: Identifiable, Hashable, Sendable {
    /// The source label (`ServerSource.label`): "Code", "Cursor", "Hermes · scribe".
    let agent: String
    /// Config files behind it, in discovery order (usually one).
    let paths: [String]
    /// Problems first (by rank, then name), then the rest by name.
    let servers: [AgentServer]
    /// What the open agent lists (round 5): every server with the attention
    /// toggle off, only its problems with it on. The counts, the health bar and
    /// the wording always describe all of `servers`.
    let listed: [AgentServer]

    init(agent: String, paths: [String], servers: [AgentServer], listed: [AgentServer]? = nil) {
        self.agent = agent
        self.paths = paths
        self.servers = servers
        self.listed = listed ?? servers
    }

    var id: String { agent }
    var displayName: String { AgentBadge.displayLabel(agent) }
    var problems: [AgentServer] { servers.filter(\.needsYou) }
    var brokenCount: Int { servers.filter { $0.state == .broken }.count }
    /// Not checked yet (right after launch). Neither a problem nor fine.
    var checkingCount: Int { servers.filter { $0.state == .unknown }.count }
    /// Paused, by her or waiting for a scan-only file's OK: not checked, so
    /// never "answers normally" (review 2026-10-20, 5ae6).
    var pausedCount: Int { servers.filter { $0.state == .paused }.count }
    /// Waiting for a closed app, or not checked for a `${VAR}`: calm, but not
    /// "answers normally" either.
    var waitingCount: Int { servers.filter { $0.state == .needsApp || ($0.mark == .needsApp && !$0.needsYou) }.count }
    /// Switched off in this agent (1.14): her choice, not checked, never "fine".
    var offCount: Int { servers.filter { $0.state == .off }.count }
    var fineCount: Int { servers.count - problems.count - checkingCount - pausedCount - waitingCount - offCount }
    /// An installed agent with no servers (1.12.1, Grok Bot): the line that
    /// stands in for them. nil while it has any.
    var emptyLine: String? {
        servers.isEmpty ? AgentRegistry.listedWhenEmpty[AgentBadge.agentName(fromLabel: agent)] : nil
    }
}

/// Builds the Agents tab (v1.5 spec, Phase 4) from the same `ServerGroup`s as the
/// Servers tab: every source label is an agent. Pure, so `AgentSectionsTests`
/// covers grouping, per-agent state and the sort.
enum AgentSections {
    /// The mark before an agent's value (premium look, 22 Nov): the diamond
    /// when one of its servers is broken, the ring when one needs her
    /// otherwise, nothing while all is calm.
    static func mark(for section: AgentSection) -> HealthState? {
        if section.brokenCount > 0 { return .broken }
        return section.problems.isEmpty ? nil : .degraded
    }

    /// Agents sorted by what needs you: most problems first, then by name; aka
    /// always last (round 6).
    /// `query` keeps an agent whose name matches, or that declares a server whose
    /// name, source labels or tools match (the panel's search, `PanelSections.matches`).
    /// `filter` is the footer's attention toggle, shared with the Servers tab
    /// (round 5): `.all` keeps every agent and lists all its servers, problems
    /// first; `.problems` lists only the problems of agents that have one, but
    /// keeps agents with nothing wrong too, sorted after them, so the tab is
    /// never left looking half empty (2026-09-25). `isDimmed` tells the
    /// view which sections those are.
    /// `emptyAgents`: installed agents listed even with no servers (1.12.1,
    /// `HealthMonitor.installedEmptyAgents`); one that has servers is listed as usual.
    static func build(groups: [ServerGroup], query: String = "", filter: PanelFilter = .all,
                      emptyAgents: [String] = []) -> [AgentSection] {
        var order: [String] = []
        var paths: [String: [String]] = [:]
        var servers: [String: [AgentServer]] = [:]
        var matched: [String: Bool] = [:]

        for group in groups {
            let byAgent = Dictionary(grouping: group.sources, by: \.agent)
            let groupMatches = PanelSections.matches(group, query: query)
            for source in group.sources {
                let agent = source.agent
                if paths[agent] == nil {
                    order.append(agent)
                    paths[agent] = []
                    servers[agent] = []
                }
                if !source.path.isEmpty && !(paths[agent] ?? []).contains(source.path) {
                    paths[agent, default: []].append(source.path)
                }
                if groupMatches { matched[agent] = true }
            }
            for (agent, own) in byAgent {
                servers[agent, default: []].append(server(group, agent: agent, sources: own))
            }
        }
        let named = Set(order.map(AgentBadge.agentName(fromLabel:)))
        for agent in emptyAgents where !named.contains(agent) {
            order.append(agent)
            paths[agent] = []
            servers[agent] = []
        }

        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return order
            .filter { agent in
                needle.isEmpty
                    || matched[agent] == true
                    || agent.localizedStandardContains(needle)
                    || AgentBadge.displayLabel(agent).localizedStandardContains(needle)
            }
            .map { agent in
                let all = sortServers(servers[agent] ?? [])
                return AgentSection(
                    agent: agent,
                    paths: paths[agent] ?? [],
                    servers: all,
                    listed: filter == .problems ? all.filter(\.needsYou) : all
                )
            }
            .sorted { a, b in
                // aka is a desktop agent app: always at the bottom (round 6).
                let (lastA, lastB) = (isAlwaysLast(a.agent), isAlwaysLast(b.agent))
                if lastA != lastB { return lastB }
                if a.problems.count != b.problems.count { return a.problems.count > b.problems.count }
                return a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending
            }
    }

    /// True when one of this agent's own declarations is named by the row's
    /// differs notes. aka is never compared (round 6), so it is never named.
    static func isOddOneOut(_ group: ServerGroup, sources: [GroupSource]) -> Bool {
        guard group.isDiffering else { return false }
        let odd = Set(group.differs.map(\.label))
        return sources.contains { odd.contains($0.label) && Differs.isCompared(agent: $0.agent) }
    }

    /// The worst problem rank across the agents (0 broken, 1 slow or sign-in,
    /// 2 set up differently), or nil when no agent needs you. Tints the
    /// attention toggle on the Agents tab.
    static func worstRank(_ sections: [AgentSection]) -> Int? {
        sections.flatMap(\.servers).compactMap(\.rank).min()
    }

    /// Agents listed after every other one, whatever their problem count.
    static func isAlwaysLast(_ agent: String) -> Bool {
        agent == AkaSource.label
    }

    /// True when the attention toggle is on and this agent has nothing wrong:
    /// it stays in the list (below the agents that need you) but the view
    /// dims it, so the tab is never left looking half empty (2026-09-25).
    static func isDimmed(_ section: AgentSection, filter: PanelFilter) -> Bool {
        filter == .problems && section.problems.isEmpty
    }

    /// The server as `agent` declares it. 1.5.3 ("Claude Code shows 2
    /// need you although all its servers are fine"): a server is this agent's
    /// problem only when (a) the agent's OWN declaration is broken, slow or
    /// needs sign-in, or (b) the server is set up differently AND this agent is
    /// an odd one out named by the differs notes (with no majority `Differs`
    /// names every compared source, so they all count). An agent in the
    /// majority sees a fine row; a row marked as intended never counts (its
    /// `differs` is empty).
    static func server(_ group: ServerGroup, agent: String, sources: [GroupSource]) -> AgentServer {
        let state = HealthMonitor.aggregateState(sources.map(\.state))
        let differs = state != .paused && state != .selfManaged && state != .off
            && isOddOneOut(group, sources: sources)
        let rank: Int?
        let note: String?
        var mark: HealthState?
        switch state {
        case .broken, .degraded:
            let reason = sources.first { $0.state == state && $0.failureReason != nil }?.failureReason
            note = reason.map { ShortReason.from($0, state: state) } ?? (state == .broken ? "Broken" : "Slow")
            // Not checked (a ${VAR} to fill) is calm, as on the Servers tab (r3 b964).
            let notChecked = state == .degraded && (reason?.hasPrefix(ConfigVariables.reasonPrefix) == true
                || reason?.hasPrefix(HealthMonitor.agentSignInPrefix) == true)
            rank = notChecked ? nil : state == .broken ? 0 : 1
            if notChecked { mark = .needsApp }
        case .healthy:
            // Only Claude Code's own row: its sessions are the ones that lost it (1.12).
            let lost = group.droppedInSession && AgentBadge.agentName(fromLabel: agent) == AgentRegistry.claudeCodeLabel
            rank = differs || lost ? 2 : nil
            note = lost ? ShortReason.sessionDropLine(group.sessionDrops)
                : differs ? CardText.differsLine(for: group, agent: agent)
                // Its tool list changed; this agent has it only for a folder: which one (18 Dec).
                : ShortReason.joined(group.toolChange?.shortLine, ShortReason.folderNote(for: sources))
        // Not checked yet is not a problem (same rule as the Servers tab's Needs
        // you): right after launch every agent would otherwise read "19 need you".
        case .paused:
            rank = nil
            let waits = sources.contains(where: \.awaitingFileOK)
                && !sources.contains { $0.state == .paused && !$0.awaitingFileOK }
            note = waits ? ShortReason.waitingNote : nil
        case .unknown:
            rank = nil
            note = ShortReason.folderNote(for: sources)
        case .selfManaged:
            rank = nil
            note = AgentRegistry.cloudHost(forAgents: [agent]).map { "Runs in \($0)" }
        case .needsApp:
            rank = nil
            note = group.needsAppName.map { "Needs \($0) open" }
        case .off:
            rank = nil
            note = ShortReason.joined(ShortReason.offWord, ShortReason.folderNote(for: sources))
        }
        return AgentServer(name: group.name, state: state, note: note, rank: rank, mark: mark)
    }

    private static func sortServers(_ servers: [AgentServer]) -> [AgentServer] {
        servers.sorted { a, b in
            let (ra, rb) = (a.rank ?? .max, b.rank ?? .max)
            if ra != rb { return ra < rb }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    /// The footer on the Agents tab (round 2; two numbers since 1.13): "13
    /// agents · 3 need you · 2 not checked", "13 agents, all fine"; "Checking…"
    /// while a check runs. Not checked: nothing wrong, but a server mcpock has
    /// no answer for. An agent listed with no servers (aka asking for access)
    /// has none to count.
    static func compactSummary(_ sections: [AgentSection], checking: Bool = false) -> String {
        if checking { return "Checking\u{2026}" }
        guard !sections.isEmpty else { return "No agents found" }
        let count = sections.count
        let needing = sections.filter { !$0.problems.isEmpty }.count
        let notChecked = sections.filter { $0.problems.isEmpty && hasUncheckedServers($0) }.count
        return PanelText.twoNumbers("\(count) agent\(count == 1 ? "" : "s")", needs: needing, notChecked: notChecked)
    }

    /// `AgentServer` keeps a calm `mark` for a `${VAR}` or a sign-in the agent holds.
    private static func hasUncheckedServers(_ section: AgentSection) -> Bool {
        section.servers.contains {
            [.unknown, .paused, .selfManaged, .needsApp].contains($0.state) || $0.mark == .needsApp
        }
    }

    /// "3 need you", "1 needs you", "Checking…" (nothing wrong so far, but not
    /// every server answered yet), "1 not checked" and the like, or "" when
    /// nothing needs saying (the row's "21/29" carries on and off).
    static func problemText(_ section: AgentSection) -> String {
        let count = section.problems.count
        if count == 0 {
            if section.emptyLine != nil { return AgentRegistry.emptyStatus(for: AgentBadge.agentName(fromLabel: section.agent)) }
            if section.checkingCount > 0 { return "Checking\u{2026}" }
            // Only waiting for its closed app (or a ${VAR}): say so calmly
            // instead of "All fine" (open loop from 2026-10-16).
            if section.fineCount == 0 && section.waitingCount > 0,
               let note = section.servers.first(where: { $0.state == .needsApp })?.note {
                return note
            }
            // Seen in the VM: Cursor read "All fine" beside a Not checked server.
            let notChecked = section.servers.filter { $0.mark == .needsApp && $0.state != .needsApp }.count
            if notChecked > 0 { return "\(notChecked) not checked" }
            if section.fineCount == 0 && section.pausedCount > 0 {
                let waiting = section.servers.allSatisfy { $0.state != .paused || $0.note == ShortReason.waitingNote }
                return waiting ? "Waiting for your OK" : "Paused"
            }
            // Never checked by mcpock, so never "All fine" (seen in the VM, 1.12).
            if unchecked(section) {
                return AgentRegistry.cloudHost(forAgents: [section.agent]).map { "In \($0)" } ?? "Runs inside its app"
            }
            // Not "All fine" beside a server mcpock isn't checking (review 2026-10-30, a965).
            if section.pausedCount > 0 { return "\(section.pausedCount) paused" }
            if section.waitingCount > 0 { return "\(section.waitingCount) waiting" }
            // "8 off" and "All fine" went with the numbers (12 Nov, Kika's
            // pick): the row's "21/29" says how many are on.
            return ""
        }
        return "\(count) \(count == 1 ? "needs" : "need") you"
    }

    /// An agent's calls across its servers in `window` (12 Nov), for its
    /// row's "21/29 · 3.1k". Nil when the agent keeps no usage record (Goose,
    /// Claude Desktop, ...), never a fake 0. A profile's own calls are filed
    /// under its full label ("Hermes · scribe"); a project-scoped Claude Code
    /// row counts under the agent, as on its server rows.
    ///
    /// Only the servers that are on there, the "21" of "21/29": the Calls
    /// number on top counts the same way (`PanelOverview`), and the two said
    /// different things for one agent (second look 12 Dec, Muse 5). A server
    /// that is off keeps its own number on its own row.
    @MainActor
    static func calls(for section: AgentSection, store: UsageStore, window: UsageWindow, now: Date = Date()) -> Int? {
        let on = section.servers.filter { $0.state != .off }
        guard !on.isEmpty else { return nil }
        let agent = AgentBadge.agentName(fromLabel: section.agent)
        let recordedAs = section.agent.contains(" \u{00B7} ") ? section.agent : nil
        var total = 0
        for server in on {
            guard let calls = store.count(agent: agent, server: server.name, window: window,
                                          recordedAs: recordedAs, now: now) else { return nil }
            total += calls
        }
        return total
    }

    /// Every server runs inside its app or in the cloud: none was checked.
    static func unchecked(_ section: AgentSection) -> Bool {
        !section.servers.isEmpty && section.servers.allSatisfy { $0.state == .selfManaged }
    }

    /// "+N more / Show less" for an open agent's server list: only
    /// the first `limit` show by default, but a server that needs attention
    /// is never folded away, however many there are — fine servers fill
    /// whatever's left up to `limit`, in `AgentSection.servers`'s own order
    /// (problems by rank, then everyone by name), so a fold never reorders
    /// anything. With the attention filter on, `section.listed` already holds
    /// only problems, so this degenerates to "show everything, nothing
    /// folded" on its own — no special case needed.
    enum ServerFold {
        static let limit = 5

        /// The rows to show, and how many are folded away. `expanded` (or
        /// `limit` or fewer servers, so nothing to fold) shows everything.
        static func shown(
            _ servers: [AgentServer], expanded: Bool, limit: Int = Self.limit
        ) -> (rows: [AgentServer], hiddenCount: Int) {
            guard !expanded, servers.count > limit else { return (servers, 0) }
            let problemCount = servers.filter(\.needsYou).count
            let fineSlots = max(limit - problemCount, 0)
            var rows: [AgentServer] = []
            var fineShown = 0
            for server in servers {
                if server.needsYou {
                    rows.append(server)
                } else if fineShown < fineSlots {
                    rows.append(server)
                    fineShown += 1
                }
            }
            return (rows, servers.count - rows.count)
        }

        /// The tooltip and accessibility label of "+N more": "Show 3 more".
        static func showMoreHelp(folded: Int) -> String {
            "Show \(folded) more"
        }
    }

    /// Under the listed problems while the attention toggle is on (with it off
    /// every server is listed, so there is nothing to sum up): "16 more, all
    /// fine"; with no problems, "All 19
    /// servers answer normally". Servers not checked yet are named as such.
    static func restText(_ section: AgentSection) -> String {
        let rest = section.fineCount
        let checking = section.checkingCount
        let paused = section.pausedCount
        let waiting = section.waitingCount
        let pausedPart = (paused > 0 ? ", \(paused) paused" : "") + (waiting > 0 ? ", \(waiting) waiting" : "")
            + (section.offCount > 0 ? ", \(section.offCount) off" : "")
        if checking > 0 {
            let more = section.problems.isEmpty ? "" : "\(rest + checking + paused + waiting) more, "
            return more + "\(checking) not checked yet" + pausedPart
        }
        if section.problems.isEmpty {
            if unchecked(section) {
                let n = section.servers.count
                let place = AgentRegistry.cloudHost(forAgents: [section.agent]).map { "in \($0)" } ?? "inside its app"
                return n == 1 ? "Its only server runs \(place), so mcpock doesn't check it"
                    : "All \(n) servers run \(place), so mcpock doesn't check them"
            }
            if rest == 0, paused == 0, waiting > 0 {
                return waiting == 1 ? "Its only server is waiting" : "All \(waiting) servers are waiting"
            }
            if rest == 0, paused > 0 {
                return paused == 1 ? "Its only server is paused" : "All \(paused) servers are paused"
            }
            if rest == 0, section.offCount > 0, paused + waiting == 0 {
                return section.offCount == 1 ? "Its only server is turned off" : "All \(section.offCount) servers are turned off"
            }
            if paused + waiting + section.offCount > 0 { return "\(rest) \(rest == 1 ? "answers" : "answer") normally" + pausedPart }
            return rest == 1 ? "Its only server answers normally" : "All \(rest) servers answer normally"
        }
        if rest == 0 {
            if waiting > 0 { return "\(paused + waiting) more" + pausedPart }
            return paused > 0 ? "\(paused) more, paused" : "Nothing else here"
        }
        return "\(rest) more, all fine" + pausedPart
    }
}

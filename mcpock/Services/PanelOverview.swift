import Foundation

/// The three numbers at the top of the panel (premium look, 22 Nov; the
/// polish round, 1.19, Kika's pick): Servers, Tools on (of all) and Calls in
/// the Usage window. What needs her is no number any more: a line of its own
/// that is there only when something does. Pure, so `PremiumLookTests` covers
/// the counting and the wording.
struct PanelOverview: Equatable, Sendable {
    /// Visible servers that are on in at least one agent.
    var inUse: Int
    /// Agents that declare any server.
    var agents: Int
    /// Tools hidden across those servers (hidden by every agent that can hide).
    var toolsOff: Int
    /// Every tool of those servers, hidden or not: the tile reads "149/388"
    /// (Kika, 22 Nov: "show how many of how many").
    var toolsTotal: Int = 0
    /// How many servers have a hidden tool.
    var toolsOffServers: Int
    /// Rows in Needs you.
    var needYou: Int
    /// Something is broken: the number takes the broken tone, else the amber one.
    var hasBroken: Bool
    /// "1 broken · 2 sign-in": at most two kinds, then "1 broken · 3 need you".
    var needLine: String
    /// A check runs and rows still wait for their first answer.
    var checkingLine: String?
    /// Calls across the listed servers in the Usage window: the sum of the
    /// rows' own numbers. Nil with Usage off or nothing counted yet.
    var calls: Int? = nil
    /// The Usage window those calls are in.
    var window: UsageWindow = .off
    /// No server needs her, and `needYou` counts the account's connectors
    /// instead: the line names connectors, never servers (review 12 Dec, A3).
    var needsAreConnectors = false
    /// Servers in use that do not need her: the thin bar under Servers (1.21).
    var fine: Int = 0
    /// Calls per day in the Usage window (the last 30 days for all time),
    /// oldest first: the thin bars under Calls. Empty with no count.
    var callsPerDay: [Int] = []

    /// How many days the thin bars under Calls show.
    static func barDays(_ window: UsageWindow) -> Int { window.days ?? 30 }

    static func build(
        groups: [ServerGroup],
        agentCount: Int,
        hiddenTools: (ServerGroup) -> Int,
        checking: Bool = false,
        connectors: [ClaudeConnector] = [],
        window: UsageWindow = .off,
        calls: (ServerGroup) -> Int? = { _ in nil },
        daily: ([ServerGroup], Int) -> [Int]? = { _, _ in nil }
    ) -> PanelOverview {
        let on = groups.filter { !$0.isOffEverywhere }
        let hidden = on.map(hiddenTools).filter { $0 > 0 }
        let needs = groups.filter(PanelSections.needsYou)

        var checkingLine: String?
        if checking {
            let done = groups.filter { $0.state != .unknown }.count
            checkingLine = done < groups.count ? "Checking \(done) of \(groups.count)" : "Checking\u{2026}"
        }

        // The sum of what the rows of the servers in use show, the same set
        // the two numbers beside it count (review 12 Dec, A2: a server turned
        // off everywhere added its old calls here only). Nil when no row has
        // a count (never a 0 made of nothing).
        let countedServers = window == .off ? [] : on.filter { calls($0) != nil }
        let counted = countedServers.compactMap(calls)

        return PanelOverview(
            inUse: on.count,
            agents: agentCount,
            toolsOff: hidden.reduce(0, +),
            toolsTotal: on.reduce(0) { $0 + $1.tools.count },
            toolsOffServers: hidden.count,
            // The number is the servers that need her: the same count as the
            // Needs you section, the menu bar icon and the widgets. Only when
            // no server does, the account's connectors with a problem stand
            // here instead (review 22 Nov), so a failing one never sits under
            // "All fine".
            needYou: needs.isEmpty ? connectors.filter(\.needsYou).count : needs.count,
            hasBroken: needs.isEmpty ? connectors.contains { $0.state == .failing } : needs.contains { $0.state == .broken },
            needLine: needs.isEmpty ? connectorLine(connectors) : needLine(needs),
            checkingLine: checkingLine,
            calls: counted.isEmpty ? nil : counted.reduce(0, +),
            window: window,
            needsAreConnectors: needs.isEmpty && connectors.contains(where: \.needsYou),
            fine: on.filter { !PanelSections.needsYou($0) }.count,
            callsPerDay: countedServers.isEmpty ? [] : daily(countedServers, barDays(window)) ?? []
        )
    }

    /// The grey end of "2 connectors need you": what is wrong with them, in
    /// the Claude account section's own words ("1 not answering · 1 sign-in").
    /// The title already says they are connectors (review 12 Dec, A3).
    static func connectorLine(_ connectors: [ClaudeConnector]) -> String {
        let failing = connectors.filter { $0.state == .failing }.count
        let signIn = connectors.filter { $0.state == .needsSignIn }.count
        return [failing > 0 ? "\(failing) not answering" : nil, signIn > 0 ? "\(signIn) sign-in" : nil]
            .compactMap { $0 }.joined(separator: " \u{00B7} ")
    }

    /// One word per row, in the footer tooltip's order.
    static func needLine(_ needs: [ServerGroup], connectors: Int = 0) -> String {
        var kinds: [(count: Int, word: String)] = []
        func add(_ count: Int, _ word: String) { if count > 0 { kinds.append((count, word)) } }
        let degraded = needs.filter { $0.state == .degraded }
        let signIn = degraded.filter(\.needsSignIn).count
        let badConfig = degraded.filter { !$0.needsSignIn && $0.incompleteConfig }.count
        add(needs.filter { $0.state == .broken }.count, "broken")
        add(signIn, "sign-in")
        add(degraded.count - signIn - badConfig, "slow")
        add(badConfig, "bad config")
        let healthy = needs.filter { $0.state == .healthy }
        let lost = healthy.filter(\.droppedInSession).count
        add(healthy.count - lost, "set up differently")
        add(lost, "lost in a session")
        add(connectors, connectors == 1 ? "connector" : "connectors")

        guard kinds.count > 2 else {
            return kinds.map { "\($0.count) \($0.word)" }.joined(separator: " \u{00B7} ")
        }
        let rest = kinds.dropFirst().reduce(0) { $0 + $1.count }
        return "\(kinds[0].count) \(kinds[0].word) \u{00B7} \(restText(rest))"
    }

    /// The need-you line's last part, for every kind past the first when
    /// there are more than two: "3 need you", "1 needs you" (Kika's words,
    /// 12 Dec; "3 more" read as three more broken ones). The one place to
    /// change this wording.
    static func restText(_ count: Int) -> String {
        count == 1 ? "1 needs you" : "\(count) need you"
    }

    var inUseLine: String {
        agents == 1 ? "in 1 agent" : "in \(agents) agents"
    }

    var toolsOffLine: String {
        guard toolsOff > 0 else { return "all tools on" }
        return toolsOffServers == 1 ? "in 1 server" : "in \(toolsOffServers) servers"
    }

    /// "/388" beside the middle tile's number; nil before any server listed its tools.
    var toolsTotalText: String? {
        toolsTotal > 0 ? "/\(toolsTotal)" : nil
    }

    /// The middle tile for VoiceOver: "149 of 388".
    var toolsOffSpoken: String {
        toolsTotal > 0 ? "\(toolsOff) of \(toolsTotal)" : "\(toolsOff)"
    }

    /// The third tile's grey line: how far the check is, else what kind of
    /// problems, else "all fine" under its quiet 0.
    var needYouLine: String {
        checkingLine ?? (needYou == 0 ? "all fine" : needLine)
    }

    // MARK: The top of the panel (1.19)

    /// Tools that are on: the middle number.
    var toolsOn: Int { max(toolsTotal - toolsOff, 0) }

    /// Under the middle number: "of 541 total" when some are off, "all on" when
    /// none are, "none yet" before any server listed its tools.
    var toolsOnLine: String {
        guard toolsTotal > 0 else { return "none yet" }
        return toolsOff > 0 ? "of \(toolsTotal) total" : "all on"
    }

    /// The middle number for VoiceOver: "359 of 541 on".
    var toolsOnSpoken: String {
        toolsOff > 0 ? "\(toolsOn) of \(toolsTotal) on" : "\(toolsOn), all on"
    }

    /// The third number: "9,972", or a dash with no count.
    var callsText: String {
        calls.map(RowCounts.grouped) ?? RowCounts.noCount
    }

    /// Under it: "in 30 days", "all time"; why there is no number otherwise.
    var callsLine: String {
        switch window {
        case .off: return "counting is off"
        case .allTime: return calls == nil ? "not counted yet" : "all time"
        case .sevenDays, .thirtyDays: return calls == nil ? "not counted yet" : "in \(window.days ?? 0) days"
        }
    }

    // MARK: The thin bars under the numbers (1.21)

    /// The part of the servers in use that is fine, 0 to 1; nil with no server.
    var fineShare: Double? {
        inUse > 0 ? Double(min(fine, inUse)) / Double(inUse) : nil
    }

    /// The part of the tools that is on, 0 to 1; nil before any tool is known.
    var toolsOnShare: Double? {
        toolsTotal > 0 ? Double(toolsOn) / Double(toolsTotal) : nil
    }

    var fineHelp: String {
        guard inUse > 0 else { return "" }
        if fine >= inUse { return inUse == 1 ? "The server is fine" : "All \(inUse) servers are fine" }
        return "\(fine) of \(inUse) servers are fine"
    }

    var toolsOnHelp: String {
        guard toolsTotal > 0 else { return "" }
        return toolsOff > 0 ? "\(toolsOn) of \(toolsTotal) tools are on" : "All \(toolsTotal) tools are on"
    }

    var callsPerDayHelp: String {
        guard !callsPerDay.isEmpty else { return "" }
        return window == .allTime ? "Calls per day, the last \(callsPerDay.count) days"
            : "Calls per day in the last \(callsPerDay.count) days"
    }

    /// "2 servers need you", "1 server needs you": the line that is there
    /// only with something to do. It names servers: on the Agents tab the
    /// same count stands over agent rows.
    var needYouTitle: String? {
        guard needYou > 0 else { return nil }
        if needsAreConnectors {
            return needYou == 1 ? "1 connector needs you" : "\(needYou) connectors need you"
        }
        return needYou == 1 ? "1 server needs you" : "\(needYou) servers need you"
    }
}

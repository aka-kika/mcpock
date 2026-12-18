import XCTest
@testable import mcpock

/// The premium look (22 Nov, Kika's picks): three overview tiles,
/// one value per row in words, "No tools" for a broken server, the icon that
/// carries the state, and the widgets' rings. The wording and the counting
/// are pure, so they are checked here without a view.
final class PremiumLookTests: XCTestCase {
    private func group(
        _ name: String,
        _ state: HealthState = .healthy,
        tools: Int = 0,
        reason: String? = nil,
        differs: Bool = false
    ) -> ServerGroup {
        ServerGroup(
            name: name,
            state: state,
            sourceLabels: ["Code"],
            tools: (0..<tools).map { MCPToolInfo(name: "tool\($0)", description: "") },
            issues: reason.map { [ServerIssue(label: "Code", reason: $0, command: "x")] } ?? [],
            variantCount: 1,
            differs: differs ? [DiffNote(label: "Cursor", target: "x")] : []
        )
    }

    // MARK: - Counts in words

    func testToolsReadInWords() {
        XCTAssertEqual(RowCounts(tools: 7).words, "7 tools")
        XCTAssertEqual(RowCounts(tools: 7, hidden: 2).words, "5/7 tools")
        XCTAssertEqual(RowCounts(tools: 1).words, "1 tool")
        XCTAssertNil(RowCounts(tools: 0).words, "nothing to count yet: no value at all")
    }

    func testAnAgentsServersReadInWords() {
        XCTAssertEqual(RowCounts(tools: 29, hidden: 8, unit: .servers).words, "21/29 servers")
        XCTAssertEqual(RowCounts(tools: 19, unit: .servers).words, "19 servers")
        XCTAssertEqual(RowCounts(tools: 1, unit: .servers).words, "1 server")
    }

    /// The calls left the rows: the words never carry them, the tooltip does.
    func testCallsStayOutOfTheWordsAndInTheTooltip() {
        let counts = RowCounts(tools: 7, hidden: 2, calls: 160, window: .default)
        XCTAssertEqual(counts.words, "5/7 tools")
        XCTAssertTrue(counts.help.contains("160 calls"))
    }

    func testAnOpenAgentsCallsLine() {
        XCTAssertEqual(RowCounts(tools: 35, calls: 9214, window: .default, unit: .servers).callsLine?.hasPrefix("9,214 calls"), true)
        XCTAssertEqual(RowCounts(tools: 3, calls: 1, window: .default, unit: .servers).callsLine?.hasPrefix("1 call "), true)
        XCTAssertNil(RowCounts(tools: 3, unit: .servers).callsLine, "no record of calls: no line")
    }

    func testHiddenIsClampedInTheWords() {
        XCTAssertEqual(RowCounts(tools: 3, hidden: 9).words, "0/3 tools")
        XCTAssertEqual(RowCounts(tools: 3, hidden: -2).words, "3 tools")
    }

    // MARK: - "No tools"

    func testOnlyABrokenServerWithNoToolsReadsNoTools() {
        XCTAssertTrue(ServerRowView.showsNoTools(group("postgres", .broken)))
        XCTAssertFalse(ServerRowView.showsNoTools(group("postgres", .broken, tools: 4)), "it has tools from an earlier check")
        XCTAssertFalse(ServerRowView.showsNoTools(group("notion", .degraded)), "needs sign-in is not broken")
        XCTAssertFalse(ServerRowView.showsNoTools(group("new", .unknown)), "not checked yet")
    }

    // MARK: - The panel opens on Agents

    @MainActor
    func testThePanelOpensOnTheAgentsTabEveryTime() {
        let suite = "mcpock.tests.opens-on-agents.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let panel = PanelState(monitor: HealthMonitor(defaults: defaults), defaults: defaults)
        panel.loadConnectors = { .unavailable("") }
        panel.loadClaudeProjectOff = { [:] }
        XCTAssertEqual(panel.tab, .agents, "at launch")
        panel.panelOpened()
        panel.tab = .servers
        XCTAssertEqual(panel.tab, .servers, "her pick lasts while the panel is open")
        panel.panelClosed()
        panel.panelOpened()
        XCTAssertEqual(panel.tab, .agents, "and the next opening starts on Agents again")
        panel.panelClosed()
    }

    // MARK: - The card's tools header

    func testTheCardSaysHowManyToolsAreOn() {
        XCTAssertEqual(CardText.toolsTitle(count: 7, hidden: 2), "Tools \u{00B7} 5/7 on")
        XCTAssertEqual(CardText.toolsTitle(count: 7, hidden: 0), "Tools \u{00B7} 7")
        XCTAssertEqual(CardText.toolsTitle(count: 0, hidden: 0), "Tools \u{00B7} 0")
        XCTAssertEqual(CardText.toolsTitle(count: 3, hidden: 9), "Tools \u{00B7} 0/3 on", "never more off than there are")
    }

    // MARK: - Off in one Claude Code project

    func testAProjectsOwnOffListIsReadByFolderName() {
        let json = """
            {"projects": {
              "/Users/me/code/shop": {"disabledMcpServers": ["github", "claude.ai Gmail", ""]},
              "/Users/me/code/blog": {"disabledMcpServers": ["github", "notion"]},
              "/Users/me/code/site": {"mcpServers": {}}
            }}
            """
        let off = ClaudeProjectOff.projects(claudeJSON: Data(json.utf8))
        XCTAssertEqual(off["github"], ["blog", "shop"])
        XCTAssertEqual(off["notion"], ["blog"])
        XCTAssertNil(off["claude.ai Gmail"], "the account's connectors have their own section")
        XCTAssertTrue(ClaudeProjectOff.projects(claudeJSON: Data("[]".utf8)).isEmpty)
    }

    func testTheCardSaysWhereItIsOff() {
        XCTAssertNil(ClaudeProjectOff.note([]))
        XCTAssertEqual(ClaudeProjectOff.note(["shop"]), "Off in one project: shop")
        XCTAssertEqual(ClaudeProjectOff.note(["blog", "shop"]), "Off in 2 projects: blog, shop")
        XCTAssertEqual(ClaudeProjectOff.note(["a", "b", "c", "d"]), "Off in 4 projects")
    }

    // MARK: - The icon carries the state

    func testAFineServerHasNoBadge() {
        XCTAssertNil(ServerIconView.badgeState(for: .healthy))
    }

    func testEveryOtherStateIsBadged() {
        for state in [HealthState.degraded, .broken, .unknown, .paused, .selfManaged, .needsApp, .off] {
            XCTAssertEqual(ServerIconView.badgeState(for: state), state)
        }
    }

    /// 1.21 (Kika, 18 Dec): a server with no logo has the two-bar server
    /// glyph from the mocks, no longer the menu bar's own.
    func testTheFallbackIsTheTwoBarServerGlyph() {
        XCTAssertEqual(ServerIconView.fallbackAsset, "server-glyph")
        XCTAssertNotNil(NSImage(named: ServerIconView.fallbackAsset), "the server glyph is in the app's assets")
        XCTAssertNotNil(NSImage(named: StatusIconView.glyphAsset), "the glyph is in the app's assets")
        XCTAssertNotNil(NSImage(named: WhatsNew.iconAsset), "and the icon's own picture, for About and What's New")
    }

    func testUsedByNamesTheAgentsOnce() {
        func source(_ id: String, _ agent: String) -> GroupSource {
            GroupSource(configID: id, label: agent, agent: agent, path: "", transport: .stdio, target: "npx x",
                        envKeys: [], headerKeys: [], state: .healthy, failureReason: nil)
        }
        var github = group("github")
        XCTAssertNil(ServerRowView.usedBy(github), "no declaration known: no line")
        // Two Claude Code projects are still one Claude Code.
        github.sources = [source("a", "Code"), source("b", "Code"), source("c", "Cursor")]
        XCTAssertEqual(ServerRowView.usedBy(github),
                       "Used by \(AgentBadge.displayLabel("Code")), \(AgentBadge.displayLabel("Cursor"))")
    }

    // MARK: - The agent row's mark

    func testAnAgentsMarkIsTheWorstOfItsServers() {
        let fine = AgentServer(name: "a", state: .healthy, note: nil, rank: nil)
        let slow = AgentServer(name: "b", state: .degraded, note: "Slow", rank: 1)
        let broken = AgentServer(name: "c", state: .broken, note: "Quit", rank: 0)
        XCTAssertNil(AgentSections.mark(for: AgentSection(agent: "Code", paths: [], servers: [fine])))
        XCTAssertEqual(AgentSections.mark(for: AgentSection(agent: "Code", paths: [], servers: [fine, slow])), .degraded)
        XCTAssertEqual(AgentSections.mark(for: AgentSection(agent: "Code", paths: [], servers: [slow, broken])), .broken)
    }

    // MARK: - Overview tiles

    func testOverviewCountsWhatIsInUseOffAndNeedsHer() {
        let groups = [
            group("postgres", .broken),
            group("notion", .degraded, reason: "Needs authentication (HTTP 401)"),
            group("figma", .degraded, reason: "Needs authentication (HTTP 401)"),
            group("github", tools: 26),
            group("apple-docs", tools: 7),
            group("old", .off),
        ]
        let overview = PanelOverview.build(groups: groups, agentCount: 9) { $0.name == "apple-docs" ? 2 : 0 }
        XCTAssertEqual(overview.inUse, 5, "a server off in every agent is not in use")
        XCTAssertEqual(overview.inUseLine, "in 9 agents")
        XCTAssertEqual(overview.toolsOff, 2)
        XCTAssertEqual(overview.toolsOffLine, "in 1 server")
        XCTAssertEqual(overview.needYou, 3)
        XCTAssertTrue(overview.hasBroken)
        XCTAssertEqual(overview.needYouLine, "1 broken \u{00B7} 2 sign-in")
    }

    func testOverviewWithNothingWrong() {
        let overview = PanelOverview.build(groups: [group("github", tools: 3)], agentCount: 1) { _ in 0 }
        XCTAssertEqual(overview.needYou, 0)
        XCTAssertFalse(overview.hasBroken)
        XCTAssertEqual(overview.needYouLine, "all fine")
        XCTAssertEqual(overview.toolsOffLine, "all tools on")
        XCTAssertEqual(overview.inUseLine, "in 1 agent")
    }

    // MARK: - The top of the panel (1.19)

    func testTheTopSaysToolsOnOfAllAndCallsInTheWindow() {
        let groups = [group("github", tools: 26), group("apple-docs", tools: 7), group("old", .off)]
        let overview = PanelOverview.build(
            groups: groups, agentCount: 2, hiddenTools: { $0.name == "apple-docs" ? 2 : 0 },
            window: .thirtyDays, calls: { ["github": 9_000, "apple-docs": 972][$0.name] })
        XCTAssertEqual(overview.toolsOn, 31)
        XCTAssertEqual(overview.toolsOnLine, "of 33 total")
        XCTAssertEqual(overview.toolsOnSpoken, "31 of 33 on")
        XCTAssertEqual(overview.calls, 9_972, "the sum of the rows' own numbers")
        // A server turned off everywhere is in none of the three numbers
        // (review 12 Dec, A2: its old calls were added to Calls only).
        let withOld = PanelOverview.build(
            groups: groups, agentCount: 2, hiddenTools: { _ in 0 },
            window: .thirtyDays, calls: { ["github": 9_000, "apple-docs": 972, "old": 500][$0.name] })
        XCTAssertEqual(withOld.inUse, 2)
        XCTAssertEqual(withOld.calls, 9_972, "the servers in use only, like Servers and Tools on")
        let onlyOff = PanelOverview.build(groups: [group("old", .off)], agentCount: 1, hiddenTools: { _ in 0 },
                                          window: .thirtyDays, calls: { _ in 500 })
        XCTAssertNil(onlyOff.calls, "nothing in use: a dash, not the off server's calls")
        XCTAssertEqual(overview.callsText, "9,972")
        XCTAssertEqual(overview.callsLine, "in 30 days")
        XCTAssertNil(overview.needYouTitle, "nothing needs her: no line at all")
    }

    func testTheTopWithAllToolsOnAndAllTime() {
        let overview = PanelOverview.build(groups: [group("github", tools: 3)], agentCount: 1, hiddenTools: { _ in 0 },
                                           window: .allTime, calls: { _ in 12 })
        XCTAssertEqual(overview.toolsOn, 3)
        XCTAssertEqual(overview.toolsOnLine, "all on")
        XCTAssertEqual(overview.callsLine, "all time")
    }

    func testTheTopNeverShowsAFakeZeroForCalls() {
        let off = PanelOverview.build(groups: [group("github", tools: 3)], agentCount: 1, hiddenTools: { _ in 0 },
                                      window: .off, calls: { _ in 5 })
        XCTAssertNil(off.calls)
        XCTAssertEqual(off.callsText, "\u{2013}")
        XCTAssertEqual(off.callsLine, "counting is off")
        let none = PanelOverview.build(groups: [group("github", tools: 3)], agentCount: 1, hiddenTools: { _ in 0 },
                                       window: .sevenDays, calls: { _ in nil })
        XCTAssertNil(none.calls, "no row has a count: a dash, not 0")
        XCTAssertEqual(none.callsLine, "not counted yet")
        let zero = PanelOverview.build(groups: [group("github", tools: 3)], agentCount: 1, hiddenTools: { _ in 0 },
                                       window: .sevenDays, calls: { _ in 0 })
        XCTAssertEqual(zero.callsText, "0", "counted, and none: a real 0")
        XCTAssertEqual(zero.callsLine, "in 7 days")
    }

    func testNeedYouIsALineOnlyWhenSomethingDoes() {
        let fine = PanelOverview.build(groups: [group("github", tools: 3)], agentCount: 1) { _ in 0 }
        XCTAssertNil(fine.needYouTitle)
        let one = PanelOverview.build(groups: [group("a", .broken)], agentCount: 1) { _ in 0 }
        XCTAssertEqual(one.needYouTitle, "1 server needs you")
        XCTAssertEqual(one.needLine, "1 broken")
        let two = PanelOverview.build(groups: [group("a", .broken), group("b", .degraded, reason: "No answer in 10 s")],
                                      agentCount: 1) { _ in 0 }
        XCTAssertEqual(two.needYouTitle, "2 servers need you")
    }

    // MARK: - The Servers list's columns (1.19)

    func testAServerRowHasItsCallsAndItsToolsInTwoColumns() {
        let counts = RowCounts(tools: 54, hidden: 45, calls: 1_204, window: .thirtyDays)
        XCTAssertEqual(counts.callsNumber, "1,204")
        XCTAssertEqual(counts.callsUnit, "calls")
        XCTAssertEqual(counts.toolsNumber, "9/54")
        XCTAssertEqual(counts.toolsUnit, "tools")
        XCTAssertEqual(counts.toolsHelp, "9 of 54 tools on, 45 hidden")
        XCTAssertEqual(counts.callsHelp, "1,204 calls in the last 30 days")
        let one = RowCounts(tools: 1, calls: 1, window: .allTime)
        XCTAssertEqual(one.callsUnit, "call")
        XCTAssertEqual(one.toolsUnit, "tool")
        XCTAssertEqual(one.toolsNumber, "1")
        XCTAssertEqual(one.callsHelp, "1 call on record")
    }

    func testARowWithNoRecordShowsNoNumberAndSaysWhy() {
        let counts = RowCounts(tools: 3, calls: nil, noCallsReason: "No call count: its agents keep no record", window: .thirtyDays)
        XCTAssertNil(counts.callsNumber, "a dash on the row, never a 0")
        XCTAssertEqual(counts.callsHelp, "No call count: its agents keep no record")
        XCTAssertNil(RowCounts(tools: 0).toolsNumber)
    }

    @MainActor
    func testTheColumnsAreAsWideAsTheirWidestValue() {
        let rows = [RowCounts(tools: 3, calls: 12), RowCounts(tools: 54, hidden: 45, calls: 9_972), RowCounts(tools: 7, calls: nil)]
        let columns = ServerColumns.measure(rows)
        XCTAssertEqual(columns.calls, Tokens.valueWidth(["9,972 calls"]))
        XCTAssertEqual(columns.tools, max(Tokens.valueWidth(["9/54 tools"]), ServerColumns.toolsMinimum))
        XCTAssertEqual(ServerColumns.measure([RowCounts(tools: 1)]).tools, ServerColumns.toolsMinimum,
                       "never narrower than half a cell of the numbers on top")
        XCTAssertGreaterThanOrEqual(ServerColumns.toolsMinimum, Tokens.valueWidth(["No tools"]),
                                    "\"No tools\" fits the column of the shortest list")
        XCTAssertNil(ServerColumns.measure([RowCounts(tools: 3), RowCounts(tools: 7)]).calls,
                     "no row has a count (Usage off): no calls column at all")
    }

    func testOverviewNamesTwoKindsThenTheRest() {
        let needs = [
            group("a", .broken),
            group("b", .degraded, reason: "Needs authentication (HTTP 401)"),
            group("c", .degraded, reason: "No answer in 10 s"),
            group("d", differs: true),
        ]
        XCTAssertEqual(PanelOverview.needLine(needs), "1 broken \u{00B7} 3 need you")
        XCTAssertEqual(PanelOverview.needLine(Array(needs.prefix(2))), "1 broken \u{00B7} 1 sign-in")
        XCTAssertEqual(PanelOverview.needLine([needs[2]]), "1 slow")
        // Past two kinds the rest is counted in her words (12 Dec): "3 more"
        // read as three more broken ones.
        XCTAssertEqual(PanelOverview.needLine(Array(needs.dropLast(2)) + [needs[3]]), "1 broken \u{00B7} 2 need you")
        XCTAssertEqual(PanelOverview.restText(1), "1 needs you")
    }

    func testOverviewSaysHowFarTheCheckIs() {
        let groups = [group("a"), group("b", .unknown), group("c", .unknown)]
        let overview = PanelOverview.build(groups: groups, agentCount: 1, hiddenTools: { _ in 0 }, checking: true)
        XCTAssertEqual(overview.needYouLine, "Checking 1 of 3")
        let done = PanelOverview.build(groups: [group("a")], agentCount: 1, hiddenTools: { _ in 0 }, checking: true)
        XCTAssertEqual(done.needYouLine, "Checking\u{2026}")
    }

    func testTheRestOfTheListIsCalledAllServers() {
        XCTAssertEqual(PanelSection(kind: .everythingElse, groups: []).title, "All servers")
        XCTAssertEqual(PanelSection(kind: .needsYou, groups: []).title, "Needs you")
    }

    // MARK: - Rings

    func testAllFineIsOneClosedRing() {
        XCTAssertEqual(RingArcs.arcs(broken: 0, attention: 0, fine: 41), [RingArcs.Arc(kind: .fine, from: 0, to: 1)])
    }

    func testNothingToDrawWithNoServers() {
        XCTAssertTrue(RingArcs.arcs(broken: 0, attention: 0, fine: 0).isEmpty)
    }

    func testProblemsComeFirstAndCanBeSeen() {
        let arcs = RingArcs.arcs(broken: 1, attention: 2, fine: 38, minShare: 0.045, gap: 0.014)
        XCTAssertEqual(arcs.map(\.kind), [.broken, .attention, .fine])
        // One server of 41 is 2.4% of the circle; the sliver keeps its minimum.
        XCTAssertEqual(arcs[0].to - arcs[0].from, 0.045 - 0.014, accuracy: 0.0001)
        XCTAssertEqual(arcs[1].to - arcs[1].from, 2.0 / 41.0 - 0.014, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(arcs[2].to, 1)
        // Arcs never overlap.
        XCTAssertLessThan(arcs[0].to, arcs[1].from)
        XCTAssertLessThan(arcs[1].to, arcs[2].from)
    }

    func testWhatIsOffStaysTheBareTrack() {
        let arcs = RingArcs.arcs(broken: 0, attention: 0, fine: 21, off: 8, gap: 0)
        XCTAssertEqual(arcs.count, 1)
        XCTAssertEqual(arcs[0].to, 21.0 / 29.0, accuracy: 0.0001, "the last 8 of 29 are left open")
    }

    func testNegativeCountsAreTreatedAsNone() {
        XCTAssertEqual(RingArcs.arcs(broken: -1, attention: 0, fine: 3), [RingArcs.Arc(kind: .fine, from: 0, to: 1)])
    }

    // MARK: - Widget numbers

    func testWidgetInUseLine() {
        var s = MCPockWidgetSnapshot(generated: Date(timeIntervalSince1970: 1_800_000_000), checking: false,
                                     firstCheckDone: true, totalServers: 43, problemCount: 3, fineCount: 38,
                                     problems: [], agents: [], brokenCount: 1)
        XCTAssertEqual(s.inUseLine, "43 servers", "an older snapshot has neither number")
        s.inUse = 41
        XCTAssertEqual(s.inUseLine, "41 in use")
        s.toolsOff = 12
        XCTAssertEqual(s.inUseLine, "41 in use \u{00B7} 12 tools off")
        XCTAssertEqual(s.ringCounts.broken, 1)
        XCTAssertEqual(s.ringCounts.attention, 2)
        XCTAssertEqual(s.ringCounts.fine, 38)
        XCTAssertEqual(s.ringCounts.quiet, 2)
    }

    func testWidgetAgentWords() {
        var agent = MCPockWidgetSnapshot.Agent(name: "Goose", serverCount: 29, problemCount: 0, fineCount: 21)
        XCTAssertEqual(agent.countWords, "29")
        XCTAssertEqual(agent.quietCount, 8)
        agent.offCount = 8
        XCTAssertEqual(agent.countWords, "21/29")
    }

    /// The status file names Codex "Codex / ChatGPT desktop": its ring must
    /// still get the logo, not a letter (found on the VM desktop, 22 Nov).
    func testWidgetLogoKnowsAnAgentByItsDisplayName() {
        XCTAssertEqual(HealthMonitor.widgetLogo("Codex"), "agent-codex")
        XCTAssertEqual(HealthMonitor.widgetLogo(AgentBadge.displayLabel("Codex")), "agent-codex")
        XCTAssertEqual(HealthMonitor.widgetLogo("Claude Code"), "agent-claudecode")
        XCTAssertEqual(HealthMonitor.widgetLogo("Claude Code (MyApp)"), "agent-claudecode")
        XCTAssertNil(HealthMonitor.widgetLogo("Some New Agent"))
    }

    func testWidgetAgentNamesFoldProjects() {
        XCTAssertEqual(MCPockWidgetSnapshot.agentNames(["Claude Code (MyApp)", "Claude Code", "Cursor"]), ["Claude Code", "Cursor"])
    }

    /// An older snapshot (no new fields) still decodes.
    func testAnOlderWidgetSnapshotStillDecodes() throws {
        let json = """
        {"schema":1,"generated":"2026-11-01T10:00:00Z","checking":false,"firstCheckDone":true,"totalServers":4,
         "problemCount":1,"fineCount":3,"problems":[{"name":"figma","status":"needs sign-in"}],
         "agents":[{"name":"Cursor","serverCount":4,"problemCount":1,"fineCount":3}]}
        """
        let snapshot = try MCPockWidgetSnapshot.decoder().decode(MCPockWidgetSnapshot.self, from: Data(json.utf8))
        XCTAssertNil(snapshot.inUse)
        XCTAssertNil(snapshot.problems[0].agents)
        XCTAssertEqual(snapshot.agents[0].countWords, "4")
        XCTAssertEqual(snapshot.inUseLine, "4 servers")
    }
}

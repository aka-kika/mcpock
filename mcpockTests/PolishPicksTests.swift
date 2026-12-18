import XCTest
@testable import mcpock

/// 1.21, Kika's picks from the two polish mocks (18 Dec): a button on a row
/// that needs her, thin bars under the top numbers, a tool's size under its
/// calls, an agent's calls in the card, and the time span switch on the list.
/// The wording and the counting are pure, so they are checked without a view.
@MainActor
final class PolishPicksTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!
    private var directory: URL!

    override func setUp() {
        super.setUp()
        suite = "mcpock.tests.polish.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("mcpock-polish-\(UUID().uuidString)")
    }

    override func tearDown() {
        defaults.retireSuite(named: suite)
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    // MARK: - Fixtures

    private func source(_ id: String, agent: String = "Code", label: String? = nil, state: HealthState = .healthy,
                        awaitingFileOK: Bool = false) -> GroupSource {
        GroupSource(configID: id, label: label ?? agent, agent: agent, path: "", transport: .stdio, target: "x",
                    envKeys: [], headerKeys: [], state: state, failureReason: nil, awaitingFileOK: awaitingFileOK)
    }

    private func group(_ name: String = "linear", _ state: HealthState = .healthy, tools: Int = 0, reason: String? = nil,
                       differs: Bool = false, sources: [GroupSource] = [], drops: [SessionDrop] = []) -> ServerGroup {
        ServerGroup(
            name: name, state: state, sourceLabels: ["Code"],
            tools: (0..<tools).map { MCPToolInfo(name: "tool\($0)", description: "") },
            issues: reason.map { [ServerIssue(label: "Code", reason: $0, command: "x")] } ?? [],
            variantCount: 1,
            differs: differs ? [DiffNote(label: "Cursor", target: "x")] : [],
            sources: sources, sessionDrops: drops
        )
    }

    private struct FakeReader: UsageReader {
        let agent: String
        let events: [UsageEvent]
        func read(since cursor: UsageCursor, knownServers: Set<String>) -> (events: [UsageEvent], cursor: UsageCursor) {
            var next = cursor
            next.values["fake"] = (cursor.values["fake"] ?? 0) + 1
            return (events, next)
        }
    }

    // MARK: - The row's button

    func testEachRowThatNeedsHerGetsItsNextStep() {
        XCTAssertEqual(RowStep.step(for: group("linear", .broken, reason: "Spawn error: Command not found: linear-mcp")), .checkAgain)
        XCTAssertEqual(RowStep.step(for: group("linear", .degraded, reason: "Timed out after 15s")), .checkAgain)
        XCTAssertEqual(RowStep.step(for: group("linear", .degraded, reason: "Needs authentication (HTTP 401)")), .askAgent)
        XCTAssertEqual(RowStep.step(for: group("linear", .healthy, differs: true)), .compare)
        XCTAssertEqual(RowStep.step(for: group("linear", .healthy, drops: [SessionDrop(folder: "/tmp/shop", at: Date())])), .checkAgain)
    }

    func testAFileThatWaitsForHerOKGetsAllow() {
        let waiting = group("linear", .paused, sources: [source("a", state: .paused, awaitingFileOK: true)])
        XCTAssertEqual(RowStep.step(for: waiting), .allowFile)
        let pausedByHer = group("linear", .paused, sources: [source("a", state: .paused)])
        XCTAssertNil(RowStep.step(for: pausedByHer), "her own pause is not a step")
    }

    func testAFineRowKeepsItsNumbers() {
        for state in [HealthState.healthy, .unknown, .off, .selfManaged, .needsApp] {
            XCTAssertNil(RowStep.step(for: group("linear", state)), "\(state)")
        }
    }

    func testTheButtonsWordsAndWhatTheyRun() {
        XCTAssertEqual(RowStep.allowFile.title, "Allow")
        XCTAssertEqual(RowStep.checkAgain.title, "Check again")
        XCTAssertEqual(RowStep.askAgent.title, "Ask an agent")
        XCTAssertEqual(RowStep.compare.title, "Compare")

        var ran: [String] = []
        let actions = ServerRowActions(
            select: { ran.append("select") }, checkAgain: { ran.append("check") }, hide: {}, togglePause: {},
            allowFile: { ran.append("allow") }, togglePin: {}, setIntended: { _ in },
            askAgent: { ran.append("ask"); return true }, compare: { ran.append("compare") }
        )
        XCTAssertFalse(actions.run(.allowFile))
        XCTAssertFalse(actions.run(.checkAgain))
        XCTAssertFalse(actions.run(.compare))
        XCTAssertTrue(actions.run(.askAgent), "it copied: the button says so")
        XCTAssertEqual(ran, ["allow", "check", "compare", "ask"])
    }

    func testCompareOpensTheCardOnTheTwoSetups() {
        let monitor = HealthMonitor(defaults: defaults)
        let panel = PanelState(monitor: monitor, defaults: defaults)
        panel.compare("linear")
        XCTAssertEqual(panel.selectedName, "linear")
        XCTAssertTrue(panel.isCardOpen)
        XCTAssertTrue(panel.isComparing)
    }

    // MARK: - The thin bars on top

    func testTheBarsSayHowMuchOfTheWhole() {
        let groups = [group("a", tools: 10), group("b", .broken, tools: 10, reason: "Timed out after 15s"), group("c", .off, tools: 5)]
        let overview = PanelOverview.build(groups: groups, agentCount: 1, hiddenTools: { $0.name == "a" ? 5 : 0 })
        XCTAssertEqual(overview.inUse, 2, "a server turned off everywhere is not in use")
        XCTAssertEqual(overview.fine, 1)
        XCTAssertEqual(overview.fineShare, 0.5)
        XCTAssertEqual(overview.fineHelp, "1 of 2 servers are fine")
        XCTAssertEqual(overview.toolsOnShare, 0.75)
        XCTAssertEqual(overview.toolsOnHelp, "15 of 20 tools are on")
        XCTAssertTrue(overview.callsPerDay.isEmpty, "counting is off: no bars")
        XCTAssertEqual(overview.callsPerDayHelp, "")
    }

    func testAllFineAndNothingYet() {
        let fine = PanelOverview.build(groups: [group("a", tools: 3), group("b", tools: 2)], agentCount: 1, hiddenTools: { _ in 0 })
        XCTAssertEqual(fine.fineShare, 1)
        XCTAssertEqual(fine.fineHelp, "All 2 servers are fine")
        XCTAssertEqual(fine.toolsOnHelp, "All 5 tools are on")
        let empty = PanelOverview.build(groups: [], agentCount: 0, hiddenTools: { _ in 0 })
        XCTAssertNil(empty.fineShare)
        XCTAssertNil(empty.toolsOnShare)
    }

    func testCallsPerDayCoverTheSpanAndThirtyDaysForAllTime() {
        XCTAssertEqual(PanelOverview.barDays(.sevenDays), 7)
        XCTAssertEqual(PanelOverview.barDays(.thirtyDays), 30)
        XCTAssertEqual(PanelOverview.barDays(.allTime), 30)
        let groups = [group("a"), group("b"), group("c", .off)]
        var asked: [String] = []
        let overview = PanelOverview.build(
            groups: groups, agentCount: 1, hiddenTools: { _ in 0 }, window: .sevenDays,
            calls: { $0.name == "b" ? nil : 4 },
            daily: { servers, days in asked = servers.map(\.name); return Array(repeating: 1, count: days) }
        )
        XCTAssertEqual(asked, ["a"], "the servers the number adds up: in use, and with a count")
        XCTAssertEqual(overview.callsPerDay.count, 7)
        XCTAssertEqual(overview.callsPerDayHelp, "Calls per day in the last 7 days")
    }

    func testTheStoreAddsUpEachDayAcrossAgents() async {
        let now = Date()
        let day: TimeInterval = 86400
        let code = [
            UsageEvent(agent: "Code", server: "linear", date: now),
            UsageEvent(agent: "Code", server: "linear", date: now.addingTimeInterval(-2 * day)),
            UsageEvent(agent: "Code", server: "github", date: now),
            UsageEvent(agent: "Code", server: "linear", date: now.addingTimeInterval(-9 * day)),
        ]
        let cursor = [UsageEvent(agent: "Cursor", server: "Linear", date: now)]
        let store = UsageStore(readers: [FakeReader(agent: "Code", events: code), FakeReader(agent: "Cursor", events: cursor)],
                               directory: directory, isHostingTests: true, defaults: defaults)
        AppPreferences.saveUsageWindow(.thirtyDays, to: defaults)   // counting is off by default
        XCTAssertNil(store.daily(servers: ["linear"], days: 7, now: now), "nothing counted yet")
        await store.start(knownServers: [])?.value
        XCTAssertEqual(store.daily(servers: ["linear"], days: 7, now: now), [0, 0, 0, 0, 1, 0, 2], "oldest first, today last")
        XCTAssertEqual(store.daily(servers: ["linear", "github"], days: 3, now: now), [1, 0, 3])
        XCTAssertEqual(store.daily(servers: [], days: 3, now: now), [0, 0, 0])
    }

    // MARK: - A tool's size, an agent's calls

    func testAToolsSizeIsAQuarterOfItsBytes() {
        var tool = MCPToolInfo(name: "list", description: "Lists.")
        XCTAssertNil(CardText.toolSize(tool), "no measured size, no number")
        tool.size = 1240
        XCTAssertEqual(CardText.toolSize(tool), "310 tokens")
        tool.size = 3
        XCTAssertEqual(CardText.toolSize(tool), "1 token")
        tool.size = 17_200
        XCTAssertEqual(CardText.toolSize(tool), "4.3k tokens")
    }

    func testAUsedToolSaysWhenInItsTooltipAnUnusedOneOnTheRow() {
        var tool = MCPToolInfo(name: "list", description: "")
        tool.size = 400
        let now = Date()
        let today = UsageStore.dayIndex(for: now)
        let used = CardText.ToolRow(tool: tool, calls: 12, lastDay: today - 1, hiddenEverywhere: false, hiddenIn: [])
        let unused = CardText.ToolRow(tool: tool, calls: 0, lastDay: today - 3, hiddenEverywhere: false, hiddenIn: [])
        XCTAssertNil(CardText.toolLastUsedLine(used, now: now))
        XCTAssertEqual(CardText.toolLastUsedLine(unused, now: now), "3 days ago")
        XCTAssertEqual(CardText.toolNumbersHelp(used, now: now),
                       "Calls in the Usage window; last used yesterday. About 100 tokens in an agent's context (an estimate)")
        let unmeasured = CardText.ToolRow(tool: MCPToolInfo(name: "x", description: ""), calls: 12, lastDay: today,
                                          hiddenEverywhere: false, hiddenIn: [])
        XCTAssertEqual(CardText.toolLastUsedLine(unmeasured, now: now), "today", "with no size, the line is as before")
    }

    func testAnAgentIsCountedOnItsFirstRowOnly() {
        let sources = [source("Code:linear"), source("Code(shop):linear", label: "Code (shop)"),
                       source("Hermes:linear", agent: "Hermes \u{00B7} scribe")]
        XCTAssertTrue(CardText.showsAgentCalls(sources[0], in: sources))
        XCTAssertFalse(CardText.showsAgentCalls(sources[1], in: sources), "the same agent's second place")
        XCTAssertTrue(CardText.showsAgentCalls(sources[2], in: sources))
        XCTAssertEqual(CardText.usageKey(for: sources[2]).agent, "Hermes")
        XCTAssertEqual(CardText.usageKey(for: sources[2]).recordedAs, "Hermes \u{00B7} scribe")
        XCTAssertNil(CardText.usageKey(for: sources[0]).recordedAs)
        XCTAssertEqual(CardText.agentCallsHelp(280, agent: "Claude Code", window: .thirtyDays), "280 calls by Claude Code in 30 days")
        XCTAssertEqual(CardText.agentCallsHelp(1, agent: "Cursor", window: .allTime), "1 call by Cursor, all time")
    }

    // MARK: - The span switch

    func testTheSwitchOffersThreeSpansAndNeverOff() {
        XCTAssertEqual(SpanControl.options.map(\.0), [.sevenDays, .thirtyDays, .allTime])
        XCTAssertEqual(SpanControl.options.map(\.1), ["7 d", "30 d", "All"])
        XCTAssertEqual(SpanControl.tooltips.count, SpanControl.options.count)
    }
}

import XCTest
@testable import mcpock

/// The panel Kika picked on 22 Dec 2026: one list of servers, the calls of
/// the last days on top, the Tools tab with a switch per tool, more logos.
final class PanelListTests: XCTestCase {
    private func src(_ agent: String, _ state: HealthState = .healthy, reason: String? = nil) -> GroupSource {
        GroupSource(
            configID: "\(agent)-\(UUID().uuidString)", label: agent, agent: agent,
            path: "/Users/k/.\(agent.lowercased()).json", transport: .stdio, target: "npx s",
            envKeys: [], headerKeys: [], state: state, failureReason: reason
        )
    }

    private func group(_ name: String, _ sources: [GroupSource]) -> ServerGroup {
        ServerGroup(
            name: name,
            state: HealthMonitor.aggregateState(sources.map(\.state)),
            sourceLabels: sources.map(\.label),
            tools: [],
            issues: sources.compactMap { s in s.failureReason.map { ServerIssue(label: s.label, reason: $0, command: s.target) } },
            variantCount: sources.count,
            sources: sources
        )
    }

    private func order(_ groups: [ServerGroup], connectors: [ClaudeConnector] = []) -> (needs: [String], rest: [String], off: [String]) {
        let model = MapModel.build(groups: groups, sections: AgentSections.build(groups: groups), connectors: connectors)
        let byName = Dictionary(groups.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let o = PanelEntry.order(model, groups: byName)
        return (o.needs.map(\.name), o.rest.map(\.name), o.off.map(\.name))
    }

    // MARK: - The list's order

    func testBrokenFirstThenByNameThenOffLast() {
        let o = order([
            group("zeta", [src("Code")]),
            group("firecrawl", [src("Goose", .broken, reason: "spawn npx ENOENT")]),
            group("alpha", [src("Code")]),
            group("photka", [src("Code", .off)]),
        ])
        XCTAssertEqual(o.needs, ["firecrawl"])
        XCTAssertEqual(o.rest, ["alpha", "zeta"])
        XCTAssertEqual(o.off, ["photka"])
    }

    func testPinnedServersComeFirstAfterWhatNeedsHer() {
        let groups = [group("zeta", [src("Code")]), group("alpha", [src("Code")]),
                      group("sentry", [src("Codex", .broken, reason: "boom")])]
        let model = MapModel.build(groups: groups, sections: AgentSections.build(groups: groups))
        let byName = Dictionary(groups.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let o = PanelEntry.order(model, groups: byName, pinned: { $0 == "zeta" })
        XCTAssertEqual(o.needs.map(\.name), ["sentry"])
        XCTAssertEqual(o.rest.map(\.name), ["zeta", "alpha"])
    }

    /// Sorted by calls (22 Dec 2026): what needs her and the pins keep their
    /// place, a real 0 comes before "not known", and equals go by name.
    func testSortedByCallsMostFirst() {
        let groups = [group("alpha", [src("Code")]), group("beta", [src("Code")]), group("gamma", [src("Code")]),
                      group("delta", [src("Code")]), group("pin", [src("Code")]), group("off", [src("Code", .off)]),
                      group("sentry", [src("Codex", .broken, reason: "boom")])]
        let model = MapModel.build(groups: groups, sections: AgentSections.build(groups: groups))
        let byName = Dictionary(groups.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let calls = ["beta": 0, "gamma": 40, "delta": 40, "pin": 1, "off": 900, "sentry": 900]
        let o = PanelEntry.order(model, groups: byName, pinned: { $0 == "pin" }, calls: { calls[$0.name] })
        XCTAssertEqual(o.needs.map(\.name), ["sentry"])
        XCTAssertEqual(o.rest.map(\.name), ["pin", "delta", "gamma", "beta", "alpha"])
        XCTAssertEqual(o.off.map(\.name), ["off"])
    }

    func testAConnectorThatNeedsSignInIsWithWhatNeedsHer() {
        let linear = ClaudeConnector(name: "Linear", host: "mcp.linear.app", state: .needsSignIn, said: "! Needs authentication")
        let o = order([group("github", [src("Code")])], connectors: [linear])
        XCTAssertEqual(o.needs, ["Linear"])
        XCTAssertEqual(o.rest, ["github"])
    }

    // MARK: - Calls

    func testCallsAreNeverAMadeUpZero() {
        XCTAssertEqual(PanelServerRow.callsText(nil), "not known")
        XCTAssertEqual(PanelServerRow.callsText(0), "0", "a real 0: the column says what it counts")
        XCTAssertEqual(PanelServerRow.callsText(1760), "1,760")
    }

    func testTheTopSaysTheWindow() {
        XCTAssertEqual(PanelTopView.callsWords(window: .thirtyDays, count: 16_895), "calls in 30 days")
        XCTAssertEqual(PanelTopView.callsWords(window: .sevenDays, count: 1), "call in 7 days")
        XCTAssertEqual(PanelTopView.callsWords(window: .allTime, count: 3), "calls, all time")
    }

    func testADayWithCallsLightsADotAndADayWithNoneLightsNone() {
        XCTAssertEqual(CallsStrip.lit(0, max: 100), 0, "until 22 Dec 2026 an empty day looked like one with a few calls")
        XCTAssertEqual(CallsStrip.lit(1, max: 100), 1)
        XCTAssertEqual(CallsStrip.lit(100, max: 100), CallsStrip.dots)
        XCTAssertEqual(CallsStrip.lit(50, max: 100), 3)
        XCTAssertEqual(CallsStrip.lit(5, max: 0), 0)
    }

    func testADayOfTheStripSaysItsDayAndItsCalls() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 12))!
        XCTAssertEqual(CallsStrip.help(daysAgo: 19, calls: 1412, now: now, calendar: calendar), "3 Dec: 1,412 calls")
        XCTAssertEqual(CallsStrip.help(daysAgo: 1, calls: 1, now: now, calendar: calendar), "21 Dec: 1 call")
        XCTAssertEqual(CallsStrip.help(daysAgo: 0, calls: 0, now: now, calendar: calendar), "Today: no calls")
    }

    // MARK: - The top's corner (22 Dec 2026)

    private var emptyOverview: PanelOverview {
        PanelOverview(inUse: 0, agents: 0, toolsOff: 0, toolsOffServers: 0, needYou: 0, hasBroken: false, needLine: "")
    }

    private func saved(_ tools: Int, bytes: Int) -> ToolWatch.Saved {
        ToolWatch.Saved((0..<tools).map { MCPToolInfo(name: "t\($0)", description: "", size: bytes) })
    }

    func testTheCornerSaysTheTokensSavedElseTheCallsElseTheTools() {
        var overview = emptyOverview
        overview.toolsTotal = 418
        XCTAssertEqual(PanelTopView.number(saved: ToolWatch.Saved(), overview: overview, window: .off)?.label, "tools")
        overview.calls = 8863
        let calls = PanelTopView.number(saved: ToolWatch.Saved(), overview: overview, window: .thirtyDays)
        XCTAssertEqual(calls?.value, "8,863")
        XCTAssertEqual(calls?.label, "calls in 30 days")
        let tokens = PanelTopView.number(saved: saved(37, bytes: 1300), overview: overview, window: .thirtyDays)
        XCTAssertEqual(tokens?.value, "12k")
        XCTAssertEqual(tokens?.label, "tokens saved")
        XCTAssertEqual(tokens?.isAbout, true, "an estimate says so")
        XCTAssertTrue(tokens?.help.contains("37 tools") == true)
        XCTAssertNil(PanelTopView.number(saved: ToolWatch.Saved(), overview: emptyOverview, window: .off), "nothing to say: no 0")
    }

    /// The total left the strip (22 Dec 2026): it is said on hover, with the sort.
    func testTheCallsHeadingSaysTheTotalAndHowToSort() {
        XCTAssertEqual(PanelListHeader.help(window: .thirtyDays, total: 8863),
                       "8,863 calls in 30 days, by the agents mcpock can read. Right-click to sort.")
        XCTAssertEqual(PanelListHeader.help(window: .thirtyDays, total: nil), "Each server's calls in 30 days. Right-click to sort.")
    }

    // MARK: - The strips

    /// The pointer picks the day whose dots are nearest, and never one outside.
    func testTheDayUnderThePointer() {
        let width: CGFloat = 340   // 30 days: a day's middle every 11.55 pt from 2.5
        XCTAssertEqual(StripDays.day(at: 0, width: width, count: 30), 0)
        XCTAssertEqual(StripDays.day(at: -30, width: width, count: 30), 0)
        XCTAssertEqual(StripDays.day(at: 340, width: width, count: 30), 29)
        XCTAssertEqual(StripDays.day(at: 900, width: width, count: 30), 29)
        for day in 0..<30 {
            XCTAssertEqual(StripDays.day(at: StripDays.middle(of: day, width: width, count: 30), width: width, count: 30), day)
        }
        XCTAssertNil(StripDays.day(at: 10, width: width, count: 0))
        XCTAssertEqual(StripDays.day(at: 200, width: width, count: 1), 0)
    }

    /// A day's words are under its dots and stop at the window's two edges.
    func testADaysWordsStayBetweenTheEdges() {
        XCTAssertEqual(StripDays.wordsStart(middle: 170, words: 80, width: 340), 130)
        XCTAssertEqual(StripDays.wordsStart(middle: 2.5, words: 80, width: 340), 0)
        XCTAssertEqual(StripDays.wordsStart(middle: 337.5, words: 80, width: 340), 260)
        XCTAssertEqual(StripDays.wordsStart(middle: 200, words: 400, width: 340), 0, "longer than the strip: from the left edge")
    }

    // MARK: - The Tools tab

    private let tools = ["fetch", "get_tokens", "check_glass", "swiftui"].map { MCPToolInfo(name: $0, description: "") }

    func testUsedFirstByCallsAndAHiddenToolStaysInItsList() {
        let usage = ["fetch": ToolUsage(calls: 5, lastDay: 1), "gettokens": ToolUsage(calls: 9, lastDay: 1)]
        let keyed = Dictionary(usage.map { (UsageStore.toolKey($0.key), $0.value) }, uniquingKeysWith: { first, _ in first })
        let hidden: [String: Set<String>] = ["a": ["swiftui"], "b": ["swiftui"]]
        let lists = CardText.toolLists(tools: tools, usage: keyed, hidden: hidden, labels: [:])
        XCTAssertEqual(lists.used.map(\.tool.name), ["get_tokens", "fetch"])
        XCTAssertEqual(lists.unused.map(\.tool.name), ["check_glass", "swiftui"])
        XCTAssertTrue(lists.unused.last!.hiddenEverywhere, "hidden, and still in Not used, its switch off")
    }

    func testWithNothingCountedEveryToolIsUsedNeverNotUsed() {
        let lists = CardText.toolLists(tools: tools, usage: nil, hidden: [:], labels: [:])
        XCTAssertEqual(lists.used.count, 4)
        XCTAssertTrue(lists.unused.isEmpty)
    }

    func testSearchKeepsOnlyMatchingTools() {
        let lists = CardText.toolLists(tools: tools, usage: [:], hidden: [:], labels: [:], query: "swift")
        XCTAssertEqual((lists.used + lists.unused).map(\.tool.name), ["swiftui"])
    }

    // MARK: - More logos (22 Dec 2026)

    func testHerServersGetTheirLogos() {
        func icon(_ name: String, _ targets: [String] = []) -> ServerIcon { ServerIcons.lookUp(name: name, targets: targets) }
        XCTAssertEqual(icon("googleAnalytics", ["/Users/k/.local/bin/analytics-mcp"]), .asset("server-googleanalytics"))
        XCTAssertEqual(icon("googleSearchConsole"), .asset("server-googlesearchconsole"))
        XCTAssertEqual(icon("gemini-app"), .asset("server-googlegemini"))
        XCTAssertEqual(icon("geminiDocs", ["https://gemini-api-docs-mcp.dev"]), .asset("server-googlegemini"))
        XCTAssertEqual(icon("googleWorkspace"), .asset("server-google"))
        XCTAssertEqual(icon("merchant-api", ["https://merchantapi.googleapis.com/mcp"]), .asset("server-google"))
        XCTAssertEqual(icon("merchant-api-docs", ["https://merchantapi.googleapis.com/devdocs/mcp/"]), .asset("server-google"))
        XCTAssertEqual(icon("postiz", ["https://postiz.example.com/api/mcp"]), .asset("server-postiz"))
        XCTAssertEqual(icon("firecrawl"), .asset("server-firecrawl"))
        XCTAssertEqual(icon("goosedocs"), .asset("server-goose"))
    }

    func testEveryNewLogoIsInTheAssetCatalog() {
        for name in ["googleanalytics", "googlesearchconsole", "googlegemini", "google", "postiz", "firecrawl", "goose"] {
            XCTAssertNotNil(NSImage(named: "server-" + name), name)
        }
    }
}

/// Devin Desktop, Windsurf's new name, keeps its servers in its own file (22 Dec 2026).
final class DevinDesktopTests: XCTestCase {
    func testMcpockReadsDevinDesktopsFile() {
        let devin = AgentRegistry.known.first { $0.label == "Devin Desktop" }
        XCTAssertNotNil(devin)
        XCTAssertTrue(devin?.path.hasSuffix(".config/devin/mcp_config.json") ?? false)
        XCTAssertNotNil(AgentHost.all.first { $0.id == "devin-desktop" })
        XCTAssertNotNil(NSImage(named: "agent-devin"))
    }
}

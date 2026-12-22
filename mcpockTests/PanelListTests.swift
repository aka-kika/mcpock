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

    func testTheToolListSaysNowAndWithEveryToolOn() {
        XCTAssertEqual(CardText.toolListLine(tokens: 315, full: 2500), "Tool list now: about 315 tokens\nWith every tool on: about 2.5k tokens")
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
        XCTAssertEqual(PanelServerRow.callsText(0), "no calls")
        XCTAssertEqual(PanelServerRow.callsText(1), "1 call")
        XCTAssertEqual(PanelServerRow.callsText(1760), "1,760 calls")
    }

    func testTheTopSaysTheWindow() {
        XCTAssertEqual(PanelTopView.callsWords(window: .thirtyDays, count: 16_895), "calls in 30 days")
        XCTAssertEqual(PanelTopView.callsWords(window: .sevenDays, count: 1), "call in 7 days")
        XCTAssertEqual(PanelTopView.callsWords(window: .allTime, count: 3), "calls, all time")
    }

    func testEachDayLightsAtLeastOneDotAndTheBusiestAll() {
        XCTAssertEqual(CallsStrip.lit(0, max: 100), 1)
        XCTAssertEqual(CallsStrip.lit(100, max: 100), CallsStrip.dots)
        XCTAssertEqual(CallsStrip.lit(50, max: 100), 3)
        XCTAssertEqual(CallsStrip.lit(5, max: 0), 1)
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
        XCTAssertEqual(CardText.usedTitle(window: .thirtyDays, hasCounts: false), "Tools")
        XCTAssertEqual(CardText.usedTitle(window: .thirtyDays, hasCounts: true), "Used in 30 days")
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

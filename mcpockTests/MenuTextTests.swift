import XCTest
@testable import mcpock

/// Round 5: what the right-click menus copy, in both tabs.
@MainActor
final class MenuTextTests: XCTestCase {
    private func group(_ state: HealthState, reason: String? = nil) -> ServerGroup {
        ServerGroup(
            name: "tinycast",
            state: state,
            sourceLabels: ["Code"],
            tools: [],
            issues: reason.map { [ServerIssue(label: "Code", reason: $0, command: "tinycast serve")] } ?? [],
            variantCount: 1
        )
    }

    func testCopyErrorIsTheSameReportAsTheCardAndCommandC() {
        let broken = group(.broken, reason: "Spawn error: Command not found: tinycast")
        XCTAssertEqual(MenuText.copyError(for: broken), broken.copyText)
        XCTAssertEqual(MenuText.copyError(for: broken), PanelState.copyText(for: broken))
        let slow = group(.degraded, reason: "Timed out after 10s")
        XCTAssertEqual(MenuText.copyError(for: slow), slow.copyText)
    }

    func testNoCopyErrorWithoutAnError() {
        for state in [HealthState.healthy, .unknown, .paused, .selfManaged] {
            XCTAssertNil(MenuText.copyError(for: group(state)), "\(state)")
        }
    }

    /// Title case in menus.
    func testServerMenuTitles() {
        XCTAssertEqual(MenuText.copyErrorsTitle, "Copy Errors")
        XCTAssertEqual(MenuText.askAgentTitle, "Ask an Agent")
        XCTAssertEqual(MenuText.markAsIntendedTitle, "Mark as Intended")
        XCTAssertEqual(MenuText.unmarkAsIntendedTitle, "Unmark as Intended")
    }

    func testConfigPaths() {
        XCTAssertEqual(MenuText.configPaths(["/Users/k/.hermes/config.yaml", "/Users/k/.hermes/profiles/scribe/config.yaml"]),
                       "/Users/k/.hermes/config.yaml\n/Users/k/.hermes/profiles/scribe/config.yaml")
        XCTAssertEqual(MenuText.configPaths(["/Users/k/.cursor/mcp.json"]), "/Users/k/.cursor/mcp.json")
        XCTAssertEqual(MenuText.copyPathsTitle(count: 1), "Copy Path")
        XCTAssertEqual(MenuText.copyPathsTitle(count: 2), "Copy Paths")
    }

    /// 2026-10-04 ("copy at once all the errors of an agent"): one block
    /// with every problem of that agent, its own errors only.
    func testAgentProblemsCopiesEveryProblemOfThatAgentOnly() throws {
        let board = ServerGroup(
            name: "the-ledger", state: .broken, sourceLabels: ["Code", "Grok"], tools: [],
            issues: [ServerIssue(label: "Code", reason: "No JSON in SSE stream", command: "http://myhost:4340/mcp"),
                     ServerIssue(label: "Grok", reason: "Grok's own error", command: "http://other")],
            variantCount: 2)
        let slow = ServerGroup(
            name: "postiz", state: .degraded, sourceLabels: ["Code (site)"], tools: [],
            issues: [ServerIssue(label: "Code (site)", reason: "Timed out after 10s", command: "postiz-mcp")],
            variantCount: 1)
        let section = AgentSection(agent: "Code", paths: ["/Users/k/.claude.json"], servers: [
            AgentServer(name: "the-ledger", state: .broken, note: "Protocol error", rank: 0),
            AgentServer(name: "postiz", state: .degraded, note: "Slow", rank: 1),
            AgentServer(name: "wigolo", state: .healthy, note: "Grok has a different setup", rank: 2),
            AgentServer(name: "fine", state: .healthy, note: nil, rank: nil),
        ])
        let text = try XCTUnwrap(MenuText.agentProblems(section, groups: ["the-ledger": board, "postiz": slow]))
        XCTAssertTrue(text.hasPrefix(ServerGroup.reportPreamble(plural: true)))
        XCTAssertTrue(text.contains("Config: /Users/k/.claude.json"))
        XCTAssertTrue(text.contains("- Code: No JSON in SSE stream\n  command: http://myhost:4340/mcp"))
        XCTAssertTrue(text.contains("- Code (site): Timed out after 10s"), "a project-scoped declaration is the agent's own")
        XCTAssertTrue(text.contains("MCP server: wigolo\nStatus: healthy\n- Grok has a different setup"))
        XCTAssertFalse(text.contains("Grok's own error"), "never another agent's error")
        XCTAssertFalse(text.contains("MCP server: fine"))
    }

    func testNoAgentProblemsWhenNothingNeedsYou() {
        let section = AgentSection(agent: "Code", paths: [], servers: [
            AgentServer(name: "fine", state: .healthy, note: nil, rank: nil),
        ])
        XCTAssertNil(MenuText.agentProblems(section, groups: [:]))
    }

    // MARK: - A server's menu: grey, never gone (Kika, 23 Dec 2026)

    func testTheMenuIsTheSameForEveryServer() {
        func titles(_ group: ServerGroup) -> [[String]] {
            ServerMenu.groups(for: group, isPinned: false, isHidden: false).map { $0.map(\.item.title) }
        }
        let expected = [["Check Again", "Pause Checks", "Pin to Top"], ["Allow This File", "Mark as Intended"],
                        ["Copy Errors", "Ask an Agent"], ["Hide This Server"]]
        for state in [HealthState.healthy, .degraded, .broken] {
            XCTAssertEqual(titles(group(state)), expected, "\(state)")
        }
    }

    func testWhatAServerCantUseIsGrey() {
        func grey(_ group: ServerGroup) -> [String] {
            ServerMenu.groups(for: group, isPinned: true, isHidden: true).flatMap { $0 }.filter { !$0.isUsable }.map(\.item.title)
        }
        XCTAssertEqual(grey(group(.healthy)), ["Allow This File", "Mark as Intended", "Copy Errors", "Ask an Agent"])
        XCTAssertEqual(grey(group(.broken)), ["Allow This File", "Mark as Intended"])
        XCTAssertTrue(grey(group(.paused)).contains("Check Again"))
        XCTAssertFalse(grey(group(.off)).contains("Unpin"), "a pin can always go")
        let off = ServerMenu.groups(for: group(.off), isPinned: false, isHidden: false).flatMap { $0 }
        XCTAssertEqual(off.first { $0.item == .pin }?.isUsable, false, "off everywhere: it waits in its fold")
        let last = ServerMenu.groups(for: group(.healthy), isPinned: true, isHidden: true).last
        XCTAssertEqual(last, [ServerMenu.Entry(item: .show, isUsable: true)], "a hidden server is offered back")
    }
}

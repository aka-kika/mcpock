import XCTest
@testable import mcpock

/// The live map (redesign, 22 Dec 2026): what goes where, what a press lights
/// up, and where it all stands in the panel.
final class MapModelTests: XCTestCase {
    private func src(_ agent: String, _ state: HealthState = .healthy, reason: String? = nil,
                     folder: String? = nil) -> GroupSource {
        let label = folder.map { "\(agent) (\(MapModel.folderName($0)))" } ?? agent
        var source = GroupSource(
            configID: "\(label)-\(UUID().uuidString)", label: label, agent: agent,
            path: "/Users/k/.\(agent.lowercased()).json", transport: .stdio, target: "npx s",
            envKeys: [], headerKeys: [], state: state, failureReason: reason
        )
        source.folder = folder
        return source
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

    private func build(_ groups: [ServerGroup], connectors: [ClaudeConnector] = [],
                       online: [MapModel.OnlineInput] = []) -> MapModel {
        MapModel.build(groups: groups, sections: AgentSections.build(groups: groups), connectors: connectors, online: online)
    }

    private var sample: [ServerGroup] {
        [
            group("github", [src("Code"), src("Cursor")]),
            group("sentry", [src("Codex", .broken, reason: "Non-zero exit (1) — Error: boom")]),
            group("memory", [src("Cursor")]),
            group("shopify", [src("Code", folder: "/Users/k/ISRAEL")]),
            group("terraform", [src("Code", folder: "/Users/k/fmd"), src("Code", folder: "/Users/k/ISRAEL")]),
        ]
    }

    // MARK: - What goes where

    func testServersOnlyInFoldersStandInTheirFoldersBlock() {
        let model = build(sample)
        XCTAssertEqual(model.groups.first?.kind, .everywhere)
        XCTAssertEqual(Set(model.groups[0].squares), ["s:github", "s:sentry", "s:memory"])
        // A folder is a block of squares, never an agent of its own.
        XCTAssertEqual(model.agents.map(\.id).sorted(), ["Code", "Codex", "Cursor"])
        let israel = model.groups.first { $0.kind == .folder(path: "/Users/k/ISRAEL") }
        XCTAssertEqual(israel?.title, "ISRAEL")
        XCTAssertEqual(israel?.squares, ["s:shopify"])
        // A server in two folders stands in the first and is listed under both.
        let fmd = model.groups.first { $0.kind == .folder(path: "/Users/k/fmd") }
        XCTAssertEqual(fmd?.squares, ["s:terraform"])
        XCTAssertEqual(model.squares(inFolder: "/Users/k/ISRAEL").map(\.name).sorted(), ["shopify", "terraform"])
    }

    func testAServerAnAgentAlsoHasEverywhereIsNotInAFolder() {
        let model = build([group("notion", [src("Code", folder: "/Users/k/shop"), src("Cursor")])])
        XCTAssertEqual(model.groups.count, 1)
        XCTAssertEqual(model.squares["s:notion"]?.folders, [])
    }

    func testProblemsComeFirstAndFillNeedsYou() {
        let model = build(sample)
        XCTAssertEqual(model.groups[0].squares.first, "s:sentry")
        XCTAssertEqual(model.needs, ["s:sentry"])
        XCTAssertEqual(model.agents.first { $0.id == "Codex" }?.mark, .broken)
        XCTAssertNil(model.agents.first { $0.id == "Cursor" }?.mark)
    }

    func testEachAgentKnowsItsSquares() {
        let model = build(sample)
        XCTAssertEqual(Set(model.agents.first { $0.id == "Code" }?.squares ?? []), ["s:github", "s:shopify", "s:terraform"])
        XCTAssertEqual(model.agents.first { $0.id == "Cursor" }?.squares.sorted(), ["s:github", "s:memory"])
    }

    func testConnectorsAreTheAccountsBlockAndNeedYouAfterServers() {
        let connectors = [
            ClaudeConnector(name: "Gmail", host: "gmail.mcp.claude.com", state: .connected),
            ClaudeConnector(name: "Linear", host: "mcp.linear.app", state: .needsSignIn),
        ]
        let model = build(sample, connectors: connectors)
        let account = model.agents.last
        XCTAssertEqual(account?.id, MapModel.accountID)
        XCTAssertEqual(account?.kind, .account)
        XCTAssertEqual(account?.mark, .degraded)
        let block = model.groups.first { $0.kind == .account }
        XCTAssertEqual(block?.title, "claude.ai")
        XCTAssertEqual(block?.squares, ["c:Linear", "c:Gmail"])
        // The handoff (18 Dec): a connector that needs her is in Needs you, after the servers.
        XCTAssertEqual(model.needs, ["s:sentry", "c:Linear"])
    }

    func testANameTypedForAnAgentOnlineIsItsBlock() {
        let chatgpt = ManagedOnline.all.first { $0.id == "chatgpt" }!
        let servers = ManagedOnline.servers("notion, crm https://crm.example.com/mcp")
        let input = MapModel.OnlineInput(agent: chatgpt, servers: servers,
                                         checks: ["https://crm.example.com/mcp": ManagedOnlineCheck(state: .notAnswering, reason: "timed out")])
        let model = build(sample, online: [input])
        let agent = model.agents.last
        XCTAssertEqual(agent?.kind, .online)
        XCTAssertEqual(agent?.squares.count, 2)
        XCTAssertEqual(model.squares["o:chatgpt:crm"]?.state, .broken)
        XCTAssertEqual(model.squares["o:chatgpt:notion"]?.state, .selfManaged)
        XCTAssertTrue(model.needs.contains("o:chatgpt:crm"))
    }

    // MARK: - What a press lights up

    func testNothingPressedDrawsOnlyTheProblemLines() {
        let lines = build(sample).lines(for: nil)
        XCTAssertEqual(lines.map(\.square), ["s:sentry"])
        XCTAssertFalse(lines[0].lit)
    }

    func testAnAgentLightsItsLinesAndSquares() {
        let model = build(sample)
        let lines = model.lines(for: .agent("Cursor"))
        XCTAssertEqual(Set(lines.filter(\.lit).map(\.square)), ["s:github", "s:memory"])
        // The problem line stays, unlit, so it is still there to see.
        XCTAssertEqual(lines.filter { !$0.lit }.map(\.square), ["s:sentry"])
        XCTAssertEqual(model.lit(.agent("Cursor"))?.squares, ["s:github", "s:memory"])
    }

    func testASquareLightsItsAgents() {
        let model = build(sample)
        XCTAssertEqual(model.lit(.square("s:github"))?.agents, ["Code", "Cursor"])
        XCTAssertEqual(Set(model.lines(for: .square("s:github")).filter(\.lit).map(\.agent)), ["Code", "Cursor"])
    }

    func testAFolderLightsEveryServerInIt() {
        let model = build(sample)
        XCTAssertEqual(model.lit(.folder("/Users/k/ISRAEL"))?.squares, ["s:shopify", "s:terraform"])
        XCTAssertEqual(model.lit(.folder("/Users/k/ISRAEL"))?.agents, ["Code"])
    }

}

/// What a claude.ai connector says and copies (handoff 18 Dec 2026).
final class ConnectorTextTests: XCTestCase {
    func testASignInSaysWhereAndWhat() {
        let linear = ClaudeConnector(name: "Linear", host: "mcp.linear.app", state: .needsSignIn, said: "! Needs authentication")
        let step = ConnectorText.step(for: linear)
        XCTAssertEqual(step, "Sign in to Linear again on claude.ai: Customize > Connectors. Then type /mcp in Claude Code to see it connected.")
        let copy = ConnectorText.copyText(linear)
        XCTAssertTrue(copy.contains("claude.ai connector: Linear"))
        XCTAssertTrue(copy.contains("Address: mcp.linear.app"))
        XCTAssertTrue(copy.contains("Claude Code said: ! Needs authentication"))
        XCTAssertTrue(copy.contains("What to do: Sign in to Linear"))
        XCTAssertTrue(ConnectorText.askAgentText(linear).hasPrefix("This is from mcpock"))
    }

    func testAConnectedOneHasNoStep() {
        XCTAssertNil(ConnectorText.step(for: ClaudeConnector(name: "Gmail", host: "gmail.mcp.claude.com", state: .connected)))
    }

    func testTheParserKeepsWhatClaudeCodeSaid() {
        let out = ClaudeConnectors.parse("claude.ai Linear: https://mcp.linear.app/mcp - ! Needs authentication\n")
        XCTAssertEqual(out.first?.said, "! Needs authentication")
        XCTAssertEqual(out.first?.state, .needsSignIn)
    }
}

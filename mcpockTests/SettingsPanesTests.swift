import XCTest
@testable import mcpock

/// The pure parts of the v1.5 Preferences panes: the "Show as" three-way
/// control's model, the Servers footer line, and the Agents pane's list.
/// Monitor-backed cases use a throwaway defaults suite, because the test host
/// is the app and `.standard` would be the real preferences.
@MainActor
final class SettingsPanesTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suite = "mcpock.tests.settings-panes.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.retireSuite(named: suite)
        super.tearDown()
    }

    // MARK: - Show as

    // MARK: - Agents

    private func group(_ name: String, sources: [(agent: String, path: String)]) -> ServerGroup {
        var group = ServerGroup(
            name: name,
            state: .healthy,
            sourceLabels: sources.map(\.agent),
            tools: [],
            issues: [],
            variantCount: sources.count
        )
        group.sources = sources.enumerated().map { index, source in
            GroupSource(
                configID: "\(name)-\(index)",
                label: source.agent,
                agent: source.agent,
                path: source.path,
                transport: .stdio,
                target: "npx x",
                envKeys: [],
                headerKeys: [],
                state: .healthy,
                failureReason: nil
            )
        }
        return group
    }

    func testAgentsAreDeduplicatedAndSortedWithTheirPaths() {
        let groups = [
            group("reed-md", sources: [("Cursor", "/u/.cursor/mcp.json"), ("Code", "/u/.claude.json")]),
            group("waypoint", sources: [("Cursor", "/u/.cursor/mcp.json"), ("Hermes", "/u/.hermes/config.yaml")]),
            group("feed", sources: [("Hermes · scribe", "/u/.hermes/scribe/config.yaml")]),
        ]
        let entries = SettingsAgentsPane.entries(from: groups)
        XCTAssertEqual(entries.map(\.agent), ["Code", "Cursor", "Hermes"])
        XCTAssertEqual(entries.map(\.serverCount), [1, 2, 2])
        XCTAssertEqual(entries[1].paths, ["/u/.cursor/mcp.json"], "one path, however many servers use it")
        XCTAssertEqual(entries[2].paths, ["/u/.hermes/config.yaml", "/u/.hermes/scribe/config.yaml"],
                       "a scanned folder label folds into its agent, its file kept")
    }

    func testProjectScopedLabelsCountOncePerAgent() {
        let groups = [
            group("eventkit", sources: [("Code (AppA)", "/u/.claude.json"), ("Code (AppB)", "/u/.claude.json")]),
        ]
        let entries = SettingsAgentsPane.entries(from: groups)
        XCTAssertEqual(entries.map(\.agent), ["Code"])
        XCTAssertEqual(entries[0].serverCount, 1)
        XCTAssertEqual(entries[0].paths, ["/u/.claude.json"])
    }

    func testEmptyPathsAreLeftOut() {
        let groups = [group("x", sources: [("Goose", "")])]
        let entries = SettingsAgentsPane.entries(from: groups)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].paths, [])
        XCTAssertTrue(SettingsAgentsPane.entries(from: []).isEmpty)
    }

    /// Round 6: aka sits at the bottom here too.
    func testAkaIsListedLast() {
        let groups = [
            group("recipes", sources: [("aka", "/u/pipali"), ("Cursor", "/u/.cursor/mcp.json"), ("Zed", "/u/zed.json")]),
        ]
        XCTAssertEqual(SettingsAgentsPane.entries(from: groups).map(\.agent), ["Cursor", "Zed", "aka"])
    }

    // MARK: - The one Agents page (23 Dec 2026)

    private func rows(_ groups: [ServerGroup], empty: [String] = [], hosts: [String] = [],
                      targets: [String] = ["Other agents"]) -> [SettingsAgentRow] {
        SettingsAgentsPane.rows(
            entries: SettingsAgentsPane.entries(from: groups, emptyAgents: empty),
            hostsHere: AgentHost.all.filter { hosts.contains($0.id) },
            targetsHere: ConnectSnippets.targets.filter { targets.contains($0.name) },
            home: URL(fileURLWithPath: "/nowhere")
        )
    }

    func testEachAgentHasOneRow() {
        let groups = [
            group("reed", sources: [("Code", "/u/.claude.json"), ("Cursor", "/u/.cursor/mcp.json"), ("aka", "/u/aka")]),
            group("feed", sources: [("Continue", "/u/.continue/config.json")]),
        ]
        let rows = rows(groups, hosts: ["claude-code", "cursor", "goose"], targets: ["Cline", "aka", "Other agents"])
        XCTAssertEqual(rows.map(\.name), ["Claude Code", "Cline", "Continue", "Goose", "Grok Build", "aka", "Other agents"],
                       "found or only installed, once each; aka and Other agents last")
        XCTAssertEqual(rows.map { $0.host?.id }, ["claude-code", nil, nil, "goose", "cursor", nil, nil])
        XCTAssertEqual(rows.filter { $0.target != nil }.map(\.name), ["Cline", "aka", "Other agents"])
    }

    func testAnAgentsSecondLine() {
        let groups = [
            group("a", sources: [("Cursor", "/u/.cursor/mcp.json"), ("Hermes", "/u/.hermes/config.yaml"), ("Goose", "")]),
            group("b", sources: [("Cursor", "/u/.cursor/mcp.json"), ("Hermes · scribe", "/u/.hermes/scribe/config.yaml")]),
        ]
        let lines = Dictionary(uniqueKeysWithValues: rows(groups, empty: ["Grok Bot"], hosts: ["codex"])
            .map { ($0.name, SettingsAgentsPane.line($0)) })
        XCTAssertEqual(lines["Grok Build"], "2 servers · /u/.cursor/mcp.json")
        XCTAssertEqual(lines["Hermes"], "2 servers · 2 config files")
        XCTAssertEqual(lines["Goose"], "1 server")
        XCTAssertEqual(lines["Codex / ChatGPT desktop"], "No servers yet")
        XCTAssertEqual(lines["Grok Bot"], AgentRegistry.notVisibleHere)
        XCTAssertEqual(lines["Other agents"], "Anything else that reads JSON")
    }

    /// Codex reads as "Codex / ChatGPT desktop": one row all the same, found
    /// or only installed.
    func testNoAgentComesTwice() {
        let everyone = AgentRegistry.known.map(\.label)
        let groups = [group("x", sources: everyone.map { ($0, "/u/\($0)") })]
        for groups in [groups, []] {
            let found = rows(groups, hosts: AgentHost.all.map(\.id), targets: ["Cline", "aka", "Other agents"])
            for host in AgentHost.all {
                XCTAssertEqual(found.filter { $0.host?.id == host.id }.count, 1, host.name)
            }
            XCTAssertEqual(Set(found.map(\.name)).count, found.count)
        }
        XCTAssertTrue(rows([], hosts: ["codex"]).contains { $0.name == "Codex / ChatGPT desktop" })
    }
}

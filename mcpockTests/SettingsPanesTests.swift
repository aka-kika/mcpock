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
}

import XCTest
@testable import mcpock

/// Cursor became Grok Build on 30 Nov 2026 (Kika, 23 Dec: "let's rename").
/// People read the new name everywhere; the stored label, the file and the
/// logo stay, so pins, counts and choices survive.
final class GrokBuildNameTests: XCTestCase {
    func testTheNewNameOverTheOldLabel() {
        XCTAssertEqual(AgentBadge.displayLabel("Cursor"), "Grok Build")
        XCTAssertEqual(AgentBadge.displayLabel("Cursor (site)"), "Grok Build (site)")
        XCTAssertEqual(AgentBadge.displayLabel("Grok"), "Grok", "the terminal agent keeps its own name")
        XCTAssertEqual(AgentBadge.displayLabel("Grok Bot"), "Grok Bot")
        XCTAssertEqual(AgentRegistry.known.first { $0.label == "Cursor" }?.path.hasSuffix("/.cursor/mcp.json"), true)
        XCTAssertEqual(CardText.agentLabel(forDisplay: "Grok Build"), "Cursor", "back to the label its logo is under")
        XCTAssertEqual(CardText.agentLabel(forDisplay: "Grok Build (MyApp)"), "Cursor (MyApp)", "in a project too")
        XCTAssertEqual(AgentBadge.forLabel(CardText.agentLabel(forDisplay: "Grok Build (MyApp)")).logoName, "agent-cursor")
        XCTAssertEqual(CardText.agentLabel(forDisplay: "Grok"), "Grok", "the terminal agent keeps its own name")
        XCTAssertEqual(HealthMonitor.widgetLogo("Grok Build"), "agent-cursor", "its maker kept the cube")
        XCTAssertEqual(HealthMonitor.widgetLogo("Grok"), "agent-grok")
    }

    /// One row on the Agents page, found under both names, with Connect.
    func testOneRowOnTheAgentsPage() throws {
        let host = try XCTUnwrap(AgentHost.all.first { $0.id == "cursor" })
        XCTAssertTrue(host.detect.contains("/Applications/Grok Build.app"))
        XCTAssertTrue(host.detect.contains("/Applications/Cursor.app"), "a copy that was not updated yet")
        let targets = ConnectSnippets.targets.filter { target in !AgentHost.all.contains { $0.name == target.name } }
        for entries in [[SettingsAgentEntry(agent: "Cursor", paths: ["/Users/k/.cursor/mcp.json"], serverCount: 3)], []] {
            let rows = SettingsAgentsPane.rows(entries: entries, hostsHere: [host], targetsHere: targets,
                                               home: URL(fileURLWithPath: "/Users/k"))
            XCTAssertEqual(rows.filter { $0.name == "Grok Build" }.count, 1)
            XCTAssertFalse(rows.contains { $0.name.contains("Cursor") })
            XCTAssertEqual(rows.first { $0.name == "Grok Build" }?.host?.id, "cursor")
        }
        for connect in [true, false] {
            let text = SettingsAgentsPane.doneText(host, connect: connect)
            XCTAssertTrue(text.contains("Grok Build"), text)
            XCTAssertFalse(text.contains("Cursor"), text)
        }
    }

    /// The app still introduces itself to servers as "cursor-vscode", its
    /// terminal agent as "grok-shell".
    func testAnAskSaysWhoAsked() {
        for client in ["cursor-vscode", "Cursor", "grok-build"] { XCTAssertEqual(AgentAsk.agentLabel(client), "Grok Build", client) }
        XCTAssertEqual(AgentAsk.agentLabel("grok-shell"), "Grok")
    }

    /// Grok Build moved its chats to a store mcpock can't read: its calls are
    /// "not known" from then on, never a made-up 0.
    @MainActor
    func testCallsAreNotKnownOnceTheHistoryMoved() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let database = folder.appendingPathComponent("state.vscdb")
        let reader = CursorUsageReader(databasePath: database.path)
        XCTAssertFalse(reader.hasRecord, "no history at all")
        try Data().write(to: database)
        XCTAssertTrue(reader.hasRecord)
        XCTAssertTrue(UsageStore(readers: [reader], directory: folder).hasReader(for: "Cursor"))
        try Data("{}".utf8).write(to: folder.appendingPathComponent(CursorUsageReader.movedFileName))
        XCTAssertFalse(reader.hasRecord, "the old file may stay behind")
        XCTAssertFalse(UsageStore(readers: [reader], directory: folder).hasReader(for: "Cursor"))
    }

    func testTheWebRowAndTheSetupPromptSayIt() {
        XCTAssertEqual(ManagedOnline.all.first { $0.id == "cursor" }?.name, "Grok Build web")
        let prompt = ConnectSnippets.claudeSetupPrompt(path: "/Applications/mcpock.app/Contents/Helpers/mcpock-mcp")
        XCTAssertTrue(prompt.contains("- Grok Build: ~/.cursor/mcp.json"), prompt)
        XCTAssertFalse(prompt.contains("Cursor"), prompt)
    }
}

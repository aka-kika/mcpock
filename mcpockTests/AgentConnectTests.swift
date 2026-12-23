import XCTest
@testable import mcpock

/// Settings > Agents' rows (1.10.7): whether each agent already has mcpock, read on a
/// temporary home folder, and the line to paste. Read-only: nothing is ever written.
final class AgentConnectTests: XCTestCase {
    private var home: URL!
    /// A helper that is there: a line that names a missing one does not read Connected.
    private var helper: String { home.appendingPathComponent("mcpock-mcp").path }

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("mcpock-home-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try Data().write(to: URL(fileURLWithPath: helper))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    private func write(_ text: String, _ rel: String) throws {
        let url = home.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func host(_ id: String) throws -> AgentHost { try XCTUnwrap(AgentHost.all.first { $0.id == id }) }

    func testStatusReadsEachFormat() throws {
        try write(#"{"mcpServers": {"other": {"command": "x"}}}"#, ".cursor/mcp.json")
        XCTAssertEqual(try host("cursor").status(home: home), .notConnected)
        try write("// mine\n{ \"mcpServers\": { \"mcpock\": { \"command\": \"x\" }, } }\n", ".cursor/mcp.json")
        XCTAssertEqual(try host("cursor").status(home: home), .connected, "comments and trailing commas read too")

        try write(#"{"mcp": {"mcpock": {"type": "local", "command": ["x"], "enabled": true}}}"#, ".config/opencode/opencode.json")
        XCTAssertEqual(try host("opencode").status(home: home), .connected)
        try write(#"{"mcpServers": {"mcpock": {"command": "x"}}, "projects": {}}"#, ".claude.json")
        XCTAssertEqual(try host("claude-code").status(home: home), .connected)

        try write("[models]\ndefault = \"x\"\n\n[mcp_servers.mcpock]\ncommand = \"x\"\n", ".grok/config.toml")
        XCTAssertEqual(try host("grok").status(home: home), .connected)
        try write("model: x\nmcp_servers:\n  waypoint:\n    command: /w\n", ".hermes/config.yaml")
        XCTAssertEqual(try host("hermes").status(home: home), .notConnected)
        try write("extensions:\n  mcpock:\n    enabled: true\n    type: stdio\n    cmd: x\n", ".config/goose/config.yaml")
        XCTAssertEqual(try host("goose").status(home: home), .connected)

        XCTAssertEqual(try host("kimi-code").status(home: home), .notInstalled)
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".kimi-code"), withIntermediateDirectories: true)
        XCTAssertEqual(try host("kimi-code").status(home: home), .notConnected, "the agent's folder is enough")
    }

    /// mcpock added to Claude Code inside one project only: every other folder
    /// is without it, so Settings offers Connect (review 23 Dec 2026; r3 7642
    /// had it read Connected, and then there was no way to add it everywhere).
    func testClaudeCodeInOneProjectOnlyStillGetsConnect() throws {
        try write(#"{"mcpServers": {}, "projects": {"/u/app": {"mcpServers": {"mcpock": {"command": "x"}}}}}"#, ".claude.json")
        XCTAssertEqual(try host("claude-code").status(home: home), .notConnected)
        XCTAssertFalse(try host("claude-code").hasOwnEntry(home: home))
        try write("mcp_servers:\n  mcpock:\n    command: /x\n    enabled: False\n", ".hermes/config.yaml")
        XCTAssertEqual(try host("hermes").status(home: home), .turnedOff)
    }

    /// Review 2026-10-17 #15: a switched-off entry read "Connected", and
    /// OpenCode's opencode.jsonc was never read.
    func testSwitchedOffEntryAndJSONCFile() throws {
        try write(#"{"mcpServers": {"mcpock": {"command": "x", "disabled": true}}}"#, ".cursor/mcp.json")
        XCTAssertEqual(try host("cursor").status(home: home), .turnedOff)
        try write(#"{"mcp": {"mcpock": {"type": "local", "command": ["x"], "enabled": false}}}"#, ".config/opencode/opencode.json")
        XCTAssertEqual(try host("opencode").status(home: home), .turnedOff)
        try write("[mcp_servers.mcpock]\ncommand = \"x\"\nenabled = false\n", ".grok/config.toml")
        XCTAssertEqual(try host("grok").status(home: home), .turnedOff)
        try write("mcp_servers:\n  mcpock:\n    command: x\n    enabled: false\n", ".hermes/config.yaml")
        XCTAssertEqual(try host("hermes").status(home: home), .turnedOff)
        try write("extensions:\n  mcpock:\n    enabled: false\n    type: stdio\n    cmd: x\n", ".config/goose/config.yaml")
        XCTAssertEqual(try host("goose").status(home: home), .turnedOff)

        try FileManager.default.removeItem(at: home.appendingPathComponent(".config/opencode/opencode.json"))
        try write("// mine\n{ \"mcp\": { \"mcpock\": { \"type\": \"local\", \"command\": [\"x\"] }, } }\n",
                  ".config/opencode/opencode.jsonc")
        XCTAssertEqual(try host("opencode").status(home: home), .connected)
        XCTAssertEqual(try host("opencode").fileURL(home: home).lastPathComponent, "opencode.jsonc")
    }

    /// An entry whose helper is gone (mcpock was moved, deleted or is in the Trash) starts nothing.
    func testAnEntryWhoseHelperIsGoneIsNotConnected() throws {
        let trashed = home.appendingPathComponent(".Trash/mcpock.app/mcpock-mcp")
        try FileManager.default.createDirectory(at: trashed.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: trashed)
        for agent in AgentHost.all {
            for (path, wanted) in [(helper, AgentHost.Status.connected), ("/nowhere/mcpock-mcp", .notConnected), (trashed.path, .notConnected)] {
                let text = agent.format.isClaudeCode ? "{\"mcpServers\": {\"mcpock\": {\"command\": \"\(path)\", \"args\": []}}}" : agent.setup(helper: path)
                try write(text, agent.file)
                XCTAssertEqual(agent.status(home: home), wanted, "\(agent.name): \(path)")
            }
        }
    }

    func testReadingNeverChangesAFile() throws {
        let text = "// mine\n{ \"mcpServers\": {} }\n"
        try write(text, ".cursor/mcp.json")
        _ = try host("cursor").status(home: home)
        XCTAssertEqual(try String(contentsOf: home.appendingPathComponent(".cursor/mcp.json"), encoding: .utf8), text)
        let names = try FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent(".cursor").path)
        XCTAssertEqual(names, ["mcp.json"], "no copies, no new files")
    }

    /// Each line, pasted into an empty file, is read back by mcpock's own scan.
    func testEachLineIsWhatTheScanReads() throws {
        for agent in AgentHost.all {
            let line = agent.setup(helper: helper)
            switch agent.format {
            case .claudeCode:
                XCTAssertEqual(line, "claude mcp add --scope user mcpock -- \(helper)")
            case .json:
                let entries = try XCTUnwrap(JSONConfigShape.parse(line), agent.name)
                XCTAssertEqual(entries.first { $0.name == "mcpock" }?.entry["command"] as? String, helper, agent.name)
            case .toml:
                XCTAssertEqual(MCPServersTOML.servers(fromTOML: line)["mcpock"]?["command"] as? String, helper, agent.name)
            case .yaml(_, .goose):
                XCTAssertEqual(GooseConfig.servers(fromYAML: line)["mcpock"]?["command"] as? String, helper)
            case .yaml(_, .hermes):
                XCTAssertEqual(MCPServersYAML.servers(fromYAML: line)["mcpock"]?["command"] as? String, helper)
            }
            try write(line, agent.file)
            if !agent.format.isClaudeCode {
                XCTAssertEqual(agent.status(home: home), .connected, "\(agent.name): a pasted line reads connected")
            }
        }
    }

    func testOnlyAgentsWithoutARowKeepPlainCopyRows() {
        XCTAssertEqual(SettingsAgentsPane.otherTargets.map(\.name), ["Cline", "aka", "Other agents"])
    }

    /// r3 92d4: Grok loads only servers with enabled = true, so its line has it.
    func testSetupPromptGivesGrokEnabledTrue() throws {
        let prompt = ConnectSnippets.claudeSetupPrompt(path: "/Applications/mcpock.app/Contents/MacOS/mcpock-mcp")
        let grok = try XCTUnwrap(prompt.range(of: "- Grok (TOML)"))
        let goose = try XCTUnwrap(prompt.range(of: "- Goose:", range: grok.upperBound..<prompt.endIndex))
        XCTAssertTrue(prompt[grok.upperBound..<goose.lowerBound].contains("enabled = true"))
        XCTAssertFalse(prompt.contains("TOML (Codex, Grok)"))
    }

    /// r3 102c: run from the disk image, the helper path would die on eject.
    func testDiskImageAndTranslocatedPathsAreTemporary() {
        XCTAssertTrue(ConnectSnippets.isTemporaryLocation("/Volumes/mcpock/mcpock.app/Contents/Helpers/mcpock-mcp"))
        XCTAssertTrue(ConnectSnippets.isTemporaryLocation(
            "/private/var/folders/x/AppTranslocation/ABC/d/mcpock.app/Contents/Helpers/mcpock-mcp"))
        XCTAssertFalse(ConnectSnippets.isTemporaryLocation("/Applications/mcpock.app/Contents/Helpers/mcpock-mcp"))
    }
}

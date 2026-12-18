import XCTest
@testable import mcpock

final class AgentRegistryTests: XCTestCase {
    func testRegistryCoversKnownAgentsWithAbsolutePaths() {
        let byLabel = Dictionary(AgentRegistry.known.map { ($0.label, $0) }, uniquingKeysWith: { first, _ in first })
        for label in ["Code", "Claude Desktop", "Cursor", "Grok", "Goose", "Hermes", "Kimi Code", "OpenCode"] {
            XCTAssertNotNil(byLabel[label], "registry must include \(label)")
        }
        // 1.5.1: MiniMax loads only ~/.minimax/mcp.json; ~/.minimax/mcp/mcp.json is not its config.
        let minimax = AgentRegistry.known.filter { $0.label == "MiniMax" }
        XCTAssertEqual(minimax.map(\.path), [(NSHomeDirectory() as NSString).appendingPathComponent(".minimax/mcp.json")])
        XCTAssertFalse(AgentRegistry.known.contains { $0.path.hasSuffix("/.minimax/mcp/mcp.json") })
        for agent in AgentRegistry.known {
            XCTAssertTrue(agent.path.hasPrefix("/"), "paths must be absolute: \(agent.path)")
        }
        XCTAssertEqual(byLabel["Grok"]?.shape.id, "mcp-servers-toml")
        XCTAssertEqual(byLabel["Codex"]?.shape.id, "mcp-servers-toml")
        XCTAssertEqual(byLabel["Goose"]?.shape.id, "goose-yaml")
        XCTAssertEqual(byLabel["Hermes"]?.shape.id, "mcp-servers-yaml")
        XCTAssertEqual(byLabel["Cursor"]?.shape.id, "json")
        XCTAssertFalse(AgentRegistry.known.contains { $0.label == "Neve" || $0.path.contains("/neve/") },
                       "Neve is gone (round 5): a dead tool, removed from the registry")
    }

    /// Muse Code, Meta's terminal agent: its user settings, a JSON file with
    /// `mcpServers`, read with its own name and mark.
    func testMuseCodeIsAKnownAgent() throws {
        let muse = try XCTUnwrap(AgentRegistry.known.first { $0.label == "Muse Code" })
        XCTAssertTrue(muse.path.hasSuffix("/.config/muse/settings.json"))
        XCTAssertEqual(muse.shape.id, ConfigShape.json.id)
        XCTAssertEqual(AgentBadge.forLabel("Muse Code").logoName, "agent-muse")
        XCTAssertEqual(AgentBadge.forLabel("Muse Code (shop)").logoName, "agent-muse")
        XCTAssertEqual(AgentBadge.logoName(forAgent: "muse"), "agent-muse")
        XCTAssertEqual(AgentBadge.forLabel("Muse Code").monogram, "Mu")
        XCTAssertNotNil(NSImage(named: "agent-muse"), "the mark is in the asset catalog")
        XCTAssertEqual(AgentAsk.agentLabel("muse-code"), "Muse Code")
        XCTAssertTrue(AgentHost.all.contains { $0.id == "muse-code" && $0.file == ".config/muse/settings.json" })
    }

    /// What `muse mcp add` writes (Muse Code 1.4.28): a stdio entry and a
    /// streamable-HTTP one with a header that names a variable.
    func testMuseCodeEntriesAreRead() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mcpock-muse-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("settings.json")
        try """
        {"schema_version": 1, "model": "x",
         "mcpServers": {
           "demo-http": {"headers": {"Authorization": "Bearer ${DEMO_TOKEN}", "X-Test": "1"},
                         "type": "streamable-http", "url": "https://example.com/mcp"},
           "demo-stdio": {"args": ["--flag"], "command": "/usr/bin/true", "env": {"FOO": "bar"},
                          "env_vars": ["HOME"], "type": "stdio"}}}
        """.write(to: file, atomically: true, encoding: .utf8)
        let configs = ConfigDiscovery.discover(
            registry: [KnownAgent(label: "Muse Code", path: file.path, shape: .json)], scanRoots: [])
            .sorted { $0.name < $1.name }
        XCTAssertEqual(configs.map(\.name), ["demo-http", "demo-stdio"])
        XCTAssertEqual(configs[0].transport, .http)
        XCTAssertEqual(configs[0].url, "https://example.com/mcp")
        XCTAssertEqual(configs[0].headers["Authorization"], "Bearer ${DEMO_TOKEN}")
        XCTAssertEqual(configs[1].transport, .stdio)
        XCTAssertEqual(configs[1].command, "/usr/bin/true")
        XCTAssertEqual(configs[1].args, ["--flag"])
        XCTAssertEqual(configs[1].source.label, "Muse Code")
    }
}

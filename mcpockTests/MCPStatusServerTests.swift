import XCTest
@testable import mcpock

/// Round 7: the `mcpock-mcp` helper. Its answers from a fixture status file,
/// the JSON-RPC handler, and one end-to-end run of the real bundled binary.
final class MCPStatusServerTests: XCTestCase {
    /// A small status file as the app writes it: one broken, one sign-in,
    /// one differs, one fine, one hidden broken.
    static let fixtureJSON = """
    {
      "appVersion" : "1.5.0",
      "checkEverySeconds" : 300,
      "checking" : false,
      "counts" : { "broken" : 2, "checking" : 0, "differs" : 1, "fine" : 1, "hidden" : 1, "needsSignIn" : 1,
                   "paused" : 0, "selfManaged" : 0, "slow" : 0, "total" : 5 },
      "firstCheckDone" : true,
      "generated" : "2027-01-15T08:00:00Z",
      "pid" : 4242,
      "schema" : 1,
      "summary" : "4 servers · 1 broken · 1 needs sign-in · 1 set up differently",
      "servers" : [
        { "agents" : ["Cursor", "Claude Code"], "configPaths" : ["/Users/k/.cursor/mcp.json", "/Users/k/.claude.json"],
          "hidden" : false, "lastChecked" : "2027-01-15T07:59:00Z", "name" : "firecrawl", "needsAttention" : true,
          "pinned" : false, "reason" : "Quit on start (exit 1)", "state" : "broken", "status" : "broken",
          "toolCount" : 0, "tools" : [], "transports" : ["stdio"],
          "sources" : [
            { "agent" : "Cursor", "configPath" : "/Users/k/.cursor/mcp.json", "differs" : false,
              "envNames" : ["FIRECRAWL_API_KEY"], "failure" : "Non-zero exit (1) — Invalid key ••••",
              "headerNames" : [], "state" : "broken", "target" : "npx -y firecrawl-mcp", "transport" : "stdio" },
            { "agent" : "Claude Code", "configPath" : "/Users/k/.claude.json", "differs" : false,
              "envNames" : [], "headerNames" : [], "state" : "healthy", "target" : "npx -y firecrawl-mcp", "transport" : "stdio" }
          ] },
        { "agents" : ["Claude Code"], "configPaths" : ["/Users/k/.claude.json"], "hidden" : false, "name" : "figma",
          "needsAttention" : true, "pinned" : false, "reason" : "Needs sign-in", "state" : "degraded",
          "status" : "needs sign-in", "toolCount" : 0, "tools" : [], "transports" : ["http"],
          "sources" : [
            { "agent" : "Claude Code", "configPath" : "/Users/k/.claude.json", "differs" : false, "envNames" : [],
              "failure" : "Needs authentication (HTTP 401)", "headerNames" : ["Authorization"], "state" : "degraded",
              "target" : "https://figma.example.com/mcp", "transport" : "http" }
          ] },
        { "agents" : ["Cursor", "Grok"], "configPaths" : ["/Users/k/.cursor/mcp.json", "/Users/k/.grok/config.toml"],
          "differs" : "Grok points at a different command than Cursor.", "hidden" : false, "name" : "waypoint",
          "needsAttention" : true, "pinned" : true, "reason" : "Set up differently in Grok", "state" : "healthy",
          "status" : "set up differently", "toolCount" : 2, "tools" : ["waypoint_search", "waypoint_get_session"],
          "transports" : ["stdio"],
          "sources" : [
            { "agent" : "Cursor", "configPath" : "/Users/k/.cursor/mcp.json", "differs" : false, "envNames" : [],
              "headerNames" : [], "state" : "healthy", "target" : "/usr/local/bin/waypoint-mcp", "transport" : "stdio" },
            { "agent" : "Grok", "configPath" : "/Users/k/.grok/config.toml", "differs" : true, "envNames" : [],
              "headerNames" : [], "state" : "healthy", "target" : "/opt/old/waypoint-mcp", "transport" : "stdio" }
          ] },
        { "agents" : ["Cursor"], "configPaths" : ["/Users/k/.cursor/mcp.json"], "hidden" : false, "name" : "tinycast",
          "needsAttention" : false, "pinned" : false, "state" : "healthy", "status" : "fine", "toolCount" : 1,
          "tools" : ["add_note"], "transports" : ["stdio"], "sources" : [] },
        { "agents" : ["Cursor"], "configPaths" : ["/Users/k/.cursor/mcp.json"], "hidden" : true, "name" : "old-thing",
          "needsAttention" : true, "pinned" : false, "reason" : "Could not start: command not found", "state" : "broken",
          "status" : "broken", "toolCount" : 0, "tools" : [], "transports" : ["stdio"], "sources" : [] }
      ]
    }
    """

    private func fixtureFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mcpock-fixture-\(UUID().uuidString).json")
        try Data(Self.fixtureJSON.utf8).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func server(at url: URL, minutesLater: Double = 2, running: Bool = true) -> MCPStatusServer {
        let now = MCPockStatus.decoderDate("2027-01-15T08:00:00Z").addingTimeInterval(minutesLater * 60)
        return MCPStatusServer(loadStatus: { StatusLoad.read(from: url) }, now: { now }, isRunning: { _ in running }, version: "1.5.0")
    }

    // MARK: - Tool texts from the fixture

    func testProblemsListsWhatNeedsAttentionWorstFirst() throws {
        let text = try XCTUnwrap(server(at: fixtureFile()).callTool("mcpock_problems", arguments: [:]))
        XCTAssertTrue(text.hasPrefix("3 MCP servers need attention"), text)
        let firecrawl = try XCTUnwrap(text.range(of: "1. firecrawl — broken"))
        let figma = try XCTUnwrap(text.range(of: "2. figma — needs sign-in"))
        let waypoint = try XCTUnwrap(text.range(of: "3. waypoint — set up differently"))
        XCTAssertLessThan(firecrawl.lowerBound, figma.lowerBound)
        XCTAssertLessThan(figma.lowerBound, waypoint.lowerBound)
        XCTAssertTrue(text.contains("- /Users/k/.cursor/mcp.json"))
        XCTAssertTrue(text.contains("error:\n"))
        XCTAssertTrue(text.contains("\(StatusReport.untrustedIntro)\n"), "server output is fenced as untrusted (r3 42bd)")
        XCTAssertTrue(text.contains("Non-zero exit (1) — Invalid key ••••"))
        XCTAssertTrue(text.contains("Set up differently: Grok points at a different command than Cursor."))
        XCTAssertTrue(text.contains("runs: /opt/old/waypoint-mcp"))
        XCTAssertFalse(text.contains("tinycast"), "fine servers are left out")
        XCTAssertTrue(text.contains("Hidden in mcpock and left out: old-thing."))
    }

    func testStatusCounts() throws {
        let text = try XCTUnwrap(server(at: fixtureFile()).callTool("mcpock_status", arguments: [:]))
        XCTAssertTrue(text.hasPrefix("mcpock 1.5.0: 4 servers"), text)
        XCTAssertTrue(text.contains("Updated 2 min ago · checks every 5 min"))
        XCTAssertTrue(text.contains("- broken: 2"))
        XCTAssertTrue(text.contains("- needs sign-in: 1"))
        XCTAssertTrue(text.contains("3 need attention: call mcpock_problems"))
    }

    /// r3 be34: a server with hundreds of tools does not flood the answer.
    func testToolNamesAreCapped() {
        let few = (1...3).map { "t\($0)" }
        XCTAssertEqual(StatusReport.toolNames(few), "t1, t2, t3")
        let exact = (1...40).map { "t\($0)" }
        XCTAssertFalse(StatusReport.toolNames(exact).contains("more"))
        let many = (1...100).map { "t\($0)" }
        let text = StatusReport.toolNames(many)
        XCTAssertTrue(text.hasSuffix("t40, and 60 more"), text)
        XCTAssertFalse(text.contains("t41"))
    }

    func testServerDetailsMatchLooselyAndListEverything() throws {
        let text = try XCTUnwrap(server(at: fixtureFile()).callTool("mcpock_server", arguments: ["name": "Fire Crawl"]))
        XCTAssertTrue(text.hasPrefix("firecrawl — broken"), text)
        XCTAssertTrue(text.contains("env: FIRECRAWL_API_KEY (values not shown)"))
        XCTAssertTrue(text.contains("- Claude Code (stdio, healthy)"), "the full view lists every declaration")
        XCTAssertTrue(text.contains("Tools (0): none reported"))

        let missing = try XCTUnwrap(server(at: fixtureFile()).callTool("mcpock_server", arguments: ["name": "nope"]))
        XCTAssertTrue(missing.hasPrefix("No server named \"nope\""))
        XCTAssertTrue(missing.contains("firecrawl, figma, waypoint"))
    }

    func testMissingOldAndStoppedFilesSaySo() throws {
        let missing = MCPStatusServer(loadStatus: { .missing(path: "/x/status.json") })
        XCTAssertEqual(missing.callTool("mcpock_problems", arguments: [:]), StatusReport.notRunningYet)

        let url = try fixtureFile()
        let old = try XCTUnwrap(server(at: url, minutesLater: 90).callTool("mcpock_problems", arguments: [:]))
        XCTAssertTrue(old.hasPrefix("This snapshot is old (1 h ago)"), old)
        XCTAssertTrue(old.contains("1. firecrawl — broken"), "old results are still shown")

        let stopped = try XCTUnwrap(server(at: url, running: false).callTool("mcpock_status", arguments: [:]))
        XCTAssertTrue(stopped.hasPrefix("mcpock isn't running. This is what it saw last (2 min ago)"), stopped)

        let broken = FileManager.default.temporaryDirectory.appendingPathComponent("mcpock-bad-\(UUID().uuidString).json")
        try Data("{".utf8).write(to: broken)
        defer { try? FileManager.default.removeItem(at: broken) }
        let unreadable = try XCTUnwrap(server(at: broken).callTool("mcpock_status", arguments: [:]))
        XCTAssertTrue(unreadable.contains("couldn't be read"), unreadable)
    }

    func testFreshnessRules() throws {
        guard case .loaded(var status) = StatusLoad.read(from: try fixtureFile()) else { return XCTFail() }
        let at = status.generated
        XCTAssertNil(StatusReport.freshnessNote(status, now: at.addingTimeInterval(14 * 60), isRunning: true),
                     "5 min interval: fresh for 3 intervals")
        XCTAssertNotNil(StatusReport.freshnessNote(status, now: at.addingTimeInterval(16 * 60), isRunning: true))
        status.checkEverySeconds = 0
        XCTAssertNil(StatusReport.freshnessNote(status, now: at.addingTimeInterval(50 * 60), isRunning: true))
        XCTAssertTrue(StatusReport.freshnessNote(status, now: at.addingTimeInterval(2 * 3600), isRunning: true)?
            .hasPrefix("mcpock checks only when asked") ?? false)
        status.firstCheckDone = false
        XCTAssertTrue(StatusReport.freshnessNote(status, now: at, isRunning: true)?.contains("first check") ?? false)
    }

    // MARK: - Review 2026-10-20 (e160, 7b1a)

    /// e160: the agent reports first and asks before editing a config.
    func testInstructionsAskBeforeEditingConfigs() {
        let text = MCPStatusServer.instructions
        XCTAssertFalse(text.contains("then fix what it reports"), text)
        XCTAssertTrue(text.contains("ask before changing any config file"), text)
        // 1.14: the switch changed the promise; agents still only read.
        XCTAssertTrue(text.contains("only when the user flips a switch"), text)
        XCTAssertTrue(text.contains("The other tools only read"), text)
        XCTAssertFalse(text.contains("never edits configs"), text)
        // 18 Dec: a tool that is not listed may be hidden, and the agent can find out.
        XCTAssertTrue(text.contains("may be hidden, not missing"), text)
        XCTAssertTrue(text.contains("call mcpock_server"), text)
    }

    /// 1.14: on and off per agent, read-only. An older status file (no off
    /// state anywhere) reads as all on.
    func testSwitchesToolSaysWhatIsOffAndThatAgentsCanNotFlipIt() throws {
        let s = server(at: try fixtureFile())
        let allOn = try XCTUnwrap(s.callTool("mcpock_switches", arguments: [:]))
        XCTAssertTrue(allOn.contains("Every one of the 5 servers is on in each agent that has it."), allOn)
        XCTAssertTrue(allOn.contains("Only the user turns a server on or off, or hides a tool"), allOn)
        XCTAssertFalse(allOn.contains("Tools hidden"), "an older file has no hidden tools")

        var status = try loadedStatus()
        status.servers[0].sources[0].state = "off"
        status.servers[0].offIn = ["Cursor"]
        status.servers[2].sources[0].state = "off"
        status.servers[2].sources[1].state = "off"
        let text = StatusReport.switchesText(.loaded(status), now: status.generated, isRunning: { _ in true })
        XCTAssertTrue(text.contains("- firecrawl: off in Cursor; on in Claude Code"), text)
        XCTAssertTrue(text.contains("- waypoint: off in Cursor, Grok\n"), text)
        XCTAssertTrue(text.contains("The other 3 are on in each agent that has them."), text)
        let details = StatusReport.serverLines(status.servers[0], number: nil, full: true, now: status.generated).joined(separator: "\n")
        XCTAssertTrue(details.contains("Turned off in: Cursor (the user's choice, not a problem)"), details)

        // Part 2: hidden tools, per agent.
        status.servers[1].hiddenTools = ["Codex": ["delete_repo"], "Claude Code": ["create_gist", "delete_repo"]]
        let hidden = StatusReport.switchesText(.loaded(status), now: status.generated, isRunning: { _ in true })
        let name = status.servers[1].name
        XCTAssertTrue(hidden.contains("Tools hidden (in the agent's own settings"), hidden)
        XCTAssertTrue(hidden.contains("- \(name) in Claude Code: create_gist, delete_repo\n- \(name) in Codex: delete_repo"), hidden)
        let one = StatusReport.serverLines(status.servers[1], number: nil, full: true, now: status.generated).joined(separator: "\n")
        XCTAssertTrue(one.contains("Tools hidden in Codex: delete_repo (the user's choice)"), one)
        let back = try JSONDecoder().decode(MCPockStatus.self, from: JSONEncoder().encode(status))
        XCTAssertEqual(back.servers[1].hiddenTools?["Codex"], ["delete_repo"], "it travels in the status file")
    }

    /// 1.16: each tool's calls and last use, the card's numbers, for agents.
    func testServerDetailsCarryToolCalls() throws {
        let s = server(at: try fixtureFile())
        let older = try XCTUnwrap(s.callTool("mcpock_server", arguments: ["name": "waypoint"]))
        XCTAssertTrue(older.contains("Tool calls: not counted (Usage counts are off in mcpock's Settings)."), older)

        var status = try loadedStatus()
        status.usageWindow = "30 days"
        status.servers[2].toolCalls = [
            .init(name: "waypoint_search", calls: 41, lastUsed: "2027-01-15"),
            .init(name: "waypoint_get_session", calls: 0, lastUsed: "2026-11-02"),
        ]
        let back = try MCPockStatus.decoder().decode(MCPockStatus.self, from: MCPockStatus.encoder().encode(status))
        XCTAssertEqual(back.servers[2].toolCalls?.first?.calls, 41, "it travels in the status file")
        XCTAssertEqual(back.usageWindow, "30 days")
        let text = StatusReport.serverText(.loaded(status), name: "waypoint", now: status.generated, isRunning: { _ in true })
        XCTAssertTrue(text.contains("Tool calls in the last 30 days, most used first"), text)
        XCTAssertTrue(text.contains("waypoint_search: 41 calls, last used 2027-01-15"), text)
        XCTAssertTrue(text.contains("Not used in the last 30 days: 1 of 2 tools:"), text)
        XCTAssertTrue(text.contains("waypoint_get_session (last used 2026-11-02)"), text)
        XCTAssertTrue(text.contains(StatusReport.untrustedIntro), "tool names are the server's words: fenced")

        status.usageWindow = "all time"
        status.servers[2].toolCalls = [.init(name: "waypoint_search", calls: 0, lastUsed: nil),
                                       .init(name: "waypoint_get_session", calls: 0, lastUsed: nil)]
        let never = StatusReport.serverText(.loaded(status), name: "waypoint", now: status.generated, isRunning: { _ in true })
        XCTAssertTrue(never.contains("Tool calls ever: none"), never)
        XCTAssertTrue(never.contains("Never used: 2 of 2 tools:"), never)
    }

    private func loadedStatus() throws -> MCPockStatus {
        guard case .loaded(let status) = StatusLoad.read(from: try fixtureFile()) else { throw XCTSkip("fixture") }
        return status
    }

    /// 7b1a: a live pid that is mcpock and started before the file counts as running.
    func testRunningNeedsTheSameMcpockProcess() throws {
        let status = try loadedStatus()
        let before = status.generated.addingTimeInterval(-3600)
        func check(alive: Bool = true, path: String? = "/Applications/mcpock.app/Contents/MacOS/mcpock",
                   started: Date?) -> Bool {
            MCPStatusServer.mcpockIsRunning(status, isAlive: { _ in alive }, executablePath: { _ in path }, startTime: { _ in started })
        }
        XCTAssertTrue(check(started: before))
        XCTAssertFalse(check(alive: false, started: before), "no such pid")
        XCTAssertFalse(check(path: "/usr/bin/ssh", started: before), "pid reused by another program")
        XCTAssertFalse(check(started: status.generated.addingTimeInterval(600)), "pid reused after the file was written")
        XCTAssertTrue(check(started: status.generated.addingTimeInterval(2)), "a little clock slack")
    }

    /// A lookup the system refuses is skipped, not held against mcpock.
    func testRunningSkipsLookupsThatFail() throws {
        let status = try loadedStatus()
        XCTAssertTrue(MCPStatusServer.mcpockIsRunning(status, isAlive: { _ in true }, executablePath: { _ in nil }, startTime: { _ in nil }))
    }

    /// The real lookups: this test process is alive, has a path and a start time before now,
    /// and has a start time that is not in the future.
    func testRealLookupsReadThisProcess() {
        let me = ProcessInfo.processInfo.processIdentifier
        XCTAssertTrue(MCPStatusServer.processIsAlive(me))
        XCTAssertNotNil(MCPStatusServer.executablePath(me))
        let started = MCPStatusServer.startTime(me)
        XCTAssertNotNil(started)
        XCTAssertLessThanOrEqual(started ?? .distantFuture, Date())
    }

    // MARK: - JSON-RPC

    private func reply(_ server: MCPStatusServer, _ line: String) throws -> [String: Any] {
        let text = try XCTUnwrap(server.handle(line: line))
        XCTAssertFalse(text.contains("\n"), "one message per line")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    func testInitializeListAndCall() throws {
        let s = server(at: try fixtureFile())
        let initialize = try reply(s, #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}"#)
        let result = try XCTUnwrap(initialize["result"] as? [String: Any])
        XCTAssertEqual(result["protocolVersion"] as? String, "2025-03-26")
        XCTAssertEqual((result["serverInfo"] as? [String: Any])?["name"] as? String, "mcpock")
        XCTAssertNotNil((result["capabilities"] as? [String: Any])?["tools"])

        XCTAssertNil(s.handle(line: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#))
        XCTAssertNil(s.handle(line: "   "))

        let list = try reply(s, #"{"jsonrpc":"2.0","id":"a","method":"tools/list"}"#)
        XCTAssertEqual(list["id"] as? String, "a")
        let tools = try XCTUnwrap((list["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.compactMap { $0["name"] as? String },
                       ["mcpock_status", "mcpock_problems", "mcpock_server", "mcpock_switches", "mcpock_ask"])
        for tool in tools {
            // 1.16: mcpock_ask only leaves a request; the rest read.
            XCTAssertEqual((tool["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool, tool["name"] as? String != "mcpock_ask")
            XCTAssertEqual((tool["inputSchema"] as? [String: Any])?["type"] as? String, "object")
        }

        let call = try reply(s, #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"mcpock_problems","arguments":{}}}"#)
        let content = try XCTUnwrap((call["result"] as? [String: Any])?["content"] as? [[String: Any]])
        XCTAssertTrue((content.first?["text"] as? String)?.hasPrefix("3 MCP servers need attention") ?? false)
    }

    func testErrors() throws {
        let s = server(at: try fixtureFile())
        let unknownTool = try reply(s, #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"write_config"}}"#)
        XCTAssertEqual((unknownTool["error"] as? [String: Any])?["code"] as? Int, -32602)
        let unknownMethod = try reply(s, #"{"jsonrpc":"2.0","id":5,"method":"resources/subscribe"}"#)
        XCTAssertEqual((unknownMethod["error"] as? [String: Any])?["code"] as? Int, -32601)
        let garbage = try reply(s, "not json")
        XCTAssertEqual((garbage["error"] as? [String: Any])?["code"] as? Int, -32700)
        let oldVersion = try reply(s, #"{"jsonrpc":"2.0","id":6,"method":"initialize","params":{"protocolVersion":"1999-01-01"}}"#)
        XCTAssertEqual((oldVersion["result"] as? [String: Any])?["protocolVersion"] as? String,
                       MCPStatusServer.handshakeVersions[0])
    }

    // MARK: - No handshake (MCP spec 2026-07-28)

    private static let modernMeta = #""_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","#
        + #""io.modelcontextprotocol/clientInfo":{"name":"new-agent","version":"1"},"#
        + #""io.modelcontextprotocol/clientCapabilities":{}}"#

    /// A client of the new spec never sends `initialize`: it may ask
    /// `server/discover`, and every request carries its version.
    func testAnswersAClientWithNoHandshake() throws {
        let s = server(at: try fixtureFile())
        let meta = Self.modernMeta

        let discover = try reply(s, #"{"jsonrpc":"2.0","id":"d1","method":"server/discover","params":{\#(meta)}}"#)
        XCTAssertEqual(discover["id"] as? String, "d1")
        let found = try XCTUnwrap(discover["result"] as? [String: Any])
        XCTAssertEqual(found["resultType"] as? String, "complete")
        XCTAssertEqual(found["supportedVersions"] as? [String],
                       ["2026-07-28", "2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"])
        XCTAssertNotNil((found["capabilities"] as? [String: Any])?["tools"])
        XCTAssertEqual(found["instructions"] as? String, MCPStatusServer.instructions)
        XCTAssertEqual(found["cacheScope"] as? String, "public")
        XCTAssertGreaterThan(found["ttlMs"] as? Int ?? -1, 0)
        let sender = (found["_meta"] as? [String: Any])?["io.modelcontextprotocol/serverInfo"] as? [String: Any]
        XCTAssertEqual(sender?["name"] as? String, "mcpock")
        XCTAssertEqual(s.session.client, "new-agent")

        let list = try reply(s, #"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{\#(meta)}}"#)
        let listed = try XCTUnwrap(list["result"] as? [String: Any])
        XCTAssertEqual(listed["resultType"] as? String, "complete")
        XCTAssertEqual((listed["tools"] as? [[String: Any]])?.count, MCPStatusServer.tools.count)
        XCTAssertNotNil(listed["ttlMs"])
        XCTAssertEqual(listed["cacheScope"] as? String, "public")

        let call = try reply(s, #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"mcpock_problems","arguments":{},\#(meta)}}"#)
        let called = try XCTUnwrap(call["result"] as? [String: Any])
        XCTAssertEqual(called["resultType"] as? String, "complete")
        XCTAssertNil(called["ttlMs"], "a tool's answer is never kept")
        let content = try XCTUnwrap(called["content"] as? [[String: Any]])
        XCTAssertTrue((content.first?["text"] as? String)?.hasPrefix("3 MCP servers need attention") ?? false)
    }

    func testRefusalsForAClientWithNoHandshake() throws {
        let s = server(at: try fixtureFile())
        let later = Self.modernMeta.replacingOccurrences(of: "2026-07-28", with: "2031-01-01")
        let unsupported = try reply(s, #"{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{\#(later)}}"#)
        let error = try XCTUnwrap(unsupported["error"] as? [String: Any])
        XCTAssertEqual(error["code"] as? Int, -32022)
        let data = try XCTUnwrap(error["data"] as? [String: Any])
        XCTAssertEqual(data["supported"] as? [String], MCPStatusServer.supportedVersions)
        XCTAssertEqual(data["requested"] as? String, "2031-01-01")

        // `server/discover` with no version is malformed, not an old client.
        let bare = try reply(s, #"{"jsonrpc":"2.0","id":2,"method":"server/discover"}"#)
        XCTAssertEqual((bare["error"] as? [String: Any])?["code"] as? Int, -32602)

        // `ping` left the spec; with a handshake it is still answered.
        let ping = try reply(s, #"{"jsonrpc":"2.0","id":3,"method":"ping","params":{\#(Self.modernMeta)}}"#)
        XCTAssertEqual((ping["error"] as? [String: Any])?["code"] as? Int, -32601)
        let oldPing = try reply(s, #"{"jsonrpc":"2.0","id":4,"method":"ping"}"#)
        XCTAssertNotNil(oldPing["result"])
    }

    /// The old way still gets the old answers: no new fields.
    func testHandshakeAnswersAreUnchanged() throws {
        let s = server(at: try fixtureFile())
        let hello = try reply(s, #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","clientInfo":{"name":"old-agent"}}}"#)
        XCTAssertEqual((hello["result"] as? [String: Any])?["protocolVersion"] as? String, "2025-11-25")
        XCTAssertEqual(s.session.client, "old-agent")
        let list = try reply(s, #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)
        let listed = try XCTUnwrap(list["result"] as? [String: Any])
        XCTAssertEqual(Set(listed.keys), ["tools"])
        // A client that names a no-handshake version in `initialize` gets the newest handshake one.
        let mixed = try reply(s, #"{"jsonrpc":"2.0","id":3,"method":"initialize","params":{"protocolVersion":"2026-07-28"}}"#)
        XCTAssertEqual((mixed["result"] as? [String: Any])?["protocolVersion"] as? String, "2025-11-25")
    }

    // MARK: - Stdin reading with a size cap (r3 b1c9)

    func testReaderSplitsLinesAcrossPieces() {
        var reader = StdinLineReader()
        XCTAssertEqual(reader.feed(Data("ab".utf8)), [])
        XCTAssertEqual(reader.feed(Data("c\nde\nf".utf8)), [.line("abc"), .line("de")])
        XCTAssertEqual(reader.finish(), .line("f"))
        XCTAssertNil(reader.finish())
    }

    func testReaderAnswersATooLongMessageOnceAndKeepsServing() {
        var reader = StdinLineReader(maxBytes: 8)
        // Over the cap across several pieces, then a good line.
        var events = reader.feed(Data("123456".utf8))
        events += reader.feed(Data("789012".utf8))
        events += reader.feed(Data("3456\nok\n".utf8))
        XCTAssertEqual(events, [.tooLong, .line("ok")])
        // Over the cap inside one piece that also holds a newline.
        XCTAssertEqual(reader.feed(Data("0123456789\nnext\n".utf8)), [.tooLong, .line("next")])
        // Exactly at the cap is fine.
        XCTAssertEqual(reader.feed(Data("12345678\n".utf8)), [.line("12345678")])
        // A too-long tail with no newline at the end of input says nothing more.
        _ = reader.feed(Data("123456789".utf8))
        XCTAssertNil(reader.finish())
    }

    func testTooLongReplyIsInvalidRequest() throws {
        let s = server(at: try fixtureFile())
        let object = try MCPJSONRPC.parseJSONObject(Data(s.tooLongReply().utf8))
        XCTAssertEqual((object["error"] as? [String: Any])?["code"] as? Int, -32600)
        XCTAssertTrue(object["id"] is NSNull)
    }

    // MARK: - The real helper, end to end

    /// Runs the helper bundled in the test host (the app) over stdio against the
    /// fixture: initialize, tools/list, mcpock_problems.
    func testBundledHelperAnswersOverStdio() throws {
        let helper = ConnectSnippets.helperPath()
        guard FileManager.default.isExecutableFile(atPath: helper) else {
            return XCTFail("mcpock-mcp missing from the app bundle at \(helper)")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: helper)
        process.environment = ["MCPOCK_STATUS_FILE": try fixtureFile().path]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        let lines = [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"test","version":"1"}}}"#,
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#,
            #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"mcpock_problems","arguments":{}}}"#,
        ]
        input.fileHandleForWriting.write(Data((lines.joined(separator: "\n") + "\n").utf8))
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)

        let replies = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
        XCTAssertEqual(replies.count, 3, "one reply per request, none for the notification")
        XCTAssertTrue(replies[0].contains(#""protocolVersion":"2025-06-18""#))
        XCTAssertTrue(replies[1].contains("mcpock_problems"))
        XCTAssertTrue(replies[2].contains("firecrawl — broken"))
    }
}

extension MCPockStatus {
    /// Parse a fixture timestamp the way the file's decoder does.
    static func decoderDate(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text) ?? Date(timeIntervalSince1970: 0)
    }
}

import CryptoKit
import XCTest
@testable import mcpock

/// The first-time setup skill the helper serves over MCP (23 Dec 2026), and
/// the two blocks in `mcpock_status` it works from.
final class SetupSkillTests: XCTestCase {
    private var status = MCPockStatus(
        schema: 1, generated: Date(timeIntervalSince1970: 1_800_000_000), appVersion: "1.21.0", pid: 1, checking: false,
        firstCheckDone: true, checkEverySeconds: 900, summary: "4 servers",
        counts: .init(total: 4, broken: 0, slow: 0, needsSignIn: 0, differs: 0, checking: 0, fine: 4, paused: 0, selfManaged: 0, hidden: 0),
        servers: [])

    private func server(skill: SetupSkill? = SetupSkill.bundled()) -> MCPStatusServer {
        let status = self.status
        return MCPStatusServer(loadStatus: { .loaded(status) }, isRunning: { _ in true }, version: "1.21.0", skill: skill)
    }

    private func reply(_ server: MCPStatusServer, _ method: String, _ params: String = "", modern: Bool = true) throws -> [String: Any] {
        let meta = modern ? #""_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28"}"# : ""
        let fields = [params, meta].filter { !$0.isEmpty }.joined(separator: ",")
        let line = try XCTUnwrap(server.handle(line: #"{"jsonrpc":"2.0","id":1,"method":"\#(method)","params":{\#(fields)}}"#))
        XCTAssertFalse(line.contains("\n"), "one line per message")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
    }

    // MARK: - The file

    func testTheAppShipsTheSkill() throws {
        let skill = try XCTUnwrap(SetupSkill.bundled(), "skills/setup/SKILL.md is in Contents/Resources")
        XCTAssertEqual(Set(skill.frontmatter.keys), ["name", "description"])
        XCTAssertEqual(skill.frontmatter["name"], "setup")
        let description = try XCTUnwrap(skill.frontmatter["description"])
        XCTAssertLessThanOrEqual(description.count, 1024)
        // A plain YAML value: nothing in it a reader could take for something else.
        XCTAssertFalse(description.contains(": ") || description.contains(" #") || description.contains("---"), description)
        XCTAssertTrue(description.first?.isLetter == true)
        // The address ends in the skill's own name, as the extension asks.
        XCTAssertTrue(SetupSkill.uri.hasSuffix("/\(SetupSkill.name)/SKILL.md"))
    }

    /// The skill names only tools that exist, and never tells an agent to edit a file.
    func testTheSkillKeepsMcpocksPromises() throws {
        let text = try XCTUnwrap(SetupSkill.bundled()).text
        let real = Set(MCPStatusServer.tools.compactMap { $0["name"] as? String })
        for match in text.matches(of: /mcpock_[a-z]+/) { XCTAssertTrue(real.contains(String(match.output)), String(match.output)) }
        for action in ["turn_off", "hide_tool"] { XCTAssertNotNil(AgentAsk.Action(rawValue: action)); XCTAssertTrue(text.contains("`\(action)`")) }
        XCTAssertTrue(text.contains("Do not edit an agent's config file"))
        XCTAssertTrue(text.contains(SettingsGeneralPane.loginTitle), "the switch's name as Settings has it")
    }

    func testAFileWithNoProperHeaderIsNoSkill() {
        XCTAssertNil(SetupSkill(text: "# Set up mcpock"))
        XCTAssertNil(SetupSkill(text: "---\nname: other\ndescription: x\n---\n"))
        XCTAssertNil(SetupSkill(text: "---\nname: setup\n---\n"))
        XCTAssertNil(SetupSkill.bundled(program: URL(fileURLWithPath: "/usr/bin/true")))
    }

    // MARK: - Over MCP

    func testServedWithAndWithoutAHandshake() throws {
        let s = server()
        for modern in [true, false] {
            let hello = try reply(s, modern ? "server/discover" : "initialize", modern ? "" : #""protocolVersion":"2025-11-25""#, modern: modern)
            let can = try XCTUnwrap((hello["result"] as? [String: Any])?["capabilities"] as? [String: Any])
            XCTAssertNotNil(can["resources"])
            XCTAssertNotNil((can["extensions"] as? [String: Any])?["io.modelcontextprotocol/skills"])

            let list = try XCTUnwrap(try reply(s, "skills/list", modern: modern)["result"] as? [String: Any])
            XCTAssertEqual(list["resultType"] as? String, "complete")
            XCTAssertNotNil(list["ttlMs"] as? Int)
            XCTAssertEqual(list["cacheScope"] as? String, "public")
            let entry = try XCTUnwrap((list["skills"] as? [[String: Any]])?.first)
            XCTAssertEqual(entry["uri"] as? String, SetupSkill.uri)
            XCTAssertEqual((entry["frontmatter"] as? [String: Any])?["name"] as? String, "setup")

            let get = try XCTUnwrap(try reply(s, "skills/get", #""uri":"\#(SetupSkill.uri)""#, modern: modern)["result"] as? [String: Any])
            XCTAssertEqual(get["skill"] as? NSDictionary, entry as NSDictionary, "the same entry")

            // What the list promises is what the read gives, byte for byte.
            let read = try XCTUnwrap(try reply(s, "resources/read", #""uri":"\#(SetupSkill.uri)""#, modern: modern)["result"] as? [String: Any])
            let content = try XCTUnwrap((read["contents"] as? [[String: Any]])?.first)
            XCTAssertEqual(content["mimeType"] as? String, "text/markdown")
            let bytes = Data(try XCTUnwrap(content["text"] as? String).utf8)
            let file = try XCTUnwrap((entry["resources"] as? [[String: Any]])?.first)
            XCTAssertEqual(file["size"] as? Int, bytes.count)
            XCTAssertEqual(file["digest"] as? String, "sha256:" + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())

            let resources = try XCTUnwrap((try reply(s, "resources/list", modern: modern)["result"] as? [String: Any])?["resources"] as? [[String: Any]])
            XCTAssertEqual(resources.compactMap { $0["uri"] as? String }, [SetupSkill.uri])
        }
    }

    func testAnotherAddressIsRefused() throws {
        for method in ["skills/get", "resources/read"] {
            for uri in ["skill://mcpock/other/SKILL.md", "file:///etc/passwd", "skill://mcpock/setup/../../x"] {
                let answer = try reply(server(), method, #""uri":"\#(uri)""#)
                XCTAssertEqual((answer["error"] as? [String: Any])?["code"] as? Int, -32602, "\(method) \(uri)")
            }
        }
    }

    /// A build with no skill inside says nothing about skills.
    func testNoSkillNoWord() throws {
        let s = server(skill: nil)
        let can = try XCTUnwrap((try reply(s, "server/discover")["result"] as? [String: Any])?["capabilities"] as? [String: Any])
        XCTAssertEqual(Set(can.keys), ["tools"])
        XCTAssertEqual((try reply(s, "skills/list")["error"] as? [String: Any])?["code"] as? Int, -32601)
        XCTAssertEqual(((try reply(s, "resources/list")["result"] as? [String: Any])?["resources"] as? [Any])?.count, 0)
    }

    // MARK: - What the skill works from

    private func entry(_ name: String, agents: [String], tokens: Int? = nil, tools: Int = 0, state: String = "healthy",
                       calls: [Int]? = nil) -> MCPockStatus.Server {
        MCPockStatus.Server(
            name: name, state: state, status: "fine", needsAttention: false, reason: nil, hidden: false, pinned: false,
            transports: ["stdio"], toolCount: tools, tools: [], lastChecked: nil, agents: agents, configPaths: [], differs: nil,
            toolCalls: calls.map { $0.enumerated().map { .init(name: "t\($0.offset)", calls: $0.element, lastUsed: nil) } },
            toolListTokens: tokens,
            sources: agents.map { .init(agent: $0, configPath: "", transport: "stdio", target: "", envNames: [], headerNames: [],
                                        state: state, failure: nil, differs: false) })
    }

    func testStatusSaysWhichAgentsCanAsk() {
        status.perAgent = ["Claude Code", "Hermes · scribe", "Hermes", "Grok Build", "Goose"].map {
            .init(name: $0, serverCount: 1, problemCount: 0, fineCount: 1) }
        XCTAssertEqual(StatusReport.agentLines(status).first, "Agents that can ask mcpock: none on record")
        var mine = entry("mcpock", agents: ["Claude Code (Site)", "Hermes", "Goose"])
        mine.sources[2].state = "broken"
        status.servers = [mine]
        let lines = StatusReport.agentLines(status)
        XCTAssertEqual(lines[0], "Agents that can ask mcpock: Claude Code, Hermes")
        XCTAssertTrue(lines[1].hasPrefix("Not connected yet: Grok Build, Goose ("), "an entry whose program is gone can't ask: \(lines[1])")
        XCTAssertTrue(StatusReport.statusText(.loaded(status), now: status.generated, isRunning: { _ in true }).contains(lines[0]))
        status.perAgent = nil
        XCTAssertEqual(StatusReport.agentLines(status), [], "an older file says nothing")
    }

    /// Review 23 Dec 2026: Continue, Grok Bot and Tinycast were "not connected
    /// yet: press Connect", and their rows have no such button.
    func testOnlyAgentsWithAConnectButtonAreToConnect() {
        XCTAssertEqual(StatusReport.withConnect, Set(AgentHost.all.map { AgentBadge.displayLabel($0.name) }), "the same agents as in Settings")
        status.perAgent = ["Continue", "Codex / ChatGPT desktop", "Tinycast", "aka"].map { .init(name: $0, serverCount: 1, problemCount: 0, fineCount: 1) }
        status.servers = []
        let lines = StatusReport.agentLines(status)
        XCTAssertTrue(lines[1].hasPrefix("Not connected yet: Codex / ChatGPT desktop ("), lines[1])
        XCTAssertEqual(lines[2], "No Connect button in mcpock: Continue, Tinycast, aka")
    }

    /// No made-up "not used": when no agent of a server keeps a record, its tools' zeros are not given.
    func testAServerNobodyCountsHasNoUnusedTools() {
        func text(_ calls: [Int]) -> String {
            var one = entry("beta", agents: ["Goose"], tools: 2, calls: calls)
            one.tools = ["t0", "t1"]
            one.uncountedAgents = ["Goose"]
            return StatusReport.serverLines(one, number: nil, full: true, now: status.generated, usageWindow: "30 days").joined(separator: "\n")
        }
        XCTAssertTrue(text([0, 0]).contains("Tool calls: not known."))
        XCTAssertFalse(text([0, 0]).contains("Not used"), text([0, 0]))
        XCTAssertTrue(text([0, 0]).contains("Not counted: calls from Goose"))
        XCTAssertTrue(text([3, 0]).contains("t0: 3 calls"), "what was counted before stays")
    }

    func testStatusListsTheBiggestToolLists() {
        status.usageWindow = "30 days"
        var hidden = entry("alpha", agents: ["Claude Code"], tokens: 9000, tools: 4, calls: [3, 0, 0, 0])
        hidden.hiddenTools = ["Claude Code": ["t1"]]
        var partly = entry("beta", agents: ["Claude Code", "Claude Desktop"], tokens: 12_000, tools: 2, calls: [0, 0])
        partly.uncountedAgents = ["Claude Desktop"]
        var unknown = entry("gamma", agents: ["Claude Desktop"], tokens: 5000, tools: 2, calls: [0, 0])
        unknown.uncountedAgents = ["Claude Desktop"]
        status.servers = [hidden, partly, unknown, entry("small", agents: ["Cursor"], tokens: 999, tools: 1, calls: [0]),
                          entry("off", agents: ["Cursor"], tokens: 50_000, tools: 9, state: "off", calls: [0])]
        XCTAssertEqual(Array(StatusReport.toolListLines(status).dropFirst()), [
            "- beta: 2 tools, about 12k tokens, 2 not used in the last 30 days (calls from Claude Desktop not counted)",
            "- alpha: 4 tools, about 9k tokens, 2 not used in the last 30 days",
            "- gamma: 2 tools, about 5k tokens, calls not known",
        ])
        status.usageWindow = nil
        XCTAssertEqual(StatusReport.toolListLines(status).last, "- gamma: 2 tools, about 5k tokens", "Usage off: no word about calls")
        status.servers = (0..<9).map { entry("s\($0)", agents: ["Cursor"], tokens: 2000 + $0, tools: 1) }
        XCTAssertEqual(StatusReport.toolListLines(status).count, 1 + StatusReport.maxToolLists)
    }

    /// Review 23 Dec 2026: a server declared in a project folder is "Claude
    /// Code (shop)" where it is off and where its tools are hidden, and was
    /// looked up as "Claude Code".
    func testAProjectsServerIsCountedRight() {
        status.usageWindow = "30 days"
        var off = entry("alpha", agents: ["Claude Code (shop)", "Grok Build"], tokens: 9000, tools: 2, calls: [0, 0])
        off.agents = ["Claude Code", "Grok Build"]
        off.offIn = ["Claude Code (shop)"]
        off.sources[0].state = "off"
        off.uncountedAgents = ["Grok Build"]
        var hidden = entry("beta", agents: ["Claude Code (shop)"], tokens: 8000, tools: 3, calls: [0, 0, 4])
        hidden.agents = ["Claude Code"]
        hidden.hiddenTools = ["Claude Code (shop)": ["t0"]]
        status.servers = [off, hidden]
        XCTAssertEqual(Array(StatusReport.toolListLines(status).dropFirst()), [
            "- alpha: 2 tools, about 9k tokens, calls not known",
            "- beta: 3 tools, about 8k tokens, 1 not used in the last 30 days",
        ])
    }

    /// An agent whose servers are all hidden is still one that can ask, or can't.
    func testAnAgentWithOnlyHiddenServersIsNamed() {
        status.perAgent = [.init(name: "Claude Code", serverCount: 1, problemCount: 0, fineCount: 1)]
        status.servers = [entry("mcpock", agents: ["Claude Code", "Hermes"]), entry("x", agents: ["Goose"])]
        let lines = StatusReport.agentLines(status)
        XCTAssertEqual(lines[0], "Agents that can ask mcpock: Claude Code, Hermes")
        XCTAssertTrue(lines[1].hasPrefix("Not connected yet: Goose ("), lines[1])
    }

    /// A tool with no calls may be in use in an agent that keeps no record.
    func testAnUncountedAgentIsNamed() {
        status.usageWindow = "30 days"
        var one = entry("beta", agents: ["Claude Code", "Claude Desktop"], tools: 1, calls: [0])
        one.tools = ["t0"]
        one.uncountedAgents = ["Claude Desktop"]
        let text = StatusReport.serverLines(one, number: nil, full: true, now: status.generated, usageWindow: "30 days").joined(separator: "\n")
        XCTAssertTrue(text.contains("Not counted: calls from Claude Desktop, which keeps no record"), text)
    }

    func testAfterConnectTheRowSaysWhatToSay() throws {
        let host = try XCTUnwrap(AgentHost.all.first { $0.id == "codex" })
        XCTAssertEqual(SettingsAgentsPane.doneText(host, connect: true), "Connected. Start a new Codex session. Then say “set\u{00A0}up\u{00A0}mcpock”.")
        XCTAssertFalse(SettingsAgentsPane.doneText(host, connect: false).contains("set up"))
    }
}

import XCTest
@testable import mcpock

/// Connect and Remove (23 Dec 2026): only mcpock's own entry changes, a copy is
/// kept first, and a file mcpock does not understand is left alone.
final class AgentConnectorTests: XCTestCase {
    private var home: URL!
    private var backups: URL!
    private var helper: String!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("connector-\(UUID().uuidString)")
        backups = home.appendingPathComponent("backups")
        let file = home.appendingPathComponent("My Apps/mcpock-mcp")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        helper = file.path
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: home) }

    private func host(_ id: String) throws -> AgentHost { try XCTUnwrap(AgentHost.all.first { $0.id == id }) }
    private var fileAgents: [AgentHost] { AgentHost.all.filter { !$0.format.isClaudeCode } }

    private func write(_ text: String, _ host: AgentHost) throws {
        let url = home.appendingPathComponent(host.file)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
    private func read(_ host: AgentHost) throws -> String { try String(contentsOf: host.fileURL(home: home), encoding: .utf8) }
    private func add(_ text: String?, _ id: String) throws -> String? {
        let host = try host(id)
        return AgentConnector.connected(text, format: host.format, setup: host.setup(helper: helper), helper: helper)
    }
    private func take(_ text: String, _ id: String) throws -> String? { AgentConnector.removed(text, format: try host(id).format) }
    private var copies: [String] { (try? FileManager.default.contentsOfDirectory(atPath: backups.path)) ?? [] }

    // MARK: Every agent

    func testAFreshFileConnectsAndDisconnectsForEveryAgent() async throws {
        for agent in fileAgents {
            let first = await AgentConnector.connect(agent, helper: helper, home: home, backups: backups)
            XCTAssertNil(first, agent.name)
            XCTAssertEqual(agent.status(home: home), .connected, agent.name)
            XCTAssertTrue(agent.hasOwnEntry(home: home), agent.name)
            XCTAssertEqual(try read(agent), agent.setup(helper: helper) + "\n", "\(agent.name): the line to paste, and nothing else")
            let second = await AgentConnector.remove(agent, home: home, backups: backups)
            XCTAssertNil(second, agent.name)
            XCTAssertEqual(agent.status(home: home), .notConnected, agent.name)
            XCTAssertFalse(agent.hasOwnEntry(home: home), agent.name)
        }
    }

    /// Two other servers, comments and odd spacing: in, then out, is the same file to the byte.
    func testInAndOutAgainIsTheSameFile() throws {
        let json = "{\n    \"theme\": \"dark\",\n    \"TOP\": {\n        \"wake\": { \"command\": \"wake\", \"args\": [\"mcp\"] },\n        \"b\": {\n            \"url\": \"https://x.y/mcp\"\n        }\n    },\n    \"last\": [1, 2]\n}\n"
        let toml = "model = \"x\"  # mine\n\n[mcp_servers.wake]\ncommand = \"wake\"\nargs = [\n  \"mcp\", # in\n]\n\n# about b\n[mcp_servers.b]\nurl = \"https://x.y/mcp\"\n\n[tui]\ntheme = \"a\"\n"
        let yaml = "model: x\nSECTION:\n  # my wake\n  wake:\n    command: wake\n    cmd: wake\n    args: [mcp]\n\n  b:\n    url: https://x.y/mcp  # b\nother:\n  - 1\n"
        for agent in fileAgents {
            let before: String
            switch agent.format {
            case .json(let top, _): before = json.replacingOccurrences(of: "TOP", with: top)
            case .toml: before = toml
            case .yaml(let section, _): before = yaml.replacingOccurrences(of: "SECTION", with: section)
            case .claudeCode: continue
            }
            for text in [before, before.replacingOccurrences(of: "\n", with: "\r\n")] {
                let connected = try XCTUnwrap(try add(text, agent.id), agent.name)
                XCTAssertTrue(connected.contains("mcpock"), agent.name)
                if text.contains("\r\n") {
                    XCTAssertFalse(connected.replacingOccurrences(of: "\r\n", with: "").contains("\n"), "\(agent.name): one kind of line end")
                }
                XCTAssertEqual(try take(connected, agent.id), text, agent.name)
            }
        }
    }

    // MARK: JSON

    func testJSONKeepsItsOwnIndentAndItsComments() throws {
        let text = "{\n\t// mine\n\t\"servers\": {\n\t\t\"a\": { \"command\": \"a\" }, // keep\n\t},\n}\n"
        let new = try XCTUnwrap(try add(text, "vscode"))
        XCTAssertTrue(new.contains("\t// mine\n"))
        XCTAssertTrue(new.contains("// keep"))
        XCTAssertTrue(new.contains("\n\t\t\"mcpock\": {\n\t\t\t\"type\": \"stdio\",\n"), new)
    }

    func testJSONWithNoListYetAndOnOneLine() throws {
        XCTAssertEqual(try add("{}", "cursor"), "{\"mcpServers\": {\"mcpock\": {\"command\": \(ConnectSnippets.jsonString(helper)), \"args\": []}}}")
        let new = try XCTUnwrap(try add("{\n  \"globalShortcut\": \"\"\n}\n", "claude-desktop"))
        XCTAssertTrue(new.hasPrefix("{\n  \"globalShortcut\": \"\",\n  \"mcpServers\": {\n    \"mcpock\": {\n      \"command\": "), new)
        XCTAssertTrue(new.hasSuffix("\n    }\n  }\n}\n"), new)
    }

    func testABrokenEntryIsReplacedWhereItStood() throws {
        let text = "{\n  \"mcpServers\": {\n    \"mcpock\": { \"command\": \"/gone/mcpock-mcp\" },\n    \"z\": { \"command\": \"z\" }\n  }\n}\n"
        let new = try XCTUnwrap(try add(text, "cursor"))
        XCTAssertFalse(new.contains("/gone/"))
        XCTAssertLessThan(try XCTUnwrap(new.range(of: "mcpock")).lowerBound, try XCTUnwrap(new.range(of: "\"z\"")).lowerBound)
    }

    func testJSONItCannotReadIsLeftAlone() throws {
        for text in ["{ \"mcpServers\": ", "[]", "{\"mcpServers\": []}", "{\"mcpServers\": null}", "nothing"] {
            XCTAssertNil(try add(text, "cursor"), text)
        }
        XCTAssertNil(try add("{\"mcp\": {\"servers\": {\"a\": {\"command\": \"x\"}}}}", "opencode"), "its other shape")
    }

    // MARK: TOML

    /// Codex keeps a server's tools under it: one left behind is a server with no command, and Codex won't start.
    func testTOMLTakesItsSubtablesAlong() throws {
        let text = "[mcp_servers.mcpock]\ncommand = \"/gone\"\n\n[mcp_servers.a]\ncommand = \"a\"\n\n[mcp_servers.mcpock.tools.mcpock_status]\napproval_mode = \"approve\"\n\n[z]\nk = 1\n"
        XCTAssertEqual(try take(text, "codex"), "[mcp_servers.a]\ncommand = \"a\"\n\n[z]\nk = 1\n")
        let new = try XCTUnwrap(try add(text, "codex"))
        XCTAssertFalse(new.contains("/gone") || new.contains("tools.mcpock_status"))
        XCTAssertEqual(new.components(separatedBy: "[mcp_servers.mcpock]").count, 2, "once")
    }

    /// Review 23 Dec 2026: a byte order mark hid the first table, and a second mcpock came after it.
    func testAByteOrderMarkHidesNoTable() throws {
        let marked = "\u{FEFF}[mcp_servers.mcpock]\ncommand = \"/old/mcpock-mcp\"\n\n[mcp_servers.wake]\ncommand = \"wake\"\n"
        let after = try XCTUnwrap(try add(marked, "codex"))
        XCTAssertEqual(after.components(separatedBy: "[mcp_servers.mcpock]").count, 2, after)
        XCTAssertFalse(after.contains("/old/"), after)
        XCTAssertEqual(MCPServersTOML.servers(fromTOML: "\u{FEFF}[mcp_servers.a]\ncommand = \"x\"\n").keys.sorted(), ["a"])
    }

    /// A comment in an empty list of servers is the user's, and stays.
    func testACommentInAnEmptyObjectStays() throws {
        XCTAssertEqual(try JSONSpanEditor.insertMember(in: "{\n  // my servers\n}\n", objectPath: [], key: "a", valueText: "1"),
                       "{\n  // my servers\n  \"a\": 1\n}\n")
        XCTAssertEqual(try JSONSpanEditor.insertMember(in: "{ /* none */ }", objectPath: [], key: "a", valueText: "1"), "{ /* none */ \"a\": 1}")
        XCTAssertEqual(try JSONSpanEditor.insertMember(in: "{\n}\n", objectPath: [], key: "a", valueText: "1"), "{\n  \"a\": 1\n}\n")
        let code = try XCTUnwrap(try add("{\"servers\": {\n  // none yet\n}}\n", "vscode"))
        XCTAssertTrue(code.contains("// none yet"), code)
    }

    func testTOMLWithNoLineEndAndQuotedNames() throws {
        XCTAssertEqual(try add("a = 1", "codex"), "a = 1\n\n" + (try host("codex")).setup(helper: helper) + "\n")
        XCTAssertEqual(try take("[ mcp_servers.\"mcpock\" ] # mine\ncommand = \"x\"\n[b]\nc = 1\n", "codex"), "[b]\nc = 1\n")
    }

    /// A second definition would stop the agent from starting at all.
    func testTOMLSetInlineOrLeftOpenIsLeftAlone() throws {
        for text in ["mcp_servers = { a = { command = \"a\" } }\n", "[mcp_servers]\nmcpock = { command = \"x\" }\n",
                     "mcp_servers.mcpock.command = \"x\"\n", "[a]\nb = [\n  1,\n", "[a]\nb = \"\"\"\nopen\n"] {
            XCTAssertNil(try add(text, "codex"), text)
        }
    }

    func testTextInALongStringIsNoTable() throws {
        let text = "note = \"\"\"\n[mcp_servers.mcpock]\ncommand = \"no\"\n\"\"\"\n\n[a]\nb = 1\n"
        XCTAssertNil(try take(text, "codex"), "nothing of ours in it")
    }

    // MARK: YAML

    func testYAMLEmptyAndMissingLists() throws {
        for text in ["mcp_servers: {}\n", "mcp_servers:\n", "mcp_servers:", "a: 1\n", "a: 1", "a: 1\nmcp_servers: {}  # none yet\nb: 2\n"] {
            let new = try XCTUnwrap(try add(text, "hermes"), text)
            XCTAssertEqual(MCPServersYAML.servers(fromYAML: new)["mcpock"]?["command"] as? String, helper, text)
            XCTAssertEqual(new.contains("# none yet"), text.contains("# none yet"))
        }
    }

    func testYAMLItWouldGuessAtIsLeftAlone() throws {
        for text in ["mcp_servers: {a: {command: x}}\n", "mcp_servers:\n  - name: a\n", "mcp_servers:\n- name: a\n", "mcp_servers:\n\ta:\n\t\tcommand: x\n"] {
            XCTAssertNil(try add(text, "hermes"), text)
        }
    }

    func testTheLastYAMLEntryLeavesAnEmptyList() throws {
        XCTAssertEqual(try take("extensions:\n  mcpock:\n    enabled: true\n    type: stdio\n    cmd: x\nz: 1\n", "goose"), "extensions: {}\nz: 1\n")
    }

    // MARK: The file

    func testACopyIsSavedFirstAndTheFileKeepsItsMode() async throws {
        let cursor = try host("cursor")
        let text = "{\n  \"mcpServers\": {}\n}\n"
        try write(text, cursor)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: cursor.fileURL(home: home).path)
        let problem = await AgentConnector.connect(cursor, helper: helper, home: home, backups: backups)
        XCTAssertNil(problem)
        let copy = try XCTUnwrap(copies.first)
        XCTAssertEqual(try String(contentsOf: backups.appendingPathComponent(copy), encoding: .utf8), text)
        let mode = { (url: URL) in try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int }
        XCTAssertEqual(try mode(backups.appendingPathComponent(copy)), 0o600)
        XCTAssertEqual(try mode(cursor.fileURL(home: home)), 0o640)
    }

    func testNothingIsWrittenWhenItCannot() async throws {
        let cursor = try host("cursor")
        try write("{ broken", cursor)
        let layout = await AgentConnector.connect(cursor, helper: helper, home: home, backups: backups)
        XCTAssertEqual(layout, .layout("mcp.json"))
        XCTAssertEqual(try read(cursor), "{ broken")
        try Data([0xFF, 0xFE, 0x00, 0xD8]).write(to: cursor.fileURL(home: home))
        let unreadable = await AgentConnector.connect(cursor, helper: helper, home: home, backups: backups)
        XCTAssertEqual(unreadable, .unreadable("mcp.json"))
        let gone = await AgentConnector.connect(cursor, helper: "/nowhere/mcpock-mcp", home: home, backups: backups)
        XCTAssertEqual(gone, .noHelper)
        XCTAssertEqual(copies, [])
    }

    // MARK: Claude Code

    private actor Asked {
        var words: [[String]] = []
        func note(_ w: [String]) -> Int { words.append(w); return words.count }
    }

    func testClaudeCodeIsAskedWithItsOwnCommand() async throws {
        let code = try host("claude-code"), asked = Asked()
        try write("{\"mcpServers\": {}}", code)
        let problem = await AgentConnector.connect(code, helper: helper, home: home, backups: backups) { words, _ in
            _ = await asked.note(words); return (true, "Added")
        }
        XCTAssertNil(problem)
        let words = await asked.words
        XCTAssertEqual(words, [["mcp", "add", "--scope", "user", "mcpock", "--", helper]])
        XCTAssertEqual(copies.count, 1, "a copy first")
        XCTAssertEqual(try read(code), "{\"mcpServers\": {}}", "mcpock itself never writes it")
    }

    func testAnEntryThatIsThereIsTakenOutFirst() async throws {
        let code = try host("claude-code"), asked = Asked()
        let problem = await AgentConnector.connect(code, helper: helper, home: home, backups: backups) { words, _ in
            await asked.note(words) == 1 ? (false, "MCP server mcpock already exists in user config\n") : (true, "")
        }
        XCTAssertNil(problem)
        let words = await asked.words
        XCTAssertEqual(words.map { $0[1] }, ["add", "remove", "add"])
    }

    /// Review 23 Dec 2026: "Nothing changed" was said with the old entry gone,
    /// and after a slow answer that had worked.
    func testTheFileSaysWhatHappenedWhenClaudeCodeSaysNo() async throws {
        let code = try host("claude-code"), asked = Asked(), file = code.fileURL(home: home)
        let good = "{\"mcpServers\": {\"mcpock\": {\"command\": \"\(helper!)\"}}}"
        try write("{\"mcpServers\": {\"mcpock\": {\"command\": \"/gone/mcpock-mcp\"}}}", code)
        XCTAssertEqual(code.status(home: home), .notConnected, "it starts nothing")
        let tookOut = await AgentConnector.connect(code, helper: helper, home: home, backups: backups) { words, _ in
            switch await asked.note(words) {
            case 1: return (false, "MCP server mcpock already exists in user config")
            case 2: try? "{\"mcpServers\": {}}".write(to: file, atomically: true, encoding: .utf8); return (true, "")
            default: return (false, "Not today")
            }
        }
        XCTAssertEqual(tookOut, .claudeTookOut("Not today"))
        XCTAssertFalse(try XCTUnwrap(tookOut).text.contains("Nothing changed"))
        let late = await AgentConnector.connect(code, helper: helper, home: home, backups: backups) { _, _ in
            try? good.write(to: file, atomically: true, encoding: .utf8); return (false, "it did not answer in time.")
        }
        XCTAssertNil(late, "it is in the file: connected")
        let lateRemove = await AgentConnector.remove(code, home: home, backups: backups) { _, _ in
            try? "{\"mcpServers\": {}}".write(to: file, atomically: true, encoding: .utf8); return (false, "it did not answer in time.")
        }
        XCTAssertNil(lateRemove)
    }

    func testClaudeCodesAnswerIsShownWhenItSaysNo() async throws {
        let code = try host("claude-code")
        let no = await AgentConnector.remove(code, home: home, backups: backups) { _, _ in (false, "\n  Not today\nmore") }
        XCTAssertEqual(no, .claude("Not today"))
        let missing = await AgentConnector.connect(code, helper: helper, home: home, backups: backups) { _, _ in nil }
        XCTAssertEqual(missing, .noClaude)
    }

    /// One project's own entry is not Remove's (`--scope user` would not find
    /// it), and does not count as connected.
    func testOnlyTheUsersOwnListCountsForRemove() throws {
        let code = try host("claude-code")
        try write("{\"projects\": {\"/x\": {\"mcpServers\": {\"mcpock\": {\"command\": \"\(helper!)\"}}}}}", code)
        XCTAssertEqual(code.status(home: home), .notConnected, "Connect adds it for every folder")
        XCTAssertFalse(code.hasOwnEntry(home: home))
    }
}

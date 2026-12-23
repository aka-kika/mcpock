import XCTest
@testable import mcpock

/// The Claude account's connectors and the agents managed online (22 Nov,
/// Kika's picks). mcpock checks neither itself: it reads what Claude Code
/// lists, and links to the vendors' pages. The parsing is pure.
@MainActor
final class ClaudeConnectorsTests: XCTestCase {
    private let listing = """
        Checking MCP server health\u{2026}

        claude.ai Gmail: https://gmail.mcp.claude.com/mcp - \u{2714} Connected
        claude.ai Google Sheets: https://sheetsmcp.googleapis.com/mcp/v1 - \u{2714} Connected
        claude.ai Linear: https://mcp.linear.app/sse (SSE) - \u{2718} Failed to connect \u{2014} SSE error: ECONNREFUSED
        claude.ai Railway: https://mcp.railway.com/mcp - ! Needs authentication
        claude.ai Keyed: https://example.com/api/mcp/0123456789abcdef0123456789abcdef - \u{2714} Connected
        github: npx -y @modelcontextprotocol/server-github - \u{2714} Connected
        context7: https://mcp.context7.com/mcp (HTTP) - \u{2714} Connected
        plugin:design:figma: https://mcp.figma.com/mcp - ! Needs authentication
        """

    func testOnlyTheAccountsConnectorsAreListed() {
        let names = ClaudeConnectors.parse(listing).map(\.name)
        XCTAssertEqual(names, ["Gmail", "Google Sheets", "Linear", "Railway", "Keyed"],
                       "config servers and plugin servers are mcpock's own rows or nobody's")
    }

    func testStatesComeFromClaudeCodesWords() {
        let byName = Dictionary(uniqueKeysWithValues: ClaudeConnectors.parse(listing).map { ($0.name, $0.state) })
        XCTAssertEqual(byName["Gmail"], .connected)
        XCTAssertEqual(byName["Linear"], .failing)
        XCTAssertEqual(byName["Railway"], .needsSignIn)
    }

    /// A connector added from the terminal (`claude mcp add --web`, Claude
    /// Code 2.1.335) is a connector of the account with the name she chose,
    /// and is listed like the others, whatever its spelling.
    func testAConnectorAddedFromTheTerminalIsListed() {
        let listed = ClaudeConnectors.parse("""
            claude.ai notion: https://mcp.notion.com/mcp - \u{2714} Connected
            claude.ai my-feed_2: https://feed.example.com/api/mcp (HTTP) - ! Needs authentication
            notion: https://mcp.notion.com/mcp (HTTP) - \u{2714} Connected
            """)
        XCTAssertEqual(listed.map(\.name), ["notion", "my-feed_2"], "the same server in a config file is mcpock's own row")
        XCTAssertEqual(listed.map(\.host), ["mcp.notion.com", "feed.example.com"])
        XCTAssertEqual(listed.map(\.state), [.connected, .needsSignIn])
        XCTAssertEqual(ClaudeConnectors.usageName("notion"), "claude.ai notion")
    }

    /// The words `claude mcp list` uses today (2.1.352, seen on 18 Dec).
    func testTodaysStatusWords() {
        let listed = ClaudeConnectors.parse("""
            claude.ai Off: https://off.example.com/mcp - \u{2298} Disabled for this project (re-enable via /mcp)
            claude.ai Blocked: https://blocked.example.com/mcp - \u{2718} Blocked by enterprise managed policy
            claude.ai Down: https://down.example.com/mcp - \u{2718} Failed to connect \u{2014} HTTP 502 - Bad Gateway
            claude.ai Waiting: https://waiting.example.com/mcp - \u{23F8} Pending approval (run `claude` to approve)
            """)
        XCTAssertEqual(listed.map(\.state), [.off, .failing, .failing, .unknown])
        XCTAssertEqual(listed.map(\.host), ["off.example.com", "blocked.example.com", "down.example.com", "waiting.example.com"])
        let off = listed[0]
        XCTAssertEqual(off.mark, .off)
        XCTAssertEqual(off.word, "Off")
        XCTAssertFalse(off.needsYou, "switched off is her own choice, not a problem")
        var named = off
        named.offProjects = ["shop"]
        XCTAssertEqual(named.word, "Off in shop")
    }

    /// A connector's URL can carry a key in its path: only the host is kept.
    func testOnlyTheHostIsKept() {
        let keyed = ClaudeConnectors.parse(listing).first { $0.name == "Keyed" }
        XCTAssertEqual(keyed?.host, "example.com")
        XCTAssertEqual(ClaudeConnectors.host(of: "https://user:secret@Host.Example.com:8443/a/b?token=1"), "host.example.com")
        XCTAssertEqual(ClaudeConnectors.host(of: "npx -y something"), "")
        XCTAssertEqual(ClaudeConnectors.host(of: "https://mcp.linear.app/sse (SSE)"), "mcp.linear.app")
        for connector in ClaudeConnectors.parse(listing) {
            XCTAssertFalse(connector.host.contains("/"), connector.name)
            XCTAssertFalse(connector.host.contains("0123456789abcdef"), connector.name)
        }
    }

    func testAStatusItDoesNotKnowIsUnknownNotFine() {
        XCTAssertEqual(ClaudeConnectors.state(of: "something new"), .unknown)
        XCTAssertEqual(ClaudeConnectors.state(of: ""), .unknown)
        XCTAssertEqual(ClaudeConnectors.parse("claude.ai Odd: https://odd.example.com/mcp").first?.state, .unknown)
    }

    func testNothingListedGivesNothing() {
        XCTAssertTrue(ClaudeConnectors.parse("").isEmpty)
        XCTAssertTrue(ClaudeConnectors.parse("Checking MCP server health\u{2026}\n\nNo MCP servers configured.").isEmpty)
        XCTAssertTrue(ClaudeConnectors.parse("claude.ai : https://x.example.com - Connected").isEmpty, "no name, no row")
    }

    func testAConnectorListedTwiceIsOneRow() {
        let twice = "claude.ai Gmail: https://a.example.com - \u{2714} Connected\nclaude.ai gmail: https://b.example.com - \u{2714} Connected"
        XCTAssertEqual(ClaudeConnectors.parse(twice).count, 1)
    }

    func testOffProjectsComeFromTheProjectsLists() {
        let json = """
            {"projects": {
              "/Users/me/code/shop": {"disabledMcpServers": ["claude.ai Gmail", "claude.ai Canva", "github"]},
              "/Users/me/code/blog": {"disabledMcpServers": ["claude.ai Gmail"]},
              "/Users/me/code/quiet": {"mcpServers": {}}
            }, "claudeAiMcpEverConnected": ["claude.ai Gmail"]}
            """
        let off = ClaudeConnectors.offProjects(claudeJSON: Data(json.utf8))
        XCTAssertEqual(off["gmail"], ["blog", "shop"])
        XCTAssertEqual(off["canva"], ["shop"])
        XCTAssertNil(off["github"], "only the account's connectors")
        XCTAssertTrue(ClaudeConnectors.offProjects(claudeJSON: Data("not json".utf8)).isEmpty)
    }

    func testTheWordSaysTheProblemFirstThenWhereItIsOff() {
        let off = ["gmail": ["blog", "shop"], "canva": ["shop"], "linear": ["shop"]]
        let merged = ClaudeConnectors.merged([
            ClaudeConnector(name: "Gmail", host: "", state: .connected),
            ClaudeConnector(name: "Canva", host: "", state: .connected),
            ClaudeConnector(name: "Linear", host: "", state: .failing),
            ClaudeConnector(name: "Zed", host: "", state: .connected),
            ClaudeConnector(name: "Railway", host: "", state: .needsSignIn),
        ], off: off)
        XCTAssertEqual(merged.map(\.name), ["Linear", "Railway", "Canva", "Gmail", "Zed"], "problems first, then by name")
        let word = Dictionary(uniqueKeysWithValues: merged.map { ($0.name, $0.word) })
        XCTAssertEqual(word["Linear"], "Not answering")
        XCTAssertEqual(word["Railway"], "Needs sign-in")
        XCTAssertEqual(word["Canva"], "Off in shop")
        XCTAssertEqual(word["Gmail"], "Off in 2 projects")
        XCTAssertEqual(word["Zed"], .some(nil))
        XCTAssertEqual(merged.first?.mark, .broken)
        let mark = Dictionary(uniqueKeysWithValues: merged.map { ($0.name, $0.mark) })
        XCTAssertEqual(mark["Canva"], .off, "off in a project: the dash, not a green dot")
        XCTAssertEqual(mark["Zed"], .healthy)
        XCTAssertEqual(mark["Linear"], .broken, "a problem outranks off")
    }

    // MARK: - The panel only asks when she turned it on

    private func makePanel() -> (PanelState, UserDefaults) {
        let suite = "mcpock.tests.connectors.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let monitor = HealthMonitor(defaults: defaults)
        return (PanelState(monitor: monitor, defaults: defaults), defaults)
    }

    func testOffByDefaultAndNeverAsked() async {
        let (panel, _) = makePanel()
        var asked = 0
        panel.loadConnectors = { asked += 1; return .connectors([]) }
        panel.refreshConnectorsIfDue(force: true)
        await Task.yield()
        XCTAssertFalse(panel.includesConnectors)
        XCTAssertEqual(asked, 0)
        XCTAssertTrue(panel.connectors.isEmpty)
        XCTAssertNil(panel.connectorsNote)
    }

    func testTurnedOnItAsksOnceAndNotAgainWhileFresh() async throws {
        let (panel, defaults) = makePanel()
        defaults.set(true, forKey: AppPreferences.includeConnectorsKey)
        var asked = 0
        panel.loadConnectors = {
            asked += 1
            return .connectors([ClaudeConnector(name: "Gmail", host: "gmail.mcp.claude.com", state: .connected)])
        }
        panel.refreshConnectorsIfDue()
        XCTAssertEqual(panel.connectorsNote, "Asking Claude Code\u{2026}")
        for _ in 0..<50 where panel.connectors.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(panel.connectors.map(\.name), ["Gmail"])
        XCTAssertNil(panel.connectorsNote)
        panel.refreshConnectorsIfDue()
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(asked, 1, "a fresh list is not asked for again")
        panel.refreshConnectorsIfDue(force: true)
        for _ in 0..<50 where asked < 2 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(asked, 2, "her Refresh asks again")
    }

    func testWhyThereIsNoListIsSaid() async throws {
        let (panel, defaults) = makePanel()
        defaults.set(true, forKey: AppPreferences.includeConnectorsKey)
        panel.loadConnectors = { .unavailable("Claude Code was not found on this Mac.") }
        panel.refreshConnectorsIfDue()
        for _ in 0..<50 where panel.connectorsNote == "Asking Claude Code\u{2026}" { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(panel.connectorsNote, "Claude Code was not found on this Mac.")
        // Turned off again: the section is gone.
        defaults.set(false, forKey: AppPreferences.includeConnectorsKey)
        panel.refreshConnectorsIfDue()
        XCTAssertNil(panel.connectorsNote)
    }

    // MARK: - Managed online

    func testOnlyProductsWithAnAgentOnThisMacAreListed() {
        // No app or folder on this Mac counts: only the agents named.
        func shown(_ agents: [String], enabled: Bool = true) -> [String] {
            ManagedOnline.shown(localAgents: agents, enabled: enabled, exists: { _ in false }).map(\.id)
        }
        XCTAssertEqual(shown(["Cursor", "Code", "Codex"]), ["chatgpt", "cursor"])
        XCTAssertEqual(shown(["Grok Bot", "Hermes \u{00B7} scribe"]), ["grok"])
        XCTAssertEqual(shown(["gemini"]), ["gemini"])
        XCTAssertEqual(shown(["Muse Code"]), ["muse"])
        XCTAssertTrue(shown(["Goose"]).isEmpty)
        XCTAssertTrue(shown(["Cursor"], enabled: false).isEmpty, "turned off in Settings")
    }

    /// Muse keeps its connectors on Meta's cloud computer, and Muse Code may
    /// have no server here: the app or the folder is enough for the row.
    func testMuseIsListedOnceItsAppOrFolderIsHere() {
        let home = NSHomeDirectory()
        for marker in ["/Applications/Muse.app", home + "/Applications/Muse.app", home + "/.config/muse"] {
            let shown = ManagedOnline.shown(localAgents: ["Goose"], enabled: true, exists: { $0 == marker })
            XCTAssertEqual(shown.map(\.id), ["muse"], marker)
        }
        XCTAssertTrue(ManagedOnline.shown(localAgents: ["Goose"], enabled: false, exists: { _ in true }).isEmpty)
        // No other product is listed for an app alone.
        XCTAssertEqual(ManagedOnline.shown(localAgents: [], enabled: true, exists: { _ in true }).map(\.id), ["muse"])
    }

    func testEveryManagedAgentHasARealWebAddress() {
        for agent in ManagedOnline.all {
            let url = URL(string: agent.url)
            XCTAssertEqual(url?.scheme, "https", agent.id)
            XCTAssertFalse(url?.host?.isEmpty ?? true, agent.id)
            XCTAssertFalse(agent.help.isEmpty, agent.id)
        }
        XCTAssertEqual(Set(ManagedOnline.all.map(\.id)).count, ManagedOnline.all.count)
    }

    func testTypedNamesAreTidied() {
        XCTAssertEqual(ManagedOnline.names("notion, canva ,  , Notion\nlinear"), ["notion", "canva", "linear"])
        XCTAssertTrue(ManagedOnline.names("  ").isEmpty)
    }

    /// A name may come with its address; an address alone is named after its host.
    func testTypedNamesMayCarryAnAddress() {
        let servers = ManagedOnline.servers(
            "notion, bridge https://mac.example.ts.net:8445/k/secret/mcp\nhttps://mcp.example.com/mcp, "
            + "local = http://127.0.0.1:4342/mcp, Notion, ftp://files.example.com, : ")
        XCTAssertEqual(servers.map(\.name), ["notion", "bridge", "mcp.example.com", "local", "ftp://files.example.com"])
        XCTAssertEqual(servers.map(\.url), [
            nil, "https://mac.example.ts.net:8445/k/secret/mcp", "https://mcp.example.com/mcp",
            "http://127.0.0.1:4342/mcp", nil,
        ])
        // Only the host is ever shown: the path can carry a key.
        XCTAssertEqual(servers[1].host, "mac.example.ts.net")
        XCTAssertEqual(ManagedOnline.names("bridge https://example.com/mcp, canva"), ["bridge", "canva"])
    }

    /// A server that asks for a key answers: the key stays with the agent.
    func testWhatATypedAddressAnswered() {
        let server = ManagedOnlineServer(name: "bridge", url: "https://mac.example.ts.net/k/secret/mcp")
        let fine = ManagedOnlineCheck(ProbeResult(state: .healthy, failureReason: nil, tools: nil))
        XCTAssertEqual(fine.state, .answers)
        XCTAssertEqual(fine.mark, .healthy)
        XCTAssertEqual(fine.word, "Answers")

        let locked = ManagedOnlineCheck(ProbeResult(
            state: .broken, failureReason: "Needs authentication (HTTP 401)", tools: nil, needsAttention: true))
        XCTAssertEqual(locked.state, .asksForKey)
        XCTAssertEqual(locked.mark, .healthy)
        XCTAssertFalse(locked.isProblem)
        XCTAssertTrue(locked.help(server: server, agent: "Muse").contains("asks for a key, which stays with Muse"))

        let gone = ManagedOnlineCheck(ProbeResult(state: .broken, failureReason: "Could not connect to the server.", tools: nil))
        XCTAssertEqual(gone.state, .notAnswering)
        XCTAssertEqual(gone.mark, .broken)
        XCTAssertEqual(gone.word, "Not answering")
        let help = gone.help(server: server, agent: "Muse")
        XCTAssertTrue(help.contains("Could not connect to the server."))
        XCTAssertTrue(help.contains("mac.example.ts.net"))
        XCTAssertFalse(help.contains("secret"), "the path never shows")
    }

    private final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var urls: [String] = []
        func add(_ url: String) { lock.lock(); urls.append(url); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return urls }
    }

    /// The panel asks a typed address once, again on Refresh, and forgets one she removed.
    func testThePanelAsksTypedAddresses() async throws {
        let (panel, defaults) = makePanel()
        panel.managedOnlineMarkerExists = { $0 == "/Applications/Muse.app" }
        XCTAssertEqual(panel.managedOnline.map(\.id), ["muse"])
        let asked = Asked()
        panel.checkManagedOnline = { server in
            asked.add(server.url ?? "")
            return ManagedOnlineCheck(state: server.name == "bridge" ? .asksForKey : .notAnswering, reason: "HTTP 500")
        }

        // Names with no address: nothing to ask.
        AppPreferences.saveManagedOnlineNames(["muse": "notion"], to: defaults)
        panel.refreshManagedOnlineIfDue()
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertTrue(asked.all.isEmpty)

        AppPreferences.saveManagedOnlineNames(
            ["muse": "notion, bridge https://a.example/mcp, old https://b.example/mcp", "chatgpt": "x https://c.example/mcp"],
            to: defaults)
        XCTAssertEqual(panel.managedOnlineServers(for: ManagedOnline.all.first { $0.id == "muse" }!).map(\.name),
                       ["notion", "bridge", "old"])
        panel.refreshManagedOnlineIfDue()
        XCTAssertEqual(panel.managedOnlineChecking, ["https://a.example/mcp", "https://b.example/mcp"])
        for _ in 0..<100 where panel.managedOnlineChecks.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(panel.managedOnlineChecks["https://a.example/mcp"]?.state, .asksForKey)
        XCTAssertEqual(panel.managedOnlineChecks["https://b.example/mcp"]?.state, .notAnswering)
        XCTAssertEqual(Set(asked.all), ["https://a.example/mcp", "https://b.example/mcp"],
                       "an agent that is not shown has nothing asked")
        for _ in 0..<100 where !panel.managedOnlineChecking.isEmpty { try await Task.sleep(for: .milliseconds(10)) }

        panel.refreshManagedOnlineIfDue()
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(asked.all.count, 2, "fresh answers are not asked for again")

        panel.refreshManagedOnlineIfDue(force: true)
        for _ in 0..<100 where asked.all.count < 4 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(asked.all.count, 4, "her Refresh asks again")
        for _ in 0..<100 where !panel.managedOnlineChecking.isEmpty { try await Task.sleep(for: .milliseconds(10)) }

        // One removed, one new: only the new one is asked, the old answer goes.
        AppPreferences.saveManagedOnlineNames(["muse": "bridge https://a.example/mcp, new https://d.example/mcp"], to: defaults)
        panel.refreshManagedOnlineIfDue()
        for _ in 0..<100 where panel.managedOnlineChecks["https://d.example/mcp"] == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(Set(panel.managedOnlineChecks.keys), ["https://a.example/mcp", "https://d.example/mcp"])
        XCTAssertEqual(asked.all.count, 5)

        // The section turned off: nothing is asked.
        defaults.set(false, forKey: AppPreferences.showManagedOnlineKey)
        panel.refreshManagedOnlineIfDue(force: true)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(asked.all.count, 5)
    }

    /// Outside a normal run (the demo, the tests) no typed address is asked for real.
    func testStandInsNeverAskATypedAddress() async {
        for standIns in [PanelState.standIns(isDemo: true, isHostingTests: false),
                         PanelState.standIns(isDemo: false, isHostingTests: true)] {
            let answer = await standIns?.managedOnline(ManagedOnlineServer(name: "x", url: "https://example.com/mcp"))
            XCTAssertNil(answer)
        }
    }

    func testTypedNamesAreSavedPerAgentAndBlanksDropped() {
        let (_, defaults) = makePanel()
        AppPreferences.saveManagedOnlineNames(["chatgpt": "notion, canva", "grok": "  "], to: defaults)
        XCTAssertEqual(AppPreferences.loadManagedOnlineNames(from: defaults), ["chatgpt": "notion, canva"])
        XCTAssertTrue(AppPreferences.loadShowManagedOnline(from: defaults), "on by default")
        XCTAssertFalse(AppPreferences.loadIncludeConnectors(from: defaults), "off by default")
    }

    func testTheDemoConnectorsShowEveryState() {
        XCTAssertEqual(DemoData.connectors.first?.name, "Google Drive", "the failing one first")
        XCTAssertEqual(DemoData.connectors.first { $0.name == "Canva" }?.word, "Off in shop")
        XCTAssertNil(DemoData.connectors.first { $0.name == "Gmail" }?.word)
    }
}

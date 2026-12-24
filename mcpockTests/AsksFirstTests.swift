import XCTest
@testable import mcpock

/// An agent's ask is on top of the panel, and never outlives its server
/// (Kika, 25 Dec 2026: she opened the servers one by one to find the ask, and
/// the menu bar still showed it after the server was gone). The files live in
/// a temporary folder; nothing real is read or written.
@MainActor
final class AsksFirstTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!
    private var home: URL!

    override func setUpWithError() throws {
        suite = "mcpock.tests.asks.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        home = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("mcpock-asks-first-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".cursor"), withIntermediateDirectories: true)
        ParsedFileCache.removeAll()
    }

    override func tearDown() {
        defaults.retireSuite(named: suite)
        try? FileManager.default.removeItem(at: home)
        ParsedFileCache.removeAll()
    }

    private var configFile: String { home.appendingPathComponent(".cursor/mcp.json").path }

    private func writeServers(_ names: [String]) throws {
        let servers = Dictionary(uniqueKeysWithValues: names.map { ($0, ["command": "/usr/bin/true"]) })
        try JSONSerialization.data(withJSONObject: ["mcpServers": servers]).write(to: URL(fileURLWithPath: configFile))
        ParsedFileCache.removeAll()
    }

    private func makeState(_ names: [String]) async throws -> PanelState {
        try writeServers(names)
        let monitor = HealthMonitor(defaults: defaults)
        let registry = [KnownAgent(label: "Cursor", path: configFile, shape: .json)]
        let parked = home.appendingPathComponent("parked")
        monitor.discover = { ConfigDiscovery.discover(registry: registry, scanRoots: [], parkedDirectory: parked) }
        monitor.switchParked = parked
        monitor.switchBackups = home.appendingPathComponent("backups")
        monitor.claudeSettingsPath = home.appendingPathComponent(".claude/settings.json").path
        monitor.probe = { _, _ in ProbeResult(state: .healthy, failureReason: nil, tools: []) }
        await monitor.reloadConfigs()
        return PanelState(monitor: monitor, defaults: defaults)
    }

    private func askCenter(now: @escaping () -> Date = Date.init) -> AskCenter {
        AskCenter(folder: home.appendingPathComponent("asks"), historyFile: home.appendingPathComponent("asks-answered.json"), now: now)
    }

    @discardableResult
    private func leaveAsk(_ server: String, agent: String = "OpenCode", asked: Date = Date()) throws -> AgentAsk {
        let ask = AgentAsk(id: UUID().uuidString, server: server, tool: nil, action: .turnOff, reason: "never used",
                           agent: agent, asked: asked)
        try AskBox.write(ask, to: home.appendingPathComponent("asks"))
        return ask
    }

    /// The app's own wiring (`MCPockApp`), without its notifications.
    private func wire(_ asks: AskCenter, to state: PanelState) {
        state.asks = asks
        state.monitor.askRecords = { [weak asks] in asks?.records ?? [] }
        asks.isListed = { [weak monitor = state.monitor] in monitor?.lists($0) }
        state.monitor.onConfigsRead = { [weak asks] in asks?.configsRead() }
    }

    // MARK: - An ask never outlives its server

    func testTheMenuBarLetsGoWhenTheAskedServerIsRemoved() async throws {
        let state = try await makeState(["github", "linear"])
        let asks = askCenter()
        wire(asks, to: state)
        var gone: [String] = []
        asks.onGone = { gone += $0 }
        let ask = try leaveAsk("github")
        asks.start()
        defer { asks.stop() }
        XCTAssertTrue(asks.hasWaiting)

        try writeServers(["linear"])
        await state.monitor.reloadConfigs()
        XCTAssertEqual(state.monitor.groups.map(\.name), ["linear"], "no row and no card to answer on")
        XCTAssertFalse(asks.hasWaiting, "nothing is left to answer, so the icon lets go")
        XCTAssertEqual(gone, [ask.id], "its notification goes too")
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("asks/\(ask.id).json").path))
        XCTAssertEqual(state.agentsAsking, 0)

        // The agent reads why.
        let status = state.monitor.statusSnapshot()
        XCTAssertEqual(status.asks?.map(\.state), [.expired])
        XCTAssertEqual(status.asks?.first?.serverGone, true)
        let text = StatusReport.askLines(status.asks, now: Date()).joined(separator: "\n")
        XCTAssertTrue(text.contains("OpenCode asked to turn github off"), text)
        XCTAssertTrue(text.contains("ended by itself, because github is no longer in any agent's config"), text)
        XCTAssertFalse(text.contains("after a day"), text)
    }

    /// At launch the asks are read before the configs: no server is known
    /// yet, and none of them is "gone" for that.
    func testNothingEndsBeforeTheConfigsWereRead() async throws {
        let monitor = HealthMonitor(defaults: defaults)
        XCTAssertNil(monitor.lists("github"))
        let state = PanelState(monitor: monitor, defaults: defaults)
        let asks = askCenter()
        wire(asks, to: state)
        try leaveAsk("github")
        try leaveAsk("old-one")
        asks.start()
        defer { asks.stop() }
        XCTAssertEqual(asks.waiting.count, 2)
        let listed = config("GitHub")
        monitor.discover = { [listed] }
        await monitor.reloadConfigs()
        XCTAssertEqual(asks.waiting.map(\.server), ["github"], "listed, however its name is written; the other one is gone")
    }

    private func config(_ name: String) -> ServerConfig {
        ServerConfig(id: "reg:Cursor:global:\(name)", name: name, source: ServerSource(label: "Cursor", path: "/x/mcp.json"),
                     projectPath: nil, transport: .stdio, command: "run-\(name)", args: [], env: [:], url: nil, headers: [:])
    }

    /// Turned off everywhere is not gone: its row is there, and so is the ask.
    func testAServerTurnedOffKeepsItsAsk() async throws {
        let state = try await makeState(["github", "linear"])
        let asks = askCenter()
        wire(asks, to: state)
        try leaveAsk("github")
        asks.start()
        defer { asks.stop() }
        _ = await state.monitor.applySwitch(state.monitor.switchPlan(groupName: "github", turnOn: false))
        XCTAssertEqual(state.monitor.groups.first { $0.name == "github" }?.state, .off)
        XCTAssertEqual(asks.waiting.count, 1)
    }

    // MARK: - A hidden server

    func testAnAskForAHiddenServerIsOnTopAndYesOpensItsCard() async throws {
        let state = try await makeState(["github", "linear"])
        state.monitor.setHidden(true, name: "github")
        let asks = askCenter()
        wire(asks, to: state)
        let ask = try leaveAsk("github")
        asks.start()
        defer { asks.stop() }
        await state.monitor.reloadConfigs()
        XCTAssertFalse(state.listIDs.contains(MapModel.serverID("github")), "no row of its own in the list")
        XCTAssertEqual(state.asksOnTop.map(\.id), [ask.id])

        state.answerAskOnTop(ask, yes: true)
        XCTAssertTrue(state.isCardOpen)
        XCTAssertEqual(state.selectedGroup?.name, "github")
        XCTAssertEqual(state.pendingAsk?.id, ask.id)
        XCTAssertEqual(state.pendingSwitch?.changes.count, 1, "the usual sheet; nothing written yet")
        XCTAssertTrue(state.takeListKeepsPlace(), "the ask stays in sight")
        XCTAssertFalse(state.takeListKeepsPlace(), "once")
        XCTAssertTrue(asks.hasWaiting, "Yes alone ends nothing")
    }

    // MARK: - Two asks, and the menu bar after the last answer

    func testTwoAsksAreAnsweredOneByOneAndThenTheMenuBarLetsGo() async throws {
        let state = try await makeState(["github", "linear"])
        let asks = askCenter()
        wire(asks, to: state)
        let first = try leaveAsk("github", asked: Date().addingTimeInterval(-60))
        let second = try leaveAsk("linear")
        asks.start()
        defer { asks.stop() }
        XCTAssertEqual(state.asksOnTop.map(\.id), [first.id, second.id], "oldest first")
        XCTAssertEqual(state.agentsAsking, 1, "one agent, two asks")

        // Yes on one, then on the other: the sheet is the last one's.
        state.answerAskOnTop(first, yes: true)
        state.answerAskOnTop(second, yes: true)
        XCTAssertEqual(state.selectedGroup?.name, "linear")
        XCTAssertEqual(state.pendingAsk?.id, second.id)
        state.confirmSwitch()
        // While that one is written, a press on the other does nothing.
        XCTAssertTrue(state.isApplyingSwitch)
        state.answerAskOnTop(first, yes: true)
        XCTAssertEqual(state.pendingAsk?.id, second.id)
        for _ in 0..<150 where asks.waiting.count > 1 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(asks.waiting.map(\.id), [first.id])
        XCTAssertEqual(asks.answered.map(\.state), [.done])
        XCTAssertTrue(asks.hasWaiting, "one is left")

        state.answerAskOnTop(first, yes: false)
        XCTAssertFalse(asks.hasWaiting, "the last answer turns the icon's dot off")
        XCTAssertEqual(state.asksOnTop, [])
        XCTAssertEqual(PanelTopView.title(asking: state.agentsAsking, needs: 0, first: nil, checking: false), "All fine")
        XCTAssertEqual(state.monitor.groups.first { $0.name == "github" }?.state != .off, true, "No changed nothing")
    }

    /// No on an ask whose sheet is open beside the panel closes that sheet:
    /// its button would still have written what she just refused.
    func testNoClosesTheOpenSheetOfThatAsk() async throws {
        let state = try await makeState(["github", "linear"])
        let asks = askCenter()
        wire(asks, to: state)
        let ask = try leaveAsk("github")
        let other = try leaveAsk("linear")
        asks.start()
        defer { asks.stop() }
        state.answerAskOnTop(ask, yes: true)
        XCTAssertNotNil(state.pendingSwitch)
        state.answerAskOnTop(other, yes: false)
        XCTAssertNotNil(state.pendingSwitch, "another ask's No leaves it open")
        state.answerAskOnTop(ask, yes: false)
        XCTAssertNil(state.pendingSwitch)
        XCTAssertFalse(asks.hasWaiting)
    }

    // MARK: - On top of the panel

    func testTheTopLineSaysWhoAsksAndNeverAllFine() {
        let title = { (asking: Int, needs: Int, checking: Bool) in
            PanelTopView.title(asking: asking, needs: needs, first: "figma", checking: checking)
        }
        XCTAssertEqual(title(0, 0, false), "All fine")
        XCTAssertEqual(title(0, 0, true), "Checking")
        XCTAssertEqual(title(0, 1, false), "figma needs you")
        XCTAssertEqual(title(0, 3, false), "3 need you")
        XCTAssertEqual(title(1, 0, false), "1 agent asks you")
        XCTAssertEqual(title(1, 0, true), "1 agent asks you")
        XCTAssertEqual(title(1, 2, false), "1 agent asks you", "the servers are still first in the list")
        XCTAssertEqual(title(2, 0, false), "2 agents ask you")
    }

    func testAsksStepAsideForASearchAndComeBack() async throws {
        let state = try await makeState(["github"])
        let asks = askCenter()
        wire(asks, to: state)
        try leaveAsk("github")
        try leaveAsk("github", agent: "Claude Code")
        asks.start()
        defer { asks.stop() }
        XCTAssertEqual(state.agentsAsking, 2)
        state.openSearch()
        XCTAssertEqual(state.asksOnTop.count, 2, "an empty field hides nothing")
        state.query = "git"
        XCTAssertEqual(state.asksOnTop, [])
        XCTAssertEqual(state.agentsAsking, 2, "the top line still says it")
        let before = state.asksFocusRequest
        state.showAsks()
        XCTAssertEqual(state.asksOnTop.count, 2)
        XCTAssertFalse(state.isSearchOpen)
        XCTAssertEqual(state.asksFocusRequest, before + 1)
        state.monitor.switchesEnabled = false
        XCTAssertEqual(state.asksOnTop, [], "no switch works in demo mode")
        XCTAssertEqual(state.agentsAsking, 0)
    }

    func testTheListKeepsItsRoomUnderAnAsk() {
        for open in [false, true] {
            let plain = MenuBarPanelView.serverListHeight(searchOpen: open, hasCalls: true)
            let asked = MenuBarPanelView.serverListHeight(searchOpen: open, hasCalls: true, hasAsks: true)
            XCTAssertEqual(asked, plain + PanelListHeader.height, "SERVERS scrolls with the list then")
        }
    }

    // MARK: - Words

    func testTheWords() {
        let asked = Date(timeIntervalSince1970: 1_800_000_000)
        let ask = AgentAsk(id: "a", server: "github", tool: nil, action: .turnOff, reason: "never used", agent: "OpenCode", asked: asked)
        XCTAssertEqual(AskText.title(ask, namesServer: true), "OpenCode asks to turn github off")
        XCTAssertEqual(AskText.title(ask, namesServer: false), "OpenCode asks to turn this server off")
        XCTAssertEqual(AskText.endsIn(ask, now: asked.addingTimeInterval(300)), "Ends in 23 h")
        XCTAssertEqual(AskText.reminder(ask, now: ask.ends.addingTimeInterval(-55 * 60)),
                       "Ends in 55 min: OpenCode asks to turn github off")
        XCTAssertTrue(AskText.when(ask, now: asked.addingTimeInterval(300)).hasSuffix("ends in 23 h if you don't answer"))
        var tool = ask
        tool.tool = "delete_repository"
        tool.action = .hideTool
        XCTAssertEqual(AskText.title(tool, namesServer: true), "OpenCode asks to hide delete_repository in github")
    }

    // MARK: - The reminder

    func testOneReminderInTheLastHour() throws {
        var now = Date()
        let asks = askCenter { now }
        var said: [String] = [], reminded: [String] = []
        asks.onNew = { said += $0.map(\.id) }
        asks.onEnding = { reminded += $0.map(\.id) }
        let ask = try leaveAsk("github", asked: now)
        let late = try leaveAsk("linear", asked: now.addingTimeInterval(-AgentAsk.lifetime + 1800))
        asks.start()
        defer { asks.stop() }
        XCTAssertEqual(Set(said), [ask.id, late.id])
        XCTAssertEqual(reminded, [], "one first seen in its last hour is said once, not twice")

        now = ask.ends.addingTimeInterval(-AgentAsk.remindBefore - 60)
        asks.reload()
        XCTAssertEqual(reminded, [])
        now = ask.ends.addingTimeInterval(-AgentAsk.remindBefore + 60)
        asks.reload()
        asks.reload()
        XCTAssertEqual(reminded, [ask.id], "one reminder")

        // Kept across launches.
        let again = askCenter { now }
        var twice = 0
        again.onEnding = { twice += $0.count }
        again.start()
        defer { again.stop() }
        XCTAssertEqual(again.waiting.map(\.id), [ask.id])
        XCTAssertEqual(twice, 0)
    }

    /// The history file from before the reminder has no list of them.
    func testAnOlderHistoryFileStillReads() throws {
        let file = home.appendingPathComponent("asks-answered.json")
        try Data(#"{"answered":[],"notified":["x"]}"#.utf8).write(to: file)
        let ask = try leaveAsk("github")
        let asks = askCenter()
        asks.start()
        defer { asks.stop() }
        XCTAssertEqual(asks.waiting.map(\.id), [ask.id])
        XCTAssertEqual(asks.answered, [])
    }

    /// A helper from before the update reads the same status file in sessions
    /// still open: the record's words are the ones it knows.
    func testTheRecordStaysReadableForAnOlderHelper() throws {
        let record = AskRecord(id: "a", server: "github", tool: nil, action: .turnOff, agent: "OpenCode", asked: Date(),
                               state: .expired, answered: Date(), serverGone: true)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: MCPockStatus.encoder().encode(record)) as? [String: Any])
        XCTAssertEqual(object["state"] as? String, "expired")
        let old = Data(#"{"id":"a","server":"s","action":"turn_off","agent":"x","asked":"2026-12-25T00:00:00Z","state":"expired"}"#.utf8)
        XCTAssertNil(try MCPockStatus.decoder().decode(AskRecord.self, from: old).serverGone)
    }

    // MARK: - Notifications off

    func testWhenNotificationsAreOff() {
        XCTAssertTrue(NotificationAccess.isOff(status: .denied, banners: .enabled, list: .enabled))
        XCTAssertFalse(NotificationAccess.isOff(status: .notDetermined, banners: .disabled, list: .disabled),
                       "never asked: macOS asks when the first ask comes")
        XCTAssertFalse(NotificationAccess.isOff(status: .authorized, banners: .enabled, list: .disabled))
        XCTAssertFalse(NotificationAccess.isOff(status: .authorized, banners: .disabled, list: .enabled))
        XCTAssertTrue(NotificationAccess.isOff(status: .authorized, banners: .disabled, list: .disabled))
        XCTAssertEqual(NotificationAccess.settingsURL(bundleID: "com.mcpock.app")?.absoluteString,
                       "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.mcpock.app")
    }
}

import XCTest
@testable import mcpock

/// 1.21 (Kika's pick from the second polish mock, 18 Dec): a folded "Changed
/// this week" line at the end of the list. mcpock writes down a server added
/// to an agent, removed from one, or with a changed tool list.
@MainActor
final class ChangeLogTests: XCTestCase {
    private static var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    /// Friday 18 Dec 2026, 10:00 UTC.
    private static let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 10))!
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suite = "mcpock.tests.changelog.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.retireSuite(named: suite)
        super.tearDown()
    }

    private func ago(_ days: Int, hours: Int = 0) -> Date {
        Self.calendar.date(byAdding: .hour, value: -(days * 24 + hours), to: Self.now)!
    }

    private func pair(_ server: String, _ agent: String) -> ChangeLog.Declaration {
        ChangeLog.Declaration(server: server, agent: agent)
    }

    private func note(_ log: inout ChangeLog, _ pairs: [ChangeLog.Declaration],
                      tools: [(server: String, change: ToolChange)] = [], at date: Date) {
        log.note(declarations: pairs, toolChanges: tools, now: date, calendar: Self.calendar)
    }

    private func week(_ log: ChangeLog) -> [ChangeLog.Row] {
        log.week(now: Self.now, calendar: Self.calendar)
    }

    private func change(added: [String] = [], removed: [String] = [], changed: [String] = []) -> ToolChange {
        ToolChange(added: added, removed: removed, changed: changed, since: ago(10))
    }

    // MARK: - What is written down

    func testTheFirstLookOnlyRemembers() {
        var log = ChangeLog()
        note(&log, [pair("linear", "Code"), pair("notion", "Cursor")], at: ago(1))
        XCTAssertTrue(log.events.isEmpty, "a new install never lists every server as added")
        XCTAssertEqual(log.known?.count, 2)
    }

    func testAServerAddedToAnAgentAndOneRemovedAreNamed() {
        var log = ChangeLog()
        note(&log, [pair("linear", "Code"), pair("sentry", "Code")], at: ago(3))
        note(&log, [pair("linear", "Code"), pair("linear", "Cursor")], at: ago(2))
        XCTAssertEqual(log.events.map(\.kind), [.added, .removed])
        XCTAssertEqual(week(log).map(\.server), ["linear", "sentry"])
        XCTAssertEqual(week(log).map(\.text), ["Added to Cursor", "Removed from Claude Code"])
        XCTAssertEqual(week(log).map(\.day), ["Wed", "Wed"])
    }

    func testNothingNewWritesNothing() {
        var log = ChangeLog()
        note(&log, [pair("linear", "Code")], at: ago(2))
        let before = log
        note(&log, [pair("Linear", "Code")], at: ago(1))
        XCTAssertEqual(log, before, "the same server, spelled another way, is the same pair")
    }

    func testAToolChangeIsWrittenOnceUntilSheLooked() {
        var log = ChangeLog()
        note(&log, [pair("linear", "Code")], at: ago(4))
        let first = change(added: ["a", "b"])
        note(&log, [pair("linear", "Code")], tools: [("linear", first)], at: ago(3))
        note(&log, [pair("linear", "Code")], tools: [("linear", first)], at: ago(3, hours: -1))
        XCTAssertEqual(log.events.count, 1, "the same change at the next check is not news")
        XCTAssertEqual(week(log).first?.text, "2 new tools")

        // She pressed OK: the list is fine again, and a later change is news.
        note(&log, [pair("linear", "Code")], at: ago(2))
        note(&log, [pair("linear", "Code")], tools: [("linear", first)], at: ago(1))
        XCTAssertEqual(log.events.count, 2)

        // Another change while the first is not looked at yet is news too.
        note(&log, [pair("linear", "Code")], tools: [("linear", change(added: ["a", "b"], removed: ["c"]))], at: ago(0, hours: 1))
        XCTAssertEqual(log.events.count, 3)
        XCTAssertEqual(week(log).first?.text, "Tools changed \u{00B7} 2 new tools", "one row per server, the newest first")
        XCTAssertEqual(week(log).count, 1)
    }

    func testTheSavedRecordHoldsNoToolName() throws {
        var log = ChangeLog()
        note(&log, [pair("linear", "Code")], at: ago(2))
        note(&log, [pair("linear", "Code")], tools: [("linear", change(added: ["delete_all_issues"]))], at: ago(1))
        let events = String(decoding: try JSONEncoder().encode(log.events), as: UTF8.self)
        XCTAssertFalse(events.contains("delete_all_issues"), "a count in words, never a tool's name")
        XCTAssertTrue(events.contains("1 new tool"))
    }

    // MARK: - The week

    func testOnlyTheLastSevenDaysShowAndThirtyAreKept() {
        var log = ChangeLog()
        note(&log, [pair("a", "Code")], at: ago(40))
        note(&log, [pair("a", "Code"), pair("old", "Code")], at: ago(35))
        note(&log, [pair("a", "Code"), pair("old", "Code"), pair("b", "Code")], at: ago(8))
        note(&log, [pair("a", "Code"), pair("old", "Code"), pair("b", "Code"), pair("c", "Code")], at: ago(6))
        note(&log, [pair("a", "Code"), pair("old", "Code"), pair("b", "Code"), pair("c", "Code")], at: Self.now)
        XCTAssertEqual(log.events.map(\.server), ["b", "c"], "past 30 days is dropped")
        XCTAssertEqual(week(log).map(\.server), ["c"], "8 days ago is not this week")
    }

    func testTheDayIsTodayYesterdayOrTheWeekday() {
        XCTAssertEqual(ChangeLogText.day(Self.now, now: Self.now, calendar: Self.calendar), "Today")
        XCTAssertEqual(ChangeLogText.day(ago(1), now: Self.now, calendar: Self.calendar), "Yesterday")
        XCTAssertEqual(ChangeLogText.day(ago(3), now: Self.now, calendar: Self.calendar), "Tue")
        XCTAssertEqual(ChangeLogText.title(count: 3), "Changed this week \u{00B7} 3")
    }

    func testManyChangesToOneServerAreCounted() {
        var log = ChangeLog()
        log.events = [
            ChangeLog.Event(server: "linear", kind: .added, agent: "Cursor", detail: nil, at: ago(3)),
            ChangeLog.Event(server: "linear", kind: .added, agent: "Grok", detail: nil, at: ago(2)),
            ChangeLog.Event(server: "linear", kind: .tools, agent: nil, detail: "1 tool gone", at: ago(1)),
        ]
        XCTAssertEqual(week(log).first?.text, "1 tool gone \u{00B7} Added to Grok \u{00B7} +1")
        XCTAssertEqual(week(log).first?.day, "Yesterday")
    }

    // MARK: - The monitor and the panel

    private func config(_ name: String, source: ServerSource = .code) -> ServerConfig {
        ServerConfig(id: "\(source.label):\(name)", name: name, source: source, projectPath: nil, transport: .stdio,
                     command: "\(name)-mcp", args: [], env: [:], url: nil, headers: [:])
    }

    func testAFullCheckWritesDownWhatChangedAndItStaysAfterARestart() async throws {
        let box = ConfigBox([config("linear")])
        let monitor = HealthMonitor(defaults: defaults)
        monitor.discover = { box.configs }   // never scans this Mac
        monitor.probe = { _, _ in ProbeResult(state: .healthy, failureReason: nil, tools: []) }
        await monitor.reloadConfigs()
        monitor.recordChanges(now: ago(2))
        XCTAssertTrue(monitor.changeLog.events.isEmpty, "the first look only remembers")

        box.configs = [config("linear"), config("notion")]
        await monitor.reloadConfigs()
        monitor.recordChanges(now: ago(1))
        XCTAssertEqual(monitor.changeLog.events.map(\.server), ["notion"])
        XCTAssertEqual(monitor.changeLog.events.first?.kind, .added)

        let again = HealthMonitor(defaults: defaults)
        XCTAssertEqual(again.changeLog, monitor.changeLog)
    }

    func testTheFoldIsNotASearchResult() async throws {
        let monitor = HealthMonitor(defaults: defaults)
        var log = ChangeLog()
        log.events = [ChangeLog.Event(server: "linear", kind: .added, agent: "Cursor", detail: nil, at: Date())]
        monitor.seedChangeLog(log)
        let panel = PanelState(monitor: monitor, defaults: defaults)
        XCTAssertEqual(panel.changedRows().map(\.server), ["linear"])
        panel.query = "lin"
        XCTAssertTrue(panel.changedRows().isEmpty)
        panel.query = ""
        XCTAssertEqual(panel.changedRows().map(\.server), ["linear"])
    }

    /// The saved file keeps no tool's name (review 22 Dec 2026): a change
    /// is told from the next by a fingerprint.
    func testAToolChangeIsKeptAsAFingerprintNotNames() {
        let change = ToolChange(added: ["create_issue"], removed: ["old_tool"], since: Date())
        let key = ChangeLog.toolKey(change)
        XCTAssertFalse(key.contains("create_issue"))
        XCTAssertFalse(key.contains("old_tool"))
        XCTAssertEqual(key, ChangeLog.toolKey(ToolChange(added: ["create_issue"], removed: ["old_tool"], since: Date())))
        XCTAssertNotEqual(key, ChangeLog.toolKey(ToolChange(added: ["create_issue"], since: Date())))
    }
}

/// The configs a test's stand-in discovery hands out, changeable between checks.
private final class ConfigBox: @unchecked Sendable {
    var configs: [ServerConfig]
    init(_ configs: [ServerConfig]) { self.configs = configs }
}

import XCTest
@testable import mcpock

/// 1.21 (Kika's pick from the polish mock, 18 Dec): mcpock writes down how
/// each server did, day by day, and a card draws the last 7 or 30 days.
/// Each test uses its own defaults suite, a scratch folder and a stand-in
/// check: nothing here starts a server or touches the real record.
@MainActor
final class HealthHistoryTests: XCTestCase {
    private static var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    /// 18 Dec 2026, 10:00 UTC.
    private static let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 10))!
    private var suite: String!
    private var defaults: UserDefaults!
    private var folder: URL!

    override func setUp() {
        super.setUp()
        suite = "mcpock.tests.health.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("mcpock-health-\(UUID().uuidString)")
    }

    override func tearDown() {
        defaults.retireSuite(named: suite)
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func at(day: Int, hour: Int = 10, minute: Int = 0) -> Date {
        Self.calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func record(_ history: inout HealthHistory, _ level: HealthHistory.Level, _ reason: String? = nil, at date: Date) {
        history.record(name: "linear", level: level, reason: reason, now: date, calendar: Self.calendar)
    }

    private func marks(_ history: HealthHistory, span: Int = 7) -> [HealthHistory.Mark] {
        history.marks(for: "linear", span: span, now: Self.now, calendar: Self.calendar)
    }

    // MARK: - What a day keeps

    func testADayKeepsTheWorstStateAndItsReason() {
        var history = HealthHistory()
        record(&history, .fine, at: at(day: 18, hour: 8))
        record(&history, .degraded, "Slow", at: at(day: 18, hour: 9))
        record(&history, .broken, "Could not start: command not found", at: at(day: 18, hour: 9, minute: 5))
        record(&history, .fine, at: at(day: 18, hour: 9, minute: 10))
        let today = marks(history).last
        XCTAssertEqual(today?.level, .broken)
        XCTAssertEqual(today?.reason, "Could not start: command not found")
    }

    func testAFineDayHasNoReason() {
        var history = HealthHistory()
        record(&history, .fine, "left over", at: Self.now)
        XCTAssertNil(marks(history).last?.reason)
        XCTAssertEqual(marks(history).last?.level, .fine)
    }

    func testTroubleLastsFromTheCheckThatFoundItToTheNext() {
        var history = HealthHistory()
        record(&history, .broken, "Broken", at: at(day: 18, hour: 8))
        record(&history, .broken, "Broken", at: at(day: 18, hour: 8, minute: 10))
        record(&history, .fine, at: at(day: 18, hour: 8, minute: 20))
        record(&history, .fine, at: at(day: 18, hour: 8, minute: 30))
        XCTAssertEqual(marks(history).last?.problemSeconds, 20 * 60)
    }

    func testANightAsleepIsNotCountedAsANightBroken() {
        var history = HealthHistory()
        record(&history, .broken, "Broken", at: at(day: 17, hour: 23))
        record(&history, .broken, "Broken", at: at(day: 18, hour: 8))
        let all = marks(history)
        XCTAssertEqual(all[all.count - 2].problemSeconds, Int(HealthHistory.longestGap), "the stretch is cut, and stays on the day it began")
        XCTAssertEqual(all.last?.problemSeconds, 0)
    }

    func testStatesThatAreNotChecksLeaveNoMark() {
        for state in [HealthState.unknown, .paused, .off, .selfManaged, .needsApp] {
            XCTAssertNil(HealthHistory.Level(state), "\(state)")
        }
        XCTAssertEqual(HealthHistory.Level(.healthy), .fine)
        XCTAssertEqual(HealthHistory.Level(.degraded), .degraded)
        XCTAssertEqual(HealthHistory.Level(.broken), .broken)
    }

    // MARK: - The strip

    func testTheStripIsOneMarkPerDayOldestFirstAndADayWithNoCheckIsEmpty() {
        var history = HealthHistory()
        record(&history, .fine, at: at(day: 14))
        record(&history, .degraded, "Needs sign-in", at: at(day: 16))
        record(&history, .fine, at: at(day: 18))
        let all = marks(history)
        XCTAssertEqual(all.count, 7)
        XCTAssertEqual(all.map(\.level), [nil, nil, .fine, nil, .degraded, nil, .fine])
        XCTAssertEqual(all.last?.day, UsageStore.dayIndex(for: Self.now, calendar: Self.calendar))
        XCTAssertEqual(marks(history, span: 30).count, 30)
    }

    func testANameIsFoundHoweverItIsSpelled() {
        var history = HealthHistory()
        history.record(name: "Linear_MCP", level: .fine, reason: nil, now: Self.now, calendar: Self.calendar)
        XCTAssertTrue(history.hasRecord(for: "linear-mcp"))
        XCTAssertFalse(history.hasRecord(for: "notion"))
    }

    func testDaysPastNinetyAreDropped() {
        var history = HealthHistory()
        let old = Self.calendar.date(byAdding: .day, value: -HealthHistory.keptDays, to: Self.now)!
        let kept = Self.calendar.date(byAdding: .day, value: -(HealthHistory.keptDays - 1), to: Self.now)!
        record(&history, .fine, at: old)
        record(&history, .fine, at: kept)
        history.record(name: "gone", level: .fine, reason: nil, now: old, calendar: Self.calendar)
        history.prune(now: Self.now, calendar: Self.calendar)
        XCTAssertEqual(history.servers["linear"]?.count, 1)
        XCTAssertNil(history.servers["gone"])
        XCTAssertNil(history.lastSeen["gone"])
    }

    // MARK: - The words

    func testTheLineCountsFineDaysAndNamesTheLastProblem() {
        var history = HealthHistory()
        for day in 12...18 { record(&history, .fine, at: at(day: day, hour: 7)) }
        record(&history, .broken, "Could not start: command not found", at: at(day: 15, hour: 8))
        record(&history, .broken, "Could not start: command not found", at: at(day: 15, hour: 8, minute: 30))
        record(&history, .broken, "Could not start: command not found", at: at(day: 15, hour: 9))
        record(&history, .broken, "Could not start: command not found", at: at(day: 15, hour: 9, minute: 30))
        record(&history, .fine, at: at(day: 15, hour: 10))
        let all = marks(history)
        XCTAssertEqual(HealthHistoryText.lead(all), "Fine 6 of 7 days.")
        XCTAssertEqual(HealthHistoryText.lastProblem(all, now: Self.now, calendar: Self.calendar),
                       "Last problem 15 Dec: could not start: command not found, about 2 h.")
        XCTAssertEqual(HealthHistoryText.help(all[3], now: Self.now, calendar: Self.calendar),
                       "15 Dec: Could not start: command not found, about 2 h")
        XCTAssertEqual(HealthHistoryText.help(all[6], now: Self.now, calendar: Self.calendar), "Today: fine")
    }

    func testDaysWithNoCheckAreLeftOutAndTheLineSaysSo() {
        var history = HealthHistory()
        record(&history, .fine, at: at(day: 17))
        record(&history, .fine, at: at(day: 18))
        let all = marks(history)
        XCTAssertEqual(HealthHistoryText.lead(all), "Fine 2 of 2 days on record.")
        XCTAssertNil(HealthHistoryText.lastProblem(all, now: Self.now, calendar: Self.calendar))
        XCTAssertEqual(HealthHistoryText.help(all[0], now: Self.now, calendar: Self.calendar), "12 Dec: not checked")
        XCTAssertEqual(HealthHistoryText.firstDayText(all, now: Self.now, calendar: Self.calendar), "12 Dec")
        XCTAssertNil(HealthHistoryText.lead(marks(HealthHistory())), "nothing on record, no line")
    }

    func testAProblemTodaySaysToday() {
        var history = HealthHistory()
        record(&history, .degraded, "Needs sign-in", at: Self.now)
        let all = marks(history)
        XCTAssertEqual(HealthHistoryText.lead(all), "Fine 0 of 1 day on record.")
        XCTAssertEqual(HealthHistoryText.lastProblem(all, now: Self.now, calendar: Self.calendar), "Last problem today: needs sign-in.")
    }

    // MARK: - The line under the card's name (22 Dec 2026)

    private func line(_ history: HealthHistory, _ state: HealthState, word: String? = nil) -> String {
        HealthHistoryText.stateLine(word: word ?? HealthMark.word(for: state), state: state, marks: marks(history),
                                    now: Self.now, calendar: Self.calendar)
    }

    func testTheLineSaysHowLongItHasBeenFine() {
        var history = HealthHistory()
        XCTAssertEqual(line(history, .healthy), "Healthy", "no day on record: the word alone")
        record(&history, .fine, at: at(day: 18))
        XCTAssertEqual(line(history, .healthy), "Healthy, first checked today")
        history = HealthHistory()
        for day in 15...18 { record(&history, .fine, at: at(day: day)) }
        XCTAssertEqual(line(history, .healthy), "Healthy, no problem since 15 Dec")
        for day in 12...14 { record(&history, .fine, at: at(day: day)) }
        XCTAssertEqual(line(history, .healthy), "Healthy, no problem in 7 days")
    }

    func testTheLineNamesTheBadDays() {
        var history = HealthHistory()
        for day in 12...18 { record(&history, day == 14 ? .broken : .fine, at: at(day: day)) }
        XCTAssertEqual(line(history, .healthy), "Healthy, 1 bad day, 14 Dec")
        record(&history, .degraded, at: at(day: 16, hour: 12))
        XCTAssertEqual(line(history, .healthy), "Healthy, 2 bad days, last 16 Dec")
    }

    func testTheLineSaysSinceWhenItIsBroken() {
        var history = HealthHistory()
        for day in 12...15 { record(&history, .fine, at: at(day: day)) }
        record(&history, .broken, at: at(day: 16))
        record(&history, .broken, at: at(day: 18))
        var today = HealthHistory()
        record(&today, .fine, at: at(day: 17))
        record(&today, .broken, at: at(day: 18))
        XCTAssertEqual(line(today, .broken), "Broken, started today")
        XCTAssertEqual(line(history, .broken), "Broken since 16 Dec", "a day with no check in between does not end it")
        XCTAssertEqual(line(history, .degraded, word: "Needs sign-in"), "Needs sign-in since 16 Dec")
        XCTAssertEqual(line(history, .paused), "Paused", "not a word about a check")
        XCTAssertEqual(line(history, .healthy, word: "Set up differently"), "Set up differently")
    }

    func testHowLongIsRoundedAndOneCheckIsNotALength() {
        XCTAssertNil(HealthHistoryText.duration(0))
        XCTAssertNil(HealthHistoryText.duration(4 * 60))
        XCTAssertEqual(HealthHistoryText.duration(5 * 60), "about 5 min")
        XCTAssertEqual(HealthHistoryText.duration(22 * 60), "about 20 min")
        XCTAssertEqual(HealthHistoryText.duration(89 * 60), "about 90 min")
        XCTAssertEqual(HealthHistoryText.duration(2 * 3600 + 600), "about 2 h")
    }

    // MARK: - The file

    func testTheFileComesBackAsItWasWritten() throws {
        var history = HealthHistory()
        record(&history, .broken, "Needs sign-in", at: at(day: 17))
        record(&history, .fine, at: Self.now)
        let url = folder.appendingPathComponent(HealthHistory.fileName)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try history.data().write(to: url)
        XCTAssertEqual(HealthHistory.read(at: url), history)
        XCTAssertEqual(HealthHistory.read(at: folder.appendingPathComponent("none.json")), HealthHistory(), "no file is an empty record")
    }

    // MARK: - The monitor

    private func config(_ name: String = "linear", env: [String: String] = [:]) -> ServerConfig {
        ServerConfig(id: "Code:\(name)", name: name, source: .code, projectPath: nil, transport: .stdio,
                     command: "linear-mcp", args: [], env: env, url: nil, headers: [:])
    }

    private func monitor(_ configs: [ServerConfig], answering: @escaping @Sendable (ServerConfig) -> ProbeResult) async -> HealthMonitor {
        let monitor = HealthMonitor(defaults: defaults)
        monitor.discover = { configs }   // never scans this Mac
        monitor.probe = { config, _ in answering(config) }
        await monitor.reloadConfigs()
        return monitor
    }

    func testACheckWritesTheDayDownAndItIsThereAfterARestart() async throws {
        let url = folder.appendingPathComponent(HealthHistory.fileName)
        let monitor = await monitor([config()]) { _ in
            ProbeResult(state: .broken, failureReason: "Spawn error: Command not found: linear-mcp", tools: [])
        }
        await monitor.loadHealthHistory(from: url).value
        await monitor.refresh(groupName: "linear")
        let today = try XCTUnwrap(monitor.healthHistory.marks(for: "linear", span: 1, now: Date()).last)
        XCTAssertEqual(today.level, .broken)
        XCTAssertEqual(today.reason, ShortReason.stateLine(for: try XCTUnwrap(monitor.groups.first)))

        // The write runs off the main thread: wait for the file.
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: url.path) {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let again = HealthMonitor(defaults: defaults)
        await again.loadHealthHistory(from: url).value
        XCTAssertTrue(again.healthHistory.hasRecord(for: "linear"))
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600, "hers alone, like the status file")
    }

    func testWithNoFileNothingIsWritten() async throws {
        let monitor = await monitor([config()]) { _ in ProbeResult(state: .healthy, failureReason: nil, tools: []) }
        await monitor.refresh(groupName: "linear")
        XCTAssertEqual(monitor.healthHistory.marks(for: "linear", span: 1, now: Date()).last?.level, .fine)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testAKeyOfTheServerNeverGetsIntoTheRecord() async throws {
        let key = "sk-live-9f8e7d6c5b4a39281706"
        let monitor = await monitor([config(env: ["LINEAR_API_KEY": key])]) { _ in
            ProbeResult(state: .broken, failureReason: "token \(key) was refused", tools: [])
        }
        await monitor.refresh(groupName: "linear")
        let saved = String(decoding: try monitor.healthHistory.data(), as: UTF8.self)
        XCTAssertTrue(monitor.healthHistory.hasRecord(for: "linear"))
        XCTAssertFalse(saved.contains(key))
    }

    func testCheckingOneRowLeavesTheOthersAsTheyWere() async throws {
        let monitor = await monitor([config("linear"), config("notion")]) { _ in
            ProbeResult(state: .healthy, failureReason: nil, tools: [])
        }
        await monitor.refresh(groupName: "linear")
        XCTAssertTrue(monitor.healthHistory.hasRecord(for: "linear"))
        XCTAssertFalse(monitor.healthHistory.hasRecord(for: "notion"), "not checked, so no mark")
    }
}

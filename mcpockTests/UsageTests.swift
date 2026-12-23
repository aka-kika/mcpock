import XCTest
@testable import mcpock

// MARK: - ClaudeCodeUsageReader

/// Fixtures under a throwaway temp folder, never the real `~/.claude/projects`.
final class ClaudeCodeUsageReaderTests: XCTestCase {
    private var root: URL!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcpock.tests.usage.\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func write(_ lines: [String], to name: String = "session.jsonl", in subdirectory: String? = nil) -> URL {
        let directory = subdirectory.map { root.appendingPathComponent($0, isDirectory: true) } ?? root!
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        let text = lines.map { $0 + "\n" }.joined()
        try! Data(text.utf8).write(to: url)
        return url
    }

    private func line(name: String, timestamp: String = "2026-01-01T10:00:00.000Z", role: String = "assistant") -> String {
        """
        {"timestamp":"\(timestamp)","message":{"role":"\(role)","content":[{"type":"tool_use","id":"t1","name":"\(name)","input":{}}]}}
        """
    }

    func testNormalCall() {
        _ = write([line(name: "mcp__recipe-keeper__keeper_find")])
        let reader = ClaudeCodeUsageReader(root: root)
        let (events, cursor) = reader.read(since: .empty, knownServers: [])
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.server, "recipe-keeper")
        XCTAssertEqual(events.first?.tool, "keeper_find")
        XCTAssertEqual(events.first?.agent, AgentRegistry.claudeCodeLabel)
        XCTAssertGreaterThan(cursor.values.values.first ?? 0, 0, "the offset advanced")
    }

    func testPluginName() {
        _ = write([line(name: "mcp__plugin_chrome-devtools-mcp_chrome-devtools__click")])
        let reader = ClaudeCodeUsageReader(root: root)
        let known: Set<String> = [HealthMonitor.normalizedName("chrome-devtools")]
        let (events, _) = reader.read(since: .empty, knownServers: known)
        XCTAssertEqual(events.first?.server, "chrome-devtools", "the part that matches a known server")
    }

    func testPluginNameFallsBackToRawWithNoKnownServerMatch() {
        _ = write([line(name: "mcp__plugin_remarc_remarc__remarc_get_comment")])
        let reader = ClaudeCodeUsageReader(root: root)
        let (events, _) = reader.read(since: .empty, knownServers: [])
        XCTAssertEqual(events.first?.server, "remarc_remarc", "no match: the raw <plugin>_<server> text")
    }

    func testNonMCPToolIgnored() {
        _ = write([line(name: "Bash")])
        let reader = ClaudeCodeUsageReader(root: root)
        let (events, _) = reader.read(since: .empty, knownServers: [])
        XCTAssertTrue(events.isEmpty)
    }

    func testUserRoleIgnored() {
        _ = write([line(name: "mcp__recipe-keeper__keeper_find", role: "user")])
        let reader = ClaudeCodeUsageReader(root: root)
        let (events, _) = reader.read(since: .empty, knownServers: [])
        XCTAssertTrue(events.isEmpty, "only assistant tool_use blocks count")
    }

    func testIncrementalSecondReadReturnsOnlyNewLines() {
        let url = write([line(name: "mcp__recipe-keeper__keeper_find")])
        let reader = ClaudeCodeUsageReader(root: root)
        let (firstEvents, cursor) = reader.read(since: .empty, knownServers: [])
        XCTAssertEqual(firstEvents.count, 1)

        // Append one more call.
        let handle = try! FileHandle(forWritingTo: url)
        handle.seekToEndOfFile()
        handle.write(Data((line(name: "mcp__eventkit__list_reminders") + "\n").utf8))
        try? handle.close()

        let (secondEvents, secondCursor) = reader.read(since: cursor, knownServers: [])
        XCTAssertEqual(secondEvents.count, 1, "only the new line, not the first one again")
        XCTAssertEqual(secondEvents.first?.server, "eventkit")
        XCTAssertGreaterThan(secondCursor.values.values.first ?? 0, cursor.values.values.first ?? 0)
    }

    func testReplacedFileStartsOver() {
        let url = write([line(name: "mcp__recipe-keeper__keeper_find"), line(name: "mcp__eventkit__list_reminders")])
        let reader = ClaudeCodeUsageReader(root: root)
        let (_, cursor) = reader.read(since: .empty, knownServers: [])
        XCTAssertGreaterThan(cursor.values.values.first ?? 0, 0)

        // Replaced with something shorter than the old offset.
        try! Data((line(name: "mcp__pieces__ask_pieces_ltm", timestamp: "2026-01-02T10:00:00.000Z") + "\n").utf8).write(to: url)
        let (events, _) = reader.read(since: cursor, knownServers: [])
        XCTAssertEqual(events.count, 1, "the shrink is detected and the new content is read from the start")
        XCTAssertEqual(events.first?.server, "pieces")
    }

    /// mcode-4 (review 10 Nov): a transcript cut to nothing, then written
    /// again longer than before. The empty read saves offset 0, so the new
    /// text is read from its start, not from the old offset.
    func testFileCutToNothingThenRegrownIsReadFromTheStart() {
        let url = write([line(name: "mcp__recipe-keeper__keeper_find", timestamp: "2026-01-01T10:00:00.000Z")])
        let reader = ClaudeCodeUsageReader(root: root)
        let (_, cursor) = reader.read(since: .empty, knownServers: [])
        try! Data().write(to: url)
        let (empty, afterEmpty) = reader.read(since: cursor, knownServers: [])
        XCTAssertTrue(empty.isEmpty)
        XCTAssertEqual(afterEmpty.values.values.first, 0)
        try! Data([
            line(name: "mcp__pieces__ask_pieces_ltm", timestamp: "2026-01-02T10:00:00.000Z"),
            line(name: "mcp__eventkit__list_reminders", timestamp: "2026-01-02T11:00:00.000Z"),
        ].map { $0 + "\n" }.joined().utf8).write(to: url)
        let (regrown, _) = reader.read(since: afterEmpty, knownServers: [])
        XCTAssertEqual(regrown.map(\.server), ["pieces", "eventkit"])
    }

    /// A transcript rewritten shorter but still holding calls already counted
    /// (review, 2026-10-14, item 11): only the call newer than those counts.
    func testRewrittenFileNeverCountsOldCallsTwice() {
        let url = write([
            line(name: "mcp__recipe-keeper__keeper_find", timestamp: "2026-01-01T10:00:00.000Z"),
            line(name: "mcp__eventkit__list_reminders", timestamp: "2026-01-01T11:00:00.000Z"),
            line(name: "mcp__eventkit__list_reminders", timestamp: "2026-01-01T12:00:00.000Z"),
        ])
        let reader = ClaudeCodeUsageReader(root: root)
        let (first, cursor) = reader.read(since: .empty, knownServers: [])
        XCTAssertEqual(first.count, 3)

        try! Data([
            line(name: "mcp__eventkit__list_reminders", timestamp: "2026-01-01T12:00:00.000Z"),
            line(name: "mcp__pieces__ask_pieces_ltm", timestamp: "2026-01-01T13:00:00.000Z"),
        ].map { $0 + "\n" }.joined().utf8).write(to: url)
        let (second, _) = reader.read(since: cursor, knownServers: [])
        XCTAssertEqual(second.map(\.server), ["pieces"], "the call counted before is not counted again")
    }

    /// Review 2026-10-17 #13: a rewritten transcript written in pieces. Only
    /// the first read sees it shrink; the old calls in the later pieces are
    /// still never counted again.
    func testRewrittenFileReadInPiecesNeverCountsOldCallsTwice() {
        let old = [
            line(name: "mcp__recipe-keeper__keeper_find", timestamp: "2026-01-01T10:00:00.000Z"),
            line(name: "mcp__eventkit__list_reminders", timestamp: "2026-01-01T11:00:00.000Z"),
            line(name: "mcp__eventkit__list_reminders", timestamp: "2026-01-01T12:00:00.000Z"),
        ]
        let url = write(old)
        let reader = ClaudeCodeUsageReader(root: root)
        let (first, cursor) = reader.read(since: .empty, knownServers: [])
        XCTAssertEqual(first.count, 3)

        // Rewritten: the first piece has no MCP call at all.
        try! Data((line(name: "Bash", timestamp: "2026-01-01T09:00:00.000Z") + "\n").utf8).write(to: url)
        let (second, afterFirstPiece) = reader.read(since: cursor, knownServers: [])
        XCTAssertTrue(second.isEmpty)

        // The rest arrives: the old calls again, then one new call.
        let handle = try! FileHandle(forWritingTo: url)
        handle.seekToEndOfFile()
        handle.write(Data((old + [line(name: "mcp__pieces__ask_pieces_ltm", timestamp: "2026-01-01T13:00:00.000Z")])
            .map { $0 + "\n" }.joined().utf8))
        try? handle.close()
        let (third, afterRest) = reader.read(since: afterFirstPiece, knownServers: [])
        XCTAssertEqual(third.map(\.server), ["pieces"], "only the new call")

        // Kept across launches, and later calls still count.
        let saved = try! JSONDecoder().decode(UsageCursor.self, from: JSONEncoder().encode(afterRest))
        XCTAssertEqual(saved, afterRest)
        let more = try! FileHandle(forWritingTo: url)
        more.seekToEndOfFile()
        more.write(Data((line(name: "mcp__eventkit__list_reminders", timestamp: "2026-01-01T14:00:00.000Z") + "\n").utf8))
        try? more.close()
        XCTAssertEqual(reader.read(since: saved, knownServers: []).events.map(\.server), ["eventkit"])
    }

    /// r3 b935: cursor keys are hashes, never a path; an old full-path key
    /// moves to its hash once and its calls are not counted again.
    func testCursorKeysAreHashedAndOldPathKeysMigrate() {
        let url = write([line(name: "mcp__recipe-keeper__keeper_find")])
        let reader = ClaudeCodeUsageReader(root: root)
        let (_, cursor) = reader.read(since: .empty, knownServers: [])
        for key in cursor.values.keys + Array(cursor.newest.keys) {
            XCTAssertTrue(key.hasPrefix("cc:"), "no path in the cursor")
            XCTAssertFalse(key.contains("mcpock.tests"))
        }
        XCTAssertFalse(cursor.values.isEmpty)

        // An old cursor, keyed by the full path the enumerator produced, plus
        // a leftover for a transcript that is gone.
        let hashed = cursor.values.keys.first!
        var old = UsageCursor.empty
        old.values["/gone/project/x.jsonl"] = 10
        old.newest["/gone/project/x.jsonl"] = 10
        for path in [url.path, url.resolvingSymlinksInPath().path, "/private" + url.path] {
            old.values[path] = cursor.values[hashed]
        }
        let (events, migrated) = reader.read(since: old, knownServers: [])
        XCTAssertTrue(events.isEmpty, "already read: not counted twice")
        XCTAssertEqual(migrated.values[hashed], cursor.values[hashed])
        XCTAssertTrue(migrated.values.keys.allSatisfy { $0.hasPrefix("cc:") })
        XCTAssertTrue(migrated.newest.keys.allSatisfy { $0.hasPrefix("cc:") })
    }

    /// r3 394d: a damaged cursor with a negative offset must not trap.
    func testNegativeStoredOffsetIsClampedToStart() {
        let url = write([line(name: "mcp__recipe-keeper__keeper_find")])
        let reader = ClaudeCodeUsageReader(root: root)
        let key = url.resolvingSymlinksInPath().path
        var damaged = UsageCursor.empty
        damaged.values[key] = -5
        damaged.values[url.path] = -5
        let (events, _) = reader.read(since: damaged, knownServers: [])
        XCTAssertEqual(events.count, 1, "read from the start instead of crashing")
    }

    /// r3 394d: a FIFO or a symlink named `.jsonl` is skipped, never opened.
    func testFifoAndSymlinkNamedJsonlAreSkipped() {
        let real = write([line(name: "mcp__recipe-keeper__keeper_find")], to: "real.txt")
        try! FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("link.jsonl"), withDestinationURL: real)
        XCTAssertEqual(mkfifo(root.appendingPathComponent("pipe.jsonl").path, 0o600), 0)
        let reader = ClaudeCodeUsageReader(root: root)
        let (events, cursor) = reader.read(since: .empty, knownServers: [])
        XCTAssertTrue(events.isEmpty)
        XCTAssertTrue(cursor.values.isEmpty, "neither was even looked at")
    }

    func testIncompleteTrailingLineIsNotConsumedYet() {
        let directory = root!
        let url = directory.appendingPathComponent("live.jsonl")
        // No trailing newline: a line still being written.
        try! Data(line(name: "mcp__recipe-keeper__keeper_find").utf8).write(to: url)
        let reader = ClaudeCodeUsageReader(root: root)
        let (events, cursor) = reader.read(since: .empty, knownServers: [])
        XCTAssertTrue(events.isEmpty, "an incomplete line is never parsed")
        // Keyed by whatever path the enumerator produced (macOS resolves
        // `/var` to `/private/var` under a temp root, so this isn't
        // necessarily `url.path` byte for byte) — what matters is the offset
        // it recorded, which must be 0: nothing was consumed.
        XCTAssertEqual(cursor.values.values.first ?? -1, 0, "and never counted as consumed")
    }

    func testSubagentTranscriptsAreFound() {
        _ = write([line(name: "mcp__recipe-keeper__keeper_find")], to: "sub.jsonl", in: "session/subagents")
        let reader = ClaudeCodeUsageReader(root: root)
        let (events, _) = reader.read(since: .empty, knownServers: [])
        XCTAssertEqual(events.count, 1, "subagent transcripts, one folder deeper, are scanned too")
    }

    // MARK: - resolveServerName (pure)

    func testResolveServerName() {
        XCTAssertEqual(ClaudeCodeUsageReader.resolveServerName("mcp__reed-md__note_save", knownServers: []), "reed-md")
        XCTAssertNil(ClaudeCodeUsageReader.resolveServerName("Read", knownServers: []))
        XCTAssertNil(ClaudeCodeUsageReader.resolveServerName("mcp__onlyone", knownServers: []), "no tool separator")
        let known: Set<String> = [HealthMonitor.normalizedName("pdf")]
        XCTAssertEqual(
            ClaudeCodeUsageReader.resolveServerName("mcp__plugin_pdf-viewer_pdf__display_pdf", knownServers: known),
            "pdf"
        )
    }
}

// MARK: - UsageText

final class UsageTextTests: XCTestCase {
    func testBelowThousandIsPlain() {
        XCTAssertEqual(UsageText.compact(0), "0")
        XCTAssertEqual(UsageText.compact(42), "42")
        XCTAssertEqual(UsageText.compact(999), "999")
    }

    func testThousandsUseK() {
        XCTAssertEqual(UsageText.compact(1000), "1k")
        XCTAssertEqual(UsageText.compact(1240), "1.2k")
        XCTAssertEqual(UsageText.compact(2000), "2k", "a clean multiple drops the .0")
        XCTAssertEqual(UsageText.compact(999_499), "999.5k")
    }

    func testMillionsUseM() {
        XCTAssertEqual(UsageText.compact(1_000_000), "1M")
        XCTAssertEqual(UsageText.compact(3_400_000), "3.4M")
    }
}

// MARK: - UsageWindow / AppPreferences

final class UsageWindowPreferenceTests: XCTestCase {
    /// 1.13: off for a new install, and an earlier one keeps counting.
    func testDefaultIsOffAndEarlierInstallsKeepCounting() {
        XCTAssertEqual(UsageWindow.default, .off)
        let suite = "mcpock.tests.usagedefault.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.retireSuite(named: suite) }

        AppPreferences.keepUsageForEarlierInstall(ranBefore: false, defaults: defaults)
        XCTAssertEqual(AppPreferences.loadUsageWindow(from: defaults), .off, "a new install")

        AppPreferences.keepUsageForEarlierInstall(ranBefore: true, defaults: defaults)
        XCTAssertEqual(AppPreferences.loadUsageWindow(from: defaults), .thirtyDays, "never touched: it was counting")

        for chosen in [UsageWindow.sevenDays, .allTime, .off] {
            AppPreferences.saveUsageWindow(chosen, to: defaults)
            AppPreferences.keepUsageForEarlierInstall(ranBefore: true, defaults: defaults)
            XCTAssertEqual(AppPreferences.loadUsageWindow(from: defaults), chosen, "its own choice stays")
        }
    }

    func testDaysForEachStop() {
        XCTAssertNil(UsageWindow.off.days)
        XCTAssertEqual(UsageWindow.sevenDays.days, 7)
        XCTAssertEqual(UsageWindow.thirtyDays.days, 30)
        XCTAssertNil(UsageWindow.allTime.days)
    }

    func testRoundTrip() {
        let suite = "mcpock.tests.usagewindow.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.retireSuite(named: suite) }

        XCTAssertEqual(AppPreferences.loadUsageWindow(from: defaults), .off, "default when nothing saved")
        AppPreferences.saveUsageWindow(.off, to: defaults)
        XCTAssertEqual(AppPreferences.loadUsageWindow(from: defaults), .off)
        AppPreferences.saveUsageWindow(.allTime, to: defaults)
        XCTAssertEqual(AppPreferences.loadUsageWindow(from: defaults), .allTime)
    }

    func testKnownKeysListsUsageWindow() {
        XCTAssertTrue(SettingsMigration.knownKeys.contains(AppPreferences.usageWindowKey))
    }
}

// MARK: - UsageStore

@MainActor
final class UsageStoreTests: XCTestCase {
    private var directory: URL!
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcpock.tests.usagestore.\(UUID().uuidString)", isDirectory: true)
        suite = "mcpock.tests.usagestore.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        AppPreferences.saveUsageWindow(.thirtyDays, to: defaults)   // on, what these tests read
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        defaults.retireSuite(named: suite)
        super.tearDown()
    }

    private struct FakeReader: UsageReader {
        let agent: String
        let events: [UsageEvent]
        func read(since cursor: UsageCursor, knownServers: Set<String>) -> (events: [UsageEvent], cursor: UsageCursor) {
            var next = cursor
            next.values["fake"] = (cursor.values["fake"] ?? 0) + 1
            return (events, next)
        }
    }

    func testDayIndexIsStableWithinADay() {
        // A fixed UTC calendar, so this test's day boundaries don't depend on
        // the machine's own time zone (production uses `.current` on purpose
        // — a local calendar day — this just needs an unambiguous one to test against).
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let morning = ISO8601DateFormatter().date(from: "2026-01-05T01:00:00Z")!
        let evening = ISO8601DateFormatter().date(from: "2026-01-05T23:00:00Z")!
        XCTAssertEqual(UsageStore.dayIndex(for: morning, calendar: calendar), UsageStore.dayIndex(for: evening, calendar: calendar))
        let nextDay = ISO8601DateFormatter().date(from: "2026-01-06T01:00:00Z")!
        XCTAssertEqual(UsageStore.dayIndex(for: nextDay, calendar: calendar), UsageStore.dayIndex(for: morning, calendar: calendar) + 1)
    }

    /// Review 2026-10-17 #11: in London, local midnight on 30 March 2026
    /// (after the clocks went forward) divided by 86,400 rounded down to the
    /// same index as 29 March.
    func testDayIndexAcrossSpringForwardInLondon() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        let sunday = ISO8601DateFormatter().date(from: "2026-03-29T12:00:00Z")!
        let monday = ISO8601DateFormatter().date(from: "2026-03-30T12:00:00Z")!
        XCTAssertEqual(UsageStore.dayIndex(for: monday, calendar: calendar),
                       UsageStore.dayIndex(for: sunday, calendar: calendar) + 1)
        XCTAssertEqual(UsageStore.dayIndex(for: ISO8601DateFormatter().date(from: "1970-01-01T12:00:00Z")!,
                                           calendar: calendar), 0)
    }

    /// Indexes saved the old way map to the same local day, east and west.
    func testLegacyDayIndexesMapToTheSameDay() {
        for zone in ["Asia/Jerusalem", "America/New_York", "UTC"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: zone)!
            let noon = calendar.date(from: DateComponents(year: 2026, month: 10, day: 17, hour: 12))!
            let legacy = Int((calendar.startOfDay(for: noon).timeIntervalSince1970 / 86400).rounded(.down))
            XCTAssertEqual(UsageStore.dayIndex(fromLegacy: legacy, calendar: calendar),
                           UsageStore.dayIndex(for: noon, calendar: calendar), zone)
        }
    }

    func testNoReaderIsADash() async {
        let store = UsageStore(readers: [], directory: directory, isHostingTests: true, defaults: defaults)
        await store.start(knownServers: [])?.value
        XCTAssertNil(store.count(agent: "Grok", server: "anything", window: .thirtyDays), "no reader at all: dash")
        XCTAssertFalse(store.hasReader(for: "Grok"))
    }

    func testRealZeroIsNeverADash() async {
        let store = UsageStore(readers: [FakeReader(agent: "Code", events: [])], directory: directory, isHostingTests: true, defaults: defaults)
        await store.start(knownServers: [])?.value
        XCTAssertEqual(store.count(agent: "Code", server: "reed-md", window: .thirtyDays), 0,
                       "a reader that found nothing: a real 0, never nil")
    }

    /// The card's "since Jun 18" (1.19): the day of this server's first call
    /// on record, across every agent's records, like the count beside it
    /// (review 12 Dec, A1).
    func testFirstDayIsTheServersOwnFirstCall() async {
        let now = Date()
        let day: TimeInterval = 86400
        let code = [
            UsageEvent(agent: "Code", server: "reed-md", date: now.addingTimeInterval(-3 * day)),
            UsageEvent(agent: "Code", server: "github", date: now.addingTimeInterval(-90 * day)),
        ]
        let hermes = [UsageEvent(agent: "Hermes \u{00B7} scribe", server: "reed-md", date: now.addingTimeInterval(-200 * day))]
        let store = UsageStore(readers: [FakeReader(agent: "Code", events: code), FakeReader(agent: "Hermes", events: hermes)],
                               directory: directory, isHostingTests: true, defaults: defaults)
        XCTAssertNil(store.firstDay(server: "github"), "nothing counted yet")
        await store.start(knownServers: [])?.value

        let today = UsageStore.dayIndex(for: now)
        XCTAssertEqual(store.firstDay(server: "github"), UsageStore.dayIndex(for: now.addingTimeInterval(-90 * day)))
        XCTAssertEqual(store.firstDay(server: "reed-md"), UsageStore.dayIndex(for: now.addingTimeInterval(-200 * day)),
                       "every agent's records, a profile's too: the same ones the count adds up")
        XCTAssertEqual(store.firstDay(server: "reed_md"), store.firstDay(server: "reed-md"), "the name is normalized like the count's")
        XCTAssertNil(store.firstDay(server: "postgres"), "a server with no call on record")
        XCTAssertEqual(UsageStore.date(forDay: today).map { UsageStore.dayIndex(for: $0) }, today, "a day index reads back as its day")
    }

    /// The count and the date on a card come from the same records: a server
    /// one agent no longer lists keeps its old calls AND their first day, and
    /// an unused server beside a busy agent has neither (review 12 Dec, A1:
    /// "No calls on record" beside calls, "0 calls since Oct 18").
    func testCardCountAndFirstDayAgree() async {
        let now = Date()
        let day: TimeInterval = 86400
        let code = [UsageEvent(agent: "Code", server: "github", date: now.addingTimeInterval(-40 * day))]
        let cursor = [UsageEvent(agent: "Cursor", server: "linear", date: now.addingTimeInterval(-5 * day))]
        let store = UsageStore(readers: [FakeReader(agent: "Code", events: code), FakeReader(agent: "Cursor", events: cursor)],
                               directory: directory, isHostingTests: true, defaults: defaults)
        await store.start(knownServers: [])?.value

        // linear is listed by Code only today; its calls came from Cursor.
        let linear = CardText.cornerNumber(calls: store.count(server: "linear", agents: ["Code"], window: .allTime, now: now),
                                           window: .allTime, firstDay: store.firstDay(server: "linear"), tools: 0, now: now)
        XCTAssertEqual(linear?.value, "1")
        XCTAssertEqual(linear?.label.hasPrefix("call since "), true, "a count of 1 with its own first day, got \(linear?.label ?? "nil")")
        // notes is listed by Code, which has calls on record, but none for notes.
        let notes = CardText.cornerNumber(calls: store.count(server: "notes", agents: ["Code"], window: .allTime, now: now),
                                          window: .allTime, firstDay: store.firstDay(server: "notes"), tools: 0, now: now)
        XCTAssertEqual(notes?.value, "0")
        XCTAssertEqual(notes?.label, "calls, all time", "a real 0 never gets a date")
    }

    func testWindowMath() async {
        let now = Date()
        let day: TimeInterval = 86400
        let events = [
            UsageEvent(agent: "Code", server: "reed-md", date: now), // today
            UsageEvent(agent: "Code", server: "reed-md", date: now.addingTimeInterval(-5 * day)), // 5 days ago
            UsageEvent(agent: "Code", server: "reed-md", date: now.addingTimeInterval(-20 * day)), // 20 days ago
            UsageEvent(agent: "Code", server: "reed-md", date: now.addingTimeInterval(-90 * day)), // 90 days ago
        ]
        let store = UsageStore(readers: [FakeReader(agent: "Code", events: events)], directory: directory, isHostingTests: true, defaults: defaults)
        await store.start(knownServers: [])?.value

        XCTAssertEqual(store.count(agent: "Code", server: "reed-md", window: .sevenDays, now: now), 2)
        XCTAssertEqual(store.count(agent: "Code", server: "reed-md", window: .thirtyDays, now: now), 3)
        XCTAssertEqual(store.count(agent: "Code", server: "reed-md", window: .allTime, now: now), 4)

        // The Servers tab's total (37f0): every agent's calls, but never a
        // fake 0 for a row whose agents keep no record (review 11 Nov).
        XCTAssertEqual(store.count(server: "reed-md", agents: ["Code", "Codex"], window: .thirtyDays, now: now), 3)
        XCTAssertNil(store.count(server: "reed-md", agents: ["Codex", "Goose"], window: .thirtyDays, now: now))
        XCTAssertEqual(store.count(server: "other", agents: ["Code"], window: .thirtyDays, now: now), 0, "a real 0")
        XCTAssertNil(store.count(server: "reed-md", agents: ["Code"], window: .off, now: now))
    }

    /// A Hermes profile's calls are filed as "Hermes · scribe": its row counts
    /// those, not the main Hermes ones, while the reader check stays "Hermes".
    func testProfileCountsItsOwnCalls() async {
        let events = [
            UsageEvent(agent: "Hermes", server: "recipes", date: Date()),
            UsageEvent(agent: "Hermes", server: "recipes", date: Date()),
            UsageEvent(agent: "Hermes · scribe", server: "recipes", date: Date()),
        ]
        let store = UsageStore(readers: [FakeReader(agent: "Hermes", events: events)], directory: directory, isHostingTests: true, defaults: defaults)
        await store.start(knownServers: [])?.value
        XCTAssertEqual(store.count(agent: "Hermes", server: "recipes", window: .thirtyDays), 2)
        XCTAssertEqual(store.count(agent: "Hermes", server: "recipes", window: .thirtyDays, recordedAs: "Hermes · scribe"), 1)
    }

    /// An agent's row (12 Nov): "21/29 · 3.1k", its calls across its
    /// servers; nil for an agent with no record, a profile its own calls.
    func testAgentRowCallsTotal() async {
        let now = Date()
        let events = [
            UsageEvent(agent: "Code", server: "recipes", date: now),
            UsageEvent(agent: "Code", server: "recipes", date: now),
            UsageEvent(agent: "Code", server: "waypoint", date: now),
            UsageEvent(agent: "Code", server: "elsewhere", date: now),
            UsageEvent(agent: "Hermes · scribe", server: "recipes", date: now),
        ]
        let store = UsageStore(readers: [FakeReader(agent: "Code", events: events), FakeReader(agent: "Hermes", events: [])],
                               directory: directory, isHostingTests: true, defaults: defaults)
        await store.start(knownServers: [])?.value
        let servers = [AgentServer(name: "recipes", state: .healthy, note: nil, rank: nil),
                       AgentServer(name: "waypoint", state: .off, note: "Off", rank: nil)]
        XCTAssertEqual(AgentSections.calls(for: AgentSection(agent: "Code", paths: [], servers: servers),
                                           store: store, window: .thirtyDays, now: now), 2,
                       "only its own servers, and only the ones that are on there: like the Calls number on top (second look, Muse 5)")
        let allOn = [AgentServer(name: "recipes", state: .healthy, note: nil, rank: nil),
                     AgentServer(name: "waypoint", state: .degraded, note: "Slow", rank: 1)]
        XCTAssertEqual(AgentSections.calls(for: AgentSection(agent: "Code", paths: [], servers: allOn),
                                           store: store, window: .thirtyDays, now: now), 3, "a server that needs you still counts")
        let allOff = [AgentServer(name: "waypoint", state: .off, note: "Off", rank: nil)]
        XCTAssertNil(AgentSections.calls(for: AgentSection(agent: "Code", paths: [], servers: allOff),
                                         store: store, window: .thirtyDays, now: now), "nothing on: no number, never a 0 made of nothing")
        XCTAssertNil(AgentSections.calls(for: AgentSection(agent: "Goose", paths: [], servers: servers),
                                         store: store, window: .thirtyDays, now: now), "no record: no number")
        XCTAssertEqual(AgentSections.calls(for: AgentSection(agent: "Hermes · scribe", paths: [], servers: servers),
                                           store: store, window: .thirtyDays, now: now), 1)
        XCTAssertNil(AgentSections.calls(for: AgentSection(agent: "Code", paths: [], servers: []),
                                         store: store, window: .thirtyDays, now: now), "no servers: nothing")
    }

    func testServerNameIsNormalized() async {
        let events = [UsageEvent(agent: "Code", server: "Chrome DevTools", date: Date())]
        let store = UsageStore(readers: [FakeReader(agent: "Code", events: events)], directory: directory, isHostingTests: true, defaults: defaults)
        await store.start(knownServers: [])?.value
        XCTAssertEqual(store.count(agent: "Code", server: "chrome-devtools", window: .allTime), 1,
                       "grouped like the Servers tab, via HealthMonitor.normalizedName")
    }

    func testPersistsAndReloads() async {
        let events = [UsageEvent(agent: "Code", server: "reed-md", date: Date())]
        let first = UsageStore(readers: [FakeReader(agent: "Code", events: events)], directory: directory, isHostingTests: false, defaults: defaults)
        await first.start(knownServers: [])?.value
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.fileURL.path))

        // A fresh store, same directory, no reader with anything new: what it
        // shows comes only from the file on disk.
        let second = UsageStore(readers: [FakeReader(agent: "Code", events: [])], directory: directory, isHostingTests: false, defaults: defaults)
        await second.start(knownServers: [])?.value
        XCTAssertEqual(second.count(agent: "Code", server: "reed-md", window: .allTime), 1)
    }

    /// The last run's counts are there at launch, before the first check
    /// cycle starts the readers (review 12 Dec, A4: every launch showed no
    /// counts, and a saved "sort by calls" came up in name order first).
    func testSavedCountsAreThereBeforeTheFirstRead() async {
        let events = [UsageEvent(agent: "Code", server: "reed-md", date: Date())]
        let first = UsageStore(readers: [FakeReader(agent: "Code", events: events)], directory: directory, isHostingTests: false, defaults: defaults)
        await first.start(knownServers: [])?.value

        let next = UsageStore(readers: [FakeReader(agent: "Code", events: [])], directory: directory, isHostingTests: false, defaults: defaults)
        XCTAssertNil(next.count(server: "reed-md", agents: ["Code"], window: .thirtyDays), "nothing before the file is read")
        // Read off the main thread (second look 12 Dec): asking for it holds
        // nothing up, and the counts land when the read is done.
        let load = next.loadSaved()
        XCTAssertNil(next.count(server: "reed-md", agents: ["Code"], window: .thirtyDays), "the launch did not wait for the file")
        await load?.value
        XCTAssertFalse(next.isStarted, "loading the saved file starts no reader")
        XCTAssertEqual(next.count(server: "reed-md", agents: ["Code"], window: .thirtyDays), 1, "the saved count, with no check cycle yet")
        // The first read after discovery still runs, and adds nothing twice.
        await next.start(knownServers: ["reed-md"])?.value
        XCTAssertTrue(next.isStarted)
        XCTAssertEqual(next.count(server: "reed-md", agents: ["Code"], window: .thirtyDays), 1)

        let fresh = UsageStore(readers: [FakeReader(agent: "Code", events: [])],
                               directory: directory.appendingPathComponent("empty"), isHostingTests: false, defaults: defaults)
        await fresh.loadSaved()?.value
        XCTAssertNil(fresh.count(server: "reed-md", agents: ["Code"], window: .thirtyDays), "no saved file: still no fake 0")
    }

    /// The first scan waits for the saved file: started right behind the
    /// load, it must not count the calls on record a second time.
    func testAScanRightBehindTheLoadCountsNothingTwice() async {
        let events = [UsageEvent(agent: "Code", server: "reed-md", date: Date()), UsageEvent(agent: "Code", server: "reed-md", date: Date())]
        let first = UsageStore(readers: [FakeReader(agent: "Code", events: events)], directory: directory, isHostingTests: false, defaults: defaults)
        await first.start(knownServers: [])?.value
        XCTAssertEqual(first.count(server: "reed-md", agents: ["Code"], window: .thirtyDays), 2)

        let next = UsageStore(readers: [FakeReader(agent: "Code", events: [])], directory: directory, isHostingTests: false, defaults: defaults)
        next.loadSaved()
        await next.start(knownServers: ["reed-md"])?.value   // no wait in between
        XCTAssertEqual(next.count(server: "reed-md", agents: ["Code"], window: .thirtyDays), 2, "saved counts kept, nothing lost, nothing doubled")
        let again = UsageStore(readers: [FakeReader(agent: "Code", events: [])], directory: directory, isHostingTests: false, defaults: defaults)
        await again.start(knownServers: ["reed-md"])?.value
        XCTAssertEqual(again.count(server: "reed-md", agents: ["Code"], window: .thirtyDays), 2, "and what was written back is the same")
    }

    /// Counts saved before 1.10.6 have no per-source "newest call" yet: a
    /// source that starts over after the update counts only calls made after
    /// the file was last saved, and the old counts stay as they were.
    func testCountsSavedBeforeTheUpdateAreNeverAddedTwice() async throws {
        let saved = ISO8601DateFormatter().date(from: "2026-10-01T12:00:00Z")!
        let legacy = """
            {"buckets":[{"agent":"Code","server":"\(HealthMonitor.normalizedName("reed-md"))","days":{"\(UsageStore.dayIndex(for: saved))":5}}],
             "cursors":{"Code":{"values":{"src":900}}}}
            """
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(UsageStore.fileName)
        try Data(legacy.utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: saved], ofItemAtPath: file.path)

        let replayed = [
            UsageEvent(agent: "Code", server: "reed-md", date: saved.addingTimeInterval(-3600)), // counted back then
            UsageEvent(agent: "Code", server: "reed-md", date: saved.addingTimeInterval(3600)), // new
        ]
        let store = UsageStore(readers: [RestartingReader(agent: "Code", events: replayed)], directory: directory, isHostingTests: false, defaults: defaults)
        await store.start(knownServers: [])?.value
        XCTAssertEqual(store.count(agent: "Code", server: "reed-md", window: .allTime), 6, "5 kept, 1 new, the old call not again")

        let written = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        XCTAssertEqual(written?["version"] as? Int, 4)
    }

    // MARK: - Per tool (Part 2, 2026-11-10)

    func testToolUsageAddsUpEveryAgentAndKnowsTheLastDay() async throws {
        let now = Date()
        let old = now.addingTimeInterval(-40 * 86400)
        let code = [
            UsageEvent(agent: "Code", server: "github", date: now, tool: "search_code"),
            UsageEvent(agent: "Code", server: "github", date: now, tool: "search_code"),
            UsageEvent(agent: "Code", server: "github", date: old, tool: "create_issue"),
            UsageEvent(agent: "Code", server: "other", date: now, tool: "search_code"),
            UsageEvent(agent: "Code", server: "github", date: now),          // no tool on record
        ]
        let cursor = [UsageEvent(agent: "Cursor", server: "GitHub", date: now, tool: "search-code")]
        let store = UsageStore(readers: [FakeReader(agent: "Code", events: code), FakeReader(agent: "Cursor", events: cursor)],
                               directory: directory, isHostingTests: true, defaults: defaults)
        await store.start(knownServers: [])?.value
        let usage = try XCTUnwrap(store.toolUsage(server: "github", window: .thirtyDays, now: now))
        XCTAssertEqual(usage[UsageStore.toolKey("search_code")]?.calls, 3, "two agents, two spellings, one tool")
        XCTAssertEqual(usage[UsageStore.toolKey("search_code")]?.lastDay, UsageStore.dayIndex(for: now))
        XCTAssertEqual(usage[UsageStore.toolKey("create_issue")]?.calls, 0, "outside 30 days")
        XCTAssertEqual(usage[UsageStore.toolKey("create_issue")]?.lastDay, UsageStore.dayIndex(for: old), "but it still says when")
        XCTAssertEqual(usage.count, 2)
        XCTAssertEqual(store.count(agent: "Code", server: "github", window: .thirtyDays, now: now), 3, "server counts unchanged")
    }

    func testToolUsageIsNilWhenOffOrBeforeCounts() {
        let store = UsageStore(readers: [FakeReader(agent: "Code", events: [])], directory: directory, isHostingTests: true, defaults: defaults)
        XCTAssertNil(store.toolUsage(server: "github", window: .thirtyDays), "no fake 'never used' before the first read")
    }

    func testToolCountsPersist() async {
        let events = [UsageEvent(agent: "Code", server: "github", date: Date(), tool: "search_code")]
        let first = UsageStore(readers: [FakeReader(agent: "Code", events: events)], directory: directory, isHostingTests: false, defaults: defaults)
        await first.start(knownServers: [])?.value
        let second = UsageStore(readers: [FakeReader(agent: "Code", events: [])], directory: directory, isHostingTests: false, defaults: defaults)
        await second.start(knownServers: [])?.value
        XCTAssertEqual(second.toolUsage(server: "github", window: .allTime)?[UsageStore.toolKey("search_code")]?.calls, 1)
    }

    /// Counts saved before per-tool counts: the tool counts are read once
    /// from the start of every source, and the server counts never double.
    func testCountsSavedBeforeToolCountsAreBackfilledOnce() async throws {
        let day = Date()
        let legacy = """
            {"version":3,"buckets":[{"agent":"Code","server":"github","days":{"\(UsageStore.dayIndex(for: day))":2}}],
             "cursors":{"Code":{"values":{"pos":2}}}}
            """
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(legacy.utf8).write(to: directory.appendingPathComponent(UsageStore.fileName))
        let all = [
            UsageEvent(agent: "Code", server: "github", date: day, tool: "search_code"),
            UsageEvent(agent: "Code", server: "github", date: day, tool: "search_code"),
            UsageEvent(agent: "Code", server: "github", date: day, tool: "create_issue"), // new since the save
        ]
        let store = UsageStore(readers: [PositionReader(agent: "Code", events: all)], directory: directory, isHostingTests: false, defaults: defaults)
        await store.start(knownServers: [])?.value
        XCTAssertEqual(store.count(agent: "Code", server: "github", window: .allTime), 3, "2 saved + 1 new")
        let usage = try XCTUnwrap(store.toolUsage(server: "github", window: .allTime))
        XCTAssertEqual(usage[UsageStore.toolKey("search_code")]?.calls, 2)
        XCTAssertEqual(usage[UsageStore.toolKey("create_issue")]?.calls, 1)

        // The next refresh reads only what is new: nothing doubles.
        let again = UsageStore(readers: [PositionReader(agent: "Code", events: all)], directory: directory, isHostingTests: false, defaults: defaults)
        await again.start(knownServers: [])?.value
        XCTAssertEqual(again.count(agent: "Code", server: "github", window: .allTime), 3)
        XCTAssertEqual(again.toolUsage(server: "github", window: .allTime)?[UsageStore.toolKey("search_code")]?.calls, 2)
    }

    /// A file-like source: the cursor is how many events were read.
    private struct PositionReader: UsageReader {
        let agent: String
        let events: [UsageEvent]
        func read(since cursor: UsageCursor, knownServers: Set<String>) -> (events: [UsageEvent], cursor: UsageCursor) {
            let start = Int(cursor.values["pos"] ?? 0)
            var next = cursor
            next.values["pos"] = Int64(events.count)
            return (Array(events.dropFirst(min(start, events.count))), next)
        }
    }

    /// Plays a source that started over: hands back every event it holds,
    /// minus the ones the cursor says were already counted.
    private struct RestartingReader: UsageReader {
        let agent: String
        let events: [UsageEvent]
        func read(since cursor: UsageCursor, knownServers: Set<String>) -> (events: [UsageEvent], cursor: UsageCursor) {
            var next = cursor
            let fresh = cursor.uncounted(events, from: "src")
            next.noteCounted(fresh, from: "src")
            next.values["src"] = 1
            return (fresh, next)
        }
    }

    func testCursorSavedBeforeTheUpdateStillDecodes() throws {
        let cursor = try JSONDecoder().decode(UsageCursor.self, from: Data(#"{"values":{"a":3}}"#.utf8))
        XCTAssertEqual(cursor, UsageCursor(values: ["a": 3]))
        var next = cursor
        next.noteCounted([UsageEvent(agent: "Code", server: "x", date: Date(timeIntervalSince1970: 10))], from: "a")
        let roundTrip = try JSONDecoder().decode(UsageCursor.self, from: JSONEncoder().encode(next))
        XCTAssertEqual(roundTrip.newest["a"], 10_000)
    }

    func testHostingTestsNeverWritesTheFile() async {
        let events = [UsageEvent(agent: "Code", server: "reed-md", date: Date())]
        let store = UsageStore(readers: [FakeReader(agent: "Code", events: events)], directory: directory, isHostingTests: true, defaults: defaults)
        await store.start(knownServers: [])?.value
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL.path))
    }

    /// Review 2026-10-16 #13: before the first scan ends there are no counts
    /// yet, so a dash, never a fake 0; turning Usage on reads at once.
    func testNoFakeZeroBeforeTheFirstScanAndOnTurningUsageOn() async {
        let suite = "mcpock.tests.usagestore.on.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.retireSuite(named: suite) }
        AppPreferences.saveUsageWindow(.off, to: defaults)
        let store = UsageStore(
            readers: [FakeReader(agent: "Code", events: [])], directory: directory, isHostingTests: true, defaults: defaults
        )
        XCTAssertNil(store.start(knownServers: ["reed-md"]))
        XCTAssertNil(store.count(agent: "Code", server: "reed-md", window: .thirtyDays), "nothing counted yet: a dash")

        AppPreferences.saveUsageWindow(.thirtyDays, to: defaults)
        await store.usageWindowChanged(knownServers: ["reed-md"])?.value
        XCTAssertEqual(store.count(agent: "Code", server: "reed-md", window: .thirtyDays), 0, "counted at once: a real 0")
    }

    /// Review 23 Dec 2026: a server only Goose uses had every tool under "Not
    /// used", with a switch that hides them all, though nobody can see its calls.
    func testAToolIsNotCalledUnusedWhereNobodyCanCount() {
        let store = UsageStore(readers: [FakeReader(agent: "Code", events: [])], directory: directory, isHostingTests: true, defaults: defaults)
        func group(_ agents: [String], off: Set<String> = []) -> ServerGroup {
            HealthMonitor.groupByName(agents.map { agent in
                ServerSnapshot(config: ServerConfig(
                    id: "\(agent):figma", name: "figma", source: ServerSource(label: agent, path: "/Users/k/\(agent).json"),
                    projectPath: nil, transport: .stdio, command: "npx", args: [], env: [:], url: nil, headers: [:]
                ), state: off.contains(agent) ? .off : .healthy)
            })[0]
        }
        XCTAssertFalse(store.countsCalls(of: group(["Goose"])))
        XCTAssertFalse(store.countsCalls(of: group(["Goose", "Code"], off: ["Code"])), "the one that counts has it off")
        XCTAssertTrue(store.countsCalls(of: group(["Goose", "Code"])))
        XCTAssertEqual(store.uncountedAgents(of: group(["Goose", "Code"])), ["Goose"])
        XCTAssertEqual(CardText.uncountedNote(["Goose"]), "Calls from Goose are not counted.")
        XCTAssertNil(CardText.uncountedNote([]))
    }

    func testOffStopsReadingEntirely() {
        let suite = "mcpock.tests.usagestore.off.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.retireSuite(named: suite) }
        AppPreferences.saveUsageWindow(.off, to: defaults)

        let store = UsageStore(
            readers: [FakeReader(agent: "Code", events: [])], directory: directory, isHostingTests: true, defaults: defaults
        )
        let task = store.start(knownServers: [])
        XCTAssertNil(task, "Off: never even starts a refresh")
    }
}

// MARK: - AgentSections.ServerFold (pure)

final class ServerFoldTests: XCTestCase {
    private func server(_ name: String, rank: Int? = nil) -> AgentServer {
        AgentServer(name: name, state: rank == nil ? .healthy : .broken, note: nil, rank: rank)
    }

    func testFewerThanLimitShowsEverything() {
        let servers = (1...3).map { server("s\($0)") }
        let result = AgentSections.ServerFold.shown(servers, expanded: false)
        XCTAssertEqual(result.rows.count, 3)
        XCTAssertEqual(result.hiddenCount, 0)
    }

    func testProblemsAreNeverFoldedEvenPastTheLimit() {
        let problems = (1...7).map { server("broken\($0)", rank: 0) }
        let fine = (1...3).map { server("fine\($0)") }
        let servers = problems + fine
        let result = AgentSections.ServerFold.shown(servers, expanded: false, limit: 5)
        XCTAssertEqual(result.rows.count, 7, "all 7 problems show, past the limit of 5")
        XCTAssertTrue(result.rows.allSatisfy(\.needsYou))
        XCTAssertEqual(result.hiddenCount, 3, "all 3 fine ones fold away")
    }

    func testFineServersFillWhateverSlotsAreLeft() {
        let problems = (1...2).map { server("broken\($0)", rank: 0) }
        let fine = (1...10).map { server("fine\($0)") }
        let servers = problems + fine
        let result = AgentSections.ServerFold.shown(servers, expanded: false, limit: 5)
        XCTAssertEqual(result.rows.count, 5, "2 problems + 3 fine slots")
        XCTAssertEqual(result.rows.filter(\.needsYou).count, 2)
        XCTAssertEqual(result.rows.filter { !$0.needsYou }.count, 3)
        XCTAssertEqual(result.hiddenCount, 7)
    }

    func testOrderIsNeverChanged() {
        let servers = [server("broken", rank: 0), server("a"), server("b"), server("c"), server("d"), server("e"), server("f")]
        let result = AgentSections.ServerFold.shown(servers, expanded: false, limit: 5)
        XCTAssertEqual(result.rows.map(\.name), ["broken", "a", "b", "c", "d"])
    }

    func testExpandedShowsEverything() {
        let servers = (1...9).map { server("s\($0)") }
        let result = AgentSections.ServerFold.shown(servers, expanded: true)
        XCTAssertEqual(result.rows.count, 9)
        XCTAssertEqual(result.hiddenCount, 0)
    }

    func testProblemsOnlyModeDegeneratesToNoLink() {
        // Problems only, however many. The fold should never hide any of them.
        let problems = (1...9).map { server("broken\($0)", rank: 0) }
        let result = AgentSections.ServerFold.shown(problems, expanded: false, limit: 5)
        XCTAssertEqual(result.rows.count, 9)
        XCTAssertEqual(result.hiddenCount, 0, "nothing left to fold: no link shows")
    }
}

// MARK: - PanelState fold toggle

@MainActor
final class ServerFoldPanelStateTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suite = "mcpock.tests.serverfold.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.retireSuite(named: suite)
        super.tearDown()
    }

}

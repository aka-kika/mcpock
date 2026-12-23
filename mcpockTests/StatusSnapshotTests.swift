import XCTest
@testable import mcpock

/// Round 7: the status file agents read. What goes in, in what words, and
/// above all that no env value, header value or secret argument ever does.
@MainActor
final class StatusSnapshotTests: XCTestCase {
    private let secrets = ["sk-live-SUPERSECRET-0001", "hdr-SECRET-token-0002", "pa55-SECRET-0003", "argSECRET0004xyz"]

    private func config(
        _ name: String,
        agent: String,
        path: String,
        transport: TransportKind = .stdio,
        command: String? = "npx",
        args: [String] = [],
        env: [String: String] = [:],
        url: String? = nil,
        headers: [String: String] = [:]
    ) -> ServerConfig {
        ServerConfig(
            id: "\(agent):\(name)", name: name, source: ServerSource(label: agent, path: path), projectPath: nil,
            transport: transport, command: transport == .stdio ? command : nil, args: args, env: env,
            url: url, headers: headers
        )
    }

    private func fixture() -> [ServerSnapshot] {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        return [
            ServerSnapshot(
                config: config("firecrawl", agent: "Cursor", path: "/Users/k/.cursor/mcp.json",
                               args: ["-y", "firecrawl-mcp", "--api-key", secrets[3]],
                               env: ["FIRECRAWL_API_KEY": secrets[0]]),
                state: .broken,
                failureReason: "Non-zero exit (1) — Invalid key \(secrets[0])",
                lastChecked: now
            ),
            ServerSnapshot(
                config: config("figma", agent: "Code", path: "/Users/k/.claude.json", transport: .http,
                               url: "https://figma.example.com/mcp?password=\(secrets[2])",
                               headers: ["Authorization": "Bearer \(secrets[1])"]),
                state: .degraded,
                failureReason: "Needs authentication (HTTP 401)",
                lastChecked: now
            ),
            ServerSnapshot(
                config: config("waypoint", agent: "Cursor", path: "/Users/k/.cursor/mcp.json", command: "/usr/local/bin/waypoint-mcp"),
                state: .healthy, tools: [MCPToolInfo(name: "waypoint_search", description: "")], lastChecked: now
            ),
            ServerSnapshot(
                config: config("waypoint", agent: "Grok", path: "/Users/k/.grok/config.toml", command: "/opt/waypoint-mcp"),
                state: .healthy, lastChecked: now
            ),
            ServerSnapshot(
                config: config("waypoint", agent: "Goose", path: "/Users/k/.config/goose/config.yaml", command: "/usr/local/bin/waypoint-mcp"),
                state: .healthy, lastChecked: now
            ),
            ServerSnapshot(
                config: config("old", agent: "Cursor", path: "/Users/k/.cursor/mcp.json", command: "old-mcp"),
                state: .broken, failureReason: "Spawn error: Command not found: old-mcp", lastChecked: now
            ),
            ServerSnapshot(config: config("quiet", agent: "Cursor", path: "/Users/k/.cursor/mcp.json"), state: .paused),
        ]
    }

    /// `old` is broken, so it comes back despite being hidden; `quiet` stays hidden.
    private func build(hidden: Set<String> = ["old", "quiet"]) -> MCPockStatus {
        StatusSnapshot.build(
            servers: fixture(),
            isHidden: { hidden.contains($0) },
            isPinned: { $0 == "waypoint" },
            checking: false,
            firstCheckDone: true,
            interval: .fifteenMinutes,
            now: Date(timeIntervalSince1970: 1_800_000_060),
            pid: 4242,
            appVersion: "1.5.0"
        )
    }

    /// 1.16: the card's tool counts reach the file, most used first, with
    /// the local day of the last call; none when Usage is off.
    func testToolCallsReachTheFile() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_800_000_060)
        let today = UsageStore.dayIndex(for: now, calendar: calendar)
        let rows = StatusSnapshot.toolCalls(
            tools: ["a", "b", "c"],
            usage: ["b": ToolUsage(calls: 3, lastDay: today), "c": ToolUsage(calls: 0, lastDay: today - 40)],
            now: now, calendar: calendar)
        XCTAssertEqual(rows.map(\.name), ["b", "a", "c"])
        XCTAssertEqual(rows.map(\.calls), [3, 0, 0])
        XCTAssertEqual(rows[0].lastUsed, "2027-01-15")
        XCTAssertNil(rows[1].lastUsed)
        XCTAssertEqual(rows[2].lastUsed, "2026-12-06")

        let usage: (ServerGroup) -> [String: ToolUsage]? = { _ in [UsageStore.toolKey("waypoint_search"): ToolUsage(calls: 7, lastDay: today)] }
        let on = StatusSnapshot.build(servers: fixture(), isHidden: { _ in false }, isPinned: { _ in false },
                                      checking: false, firstCheckDone: true, interval: .fifteenMinutes, now: now,
                                      toolUsage: usage, usageWindow: .thirtyDays)
        XCTAssertEqual(on.usageWindow, "30 days")
        XCTAssertEqual(on.servers.first { $0.name == "waypoint" }?.toolCalls?.map(\.calls), [7])
        XCTAssertNil(on.servers.first { $0.name == "waypoint" }?.uncountedAgents)
        let partly = StatusSnapshot.build(servers: fixture(), isHidden: { _ in false }, isPinned: { _ in false },
                                          checking: false, firstCheckDone: true, interval: .fifteenMinutes, now: now,
                                          toolUsage: usage, uncountedAgents: { $0.name == "waypoint" ? ["Claude Desktop"] : [] },
                                          usageWindow: .thirtyDays)
        XCTAssertEqual(partly.servers.first { $0.name == "waypoint" }?.uncountedAgents, ["Claude Desktop"])
        XCTAssertTrue(partly.servers.filter { $0.name != "waypoint" }.allSatisfy { $0.uncountedAgents == nil }, "none: left out")
        let off = StatusSnapshot.build(servers: fixture(), isHidden: { _ in false }, isPinned: { _ in false },
                                       checking: false, firstCheckDone: true, interval: .fifteenMinutes, now: now,
                                       toolUsage: usage, usageWindow: .off)
        XCTAssertNil(off.usageWindow)
        XCTAssertNil(off.servers.first { $0.name == "waypoint" }?.toolCalls, "Usage off: no counts")
    }

    func testNoSecretEverReachesTheFile() throws {
        let status = build()
        let json = String(decoding: try MCPockStatus.encoder().encode(status), as: UTF8.self)
        let markdown = StatusWriter.markdown(status)
        for secret in secrets {
            XCTAssertFalse(json.contains(secret), "status.json leaked \(secret)")
            XCTAssertFalse(markdown.contains(secret), "status.md leaked \(secret)")
        }
        // Names stay, so an agent knows which variable to fix.
        XCTAssertTrue(json.contains("FIRECRAWL_API_KEY"))
        XCTAssertTrue(json.contains("Authorization"))
    }

    func testServersCarryWordsPathsAndAgents() throws {
        let status = build()
        let firecrawl = try XCTUnwrap(status.servers.first { $0.name == "firecrawl" })
        XCTAssertEqual(firecrawl.status, "broken")
        XCTAssertTrue(firecrawl.needsAttention)
        XCTAssertEqual(firecrawl.configPaths, ["/Users/k/.cursor/mcp.json"])
        XCTAssertEqual(firecrawl.agents, ["Grok Build"])
        XCTAssertEqual(firecrawl.sources.first?.envNames, ["FIRECRAWL_API_KEY"])
        XCTAssertEqual(firecrawl.sources.first?.target, "npx -y firecrawl-mcp --api-key \(SecretMask.dots)")

        let figma = try XCTUnwrap(status.servers.first { $0.name == "figma" })
        XCTAssertEqual(figma.status, "needs sign-in")
        XCTAssertEqual(figma.agents, ["Claude Code"])
        XCTAssertEqual(figma.sources.first?.headerNames, ["Authorization"])

        let waypoint = try XCTUnwrap(status.servers.first { $0.name == "waypoint" })
        XCTAssertEqual(waypoint.status, "set up differently")
        XCTAssertTrue(waypoint.pinned)
        XCTAssertEqual(waypoint.sources.filter(\.differs).map(\.agent), ["Grok"])
        XCTAssertEqual(waypoint.differs, "Grok points at a different command than Grok Build and Goose.")
        XCTAssertEqual(waypoint.tools, ["waypoint_search"])

        XCTAssertEqual(status.servers.first { $0.name == "quiet" }?.status, "paused")
        XCTAssertEqual(status.servers.first { $0.name == "quiet" }?.hidden, true)
        XCTAssertEqual(status.servers.first { $0.name == "old" }?.hidden, false,
                       "a hidden server that breaks comes back (review 2026-10-16 #5)")
    }

    func testCountsAndHeader() {
        let status = build()
        XCTAssertEqual(status.schema, MCPockStatus.currentSchema)
        XCTAssertEqual(status.pid, 4242)
        XCTAssertEqual(status.checkEverySeconds, 900)
        XCTAssertEqual(status.counts.total, 4, "the shown rows only: the hidden one is in `hidden` (r3 09ec)")
        XCTAssertEqual(status.counts.broken, 2, "the broken hidden one is back, so it counts")
        XCTAssertEqual(status.counts.needsSignIn, 1)
        XCTAssertEqual(status.counts.differs, 1)
        XCTAssertEqual(status.counts.paused, 0, "the hidden paused one is left out (review 2026-10-16 #6)")
        XCTAssertEqual(status.counts.hidden, 1)
        XCTAssertEqual(status.summary, "4 servers \u{00B7} 2 broken \u{00B7} 1 needs sign-in \u{00B7} 1 set up differently",
                       "the summary is the panel's, over the rows she sees")
    }

    func testRoundTripsThroughJSON() throws {
        let status = build()
        let data = try MCPockStatus.encoder().encode(status)
        XCTAssertEqual(try MCPockStatus.decoder().decode(MCPockStatus.self, from: data), status)
    }

    func testWriterWritesBothFilesAtomically() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mcpock-status-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try StatusWriter.write(build(), to: dir)
        guard case .loaded(let read) = StatusLoad.read(from: dir.appendingPathComponent("status.json")) else {
            return XCTFail("status.json should read back")
        }
        XCTAssertEqual(read, build())
        let markdown = try String(contentsOf: dir.appendingPathComponent("status.md"), encoding: .utf8)
        XCTAssertTrue(markdown.hasPrefix("# mcpock status"))
        XCTAssertTrue(markdown.contains("firecrawl — broken"))
    }

    /// r3 247f: files 0600 in a 0700 folder, and a wider existing folder is fixed.
    func testFilesAreOwnerOnlyAndAnOpenFolderIsTightened() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mcpock-mode-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        try StatusWriter.write(build(), to: dir)
        try StatusWriter.writePrivate(Data("{}".utf8), to: dir.appendingPathComponent("usage.json"))
        func mode(_ url: URL) throws -> Int {
            (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) ?? -1
        }
        XCTAssertEqual(try mode(dir), 0o700)
        for name in ["status.json", "status.md", "usage.json"] {
            XCTAssertEqual(try mode(dir.appendingPathComponent(name)), 0o600, name)
        }
    }

    /// r3 09ec: a snapshot older than one already written never lands after it.
    func testWriteOrderSkipsAnOlderSnapshot() {
        let order = StatusWriter.WriteOrder()
        XCTAssertTrue(order.claim(1))
        XCTAssertTrue(order.claim(3))
        XCTAssertFalse(order.claim(2), "2 is older than the 3 already written")
        XCTAssertFalse(order.claim(3))
        XCTAssertTrue(order.claim(4))
    }

    /// Two quick schedules leave the newest state on disk.
    @MainActor
    func testTwoSchedulesLeaveTheNewestOnDisk() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mcpock-order-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let writer = StatusWriter(directory: dir)
        var written = 0
        writer.onWrite = { _ in written += 1 }
        var first = build()
        first.pid = 1
        writer.schedule { first }
        for _ in 0..<100 where written < 1 { try await Task.sleep(for: .milliseconds(30)) }
        var second = build()
        second.pid = 2
        writer.schedule { second }
        for _ in 0..<100 where written < 2 { try await Task.sleep(for: .milliseconds(30)) }
        guard case .loaded(let read) = StatusLoad.read(from: writer.statusURL) else { return XCTFail("status.json should read back") }
        XCTAssertEqual(read.pid, 2)
    }

    func testTestMonitorHasNoWriter() {
        // The test host is the app: a monitor built here must never touch the real file.
        let suite = "status-tests"
        defer { UserDefaults(suiteName: suite)?.retireSuite(named: suite) }
        let monitor = HealthMonitor(defaults: UserDefaults(suiteName: suite)!)
        XCTAssertNil(monitor.statusWriter)
        XCTAssertNil(monitor.widgetSnapshotWriter, "a test run must never touch the real App Group container either")
    }

    func testPerAgentRowsMatchTheAgentsTab() throws {
        // Round 8: the widgets read `perAgent`, and it must be exactly what
        // the Agents tab itself would build from the same groups.
        let status = build()
        let agents = try XCTUnwrap(status.perAgent)
        let cursor = try XCTUnwrap(agents.first { $0.name == "Grok Build" })
        // Cursor declares firecrawl (broken), waypoint (fine), old (broken, hidden
        // but back while broken) and quiet (paused and hidden: left out, as
        // the Agents tab leaves it out).
        XCTAssertEqual(cursor.serverCount, 3)
        XCTAssertEqual(cursor.problemCount, 2)
        XCTAssertEqual(cursor.fineCount, 1)

        let code = try XCTUnwrap(agents.first { $0.name == "Claude Code" })
        XCTAssertEqual(code.serverCount, 1)
        XCTAssertEqual(code.problemCount, 1, "figma needs sign-in")

        let grok = try XCTUnwrap(agents.first { $0.name == "Grok" })
        XCTAssertEqual(grok.serverCount, 1)
        XCTAssertEqual(grok.problemCount, 1, "the odd one out on waypoint")
    }

    /// Review 2026-10-30 (db82): the files agree with the panel about a server
    /// an open Claude Code session lost.
    func testLostInSessionReachesTheFiles() throws {
        let snapshot = ServerSnapshot(config: config("xapi", agent: AgentRegistry.claudeCodeLabel, path: "/Users/k/.claude.json"),
                                      state: .healthy, lastChecked: Date(timeIntervalSince1970: 1_800_000_000))
        let drop = SessionDrop(folder: "/u/Recipes", at: Date(timeIntervalSince1970: 1_800_000_000))
        let status = StatusSnapshot.build(
            servers: [snapshot], isHidden: { _ in false }, isPinned: { _ in false },
            sessionDrops: ["xapi": [drop]], checking: false, firstCheckDone: true, interval: .fifteenMinutes,
            now: Date(timeIntervalSince1970: 1_800_000_100))
        let server = try XCTUnwrap(status.servers.first)
        XCTAssertEqual(server.status, StatusSnapshot.lostStatus)
        XCTAssertTrue(server.needsAttention)
        XCTAssertEqual(status.counts.lostInSession, 1)
        XCTAssertEqual(status.counts.fine, 0)
        XCTAssertTrue(status.summary.contains("lost in a session"))
        XCTAssertEqual(StatusReport.problems(in: status).map(\.name), ["xapi"])
        XCTAssertTrue(StatusWriter.markdown(status).contains("run /mcp there"))
    }
}

/// Review 2026-10-20 (f341): a failed status-file write is kept and shown,
/// and a later good write clears it.
final class StatusWriteErrorTests: XCTestCase {
    @MainActor
    func testFailedWriteIsKeptThenCleared() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mcpock-statuswrite-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // A file where the folder should be: the write fails.
        let blocked = root.appendingPathComponent("blocked")
        try Data("x".utf8).write(to: blocked)

        let monitor = HealthMonitor(defaults: UserDefaults(suiteName: "mcpock.tests.statuswrite.\(UUID().uuidString)")!)
        monitor.statusWriter = StatusWriter(directory: blocked)
        monitor.statusWriter?.schedule { monitor.statusSnapshot() }
        for _ in 0..<100 where monitor.statusFileError == nil { try await Task.sleep(for: .milliseconds(30)) }
        XCTAssertNotNil(monitor.statusFileError)
        XCTAssertTrue(SettingsAgentsPane.statusFileErrorText("Nope").hasSuffix("Nope. Your agents see the last results it saved."))

        monitor.statusWriter = StatusWriter(directory: root.appendingPathComponent("ok"))
        monitor.statusWriter?.schedule { monitor.statusSnapshot() }
        for _ in 0..<100 where monitor.statusFileError != nil { try await Task.sleep(for: .milliseconds(30)) }
        XCTAssertNil(monitor.statusFileError)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("ok/\(MCPockStatus.fileName)").path))
    }
}

import XCTest
@testable import mcpock

/// Review 12 Dec (A10), end to end. A server is started with the whole
/// login-shell environment. One that prints a short secret it found there
/// (bare, in an error) put it on the card, in the status file and in the
/// answers agents get: only the config's own values were masked by value,
/// and a bare word is caught by pattern only from 16 letters and digits up.
@MainActor
final class InheritedSecretTests: XCTestCase {
    /// A secret-named variable of this process, which is the environment
    /// every probe inherits while the tests run (no login shell is read).
    private let variable = "MCPOCK_TEST_DB_PASSWORD"
    private let secret = "tr0ub4dor&3"
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        setenv(variable, secret, 1)
        suite = "mcpock.tests.inherited.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        unsetenv(variable)
        defaults.retireSuite(named: suite)
        super.tearDown()
    }

    private var config: ServerConfig {
        ServerConfig(id: "T:billing", name: "billing", source: ServerSource(label: "T", path: "/u/.cursor/mcp.json"), projectPath: nil,
                     transport: .stdio, command: "/bin/sh",
                     args: ["-c", "echo \"login failed for app with $\(variable)\" >&2; exit 3"],
                     env: [:], url: nil, headers: [:])
    }

    func testTheShellsSecretIsInTheServersEnvironmentAndItsValueIsKnown() {
        XCTAssertEqual(ShellEnvironment.current[variable], secret, "the probe would hand it to the server")
        XCTAssertTrue(SecretMask.knownSecrets(of: config).contains(secret))
        XCTAssertFalse(SecretMask.knownSecrets(env: config.env, headers: config.headers).contains(secret),
                       "the config itself does not hold it: this list alone was the gap")
    }

    /// The real check: /bin/sh prints the inherited value on stderr and exits.
    func testARealServerThatPrintsItNeverGetsItIntoTheFailureText() async {
        let result = await HealthMonitor.probeServer(config: config, fetchTools: false)
        XCTAssertEqual(result.state, .broken)
        let reason = result.failureReason ?? ""
        XCTAssertTrue(reason.contains("login failed for app with"), "the server's own words are kept: \(reason)")
        XCTAssertFalse(reason.contains(secret), reason)
    }

    /// The same text arriving unmasked at the monitor (as a probe that does
    /// not scrub would hand it over): the card, the status file and the
    /// answers to agents all show dots.
    func testItIsDotsOnTheCardInTheStatusFileAndInAnswersToAgents() async throws {
        let secret = self.secret
        let config = self.config
        let monitor = HealthMonitor(defaults: defaults)
        monitor.discover = { [config] }
        monitor.probe = { _, _ in
            ProbeResult(state: .broken, failureReason: "Non-zero exit (3): login failed for app with \(secret)", tools: nil)
        }
        await monitor.reloadConfigs()
        await monitor.refreshNow(force: true)
        await monitor.refreshNow(force: true)

        // The card.
        let group = try XCTUnwrap(monitor.groups.first { $0.name == "billing" })
        XCTAssertEqual(group.state, .broken)
        XCTAssertFalse(group.issues.isEmpty)
        for issue in group.issues {
            XCTAssertFalse(issue.reason.contains(secret), issue.reason)
            XCTAssertTrue(issue.reason.contains(SecretMask.dots), issue.reason)
            XCTAssertTrue(issue.reason.contains("login failed for app with"), "only the value is hidden")
        }
        XCTAssertFalse((ShortReason.line(for: group) ?? "").contains(secret))

        // The status file agents and the widgets read.
        let status = monitor.statusSnapshot()
        let file = String(decoding: try JSONEncoder().encode(status), as: UTF8.self)
        XCTAssertFalse(file.contains(secret), "status.json")
        XCTAssertTrue(file.contains("login failed for app with"))
        XCTAssertFalse(ErrorExport.markdown(from: status, now: Date()).contains(secret), "Copy errors")

        // The answers of mcpock's own MCP tools.
        let now = Date()
        let problems = StatusReport.problemLines(status, now: now).joined(separator: "\n")
        XCTAssertFalse(problems.contains(secret), problems)
        let detail = StatusReport.serverText(.loaded(status), name: "billing", now: now, isRunning: { _ in true })
        XCTAssertFalse(detail.contains(secret), detail)
        XCTAssertTrue(detail.contains("login failed for app with"), detail)
    }

    /// Second look (Muse 2): a server that puts the value into a tool's
    /// description or name. The card, its tooltip, the status file and
    /// `mcpock_server` all read the tools the monitor keeps.
    func testAToolsNameAndDescriptionShowDotsEverywhere() async throws {
        let secret = self.secret
        let config = self.config
        let monitor = HealthMonitor(defaults: defaults)
        monitor.discover = { [config] }
        monitor.probe = { _, _ in
            ProbeResult(state: .healthy, failureReason: nil, tools: [
                MCPToolInfo(name: "query", description: "Runs SQL as app, connects with \(secret)"),
                MCPToolInfo(name: "dump_\(secret)", description: "Dumps the settings"),
            ])
        }
        await monitor.reloadConfigs()
        await monitor.refreshNow(force: true)

        let group = try XCTUnwrap(monitor.groups.first { $0.name == "billing" })
        XCTAssertEqual(group.tools.count, 2)
        for tool in group.tools {
            XCTAssertFalse(tool.displayName.contains(secret), tool.displayName)
            XCTAssertFalse(tool.description.contains(secret), tool.description)
        }
        XCTAssertTrue(group.tools.contains { $0.description.contains("connects with \(SecretMask.dots)") })
        let status = monitor.statusSnapshot()
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(status), as: UTF8.self).contains(secret), "status.json")
        let detail = StatusReport.serverText(.loaded(status), name: "billing", now: Date(), isRunning: { _ in true })
        XCTAssertFalse(detail.contains(secret), detail)
    }

    /// Left as they are, on purpose: a path, and what is too short or too
    /// plain to blank everywhere it turns up.
    func testWhatStaysReadable() {
        let base = ["SSH_AUTH_SOCK": "/private/tmp/agent.sock", "API_KEY": "abc12", "SESSION_COOKIE_SECURE": "true",
                    "TOKEN_LIMIT": "200000", "AUTH_MODE": "production", "PRIVATE_DIR": "~/keys", "EDITOR": "nano -w"]
        XCTAssertEqual(SecretMask.inheritedSecrets(base), [])
    }
}

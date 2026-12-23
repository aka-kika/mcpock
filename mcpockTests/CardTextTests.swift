import XCTest
import AppKit
@testable import mcpock

/// The detail card's wording and placement (v1.5 spec, Phase 3).
final class CardTextTests: XCTestCase {
    private func source(
        _ label: String,
        target: String = "npx server",
        transport: TransportKind = .stdio,
        path: String = "",
        env: [String] = [],
        headers: [String] = [],
        state: HealthState = .healthy
    ) -> GroupSource {
        GroupSource(
            configID: "\(label)-\(target)", label: label,
            agent: label.components(separatedBy: " (").first ?? label,
            path: path, transport: transport, target: target,
            envKeys: env, headerKeys: headers, state: state, failureReason: nil
        )
    }

    private func group(
        _ state: HealthState = .healthy,
        tools: Int = 0,
        sources: [GroupSource],
        differs: [String] = [],
        issues: [ServerIssue] = [],
        checked: Date? = nil
    ) -> ServerGroup {
        ServerGroup(
            name: "firecrawl", state: state, sourceLabels: sources.map(\.label),
            tools: (0..<tools).map { MCPToolInfo(name: "t\($0)", description: "") },
            issues: issues, variantCount: sources.count,
            differs: differs.map { label in DiffNote(label: label, target: sources.first { $0.label == label }?.target ?? "") },
            sources: sources, lastChecked: checked
        )
    }

    // MARK: Sub line

    func testSubLine() {
        let now = Date(timeIntervalSinceReferenceDate: 50_000)
        let g = group(tools: 14, sources: [source("Code")], checked: now.addingTimeInterval(-70))
        XCTAssertEqual(CardText.subLine(for: g, now: now), "14 tools \u{00B7} stdio \u{00B7} checked 1 min ago")
    }

    func testSubLineNamesBothTransportsWhenAgentsDisagree() {
        let g = group(tools: 1, sources: [source("Code"), source("Grok", target: "http://x", transport: .http)])
        XCTAssertEqual(CardText.subLine(for: g, now: Date()), "1 tool \u{00B7} stdio / http \u{00B7} not checked yet")
    }

    func testSubLineForQuietRows() {
        XCTAssertEqual(CardText.subLine(for: group(.paused, sources: [source("Code")]), now: Date()),
                       "No tools yet \u{00B7} stdio \u{00B7} paused")
        XCTAssertEqual(CardText.subLine(for: group(.selfManaged, sources: [source("MiniMax")]), now: Date()),
                       "No tools yet \u{00B7} stdio \u{00B7} not checked by mcpock")
    }

    // MARK: Used by

    /// A server used by many agents shows four rows and "+n more"; the rows that
    /// explain a problem (the odd one out, then the failing ones) come first so
    /// they are never the ones folded away.
    func testUsedByShowsFourAndFoldsTheRest() {
        let labels = ["Code", "Claude Desktop", "Cursor", "Goose", "Hermes", "Kimi Code", "Grok"]
        var sources = labels.map { source($0) }
        sources[5] = source("Kimi Code", state: .broken)
        sources[6] = source("Grok", target: "npx other")
        let g = group(sources: sources, differs: ["Grok"])

        let folded = CardText.usedByRows(for: g, expanded: false)
        XCTAssertEqual(folded.rows.map(\.label), ["Grok", "Kimi Code", "Code", "Claude Desktop"])
        XCTAssertEqual(folded.folded, 3)

        let open = CardText.usedByRows(for: g, expanded: true)
        XCTAssertEqual(open.rows.count, 7)
        XCTAssertEqual(open.folded, 0)
    }

    func testUsedByFewSourcesNeverFold() {
        let g = group(sources: ["Code", "Cursor", "Grok", "Goose"].map { source($0) })
        let rows = CardText.usedByRows(for: g, expanded: false)
        XCTAssertEqual(rows.rows.map(\.label), ["Code", "Cursor", "Grok", "Goose"], "discovery order when nothing stands out")
        XCTAssertEqual(rows.folded, 0)
        let five = CardText.usedByRows(for: group(sources: ["Code", "Cursor", "Grok", "Goose", "Hermes"].map { source($0) }), expanded: false)
        XCTAssertEqual(five.rows.count, 5, "never +1 more: it takes the room of the row itself")
        XCTAssertEqual(five.folded, 0)
    }

    func testShortTargetShortensHomeEverywhere() {
        XCTAssertEqual(CardText.shortTarget("/Users/k/.node/bin/node /Users/k/apps/x/server.mjs", home: "/Users/k"),
                       "~/.node/bin/node ~/apps/x/server.mjs")
        XCTAssertEqual(CardText.shortTarget("https://example.com/mcp", home: "/Users/k"), "https://example.com/mcp")
    }

    // MARK: Why box

    func testWhyTitleAndLines() {
        let issues = [ServerIssue(label: "Code", reason: "Non-zero exit (127)", command: "x"),
                      ServerIssue(label: "Cursor", reason: "Spawn error: Command not found", command: "x")]
        let broken = group(.broken, sources: [source("Code"), source("Cursor")], issues: issues)
        XCTAssertEqual(CardText.whyTitle(for: broken), "Why it is broken")
        XCTAssertEqual(CardText.whyLines(for: broken),
                       ["Claude Code: Non-zero exit (127)", "Grok Build: Spawn error: Command not found"])

        let auth = group(.degraded, sources: [source("Code")],
                         issues: [ServerIssue(label: "Code", reason: "Needs authentication (HTTP 401)", command: "")])
        XCTAssertEqual(CardText.whyTitle(for: auth), "Why it needs sign-in")
        let slow = group(.degraded, sources: [source("Code")],
                         issues: [ServerIssue(label: "Code", reason: "Timed out after 10s", command: "")])
        XCTAssertEqual(CardText.whyTitle(for: slow), "Why it is slow")
    }

    // MARK: Differs

    func testDiffersSentenceNamesTheOddOneOutAgainstTheRest() {
        let g = group(sources: [
            source("Code", target: "https://a", transport: .http),
            source("Cursor", target: "https://a", transport: .http),
            source("Grok", target: "https://b", transport: .http),
        ], differs: ["Grok"])
        XCTAssertEqual(CardText.differsSentence(for: g),
                       "Grok points at a different address than Claude Code and Grok Build.")
    }

    func testDiffersSentenceForCommands() {
        let g = group(sources: [source("Code"), source("Cursor"), source("Goose", target: "uvx other")],
                      differs: ["Goose"])
        XCTAssertEqual(CardText.differsSentence(for: g),
                       "Goose points at a different command than Claude Code and Grok Build.")
    }

    /// A 2-vs-2 split has no majority; the sentence says how the agents split.
    func testDiffersSentenceWithoutAMajorityDescribesTheCamps() {
        let g = group(sources: [
            source("Cursor", target: "node a"), source("Grok", target: "node a"),
            source("Hermes", target: "npx b"), source("mcporter", target: "npx b"),
        ], differs: ["Cursor", "Grok", "Hermes", "mcporter"])
        XCTAssertEqual(CardText.differsSentence(for: g),
                       "Grok Build and Grok use one command, Hermes and mcporter another.")
    }

    func testDiffersSentenceOneVersusOne() {
        let g = group(sources: [source("Code", target: "a"), source("Grok", target: "b")],
                      differs: ["Code", "Grok"])
        XCTAssertEqual(CardText.differsSentence(for: g), "Claude Code uses one command, Grok another.")
    }

    func testDiffersSentenceEmptyWhenTheSetupsAgree() {
        XCTAssertEqual(CardText.differsSentence(for: group(sources: [source("Code"), source("Cursor")])), "")
    }

    func testDiffersLineSeenFromEachAgent() {
        let g = group(sources: [
            source("Code", target: "https://a", transport: .http),
            source("Grok", target: "https://b", transport: .http),
            source("Cursor", target: "https://a", transport: .http),
        ], differs: ["Grok"])
        XCTAssertEqual(CardText.differsLine(for: g, agent: "Grok"), "Points at a different address than the others")
        XCTAssertEqual(CardText.differsLine(for: g, agent: "Code"), "Grok has a different setup")
    }

    // MARK: Used by, paths, masking

    /// "Hermes can't hide tools, so it sees all 3." Only when it matters.
    func testAnAgentThatSeesEveryToolIsNamedOnlyWhenOneIsOff() {
        let code = source("Code"), hermes = source("Hermes")
        let g = group(tools: 3, sources: [code, hermes])
        XCTAssertEqual(CardText.seesAllNote(for: g, hidden: [code.configID: ["t0"]]), "Hermes can't hide tools, so it sees all 3.")
        XCTAssertNil(CardText.seesAllNote(for: g, hidden: [code.configID: []]), "nothing is off")
        XCTAssertNil(CardText.seesAllNote(for: g, hidden: [code.configID: ["t0"], hermes.configID: []]), "both can hide")
    }

    func testTheHeadingsSayHowManyAreOn() {
        XCTAssertEqual(CardText.agentsOn(group(sources: [source("Code"), source("Cursor")])), "All 2 on")
        XCTAssertNil(CardText.agentsOn(group(sources: [source("Code")])), "one agent: its own switch says it")
        XCTAssertEqual(CardText.toolsOn(count: 21, off: 19), "2 of 21 on")
        XCTAssertEqual(CardText.toolsOn(count: 3, off: 0), "All 3 on")
        XCTAssertEqual(CardText.toolsOn(count: 3, off: 3), "All 3 off")
        XCTAssertEqual(CardText.toolsOn(count: 1, off: 0), "1")
        XCTAssertEqual(CardText.toolsOn(count: 2, off: 0, partly: 1), "1 of 2 partly off", "off in one of its agents")
        XCTAssertEqual(CardText.toolsOn(count: 6, off: 0, partly: 6), "All 6 partly off")
        XCTAssertEqual(CardText.toolsOn(count: 1, off: 0, partly: 1), "Partly off")
        XCTAssertEqual(CardText.toolsOn(count: 8, off: 2, partly: 1), "2 off, 1 partly")
        XCTAssertEqual(CardText.unusedCount(6, off: 0, partly: 6), "6 partly off", "hiding them must leave a trace")
        XCTAssertEqual(CardText.unusedCount(6, off: 2, partly: 1), "2 of 6 off")
        XCTAssertEqual(CardText.unusedCount(19, off: 19), "19 off")
        XCTAssertEqual(CardText.unusedCount(19, off: 3), "3 of 19 off")
        XCTAssertEqual(CardText.unusedCount(19, off: 0), "19")
    }

    func testShortPathUsesTilde() {
        XCTAssertEqual(CardText.shortPath("/Users/me/.cursor/mcp.json", home: "/Users/me"), "~/.cursor/mcp.json")
        XCTAssertEqual(CardText.shortPath("/Users/meother/x.json", home: "/Users/me"), "/Users/meother/x.json",
                       "a sibling folder with the same prefix is not home")
        XCTAssertEqual(CardText.shortPath("/etc/x.json", home: "/Users/me"), "/etc/x.json")
    }

    func testSecretsAreMasked() {
        XCTAssertEqual(CardText.maskedEnv(["API_KEY"]), ["API_KEY=\u{2022}\u{2022}\u{2022}\u{2022}"])
        XCTAssertEqual(CardText.maskedHeaders(["Authorization"]), ["Authorization: \u{2022}\u{2022}\u{2022}\u{2022}"])
    }

    func testList() {
        XCTAssertEqual(CardText.list([]), "")
        XCTAssertEqual(CardText.list(["A"]), "A")
        XCTAssertEqual(CardText.list(["A", "B"]), "A and B")
        XCTAssertEqual(CardText.list(["A", "B", "C"]), "A, B and C")
    }

    /// Round 6: Check again, Pin/Unpin and Hide are icons; the words live on as
    /// tooltip and accessibility label.
    func testCardActionIconsAndWords() {
        XCTAssertEqual(CardAction.checkAgain.systemImage, "arrow.clockwise")
        XCTAssertEqual(CardAction.pin.systemImage, "pin")
        XCTAssertEqual(CardAction.unpin.systemImage, "pin.slash")
        XCTAssertEqual(CardAction.hide.systemImage, "eye.slash")
        XCTAssertEqual(CardAction.allCases.map(\.title), ["Check again", "Resume", "Allow this file", "Pin", "Unpin", "Hide"])
        for action in CardAction.allCases {
            XCTAssertNotNil(NSImage(systemSymbolName: action.systemImage, accessibilityDescription: nil), action.title)
        }
    }

    // MARK: Tools list (1.5.3)

    func testToolsShowTheFirstFiveThenShowMore() {
        let many = group(tools: 12, sources: [source("Code")])
        let folded = CardText.toolRows(many.tools, expanded: false)
        XCTAssertEqual(folded.rows.map(\.name), ["t0", "t1", "t2", "t3", "t4"], "the server's own order")
        XCTAssertEqual(folded.folded, 7)
        XCTAssertEqual(CardText.showMoreHelp(folded: folded.folded), "Show 7 more tools")
        XCTAssertEqual(CardText.showMoreHelp(folded: 1), "Show 1 more tool")
        let open = CardText.toolRows(many.tools, expanded: true)
        XCTAssertEqual(open.rows.count, 12, "Show more lists every tool in place")
        XCTAssertEqual(open.folded, 0)

        let few = group(tools: 5, sources: [source("Code")])
        XCTAssertEqual(CardText.toolRows(few.tools, expanded: false).rows.count, 5)
        XCTAssertEqual(CardText.toolRows(few.tools, expanded: false).folded, 0, "five or fewer: no Show more")
        XCTAssertEqual(CardText.toolRows(group(tools: 6, sources: [source("Code")]).tools, expanded: false).folded, 0, "never +1 more")
        XCTAssertEqual(CardText.toolRows(group(tools: 7, sources: [source("Code")]).tools, expanded: false).folded, 2)
        XCTAssertEqual(CardText.showMoreTitle(folded: 7), "+7 more")
    }
}

/// Where the card window goes (`DetailCardPresenter.frame`): left of the panel
/// with a 10pt gap, right when the left has no room, and always exactly as tall.
final class DetailCardPlacementTests: XCTestCase {
    private let screen = NSRect(x: 0, y: 0, width: 1920, height: 1055)
    private let panel = NSRect(x: 1400, y: 470, width: 380, height: 560)

    func testTheCardSitsLeftOfThePanel() {
        let frame = DetailCardPresenter.frame(besides: panel, screen: screen)
        XCTAssertEqual(frame.maxX, panel.minX - DetailCardPresenter.gap)
        XCTAssertEqual(frame.width, DetailCardPresenter.width)
        XCTAssertEqual(frame.maxY, panel.maxY, "top edges aligned")
    }

    /// Kika, 22 Dec 2026: "make both windows always to be same size ... the
    /// hight to be same hight". Whatever the card holds, wherever it goes.
    func testTheCardIsAlwaysAsTallAsThePanel() {
        for x in [100, 200, 1400] as [CGFloat] {
            let parent = NSRect(x: x, y: 470, width: MenuBarPanelView.panelWidth, height: MenuBarPanelView.panelHeight)
            let frame = DetailCardPresenter.frame(besides: parent, screen: screen)
            XCTAssertEqual(frame.minY, parent.minY)
            XCTAssertEqual(frame.maxY, parent.maxY)
        }
    }

    func testCardMovesRightWhenTheLeftHasNoRoom() {
        let leftPanel = NSRect(x: 100, y: 470, width: 380, height: 560)
        let frame = DetailCardPresenter.frame(besides: leftPanel, screen: screen)
        XCTAssertEqual(frame.minX, leftPanel.maxX + DetailCardPresenter.gap)
    }

    func testCardClampsToTheScreenWhenNeitherSideFits() {
        let narrow = NSRect(x: 0, y: 0, width: 700, height: 1055)
        let middle = NSRect(x: 200, y: 470, width: 380, height: 560)
        let frame = DetailCardPresenter.frame(besides: middle, screen: narrow)
        XCTAssertEqual(frame.minX, narrow.minX)
    }

    /// r3 c5e8: keys sent over plain http to another machine get a warning.
    func testPlainHTTPKeysAreWarnedAbout() {
        func group(_ url: String, headers: [String]) -> ServerGroup {
            let source = GroupSource(configID: "c", label: "Cursor", agent: "Cursor", path: "", transport: .http,
                                     target: url, envKeys: [], headerKeys: headers, state: .healthy, failureReason: nil)
            return ServerGroup(name: "s", state: .healthy, sourceLabels: ["Cursor"], tools: [], issues: [],
                               variantCount: 1, sources: [source])
        }
        XCTAssertNotNil(CardText.plainHTTPWarning(for: group("http://10.0.0.5:8080/mcp", headers: ["Authorization"])))
        XCTAssertNil(CardText.plainHTTPWarning(for: group("http://127.0.0.1:8080/mcp", headers: ["Authorization"])))
        XCTAssertNil(CardText.plainHTTPWarning(for: group("https://x.test/mcp", headers: ["Authorization"])))
        // Review 2026-10-30 (7458): a key in the URL, as the card sees it: masked.
        XCTAssertNotNil(CardText.plainHTTPWarning(for: group(SecretMask.url("http://10.0.0.5/mcp?token=abc123"), headers: [])))
        XCTAssertNotNil(CardText.plainHTTPWarning(for: group(SecretMask.url("http://me:pa55word@10.0.0.5/mcp"), headers: [])))
        XCTAssertNil(CardText.plainHTTPWarning(for: group("http://10.0.0.5/mcp", headers: [])))
        XCTAssertNil(CardText.plainHTTPWarning(for: group(SecretMask.url("http://127.0.0.1/mcp?token=abc123"), headers: [])))
        XCTAssertNil(CardText.plainHTTPWarning(for: group(SecretMask.url("https://x.test/mcp?token=abc123"), headers: [])))
        XCTAssertNil(CardText.plainHTTPWarning(for: group("http://10.0.0.5:8080/mcp", headers: [])))
    }

    // MARK: Tools with switches and counts (Part 2)

    private func tool(_ name: String) -> MCPToolInfo { MCPToolInfo(name: name, description: "") }

    func testToolSectionsSortByCallsFoldTheUnusedAndTheHidden() {
        let tools = ["a", "b", "c", "d", "e"].map(tool)
        let usage: [String: ToolUsage] = [
            "a": ToolUsage(calls: 2, lastDay: 100), "b": ToolUsage(calls: 9, lastDay: 101),
            "c": ToolUsage(calls: 0, lastDay: 50),
        ]
        let hidden: [String: Set<String>] = ["code": ["e", "a"], "codex": ["e"]]
        let s = CardText.toolSections(tools: tools, usage: usage, hidden: hidden, labels: ["code": "Code", "codex": "Codex"])
        XCTAssertEqual(s.used.map(\.tool.name), ["b", "a"], "most calls first")
        XCTAssertEqual(s.used.last?.hiddenIn, ["Claude Code"], "hidden in only some agents: stays, with a note")
        XCTAssertEqual(s.unused.map(\.tool.name), ["c", "d"])
        XCTAssertEqual(s.unused.first?.lastDay, 50, "a call before the window still says when")
        XCTAssertEqual(s.hidden.map(\.tool.name), ["e"], "hidden in every agent that can hide tools")
    }

    func testWithoutCountsEveryToolStaysInTheServersOrder() {
        let s = CardText.toolSections(tools: ["z", "a"].map(tool), usage: nil, hidden: [:], labels: [:])
        XCTAssertEqual(s.used.map(\.tool.name), ["z", "a"])
        XCTAssertTrue(s.unused.isEmpty, "no counts: never a fake 'not used'")
        XCTAssertNil(s.used.first?.calls)
    }

    func testToolWordsAndLastUse() {
        XCTAssertEqual(CardText.unusedTitle(window: .thirtyDays), "Not used in 30 days")
        XCTAssertEqual(CardText.unusedTitle(window: .allTime), "Never used")
        XCTAssertEqual(CardText.callsWindowTitle(window: .sevenDays), "calls in 7 days")
        XCTAssertNil(CardText.callsWindowTitle(window: .off))
        let now = ISO8601DateFormatter().date(from: "2026-11-10T12:00:00Z")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let today = UsageStore.dayIndex(for: now, calendar: calendar)
        XCTAssertEqual(CardText.lastUsed(today, now: now, calendar: calendar), "today")
        XCTAssertEqual(CardText.lastUsed(today - 1, now: now, calendar: calendar), "yesterday")
        XCTAssertEqual(CardText.lastUsed(today - 3, now: now, calendar: calendar), "3 days ago")
        XCTAssertEqual(CardText.lastUsed(today - 8, now: now, calendar: calendar), "2 Nov")
        XCTAssertNil(CardText.lastUsed(nil))
        XCTAssertEqual(CardText.toolNote(canHide: true, hiddenHere: 2, anyHidden: true, toolCount: 9), "2 tools hidden")
        XCTAssertNil(CardText.toolNote(canHide: true, hiddenHere: 0, anyHidden: true, toolCount: 9))
        XCTAssertEqual(CardText.toolNote(canHide: false, hiddenHere: 0, anyHidden: true, toolCount: 9),
                       "Sees all 9 tools: can't hide single tools")
        XCTAssertNil(CardText.toolNote(canHide: false, hiddenHere: 0, anyHidden: false, toolCount: 9), "nothing hidden: no note")
    }

    func testUntickedAgentsAreLeftOutOfTheWrite() {
        let change = { (path: String) in
            SwitchChange(agents: [path], path: path, before: "", after: "x", what: "", when: "", diff: [])
        }
        let plan = SwitchPlan(server: "s", turnOn: false, changes: [change("a"), change("b")], skipped: [], problems: [],
                              tools: ToolEdit(hide: ["t"], show: []))
        XCTAssertEqual(PanelState.ticked(plan, unticked: ["a"]).changes.map(\.path), ["b"])
        XCTAssertEqual(plan.title, "Hide t in s?")
        let serverPlan = SwitchPlan(server: "s", turnOn: false, changes: [change("a")], skipped: [], problems: [])
        XCTAssertEqual(PanelState.ticked(serverPlan, unticked: ["a"]).changes.count, 1, "the server switch has no ticks")
    }


    // MARK: - The card's numbers (1.19, reworked 22 Dec 2026)

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func day(_ iso: String) -> (date: Date, index: Int) {
        let date = ISO8601DateFormatter().date(from: iso + "T12:00:00Z")!
        return (date, UsageStore.dayIndex(for: date, calendar: utc))
    }

    func testTheCornerSaysTheCallsInTheWindow() {
        let now = day("2026-12-12"), first = day("2026-06-18").index
        func corner(_ calls: Int?, _ window: UsageWindow, tools: Int = 0) -> TopNumber? {
            CardText.cornerNumber(calls: calls, window: window, firstDay: first, tools: tools, now: now.date, calendar: utc)
        }
        XCTAssertEqual(corner(1_312, .thirtyDays)?.value, "1,312")
        XCTAssertEqual(corner(1_312, .thirtyDays)?.label, "calls in 30 days")
        XCTAssertEqual(corner(0, .thirtyDays)?.value, "0", "a real 0 is an answer")
        XCTAssertEqual(corner(1_204, .allTime)?.label, "calls since 18 Jun", "the record starts with the agents' history, and says so")
        XCTAssertEqual(corner(nil, .thirtyDays, tools: 21)?.label, "tools", "agents that keep no record: never a made-up 0")
        XCTAssertEqual(corner(5, .off, tools: 1)?.label, "tool", "Usage off")
        XCTAssertNil(corner(nil, .thirtyDays))
    }

    private func facts(calls: Int?, inWindow: Int?, window: UsageWindow = .thirtyDays, first: String?, size: Int? = nil,
                       saved: ToolWatch.Saved = ToolWatch.Saved(), slow: Double? = nil) -> [String] {
        CardText.facts(calls: calls, inWindow: inWindow, window: window, firstDay: first.map { day($0).index }, size: size,
                       saved: saved, slowStart: slow, now: day("2026-12-12").date, calendar: utc).map { "\($0.label): \($0.value)" }
    }

    func testTheFactsSayOnlyWhatTheCornerDoesNot() {
        XCTAssertEqual(facts(calls: 1_204, inWindow: 312, first: "2026-06-18"), ["Calls in total: 1,204"])
        XCTAssertEqual(facts(calls: 3, inWindow: 1, first: "2025-11-02"), ["Calls in total: 3"])
        XCTAssertEqual(facts(calls: 40, inWindow: 40, first: "2026-12-01"), [], "a young record: the corner said it")
        XCTAssertEqual(facts(calls: 0, inWindow: 0, first: "2026-10-18"), [], "a 0 never gets a date (review 12 Dec, A1)")
        XCTAssertEqual(facts(calls: 7, inWindow: 2, first: nil), ["Calls in total: 7"])
        XCTAssertEqual(facts(calls: 9, inWindow: 9, window: .allTime, first: "2026-06-18"), [])
        XCTAssertEqual(facts(calls: nil, inWindow: nil, window: .off, first: nil), [])
    }

    /// Since when the total counts is on hover (22 Dec 2026).
    func testTheTotalSaysSinceWhenOnHover() {
        func help(_ first: String?) -> String? {
            CardText.facts(calls: 9, inWindow: 1, window: .thirtyDays, firstDay: first.map { day($0).index }, size: nil,
                           saved: ToolWatch.Saved(), now: day("2026-12-12").date, calendar: utc).first?.help
        }
        XCTAssertEqual(help("2026-06-18"), "Since 18 Jun. " + CardText.callsHelp)
        XCTAssertEqual(help("2025-11-02"), "Since 2 Nov 2025. " + CardText.callsHelp, "another year is named")
        XCTAssertEqual(help(nil), CardText.callsHelp)
    }

    func testTheFactsSayTheSizeAndWhatIsSaved() {
        let saved = ToolWatch.Saved([MCPToolInfo(name: "a", description: "", size: 4_000), MCPToolInfo(name: "b", description: "", size: 4_800)])
        XCTAssertEqual(facts(calls: nil, inWindow: nil, first: nil, size: 4_230, saved: saved, slow: 19.6),
                       ["Size of its tool list: about 4.2k tokens", "Saved by 2 tools turned off: about 2.2k tokens",
                        "Slow to start: over 20 s"])
    }
}

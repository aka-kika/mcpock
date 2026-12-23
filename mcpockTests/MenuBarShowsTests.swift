import XCTest
@testable import mcpock

/// 1.21 (Kika's pick from the polish mock, 18 Dec): a setting for what the
/// menu bar item shows beside the icon, with a sample of it in Settings.
@MainActor
final class MenuBarShowsTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suite = "mcpock.tests.menubarshows.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.retireSuite(named: suite)
        super.tearDown()
    }

    private func group(_ name: String, _ state: HealthState, reason: String? = nil) -> ServerGroup {
        ServerGroup(name: name, state: state, sourceLabels: ["Code"], tools: [],
                    issues: reason.map { [ServerIssue(label: "Code", reason: $0, command: "x")] } ?? [],
                    variantCount: 1)
    }

    private var six: [ServerGroup] {
        [group("a", .healthy), group("b", .healthy), group("c", .healthy), group("d", .healthy),
         group("e", .broken, reason: "Spawn error: Command not found: e-mcp"),
         group("f", .degraded, reason: "Timed out after 15s")]
    }

    /// 22 Dec 2026 (Kika, on the map's mock): the number is the default now.
    func testTheNumberIsTheDefaultAndTheIconAloneShowsNone() {
        XCTAssertEqual(MenuBarShows.default, .needsYou)
        XCTAssertEqual(AppPreferences.loadMenuBarShows(from: defaults), .needsYou)
        XCTAssertNil(MenuBarShows.icon.text(for: six))
        XCTAssertEqual(MenuBarShows.icon.spoken(for: six), "")
    }

    func testNeedsYouShowsANumberOnlyWhenSomethingNeedsHer() {
        XCTAssertEqual(MenuBarShows.needsYou.text(for: six), "2")
        XCTAssertEqual(MenuBarShows.needsYou.spoken(for: six), ", 2 need you")
        // A connector that needs her is said as it is drawn (review 22 Dec 2026).
        XCTAssertEqual(MenuBarShows.needsYou.spoken(for: six, others: 1), ", 3 need you")
        XCTAssertNil(MenuBarShows.needsYou.text(for: [group("a", .healthy)]), "all fine: the icon alone")
        XCTAssertEqual(MenuBarShows.needsYou.spoken(for: [group("e", .broken, reason: "x")]), ", 1 needs you")
    }

    func testFineShowsFineOfAllInUseAlways() {
        XCTAssertEqual(MenuBarShows.fine.text(for: six), "4/6")
        XCTAssertEqual(MenuBarShows.fine.spoken(for: six), ", 4 of 6 fine")
        XCTAssertEqual(MenuBarShows.fine.text(for: [group("a", .healthy)]), "1/1", "shown when all is fine too")
        XCTAssertNil(MenuBarShows.fine.text(for: []), "no servers, no number")
    }

    /// Review 23 Dec 2026: servers nobody checked were counted as fine.
    func testFineCountsOnlyServersThatAnswered() {
        let unchecked = [group("p", .paused), group("m", .selfManaged), group("w", .needsApp), group("o", .off)]
        XCTAssertEqual(MenuBarShows.fine.text(for: six + unchecked), "4/6", "on neither side")
        XCTAssertNil(MenuBarShows.fine.text(for: unchecked), "nothing checked, no number")
        XCTAssertEqual(MenuBarShows.fine.text(for: [group("a", .healthy), group("u", .unknown)]), "1/2", "still checking")
        XCTAssertNil(MenuBarShows.fine.text(for: [group("u", .unknown)]), "right after launch: the icon alone")
    }

    func testTheSampleIsTwoOfSixNeedingHer() {
        XCTAssertNil(MenuBarShows.icon.sampleText)
        XCTAssertEqual(MenuBarShows.needsYou.sampleText, MenuBarShows.needsYou.text(for: six))
        XCTAssertEqual(MenuBarShows.fine.sampleText, MenuBarShows.fine.text(for: six))
    }

    func testTheMonitorFollowsTheSavedPick() {
        let monitor = HealthMonitor(defaults: defaults)
        XCTAssertEqual(monitor.menuBarShows, .needsYou)
        defaults.set(MenuBarShows.fine.rawValue, forKey: AppPreferences.menuBarShowsKey)
        monitor.menuBarShowsChanged()
        XCTAssertEqual(monitor.menuBarShows, .fine)
        XCTAssertNil(monitor.menuBarText, "no servers yet")
        XCTAssertEqual(HealthMonitor(defaults: defaults).menuBarShows, .fine, "kept after a restart")
        defaults.set("nonsense", forKey: AppPreferences.menuBarShowsKey)
        XCTAssertEqual(AppPreferences.loadMenuBarShows(from: defaults), .needsYou)
    }

    /// The map's Needs you counts a connector too: so does the number.
    func testTheNumberCountsWhatElseNeedsHer() {
        XCTAssertEqual(MenuBarShows.needsYou.text(for: six, others: 1), "3")
        XCTAssertEqual(MenuBarShows.needsYou.text(for: [group("a", .healthy)], others: 1), "1")
    }

    /// The number is part of the one image the menu bar keeps: wider than the
    /// icon alone, never a template (a template would lose the badge's colour).
    func testTheNumberMakesTheImageWider() {
        let plain = StatusIconView.image(for: .none)
        let numbered = StatusIconView.image(for: .none, text: "4/6")
        XCTAssertTrue(plain.isTemplate)
        XCTAssertFalse(numbered.isTemplate)
        XCTAssertGreaterThan(numbered.size.width, StatusIconView.glyphSize.width + 10)
        XCTAssertEqual(numbered.size.height, StatusIconView.canvas.height)
        XCTAssertNotNil(numbered.cgImage(forProposedRect: nil, context: nil, hints: nil), "it draws")

        let badged = StatusIconView.image(for: .ring, text: "2")
        XCTAssertGreaterThan(badged.size.width, StatusIconView.canvas.width, "the number stands after the badge")
        XCTAssertEqual(StatusIconView.image(for: .ring, text: "").size, StatusIconView.canvas, "no text, no room")
    }
}

import XCTest
@testable import mcpock

/// Panel state that must behave without a window: the arrow keys along the
/// one list, the search field, and Hide with its 5 s Undo and its way back. Each test uses its own
/// defaults suite (the test host is the app; `.standard` is the real prefs).
@MainActor
final class PanelStateTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suite = "mcpock.tests.panelstate.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.retireSuite(named: suite)
        super.tearDown()
    }

    private func makeState() -> PanelState {
        PanelState(monitor: HealthMonitor(defaults: defaults), defaults: defaults)
    }

    func testArrowKeysStepAndStopAtTheEnds() {
        let names = ["a", "b", "c"]
        XCTAssertEqual(PanelState.nextSelection(in: names, from: "a", by: 1), "b")
        XCTAssertEqual(PanelState.nextSelection(in: names, from: "c", by: 1), "c", "no wrap past the end")
        XCTAssertEqual(PanelState.nextSelection(in: names, from: "a", by: -1), "a", "no wrap past the top")
        XCTAssertEqual(PanelState.nextSelection(in: names, from: "b", by: -1), "a")
    }

    func testArrowKeysStartAtTheFirstRow() {
        XCTAssertEqual(PanelState.nextSelection(in: ["a", "b"], from: nil, by: 1), "a")
        XCTAssertEqual(PanelState.nextSelection(in: ["a", "b"], from: "gone", by: -1), "a",
                       "a selection that left the list restarts at the top")
        XCTAssertNil(PanelState.nextSelection(in: [String](), from: nil, by: 1))
    }

    // MARK: - Search

    func testSearchIsClosedByDefaultAndTogglesFromTheMagnifier() {
        let state = makeState()
        XCTAssertFalse(state.isSearchOpen)
        let request = state.searchFocusRequest
        state.toggleSearch()
        XCTAssertTrue(state.isSearchOpen)
        XCTAssertGreaterThan(state.searchFocusRequest, request, "opening asks the field for focus")
        state.query = "reed"
        state.toggleSearch()
        XCTAssertFalse(state.isSearchOpen)
        XCTAssertEqual(state.query, "", "closing clears, so a closed field never filters the list")
    }

    func testClosingThePanelClosesAndClearsTheSearch() {
        let state = makeState()
        state.panelOpened()
        state.openSearch()
        state.query = "waypoint"
        state.panelClosed()
        XCTAssertFalse(state.isSearchOpen)
        XCTAssertEqual(state.query, "")
    }

    func testRowClickOpensThenClosesTheCard() {
        let state = makeState()
        state.rowClicked("reed-md")
        XCTAssertEqual(state.selectedName, "reed-md")
        XCTAssertTrue(state.isCardOpen)
        state.rowClicked("reed-md")
        XCTAssertFalse(state.isCardOpen, "clicking the selected row again closes its card")
        XCTAssertEqual(state.selectedName, "reed-md", "…and keeps it selected")
        state.rowClicked("waypoint")
        XCTAssertEqual(state.selectedName, "waypoint")
        XCTAssertTrue(state.isCardOpen)
    }

    /// Closed and opened again, a card starts with its folds closed; walking
    /// from one server to the next is no new opening (22 Dec 2026).
    func testEachOpeningOfTheCardIsCounted() {
        let state = makeState()
        XCTAssertEqual(state.cardOpenings, 0)
        state.rowClicked("reed-md")
        XCTAssertEqual(state.cardOpenings, 1)
        state.rowClicked("waypoint")
        XCTAssertEqual(state.cardOpenings, 1)
        state.closeCard()
        state.rowClicked("waypoint")
        XCTAssertEqual(state.cardOpenings, 2)
    }

    /// The sort is kept, and it orders the list the arrow keys walk.
    func testTheListsSortIsKept() {
        let state = makeState()
        XCTAssertEqual(state.listSort, .name)
        let defaults = UserDefaults(suiteName: "mcpock.sort.\(UUID().uuidString)")!
        AppPreferences.saveListSort(.calls, to: defaults)
        XCTAssertEqual(AppPreferences.loadListSort(from: defaults), .calls)
        defaults.set("something else", forKey: AppPreferences.listSortKey)
        XCTAssertEqual(AppPreferences.loadListSort(from: defaults), .name)
    }

    func testHideOffersUndoAndUndoBringsItBack() {
        let state = makeState()
        state.rowClicked("reed-md")
        state.hide("reed-md")
        XCTAssertTrue(state.monitor.isHidden("reed-md"))
        XCTAssertEqual(state.undoHideName, "reed-md")
        XCTAssertNil(state.selectedName, "a hidden row can't stay selected")
        XCTAssertFalse(state.isCardOpen)

        state.undoHide()
        XCTAssertFalse(state.monitor.isHidden("reed-md"))
        XCTAssertNil(state.undoHideName)
    }

    func testUndoOfferExpires() async throws {
        let state = makeState()
        state.hide("reed-md")
        XCTAssertNotNil(state.undoHideName)
        try await Task.sleep(for: .seconds(PanelState.undoSeconds + 0.5))
        XCTAssertNil(state.undoHideName, "Undo is only on offer for a few seconds")
        XCTAssertTrue(state.monitor.isHidden("reed-md"), "…and expiring never unhides")
    }

    /// r3 ad7a: the welcome line shows once, on a Mac where mcpock never ran.
    func testWelcomeOnlyOnAFirstInstall() {
        XCTAssertTrue(PanelState.shouldWelcome(defaults: defaults, ranBefore: false))
        XCTAssertFalse(PanelState.shouldWelcome(defaults: defaults, ranBefore: true), "an update never sees it")
        defaults.set(true, forKey: PanelState.welcomeShownKey)
        XCTAssertFalse(PanelState.shouldWelcome(defaults: defaults, ranBefore: false), "only once")
    }

    /// r3 3da1: the usage note shows once, until OK or Turn Off, and never
    /// while Usage is off. Turn Off sets Usage to Off.
    func testUsageNoteOnceAndTurnOff() {
        XCTAssertFalse(PanelState.shouldShowUsageNote(defaults: defaults), "a new install starts off: nothing to say")
        AppPreferences.saveUsageWindow(.thirtyDays, to: defaults)
        XCTAssertTrue(PanelState.shouldShowUsageNote(defaults: defaults))
        let state = makeState()
        state.showsUsageNote = true
        state.dismissUsageNote(turnOff: false)
        XCTAssertFalse(state.showsUsageNote)
        XCTAssertFalse(PanelState.shouldShowUsageNote(defaults: defaults), "only once")
        XCTAssertEqual(AppPreferences.loadUsageWindow(from: defaults), .thirtyDays, "OK keeps Usage on")

        defaults.removeObject(forKey: PanelState.usageNoteShownKey)
        state.dismissUsageNote(turnOff: true)
        XCTAssertEqual(AppPreferences.loadUsageWindow(from: defaults), .off)
        defaults.removeObject(forKey: PanelState.usageNoteShownKey)
        XCTAssertFalse(PanelState.shouldShowUsageNote(defaults: defaults), "nothing to say while Usage is off")
    }

    /// r3 40f5: Undo after hiding a pinned server pins it again.
    func testUndoHideKeepsThePin() {
        let state = makeState()
        state.monitor.setPinned(true, name: "waypoint")
        state.hide("waypoint")
        XCTAssertFalse(state.monitor.isPinned("waypoint"), "hiding unpins")
        state.undoHide()
        XCTAssertTrue(state.monitor.isPinned("waypoint"))
        XCTAssertFalse(state.monitor.isHidden("waypoint"))
    }

    // MARK: - The one list (22 Dec 2026)

    private nonisolated static func config(_ name: String) -> ServerConfig {
        ServerConfig(id: "Code:\(name)", name: name, source: .code, projectPath: nil, transport: .stdio,
                     command: "\(name)-mcp", args: [], env: [:], url: nil, headers: [:])
    }

    /// A panel over three servers, "broken" not answering.
    private func listedState() async -> PanelState {
        let monitor = HealthMonitor(defaults: defaults)
        monitor.discover = { ["alpha", "broken", "zeta"].map { Self.config($0) } }   // never scans this Mac
        monitor.probe = { config, _ in
            config.name == "broken" ? ProbeResult(state: .broken, failureReason: "Could not start", tools: [])
                : ProbeResult(state: .healthy, failureReason: nil, tools: [MCPToolInfo(name: "\(config.name)_tool", description: "")])
        }
        await monitor.refreshAll()
        return PanelState(monitor: monitor, defaults: defaults)
    }

    /// The keys walk the list as it is drawn: what needs her first, then the rest by name.
    func testTheKeysFollowTheListsOrder() async {
        let state = await listedState()
        XCTAssertEqual(state.listIDs, ["s:broken", "s:alpha", "s:zeta"])
        state.moveSelection(by: 1)
        XCTAssertEqual(state.selectedName, "broken", "the first key lands on the first row")
        XCTAssertTrue(state.isCardOpen, "the open card is the selection")
        state.moveSelection(by: 1)
        XCTAssertEqual(state.selectedName, "alpha")
        state.moveSelection(by: 1)
        state.moveSelection(by: 1)
        XCTAssertEqual(state.selectedName, "zeta", "no wrap past the end")
    }

    /// A search keeps the open card while its row still matches, and closes
    /// it when the row leaves the list (it closed on every letter before).
    func testASearchClosesTheCardOnlyWhenItsRowLeaves() async {
        let state = await listedState()
        state.show(square: "s:alpha")
        state.query = "al"
        XCTAssertTrue(state.isCardOpen, "alpha still matches")
        XCTAssertEqual(state.listIDs, ["s:alpha"])
        state.query = "alpha_tool"
        XCTAssertTrue(state.isCardOpen, "a tool's name matches too")
        state.query = "zeta"
        XCTAssertFalse(state.isCardOpen, "the row left: its card goes")
    }

    /// A hidden server comes back from its right-click menu, any time.
    func testAHiddenServerCanBeShownAgain() async {
        let state = await listedState()
        state.hide("zeta")
        XCTAssertFalse(state.listIDs.contains("s:zeta"))
        state.showsHidden = true
        XCTAssertEqual(state.listIDs.last, "s:zeta", "the Hidden fold, open, is at the end")
        state.unhide("zeta")
        XCTAssertFalse(state.monitor.isHidden("zeta"))
        XCTAssertNil(state.undoHideName, "nothing left to undo")
        XCTAssertTrue(state.listIDs.contains("s:zeta"))
    }

    /// Shown again, a server is drawn as before: not dimmed, not "Off".
    func testAServerShownAgainIsNotOff() async {
        let state = await listedState()
        state.hide("zeta")
        state.unhide("zeta")
        let order = PanelEntry.order(state.mapModel, groups: state.groupsByName, pinned: state.monitor.isPinned)
        let zeta = (order.rest + order.off).first { $0.name == "zeta" }
        XCTAssertEqual(zeta?.isOff, false)
        XCTAssertEqual(state.groupsByName["zeta"]?.isOffEverywhere, false)
    }

    /// A search finds a hidden server too, by its tools as well as its name.
    func testASearchFindsAHiddenServer() async {
        let state = await listedState()
        state.hide("zeta")
        state.query = "zeta_tool"
        XCTAssertEqual(state.listIDs, ["s:zeta"])
    }

    /// The card's tools search takes what she types through the panel
    /// (review 22 Dec 2026: the card never takes the keyboard). Arrows,
    /// Return and Tab stay keys, never text.
    func testOnlyPrintableKeysTypeIntoTheCardsSearch() {
        XCTAssertEqual(PanelState.typedText("p"), "p")
        XCTAssertEqual(PanelState.typedText("P"), "P")
        XCTAssertNil(PanelState.typedText("\u{F700}"), "an arrow key")
        XCTAssertNil(PanelState.typedText("\r"))
        XCTAssertNil(PanelState.typedText("\t"))
        XCTAssertNil(PanelState.typedText(""))
    }

    /// Esc closes the card's search first, then the card.
    func testEscClosesTheCardsSearchBeforeTheCard() async {
        let state = await listedState()
        state.show(square: "s:alpha")
        state.toggleCardToolSearch()
        state.cardToolQuery = "alp"
        XCTAssertTrue(state.handleEscape())
        XCTAssertFalse(state.cardToolSearchOpen)
        XCTAssertEqual(state.cardToolQuery, "")
        XCTAssertTrue(state.isCardOpen, "the card stays")
        XCTAssertTrue(state.handleEscape())
        XCTAssertFalse(state.isCardOpen)
    }

    /// A search finds an agent's servers by the name the panel shows.
    func testASearchFindsServersByTheAgentsName() async {
        let state = await listedState()
        state.query = "Claude Code"
        XCTAssertEqual(Set(state.listIDs), ["s:alpha", "s:broken", "s:zeta"], "all three are in Claude Code (label Code)")
    }
}

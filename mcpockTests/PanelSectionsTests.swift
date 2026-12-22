import XCTest
@testable import mcpock

/// What needs her, and what a search matches (the list's order is in
/// `PanelListTests`). The search cases are carried over from the old
/// `ServerFilterTests`, now matching tool names as well.
final class PanelSectionsTests: XCTestCase {
    private func group(
        _ name: String,
        _ state: HealthState = .healthy,
        sources: [String] = ["Code"],
        tools: [String] = [],
        differs: [String] = []
    ) -> ServerGroup {
        ServerGroup(
            name: name,
            state: state,
            sourceLabels: sources,
            tools: tools.map { MCPToolInfo(name: $0, description: "") },
            issues: [],
            variantCount: sources.count,
            differs: differs.map { DiffNote(label: $0, target: "x") }
        )
    }

    private func pinned(_ names: String...) -> Set<String> {
        Set(names.map(HealthMonitor.normalizedName))
    }

    // MARK: - Sort by calls (1.19)

    /// A server one agent signs in by itself (calm) while another agent's
    /// token was refused (hers to fix) needs her: the widgets and the status
    /// tool say "needs sign-in", and the panel left it out (review 12 Dec, A6).
    func testAMixedSignInRowNeedsYouLikeTheStatusSaysItDoes() {
        func degraded(_ reasons: [String]) -> ServerGroup {
            ServerGroup(name: "notion", state: .degraded, sourceLabels: ["Code", "Cursor"], tools: [],
                        issues: reasons.map { ServerIssue(label: "Code", reason: $0, command: "x") }, variantCount: 1)
        }
        let byAgentOnly = degraded([HealthMonitor.agentSignInPrefix + ": Cursor keeps the sign-in"])
        XCTAssertTrue(byAgentOnly.notCheckedHere)
        XCTAssertFalse(PanelSections.needsYou(byAgentOnly), "nothing of hers to fix: calm, as before")
        XCTAssertEqual(StatusSnapshot.statusWords(byAgentOnly), StatusSnapshot.notCheckedStatus)

        let mixed = degraded([HealthMonitor.agentSignInPrefix + ": Cursor keeps the sign-in", "Needs authentication (HTTP 401)"])
        XCTAssertTrue(mixed.notCheckedHere)
        XCTAssertTrue(mixed.needsSignIn)
        XCTAssertEqual(StatusSnapshot.statusWords(mixed), "needs sign-in")
        XCTAssertTrue(PanelSections.needsYou(mixed), "the panel counts what the widgets and the status tool count")
        XCTAssertEqual(PanelSections.needsYouRank(mixed), 1)
        // Second look (DeepSeek 4): the row and the next step speak of the
        // sign-in that is hers, not of the calm entry that comes first.
        XCTAssertEqual(ShortReason.line(for: mixed), ShortReason.line(for: degraded(["Needs authentication (HTTP 401)"])))
        XCTAssertNotEqual(ShortReason.line(for: mixed), ShortReason.line(for: byAgentOnly))
        XCTAssertEqual(NextStep.line(for: mixed), NextStep.line(for: degraded(["Needs authentication (HTTP 401)"])))
        XCTAssertNotEqual(NextStep.line(for: mixed), NextStep.line(for: byAgentOnly))
        // The calm row is as it was.
        XCTAssertEqual(ShortReason.line(for: byAgentOnly)?.hasPrefix("Signed in by"), true)
    }


    func testWorstNeedsYouRank() {
        XCTAssertNil(PanelSections.worstNeedsYouRank([group("ok"), group("p", .paused)]))
        XCTAssertEqual(PanelSections.worstNeedsYouRank([group("ok"), group("d", differs: ["Grok"])]), 2)
        XCTAssertEqual(PanelSections.worstNeedsYouRank([group("s", .degraded), group("b", .broken)]), 0)
    }

    func testFilterRawValuesAreStable() {
        // The panel remembers the attention toggle by raw value.
        XCTAssertEqual(PanelFilter.allCases.map(\.rawValue), ["all", "problems"])
    }

    // MARK: - Search (carried over from ServerFilterTests)

    private var sample: [ServerGroup] {
        [
            group("reed-md", sources: ["Code", "Claude Desktop", "Grok"], tools: ["note_get_active"]),
            group("wigolo", sources: ["Code"]),
            group("notes-vault", sources: ["Cursor", "Goose"], tools: ["search_notes"]),
        ]
    }

    private func search(_ query: String) -> [String] {
        sample.filter { PanelSections.matches($0, query: query) }.map(\.name)
    }

    func testEmptyQueryReturnsEverything() {
        XCTAssertEqual(search("").count, 3)
        XCTAssertEqual(search("   ").count, 3, "whitespace-only is still an empty query")
    }

    func testMatchesOnServerName() {
        XCTAssertEqual(search("reed"), ["reed-md"])
    }

    /// Typing an agent name should surface everything that agent declares.
    func testMatchesOnSourceLabel() {
        XCTAssertEqual(search("cursor"), ["notes-vault"])
        XCTAssertEqual(Set(search("Code")), ["reed-md", "wigolo"])
    }

    /// The v1.5 field says "Search servers or tools".
    func testMatchesOnToolName() {
        XCTAssertEqual(search("search_notes"), ["notes-vault"])
        XCTAssertEqual(search("get_active"), ["reed-md"])
    }

    func testMatchingIsCaseInsensitive() {
        XCTAssertEqual(search("WIGOLO"), ["wigolo"])
        XCTAssertEqual(search("wIgOlO"), ["wigolo"])
    }

    func testSubstringAnywhereMatches() {
        XCTAssertEqual(search("vault"), ["notes-vault"])
    }

}

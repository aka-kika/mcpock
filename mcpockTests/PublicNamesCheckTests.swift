import XCTest

/// `scripts/check-public-names.sh` (review 12 Dec, B8; second look): it finds
/// a listed name in a file's text and in a file's name, reads patterns, and
/// fails when it has no answer (no list off CI, no git, a broken pattern).
/// The real lists are not in this repo, so this runs the script with made-up
/// words and lists of its own.
final class PublicNamesCheckTests: XCTestCase {
    private var root: URL!
    /// The lists' folder: `names.txt` (case ignored) and `mcpock-cs.txt` (exact case).
    private var lists: URL!
    private var list: URL { lists.appendingPathComponent("names.txt") }
    private let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("scripts/check-public-names.sh").path

    override func setUpWithError() throws {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: script), "no source tree beside this build")
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("mcpock-names-\(UUID().uuidString)")
        root = base.appendingPathComponent("checkout")
        lists = base.appendingPathComponent("lists")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: lists, withIntermediateDirectories: true)
        XCTAssertEqual(run("/usr/bin/git", ["init", "-q", root.path]).status, 0)
        try """
        # a comment, then an empty line

        zorbleflux
        (^|[^[:alnum:]])quibbit([-_]mcp|\\.app|mcp)
        """.write(to: list, atomically: true, encoding: .utf8)
        try "(^|[^[:alnum:]_])Flimmer([^[:alnum:]_]|$)\n"
            .write(to: lists.appendingPathComponent("mcpock-cs.txt"), atomically: true, encoding: .utf8)
    }

    override func tearDown() {
        if let root { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
    }

    @discardableResult
    private func run(_ tool: String, _ arguments: [String], environment: [String: String]? = nil) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        if let environment { process.environment = environment }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, "\(error)") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// The script on `folder`, with only what it needs around it: `CI` is not
    /// inherited, so the answer is the same on GitHub and on a Mac.
    private func check(_ folder: URL? = nil, lists: URL?, ci: Bool = false) -> (status: Int32, output: String) {
        var environment = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory()]
        environment["PUBLIC_GATE_DIR"] = (lists ?? root.appendingPathComponent("no-such-folder")).path
        if ci { environment["CI"] = "true" }
        return run("/bin/bash", [script, (folder ?? root).path], environment: environment)
    }

    /// The check's answer for a checkout that holds exactly these files.
    private func check(files: [String: String]) throws -> (status: Int32, output: String) {
        for (name, text) in files {
            let url = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        XCTAssertEqual(run("/usr/bin/git", ["-C", root.path, "add", "-A"]).status, 0)
        defer {
            run("/usr/bin/git", ["-C", root.path, "rm", "-rqf", "--cached", "."])
            for name in files.keys { try? FileManager.default.removeItem(at: root.appendingPathComponent(name)) }
        }
        return check(lists: lists)
    }

    func testACleanCheckoutPasses() throws {
        let answer = try check(files: ["notes.md": "nothing private here\n"])
        XCTAssertEqual(answer.status, 0, answer.output)
    }

    func testAPlantedNameIsFoundInAnyCaseAndInsideALongerName() throws {
        for line in ["made with zorbleflux", "open Zorbleflux.app", "let myZorblefluxAgent = 1", "ZORBLEFLUX_HOME=/x"] {
            let answer = try check(files: ["fixture.txt": line + "\n"])
            XCTAssertEqual(answer.status, 1, "not found: \(line)\n\(answer.output)")
            XCTAssertTrue(answer.output.contains("fixture.txt:1:"), "it says where: \(answer.output)")
        }
    }

    /// A name that is also an ordinary word is listed by the forms a name
    /// takes; the plain word in a sentence passes.
    func testAPatternLineCatchesOnlyItsForms() throws {
        for line in ["server \"quibbit-mcp\"", "/Applications/Quibbit.app/Contents", "let quibbitMcp = 2"] {
            XCTAssertEqual(try check(files: ["fixture.txt": line + "\n"]).status, 1, "not found: \(line)")
        }
        let prose = try check(files: ["notes.md": "I do not quibbit the last check; quibbits, and vice quibbit.\n"])
        XCTAssertEqual(prose.status, 0, prose.output)
    }

    /// The exact-case list: the capitalised word is the app, the lower-case
    /// word is a word.
    func testAnExactCaseLineLetsTheLowerCaseWordPass() throws {
        for line in ["open session in Flimmer 4 min ago", "/Applications/Flimmer.app", "Modelled on Flimmer's About"] {
            let answer = try check(files: ["fixture.txt": line + "\n"])
            XCTAssertEqual(answer.status, 1, "not found: \(line)\n\(answer.output)")
            XCTAssertTrue(answer.output.contains("line 1 of mcpock-cs.txt"), answer.output)
        }
        let prose = try check(files: ["notes.md": "I do not flimmer; vice flimmer; didFlimmerNotification; Flimmering.\n"])
        XCTAssertEqual(prose.status, 0, prose.output)
    }

    func testAListedNameInAFileNameIsFound() throws {
        let answer = try check(files: ["docs/ZorblefluxNotes.md": "plain text\n"])
        XCTAssertEqual(answer.status, 1, answer.output)
        XCTAssertTrue(answer.output.contains("own name"), answer.output)
    }

    /// The list's own words are never printed: its line number is.
    func testTheAnswerDoesNotPrintTheList() throws {
        let answer = try check(files: ["Tests/fixture.swift": "let x = \"quibbit-mcp\"\n"])
        XCTAssertEqual(answer.status, 1)
        XCTAssertFalse(answer.output.contains("[[:alnum:]]"), answer.output)
        XCTAssertTrue(answer.output.contains("line 4 of names.txt"), answer.output)
    }

    /// No list: GitHub's CI has none and says so; anywhere else nothing was
    /// checked, and that is a failure.
    func testNoListPassesOnCIOnlyAndSaysSo() throws {
        try "nothing private\n".write(to: root.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        let onCI = check(lists: nil, ci: true)
        XCTAssertEqual(onCI.status, 0, onCI.output)
        XCTAssertTrue(onCI.output.contains("lists not here, skipped"), onCI.output)
        let onAMac = check(lists: nil)
        XCTAssertEqual(onAMac.status, 1, onAMac.output)
        XCTAssertTrue(onAMac.output.contains("missing"), onAMac.output)
    }

    func testAnEmptyListIsNoCleanAnswer() throws {
        try FileManager.default.removeItem(at: lists.appendingPathComponent("mcpock-cs.txt"))
        try "# only a comment\n\n".write(to: list, atomically: true, encoding: .utf8)
        XCTAssertEqual(try check(files: ["a.txt": "x\n"]).status, 1)
    }

    /// No git to ask (a tarball without `.git`): it fails, it does not pass on
    /// empty answers.
    func testItFailsWhenTheFolderIsNoCheckout() throws {
        let bare = root.deletingLastPathComponent().appendingPathComponent("no-git")
        try FileManager.default.createDirectory(at: bare, withIntermediateDirectories: true)
        try "zorbleflux\n".write(to: bare.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        let answer = check(bare, lists: lists)
        XCTAssertEqual(answer.status, 1, answer.output)
        XCTAssertTrue(answer.output.contains("not a git checkout"), answer.output)
    }

    /// A pattern git grep can't read: the search errors, and that fails too.
    func testItFailsWhenASearchItselfErrors() throws {
        try "zorbleflux(\n".write(to: list, atomically: true, encoding: .utf8)
        let answer = try check(files: ["a.txt": "nothing private\n"])
        XCTAssertEqual(answer.status, 1, answer.output)
        XCTAssertTrue(answer.output.contains("failed"), answer.output)
    }
}

import Foundation

/// Connect and Remove on Settings > Agents (Kika, 23 Dec 2026): puts mcpock's own
/// entry in one agent's file, or takes it out, only on her press. Nothing else in
/// the file changes: comments, order and the other servers stay as written.
///
/// The edits are text in, text out. Each result is read back and compared with
/// what was there (`verify`) before anything is written, and the writing is the
/// server switch's own (`SwitchWriter`): a backup first, then one step.
/// Claude Code keeps its file to itself, so it is asked with its own command.
enum AgentConnector {
    enum Problem: Error, Equatable {
        /// The file can't be read as text, or not in its own format.
        case unreadable(String)
        /// Written in a way mcpock can't change safely.
        case layout(String)
        /// The file changed between reading and writing.
        case changed(String)
        case notSaved(String)
        /// mcpock's helper is not where the entry would point.
        case noHelper
        case noClaude
        case claude(String)
        /// The old entry, which started nothing, is out and the new one is not in.
        case claudeTookOut(String)

        /// Under the agent's row.
        var text: String {
            let byHand = " Use Copy the Line and paste it in by hand."
            switch self {
            case .unreadable(let file): return "Nothing changed: mcpock can\u{2019}t read \(file).\(byHand)"
            case .layout(let file): return "Nothing changed: \(file) is written in a way mcpock won\u{2019}t touch.\(byHand)"
            case .changed(let file): return "Nothing changed: \(file) was just changed by something else. Try again."
            case .notSaved(let file): return "Nothing changed: \(file) could not be saved."
            case .noHelper: return "Nothing changed: the helper is missing from this copy of mcpock."
            case .noClaude: return "Nothing changed: Claude Code\u{2019}s command was not found on this Mac."
            case .claude(""): return "Nothing changed: Claude Code could not change its list."
            case .claude(let why): return "Nothing changed. Claude Code said: \(why)"
            case .claudeTookOut(let why):
                return "The old entry is out, but the new one is not in yet. Press Connect again."
                    + (why.isEmpty ? "" : " Claude Code said: \(why)")
            }
        }
    }

    private struct CannotEdit: Error {}
    private static let entry = AgentHost.entry

    // MARK: - The edits

    /// `text` with mcpock's entry in it; one that is there is replaced. nil
    /// (or an empty file) starts a new one.
    static func connected(_ text: String?, format: AgentHost.Format, setup: String, helper: String) -> String? {
        let old = text ?? ""
        let isEmpty = old.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let new: String?
        switch format {
        case .claudeCode: return nil
        case .json(let top, let style):
            new = isEmpty ? setup + "\n" : try? json(old, top: top, style: style, helper: helper)
        case .toml:
            new = isEmpty ? setup + "\n" : toml(old, adding: setup)
        case .yaml(let section, let style):
            new = isEmpty ? setup + "\n" : yaml(old, section: section, style: style, helper: helper)
        }
        guard let new, verify(before: old, after: new, format: format, helper: helper) else { return nil }
        return new
    }

    /// `text` without mcpock's entry.
    static func removed(_ text: String, format: AgentHost.Format) -> String? {
        let new: String?
        switch format {
        case .claudeCode: return nil
        case .json(let top, _):
            new = try? JSONSpanEditor.removeMember(in: text, objectPath: [top], key: entry).text
        case .toml:
            new = toml(text, adding: nil)
        case .yaml(let section, _):
            new = yamlRemoving(text, section: section)
        }
        guard let new, new != text, verify(before: text, after: new, format: format, helper: nil) else { return nil }
        return new
    }

    // MARK: JSON

    private static func json(_ text: String, top: String, style: AgentHost.JSONStyle, helper: String) throws -> String {
        guard let root = JSONSpanEditor.parse(text), root.members != nil else { throw CannotEdit() }
        let scalars = Array(text.unicodeScalars)
        let unit = JSONSpanEditor.indentUnit(scalars)
        /// The indent a new member of `object` gets; nil when the file is on one line.
        func indent(in object: JSONSpan) -> String? {
            if let last = object.members?.last { return JSONSpanEditor.lineIndent(scalars, at: last.keyStart) }
            return text.contains("\n") ? JSONSpanEditor.leadingWhitespace(scalars, ofLineAt: object.start) + unit : nil
        }
        guard let servers = root.member(top)?.value else {
            let outer = indent(in: root)
            let value = fields(style, helper: helper, indent: outer.map { $0 + unit }, unit: unit)
            let list = outer.map { "{\n\($0)\(unit)\"\(entry)\": \(value)\n\($0)}" } ?? "{\"\(entry)\": \(value)}"
            return try JSONSpanEditor.insertMember(in: text, objectPath: [], key: top, valueText: endings(list, like: text))
        }
        guard let members = servers.members else { throw CannotEdit() }
        // OpenCode's other shape keeps the servers one level deeper.
        if case .opencode = style, let nested = members.first(where: { $0.key == "servers" })?.value,
           nested.members != nil, nested.member("command") == nil, nested.member("url") == nil { throw CannotEdit() }
        let place = servers.member(entry).map { JSONSpanEditor.lineIndent(scalars, at: $0.keyStart) } ?? indent(in: servers)
        let value = endings(fields(style, helper: helper, indent: place, unit: unit), like: text)
        return try JSONSpanEditor.setMember(in: text, objectPath: [top], key: entry, valueText: value)
    }

    /// The entry's value, over several lines when `indent` (its own line's) is known.
    private static func fields(_ style: AgentHost.JSONStyle, helper: String, indent: String?, unit: String) -> String {
        let command = ConnectSnippets.jsonString(helper)
        let pairs: [String]
        switch style {
        case .standard: pairs = ["\"command\": \(command)", "\"args\": []"]
        case .vscode: pairs = ["\"type\": \"stdio\"", "\"command\": \(command)", "\"args\": []"]
        case .opencode: pairs = ["\"type\": \"local\"", "\"command\": [\(command)]", "\"enabled\": true"]
        }
        guard let indent else { return "{" + pairs.joined(separator: ", ") + "}" }
        return "{\n" + pairs.map { indent + unit + $0 }.joined(separator: ",\n") + "\n\(indent)}"
    }

    private static func endings(_ piece: String, like text: String) -> String {
        text.contains("\r\n") ? piece.replacingOccurrences(of: "\n", with: "\r\n") : piece
    }

    // MARK: TOML

    /// Every line of a TOML file that opens a table or sets a key outside an
    /// array, with the table it is in.
    private struct TOMLMap {
        var headers: [(line: Int, path: [String])] = []
        /// The last line of each table that says something, by its header.
        var lastLine: [Int: Int] = [:]
        /// mcpock is set in a way that is no table of its own (`mcpock = { … }`).
        var isInline = false
        /// The file ended inside an array or a long string.
        var isOpen = false
    }

    private static func tomlMap(_ lines: [String]) -> TOMLMap {
        var map = TOMLMap()
        var table: [String] = []
        var header: Int?
        var depth = 0
        var longQuote: String?
        for (index, raw) in lines.enumerated() {
            var bare = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            if index == 0, bare.hasPrefix("\u{FEFF}") { bare.unicodeScalars.removeFirst() }
            if let quote = longQuote {
                if let header { map.lastLine[header] = index }
                if bare.contains(quote) { longQuote = nil }
                continue
            }
            let line = MCPServersTOML.stripComment(bare)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if depth > 0 {
                depth += MCPServersTOML.bracketDepth(line)
                if let header { map.lastLine[header] = index }
                continue
            }
            guard !trimmed.isEmpty else { continue }
            if trimmed.hasPrefix("[") {
                let isList = trimmed.hasPrefix("[[")
                let inner = trimmed.drop { $0 == "[" }
                guard let close = inner.firstIndex(of: "]") else { map.isOpen = true; return map }
                table = MCPServersTOML.splitKey(String(inner[..<close])) + (isList ? ["[]"] : [])
                header = index
                map.headers.append((index, table))
                map.lastLine[index] = index
                continue
            }
            if let header { map.lastLine[header] = index }
            guard let equals = MCPServersTOML.firstUnquotedIndex(of: "=", in: line) else { continue }
            let key = table + MCPServersTOML.splitKey(line[..<equals].trimmingCharacters(in: .whitespaces))
            // `mcp_servers = {…}`, or mcpock set from the table over it.
            if table.count < 2, key == ["mcp_servers"] || Array(key.prefix(2)) == ["mcp_servers", entry] { map.isInline = true }
            let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("[") { depth = max(0, MCPServersTOML.bracketDepth(value)) }
            for quote in ["\"\"\"", "'''"] where value.hasPrefix(quote) && !value.dropFirst(3).contains(quote) { longQuote = quote }
        }
        map.isOpen = depth > 0 || longQuote != nil
        return map
    }

    private static func isOurs(_ path: [String]) -> Bool { Array(path.prefix(2)) == ["mcp_servers", entry] }

    /// Without mcpock's tables (its own and any under it), and with `block`
    /// at the end when there is one.
    private static func toml(_ text: String, adding block: String?) -> String? {
        var lines = text.components(separatedBy: "\n")
        let map = tomlMap(lines)
        guard !map.isInline, !map.isOpen else { return nil }
        for header in map.headers.reversed() where isOurs(header.path) {
            let end = (map.lastLine[header.line] ?? header.line) + 1
            lines.removeSubrange(header.line..<end)
            // The empty line that parted it from the table over it goes too.
            let isBlank = { (i: Int) in !lines.indices.contains(i) || lines[i].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if header.line > 0, isBlank(header.line - 1), isBlank(header.line), lines.indices.contains(header.line - 1) {
                lines.remove(at: header.line - 1)
            } else if header.line == 0, lines.count > 1, isBlank(0) {
                lines.removeFirst()
            }
        }
        guard let block else { return lines.joined(separator: "\n") }
        while let last = lines.last, last.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { lines.removeLast() }
        let ending = text.contains("\r\n") ? "\r" : ""
        // Its last line may have had no line end at all.
        if !ending.isEmpty, let last = lines.last, !last.hasSuffix("\r") { lines[lines.count - 1] = last + ending }
        if !lines.isEmpty { lines.append(ending) }
        lines += block.components(separatedBy: "\n").map { $0 + ending }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: YAML

    private struct YAMLPlace {
        let header: Int
        let end: Int
        /// How far in the entries sit; nil when there are none.
        let indent: Int?
        /// mcpock's own lines.
        let ours: Range<Int>?
    }

    private static func bare(_ line: String) -> String { line.hasSuffix("\r") ? String(line.dropLast()) : line }

    private static func hasContent(_ line: String) -> Bool {
        let trimmed = bare(line).trimmingCharacters(in: .whitespaces)
        return !trimmed.isEmpty && !trimmed.hasPrefix("#")
    }

    /// Where `section` is, or nil. Throws when it is not a plain block of entries.
    private static func yamlPlace(_ lines: [String], section: String) throws -> YAMLPlace? {
        guard let header = lines.firstIndex(where: { hasContent($0) && YAMLBlock.indent($0) == 0 && $0.hasPrefix(section + ":") }) else { return nil }
        let rest = YAMLSwitch.stripComment(String(bare(lines[header]).dropFirst(section.count + 1))).trimmingCharacters(in: .whitespaces)
        guard ["", "{}", "null", "~"].contains(rest) else { throw CannotEdit() }
        var end = header + 1
        while end < lines.count, !(hasContent(lines[end]) && YAMLBlock.indent(lines[end]) == 0) { end += 1 }
        // A list, or entries set in with tabs, on the section's own level.
        if end < lines.count {
            let next = lines[end]
            guard !next.hasPrefix("\t"), !next.hasPrefix("-") || next.hasPrefix("---") else { throw CannotEdit() }
        }
        let filled = (header + 1..<end).filter { hasContent(lines[$0]) }
        guard !filled.contains(where: { bare(lines[$0]).contains("\t") }) else { throw CannotEdit() }
        guard let first = filled.first else { return YAMLPlace(header: header, end: end, indent: nil, ours: nil) }
        // A value on the header's line and entries under it is no YAML.
        guard rest.isEmpty, !bare(lines[first]).trimmingCharacters(in: .whitespaces).hasPrefix("-") else { throw CannotEdit() }
        let indent = YAMLBlock.indent(lines[first])
        let name = filled.first { index in
            guard YAMLBlock.indent(lines[index]) == indent else { return false }
            let line = YAMLSwitch.stripComment(bare(lines[index])).trimmingCharacters(in: .whitespaces)
            return [entry, "\"\(entry)\"", "'\(entry)'"].contains { line == $0 + ":" || line.hasPrefix($0 + ": ") }
        }
        guard let name else { return YAMLPlace(header: header, end: end, indent: indent, ours: nil) }
        // Up to its last own line: a comment under it belongs to what follows.
        let last = filled.filter { $0 > name }.prefix { YAMLBlock.indent(lines[$0]) > indent }.last ?? name
        return YAMLPlace(header: header, end: end, indent: indent, ours: name..<(last + 1))
    }

    private static func yaml(_ text: String, section: String, style: AgentHost.YAMLStyle, helper: String) -> String? {
        var lines = text.components(separatedBy: "\n")
        let ending = text.contains("\r\n") ? "\r" : ""
        guard let place = try? yamlPlace(lines, section: section) else {
            // Not there; or there, and not to be touched.
            guard !lines.contains(where: { $0.hasPrefix(section + ":") }) else { return nil }
            while let last = lines.last, last.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { lines.removeLast() }
            if !ending.isEmpty, let last = lines.last, !last.hasSuffix("\r") { lines[lines.count - 1] = last + ending }
            lines += ([section + ":"] + yamlLines(style, helper: helper, indent: 2)).map { $0 + ending }
            return lines.joined(separator: "\n") + "\n"
        }
        if let ours = place.ours { lines.removeSubrange(ours) }
        // "extensions: {}" opens up.
        if place.indent == nil { lines[place.header] = yamlHeader(lines[place.header], section: section, value: "") }
        lines.insert(contentsOf: yamlLines(style, helper: helper, indent: place.indent ?? 2).map { $0 + ending }, at: place.header + 1)
        // A file that ended on its header had no line end.
        if place.header + 1 + yamlLines(style, helper: helper, indent: 2).count == lines.count { lines.append("") }
        return lines.joined(separator: "\n")
    }

    private static func yamlLines(_ style: AgentHost.YAMLStyle, helper: String, indent: Int) -> [String] {
        let format: ConnectSnippets.Format = { if case .goose = style { return .gooseYAML } else { return .hermesYAML } }()
        let own = String(repeating: " ", count: indent)
        // The line to paste, without its section and its own two spaces.
        return ConnectSnippets.snippet(format, path: helper).components(separatedBy: "\n").dropFirst().map { line in
            let deeper = YAMLBlock.indent(line) > 2
            return own + (deeper ? own : "") + line.trimmingCharacters(in: .whitespaces)
        }
    }

    private static func yamlRemoving(_ text: String, section: String) -> String? {
        var lines = text.components(separatedBy: "\n")
        guard let place = try? yamlPlace(lines, section: section), let ours = place.ours else { return nil }
        lines.removeSubrange(ours)
        // The last one out leaves an empty list, not an empty value.
        let isEmpty = !(place.header + 1..<place.end - ours.count).contains { hasContent(lines[$0]) }
        if isEmpty { lines[place.header] = yamlHeader(lines[place.header], section: section, value: " {}") }
        return lines.joined(separator: "\n")
    }

    /// The section's own line with another value, its comment and line end kept.
    private static func yamlHeader(_ line: String, section: String, value: String) -> String {
        let comment = bare(line).dropFirst(YAMLSwitch.stripComment(bare(line)).count)
        return section + ":" + value + (comment.isEmpty ? "" : " " + comment) + (line.hasSuffix("\r") ? "\r" : "")
    }

    // MARK: - The check

    /// True when `after` is `before` with only mcpock's entry different: there
    /// and starting `helper`, or gone when `helper` is nil.
    static func verify(before: String, after: String, format: AgentHost.Format, helper: String?) -> Bool {
        let isNew = before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        switch format {
        case .claudeCode:
            return false
        case .json(let top, _):
            guard var old = isNew ? [:] : ServerSwitch.jsonObject(before) as? [String: Any],
                  var new = ServerSwitch.jsonObject(after) as? [String: Any] else { return false }
            var oldServers = old[top] as? [String: Any] ?? [:]
            guard var newServers = new[top] as? [String: Any] else { return false }
            let ours = newServers.removeValue(forKey: entry) as? [String: Any]
            oldServers[entry] = nil
            old[top] = oldServers
            new[top] = newServers
            let command = ours?["command"] as? String ?? (ours?["command"] as? [String])?.first
            return command == helper && NSDictionary(dictionary: old).isEqual(to: new)
        case .toml:
            func others(_ text: String) -> [String] {
                let lines = text.components(separatedBy: "\n").map(bare)
                var ours = Set<Int>()
                let map = tomlMap(lines)
                for header in map.headers where isOurs(header.path) { ours.formUnion(header.line...(map.lastLine[header.line] ?? header.line)) }
                return lines.indices.filter { !ours.contains($0) && !lines[$0].trimmingCharacters(in: .whitespaces).isEmpty }.map { lines[$0] }
            }
            let old = MCPServersTOML.servers(fromTOML: before, includingOff: true).filter { $0.key != entry }
            var new = MCPServersTOML.servers(fromTOML: after, includingOff: true)
            let command = new.removeValue(forKey: entry)?["command"] as? String
            return command == helper && NSDictionary(dictionary: old).isEqual(to: new) && others(before) == others(after)
        case .yaml(let section, _):
            /// nil when the section holds something that is no list of entries.
            func split(_ text: String) -> (rest: [YAMLBlock.Node.Pair], entries: [YAMLBlock.Node.Pair])? {
                guard case .mapping(let top)? = YAMLBlock.parse(text) else {
                    return text.components(separatedBy: "\n").contains(where: hasContent) ? nil : ([], [])
                }
                let rest = top.filter { $0.key != section }
                switch top.first(where: { $0.key == section })?.value {
                case nil: return (rest, [])
                case .mapping(let entries)?: return (rest, entries)
                case .scalar(let word)?: return ["", "null", "~"].contains(word) ? (rest, []) : nil
                case .sequence?: return nil
                }
            }
            guard let old = split(before), let new = split(after) else { return false }
            let ours = new.entries.filter { $0.key == entry }
            let command = ours.first.flatMap { $0.value["cmd"]?.scalarValue ?? $0.value["command"]?.scalarValue }
            return ours.count == (helper == nil ? 0 : 1) && command == helper && old.rest == new.rest
                && old.entries.filter { $0.key != entry } == new.entries.filter { $0.key != entry }
        }
    }

    // MARK: - Doing it

    /// Runs Claude Code's own command; the words after `claude`.
    typealias Claude = @Sendable (_ words: [String], _ home: URL) async -> (ok: Bool, text: String)?

    static func connect(_ host: AgentHost, helper: String, home: URL, backups: URL = SwitchWriter.backupDirectory,
                        claude: Claude = AgentConnector.claude) async -> Problem? {
        guard FileManager.default.isExecutableFile(atPath: helper), !ConnectSnippets.isTemporaryLocation(helper) else { return .noHelper }
        guard !host.format.isClaudeCode else {
            let add = ["mcp", "add", "--scope", "user", entry, "--", helper]
            return await askClaude(host, connect: true, home: home, backups: backups) {
                guard let first = await claude(add, home) else { return nil }
                // One that is there and starts nothing: taken out, then added.
                guard !first.ok, first.text.lowercased().contains("already exists") else { return first }
                _ = await claude(removeWords, home)
                return await claude(add, home)
            }
        }
        return change(host, home: home, backups: backups) { text in
            connected(text, format: host.format, setup: host.setup(helper: helper), helper: helper)
        }
    }

    static func remove(_ host: AgentHost, home: URL, backups: URL = SwitchWriter.backupDirectory,
                       claude: Claude = AgentConnector.claude) async -> Problem? {
        guard !host.format.isClaudeCode else {
            return await askClaude(host, connect: false, home: home, backups: backups) { await claude(removeWords, home) }
        }
        return change(host, home: home, backups: backups) { $0.flatMap { removed($0, format: host.format) } }
    }

    static var removeWords: [String] { ["mcp", "remove", "--scope", "user", entry] }

    /// Reads the file, plans the edit, and hands it to the switch's writer.
    private static func change(_ host: AgentHost, home: URL, backups: URL, _ edit: (String?) -> String?) -> Problem? {
        let url = host.fileURL(home: home)
        var before: String?
        if FileManager.default.fileExists(atPath: url.path) {
            // One that can't be read is never taken for an empty one.
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return .unreadable(url.lastPathComponent) }
            before = text
        }
        guard let after = edit(before) else { return .layout(url.lastPathComponent) }
        let change = SwitchChange(agents: [host.name], path: url.path, before: before, after: after, what: "", when: "", diff: [])
        let plan = SwitchPlan(server: entry, turnOn: true, changes: [change], skipped: [], problems: [])
        switch SwitchWriter.apply(plan, backups: backups).error {
        case nil: return nil
        case .fileChanged: return .changed(url.lastPathComponent)
        case .failed: return .notSaved(url.lastPathComponent)
        }
    }

    /// A copy of Claude Code's file first, then its own command. When that says
    /// no, or takes too long, the file tells what really happened.
    private static func askClaude(_ host: AgentHost, connect: Bool, home: URL, backups: URL,
                                  _ ask: () async -> (ok: Bool, text: String)?) async -> Problem? {
        let url = host.fileURL(home: home)
        if FileManager.default.fileExists(atPath: url.path) {
            do { try SwitchWriter.backUp(url, agent: host.name, backups: backups, now: Date()) } catch { return .notSaved("a copy of \(url.lastPathComponent)") }
        }
        SwitchWriter.prune(backups)
        let had = host.hasOwnEntry(home: home)
        guard let answer = await ask() else { return .noClaude }
        guard !answer.ok else { return nil }
        let has = host.hasOwnEntry(home: home)
        if connect ? has && host.entry(home: home) == .on : had && !has { return nil }
        let why = answer.text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        return had && !has ? .claudeTookOut(why ?? "") : .claude(why ?? "")
    }

    static let claudeTimeout: Duration = .seconds(30)

    /// `claude …`, found and started the way `ClaudeConnectors` does. nil when it is not on this Mac.
    static let claude: Claude = { words, home in
        guard let runner = try? ProcessRunner(
            command: "claude", args: words, env: ["HOME": home.path], workingDirectory: home.path,
            capturesRawStdout: true, baseEnvironment: HeadersHelper.helperBase(ShellEnvironment.current)
        ) else { return nil }
        let deadline = ContinuousClock.now + claudeTimeout
        while runner.isRunning, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(50)) }
        let ended = !runner.isRunning
        let drained = ContinuousClock.now + .milliseconds(500)
        while ended, !runner.readersDidFinish, ContinuousClock.now < drained { await ProcessRunner.pause(.milliseconds(10)) }
        let ok = ended && runner.exitedNormally && runner.terminationStatus == 0
        let text = runner.stderrString + "\n" + String(decoding: runner.rawStdout, as: UTF8.self)
        await runner.terminateAndReap()
        return (ok, ended ? text : "it did not answer in time.")
    }
}

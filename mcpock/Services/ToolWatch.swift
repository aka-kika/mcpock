import CryptoKit
import Foundation

/// What a server's tool list looked like when she last looked at it: each
/// tool's name and a short hash of everything the server says about it
/// (its description and its input schema reach the agent's model as written).
struct ToolBaseline: Codable, Equatable, Sendable {
    var tools: [String: String]
    var seenAt: Date
}

/// How a server's tool list differs from its baseline (18 Dec, Kika's pick
/// from the repo check: "say when a server's tools changed"). A server can
/// change what it tells an agent without a new name or version; this says so.
/// Calm: it is a note to read, never a problem that needs her.
struct ToolChange: Hashable, Sendable {
    var added: [String] = []
    var removed: [String] = []
    /// Same name, another description or input schema.
    var changed: [String] = []
    /// When the list it is compared with was seen.
    var since: Date

    var isEmpty: Bool { added.isEmpty && removed.isEmpty && changed.isEmpty }

    /// The row's short note: "2 new tools", "1 tool gone", "1 tool changed",
    /// or "Tools changed" for a mix.
    var shortLine: String {
        func count(_ n: Int, _ word: String) -> String { "\(n) \(n == 1 ? "tool" : "tools") \(word)" }
        switch (added.isEmpty, removed.isEmpty, changed.isEmpty) {
        case (false, true, true): return added.count == 1 ? "1 new tool" : "\(added.count) new tools"
        case (true, false, true): return count(removed.count, "gone")
        case (true, true, false): return count(changed.count, "changed")
        default: return "Tools changed"
        }
    }

    /// The card's and the report's lines: "New: a, b", "Gone: c",
    /// "Changed description or inputs: d". Names beyond `limit` are counted.
    func lines(limit: Int = 8) -> [String] {
        func list(_ names: [String]) -> String {
            let shown = names.prefix(limit).joined(separator: ", ")
            return names.count > limit ? "\(shown) and \(names.count - limit) more" : shown
        }
        var lines: [String] = []
        if !added.isEmpty { lines.append("New: \(list(added))") }
        if !removed.isEmpty { lines.append("Gone: \(list(removed))") }
        if !changed.isEmpty { lines.append("Changed description or inputs: \(list(changed))") }
        return lines
    }

    /// "Tools changed since 12 Dec": the card's first line.
    func title(now: Date = Date(), calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = calendar.isDate(since, equalTo: now, toGranularity: .year) ? "d MMM" : "d MMM yyyy"
        return "Tools changed since \(formatter.string(from: since))"
    }
}

/// The two things mcpock reads off a tool list besides the names: whether it
/// changed, and how big it is. Pure.
enum ToolWatch {
    /// A short hash of a tool as the server sent it, keys sorted, so the same
    /// tool always gives the same hash.
    static func digest(ofTool tool: [String: Any]) -> String {
        guard JSONSerialization.isValidJSONObject(tool),
              let data = try? JSONSerialization.data(withJSONObject: tool, options: [.sortedKeys]) else { return "" }
        return hash(data)
    }

    /// The bytes of a tool as an agent receives it (its JSON, no spaces).
    static func size(ofTool tool: [String: Any]) -> Int {
        guard JSONSerialization.isValidJSONObject(tool),
              let data = try? JSONSerialization.data(withJSONObject: tool, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return 0 }
        return data.count
    }

    private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// A tool's hash; for one built without (a test, the demo) its
    /// description's.
    static func digest(of tool: MCPToolInfo) -> String {
        tool.digest.isEmpty ? "d:" + hash(Data(tool.description.utf8)) : tool.digest
    }

    static func digests(_ tools: [MCPToolInfo]) -> [String: String] {
        Dictionary(tools.map { ($0.name, digest(of: $0)) }, uniquingKeysWith: { first, _ in first })
    }

    static func baseline(_ tools: [MCPToolInfo], now: Date = Date()) -> ToolBaseline {
        ToolBaseline(tools: digests(tools), seenAt: now)
    }

    /// What changed since the baseline, names in order; nil when nothing did.
    static func change(baseline: ToolBaseline, tools: [MCPToolInfo]) -> ToolChange? {
        let now = digests(tools)
        var change = ToolChange(since: baseline.seenAt)
        change.added = now.keys.filter { baseline.tools[$0] == nil }.sorted()
        change.removed = baseline.tools.keys.filter { now[$0] == nil }.sorted()
        change.changed = now.filter { name, digest in
            guard let before = baseline.tools[name] else { return false }
            return before != digest
        }.keys.sorted()
        return change.isEmpty ? nil : change
    }

    // MARK: - How big a tool list is

    /// Roughly four bytes of a tool's JSON make one token. A size for
    /// comparing servers, never a bill: agents load tool lists in their own
    /// ways, and some only load a tool when they need it.
    static let bytesPerToken = 4

    /// The tokens a tool list takes when an agent loads all of it, leaving
    /// out the tools named in `without`; nil when no tool carries a size
    /// (a test).
    static func tokens(_ tools: [MCPToolInfo], without hidden: Set<String> = []) -> Int? {
        guard tools.contains(where: { $0.size > 0 }) else { return nil }
        let bytes = tools.filter { !hidden.contains($0.name) }.reduce(0) { $0 + $1.size }
        return (bytes + bytesPerToken - 1) / bytesPerToken
    }

    // MARK: - What hiding tools saves (22 Dec 2026)

    /// The tools of a server that hiding really keeps out of an agent: at
    /// least one agent that has the server on leaves the tool out. Each tool
    /// is counted once, however many agents hide it. An agent that has the
    /// server off saves nothing by hiding (it loads none of it anyway), and
    /// one that can't hide tools is not in `hidden` at all.
    static func saved(_ tools: [MCPToolInfo], sources: [GroupSource], hidden: [String: Set<String>]) -> [MCPToolInfo] {
        let hiding = sources.filter { !$0.isOff }.compactMap { hidden[$0.configID] }
        return tools.filter { tool in hiding.contains { $0.contains(tool.name) } }
    }

    /// The names no agent with the server on sees: every one of them hides
    /// it. Empty with no such agent, or when one of them can't hide tools.
    static func unseen(_ tools: [MCPToolInfo], sources: [GroupSource], hidden: [String: Set<String>]) -> Set<String> {
        let on = sources.filter { !$0.isOff }
        guard !on.isEmpty else { return [] }
        return Set(tools.map(\.name).filter { name in on.allSatisfy { hidden[$0.configID]?.contains(name) ?? false } })
    }

    /// What is saved, over one server or all of them.
    struct Saved: Equatable, Sendable {
        /// How many tools, each once.
        var tools = 0
        var bytes = 0
        var tokens: Int { (bytes + bytesPerToken - 1) / bytesPerToken }

        init(_ saved: [MCPToolInfo] = []) {
            tools = saved.count
            bytes = saved.reduce(0) { $0 + $1.size }
        }

        static func + (a: Saved, b: Saved) -> Saved {
            var sum = a
            sum.tools += b.tools
            sum.bytes += b.bytes
            return sum
        }
    }

    /// The hover text of the number.
    static func savedHelp(_ saved: Saved) -> String {
        "The size of the \(saved.tools == 1 ? "1 tool" : "\(saved.tools) tools") you turned off, each counted once, "
            + "when an agent that has the server on really skips it. Estimated at \(bytesPerToken) bytes a token. "
            + "An agent that only loads a tool when it needs it saves less."
    }

    /// "850", "4.2k", "38k", "1.2M": short enough for a row.
    static func short(_ tokens: Int) -> String { StatusReport.shortCount(tokens) }

    /// "about 4.2k tokens".
    static func words(_ tokens: Int) -> String { "about \(short(tokens)) tokens" }
}

import Foundation

/// The status snapshot mcpock writes to `~/Library/Application Support/mcpock/status.json`
/// whenever its results change (round 7), and the only thing the bundled
/// `mcpock-mcp` helper reads. Compiled into both the app and the helper.
///
/// **Never holds a secret.** Env and header entries are names only; command
/// lines, URLs and failure texts go through `SecretMask` in the app before they
/// land here (`StatusSnapshotTests` pins that down).
struct MCPockStatus: Codable, Equatable, Sendable {
    /// Bumped when a field changes meaning; the helper reads older files as is.
    static let currentSchema = 1

    var schema: Int
    /// When the app wrote this file.
    var generated: Date
    var appVersion: String
    /// The app's process id, so the helper can tell a live snapshot from one
    /// left behind by an mcpock that has quit.
    var pid: Int32
    /// A check is running right now.
    var checking: Bool
    /// The first check after launch has finished.
    var firstCheckDone: Bool
    /// Seconds between automatic checks; 0 = only when asked ("Manual").
    var checkEverySeconds: Int
    /// The panel's summary sentence ("44 servers · 2 broken · 1 needs sign-in").
    var summary: String
    var counts: Counts
    var servers: [Server]
    /// One row per agent, worst-first, aka last — the Agents tab's own order
    /// (round 8, widgets). Optional: files written before 1.8 decode fine
    /// without it, and the field is simply absent from their JSON.
    var perAgent: [AgentStatus]? = nil
    /// The Usage window the tool counts cover ("30 days", "7 days", "all
    /// time"), 1.16. Absent when Usage counts are off and in older files.
    var usageWindow: String? = nil
    /// What agents asked the user (1.16): waiting, and the answers of the
    /// last 7 days (done, no, expired). Absent in older files.
    var asks: [AskRecord]? = nil

    struct Counts: Codable, Equatable, Sendable {
        var total: Int
        var broken: Int
        var slow: Int
        var needsSignIn: Int
        var differs: Int
        var checking: Int
        var fine: Int
        var paused: Int
        var selfManaged: Int
        var hidden: Int
        /// Waiting for the Mac app they belong to, which is closed (2026-10-16).
        /// Not broken, never a problem. Optional: older files have none.
        var needsAppOpen: Int? = nil
        /// Lost in an open Claude Code session while mcpock's own check works
        /// (review 2026-10-30, db82). Optional: older files have none.
        var lostInSession: Int? = nil
        /// A `${VAR}` mcpock can't fill, or a sign-in its agent holds (review
        /// 2026-10-30, fe94). Calm, never a problem. Optional: older files have none.
        var notChecked: Int? = nil
        /// Switched off in every agent that has them (1.14). Her choice, never
        /// a problem. Optional: older files have none.
        var turnedOff: Int? = nil
    }

    struct Server: Codable, Equatable, Sendable {
        var name: String
        /// mcpock's raw state: unknown, healthy, degraded, broken, selfManaged, paused, needsApp, off.
        var state: String
        /// In plain words: broken, slow, needs sign-in, set up differently, fine,
        /// checking, paused, managed by its app, lost in an open Claude Code session.
        var status: String
        /// True for broken, slow, needs sign-in, set up differently and lost in a session.
        var needsAttention: Bool
        /// The panel's one-line reason, when there is one.
        var reason: String?
        /// What to do about it (`NextStep`), fixed wording. Optional: absent in
        /// older files and on rows with nothing to add.
        var nextStep: String? = nil
        var hidden: Bool
        var pinned: Bool
        var transports: [String]
        var toolCount: Int
        var tools: [String]
        var lastChecked: Date?
        /// Agents that declare it, as people read them ("Claude Code", "Cursor").
        var agents: [String]
        /// Every config file that declares it, full paths.
        var configPaths: [String]
        /// "Grok points at a different address than Claude Code and Cursor."
        var differs: String?
        /// Set up differently, marked as intended (1.5.2): she acknowledged
        /// that the agents launch different things, so it isn't a problem. The
        /// key keeps its 1.5.2 name so older files and helpers still decode. The same kind
        /// of sentence as `differs`; absent in files from before 1.5.2.
        var differsOnPurpose: String? = nil
        /// An info note on a fine row, e.g. "Slow to start (over 20 s)". Never a
        /// problem and never counted. Optional: absent in older files.
        var note: String? = nil
        /// The closed Mac app it waits for ("Waypoint"), while it needs it open.
        var needsApp: String? = nil
        /// The agents that have it switched off ("Cursor"), 1.14. A source's
        /// own `state` reads "off" too. Optional: absent in older files and
        /// on servers that are on everywhere.
        var offIn: [String]? = nil
        /// Tools the user hid, per agent ("Claude Code" -> ["delete_repo"]),
        /// in the agent's own settings (Part 2, 2026-11-10). Optional: absent
        /// in older files and when nothing is hidden.
        var hiddenTools: [String: [String]]? = nil
        /// Each tool's calls in `usageWindow` and the day it was last called,
        /// across the agents mcpock reads usage from: the card's own numbers
        /// (1.16). Absent when Usage counts are off and in older files.
        var toolCalls: [ToolCalls]? = nil
        /// The agents that have it on and keep no record of their calls
        /// ("Claude Desktop"): a tool with 0 calls may be in use there (23 Dec
        /// 2026). Absent when every one is counted, when Usage counts are off
        /// and in older files.
        var uncountedAgents: [String]? = nil
        /// Roughly the tokens its tool list takes when an agent loads all of
        /// it, without the tools every agent hides (1.20). An estimate for
        /// comparing servers. Absent in older files and with no measured list.
        var toolListTokens: Int? = nil
        /// Its tool list differs from the one the user last looked at (1.20).
        /// Absent in older files and when nothing changed.
        var toolsChanged: ToolsChanged? = nil
        var sources: [Source]
    }

    /// What changed in a server's tool list (1.20): names only.
    struct ToolsChanged: Codable, Equatable, Sendable {
        var since: Date
        var added: [String]
        var removed: [String]
        /// Same name, another description or input schema.
        var changed: [String]
    }

    /// One tool's calls (1.16). `lastUsed` is the local day, "2026-11-10";
    /// nil when no call is on record.
    struct ToolCalls: Codable, Equatable, Sendable {
        var name: String
        var calls: Int
        var lastUsed: String?
    }

    /// One agent as the Agents tab sees it (round 8): how many servers it
    /// declares, and how many of those need attention. `name` is already the
    /// display label ("Claude Code", "Hermes · scribe"), same as `Server.agents`.
    struct AgentStatus: Codable, Equatable, Sendable {
        var name: String
        var serverCount: Int
        var problemCount: Int
        var fineCount: Int
        /// How many of `problemCount` are broken (1.9.1), so the widgets can
        /// color red only what the panel colors red. Optional: a status file
        /// from 1.9.0 or earlier has none.
        var brokenCount: Int? = nil
        /// Switched off in this agent (22 Nov), for the widgets' "21 of 29".
        /// Optional: older files have none.
        var offCount: Int? = nil
    }

    /// One declaration of a server in one agent's config.
    struct Source: Codable, Equatable, Sendable {
        /// "Cursor", "Claude Code (MyProject)", "Hermes · scribe".
        var agent: String
        var configPath: String
        var transport: String
        /// The command line (stdio) or URL (http/sse), secrets masked.
        var target: String
        /// Env variable names only, never values.
        var envNames: [String]
        /// Header names only, never values.
        var headerNames: [String]
        var state: String
        /// The full failure text for this declaration, secrets masked.
        var failure: String?
        /// This declaration is the odd one out of a server set up differently.
        var differs: Bool
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// `~/Library/Application Support/mcpock`.
    static func defaultDirectory(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Application Support/mcpock", isDirectory: true)
    }

    static let fileName = "status.json"
    static let markdownFileName = "status.md"
}

/// "just now", "4 min ago", "3 h ago", "2 days ago". Shared by the panel's
/// footer and the helper's replies so both say it the same way.
enum RelativeAge {
    static func text(since date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "just now" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes) min ago" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours) h ago" }
        let days = hours / 24
        return days == 1 ? "1 day ago" : "\(days) days ago"
    }
}

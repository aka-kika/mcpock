import CryptoKit
import Foundation

/// What changed in her setup lately (1.21, Kika's pick from the second polish
/// mock, 18 Dec: a folded "Changed this week" line at the end of the list):
/// a server added to an agent, removed from one, or with a changed tool list.
///
/// mcpock remembers which agent has which server, and after each full check
/// writes down what is new or gone since the check before. The first look
/// only remembers: a new install never lists every server as "added". It
/// keeps names, an agent's label and a count ("2 new tools"), never a
/// command, an address or a tool's name. 30 days are kept, the fold shows 7.
struct ChangeLog: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case added
        case removed
        case tools
    }

    struct Event: Codable, Equatable, Sendable {
        /// The server's name as its config writes it.
        var server: String
        var kind: Kind
        /// The agent's label ("Cursor", "Code (shop)"); nil for a tool change.
        var agent: String?
        /// "2 new tools": a tool change in words; nil for the other kinds.
        var detail: String?
        var at: Date
    }

    static let keptDays = 30
    static let shownDays = 7

    /// Every "agent has server" pair seen at the last full check; nil before
    /// the first one, which only remembers.
    var known: [String]?
    var events: [Event] = []
    /// Normalized server name -> the tool change already written down, so a
    /// change she has not looked at yet is not written again at every check.
    var toolKeys: [String: String] = [:]

    /// One "agent has server" pair.
    struct Declaration: Hashable, Sendable {
        let server: String
        let agent: String

        var key: String { "\(agent)\u{1F}\(HealthMonitor.normalizedName(server))" }
    }

    // MARK: - Writing

    /// A full check ended: `declarations` is every pair there is now,
    /// `toolChanges` every server whose tool list differs from the one she
    /// last looked at.
    mutating func note(declarations: [Declaration], toolChanges: [(server: String, change: ToolChange)],
                       now: Date, calendar: Calendar = .current) {
        let current = Dictionary(declarations.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        if let known {
            let before = Set(known)
            for key in current.keys.sorted() where !before.contains(key) {
                guard let declaration = current[key] else { continue }
                events.append(Event(server: declaration.server, kind: .added, agent: declaration.agent, detail: nil, at: now))
            }
            for key in before.sorted() where current[key] == nil {
                let parts = key.components(separatedBy: "\u{1F}")
                guard parts.count == 2 else { continue }
                events.append(Event(server: Self.lastName(for: parts[1], in: events) ?? parts[1], kind: .removed,
                                    agent: parts[0], detail: nil, at: now))
            }
        }
        known = current.keys.sorted()

        var stillChanged = Set<String>()
        for (server, change) in toolChanges where !change.isEmpty {
            let name = HealthMonitor.normalizedName(server)
            stillChanged.insert(name)
            let key = Self.toolKey(change)
            guard toolKeys[name] != key else { continue }
            toolKeys[name] = key
            events.append(Event(server: server, kind: .tools, agent: nil, detail: change.shortLine, at: now))
        }
        // She looked (the card's OK), or the list went back: the next change is news again.
        toolKeys = toolKeys.filter { stillChanged.contains($0.key) }

        let oldest = calendar.date(byAdding: .day, value: -Self.keptDays, to: now) ?? now
        events.removeAll { $0.at < oldest }
    }

    /// What tells one tool change from the next: a fingerprint of the
    /// names, sorted, never the names themselves (the file keeps no tool's
    /// name, as the privacy page says; review 22 Dec 2026).
    static func toolKey(_ change: ToolChange) -> String {
        let names = [change.added.sorted(), change.removed.sorted(), change.changed.sorted()]
            .map { $0.joined(separator: ",") }.joined(separator: "|")
        return SHA256.hash(data: Data(names.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    /// A removed server's name as its config wrote it, from an earlier event.
    private static func lastName(for normalized: String, in events: [Event]) -> String? {
        events.last { HealthMonitor.normalizedName($0.server) == normalized }?.server
    }

    // MARK: - Reading

    /// One row of the fold: a server, and what happened to it this week.
    struct Row: Equatable, Identifiable, Sendable {
        let server: String
        /// "Added to Cursor", "2 new tools · Removed from Claude Code".
        let text: String
        /// "Today", "Yesterday", "Tue".
        let day: String
        let at: Date
        var id: String { HealthMonitor.normalizedName(server) }
    }

    /// The last 7 days, one row per server, the newest change first.
    func week(now: Date, calendar: Calendar = .current) -> [Row] {
        let today = UsageStore.dayIndex(for: now, calendar: calendar)
        let recent = events.filter { today - UsageStore.dayIndex(for: $0.at, calendar: calendar) < Self.shownDays && $0.at <= now }
        var order: [String] = []
        var byServer: [String: [Event]] = [:]
        for event in recent.sorted(by: { $0.at > $1.at }) {
            let key = HealthMonitor.normalizedName(event.server)
            if byServer[key] == nil { order.append(key) }
            byServer[key, default: []].append(event)
        }
        return order.compactMap { key in
            guard let list = byServer[key], let newest = list.first else { return nil }
            var texts: [String] = []
            for event in list {
                let text = ChangeLogText.text(for: event)
                if !texts.contains(text) { texts.append(text) }
            }
            let shown = texts.prefix(2).joined(separator: " \u{00B7} ")
            let more = texts.count > 2 ? " \u{00B7} +\(texts.count - 2)" : ""
            return Row(server: newest.server, text: shown + more,
                       day: ChangeLogText.day(newest.at, now: now, calendar: calendar), at: newest.at)
        }
    }
}

/// The fold's words. Pure, so `ChangeLogTests` pins them.
enum ChangeLogText {
    static func title(count: Int) -> String { "Changed this week \u{00B7} \(count)" }
    static let openHelp = "Show what changed in the last 7 days"
    static let closeHelp = "Hide what changed"
    static let goneHelp = "No agent has this server any more"

    static func text(for event: ChangeLog.Event) -> String {
        switch event.kind {
        case .added: return "Added to \(AgentBadge.displayLabel(event.agent ?? ""))"
        case .removed: return "Removed from \(AgentBadge.displayLabel(event.agent ?? ""))"
        case .tools: return event.detail ?? "Tools changed"
        }
    }

    /// "Today", "Yesterday", then the weekday: "Tue".
    static func day(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let ago = UsageStore.dayIndex(for: now, calendar: calendar) - UsageStore.dayIndex(for: date, calendar: calendar)
        if ago <= 0 { return "Today" }
        if ago == 1 { return "Yesterday" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "EEE"
        return formatter.string(from: date)
    }

    static func spoken(_ row: ChangeLog.Row) -> String { "\(row.server), \(row.text), \(row.day)" }
}

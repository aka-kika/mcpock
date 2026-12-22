import Foundation

/// How each server did, day by day (1.21, Kika's pick from the polish mock,
/// 18 Dec: "bars and the line", fine days as a dash). After every check the
/// monitor writes down, per server and per day, the worst state it saw, the
/// short reason and roughly how long the trouble lasted. A server's card
/// draws the last 7 or 30 days from it.
///
/// It keeps a state, a short reason with secrets hidden and a number of
/// seconds: never a command, an address, a tool or anything a server sent
/// besides the reason's short head. 90 days are kept, older days are dropped.
/// A day mcpock did not run has no entry, and its dot is not lit.
struct HealthHistory: Codable, Equatable, Sendable {
    /// What a day is drawn as. Only checked states count: a paused, off or
    /// not yet checked server leaves no mark.
    enum Level: Int, Codable, Comparable, Sendable {
        case fine = 0
        case degraded = 1
        case broken = 2

        static func < (lhs: Level, rhs: Level) -> Bool { lhs.rawValue < rhs.rawValue }

        init?(_ state: HealthState) {
            switch state {
            case .healthy: self = .fine
            case .degraded: self = .degraded
            case .broken: self = .broken
            case .unknown, .selfManaged, .paused, .needsApp, .off: return nil
            }
        }
    }

    /// One server's day.
    struct Day: Codable, Equatable, Sendable {
        /// The worst state seen that day.
        var worst: Level
        /// The short reason of that worst state; nil on a fine day.
        var reason: String?
        /// Roughly how long a problem was there: the time from a check that
        /// found one to the next check, added up.
        var problemSeconds: Int = 0
    }

    /// The last check of a server: the start of the stretch the next check ends.
    struct Seen: Codable, Equatable, Sendable {
        var at: Date
        var level: Level
    }

    /// How many days are kept.
    static let keptDays = 90
    /// The longest stretch between two checks that counts as trouble: a Mac
    /// that slept all night did not watch the server be broken all night.
    static let longestGap: TimeInterval = 30 * 60

    var version = 1
    /// Normalized server name -> day index (`UsageStore.dayIndex`) -> that day.
    var servers: [String: [Int: Day]] = [:]
    var lastSeen: [String: Seen] = [:]

    var isEmpty: Bool { servers.isEmpty }

    /// Whether any day of `name` is on record.
    func hasRecord(for name: String) -> Bool {
        !(servers[HealthMonitor.normalizedName(name)] ?? [:]).isEmpty
    }

    // MARK: - Writing

    /// One check's answer for one server.
    mutating func record(name: String, level: Level, reason: String?, now: Date, calendar: Calendar = .current) {
        let key = HealthMonitor.normalizedName(name)
        let today = UsageStore.dayIndex(for: now, calendar: calendar)
        // The stretch since the last check counts when that check found a
        // problem, on the day it was found.
        if let seen = lastSeen[key], seen.level > .fine {
            let gap = now.timeIntervalSince(seen.at)
            let seenDay = UsageStore.dayIndex(for: seen.at, calendar: calendar)
            if gap > 0, servers[key]?[seenDay] != nil {
                servers[key]?[seenDay]?.problemSeconds += Int(min(gap, Self.longestGap))
            }
        }
        var day = servers[key]?[today] ?? Day(worst: .fine)
        if level > day.worst || (level == day.worst && level > .fine && day.reason == nil) {
            day.worst = level
            day.reason = level > .fine ? reason : nil
        }
        servers[key, default: [:]][today] = day
        lastSeen[key] = Seen(at: now, level: level)
    }

    /// Drops the days past `keptDays`, and a server with no day left.
    mutating func prune(now: Date, calendar: Calendar = .current) {
        let oldest = UsageStore.dayIndex(for: now, calendar: calendar) - (Self.keptDays - 1)
        for (key, days) in servers {
            let kept = days.filter { $0.key >= oldest }
            if kept.isEmpty {
                servers[key] = nil
                lastSeen[key] = nil
            } else if kept.count != days.count {
                servers[key] = kept
            }
        }
    }

    // MARK: - Reading

    /// One day of the strip: `level` nil is a day with no check on record.
    struct Mark: Equatable, Identifiable, Sendable {
        let day: Int
        var level: Level?
        var reason: String?
        var problemSeconds = 0
        var id: Int { day }
    }

    /// The last `span` days of `name`, oldest first, today last.
    func marks(for name: String, span: Int, now: Date, calendar: Calendar = .current) -> [Mark] {
        let days = servers[HealthMonitor.normalizedName(name)] ?? [:]
        let today = UsageStore.dayIndex(for: now, calendar: calendar)
        return (0..<max(span, 0)).map { offset in
            let index = today - (span - 1) + offset
            guard let day = days[index] else { return Mark(day: index) }
            return Mark(day: index, level: day.worst, reason: day.reason, problemSeconds: day.problemSeconds)
        }
    }

    // MARK: - The file

    static let fileName = "health.json"

    /// The saved history; empty when there is none or it can't be read.
    static func read(at url: URL) -> HealthHistory {
        guard let data = try? Data(contentsOf: url),
              let history = try? JSONDecoder().decode(HealthHistory.self, from: data) else { return HealthHistory() }
        return history
    }

    func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        return try encoder.encode(self)
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        servers = try container.decodeIfPresent([String: [Int: Day]].self, forKey: .servers) ?? [:]
        // Dates as seconds since 1970, the way `data()` writes them.
        let seen = try container.decodeIfPresent([String: SavedSeen].self, forKey: .lastSeen) ?? [:]
        lastSeen = seen.mapValues { Seen(at: Date(timeIntervalSince1970: $0.at), level: $0.level) }
    }

    private struct SavedSeen: Codable {
        var at: Double
        var level: Level
    }
}

/// The words beside the strip. Pure, so `HealthHistoryTests` pins them.
enum HealthHistoryText {
    static let spans = [7, 30]
    static let defaultSpan = 30

    /// "Fine 28 of 30 days." Days with no check are left out, and the line
    /// then says so: "Fine 3 of 3 days on record."
    static func lead(_ marks: [HealthHistory.Mark]) -> String? {
        let checked = marks.filter { $0.level != nil }
        guard !checked.isEmpty else { return nil }
        let fine = checked.filter { $0.level == .fine }.count
        let days = checked.count == 1 ? "day" : "days"
        return checked.count == marks.count
            ? "Fine \(fine) of \(checked.count) \(days)."
            : "Fine \(fine) of \(checked.count) \(days) on record."
    }

    /// What the days add to the state's word on top of the card: "Healthy,
    /// no problem in 30 days", "Healthy, first checked today", "Healthy, 2
    /// bad days, last 19 Dec", "Broken since 20 Dec". Only for a word about
    /// a check: a paused or an off server says its word alone.
    static func stateLine(word: String, state: HealthState, marks: [HealthHistory.Mark],
                          now: Date = Date(), calendar: Calendar = .current) -> String {
        guard HealthHistory.Level(state) != nil else { return word }
        let day = { (index: Int) in dayText(index, now: now, calendar: calendar, capital: false) }
        let checked = marks.filter { $0.level != nil }
        if state != .healthy {
            // Back from today to the last fine day; a day with no check in
            // between does not end the stretch.
            var first: Int?
            for mark in checked.reversed() {
                guard mark.level != .fine else { break }
                first = mark.day
            }
            guard let first else { return word }
            return first == marks.last?.day ? "\(word), started today" : "\(word) since \(day(first))"
        }
        // "Set up differently" and the like say something else than the days.
        guard word == HealthMark.word(for: .healthy), let start = checked.first else { return word }
        let bad = checked.filter { $0.level != .fine }
        if let last = bad.last {
            return bad.count == 1 ? "\(word), 1 bad day, \(day(last.day))" : "\(word), \(bad.count) bad days, last \(day(last.day))"
        }
        if start.day == marks.last?.day { return "\(word), first checked today" }
        return start.day == marks.first?.day ? "\(word), no problem in \(marks.count) days" : "\(word), no problem since \(day(start.day))"
    }

    /// Under the strip, between its first day and today: what the dots are.
    static let axisName = "Health, day by day"

    /// "Last problem 3 Dec: could not start, about 2 h." Nil with no problem
    /// day in the strip.
    static func lastProblem(_ marks: [HealthHistory.Mark], now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let last = marks.last(where: { ($0.level ?? .fine) > .fine }) else { return nil }
        let what = [last.reason.map(lowercasedFirst), duration(last.problemSeconds)].compactMap { $0 }.joined(separator: ", ")
        let day = dayText(last.day, now: now, calendar: calendar, capital: false)
        return what.isEmpty ? "Last problem \(day)." : "Last problem \(day): \(what)."
    }

    /// A bar's tooltip: "3 Dec: Could not start, about 2 h", "Today: fine",
    /// "1 Dec: not checked".
    static func help(_ mark: HealthHistory.Mark, now: Date = Date(), calendar: Calendar = .current) -> String {
        let day = dayText(mark.day, now: now, calendar: calendar, capital: true)
        guard let level = mark.level else { return "\(day): not checked" }
        guard level > .fine else { return "\(day): fine" }
        let what = [mark.reason ?? (level == .broken ? "Broken" : "Slow"), duration(mark.problemSeconds)]
            .compactMap { $0 }.joined(separator: ", ")
        return "\(day): \(what)"
    }

    /// For VoiceOver, the whole strip in one sentence.
    static func spoken(_ marks: [HealthHistory.Mark], now: Date = Date(), calendar: Calendar = .current) -> String {
        [lead(marks), lastProblem(marks, now: now, calendar: calendar)].compactMap { $0 }.joined(separator: " ")
    }

    /// "about 2 h", "about 20 min"; nil under five minutes (one check).
    static func duration(_ seconds: Int) -> String? {
        guard seconds >= 5 * 60 else { return nil }
        if seconds < 90 * 60 {
            let minutes = Int((Double(seconds) / 300).rounded()) * 5
            return "about \(minutes) min"
        }
        return "about \(Int((Double(seconds) / 3600).rounded())) h"
    }

    /// "3 Dec", "today".
    static func dayText(_ day: Int, now: Date, calendar: Calendar, capital: Bool) -> String {
        if day == UsageStore.dayIndex(for: now, calendar: calendar) { return capital ? "Today" : "today" }
        guard let date = UsageStore.date(forDay: day, calendar: calendar) else { return "" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = calendar.isDate(date, equalTo: now, toGranularity: .year) ? "d MMM" : "d MMM yyyy"
        return formatter.string(from: date)
    }

    /// The strip's left end: its first day.
    static func firstDayText(_ marks: [HealthHistory.Mark], now: Date = Date(), calendar: Calendar = .current) -> String {
        marks.first.map { dayText($0.day, now: now, calendar: calendar, capital: true) } ?? ""
    }

    static let lastDayText = "Today"

    static func spanTitle(_ span: Int) -> String { "\(span) d" }
    static func spanHelp(_ span: Int) -> String { "The last \(span) days" }

    private static func lowercasedFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.lowercased() + text.dropFirst()
    }
}

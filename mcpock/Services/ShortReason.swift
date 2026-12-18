import Foundation

/// The one-line reason under a "Needs you" row (v1.5): "Could not start: command
/// not found", "Needs sign-in", "Set up differently in Grok". The full text lives
/// in the detail card; this is only what you need to scan the list.
///
/// It maps the known `ProbeError` wordings (plus the stdio probe's " — <stderr>"
/// tail) to plain words, and falls back to the first 60 characters for anything
/// it doesn't recognise, so a new failure never shows up blank. Pure.
enum ShortReason {
    /// Under a row whose scan-found file waits for her OK (r3 3301): before,
    /// such rows showed a grey dash with no reason anywhere but the card.
    static let waitingNote = "Found by the scan: Allow this file to check it"

    /// Longest fallback line before it is cut with an ellipsis.
    static let fallbackLength = 60

    /// The short line for a whole row, or nil when the row doesn't need one.
    /// Uses the first failing source's reason; a row that only differs names the
    /// odd one out.
    /// "Lost in 1 open Claude Code session: run /mcp there" (1.12).
    static func sessionDropLine(_ drops: [SessionDrop]) -> String {
        let n = drops.count
        return "Lost in \(n) open Claude Code session\(n == 1 ? "" : "s"): run /mcp there"
    }

    /// `toolNote: false` leaves "2 new tools" out (the status file names the
    /// tools in a field of their own).
    static func line(for group: ServerGroup, toolNote: Bool = true) -> String? {
        var line = stateLine(for: group)
        // A fine row says when its tool list changed (18 Dec): calm, the card lists what.
        if toolNote, group.state == .healthy, !group.attentionWhileHealthy {
            line = joined(line, group.toolChange?.shortLine)
        }
        // A calm row also says which folder it is for (18 Dec, Kika: "can it
        // show what folder mcp connects when its per folder?"). A row with a
        // problem keeps its line for the problem; the card names the folder.
        let calm: Bool
        switch group.state {
        case .healthy: calm = !group.attentionWhileHealthy
        case .unknown, .off: calm = true
        case .paused: calm = !group.waitsForFileOK
        case .broken, .degraded, .selfManaged, .needsApp: calm = false
        }
        return calm ? joined(line, folderNote(for: group.sources)) : line
    }

    /// "In folder shop": for a server that is set up only for project folders
    /// (a project's `.mcp.json`, Claude Code's list for one folder), never
    /// for one an agent also has everywhere. Two folders are named, more are
    /// counted. Nil when no declaration belongs to a folder.
    static func folderNote(for sources: [GroupSource]) -> String? {
        guard !sources.isEmpty, sources.allSatisfy({ $0.folder != nil }) else { return nil }
        var names: [String] = []
        var paths = Set<String>()
        for folder in sources.compactMap(\.folder) where paths.insert(folder).inserted {
            let name = (folder as NSString).lastPathComponent
            names.append(name.isEmpty ? folder : name)
        }
        switch names.count {
        case 0: return nil
        case 1: return clip(folderPrefix + names[0])
        case 2: return clip(foldersPrefix + names[0] + foldersJoin + names[1])
        default: return "In \(names.count) folders"
        }
    }

    private static let folderPrefix = "In folder "
    private static let foldersPrefix = "In folders "
    private static let foldersJoin = " and "
    static let noteSeparator = " \u{00B7} "

    /// A note line as a row draws it (18 Dec, Kika, on "In folder ISRAEL":
    /// "can you make it more clean, maybe a folder icon. now its just more
    /// text"): the folder part is a small folder icon and the bare name, the
    /// rest stays words. The whole sentence stays the tooltip and what
    /// VoiceOver reads.
    struct NoteParts: Equatable {
        /// What comes before the folder: "Off", "2 new tools"; nil for none.
        let text: String?
        /// "shop", "shop, site", "3 folders"; nil when the line names no folder.
        let folders: String?
    }

    static func parts(of line: String) -> NoteParts {
        var pieces = line.components(separatedBy: noteSeparator)
        guard let last = pieces.last, let folders = folderWords(last) else {
            return NoteParts(text: line, folders: nil)
        }
        pieces.removeLast()
        return NoteParts(text: pieces.isEmpty ? nil : pieces.joined(separator: noteSeparator), folders: folders)
    }

    /// "In folder shop" -> "shop"; "In folders shop and site" -> "shop, site";
    /// "In 3 folders" -> "3 folders"; anything else is not a folder note.
    private static func folderWords(_ piece: String) -> String? {
        if piece.hasPrefix(foldersPrefix) {
            return String(piece.dropFirst(foldersPrefix.count)).replacingOccurrences(of: foldersJoin, with: ", ")
        }
        if piece.hasPrefix(folderPrefix) { return String(piece.dropFirst(folderPrefix.count)) }
        let words = piece.split(separator: " ")
        if words.count == 3, words[0] == "In", words[2] == "folders", Int(words[1]) != nil {
            return "\(words[1]) folders"
        }
        return nil
    }

    /// Two short notes on one line; either may be missing.
    static func joined(_ first: String?, _ second: String?) -> String? {
        let parts = [first, second].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: noteSeparator)
    }

    /// The line for the row's state alone, without the calm notes `line` adds.
    static func stateLine(for group: ServerGroup) -> String? {
        switch group.state {
        case .broken, .degraded:
            if let reason = group.leadingIssue?.reason {
                return from(reason, state: group.state)
            }
            return group.state == .broken ? "Broken" : "Slow"
        case .healthy:
            if group.droppedInSession { return sessionDropLine(group.sessionDrops) }
            return group.differsNeedsAttention ? differs(group.differs) : offNote(for: group)
        // Unknown rows sit in their normal section with the unknown ring (they
        // never need you), so they get no second line.
        case .paused:
            return group.waitsForFileOK ? waitingNote : nil
        case .unknown, .selfManaged, .off:
            return nil
        case .needsApp:
            return group.needsAppName.map { "Needs \($0) open" } ?? "Needs its app open"
        }
    }

    /// Beside a switched-off server on the Agents tab (1.14).
    static let offWord = "Off"

    /// "Off in Cursor": under a row that runs in some agents and is switched
    /// off in others (1.14). Quiet: it is her choice, not a problem. Nil when
    /// it is off nowhere, or everywhere (that row sits under Turned off).
    static func offNote(for group: ServerGroup) -> String? {
        guard !group.isOffEverywhere else { return nil }
        var agents: [String] = []
        for label in group.offLabels.map(AgentBadge.displayLabel) where !agents.contains(label) { agents.append(label) }
        if agents.isEmpty { return nil }
        // Seen in the VM: seven names ran off the row.
        return agents.count > 2 ? "Off in \(agents.count) agents" : clip("Off in \(CardText.list(agents))")
    }

    /// Map one `failureReason` to a short line. `state` only changes the wording of
    /// a timeout: the first one is amber ("Slow"), a repeat is red.
    static func from(_ reason: String, state: HealthState) -> String {
        // The stdio probe appends " — <stderr tail>" to its head; the head is the
        // part with a known shape.
        let head = reason.components(separatedBy: " — ").first ?? reason
        let trimmed = head.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.hasPrefix("Needs authentication") {
            return "Needs sign-in"
        }
        if trimmed.hasPrefix(HealthMonitor.agentSignInPrefix) {
            return HealthMonitor.agentSignInPrefix
        }
        if trimmed.hasPrefix(ConfigVariables.reasonPrefix),
           let close = trimmed.firstIndex(of: "}") {
            return clip("Not checked: uses \(trimmed[trimmed.index(trimmed.startIndex, offsetBy: 5)...close])")
        }
        if let rest = trimmed.dropPrefix("Spawn error: ") {
            if rest.hasPrefix("Command not found") { return "Could not start: command not found" }
            if rest.hasPrefix("Not executable") { return "Could not start: not executable" }
            if rest.hasPrefix("Missing command") { return "Could not start: no command set" }
            return clip("Could not start: \(rest)")
        }
        if let rest = trimmed.dropPrefix("Timed out after ") {
            var seconds = rest.hasSuffix("s") ? String(rest.dropLast()) : rest
            // The HTTP probe writes "10.0s", the stdio probe "10s": read both as "10 s".
            if seconds.hasSuffix(".0") { seconds = String(seconds.dropLast(2)) }
            return state == .degraded
                ? "Slow: no answer in \(seconds) s"
                : "No answer in \(seconds) s"
        }
        if let rest = trimmed.dropPrefix("Non-zero exit (") {
            let code = rest.hasSuffix(")") ? String(rest.dropLast()) : rest
            return "Quit on start (exit \(code))"
        }
        if let rest = trimmed.dropPrefix("Exited after start (") {
            let code = rest.hasSuffix(")") ? String(rest.dropLast()) : rest
            return "Quit after starting (exit \(code))"
        }
        if trimmed.hasPrefix("Handshake rejected") {
            return "Refused the handshake"
        }
        if trimmed.hasPrefix("Invalid URL") {
            return "Bad address in config"
        }
        if trimmed.hasPrefix("Protocol error") {
            return "Unexpected reply"
        }
        if trimmed.hasPrefix("No response from server") {
            return "No response"
        }
        if let rest = trimmed.dropPrefix("HTTP ") {
            let code = rest.prefix { $0.isNumber }
            if !code.isEmpty { return "Server error (HTTP \(code))" }
        }
        return clip(reason)
    }

    /// "Set up differently in Grok", "… in Grok and Cursor", "… in 3 agents".
    /// Labels read as people say them: "Claude Code", not the registry's "Code".
    static func differs(_ notes: [DiffNote]) -> String {
        let names = notes.map { AgentBadge.displayLabel($0.label) }
        switch notes.count {
        case 0: return "Set up the same everywhere"
        case 1: return "Set up differently in \(names[0])"
        case 2: return "Set up differently in \(names[0]) and \(names[1])"
        default: return "Set up differently in \(notes.count) agents"
        }
    }

    /// First line, at most `fallbackLength` characters, ellipsis when cut.
    static func clip(_ text: String) -> String {
        let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        let line = firstLine.trimmingCharacters(in: .whitespaces)
        guard line.count > fallbackLength else { return line }
        return String(line.prefix(fallbackLength)).trimmingCharacters(in: .whitespaces) + "\u{2026}"
    }
}

private extension String {
    func dropPrefix(_ prefix: String) -> String? {
        hasPrefix(prefix) ? String(dropFirst(prefix.count)) : nil
    }
}

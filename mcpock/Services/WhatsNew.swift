import Foundation

/// "What's new": a small window shown once, on the first launch after an update (Kika, 2026-10-17:
/// "maybe we do this for all apps if I like it"). This file is the notes themselves, one Markdown
/// file per version in the bundle (`release-notes/<version>.md`, copied from docs/release-notes);
/// `WhatsNewView` draws them.
enum WhatsNew {
    static let lastSeenKey = "whatsNewLastSeenVersion"
    /// The app icon as a picture in the asset catalog, with a dark variant,
    /// for About and What's New: it follows the window's look.
    static let iconAsset = "app-icon"

    static var currentVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    /// The window shows the few changes that matter; every one of them is in this version's release on GitHub.
    static func allChanges(_ version: String = currentVersion) -> URL? {
        URL(string: "https://github.com/aka-kika/mcpock/releases/tag/v\(version)")
    }

    /// True once after an update. A first install only remembers the version: nothing is new yet.
    static func shouldShow(defaults: UserDefaults = .standard) -> Bool {
        let current = currentVersion
        guard !current.isEmpty else { return false }
        let last = defaults.string(forKey: lastSeenKey)
        if last == nil { defaults.set(current, forKey: lastSeenKey); return false }
        return last != current && notes(for: current) != nil
    }

    static func markSeen(defaults: UserDefaults = .standard) { defaults.set(currentVersion, forKey: lastSeenKey) }

    /// The notes' lines worth showing: headings and bullets. The install line on top is left out.
    static func notes(for version: String, bundle: Bundle = .main, folder: String = "release-notes") -> [Line]? {
        guard let url = bundle.url(forResource: version, withExtension: "md", subdirectory: folder),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let lines = parse(text)
        return lines.isEmpty ? nil : lines
    }

    enum Line: Hashable {
        case heading(String)
        case bullet(AttributedString)
    }

    /// "New in 0.6.1" and "Fixes in 0.6.1 (the review, all 9 items)" become headings, "- **Bold:** text"
    /// bullets keep their bold. Text before the first heading or bullet (the install line) is left out.
    static func parse(_ text: String) -> [Line] {
        var out: [Line] = []
        for raw in text.components(separatedBy: "\n") {
            let t = raw.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("- ") {
                let body = String(t.dropFirst(2))
                let attributed = (try? AttributedString(markdown: body)) ?? AttributedString(body)
                out.append(.bullet(attributed))
            } else if t.hasPrefix("#") || (!t.isEmpty && !t.hasSuffix(".") && !t.contains("](")) {
                let heading = t.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                if !heading.isEmpty { out.append(.heading(heading)) }
            }
        }
        return out
    }

    /// "**One list, no tabs:** the panel is one list" is a title, "One list, no tabs", and what it
    /// says, "The panel is one list". Notes that start in plain words have no title.
    static func split(_ note: AttributedString) -> (title: String?, text: AttributedString) {
        guard let first = note.runs.first, first.inlinePresentationIntent?.contains(.stronglyEmphasized) == true else { return (nil, note) }
        let bold = String(note[first.range].characters)
        // Bold with no stop after it is the start of a sentence ("**Settings** lists ...").
        guard let stop = bold.last, ".:,".contains(stop) else { return (nil, note) }
        var rest = AttributedString(note[first.range.upperBound...])
        while rest.characters.first?.isWhitespace == true { rest.characters.removeFirst() }
        if let letter = rest.characters.first {
            let end = rest.characters.index(after: rest.startIndex)
            rest.characters.replaceSubrange(rest.startIndex..<end, with: String(letter).uppercased())
        }
        return (String(bold.dropLast()), rest)
    }
}

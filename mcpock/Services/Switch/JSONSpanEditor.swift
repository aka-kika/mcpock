import Foundation

/// Where one JSON value sits in a text, with its children (the server switch).
/// Indexes count Unicode scalars; `end` is one past the value's last scalar.
struct JSONSpan {
    indirect enum Kind {
        case object([Member])
        case array([JSONSpan])
        case string(String)
        case other
    }

    struct Member {
        let key: String
        /// The key's opening quote.
        let keyStart: Int
        let value: JSONSpan
    }

    let start: Int
    let end: Int
    let kind: Kind

    var members: [Member]? { if case .object(let m) = kind { return m }; return nil }
    var elements: [JSONSpan]? { if case .array(let e) = kind { return e }; return nil }
    var string: String? { if case .string(let s) = kind { return s }; return nil }

    func member(_ key: String) -> Member? { members?.first { $0.key == key } }

    /// The value at `path`, walking object keys from this value.
    func value(at path: [String]) -> JSONSpan? {
        var current = self
        for key in path {
            guard let next = current.member(key) else { return nil }
            current = next.value
        }
        return current
    }
}

/// Changes one small part of a JSON or JSONC file and leaves every other
/// character alone: comments, key order and indentation stay as the agent (or
/// the user) wrote them. The server switch's JSON writers are built on it;
/// nothing here reads or writes a file.
///
/// Every edit returns the whole new text. The callers check the result by
/// parsing it (`ServerSwitch.verify`), so an edit that went wrong is never
/// written.
enum JSONSpanEditor {
    enum EditError: Error, Equatable {
        case notJSON
        case missing(String)
        case alreadyThere(String)
    }

    // MARK: Reading

    static func parse(_ text: String) -> JSONSpan? {
        var parser = Parser(scalars: Array(text.unicodeScalars))
        return parser.document()
    }

    private struct Parser {
        let scalars: [Unicode.Scalar]
        var i = 0
        var depth = 0

        mutating func document() -> JSONSpan? {
            if i < scalars.count, scalars[i] == "\u{FEFF}" { i += 1 }
            skipTrivia()
            guard let root = value() else { return nil }
            skipTrivia()
            return i == scalars.count ? root : nil
        }

        /// Whitespace and JSONC comments.
        mutating func skipTrivia() {
            while i < scalars.count {
                let c = scalars[i]
                if c == " " || c == "\t" || c == "\n" || c == "\r" {
                    i += 1
                } else if c == "/", i + 1 < scalars.count, scalars[i + 1] == "/" {
                    while i < scalars.count, scalars[i] != "\n" { i += 1 }
                } else if c == "/", i + 1 < scalars.count, scalars[i + 1] == "*" {
                    i += 2
                    while i + 1 < scalars.count, !(scalars[i] == "*" && scalars[i + 1] == "/") { i += 1 }
                    i = min(i + 2, scalars.count)
                } else {
                    return
                }
            }
        }

        mutating func value() -> JSONSpan? {
            guard i < scalars.count, depth < 256 else { return nil }
            let start = i
            switch scalars[i] {
            case "{":
                i += 1
                depth += 1
                defer { depth -= 1 }
                var members: [JSONSpan.Member] = []
                while true {
                    skipTrivia()
                    guard i < scalars.count else { return nil }
                    if scalars[i] == "}" { i += 1; break }
                    let keyStart = i
                    guard scalars[i] == "\"", let key = string() else { return nil }
                    skipTrivia()
                    guard i < scalars.count, scalars[i] == ":" else { return nil }
                    i += 1
                    skipTrivia()
                    guard let v = value() else { return nil }
                    members.append(.init(key: key, keyStart: keyStart, value: v))
                    skipTrivia()
                    guard i < scalars.count else { return nil }
                    if scalars[i] == "," { i += 1 } else if scalars[i] != "}" { return nil }
                }
                return JSONSpan(start: start, end: i, kind: .object(members))
            case "[":
                i += 1
                depth += 1
                defer { depth -= 1 }
                var elements: [JSONSpan] = []
                while true {
                    skipTrivia()
                    guard i < scalars.count else { return nil }
                    if scalars[i] == "]" { i += 1; break }
                    guard let v = value() else { return nil }
                    elements.append(v)
                    skipTrivia()
                    guard i < scalars.count else { return nil }
                    if scalars[i] == "," { i += 1 } else if scalars[i] != "]" { return nil }
                }
                return JSONSpan(start: start, end: i, kind: .array(elements))
            case "\"":
                guard let s = string() else { return nil }
                return JSONSpan(start: start, end: i, kind: .string(s))
            default:
                // A number, true, false or null: up to the next structural scalar.
                while i < scalars.count, !",}] \t\r\n/".unicodeScalars.contains(scalars[i]) { i += 1 }
                return i > start ? JSONSpan(start: start, end: i, kind: .other) : nil
            }
        }

        /// Reads the string whose opening quote is at `i`; leaves `i` after its
        /// closing quote. Escapes are decoded by Foundation.
        mutating func string() -> String? {
            let start = i
            i += 1
            while i < scalars.count, scalars[i] != "\"" {
                if scalars[i] == "\\" { i += 1 }
                if i < scalars.count, scalars[i] == "\n" { return nil }
                i += 1
            }
            guard i < scalars.count else { return nil }
            i += 1
            let literal = text(scalars[start..<i])
            let decoded = try? JSONSerialization.jsonObject(with: Data("[\(literal)]".utf8)) as? [String]
            return decoded?.first
        }
    }

    // MARK: Editing

    /// `"key": value` added as the object's last member. An object that is not
    /// there is an error; a key that is already there is too.
    static func insertMember(in text: String, objectPath: [String], key: String, valueText: String) throws -> String {
        let scalars = Array(text.unicodeScalars)
        guard let root = parse(text) else { throw EditError.notJSON }
        guard let object = root.value(at: objectPath), let members = object.members else {
            throw EditError.missing(objectPath.joined(separator: "."))
        }
        guard object.member(key) == nil else { throw EditError.alreadyThere(key) }
        let newline = text.contains("\r\n") ? "\r\n" : "\n"
        let member = "\(quoted(key)): \(valueText)"
        if let last = members.last {
            let piece: String
            if let indent = lineIndent(scalars, at: last.keyStart) {
                piece = "," + newline + indent + member
            } else {
                piece = ", " + member
            }
            return splice(scalars, last.value.end..<last.value.end, piece)
        }
        // An empty object: opened up when the file is written on several lines.
        // A comment in it stays, over the new member (review 23 Dec 2026).
        var inside = String(String.UnicodeScalarView(scalars[(object.start + 1)..<(object.end - 1)]))
        while let last = inside.unicodeScalars.last, CharacterSet.whitespacesAndNewlines.contains(last) { inside.unicodeScalars.removeLast() }
        guard text.contains("\n") else {
            return splice(scalars, object.start..<object.end, inside.isEmpty ? "{\(member)}" : "{\(inside) \(member)}")
        }
        let outer = leadingWhitespace(scalars, ofLineAt: object.start)
        let piece = "{" + inside + newline + outer + indentUnit(scalars) + member + newline + outer + "}"
        return splice(scalars, object.start..<object.end, piece)
    }

    /// `"key": value` put back where it was: right after the member `after`,
    /// else right before the member `before`, else last (22 Nov, seen with
    /// the real Claude Desktop: an entry turned on again came back at the
    /// end of the list). With the neighbours it had when it was taken out,
    /// the file comes back byte for byte.
    static func insertMember(in text: String, objectPath: [String], key: String, valueText: String,
                             after: String?, before: String?) throws -> String {
        let scalars = Array(text.unicodeScalars)
        guard let root = parse(text) else { throw EditError.notJSON }
        guard let object = root.value(at: objectPath), let members = object.members else {
            throw EditError.missing(objectPath.joined(separator: "."))
        }
        guard object.member(key) == nil else { throw EditError.alreadyThere(key) }
        let newline = text.contains("\r\n") ? "\r\n" : "\n"
        let member = "\(quoted(key)): \(valueText)"
        func afterMember(_ previous: JSONSpan.Member) -> String {
            let piece: String
            if let indent = lineIndent(scalars, at: previous.keyStart) {
                piece = "," + newline + indent + member
            } else {
                piece = ", " + member
            }
            return splice(scalars, previous.value.end..<previous.value.end, piece)
        }
        func beforeMember(_ next: JSONSpan.Member) -> String {
            let piece: String
            if let indent = lineIndent(scalars, at: next.keyStart) {
                piece = member + "," + newline + indent
            } else {
                piece = member + ", "
            }
            return splice(scalars, next.keyStart..<next.keyStart, piece)
        }
        let previousIndex = after.flatMap { name in members.firstIndex { $0.key == name } }
        let nextIndex = before.flatMap { name in members.firstIndex { $0.key == name } }
        // It was the last one (or nothing is remembered): last again.
        if before != nil {
            // Its gap is as it was: between the same two.
            if let previousIndex, let nextIndex, nextIndex == previousIndex + 1 { return afterMember(members[previousIndex]) }
            // Something else was turned off or on beside it meanwhile: the one
            // below it is the better guide (what sat above may have been off
            // when this one was taken out), then the one above.
            if let nextIndex { return beforeMember(members[nextIndex]) }
            if let previousIndex { return afterMember(members[previousIndex]) }
            // It was the first and its neighbour is gone: first again.
            if after == nil, let first = members.first { return beforeMember(first) }
        }
        return try insertMember(in: text, objectPath: objectPath, key: key, valueText: valueText)
    }

    /// The keys of the object at `objectPath`, in the file's order; nil when it is not there.
    static func memberKeys(in text: String, objectPath: [String]) -> [String]? {
        parse(text)?.value(at: objectPath)?.members?.map(\.key)
    }

    /// Takes `key` out of the object at `objectPath`, with its comma. Returns
    /// the new text and the removed value exactly as it was written.
    static func removeMember(in text: String, objectPath: [String], key: String) throws -> (text: String, valueText: String) {
        let scalars = Array(text.unicodeScalars)
        guard let root = parse(text) else { throw EditError.notJSON }
        guard let object = root.value(at: objectPath), let members = object.members,
              let index = members.firstIndex(where: { $0.key == key }) else {
            throw EditError.missing((objectPath + [key]).joined(separator: "."))
        }
        let member = members[index]
        let valueText = self.text(scalars[member.value.start..<member.value.end])
        let starts = members.map(\.keyStart), ends = members.map(\.value.end)
        // A comment above the entry stays in the file (review 22 Nov: VS
        // Code's `mcp.json` has comments, and the old cut took it along).
        if index > 0, hasComment(scalars, ends[index - 1]..<starts[index]) {
            // The entry's own line start (its indent and the line break before it).
            var lineStart = starts[index]
            while lineStart > ends[index - 1], scalars[lineStart - 1] == " " || scalars[lineStart - 1] == "\t" { lineStart -= 1 }
            if lineStart > ends[index - 1], scalars[lineStart - 1] == "\n" { lineStart -= 1 }
            if lineStart > ends[index - 1], scalars[lineStart - 1] == "\r" { lineStart -= 1 }
            if index + 1 < members.count {
                // A middle entry: itself and the comma after it. The comments
                // around it stay where they are.
                var comma = ends[index]
                while comma < starts[index + 1], isSpace(scalars[comma]) { comma += 1 }
                if comma < starts[index + 1], scalars[comma] == "," {
                    return (splice(scalars, lineStart..<(comma + 1), ""), valueText)
                }
            } else {
                // The last entry: itself, and the comma that came before the comment.
                var comma = ends[index - 1]
                while comma < starts[index], isSpace(scalars[comma]) { comma += 1 }
                if comma < lineStart, scalars[comma] == "," {
                    let cutEntry = splice(scalars, lineStart..<ends[index], "")
                    return (splice(Array(cutEntry.unicodeScalars), comma..<(comma + 1), ""), valueText)
                }
            }
        }
        let range = removalRange(
            index: index,
            starts: starts,
            ends: ends,
            container: object.start..<object.end,
            scalars: scalars
        )
        return (splice(scalars, range, ""), valueText)
    }

    /// Replaces the value of `key` in the object at `objectPath`, or adds the
    /// member when it is not there.
    static func setMember(in text: String, objectPath: [String], key: String, valueText: String) throws -> String {
        let scalars = Array(text.unicodeScalars)
        guard let root = parse(text) else { throw EditError.notJSON }
        guard let object = root.value(at: objectPath), object.members != nil else {
            throw EditError.missing(objectPath.joined(separator: "."))
        }
        if let existing = object.member(key) {
            return splice(scalars, existing.value.start..<existing.value.end, valueText)
        }
        return try insertMember(in: text, objectPath: objectPath, key: key, valueText: valueText)
    }

    /// Adds an element at the end of the array at `arrayPath`.
    static func appendElement(in text: String, arrayPath: [String], elementText: String) throws -> String {
        let scalars = Array(text.unicodeScalars)
        guard let root = parse(text) else { throw EditError.notJSON }
        guard let array = root.value(at: arrayPath), let elements = array.elements else {
            throw EditError.missing(arrayPath.joined(separator: "."))
        }
        let newline = text.contains("\r\n") ? "\r\n" : "\n"
        if let last = elements.last {
            let piece: String
            if let indent = lineIndent(scalars, at: last.start) {
                piece = "," + newline + indent + elementText
            } else {
                piece = ", " + elementText
            }
            return splice(scalars, last.end..<last.end, piece)
        }
        guard text.contains("\n") else { return splice(scalars, array.start..<array.end, "[\(elementText)]") }
        let outer = leadingWhitespace(scalars, ofLineAt: array.start)
        let piece = "[" + newline + outer + indentUnit(scalars) + elementText + newline + outer + "]"
        return splice(scalars, array.start..<array.end, piece)
    }

    /// Takes the element at `index` out of the array at `arrayPath`.
    static func removeElement(in text: String, arrayPath: [String], index: Int) throws -> String {
        let scalars = Array(text.unicodeScalars)
        guard let root = parse(text) else { throw EditError.notJSON }
        guard let array = root.value(at: arrayPath), let elements = array.elements, elements.indices.contains(index) else {
            throw EditError.missing(arrayPath.joined(separator: "."))
        }
        let range = removalRange(index: index, starts: elements.map(\.start), ends: elements.map(\.end),
                                 container: array.start..<array.end, scalars: scalars)
        return splice(scalars, range, "")
    }

    // MARK: Helpers

    private static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        scalar == " " || scalar == "\t" || scalar == "\n" || scalar == "\r"
    }

    /// True when the gap between two members holds a `//` or `/* */` comment.
    private static func hasComment(_ scalars: [Unicode.Scalar], _ range: Range<Int>) -> Bool {
        var i = range.lowerBound
        while i + 1 < range.upperBound {
            if scalars[i] == "/", scalars[i + 1] == "/" || scalars[i + 1] == "*" { return true }
            i += 1
        }
        return false
    }

    /// What to cut so the neighbours and their commas still read right: a
    /// later item goes with the comma before it, the first one with the comma
    /// after it and the space up to what comes next, an only item with
    /// everything between the brackets (`{}`). A comment between the first
    /// item and the second stays: it belongs to the second (review 10 Nov,
    /// mcode-7).
    private static func removalRange(index: Int, starts: [Int], ends: [Int], container: Range<Int>,
                                     scalars: [Unicode.Scalar]) -> Range<Int> {
        if index > 0 { return ends[index - 1]..<ends[index] }
        if starts.count > 1 {
            var i = ends[0]
            while i < starts[1], scalars[i] == " " || scalars[i] == "\t" || scalars[i] == "\n" || scalars[i] == "\r" { i += 1 }
            // A comment before the comma: the old cut, up to the next item.
            guard i < starts[1], scalars[i] == "," else { return starts[0]..<starts[1] }
            i += 1
            while i < starts[1], scalars[i] == " " || scalars[i] == "\t" || scalars[i] == "\n" || scalars[i] == "\r" { i += 1 }
            return starts[0]..<i
        }
        return (container.lowerBound + 1)..<(container.upperBound - 1)
    }

    /// The whitespace before `index` when nothing else is on its line before
    /// it; nil when the value sits further along a line.
    static func lineIndent(_ scalars: [Unicode.Scalar], at index: Int) -> String? {
        var i = index
        while i > 0, scalars[i - 1] == " " || scalars[i - 1] == "\t" { i -= 1 }
        guard i == 0 || scalars[i - 1] == "\n" else { return nil }
        return text(scalars[i..<index])
    }

    /// The whitespace the line holding `index` starts with.
    static func leadingWhitespace(_ scalars: [Unicode.Scalar], ofLineAt index: Int) -> String {
        var lineStart = index
        while lineStart > 0, scalars[lineStart - 1] != "\n" { lineStart -= 1 }
        var i = lineStart
        while i < scalars.count, scalars[i] == " " || scalars[i] == "\t" { i += 1 }
        return text(scalars[lineStart..<i])
    }

    /// One level of indentation as this file writes it: the first indented
    /// line's whitespace, two spaces when there is none.
    static func indentUnit(_ scalars: [Unicode.Scalar]) -> String {
        var i = 0
        while i < scalars.count {
            if scalars[i] == "\n" {
                var j = i + 1
                while j < scalars.count, scalars[j] == " " || scalars[j] == "\t" { j += 1 }
                if j > i + 1, j < scalars.count, scalars[j] != "\n", scalars[j] != "\r" {
                    return text(scalars[(i + 1)..<j])
                }
            }
            i += 1
        }
        return "  "
    }

    /// `key` as a JSON string, quotes and escapes included.
    static func quoted(_ key: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [key], options: [.withoutEscapingSlashes]),
              let array = String(data: data, encoding: .utf8) else { return "\"\(key)\"" }
        return String(array.dropFirst().dropLast())
    }

    private static func splice(_ scalars: [Unicode.Scalar], _ range: Range<Int>, _ piece: String) -> String {
        text(scalars[..<range.lowerBound]) + piece + text(scalars[range.upperBound...])
    }

    static func text(_ scalars: ArraySlice<Unicode.Scalar>) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }
}

import CryptoKit
import Foundation

/// The skill `mcpock-mcp` serves beside its tools (23 Dec 2026): how an agent
/// walks the user through mcpock the first time. The text is
/// `skills/setup/SKILL.md` in the repo, inside the app at
/// `Contents/Resources/skills/setup/SKILL.md`. Served as the MCP Skills
/// extension says (SEP-2640): `skills/list`, `skills/get`, and the file itself
/// through `resources/read`.
///
/// Read once and kept: an update of mcpock replaces the file while an agent's
/// session still runs the old helper, and a client drops a skill whose bytes no
/// longer match the digest it was given.
struct SetupSkill: Sendable {
    static let extensionKey = "io.modelcontextprotocol/skills"
    static let name = "setup"
    static let uri = "skill://mcpock/setup/SKILL.md"

    let text: String
    /// The header's fields as written; the extension passes them on unchanged.
    let frontmatter: [String: String]

    /// Nil when the text has no header with this skill's name and a description.
    init?(text: String) {
        guard let fields = Self.header(text), fields["name"] == Self.name, fields["description"]?.isEmpty == false else { return nil }
        self.text = text
        frontmatter = fields
    }

    /// The one inside the app this program is part of (the helper in
    /// Contents/Helpers, or the app in Contents/MacOS). Nil when there is none:
    /// the server then says nothing about skills.
    static func bundled(program: URL? = Bundle.main.executableURL) -> SetupSkill? {
        guard let program else { return nil }
        let contents = program.resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        let file = contents.appendingPathComponent("Resources/skills/\(name)/SKILL.md")
        return (try? String(contentsOf: file, encoding: .utf8)).flatMap(SetupSkill.init(text:))
    }

    /// The `key: value` lines between the two `---`. This file holds nothing
    /// else there, which `SetupSkillTests` checks.
    static func header(_ text: String) -> [String: String]? {
        let lines = text.components(separatedBy: "\n")
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else { return nil }
        var fields: [String: String] = [:]
        for line in lines[1..<end] {
            guard let colon = line.range(of: ": ") else { return nil }
            fields[String(line[..<colon.lowerBound])] = String(line[colon.upperBound...])
        }
        return fields
    }

    private var bytes: Data { Data(text.utf8) }

    var digest: String { "sha256:" + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() }

    /// The skill in `skills/list` and `skills/get`.
    var entry: [String: Any] {
        ["uri": Self.uri, "frontmatter": frontmatter,
         "resources": [["uri": Self.uri, "digest": digest, "size": bytes.count] as [String: Any]]]
    }

    /// The same file in `resources/list`.
    var resource: [String: Any] {
        ["uri": Self.uri, "name": Self.name, "title": "Set up mcpock", "description": frontmatter["description"] ?? "",
         "mimeType": "text/markdown", "size": bytes.count]
    }

    /// The same file in `resources/read`.
    var contents: [String: Any] { ["uri": Self.uri, "mimeType": "text/markdown", "text": text] }
}

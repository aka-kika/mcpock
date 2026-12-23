import Foundation

/// Settings > Agents: one row per agent mcpock reads, saying whether its settings file already has
/// an "mcpock" entry, with the line to paste in by hand. Nothing here writes: Connect and Remove
/// are `AgentConnector` (23 Dec 2026).
struct AgentHost: Identifiable, Sendable {
    enum Format: Sendable {
        /// `claude mcp add`, run in Terminal; the entry lands in `~/.claude.json`.
        case claudeCode
        /// `{"<top>": {"mcpock": {...}}}`
        case json(top: String, style: JSONStyle)
        /// `[mcp_servers.mcpock]`
        case toml(enabled: Bool)
        /// A YAML section (`extensions:` for Goose, `mcp_servers:` for Hermes).
        case yaml(section: String, style: YAMLStyle)
    }
    enum JSONStyle: Sendable { case standard, vscode, opencode }
    enum YAMLStyle: Sendable { case goose, hermes }

    var id: String
    /// The agent's registry label, also its badge (`AgentBadge.forLabel`).
    var name: String
    /// Its name in a sentence: short for Codex, the new one for Cursor.
    var spokenName: String { id == "cursor" ? AgentBadge.displayLabel(name) : name }
    /// The settings file, from the home folder.
    var file: String
    var format: Format
    /// Where the agent lives when it is on this Mac (any one is enough), from the home folder or absolute.
    var detect: [String]
    /// What to do after adding the line.
    var after: String
    /// Other names the same file may have, read when `file` is not there
    /// (OpenCode's `opencode.jsonc`).
    var alternateFiles: [String] = []

    static let entry = ConnectSnippets.serverName

    static let all: [AgentHost] = [
        AgentHost(id: "claude-code", name: "Claude Code", file: ".claude.json", format: .claudeCode,
                  detect: [".claude", ".local/bin/claude", "/opt/homebrew/bin/claude"], after: "Start a new Claude Code session."),
        AgentHost(id: "claude-desktop", name: "Claude Desktop", file: "Library/Application Support/Claude/claude_desktop_config.json",
                  format: .json(top: "mcpServers", style: .standard), detect: ["/Applications/Claude.app", "Library/Application Support/Claude"],
                  after: "Quit and open Claude Desktop again."),
        AgentHost(id: "cursor", name: "Cursor", file: ".cursor/mcp.json", format: .json(top: "mcpServers", style: .standard),
                  detect: ["/Applications/Grok Build.app", "/Applications/Cursor.app", ".cursor"],
                  after: "Grok Build lists it under Customize."),
        AgentHost(id: "vscode", name: "VS Code", file: "Library/Application Support/Code/User/mcp.json", format: .json(top: "servers", style: .vscode),
                  detect: ["/Applications/Visual Studio Code.app", "Library/Application Support/Code"], after: "Start it in VS Code's MCP list (Copilot agent mode)."),
        AgentHost(id: "windsurf", name: "Windsurf", file: ".codeium/windsurf/mcp_config.json", format: .json(top: "mcpServers", style: .standard),
                  detect: ["/Applications/Windsurf.app", ".codeium/windsurf"], after: "Refresh Windsurf's MCP servers."),
        AgentHost(id: "devin-desktop", name: "Devin Desktop", file: ".config/devin/mcp_config.json",
                  format: .json(top: "mcpServers", style: .standard),
                  detect: ["/Applications/Devin.app", ".config/devin"], after: "Quit and open Devin Desktop again."),
        AgentHost(id: "antigravity", name: "Antigravity", file: ".gemini/config/mcp_config.json",
                  format: .json(top: "mcpServers", style: .standard),
                  detect: ["/Applications/Antigravity.app", ".gemini/antigravity-cli", ".gemini/config/mcp_config.json"],
                  after: "Refresh the MCP servers in Antigravity's Settings > Customizations."),
        AgentHost(id: "codex", name: "Codex", file: ".codex/config.toml", format: .toml(enabled: false),
                  detect: [".codex", "/opt/homebrew/bin/codex", ".local/bin/codex", "/Applications/Codex.app"], after: "Start a new Codex session."),
        AgentHost(id: "grok", name: "Grok", file: ".grok/config.toml", format: .toml(enabled: true),
                  detect: [".grok"], after: "Start a new Grok session."),
        AgentHost(id: "opencode", name: "OpenCode", file: ".config/opencode/opencode.json", format: .json(top: "mcp", style: .opencode),
                  detect: [".config/opencode", "/opt/homebrew/bin/opencode"], after: "Start a new OpenCode session.",
                  alternateFiles: [".config/opencode/opencode.jsonc"]),
        AgentHost(id: "goose", name: "Goose", file: ".config/goose/config.yaml", format: .yaml(section: "extensions", style: .goose),
                  detect: [".config/goose", "/Applications/Goose.app"], after: "Start a new Goose session."),
        AgentHost(id: "hermes", name: "Hermes", file: ".hermes/config.yaml", format: .yaml(section: "mcp_servers", style: .hermes),
                  detect: [".hermes"], after: "Restart Hermes."),
        AgentHost(id: "kimi-code", name: "Kimi Code", file: ".kimi-code/mcp.json", format: .json(top: "mcpServers", style: .standard),
                  detect: [".kimi-code"], after: "Start a new Kimi Code session."),
        AgentHost(id: "minimax", name: "MiniMax", file: ".minimax/mcp.json", format: .json(top: "mcpServers", style: .standard),
                  detect: [".minimax"], after: "Start a new MiniMax session."),
        AgentHost(id: "muse-code", name: "Muse Code", file: ".config/muse/settings.json", format: .json(top: "mcpServers", style: .standard),
                  detect: [".config/muse", ".local/bin/muse"], after: "Start a new Muse Code session."),
    ]

    /// `turnedOff`: the entry is there but switched off (`"enabled": false`,
    /// `"disabled": true`), so the agent does not start it (review 2026-10-17 #15).
    enum Status: Equatable, Sendable { case connected, turnedOff, notConnected, notInstalled }

    /// The settings file: `file`, or the first alternate name that exists.
    func fileURL(home: URL) -> URL {
        let fm = FileManager.default
        for name in [file] + alternateFiles {
            let url = home.appendingPathComponent(name)
            if fm.fileExists(atPath: url.path) { return url }
        }
        return home.appendingPathComponent(file)
    }

    /// Connected when the file has an "mcpock" entry that is on; otherwise whether the agent is on this Mac.
    /// Claude Code with mcpock in one project only is not connected everywhere else, so it gets Connect too.
    func status(home: URL) -> Status {
        switch format.isClaudeCode && !hasOwnEntry(home: home) ? .none : entry(home: home) {
        case .on: return .connected
        case .off: return .turnedOff
        case .none, .broken: break
        }
        let fm = FileManager.default
        let here = fm.fileExists(atPath: fileURL(home: home).path)
            || detect.contains { fm.fileExists(atPath: $0.hasPrefix("/") ? $0 : home.appendingPathComponent($0).path) }
        return here ? .notConnected : .notInstalled
    }

    /// `broken`: the entry is there and on, but the program it names is not (the app was moved or
    /// deleted, or sits in the Trash), so it starts nothing.
    enum Entry: Equatable { case none, on, off, broken }

    /// `on` when the program is there. A bare name ("mcpock-mcp") is found by the agent itself.
    private static func on(_ command: String?) -> Entry {
        guard let command, command.hasPrefix("/") else { return .on }
        let real = URL(fileURLWithPath: command).resolvingSymlinksInPath().path
        var isFolder: ObjCBool = false
        let usable = !real.contains("/.Trash/") && !real.contains("/.Trashes/") && !real.contains("/AppTranslocation/")
            && FileManager.default.fileExists(atPath: real, isDirectory: &isFolder) && !isFolder.boolValue
        return usable ? .on : .broken
    }

    /// The file has an entry of ours that Remove can take out, even one that starts nothing. Claude
    /// Code's own list counts, one project's does not: mcpock did not put it there.
    func hasOwnEntry(home: URL) -> Bool {
        guard format.isClaudeCode else { return entry(home: home) != .none }
        guard let text = try? String(contentsOf: fileURL(home: home), encoding: .utf8),
              let root = ServerSwitch.jsonObject(text) as? [String: Any] else { return false }
        return (root["mcpServers"] as? [String: Any])?[Self.entry] != nil
    }

    /// The "mcpock" entry, read the way the scan reads each format (comments in
    /// JSON included), with the same on/off switches the scan honours.
    func entry(home: URL) -> Entry {
        guard let text = try? String(contentsOf: fileURL(home: home), encoding: .utf8) else { return .none }
        switch format {
        case .claudeCode, .json:
            let top: String
            if case .json(let t, _) = format { top = t } else { top = "mcpServers" }
            let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8)))
                ?? (try? JSONSerialization.jsonObject(with: Data(JSONC.plainJSON(text).utf8)))
            guard let root = object as? [String: Any] else { return .none }
            var value = (root[top] as? [String: Any])?[Self.entry]
            // Claude Code at local scope keeps it under projects.<folder>
            // (`claude mcp add` without --scope user): connected all the same (r3 7642).
            if value == nil, case .claudeCode = format, let projects = root["projects"] as? [String: Any] {
                value = projects.values.lazy
                    .compactMap { (($0 as? [String: Any])?["mcpServers"] as? [String: Any])?[Self.entry] }
                    .first
            }
            guard let value else { return .none }
            let fields = value as? [String: Any] ?? [:]
            let off = (fields["enabled"] as? Bool) == false || (fields["disabled"] as? Bool) == true
            return off ? .off : Self.on(fields["command"] as? String ?? (fields["command"] as? [String])?.first)
        case .toml:
            // The TOML reader drops `enabled = false` servers: a table header
            // with no server behind it is one switched off.
            if let fields = MCPServersTOML.servers(fromTOML: text)[Self.entry] { return Self.on(fields["command"] as? String) }
            return text.contains("[mcp_servers.\(Self.entry)]") ? .off : .none
        case .yaml(let section, let style):
            guard let fields = YAMLBlock.entries(in: text, under: section)[Self.entry] else { return .none }
            let enabled = fields["enabled"]?.scalar
            switch style {
            case .goose: return enabled == nil || enabled?.lowercased() == "true" ? Self.on(fields["cmd"]?.scalar) : .off
            case .hermes: return enabled.map(MCPServersYAML.isYAMLFalse) == true ? .off : Self.on(fields["command"]?.scalar)
            }
        }
    }

    // MARK: The line to paste

    /// The entry for this agent, as its file writes it. `helper`: the path of `mcpock-mcp`.
    func setup(helper: String) -> String {
        let json = ConnectSnippets.jsonString(helper)
        switch format {
        case .claudeCode:
            return ConnectSnippets.snippet(.claudeCommand, path: helper)
        case .json(let top, let style):
            let body: String
            switch style {
            case .standard:
                body = "\"command\": \(json),\n      \"args\": []"
            case .vscode:
                body = "\"type\": \"stdio\",\n      \"command\": \(json),\n      \"args\": []"
            case .opencode:
                body = "\"type\": \"local\",\n      \"command\": [\(json)],\n      \"enabled\": true"
            }
            return "{\n  \"\(top)\": {\n    \"\(Self.entry)\": {\n      \(body)\n    }\n  }\n}"
        case .toml(let enabled):
            var lines = ["[mcp_servers.\(Self.entry)]", "command = \(json)", "args = []"]
            if enabled { lines.append("enabled = true") }
            return lines.joined(separator: "\n")
        case .yaml(_, .goose):
            return ConnectSnippets.snippet(.gooseYAML, path: helper)
        case .yaml(_, .hermes):
            return ConnectSnippets.snippet(.hermesYAML, path: helper)
        }
    }
}

extension AgentHost.Format {
    var isClaudeCode: Bool { if case .claudeCode = self { return true } else { return false } }
}

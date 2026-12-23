import Foundation

/// An agent whose MCP servers are set up on the vendor's website, not in a
/// file on this Mac (premium look, 22 Nov, Kika's pick: its own section, one
/// row each). mcpock cannot read or check those servers: the row is a way to
/// the vendor's page, with the names she typed herself if she wants them listed.
struct ManagedOnlineAgent: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    /// Where its servers are managed. Only pages checked against the
    /// vendor's own docs go deeper than the front page.
    let url: String
    /// The agents on this Mac that belong to the same product: the row shows
    /// when one of them is found.
    let localAgents: [String]
    /// The row's tooltip.
    let help: String
    /// What shows the product is on this Mac when none of its agents has a
    /// server here: its app or its own folder. Empty for most.
    var installMarkers: [String] = []
}

enum ManagedOnline {
    static let all: [ManagedOnlineAgent] = [
        ManagedOnlineAgent(id: "grok", name: "Grok web", url: "https://grok.com",
                           localAgents: ["grok", "grok bot"],
                           help: "Grok on the web and its bots keep their servers at grok.com. Opens grok.com."),
        ManagedOnlineAgent(id: "chatgpt", name: "ChatGPT", url: "https://chatgpt.com",
                           localAgents: ["codex"],
                           help: "ChatGPT keeps its connected apps in its own Settings. Opens chatgpt.com."),
        ManagedOnlineAgent(id: "cursor", name: "Grok Build web", url: "https://cursor.com/agents",
                           localAgents: ["cursor"],
                           help: "Grok Build on the web (it was Cursor) takes its servers from the MCP menu at cursor.com/agents."),
        ManagedOnlineAgent(id: "gemini", name: "Gemini", url: "https://gemini.google.com",
                           localAgents: ["gemini", "gemini cli", "antigravity"],
                           help: "Gemini on the web keeps its connected apps in its own Settings. Opens gemini.google.com."),
        // Muse runs on a cloud computer of Meta's: it builds a custom
        // connector there, and nothing on this Mac lists it (looked for in
        // the app's own folders, Muse 18.0). Muse Code, the terminal agent,
        // keeps its servers in a file and is a row of its own.
        ManagedOnlineAgent(id: "muse", name: "Muse", url: "https://muse.ai",
                           localAgents: ["muse code", "muse"],
                           help: "Muse keeps its connectors, also the custom ones, on Meta's cloud computer: "
                               + "in Muse, Settings > Connectors. Opens muse.ai.",
                           installMarkers: ["/Applications/Muse.app", "~/Applications/Muse.app", "~/.config/muse"]),
    ]

    /// The rows to show: the products with an agent on this Mac (one with a
    /// server here, or its app or folder), in the table's order; none when
    /// she turned the section off.
    static func shown(
        localAgents: [String], enabled: Bool,
        exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> [ManagedOnlineAgent] {
        guard enabled else { return [] }
        let found = Set(localAgents.map { AgentBadge.agentName(fromLabel: $0).lowercased() })
        return all.filter { agent in
            agent.localAgents.contains(where: found.contains)
                || agent.installMarkers.contains { exists(($0 as NSString).expandingTildeInPath) }
        }
    }

    /// "notion, canva ,  " as she typed it: the names, trimmed, no blanks, no repeats.
    static func names(_ text: String) -> [String] {
        servers(text).map(\.name)
    }

    /// The same text as servers: a name may be followed by its address
    /// ("bridge https://example.com/mcp"), and an address alone is named
    /// after its host. Only http and https count as an address; anything
    /// else stays part of the name.
    static func servers(_ text: String) -> [ManagedOnlineServer] {
        var seen = Set<String>()
        return text.split(whereSeparator: { $0 == "," || $0.isNewline }).compactMap { piece in
            var words = piece.split(whereSeparator: \.isWhitespace).map(String.init)
            var address: String?
            if let index = words.firstIndex(where: { ManagedOnlineServer.host(of: $0) != nil }) {
                address = words.remove(at: index)
            }
            // "bridge = https://…" and "bridge: https://…" read the same.
            var name = words.joined(separator: " ")
            while let last = name.last, last == "=" || last == ":" || last.isWhitespace { name.removeLast() }
            if name.isEmpty { name = address.flatMap(ManagedOnlineServer.host(of:)) ?? "" }
            guard !name.isEmpty, seen.insert(name.lowercased()).inserted else { return nil }
            return ManagedOnlineServer(name: name, url: address)
        }
    }

    /// Asks one typed address the way mcpock asks any remote server, with no
    /// key and no header of its own.
    static func check(_ server: ManagedOnlineServer) async -> ManagedOnlineCheck? {
        guard let url = server.url else { return nil }
        let config = ServerConfig(
            id: "managed-online:\(server.id)", name: server.name, source: ServerSource(label: "Managed online"),
            projectPath: nil, transport: .http, command: nil, args: [], env: [:], url: url, headers: [:])
        return ManagedOnlineCheck(await HTTPProbe.probe(config: config, fetchTools: false))
    }
}

/// One thing she typed for an agent managed online: a server's name and,
/// when she gave one, its address.
struct ManagedOnlineServer: Identifiable, Equatable, Sendable {
    let name: String
    /// As typed. It may carry a key in its path, so only `host` is shown.
    let url: String?

    var id: String { name.lowercased() }
    var host: String? { url.flatMap(Self.host(of:)) }

    /// The host of an http or https address, or nil for anything else.
    static func host(of text: String) -> String? {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = url.host, !host.isEmpty else { return nil }
        return host
    }
}

/// What a typed address answered. A server that asks for a key counts as
/// answering: the key stays with the agent that uses it, and mcpock has none.
struct ManagedOnlineCheck: Equatable, Sendable {
    enum State: Equatable, Sendable { case answers, asksForKey, notAnswering }

    let state: State
    /// Why it did not answer, in the check's own short words.
    let reason: String?

    init(state: State, reason: String? = nil) {
        self.state = state
        self.reason = reason
    }

    init(_ result: ProbeResult) {
        if result.state == .healthy {
            self.init(state: .answers)
        } else if result.needsAttention {
            self.init(state: .asksForKey)
        } else {
            self.init(state: .notAnswering, reason: result.failureReason)
        }
    }

    var mark: HealthState { state == .notAnswering ? .broken : .healthy }
    var word: String { state == .notAnswering ? "Not answering" : "Answers" }
    var isProblem: Bool { state == .notAnswering }

    /// The row's tooltip: what mcpock asked and what came back.
    func help(server: ManagedOnlineServer, agent: String) -> String {
        let at = server.host.map { " at \($0)" } ?? ""
        let first = "\(server.name), a server \(agent) reaches\(at). mcpock asked it with no key."
        switch state {
        case .answers: return first + "\nIt answers."
        case .asksForKey: return first + "\nIt answers and asks for a key, which stays with \(agent)."
        case .notAnswering: return first + "\nIt did not answer" + (reason.map { ": \($0)" } ?? ".")
        }
    }
}

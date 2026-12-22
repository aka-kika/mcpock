import Foundation

/// The live map (redesign, 22 Dec 2026, Kika's pick from the floating
/// prototype: "I love it it's wayyyy better ... the map is good enough").
/// The panel shows the agents on the left and every server as a small logo
/// square on the right; a line joins an agent to each server it declares.
/// Servers an agent has only inside project folders, the claude.ai account's
/// connectors and the servers she typed for an agent managed online stand in
/// small labeled groups under the main squares, never as agents of their own
/// (her word on folders under Claude Code: "it's cluster").
///
/// Pure, so `MapModelTests` covers what goes where. Since Kika's pick of
/// 22 Dec 2026 the panel draws it as one list (`PanelServerList`).
struct MapModel: Equatable, Sendable {
    enum AgentKind: Equatable, Sendable {
        /// An agent with a config file on this Mac.
        case local
        /// The claude.ai account, whose connectors Claude Code lists.
        case account
        /// An agent managed on its vendor's website (`ManagedOnline`).
        case online
    }

    struct Agent: Identifiable, Equatable, Sendable {
        /// The source label for a local agent (`AgentSection.agent`),
        /// `MapModel.accountID`, or `"online:" + ManagedOnlineAgent.id`.
        let id: String
        let name: String
        let kind: AgentKind
        /// Broken when one of its servers is, degraded when one needs her
        /// otherwise, nil while all is calm (`AgentSections.mark`).
        let mark: HealthState?
        /// Its squares, in the map's order.
        let squares: [String]
        /// The label its badge is looked up by (`AgentBadge.forLabel`).
        let badgeLabel: String
    }

    enum SquareKind: Equatable, Sendable {
        case server
        case connector
        /// A name she typed for an agent managed online.
        case online
    }

    struct Square: Identifiable, Equatable, Sendable {
        /// `"s:" + server name`, `"c:" + connector name`, `"o:" + agent id + ":" + name`.
        let id: String
        let name: String
        let kind: SquareKind
        /// The mark it wears (`HealthMark.markState`, or the connector's own).
        let state: HealthState
        /// It is in Needs you.
        let needsYou: Bool
        /// The agents joined to it, by `Agent.id`.
        let agents: [String]
        /// The project folders it is declared in, when every declaration
        /// belongs to one; empty for a server an agent has everywhere.
        let folders: [String]
        /// For the logo: the server's launch targets, or the connector's host.
        let targets: [String]
    }

    /// A block of squares on the right. The first is the main one, with no title.
    struct Group: Identifiable, Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            case everywhere
            case folder(path: String)
            case account
            case online(agent: String)
        }

        let kind: Kind
        /// "ISRAEL", "claude.ai", "ChatGPT"; nil for the main block.
        let title: String?
        let squares: [String]

        var id: String {
            switch kind {
            case .everywhere: return "everywhere"
            case .folder(let path): return "folder:" + path
            case .account: return "account"
            case .online(let agent): return "online:" + agent
            }
        }
    }

    static let accountID = "claude.ai account"
    static let accountName = "Claude account"
    static let accountGroupTitle = "claude.ai"

    var agents: [Agent]
    var squares: [String: Square]
    var groups: [Group]
    /// Needs you, in order: servers by rank, then connectors, then typed addresses.
    var needs: [String]

    static let empty = MapModel(agents: [], squares: [:], groups: [], needs: [])

    var orderedSquares: [Square] { groups.flatMap(\.squares).compactMap { squares[$0] } }

    /// One managed-online agent as the map takes it.
    struct OnlineInput: Equatable, Sendable {
        let agent: ManagedOnlineAgent
        let servers: [ManagedOnlineServer]
        let checks: [String: ManagedOnlineCheck]
    }

    static func serverID(_ name: String) -> String { "s:" + name }
    static func connectorID(_ name: String) -> String { "c:" + name }
    static func onlineAgentID(_ id: String) -> String { "online:" + id }
    static func onlineSquareID(agent: String, name: String) -> String { "o:" + agent + ":" + name }

    /// The folder's own name: "ISRAEL" for `/Users/k/ISRAEL`.
    static func folderName(_ path: String) -> String {
        let name = (path as NSString).lastPathComponent
        return name.isEmpty ? path : name
    }

    static func build(
        groups serverGroups: [ServerGroup],
        sections: [AgentSection],
        connectors: [ClaudeConnector] = [],
        online: [OnlineInput] = []
    ) -> MapModel {
        var squares: [String: Square] = [:]
        var agentSquares: [String: [String]] = [:]

        // Servers.
        for group in serverGroups {
            let id = serverID(group.name)
            let folders = folderPaths(of: group)
            var agents: [String] = []
            for source in group.sources where !agents.contains(source.agent) {
                agents.append(source.agent)
            }
            squares[id] = Square(
                id: id, name: group.name, kind: .server,
                state: HealthMark.markState(for: group),
                needsYou: PanelSections.needsYou(group),
                agents: agents, folders: folders,
                targets: group.sources.map(\.target)
            )
        }
        let rank: (ServerGroup) -> Int = { PanelSections.needsYouRank($0) ?? 100 }
        let byName = Dictionary(serverGroups.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        func serverOrder(_ a: Square, _ b: Square) -> Bool {
            let (ra, rb) = (byName[a.name].map(rank) ?? 100, byName[b.name].map(rank) ?? 100)
            if ra != rb { return ra < rb }
            if a.agents.count != b.agents.count { return a.agents.count > b.agents.count }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        let servers = squares.values.filter { $0.kind == .server }
        let everywhere = servers.filter { $0.folders.isEmpty }.sorted(by: serverOrder).map(\.id)

        // Folder blocks: a server in two folders stands in the first; the
        // folder's card lists it under both. Biggest folder first.
        var byFolder: [String: [Square]] = [:]
        for square in servers where !square.folders.isEmpty {
            byFolder[square.folders[0], default: []].append(square)
        }
        var folderGroups: [Group] = []
        for (path, list) in byFolder {
            let ids: [String] = list.sorted(by: serverOrder).map(\.id)
            folderGroups.append(Group(kind: .folder(path: path), title: folderName(path), squares: ids))
        }
        folderGroups.sort { (a: Group, b: Group) -> Bool in
            if a.squares.count != b.squares.count { return a.squares.count > b.squares.count }
            let (ta, tb) = (a.title ?? "", b.title ?? "")
            return ta.localizedStandardCompare(tb) == .orderedAscending
        }

        // Agents with a file on this Mac, in the Agents tab's order.
        var agents: [Agent] = sections.map { section in
            Agent(id: section.agent, name: section.displayName, kind: .local,
                  mark: AgentSections.mark(for: section), squares: [], badgeLabel: section.agent)
        }

        // The claude.ai account.
        var accountGroup: Group?
        if !connectors.isEmpty {
            var ids: [String] = []
            for connector in connectors {
                let id = connectorID(connector.name)
                ids.append(id)
                squares[id] = Square(id: id, name: connector.name, kind: .connector, state: connector.mark,
                                     needsYou: connector.needsYou, agents: [accountID], folders: [],
                                     targets: connector.host.isEmpty ? [] : ["https://" + connector.host])
            }
            let ordered = ids.sorted { a, b in
                let (sa, sb) = (squares[a]!, squares[b]!)
                if sa.needsYou != sb.needsYou { return sa.needsYou }
                return sa.name.localizedStandardCompare(sb.name) == .orderedAscending
            }
            accountGroup = Group(kind: .account, title: accountGroupTitle, squares: ordered)
            let mark: HealthState? = connectors.contains { $0.state == .failing } ? .broken
                : connectors.contains(where: \.needsYou) ? .degraded : nil
            agents.append(Agent(id: accountID, name: accountName, kind: .account, mark: mark, squares: [],
                                badgeLabel: "Claude"))
        }

        // Agents managed online, with the names she typed.
        var onlineGroups: [Group] = []
        for input in online {
            let agentID = onlineAgentID(input.agent.id)
            var ids: [String] = []
            var worst: HealthState?
            for server in input.servers {
                let id = onlineSquareID(agent: input.agent.id, name: server.name)
                let check = server.url.flatMap { input.checks[$0] }
                let state: HealthState
                switch check?.state {
                case .answers?, .asksForKey?: state = .healthy
                case .notAnswering?: state = .broken
                case nil: state = server.host == nil ? .selfManaged : .unknown
                }
                if state == .broken { worst = .broken }
                ids.append(id)
                squares[id] = Square(id: id, name: server.name, kind: .online, state: state,
                                     needsYou: state == .broken, agents: [agentID], folders: [],
                                     targets: server.url.map { [$0] } ?? [])
            }
            // With nothing typed it would be a name with no lines: it stays
            // in Settings > Agents, off the map.
            guard !ids.isEmpty else { continue }
            agents.append(Agent(id: agentID, name: input.agent.name, kind: .online, mark: worst, squares: [],
                                badgeLabel: input.agent.name))
            onlineGroups.append(Group(kind: .online(agent: input.agent.id), title: input.agent.name, squares: ids))
        }

        var blocks = [Group(kind: .everywhere, title: nil, squares: everywhere)]
        blocks += folderGroups
        if let accountGroup { blocks.append(accountGroup) }
        blocks += onlineGroups

        // Each agent's squares, in the map's order.
        for id in blocks.flatMap(\.squares) {
            for agent in squares[id]?.agents ?? [] { agentSquares[agent, default: []].append(id) }
        }
        agents = agents.map { agent in
            Agent(id: agent.id, name: agent.name, kind: agent.kind, mark: agent.mark,
                  squares: agentSquares[agent.id] ?? [], badgeLabel: agent.badgeLabel)
        }

        let serverNeeds = serverGroups.filter(PanelSections.needsYou)
            .sorted { rank($0) != rank($1) ? rank($0) < rank($1) : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map { serverID($0.name) }
        let otherNeeds = blocks.dropFirst().flatMap(\.squares)
            .filter { squares[$0]?.needsYou == true && squares[$0]?.kind != .server }
        return MapModel(agents: agents, squares: squares, groups: blocks, needs: serverNeeds + otherNeeds)
    }

    /// The folders a server is declared in, when every declaration has one
    /// (`ShortReason.folderNote`'s rule): first seen first.
    static func folderPaths(of group: ServerGroup) -> [String] {
        guard !group.sources.isEmpty, group.sources.allSatisfy({ $0.folder != nil }) else { return [] }
        var seen: [String] = []
        for folder in group.sources.compactMap(\.folder) where !seen.contains(folder) { seen.append(folder) }
        return seen
    }

    /// Every server declared in this folder, also those standing in another
    /// folder's block.
    func squares(inFolder path: String) -> [Square] {
        orderedSquares.filter { $0.folders.contains(path) }
    }

    // MARK: - What a press lights up

    /// The squares and agents that stay lit while `selection` is pressed;
    /// nil when nothing is (everything is lit).
    func lit(_ selection: MapSelection?) -> (agents: Set<String>, squares: Set<String>)? {
        guard let selection else { return nil }
        switch selection {
        case .agent(let id):
            return ([id], Set(agents.first { $0.id == id }?.squares ?? []))
        case .square(let id):
            return (Set(squares[id]?.agents ?? []), [id])
        case .folder(let path):
            let inFolder = squares(inFolder: path)
            return (Set(inFolder.flatMap(\.agents)), Set(inFolder.map(\.id)))
        }
    }

    /// The lines to draw: every line of a pressed thing, else only those to a
    /// square that needs her.
    func lines(for selection: MapSelection?) -> [(agent: String, square: String, lit: Bool)] {
        let lit = self.lit(selection)
        var out: [(String, String, Bool)] = []
        for agent in agents {
            for id in agent.squares {
                guard let square = squares[id] else { continue }
                let on: Bool
                if let lit {
                    switch selection {
                    case .agent(let a)?: on = a == agent.id
                    case .square(let s)?: on = s == id
                    case .folder?: on = lit.squares.contains(id)
                    case nil: on = false
                    }
                } else {
                    on = false
                }
                if on || square.needsYou { out.append((agent.id, id, on)) }
            }
        }
        return out
    }
}

/// What she pressed on the map: its card opens beside the panel.
enum MapSelection: Equatable, Hashable, Sendable {
    case agent(String)
    case square(String)
    case folder(String)
}

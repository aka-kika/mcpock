import Foundation
import os

/// Builds the status file agents read through `mcpock-mcp` (round 7) from the
/// monitor's snapshots. Pure, so `StatusSnapshotTests` checks the wording and,
/// above all, that no env value, header value or secret-looking argument ever
/// reaches the file.
enum StatusSnapshot {
    static func build(
        servers: [ServerSnapshot],
        isHidden: (String) -> Bool,
        isPinned: (String) -> Bool,
        acknowledged: [String: [String]] = [:],
        sessionDrops: [String: [SessionDrop]] = [:],
        toolBaselines: [String: ToolBaseline] = [:],
        checking: Bool,
        firstCheckDone: Bool,
        interval: ProbeInterval,
        now: Date,
        /// Per row: the tools each declaration's agent hides (Part 2). Nil
        /// leaves them out (tests, demo).
        hiddenTools: ((ServerGroup) -> [String: Set<String>])? = nil,
        /// Per row: each tool's calls in the Usage window (1.16), the card's
        /// own numbers. Nil when Usage counts are off or not read yet.
        toolUsage: ((ServerGroup) -> [String: ToolUsage]?)? = nil,
        /// Per row: the agents whose calls no reader can count.
        uncountedAgents: ((ServerGroup) -> [String])? = nil,
        usageWindow: UsageWindow = .off,
        /// What agents asked with mcpock_ask and what became of it (1.16).
        asks: [AskRecord]? = nil,
        pid: Int32 = ProcessInfo.processInfo.processIdentifier,
        appVersion: String = MCPJSONRPC.clientVersion
    ) -> MCPockStatus {
        // The panel's own groups (review 2026-10-30, db82): without the drops
        // the files said "fine" for a server the panel says was lost.
        let groups = HealthMonitor.groupByName(servers, acknowledged: acknowledged, sessionDrops: sessionDrops,
                                               toolBaselines: toolBaselines)
        let byID = Dictionary(servers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let hiddenNames = Set(groups.filter { HealthMonitor.staysHidden($0, isHidden: isHidden($0.name)) }.map(\.name))
        let staysHidden = { (group: ServerGroup) in hiddenNames.contains(group.name) }
        let visible = groups.filter { !staysHidden($0) }

        let entries = groups.map { group in
            var entry = server(group, byID: byID, hidden: staysHidden(group), pinned: isPinned(group.name))
            let hiddenHere = hiddenTools?(group)
            entry.hiddenTools = hiddenHere.flatMap { Self.hiddenByAgent(group, $0) }
            // Without the tools no agent with the server on sees (22 Dec 2026:
            // an agent that has it off, or can't hide tools, no longer counts
            // as one that hides).
            entry.toolListTokens = ToolWatch.tokens(group.tools, without: ToolWatch.unseen(
                group.tools, sources: group.sources, hidden: hiddenHere ?? [:]))
            if let change = group.toolChange {
                // A name that holds a key of this server is never written out.
                let known = group.sources.flatMap { byID[$0.configID].map { SecretMask.knownSecrets(of: $0.config) } ?? [] }
                let mask = { (names: [String]) in names.map { SecretMask.hideKnown($0, known: known) } }
                entry.toolsChanged = MCPockStatus.ToolsChanged(since: change.since, added: mask(change.added),
                                                              removed: mask(change.removed), changed: mask(change.changed))
            }
            if usageWindow != .off, let usage = toolUsage?(group) {
                entry.toolCalls = Self.toolCalls(tools: group.tools.map(\.name), usage: usage, now: now)
                entry.uncountedAgents = uncountedAgents.map { $0(group) }.flatMap { $0.isEmpty ? nil : $0 }
            }
            // A tool whose name holds a known secret is written under its
            // masked name everywhere (second look 12 Dec, Muse 2).
            let shown = Dictionary(group.tools.compactMap { tool in tool.maskedName.map { (tool.name, $0) } },
                                   uniquingKeysWith: { first, _ in first })
            if !shown.isEmpty {
                entry.hiddenTools = entry.hiddenTools?.mapValues { $0.map { shown[$0] ?? $0 } }
                entry.toolCalls = entry.toolCalls?.map { var row = $0; row.name = shown[row.name] ?? row.name; return row }
            }
            return entry
        }
        // Counts and per-agent rows cover what the panel lists, so they agree
        // with the problems list and the widgets (review 2026-10-16 #6).
        let shown = entries.filter { !$0.hidden }
        let counts = MCPockStatus.Counts(
            total: shown.count,   // the shown rows, like every other count (r3 09ec)
            broken: shown.filter { $0.status == "broken" }.count,
            slow: shown.filter { $0.status == "slow" }.count,
            needsSignIn: shown.filter { $0.status == "needs sign-in" }.count,
            differs: shown.filter { $0.status == "set up differently" }.count,
            checking: shown.filter { $0.status == "checking" }.count,
            fine: shown.filter { $0.status == "fine" }.count,
            paused: shown.filter { $0.status == "paused" }.count,
            selfManaged: shown.filter { $0.status == "managed by its app" }.count,
            hidden: groups.count - visible.count,
            needsAppOpen: shown.filter { $0.needsApp != nil }.count,
            lostInSession: shown.filter { $0.status == lostStatus }.count,
            notChecked: shown.filter { $0.status == notCheckedStatus }.count,
            turnedOff: shown.filter { $0.status == offStatus }.count
        )
        // Round 8 (widgets): the Agents tab's own rows, same order it uses
        // (worst first, aka last) — `AgentSections.build` is already pure and
        // already what the tab itself calls.
        let perAgent = AgentSections.build(groups: visible).map { section in
            MCPockStatus.AgentStatus(
                name: section.displayName,
                serverCount: section.servers.count,
                problemCount: section.problems.count,
                fineCount: section.fineCount,
                brokenCount: section.brokenCount,
                offCount: section.offCount
            )
        }
        return MCPockStatus(
            schema: MCPockStatus.currentSchema,
            generated: now,
            appVersion: appVersion,
            pid: pid,
            checking: checking,
            firstCheckDone: firstCheckDone,
            checkEverySeconds: interval.rawValue,
            summary: PanelText.summary(visible, firstPass: !firstCheckDone),
            counts: counts,
            servers: entries,
            perAgent: perAgent,
            usageWindow: usageWindow.statusWords,
            asks: asks.flatMap { $0.isEmpty ? nil : $0 }
        )
    }

    /// Every tool of the row with its calls and last day, most used first,
    /// then the rest in the server's order (the card's order).
    static func toolCalls(tools: [String], usage: [String: ToolUsage], now: Date,
                          calendar: Calendar = .current) -> [MCPockStatus.ToolCalls] {
        let today = UsageStore.dayIndex(for: now, calendar: calendar)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        var seen = Set<String>()
        let rows = tools.filter { seen.insert($0).inserted }.map { tool -> MCPockStatus.ToolCalls in
            let entry = usage[UsageStore.toolKey(tool)]
            let last = entry?.lastDay.flatMap { calendar.date(byAdding: .day, value: $0 - today, to: now) }
            return MCPockStatus.ToolCalls(name: tool, calls: entry?.calls ?? 0, lastUsed: last.map(formatter.string(from:)))
        }
        let order = Dictionary(rows.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { first, _ in first })
        return rows.sorted { a, b in
            if a.calls != b.calls { return a.calls > b.calls }
            return order[a.name, default: 0] < order[b.name, default: 0]
        }
    }

    /// A `${VAR}` mcpock can't fill, or a sign-in its agent holds: calm in the
    /// panel, so never a problem here (review 2026-10-30, fe94); only counted.
    static let notCheckedStatus = "not checked"

    /// Switched off in every agent that has it (1.14).
    static let offStatus = "turned off"

    /// A config entry with no command or url.
    static let badConfigStatus = "bad config"

    /// A server an open Claude Code session lost: it needs /mcp there (1.12).
    static let lostStatus = "lost in an open Claude Code session"

    /// "broken", "slow", "needs sign-in", "set up differently", "fine",
    /// "checking", "paused", "managed by its app".
    static func statusWords(_ group: ServerGroup) -> String {
        switch group.state {
        case .broken: return "broken"
        case .degraded:
            if group.needsSignIn { return "needs sign-in" }
            if group.notCheckedHere { return notCheckedStatus }
            return group.incompleteConfig ? badConfigStatus : "slow"
        case .healthy:
            if group.droppedInSession { return lostStatus }
            return group.differsNeedsAttention ? "set up differently" : "fine"
        case .unknown: return "checking"
        case .paused: return "paused"
        case .selfManaged: return "managed by its app"
        case .needsApp: return "needs \(group.needsAppName ?? "its app") open"
        case .off: return offStatus
        }
    }

    /// One row as the status file holds it, secrets masked. Also what the
    /// ⌘C on a fine row and "Ask an Agent" build on (1.5.3), so the
    /// clipboard gets exactly the status file's masking.
    /// Declaration id -> tools, as agent display name -> sorted tools; nil
    /// when nothing is hidden.
    static func hiddenByAgent(_ group: ServerGroup, _ hidden: [String: Set<String>]) -> [String: [String]]? {
        var result: [String: Set<String>] = [:]
        for source in group.sources {
            guard let tools = hidden[source.configID], !tools.isEmpty else { continue }
            result[AgentBadge.displayLabel(source.label), default: []].formUnion(tools)
        }
        return result.isEmpty ? nil : result.mapValues { $0.sorted() }
    }

    static func server(
        _ group: ServerGroup,
        byID: [String: ServerSnapshot],
        hidden: Bool,
        pinned: Bool
    ) -> MCPockStatus.Server {
        let status = statusWords(group)
        let oddLabels = Set(group.differs.map(\.label))
        let sources = group.sources.map { source -> MCPockStatus.Source in
            let config = byID[source.configID]?.config
            let known = config.map(SecretMask.knownSecrets(of:)) ?? []
            let target: String
            if let config {
                target = config.transport == .stdio
                    ? SecretMask.commandLine(command: config.command, args: config.args, known: known)
                    : SecretMask.url(config.url ?? "", known: known)
            } else {
                // No config to read the parts from: mask the joined line as text.
                target = SecretMask.scrub(source.target)
            }
            return MCPockStatus.Source(
                agent: AgentBadge.displayLabel(source.label),
                configPath: source.path,
                transport: source.transport.rawValue,
                target: target,
                envNames: source.envKeys,
                headerNames: source.headerKeys,
                state: source.state.rawValue,
                failure: source.failureReason.map { SecretMask.scrub($0, known: known) },
                differs: oddLabels.contains(source.label)
            )
        }
        var paths: [String] = []
        for source in group.sources where !source.path.isEmpty && !paths.contains(source.path) {
            paths.append(source.path)
        }
        let allKnown = group.sources.compactMap { byID[$0.configID]?.config }
            .flatMap(SecretMask.knownSecrets(of:))
        return MCPockStatus.Server(
            name: group.name,
            state: group.state.rawValue,
            status: status,
            needsAttention: ["broken", "slow", "needs sign-in", "set up differently", badConfigStatus, lostStatus].contains(status),
            // "Off in Cursor" is not a reason: it travels as `offIn`.
            reason: ShortReason.line(for: group, toolNote: false).flatMap { $0 == ShortReason.offNote(for: group) ? nil : $0 }
                .map { SecretMask.scrub($0, known: allKnown) },
            nextStep: NextStep.line(for: group),
            hidden: hidden,
            pinned: pinned,
            transports: CardText.transports(of: group).components(separatedBy: " / ").filter { !$0.isEmpty },
            toolCount: group.tools.count,
            tools: group.tools.map(\.displayName),
            lastChecked: group.lastChecked,
            agents: group.agents.map { AgentBadge.displayLabel($0) },
            configPaths: paths,
            differs: group.isDiffering ? SecretMask.scrub(CardText.differsSentence(for: group), known: allKnown) : nil,
            differsOnPurpose: group.isDifferentOnPurpose
                ? SecretMask.scrub(CardText.onPurposeSentence(for: group), known: allKnown) : nil,
            note: group.state == .healthy ? CardText.slowStartNote(group.slowStartSeconds) : nil,
            needsApp: group.state == .needsApp ? (group.needsAppName ?? "its app") : nil,
            offIn: group.offLabels.isEmpty ? nil : group.offLabels.map { AgentBadge.displayLabel($0) },
            sources: sources
        )
    }
}

/// Writes the status file (and a Markdown copy for agents without MCP) a
/// moment after the monitor's results change, coalescing the burst of
/// changes a probe cycle makes into one write. The file is written atomically,
/// off the main thread.
@MainActor
final class StatusWriter {
    let directory: URL
    private var pending: Task<Void, Never>?
    /// Writes run one at a time, in the order they were queued, and a write
    /// that a newer snapshot already passed is skipped (r3 09ec).
    private let queue = DispatchQueue(label: "mcpock.status-writer", qos: .utility)
    private var lastQueued = 0
    private let order = WriteOrder()

    /// Remembers the newest snapshot number written; an older one never lands after it.
    final class WriteOrder: @unchecked Sendable {
        private let newest = OSAllocatedUnfairLock(initialState: 0)
        /// True when `number` may be written (nothing newer has been).
        func claim(_ number: Int) -> Bool {
            newest.withLock { latest in
                guard number > latest else { return false }
                latest = number
                return true
            }
        }
    }
    /// After each write: nil when it worked, else why it failed. A failed
    /// write used to be dropped, and agents read old results with nothing
    /// saying so (review 2026-10-20, f341).
    var onWrite: ((String?) -> Void)?
    /// How long to wait for more changes before writing.
    static let delay: Duration = .milliseconds(800)

    init(directory: URL = MCPockStatus.defaultDirectory()) {
        self.directory = directory
    }

    var statusURL: URL { directory.appendingPathComponent(MCPockStatus.fileName) }

    /// Write soon. `make` runs on the main actor when the write happens, so it
    /// sees the latest state, not the state at the first change.
    func schedule(_ make: @escaping @MainActor () -> MCPockStatus?) {
        guard pending == nil else { return }
        pending = Task { [weak self] in
            try? await Task.sleep(for: Self.delay)
            guard let self else { return }
            self.pending = nil
            guard let status = make() else { return }
            let directory = self.directory
            self.lastQueued += 1
            let number = self.lastQueued
            let order = self.order
            let failure = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
                self.queue.async {
                    guard order.claim(number) else { return done.resume(returning: nil) }
                    do {
                        try Self.write(status, to: directory)
                        done.resume(returning: nil)
                    } catch {
                        done.resume(returning: error.localizedDescription)
                    }
                }
            }
            self.onWrite?(failure)
        }
    }

    nonisolated static func write(_ status: MCPockStatus, to directory: URL) throws {
        try ensurePrivateDirectory(directory)
        let json = try MCPockStatus.encoder().encode(status)
        try writePrivate(json, to: directory.appendingPathComponent(MCPockStatus.fileName))
        let markdown = markdown(status)
        try writePrivate(Data(markdown.utf8), to: directory.appendingPathComponent(MCPockStatus.markdownFileName))
    }

    /// The folder, mode 0700, fixed if it already exists with a wider mode
    /// (r3 247f): server names and error text are for this user only.
    nonisolated static func ensurePrivateDirectory(_ directory: URL) throws {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    }

    /// Atomic write, then mode 0600. The folder is 0700, so the file is never
    /// readable by others in between (r3 247f).
    nonisolated static func writePrivate(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// `status.md`: the same text `mcpock_problems` returns, for an agent that
    /// can read a file but has no MCP.
    nonisolated static func markdown(_ status: MCPockStatus) -> String {
        var lines = ["# mcpock status", ""]
        lines.append("Written \(ISO8601DateFormatter().string(from: status.generated)) by mcpock \(status.appVersion). "
            + "Rewritten whenever its results change.")
        lines.append("")
        lines.append(contentsOf: StatusReport.problemLines(status, now: status.generated))
        return lines.joined(separator: "\n") + "\n"
    }
}

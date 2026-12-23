import WidgetKit

/// One entry: the widgets show one moment in time, not a schedule of future
/// states (mcpock can't predict what a server will do next). `snapshot` is
/// `nil` when the app hasn't written one yet — first install, or before its
/// first check finishes.
struct MCPockWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: MCPockWidgetSnapshot?
}

/// One for the widget's three sizes: read the App Group snapshot, show it, and
/// come back in about 15 minutes even if nothing prompted a sooner reload
/// (`WidgetReloadPolicy` in the app calls `WidgetCenter.reloadAllTimelines()`
/// on a real change; this is just the fallback so a widget never goes stale
/// for good if that call is missed).
struct MCPockTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> MCPockWidgetEntry {
        MCPockWidgetEntry(date: .now, snapshot: .placeholderSample)
    }

    func getSnapshot(in context: Context, completion: @escaping (MCPockWidgetEntry) -> Void) {
        let snapshot = context.isPreview ? .placeholderAllFine : currentSnapshot()
        completion(MCPockWidgetEntry(date: .now, snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MCPockWidgetEntry>) -> Void) {
        let snapshot = currentSnapshot()
        var entries = [MCPockWidgetEntry(date: .now, snapshot: snapshot)]
        // A second entry for the moment the snapshot turns stale (r3 7183), so a
        // widget greys out on its own even if mcpock never writes again.
        if let snapshot {
            let staleAt = snapshot.generated.addingTimeInterval(snapshot.staleAfter + 1)
            if staleAt > .now { entries.append(MCPockWidgetEntry(date: staleAt, snapshot: snapshot)) }
        }
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 15, to: .now) ?? .now.addingTimeInterval(900)
        completion(Timeline(entries: entries, policy: .after(nextRefresh)))
    }

    private func currentSnapshot() -> MCPockWidgetSnapshot? {
        guard let container = AppGroup.containerURL else { return nil }
        return WidgetSnapshotStore.read(from: container)
    }
}

extension MCPockWidgetSnapshot {
    /// Sample data for the widget gallery and Xcode previews — never written
    /// anywhere, never read from a real file.
    static let placeholderSample = MCPockWidgetSnapshot(
        generated: .now.addingTimeInterval(-120),
        checking: false,
        firstCheckDone: true,
        totalServers: 48,
        problemCount: 2,
        fineCount: 44,
        problems: [
            .init(name: "firecrawl", status: "not answering", isBroken: true, agents: ["Claude Code", "Grok Build"]),
            .init(name: "figma", status: "needs sign-in", isBroken: false, agents: ["Grok Build"]),
        ],
        agents: [
            .init(name: "Claude Code", logo: "agent-claudecode", serverCount: 14, problemCount: 1, fineCount: 13, brokenCount: 1),
            .init(name: "Grok Build", logo: "agent-cursor", serverCount: 9, problemCount: 2, fineCount: 7, brokenCount: 1),
            .init(name: "Goose", logo: "agent-goose", serverCount: 12, problemCount: 0, fineCount: 9, offCount: 3),
            .init(name: "Grok", logo: "agent-grok", serverCount: 10, problemCount: 0, fineCount: 10),
            .init(name: "Hermes", logo: "agent-hermesagent", serverCount: 15, problemCount: 0, fineCount: 15),
        ],
        brokenCount: 1,
        inUse: 46,
        toolsOff: 12,
        agentCount: 7,
        toolCount: 312,
        callsPerDay: MCPockWidgetSnapshot.sampleDays,
        callsThisMonth: MCPockWidgetSnapshot.sampleDays.reduce(0, +),
        callsMonthBefore: 4100,
        topServers: [.init(name: "github", calls: 1280, logo: "server-github"),
                     .init(name: "notion", calls: 940, logo: "server-notion"),
                     .init(name: "context7", calls: 610, logo: "server-upstash")]
    )

    /// A month of made-up calls for the gallery: quiet days and busy ones.
    static let sampleDays = [90, 40, 160, 210, 60, 20, 180, 120, 70, 150, 200, 90, 50, 230,
                             110, 30, 190, 170, 40, 140, 220, 80, 260, 60, 50, 200, 70, 90, 150, 120]

    /// The same setup with nothing wrong: the gallery's look (22 Dec 2026).
    static let placeholderAllFine = MCPockWidgetSnapshot(
        generated: .now.addingTimeInterval(-120),
        checking: false,
        firstCheckDone: true,
        totalServers: 48,
        problemCount: 0,
        fineCount: 46,
        problems: [],
        agents: placeholderSample.agents.map {
            var agent = $0
            agent.fineCount += agent.problemCount
            agent.problemCount = 0
            agent.brokenCount = 0
            return agent
        },
        brokenCount: 0,
        inUse: 46,
        toolsOff: 12,
        agentCount: 7,
        toolCount: 312,
        callsPerDay: MCPockWidgetSnapshot.sampleDays,
        callsThisMonth: MCPockWidgetSnapshot.sampleDays.reduce(0, +),
        callsMonthBefore: 4100,
        topServers: [.init(name: "github", calls: 1280, logo: "server-github"),
                     .init(name: "notion", calls: 940, logo: "server-notion"),
                     .init(name: "context7", calls: 610, logo: "server-upstash")]
    )
}

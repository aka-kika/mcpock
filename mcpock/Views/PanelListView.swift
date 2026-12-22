import SwiftUI

// The panel as Kika picked it on 22 Dec 2026, from the clickable prototype
// with her own servers: one list of servers, no tabs, the card beside it.
// On top (her pick B, ideas from RepoBar and Fanito): one line that says if
// anything needs her, the three counts, and the calls of the last days as
// small dot columns.

/// One line in the list: a server, a claude.ai connector, or a name she typed
/// for an agent managed online. Built from `MapModel`, which knows them all.
struct PanelEntry: Identifiable, Equatable {
    let square: MapModel.Square
    var id: String { square.id }
    var name: String { square.name }
    /// Turned off everywhere: dimmed, and folded at the end of the list.
    let isOff: Bool

    /// The list's order (Kika's rule): what needs her first, in the map's
    /// order, then the pinned ones, then the rest by name, then the ones
    /// turned off.
    static func order(_ model: MapModel, groups: [String: ServerGroup],
                      pinned: (String) -> Bool = { _ in false }) -> (needs: [PanelEntry], rest: [PanelEntry], off: [PanelEntry]) {
        let entries = model.squares.values.map { square -> PanelEntry in
            let off = square.kind == .server && (groups[square.name]?.isOffEverywhere ?? false)
            return PanelEntry(square: square, isOff: off && !square.needsYou)
        }
        let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let needs = model.needs.compactMap { byID[$0] }
        let sorted = entries.filter { !$0.square.needsYou }
            .sorted { a, b in
                let pa = a.square.kind == .server && pinned(a.name), pb = b.square.kind == .server && pinned(b.name)
                if pa != pb { return pa }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        return (needs, sorted.filter { !$0.isOff }, sorted.filter(\.isOff))
    }
}

// MARK: - The top

struct PanelTopView: View {
    let model: MapModel
    let overview: PanelOverview
    let checking: Bool
    let window: UsageWindow
    let theme: ThemeColors
    let open: (String) -> Void

    /// How tall the top is, with the calls or without them.
    static func height(hasCalls: Bool) -> CGFloat {
        hasCalls ? 108 : 46
    }

    var hasCalls: Bool { overview.callsPerDay.contains { $0 > 0 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let tone {
                    Circle().fill(tone).frame(width: 8, height: 8)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                }
                titleView
                Spacer(minLength: 8)
                counts
            }
            .frame(height: 18)
            if hasCalls {
                CallsStrip(days: overview.callsPerDay, theme: theme)
                    .frame(height: 30)
                    .padding(.top, 12)
                    .help(callsLine)
                HStack {
                    callsText
                    Spacer()
                    Text("Today")
                        .font(Tokens.noteFont)
                        .foregroundStyle(theme.textTertiary)
                }
                .frame(height: 14)
                .padding(.top, 6)
            }
        }
        .padding(.horizontal, Tokens.edge)
        .padding(.top, 16)
        .padding(.bottom, 12)
        .frame(height: Self.height(hasCalls: hasCalls), alignment: .top)
        .accessibilityElement(children: .contain)
    }

    private var needs: Int { model.needs.count }

    private var tone: Color? {
        if checking && needs == 0 { return nil }
        if needs == 0 { return theme.statusHealthy }
        let broken = model.needs.contains { model.squares[$0]?.state == .broken }
        return broken ? theme.statusBroken : theme.statusDegraded
    }

    @ViewBuilder
    private var titleView: some View {
        let title = Text(titleText)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(theme.textPrimary)
            .lineLimit(1)
            .truncationMode(.middle)
        if needs == 1, let id = model.needs.first {
            Button { open(id) } label: { title }
                .buttonStyle(.plain)
                .help("Show \(model.squares[id]?.name ?? "it")")
        } else {
            title
        }
    }

    private var titleText: String {
        if checking && needs == 0 { return "Checking" }
        switch needs {
        case 0: return "All fine"
        case 1: return "\(model.squares[model.needs[0]]?.name ?? "1") needs you"
        default: return "\(needs) need you"
        }
    }

    /// "40 servers · 393 tools · 8 agents", each number said once.
    private var counts: some View {
        let parts: [(Int, String)] = [
            (overview.inUse, overview.inUse == 1 ? "server" : "servers"),
            (overview.toolsTotal, overview.toolsTotal == 1 ? "tool" : "tools"),
            (overview.agents, overview.agents == 1 ? "agent" : "agents"),
        ]
        return parts.enumerated().reduce(Text("")) { text, item in
            let (index, part) = item
            let number = Text("\(part.0)").fontWeight(.semibold).foregroundColor(theme.textPrimary)
            let word = Text(" \(part.1)").foregroundColor(theme.textTertiary)
            let dot = index == 0 ? Text("") : Text(" \u{00B7} ").foregroundColor(theme.textTertiary)
            return text + dot + number + word
        }
        .font(Tokens.noteFont)
        .lineLimit(1)
        .layoutPriority(1)
    }

    private var total: Int { overview.calls ?? overview.callsPerDay.reduce(0, +) }

    private var callsText: some View {
        (Text(total.formatted()).fontWeight(.semibold).foregroundColor(theme.textPrimary)
            + Text(" " + PanelTopView.callsWords(window: window, count: total)).foregroundColor(theme.textTertiary))
            .font(Tokens.noteFont)
    }

    private var callsLine: String {
        "\(total.formatted()) \(PanelTopView.callsWords(window: window, count: total)), by the agents mcpock can read"
    }

    /// "calls in 30 days", "calls in 7 days", "calls, all time".
    static func callsWords(window: UsageWindow, count: Int) -> String {
        let noun = count == 1 ? "call" : "calls"
        switch window {
        case .allTime: return "\(noun), all time"
        default: return "\(noun) in \(window.days ?? 30) days"
        }
    }
}

/// The calls of each day as a column of up to six small dots, oldest on the
/// left; today's column in ink (Kika's pick B, from Fanito's dot meters).
struct CallsStrip: View {
    let days: [Int]
    let theme: ThemeColors
    static let dots = 6

    static func lit(_ value: Int, max: Int) -> Int {
        guard max > 0 else { return 1 }
        return Swift.max(1, Int((Double(value) / Double(max) * Double(dots)).rounded()))
    }

    var body: some View {
        let top = days.max() ?? 0
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(Array(days.enumerated()), id: \.offset) { index, value in
                let on = Self.lit(value, max: top)
                let today = index == days.count - 1
                VStack(spacing: 2) {
                    ForEach(0..<Self.dots, id: \.self) { row in
                        let isOn = Self.dots - row <= on
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(isOn ? (today ? theme.textPrimary : theme.textSecondary) : theme.divider)
                            .opacity(isOn ? (today ? 0.9 : 0.55) : 0.7)
                            .frame(height: 3)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - The list

struct PanelServerList: View {
    let model: MapModel
    let groups: [String: ServerGroup]
    let matches: Set<String>?
    @Bindable var panel: PanelState
    let theme: ThemeColors

    /// A hidden server's row: it is not on the map, so its square is made here.
    static func square(for group: ServerGroup) -> MapModel.Square {
        MapModel.Square(id: MapModel.serverID(group.name), name: group.name, kind: .server,
                        state: HealthMark.markState(for: group), needsYou: false,
                        agents: [], folders: [], targets: group.sources.map(\.target))
    }

    var body: some View {
        let order = PanelEntry.order(model, groups: groups, pinned: panel.monitor.isPinned)
        let hidden = PanelState.hiddenListed(panel.monitor.hiddenGroups, query: panel.query)
        let hiddenOpen = panel.showsHidden || matches != nil
        let changed = panel.changedRows()
        let keep: (PanelEntry) -> Bool = { matches?.contains($0.id) ?? true }
        let needs = order.needs.filter(keep)
        let rest = order.rest.filter(keep)
        let off = order.off.filter(keep)
        let offOpen = panel.showsTurnedOff || matches != nil
        ScrollViewReader { proxy in
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: Tokens.rowGap) {
                ForEach(needs) { row($0) }
                if !needs.isEmpty && !rest.isEmpty {
                    Rectangle().fill(theme.divider).frame(height: Tokens.hairline)
                        .padding(.horizontal, Tokens.rowPadding)
                        .padding(.vertical, 6)
                }
                ForEach(rest) { row($0) }
                if !off.isEmpty {
                    TurnedOffFold(count: off.count, isOpen: offOpen, theme: theme) {
                        panel.showsTurnedOff.toggle()
                    }
                    if offOpen { ForEach(off) { row($0) } }
                }
                // Hidden servers wait here, not in Settings (22 Dec 2026).
                if !hidden.isEmpty {
                    HiddenFold(count: hidden.count, isOpen: hiddenOpen, theme: theme) { panel.showsHidden.toggle() }
                    if hiddenOpen {
                        // Their own ids: the same id as the row the server gets
                        // back in the list kept this dimmed drawing there
                        // after "Show in the list" (VM check, 22 Dec 2026).
                        ForEach(hidden, id: \.name) { group in
                            PanelServerRow(entry: PanelEntry(square: Self.square(for: group), isOff: true), group: group,
                                           connector: nil, onlineAgent: nil, panel: panel, theme: theme)
                                .id("hidden|" + group.name)
                        }
                    }
                }
                // What was added, removed or changed in the last 7 days,
                // behind one line at the very end (1.21, Kika's pick).
                if !changed.isEmpty {
                    ChangedFold(count: changed.count, isOpen: panel.showsChanged, theme: theme) {
                        panel.showsChanged.toggle()
                    }
                    if panel.showsChanged {
                        ForEach(changed) { change in
                            let group = panel.monitor.visibleGroups.first {
                                HealthMonitor.normalizedName($0.name) == change.id
                            }
                            ChangedRow(row: change, group: group, theme: theme,
                                       select: group.map { group in { panel.show(square: MapModel.serverID(group.name)) } })
                        }
                    }
                }
                if needs.isEmpty && rest.isEmpty && off.isEmpty && (matches == nil || hidden.isEmpty) {
                    Text(emptyText(hasHidden: !panel.monitor.hiddenGroups.isEmpty))
                        .font(Tokens.noteFont)
                        .foregroundStyle(theme.textTertiary)
                        .padding(.horizontal, Tokens.rowPadding)
                        .padding(.top, 12)
                }
            }
            .padding(.horizontal, Tokens.rowInset)
            .padding(.vertical, 8)
        }
        .panelScrollIndicators()
        // The arrow keys can land on a row out of sight: bring it in.
        .onChange(of: panel.mapSelection) { _, selection in
            guard case .square(let id)? = selection else { return }
            proxy.scrollTo(id)
        }
        }
    }

    /// The list is empty: still checking, everything hidden, or a search
    /// that matched nothing.
    private func emptyText(hasHidden: Bool) -> String {
        let needle = panel.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !needle.isEmpty { return "Nothing matches \u{201C}\(needle)\u{201D}" }
        if !panel.monitor.hasCompletedFirstPass { return "Looking for servers\u{2026}" }
        return hasHidden ? "Every server is hidden." : "No servers yet."
    }

    private func row(_ entry: PanelEntry) -> some View {
        PanelServerRow(entry: entry, group: groups[entry.name].flatMap { entry.square.kind == .server ? $0 : nil },
                       connector: entry.square.kind == .connector ? panel.connectors.first { $0.name == entry.name } : nil,
                       onlineAgent: entry.square.kind == .online
                           ? model.agents.first { entry.square.agents.contains($0.id) }?.name : nil,
                       panel: panel, theme: theme)
            .id(entry.id)
    }
}

struct PanelServerRow: View {
    let entry: PanelEntry
    let group: ServerGroup?
    let connector: ClaudeConnector?
    /// For a name she typed for an agent managed online: that agent.
    let onlineAgent: String?
    @Bindable var panel: PanelState
    let theme: ThemeColors
    @State private var isHovered = false

    private var selected: Bool { panel.mapSelection == .square(entry.id) }

    var body: some View {
        Button { panel.selectOnMap(selected ? nil : .square(entry.id)) } label: {
            HStack(spacing: Tokens.iconGap) {
                ServerIconView(icon: icon, theme: theme, badge: nil, size: Tokens.iconBox, glyphSize: Tokens.iconServer)
                Text(entry.name)
                    .font(entry.square.needsYou ? Tokens.rowFont.weight(.medium) : Tokens.rowFont)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let group, !(panel.asks?.asks(for: group.name).isEmpty ?? true) {
                    Circle()
                        .fill(theme.textSecondary)
                        .frame(width: 6, height: 6)
                        .help("An agent asks you about this server: open its card")
                        .accessibilityLabel("An agent asks you about it")
                }
                if let group, panel.monitor.isPinned(group.name) {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(theme.textTertiary)
                        .help("Pinned to the top. Right-click to unpin.")
                }
                Spacer(minLength: 8)
                trailing
            }
            .padding(.horizontal, Tokens.rowPadding)
            .frame(height: Tokens.heightRow)
            .background {
                RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous)
                    .fill(selected ? theme.selectedFill : (isHovered ? theme.rowHighlight : .clear))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tokenHover($isHovered)
        .opacity(entry.isOff || entry.square.state == .paused ? 0.45 : 1)
        .help(help)
        .accessibilityLabel(help)
        .contextMenu {
            if let group {
                ServerContextMenu(group: group, isPinned: panel.monitor.isPinned(group.name),
                                  isHidden: panel.monitor.isHidden(group.name),
                                  actions: panel.rowActions(for: group.name))
            }
        }
    }

    private var icon: ServerIcon {
        group.map(ServerIcons.icon(for:)) ?? ServerIcons.icon(name: entry.name, targets: entry.square.targets)
    }

    @ViewBuilder
    private var trailing: some View {
        if entry.square.needsYou {
            HStack(spacing: 6) {
                Circle().fill(entry.square.state == .broken ? theme.statusBroken : theme.statusDegraded)
                    .frame(width: 8, height: 8)
                Text(word)
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.textTertiary)
                    .lineLimit(1)
            }
        } else if let group, panel.monitor.isHidden(group.name) {
            Text("Hidden").font(Tokens.noteFont).foregroundStyle(theme.textTertiary)
        } else if entry.isOff {
            Text("Off").font(Tokens.noteFont).foregroundStyle(theme.textTertiary)
        } else if let side {
            Text(side).font(Tokens.noteFont).foregroundStyle(theme.textTertiary).lineLimit(1)
        }
    }

    /// The word for what needs her: "Could not start", "Needs sign-in".
    private var word: String {
        if let group { return HealthMark.word(for: group) }
        if let connector { return connector.word ?? "Needs you" }
        return MapText.onlineWord(entry.square)
    }

    /// A fine row's right side: its calls ("57 calls", "no calls", "not
    /// known"), or where a connector or a typed address lives.
    private var side: String? {
        switch entry.square.kind {
        case .server:
            guard let group, panel.usageWindow != .off else { return nil }
            return PanelServerRow.callsText(panel.serverCalls(group))
        case .connector:
            return MapModel.accountGroupTitle
        case .online:
            return onlineAgent
        }
    }

    /// Calls as a row says them. Nil (no agent of it keeps a record) is
    /// "not known", never 0 (Kika, 22 Dec 2026).
    static func callsText(_ calls: Int?) -> String {
        guard let calls else { return "not known" }
        switch calls {
        case 0: return "no calls"
        case 1: return "1 call"
        default: return "\(calls.formatted()) calls"
        }
    }

    private var help: String {
        let folders = entry.square.folders.map(MapModel.folderName)
        let place = folders.isEmpty ? "" : " \u{00B7} only in \(folders.joined(separator: ", "))"
        let state = entry.square.needsYou ? word : (entry.isOff ? "Turned off" : "Fine")
        return "\(entry.name): \(state)\(place)"
    }
}

/// "Hidden · 3": the servers she hid, folded at the end of the list.
/// Right-click one, "Show in the list", to bring it back.
struct HiddenFold: View {
    let count: Int
    let isOpen: Bool
    let theme: ThemeColors
    let toggle: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: toggle) {
            HStack {
                Text("Hidden \u{00B7} \(count)")
                    .font(Tokens.rowFont)
                    .foregroundStyle(theme.textSecondary)
                Spacer()
                Image(systemName: "chevron.forward")
                    .font(.system(size: Tokens.typeCode, weight: .semibold))
                    .foregroundStyle(theme.textTertiary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
            }
            .padding(.horizontal, Tokens.rowPadding)
            .frame(height: Tokens.heightRow)
            .background {
                RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous).fill(isHovered ? theme.rowHighlight : .clear)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tokenHover($isHovered)
        .padding(.top, 4)
        .help(isOpen ? "Fold the hidden servers" : "Show the servers you hid. Right-click one to bring it back.")
        .accessibilityLabel("Hidden, \(count) server\(count == 1 ? "" : "s")")
    }
}

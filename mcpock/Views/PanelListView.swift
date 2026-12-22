import SwiftUI

// The panel as Kika picked it on 22 Dec 2026, from the clickable prototype
// with her own servers: one list of servers, no tabs, the card beside it.
// On top (her pick B, ideas from RepoBar and Fanito): if anything needs her,
// the three counts, what hiding tools saves, and the calls of the last days
// as small dot columns.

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

/// Every server at a glance: `WindowTop` with the calls of the last days.
struct PanelTopView: View {
    let model: MapModel
    let overview: PanelOverview
    let saved: ToolWatch.Saved
    let checking: Bool
    let window: UsageWindow
    let theme: ThemeColors
    let open: (String) -> Void

    /// How tall the top is, with the calls or without them.
    static func height(hasCalls: Bool) -> CGFloat {
        let head = Tokens.edge + WindowTop<EmptyView>.headHeight
        let strip = Tokens.spaceBlock + CallsStrip.height + DayStrip<EmptyView>.gap + DayStrip<EmptyView>.axisHeight
        return hasCalls ? head + strip : head
    }

    var hasCalls: Bool { overview.callsPerDay.contains { $0 > 0 } }

    var body: some View {
        let number = Self.number(saved: saved, overview: overview, window: window)
        WindowTop(mark: mark, checking: checking && needs == 0, title: titleText,
                  openTitle: needs == 1 ? { open(model.needs[0]) } : nil,
                  line: Self.countsText(overview, toolsInCorner: number?.label.hasPrefix("tool") == true && !hasSaved),
                  number: number, theme: theme) {
            if hasCalls {
                let days = overview.callsPerDay
                DayStrip(firstDay: Self.firstDay(days: days.count),
                         name: Self.axisName(total: hasSaved ? total : nil), theme: theme) {
                    CallsStrip(days: days, theme: theme)
                }
                .help(callsHelp)
            }
        }
        .padding(.horizontal, Tokens.edge)
        .padding(.top, Tokens.edge)
        .frame(height: Self.height(hasCalls: hasCalls), alignment: .top)
        .accessibilityElement(children: .contain)
    }

    private var needs: Int { model.needs.count }
    private var hasSaved: Bool { saved.bytes > 0 }
    private var total: Int { overview.calls ?? overview.callsPerDay.reduce(0, +) }

    private var mark: HealthState {
        guard needs > 0 else { return checking ? .unknown : .healthy }
        return model.needs.contains { model.squares[$0]?.state == .broken } ? .broken : .degraded
    }

    private var titleText: String {
        if checking && needs == 0 { return "Checking" }
        switch needs {
        case 0: return "All fine"
        case 1: return "\(model.squares[model.needs[0]]?.name ?? "1") needs you"
        default: return "\(needs) need you"
        }
    }

    // MARK: Words

    /// The corner: the tokens her hidden tools save. With none hidden it is
    /// her calls, and with nothing counted her tools, so the corner is never
    /// a 0 made of nothing.
    static func number(saved: ToolWatch.Saved, overview: PanelOverview, window: UsageWindow) -> TopNumber? {
        if saved.bytes > 0 {
            return TopNumber(value: ToolWatch.short(saved.tokens), label: "tokens saved", isAbout: true,
                             help: ToolWatch.savedHelp(saved))
        }
        if let calls = overview.calls {
            return TopNumber(value: calls.formatted(), label: callsWords(window: window, count: calls))
        }
        guard overview.toolsTotal > 0 else { return nil }
        return TopNumber(value: overview.toolsTotal.formatted(), label: overview.toolsTotal == 1 ? "tool" : "tools")
    }

    /// "43 servers · 418 tools · 8 agents", each number said once.
    static func countsText(_ overview: PanelOverview, toolsInCorner: Bool = false) -> String {
        func count(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
        return [count(overview.inUse, "server"), toolsInCorner ? nil : count(overview.toolsTotal, "tool"), count(overview.agents, "agent")]
            .compactMap { $0 }.joined(separator: " \u{00B7} ")
    }

    /// Under the strip: "8,863 calls, day by day", or without the total when
    /// the corner says it.
    static func axisName(total: Int?) -> String {
        guard let total else { return "Calls, day by day" }
        return "\(total.formatted()) call\(total == 1 ? "" : "s"), day by day"
    }

    static func firstDay(days: Int, now: Date = Date(), calendar: Calendar = .current) -> String {
        HealthHistoryText.dayText(UsageStore.dayIndex(for: now, calendar: calendar) - (days - 1), now: now, calendar: calendar, capital: true)
    }

    private var callsHelp: String {
        "\(total.formatted()) \(Self.callsWords(window: window, count: total)), by the agents mcpock can read"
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

/// The two columns of the list, named once: the rows under it are a name and
/// a number, with no word repeated on every line.
struct PanelListHeader: View {
    let window: UsageWindow
    let theme: ThemeColors

    static let height: CGFloat = Tokens.spaceBlock + 14 + 8

    var body: some View {
        SectionHeader(title: "Servers", count: nil, theme: theme) {
            if window != .off {
                // The letter spacing also stands after the last letter.
                Text("CALLS")
                    .padding(.trailing, -0.6)
                    .foregroundStyle(theme.textSecondary)
                    .help("Each server's " + PanelTopView.callsWords(window: window, count: 2))
            }
        }
        .padding(.horizontal, Tokens.edge)
        .padding(.bottom, 8)
        .frame(height: Self.height, alignment: .bottom)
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
                // Space makes the group: no line.
                if !needs.isEmpty && !rest.isEmpty { Color.clear.frame(height: 8) }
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
            .padding(.bottom, 8)
        }
        .panelScrollIndicators()
        // The arrow keys can land on a row out of sight: bring it in.
        .onChange(of: panel.mapSelection) { _, selection in
            guard case .square(let id)? = selection else { return }
            // The first and the last row take the list's own edge with them.
            proxy.scrollTo(id, anchor: id == (needs + rest).first?.id ? .top : nil)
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
                    .onLeftEdge()
                // A server that is off or paused is said softer, never dimmed
                // out of reading.
                Text(entry.name)
                    .font(entry.square.needsYou ? Tokens.rowFont.weight(.medium) : Tokens.rowFont)
                    .foregroundStyle(selected ? theme.textHeading
                                     : entry.isOff || entry.square.state == .paused ? theme.textSecondary : theme.textPrimary)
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
                    .fill(selected ? theme.rowSelected : (isHovered ? theme.rowHighlight : .clear))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tokenHover($isHovered)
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
                sideText(word)
            }
        } else if let group, panel.monitor.isHidden(group.name) {
            sideText("Hidden")
        } else if entry.isOff {
            sideText("Off")
        } else if let side {
            sideText(side)
        }
    }

    /// The open row's words are full ink, both of them: the fill behind them
    /// takes contrast away (measured on Glass, 22 Dec 2026).
    private func sideText(_ text: String) -> some View {
        Text(text)
            .font(Tokens.valueFont)
            .foregroundStyle(selected ? theme.textHeading : theme.textSecondary)
            .lineLimit(1)
    }

    /// The word for what needs her: "Could not start", "Needs sign-in".
    private var word: String {
        if let group { return HealthMark.word(for: group) }
        if let connector { return connector.word ?? "Needs you" }
        return MapText.onlineWord(entry.square)
    }

    /// A fine row's right side: its calls ("57", "0", "not known"), or where
    /// a connector or a typed address lives.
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

    /// Calls as a row says them, under the column's own heading. Nil (no agent
    /// of it keeps a record) is "not known", never 0 (Kika, 22 Dec 2026).
    static func callsText(_ calls: Int?) -> String {
        calls.map { $0.formatted() } ?? "not known"
    }

    private var help: String {
        let folders = entry.square.folders.map(MapModel.folderName)
        let place = folders.isEmpty ? "" : " \u{00B7} only in \(folders.joined(separator: ", "))"
        let state = entry.square.needsYou ? word : (entry.isOff ? "Turned off" : "Fine")
        let calls = entry.square.kind == .server && !entry.isOff
            ? group.flatMap { panel.usageWindow == .off ? nil : panel.serverCalls($0) }
                .map { ", \($0.formatted()) " + PanelTopView.callsWords(window: panel.usageWindow, count: $0) } : nil
        return "\(entry.name): \(state)\(place)\(calls ?? "")"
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

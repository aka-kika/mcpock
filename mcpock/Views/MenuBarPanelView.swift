import SwiftUI

/// The menu-bar panel (22 Dec 2026, Kika's pick): one list of servers, no
/// tabs. Top: one line that says if anything needs her, the counts, and the
/// calls of the last days (`PanelTopView`). Then the search field while it is
/// open, the list (`PanelServerList`), and one thin footer row: the summary on
/// the left, then search, refresh and settings glyphs.
///
/// One set of edges (1.19): text and icons start 16 pt from the window's
/// side, hover fills 10 pt, and the two lines run between the text's edges.
struct MenuBarPanelView: View {
    @Bindable var monitor: HealthMonitor
    @Bindable var panel: PanelState
    @AppStorage(AppPreferences.themeKey, store: AppPreferences.store) private var themeRaw = AppPreferences.defaultTheme.rawValue
    @AppStorage(AppPreferences.attentionColorKey, store: AppPreferences.store) private var attentionRaw = AttentionColor.default.rawValue
    @AppStorage(AppPreferences.usageWindowKey, store: AppPreferences.store) private var usageWindowRaw = UsageWindow.default.rawValue
    private var usageWindow: UsageWindow { UsageWindow(rawValue: usageWindowRaw) ?? .default }
    @Environment(\.inGlassPanel) private var inGlassPanel
    @Environment(\.colorScheme) private var systemColorScheme
    @FocusState private var searchFocused: Bool
    /// "Copied 3 problems", in the footer's place for a moment.
    @State private var copiedNote: String?

    private var appTheme: AppTheme { AppTheme(rawValue: themeRaw) ?? .system }
    private var theme: ThemeColors {
        appTheme.resolvedColors(systemFallback: systemColorScheme)
    }

    // MARK: - Height budget
    //
    // MenuBarExtra sizes its window ONCE (at launch) and never resizes it, and
    // SwiftUI clips an over-tall child rather than compressing it. So the panel is
    // a fixed 380 × 560 and every block in it has a fixed height: the list gets
    // exactly what the top, the search field while open, the footer and the
    // two rules leave (`serverListHeight`), and scrolls inside that.
    // `PanelLayoutTests` checks the blocks add up to the panel every way.

    nonisolated static let panelWidth: CGFloat = 380
    nonisolated static let panelHeight: CGFloat = 560
    /// The 8pt over the search field and the field (26pt), only while it's open.
    nonisolated static let searchHeight: CGFloat = 34
    /// One thin row, like 1.4.1.
    nonisolated static let footerHeight: CGFloat = 30
    /// The two 1pt rules: under the top and above the footer.
    nonisolated static let dividersHeight: CGFloat = 2
    /// The list must keep at least this much, or the panel stops being useful.
    nonisolated static let listMinHeight: CGFloat = 300

    /// The list gets what the top, the search field while open, the footer
    /// and the two rules leave, and scrolls inside that (22 Dec 2026).
    static func serverListHeight(searchOpen: Bool, hasCalls: Bool) -> CGFloat {
        panelHeight - PanelTopView.height(hasCalls: hasCalls) - (searchOpen ? searchHeight : 0) - footerHeight - dividersHeight
    }

    var body: some View {
        let model = panel.mapModel
        let groupsByName = panel.groupsByName
        let summary = overview
        let top = PanelTopView(model: model, overview: summary, checking: !monitor.hasCompletedFirstPass,
                               window: usageWindow, theme: theme) { id in panel.selectOnMap(.square(id)) }
        return VStack(spacing: 0) {
            top
            rule
            if panel.isSearchOpen {
                searchField
                    .padding(.horizontal, Tokens.rowInset)
                    .padding(.top, 8)
                    .frame(height: Self.searchHeight)
            }
            VStack(spacing: 0) {
                PanelServerList(model: model, groups: groupsByName,
                                matches: PanelState.searchMatches(model, groups: groupsByName, query: panel.query),
                                panel: panel, theme: theme)
                    .frame(maxHeight: .infinity)
                if panel.showsUsageNote { usageNote }
                if panel.showsWelcome { welcomeLine }
            }
            .frame(height: Self.serverListHeight(searchOpen: panel.isSearchOpen, hasCalls: top.hasCalls))
            rule
            footer
                .frame(height: Self.footerHeight)
        }
        // Fixed size, not a min/max range: MenuBarExtra sizes its window ONCE
        // (at launch, while the list is still empty → the minimum) and never
        // grows it, so flexible heights render a clipped panel forever.
        .frame(width: Self.panelWidth, height: Self.panelHeight)
        // Soft dark solid in Dark, solid light grey in Light, glass in Glass: one shared
        // backdrop so the panel, the detail card and Settings can't drift.
        .background {
            PanelBackdrop(
                scheme: appTheme.resolvedScheme(systemFallback: systemColorScheme),
                isGlass: appTheme == .glass,
                // The Glass panel's window is ours and rounded (1.8); the
                // MenuBarExtra window draws its own shape.
                cornerRadius: inGlassPanel ? GlassPanelStyle.cornerRadius : 0
            )
        }
        .background {
            WindowReader { panel.panelWindow = $0 }
        }
        .onChange(of: panel.searchFocusRequest) { _, _ in
            searchFocused = true
        }
        .onAppear { panel.panelOpened() }
        .onDisappear { panel.panelClosed() }
        // Rebuild when preference changes so MenuBarExtra cannot cache old colors.
        .id(themeRaw + "|" + attentionRaw)
        .applyAppTheme(appTheme, systemFallback: systemColorScheme)
    }

    /// A line is open: it runs between the edges the text keeps.
    private var rule: some View {
        Rectangle()
            .fill(theme.divider)
            .frame(height: Tokens.hairline)
            .padding(.horizontal, Tokens.edge)
    }

    /// The counts and calls the top of the panel says.
    private var overview: PanelOverview {
        PanelOverview.build(
            groups: monitor.visibleGroups,
            agentCount: panel.allAgentSections.filter { !$0.servers.isEmpty }.count,
            hiddenTools: { monitor.hiddenToolCount(groupName: $0.name) },
            checking: isChecking,
            connectors: panel.includesConnectors ? panel.connectors : [],
            window: usageWindow,
            calls: { panel.serverCalls($0, window: usageWindow) },
            daily: { groups, days in panel.usageStore?.daily(servers: groups.map(\.name), days: days) }
        )
    }

    // MARK: - Search

    private var searchPlaceholder: String {
        "Search servers, tools or agents"
    }

    /// Opens from the footer's magnifier or ⌘F. Escape and Return (handled by
    /// `PanelState`'s key monitor, which sees them first) close and clear it.
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: Tokens.typeNote, weight: .light))
                .foregroundStyle(theme.textTertiary)

            TextField(searchPlaceholder, text: $panel.query)
                .textFieldStyle(.plain)
                .font(Tokens.rowFont)
                .foregroundStyle(theme.textPrimary)
                .focused($searchFocused)
                .accessibilityLabel(searchPlaceholder)
                // The field appears in the same update that asks for focus, so
                // the request can land before it exists; ask again once it does.
                .onAppear { searchFocused = true }

            if !panel.query.isEmpty {
                Button { panel.query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: Tokens.typeNote))
                        .foregroundStyle(theme.textTertiary)
                }
                .buttonStyle(.plain)
                .help("Clear search")
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, Tokens.rowPadding)
        .frame(maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous)
                .fill(theme.fieldFill)
        }
        .overlay {
            RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous)
                .strokeBorder(theme.controlStroke, lineWidth: Tokens.hairline)
        }
    }

    /// The first launch's one line (r3 ad7a), over the bottom of the list.
    private var welcomeLine: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(PanelState.welcomeText)
                .font(Theme.caption)
                .foregroundStyle(theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            QuietLinkButton(title: "OK", theme: theme, underlined: true) { panel.dismissWelcome() }
        }
        .padding(.horizontal, Tokens.rowPadding)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: Tokens.radiusCard, style: .continuous).fill(theme.fieldFill)
        }
        .padding(.horizontal, Tokens.rowInset)
        .padding(.vertical, 8)
    }

    private var usageNote: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(PanelState.usageNoteText)
                .font(Theme.caption)
                .foregroundStyle(theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 16) {
                Spacer(minLength: 0)
                QuietLinkButton(title: "Turn Off", theme: theme, underlined: true) { panel.dismissUsageNote(turnOff: true) }
                QuietLinkButton(title: "OK", theme: theme, underlined: true) { panel.dismissUsageNote(turnOff: false) }
            }
        }
        .padding(.horizontal, Tokens.rowPadding)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: Tokens.radiusCard, style: .continuous).fill(theme.fieldFill)
        }
        .padding(.horizontal, Tokens.rowInset)
        .padding(.vertical, 8)
    }

    // MARK: - Footer

    /// Any check running, the first pass after launch included (discovery runs
    /// before the first probe cycle, so `isRefreshing` alone misses its start).
    private var isChecking: Bool {
        monitor.isRefreshing || !monitor.hasCompletedFirstPass
    }

    /// One thin row: the summary (or "Undo hide" for 5 s after a Hide) on the
    /// left, then search, refresh and settings.
    private var footer: some View {
        HStack(spacing: 4) {
            if panel.undoHideName != nil {
                FooterTextButton(title: "Undo hide", theme: theme) { panel.undoHide() }
            } else {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(copiedNote ?? footerText(now: context.date))
                        .font(Theme.caption)
                        .foregroundStyle(theme.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(footerTooltip(now: context.date))
                        .contentShape(Rectangle())
                        .contextMenu {
                            Button(MenuText.copyAllProblemsTitle, action: copyAllProblems)
                                // Asked on every redraw: answered from the rows, never by
                                // building the status snapshot, which reads config files
                                // (review 12 Dec, A5).
                                .disabled(!monitor.visibleGroups.contains(where: PanelSections.needsYou))
                        }
                }
            }
            Spacer(minLength: 8)
            FooterGlyphButton(
                systemImage: "magnifyingglass",
                title: panel.isSearchOpen ? "Close search" : "Search (\u{2318}F)",
                theme: theme,
                selected: panel.isSearchOpen
            ) {
                panel.toggleSearch()
            }
            FooterGlyphButton(
                systemImage: "arrow.clockwise",
                title: isChecking ? "Checking servers\u{2026}" : "Check all servers now",
                theme: theme,
                spinning: isChecking
            ) {
                // Not `.disabled` while checking: a dimmed glyph reads as "off",
                // and the spin must read as "working". A tap mid-check does nothing.
                guard !isChecking else { return }
                let check = monitor.startRefreshAll()   // spins at once, not after discovery
                // Her Refresh asks Claude Code again too, once mcpock's own
                // check is over: both start Claude Code's servers (review 22 Nov).
                Task { @MainActor in
                    await check.value
                    panel.refreshConnectorsIfDue(force: true)
                    panel.refreshManagedOnlineIfDue(force: true)
                }
            }
            FooterGlyphButton(systemImage: "gearshape", title: "Settings, updates and Quit", theme: theme) {
                StatusItemRightClick.showFromFooter()
            }
        }
        // The text keeps the list's edge; the last glyph's drawing ends on
        // its mirror (a 13.5 pt glyph in a 24 pt box, 10 pt from the side).
        .padding(.leading, Tokens.edge)
        .padding(.trailing, Tokens.rowInset)
        .frame(maxHeight: .infinity)
    }

    /// Right-click on the footer's summary: the whole setup's report, as Settings
    /// used to offer it. The summary says it worked, for a moment.
    private func copyAllProblems() {
        let count = panel.copyAllProblems()
        guard count > 0 else { return }
        copiedNote = "Copied \(count) problem\(count == 1 ? "" : "s")"
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            copiedNote = nil
        }
    }

    /// The footer's left side since the tiles carry the totals (22 Nov):
    /// "Checked 1 min ago · 2 hidden"; while a check runs, how far along it is.
    private func footerText(now: Date) -> String {
        guard !isChecking else { return footerSummary }
        return PanelText.footer(lastChecked: ServerGroup.newestCheck(monitor.groups),
                                hiddenCount: monitor.hiddenGroups.count, now: now)
    }

    private var footerSummary: String {
        PanelText.compactSummary(monitor.visibleGroups, checking: isChecking)
    }

    /// The full sentence, then "Checked 1 min ago · 2 hidden".
    private func footerTooltip(now: Date) -> String {
        let lastChecked = ServerGroup.newestCheck(monitor.groups)
        let hidden = monitor.hiddenGroups.count
        // The whole breakdown, on either tab: the footer itself says two numbers.
        return PanelText.footerTooltip(
            monitor.visibleGroups,
            firstPass: !monitor.hasCompletedFirstPass,
            lastChecked: lastChecked,
            hiddenCount: hidden,
            now: now
        )
    }
}

/// "Turned off · 2" with a chevron: the last line of the server list. A click
/// opens the servers switched off in every agent that has them (1.14).
/// "Changed this week · 3": the fold at the very end of the list (1.21).
/// Drawn like the Turned off fold over it; right under that fold it needs no
/// second rule.
struct ChangedFold: View {
    let count: Int
    let isOpen: Bool
    let theme: ThemeColors
    /// It stands right under the closed Turned off fold: one rule is enough.
    var afterFold = false
    let toggle: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: toggle) {
            HStack {
                Text(ChangeLogText.title(count: count))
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
        .padding(.top, afterFold ? 0 : Tokens.spaceDivider * 2 - Tokens.rowGap)
        .overlay(alignment: .top) {
            if !afterFold {
                Rectangle().fill(theme.divider).frame(height: Tokens.hairline)
                    .padding(.horizontal, Tokens.rowPadding)
                    .padding(.top, Tokens.spaceDivider - Tokens.rowGap)
            }
        }
        .help(isOpen ? ChangeLogText.closeHelp : ChangeLogText.openHelp)
        .accessibilityLabel("Changed this week, \(count) server\(count == 1 ? "" : "s")")
        .accessibilityValue(isOpen ? "open" : "closed")
    }
}

/// One server under "Changed this week": its icon and name, what happened
/// under the name, the day on the right. A click opens its card; a server
/// no agent has any more is dimmed and opens nothing.
struct ChangedRow: View {
    let row: ChangeLog.Row
    /// The server's row in the list; nil when it is gone or hidden.
    let group: ServerGroup?
    let theme: ThemeColors
    let select: (() -> Void)?
    @State private var isHovered = false

    var body: some View {
        Button { select?() } label: {
            VStack(alignment: .leading, spacing: Tokens.rowGap) {
                HStack(spacing: Tokens.iconGap) {
                    ServerIconView(icon: group.map(ServerIcons.icon(for:)) ?? ServerIcons.icon(name: row.server, targets: []),
                                   theme: theme)
                    Text(row.server)
                        .font(Tokens.rowFont)
                        .foregroundStyle(group == nil ? theme.textSecondary : theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 8)
                    Text(row.day)
                        .font(Tokens.valueFont)
                        .foregroundStyle(theme.textTertiary)
                        .lineLimit(1)
                }
                .frame(height: Tokens.iconBox)
                Text(row.text)
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.leading, (Tokens.iconBox + Tokens.iconGap))
            }
            .padding(.horizontal, Tokens.rowPadding)
            .padding(.vertical, (Tokens.heightRow - Tokens.iconBox) / 2)
            .frame(maxWidth: .infinity, minHeight: Tokens.heightRow, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous)
                    .fill(isHovered && select != nil ? theme.rowHighlight : .clear)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tokenHover($isHovered)
        .help(select == nil ? ChangeLogText.goneHelp : "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ChangeLogText.spoken(row))
    }
}

struct TurnedOffFold: View {
    let count: Int
    let isOpen: Bool
    let theme: ThemeColors
    let toggle: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: toggle) {
            HStack {
                Text("Turned off \u{00B7} \(count)")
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
        // The same room over the line as under it.
        .padding(.top, Tokens.spaceDivider * 2 - Tokens.rowGap)
        .overlay(alignment: .top) {
            Rectangle().fill(theme.divider).frame(height: Tokens.hairline)
                .padding(.horizontal, Tokens.rowPadding)
                .padding(.top, Tokens.spaceDivider - Tokens.rowGap)
        }
        .help(isOpen ? "Hide the servers that are turned off" : "Show the servers that are turned off")
        .accessibilityLabel("Turned off, \(count) server\(count == 1 ? "" : "s")")
        .accessibilityValue(isOpen ? "open" : "closed")
    }
}

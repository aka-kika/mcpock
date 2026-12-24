import SwiftUI

/// The menu-bar panel (22 Dec 2026, Kika's pick): one list of servers, no
/// tabs. Top: if anything needs her, the counts, the tokens saved and the
/// calls of the last days (`PanelTopView`). Then the search field while it is
/// open, what agents ask her (`PanelAsks`), the list (`PanelServerList`), and
/// one footer row: the summary on the left, then search, refresh and settings
/// glyphs.
///
/// One set of edges (`Tokens.edge`): text and icons start 20 pt from the
/// window's side, numbers and glyphs end 20 pt from the other, hover fills
/// 10 pt, and the line runs between the text's edges.
struct MenuBarPanelView: View {
    @Bindable var monitor: HealthMonitor
    @Bindable var panel: PanelState
    @AppStorage(AppPreferences.themeKey, store: AppPreferences.store) private var themeRaw = AppPreferences.defaultTheme.rawValue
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
    // a fixed 380 × 588 and every block in it has a fixed height: the list gets
    // exactly what the top, the search field while open, its heading, the
    // footer and the rule leave (`serverListHeight`), and scrolls inside that.
    // The card beside it is always as tall (22 Dec 2026).
    // `PanelLayoutTests` checks the blocks add up to the panel every way.

    nonisolated static let panelWidth: CGFloat = 380
    nonisolated static let panelHeight: CGFloat = 588
    /// The search field, only while it's open, with one block's room over it as
    /// under it.
    nonisolated static let searchHeight: CGFloat = Tokens.spaceBlock + SearchBox.height
    /// One row, the same in the card.
    nonisolated static let footerHeight: CGFloat = 36
    /// The 1pt rule above the footer.
    nonisolated static let dividersHeight: CGFloat = 1
    /// The list must keep at least this much, or the panel stops being useful.
    nonisolated static let listMinHeight: CGFloat = 300

    /// The list gets what the other blocks leave, and scrolls inside that.
    /// While an agent asks, its heading scrolls with it, under the asks.
    static func serverListHeight(searchOpen: Bool, hasCalls: Bool, hasAsks: Bool = false) -> CGFloat {
        panelHeight - PanelTopView.height(hasCalls: hasCalls) - (searchOpen ? searchHeight : 0)
            - (hasAsks ? 0 : PanelListHeader.height) - footerHeight - dividersHeight
    }

    var body: some View {
        let model = panel.mapModel
        let groupsByName = panel.groupsByName
        let summary = overview
        let top = PanelTopView(model: model, overview: summary, saved: monitor.savedInUse(),
                               checking: !monitor.hasCompletedFirstPass,
                               window: usageWindow, asking: panel.agentsAsking, theme: theme,
                               open: { panel.selectOnMap(.square($0)) }, openAsks: { panel.showAsks() })
        let asks = panel.asksOnTop
        let header = PanelListHeader(window: usageWindow, total: summary.calls, sort: $panel.listSort, theme: theme)
        return VStack(spacing: 0) {
            top
            if panel.isSearchOpen {
                searchField
                    .padding(.horizontal, Tokens.edge)
                    .padding(.top, Self.searchHeight - SearchBox.height)
                    .frame(height: Self.searchHeight)
            }
            if asks.isEmpty { header }
            VStack(spacing: 0) {
                PanelServerList(model: model, groups: groupsByName,
                                matches: PanelState.searchMatches(model, groups: groupsByName, query: panel.query),
                                asks: asks, panel: panel, theme: theme) { header }
                    .frame(maxHeight: .infinity)
                if panel.showsUsageNote { usageNote }
                if panel.showsWelcome { welcomeLine }
            }
            .frame(height: Self.serverListHeight(searchOpen: panel.isSearchOpen, hasCalls: top.hasCalls, hasAsks: !asks.isEmpty))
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
        .id(themeRaw)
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
        .modifier(SearchBox(theme: theme))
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
        HStack(spacing: 0) {
            if panel.undoHideName != nil {
                FooterTextButton(title: "Undo hide", theme: theme) { panel.undoHide() }
            } else {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(copiedNote ?? footerText(now: context.date))
                        .font(Tokens.noteFont)
                        .foregroundStyle(theme.textFaint)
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
        // The last glyph's drawing ends on the right edge, not its box.
        .padding(.leading, Tokens.edge)
        .padding(.trailing, FooterGlyphButton.trailingInset)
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

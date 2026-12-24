import SwiftUI

@main
struct MCPockApp: App {
    @State private var monitor: HealthMonitor
    /// Selection, tab, filter, search and card state. Owned here, not by the panel view,
    /// which is rebuilt on every theme change.
    @State private var panel: PanelState
    /// Usage counts (1.7): read-only, off the main thread. Owned here so it
    /// survives the panel view's theme-change rebuilds, same as `monitor`.
    @State private var usageStore: UsageStore
    /// Agents' asks (1.16); nil in tests and the demo.
    @State private var askCenter: AskCenter?
    /// The Glass theme's own panel on macOS 27+ (`GlassPanelController`),
    /// kept alive for the app's lifetime. `AnyObject` so this property needs
    /// no availability check; nil on macOS 26 and in tests.
    @State private var glassPanel: AnyObject?
    /// Sparkle's updater (round 10), kept alive for the app's lifetime like
    /// `monitor` and `glassPanel`. Nil while hosting unit tests.
    @State private var updateController: UpdateController?
    /// Read so the MenuBarExtra item hides the moment the theme turns Glass.
    @AppStorage(AppPreferences.themeKey, store: AppPreferences.store) private var themeRaw = AppPreferences.defaultTheme.rawValue

    private static let isHostingTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    init() {
        // A server can exit between the "still running?" check and a write
        // to its stdin. The write then raises SIGPIPE, whose default action
        // ends the whole app; ignored, it is an ordinary write error the
        // probe already reports as broken (review, 2026-09-26).
        signal(SIGPIPE, SIG_IGN)
        // Not while the app is hosting unit tests: those must never touch the
        // real status file or the user's real defaults.
        let isHostingTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        // Demo mode, for screenshots (`--demo` / `MCPOCK_DEMO=1`): a curated,
        // fully offline sample set instead of the user's real setup, never
        // written to her real files or defaults. See `DemoData`. Off, and
        // invisible, otherwise; never true while hosting tests.
        let isDemo = DemoData.isActiveForApp()
        // The one-time settings copy from the old com.mcpbar.app domain (1.6.0)
        // runs BEFORE anything reads defaults: HealthMonitor.init loads the
        // hidden, paused and marked-as-intended servers once. In 1.6.0 the copy
        // ran after it, so the first launch showed none of them (1.6.1). Demo
        // mode skips it too: it must never read or write the user's real domain.
        // What's new (1.10.7) reads whether mcpock ran here before from the
        // flag that copy sets, so it looks first.
        if !isHostingTests && !isDemo { WhatsNewLauncher.markEarlierRun() }
        if !isHostingTests && !isDemo { SettingsMigration.migrateIfNeeded() }
        // Settings and files left by the 1.10.7 test builds' test calls,
        // dropped before the release (2026-10-17). Same guard: real setup only.
        if !isHostingTests && !isDemo { TestCallLeftovers.remove() }
        // Read before the first status write, like the welcome line below.
        if !isHostingTests && !isDemo { AppPreferences.keepUsageForEarlierInstall(ranBefore: HealthMonitor.ranBefore()) }
        // Demo mode's monitor, panel and Settings persist into a throwaway
        // suite, never `.standard` (the user's real saved pins, hidden/paused
        // servers, theme…): `AppPreferences.store`.
        let monitorDefaults = AppPreferences.store
        if isDemo { DemoData.seedPreferences(monitorDefaults) }
        let monitor = HealthMonitor(defaults: monitorDefaults)
        if isDemo {
            monitor.discover = { DemoData.configs }
            monitor.switchesEnabled = false
            monitor.demoHiddenTools = DemoData.hiddenTools
            monitor.probe = { config, _ in DemoData.probeResult(for: config) }
            monitor.seedHealthHistory(DemoData.healthHistory())
        }
        // Timer rounds re-read only the files already found; the home-folder
        // scan runs at launch and on Refresh (9180).
        if !isHostingTests && !isDemo {
            monitor.discoverKnownFiles = { files in
                async let aka = AkaSource.discover()
                let configs = await Task.detached(priority: .utility) {
                    ConfigDiscovery.discover(knownScanFiles: files)
                }.value
                return configs + (await aka)
            }
        }
        // A changed config file is read and its changed servers checked within
        // seconds, so a fix turns green by itself (1.13). Reads only.
        if !isHostingTests && !isDemo {
            let watcher = ConfigWatcher { [weak monitor] in
                Task { @MainActor in await monitor?.configFilesChanged() }
            }
            monitor.readWatchedFiles = { files in
                await Task.detached(priority: .utility) { ConfigDiscovery.discover(knownScanFiles: files) }.value
            }
            monitor.onWatchedFilesChange = { watcher.watch($0) }
        }
        // Servers open Claude Code sessions lost, from their own logs (1.12).
        if !isHostingTests && !isDemo {
            monitor.readSessionDrops = {
                await Task.detached(priority: .utility) { SessionDrops.read() }.value
            }
        }
        // Grok Bot is listed once installed, even with no servers (1.12.1).
        if !isHostingTests && !isDemo {
            monitor.findInstalledEmptyAgents = {
                let installed = await Task.detached(priority: .utility) { AgentRegistry.installedEmptyAgents() }.value
                // aka asked for access (1.12.2): listed, calm, until it gives mcpock a token.
                return installed + (AkaSource.needsAccess ? [AkaSource.label] : [])
            }
        }
        // Servers start with the login shell's PATH and keys, like an agent
        // started from a terminal (r3 3c03). Read once, before the first check.
        if !isHostingTests && !isDemo { monitor.prepareEnvironment = { await ShellEnvironment.loadOnce() } }
        // The status file agents read through mcpock-mcp (round 7). Never in
        // demo mode either: it is the real setup's own record.
        if !isHostingTests && !isDemo { monitor.statusWriter = StatusWriter() }
        // Each server's days, for the card's health strip (1.21): the real
        // setup's own record, beside the status file.
        if !isHostingTests && !isDemo {
            monitor.loadHealthHistory(from: MCPockStatus.defaultDirectory().appendingPathComponent(HealthHistory.fileName))
        }
        // The widgets' snapshot in the App Group container (round 8). Same
        // guard: a test run or a demo run must never touch the real
        // container, same reason as the status file above. The one exception
        // is an explicit `--demo --demo-widgets`, for widget screenshots.
        if !isHostingTests && (!isDemo || DemoData.writesWidgets()) {
            monitor.widgetSnapshotWriter = WidgetSnapshotWriter()
        }
        let usageStore = UsageStore(
            readers: isDemo ? DemoData.usageReaders : UsageReaders.all,
            directory: isDemo ? DemoData.throwawayDirectory() : MCPockStatus.defaultDirectory(),
            isHostingTests: isHostingTests || isDemo,
            defaults: monitorDefaults
        )
        let panel = PanelState(monitor: monitor, defaults: monitorDefaults)
        // The account's connectors (22 Nov): sample rows in demo mode, and
        // never a process while hosting tests.
        // Demo mode and hosted tests never ask Claude Code and never read
        // its files: a demo card must not show a real project's folder name
        // (review 22 Nov).
        panel.useStandIns(PanelState.standIns(isDemo: isDemo, isHostingTests: isHostingTests))
        // Her own server icons, from her own folder: never in a demo picture, never in a test.
        if !isDemo && !isHostingTests { ServerIcons.userDirectory = ServerIcons.defaultUserDirectory }
        panel.usageStore = usageStore
        // The last connector list, so the menu bar counts one that needs her
        // from the start (review 22 Dec 2026). A hosted test run reads none.
        if !isHostingTests { panel.loadSavedConnectors() }
        // The last run's counts are on the rows from the first frame; the
        // first read of the agents' history still waits for discovery, below
        // (review 12 Dec, A4). A hosted test run reads no file of hers.
        if !isHostingTests { usageStore.loadSaved() }
        // Agents read each tool's calls through the status file (1.16).
        monitor.toolUsage = { [weak usageStore] server, window in
            usageStore?.toolUsage(server: server, window: window)
        }
        monitor.uncountedAgents = { [weak usageStore] group in usageStore?.uncountedAgents(of: group) ?? [] }
        usageStore.onCountsChanged = { [weak monitor] in monitor?.usageCountsChanged() }
        // The widgets' calls strip and most used servers (22 Dec 2026).
        monitor.widgetCalls = { [weak usageStore] groups in
            // Usage off: the widgets show no calls, never the last ones kept.
            guard AppPreferences.loadUsageWindow(from: monitorDefaults) != .off,
                  let store = usageStore, let daily = store.daily(servers: groups.map(\.name), days: 60),
                  let totals = store.totals(days: 30) else { return nil }
            let top = groups
                .map { ($0, totals[HealthMonitor.normalizedName($0.name)] ?? 0) }
                .filter { $0.1 > 0 }
                .sorted { $0.1 > $1.1 }
                .prefix(3)
                .map { MCPockWidgetSnapshot.TopServer(name: $0.0.name, calls: $0.1, logo: ServerIcons.widgetLogo(for: $0.0)) }
            return MCPockWidgetSnapshot.Calls(daily: daily, top: Array(top))
        }
        _monitor = State(initialValue: monitor)
        _panel = State(initialValue: panel)
        _usageStore = State(initialValue: usageStore)
        guard !isHostingTests else { return }
        #if compiler(>=6.4)
        if #available(macOS 27.0, *) {
            _glassPanel = State(initialValue: GlassPanelController(monitor: monitor, state: panel))
        }
        #endif
        SettingsLauncher.monitor = monitor
        SettingsLauncher.usageStore = usageStore
        // In-app updates (round 10): never started while hosting tests (the
        // guard above already returned by then), so a test run never reaches
        // the network or shows Sparkle's permission prompt.
        // Not in demo mode either: it opens no network connection (review,
        // 2026-10-14), so Settings shows no update controls there.
        if let updateController = UpdateController.startIfAllowed(
            isHostingTests: isHostingTests, isDemo: isDemo, make: { UpdateController() }
        ) {
            _updateController = State(initialValue: updateController)
            SettingsLauncher.updateController = updateController
        }
        // ⌃⌥M opens and closes the panel from any app (1.10). Never while
        // hosting tests (returned above): a test run must not take the key.
        // Read from the same store as the theme, since Settings writes it there.
        GlobalHotKey.shared.start(defaults: AppPreferences.store) { PanelToggle.toggle() }
        // The right-click menu (Settings, Quit) from launch: the MenuBarExtra
        // mounts its panel view only on the first left-click, so installing it
        // there left right-click dead until then (review 2026-10-16 #12).
        StatusItemRightClick.install()
        // First launch on this Mac: open the panel once with a line on where
        // mcpock lives (r3 ad7a). Read before the first status write.
        if !isDemo && PanelState.shouldWelcome(defaults: monitorDefaults, ranBefore: HealthMonitor.ranBefore()) {
            monitorDefaults.set(true, forKey: PanelState.welcomeShownKey)
            panel.showsWelcome = true
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.5))
                PanelToggle.toggle()
            }
        }
        // Usage counts read chat history: said once, new install or update (r3 3da1).
        if !isDemo && PanelState.shouldShowUsageNote(defaults: monitorDefaults) {
            panel.showsUsageNote = true
        }
        // Run from the disk image: say so once per launch (r3 102c).
        if !isDemo && ConnectSnippets.isTemporaryLocation(Bundle.main.bundlePath) {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                let alert = NSAlert()
                alert.messageText = ConnectSnippets.moveTitle
                alert.informativeText = ConnectSnippets.moveText
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            }
        }
        // What's new, once after an update (1.10.7). Not in demo mode.
        if !isDemo { WhatsNewLauncher.showIfUpdated() }
        // Quitting or updating mid-check stops the servers being checked;
        // they used to keep running after mcpock was gone (r3 4cd2).
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil
        ) { _ in ProcessRunner.stopAll() }
        // An app opening re-checks the servers waiting for it (2026-10-16).
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak monitor] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard let path = app?.bundleURL?.path else { return }
            let id = app?.bundleIdentifier
            MainActor.assumeIsolated { monitor?.hostAppLaunched(bundlePath: path, bundleID: id) }
        }
        // A full check cycle just finished. The usage store starts only once
        // discovery has named the servers: the Cursor and Hermes readers split
        // call names against them, and a reader's cursor never goes back, so a
        // first scan with no names would file those calls under wrong names for
        // good. Throttled inside the store itself.
        monitor.onCycleFinished = { [weak monitor, weak usageStore] in
            guard let monitor, let usageStore else { return }
            let names = Self.knownServerNames(monitor)
            guard !names.isEmpty else { return }
            if usageStore.isStarted {
                usageStore.probeCycleCompleted(knownServers: names)
            } else {
                usageStore.start(knownServers: names)
            }
        }
        // Agents ask, Kika answers (1.16): asks from mcpock_ask on top of the
        // panel and on the card, a dot on the icon, one notification and one
        // reminder each. Never in the demo.
        if !isDemo {
            let asks = AskCenter()
            _askCenter = State(initialValue: asks)
            panel.asks = asks
            SettingsLauncher.asks = asks
            monitor.askRecords = { [weak asks] in asks?.records ?? [] }
            asks.onChange = { [weak monitor] in monitor?.asksChanged() }
            asks.isListed = { [weak monitor] in monitor?.lists($0) }
            monitor.onConfigsRead = { [weak asks] in asks?.configsRead() }
            asks.onNew = { AskNotifier.shared.post($0) }
            asks.onEnding = { AskNotifier.shared.remind($0) }
            asks.onGone = { AskNotifier.shared.withdraw($0) }
            AskNotifier.shared.open = { [weak panel, weak asks] server in
                guard let panel, let asks else { return }
                panel.showAsk(server: server)
                guard !panel.isPanelShowing else { return }
                let clicked = PanelToggle.toggle()
                Task { @MainActor in
                    // macOS 27.3 no longer opens a MenuBarExtra from code: its
                    // button has no action, and the click does nothing. Look
                    // whether the panel came.
                    for _ in 0..<8 where clicked && !panel.isPanelShowing {
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                    guard !panel.isPanelShowing else { return }
                    // Hidden from the menu bar, or it didn't open: a small
                    // window instead.
                    panel.serverToOpen = nil
                    AskWindowController.shared.show(state: panel, asks: asks)
                }
            }
            AskNotifier.shared.start()
            asks.start()
        }
        // Check from launch (1.7.1), not from the first panel open: before,
        // after an install, restart or login nothing was checked, status.json
        // stayed old and agents got no answer until someone opened the panel.
        monitor.start()
    }

    var body: some Scene {
        // Hidden while the Glass theme's own panel owns the menu-bar item, and
        // while hosting unit tests (1.10.1): a test run must not put a second
        // mcpock icon in the menu bar of the Mac it runs on.
        MenuBarExtra(isInserted: .constant(
            !Self.isHostingTests && !GlassPanelStyle.usesGlassPanel(themeRaw: themeRaw)
        )) {
            MenuBarPanelView(monitor: monitor, panel: panel)
        } label: {
            StatusIconView(aggregate: monitor.aggregate, asksYou: askCenter?.hasWaiting ?? false,
                           text: monitor.menuBarText, spoken: monitor.menuBarSpoken)
        }
        .menuBarExtraStyle(.window)
    }

    /// Every server mcpock currently knows about, normalized — what the
    /// readers use to resolve a call name that can't be split on its own
    /// (a plugin's combined `<plugin>_<server>`, Cursor's dashes-both-ways).
    static func knownServerNames(_ monitor: HealthMonitor) -> Set<String> {
        Set(monitor.groups.map { HealthMonitor.normalizedName($0.name) })
    }
}

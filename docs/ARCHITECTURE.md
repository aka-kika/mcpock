# mcpock — Architecture

How the app is put together (v1.21), how one health check flows end to end, and
the rules that must not regress. For what the app does from a user's point of
view, see the [README](../README.md); for build and test steps, see
[CONTRIBUTING.md](../CONTRIBUTING.md).

---

## 1. The big picture

mcpock is a menu-bar-only SwiftUI app (`LSUIElement`, no Dock icon) built on
Foundation, AppKit, SwiftUI, ServiceManagement, (1.5.2, for one hash)
CryptoKit, and its one third-party dependency, Sparkle 2, for
in-app updates (`docs/THIRD-PARTY.md`). It ships two executables: the app,
and a small MCP server (`mcpock-mcp`) inside the app bundle that lets agents
read what the app found and, since 1.16, ask the user for a switch
(`mcpock_ask`), which only leaves a request in mcpock's own `asks/` folder.

```
 MCPockApp (@main)
   MenuBarExtra(.window)
     label   = StatusIconView         plain glyph, or a small circle and a number
     content = MenuBarPanelView       top line, one list of servers, footer
                 │ reads                 │ opens
                 ▼                       ▼
        ┌──────────────────┐     DetailCardPresenter  (child NSPanel beside the panel)
        │  HealthMonitor   │
        │  @MainActor      │     SettingsLauncher     (NSWindow, three tabs)
        │  servers,        │
        │  groups, timer   │──── StatusWriter ──► ~/Library/Application Support/mcpock/
        └───────┬──────────┘                      status.json + status.md
                │                                        ▲ reads only
     1. discover│(launch, Refresh)          mcpock-mcp (Contents/Helpers/, stdio MCP)
                ▼
   ConfigDiscovery.discover()   AkaSource.discover()
   = AgentRegistry (known paths)   (aka's local sidecar,
   + ConfigScanner (bounded scan)   HTTP, 1.5 s timeout)
     → [ServerConfig]
                │
     2. probe   │ (timer, Refresh, Check again) TaskGroup, off the main actor
                ▼
   StdioProbe ── ProcessRunner + MCPMessageBuffer      (spawn, handshake, kill tree)
   HTTPProbe ─── URLSession (streamable HTTP), SSEProbe (legacy SSE)
                │
     3. results │ applied on the main actor, one at a time as they arrive
                ▼
   servers → groups (one row per server name) → views and the status file
```

`HealthMonitor` is the only stateful coordinator. Views are functions of its
`servers` / `groups` plus `PanelState` (selection, search, the folds, which
card is open).

---

## 2. Module map

### App and coordinator

| File | Role |
|------|------|
| `mcpock/MCPockApp.swift` | `@main`, the `MenuBarExtra`, owns `HealthMonitor` and `PanelState`, starts the monitor when the app launches |
| `Services/HealthMonitor.swift` | Discovery reload, probe cycles (single-flight), smoothing, backoff, pause/pin/hide, grouping, menu-bar verdict, status file scheduling |
| `Services/AppPreferences.swift` | UserDefaults keys; `ProbeInterval` (the Check servers slider stops); `differsAcknowledged` (1.5.2, JSON string: name -> fingerprints) |
| `Services/LaunchAtLogin.swift` | `SMAppService` wrapper |
| `Services/UpdateController.swift` | Owns Sparkle's `SPUStandardUpdaterController` for the app's lifetime; never created while hosting tests |
| `Services/DemoData.swift` | Demo mode for screenshots (`--demo` or `MCPOCK_DEMO=1`, `--demo-widgets` to feed the widgets): a fixed offline sample set and throwaway settings; never scans, spawns or connects |
| `Models/Models.swift` | `ServerConfig`, `ServerSnapshot`, `ServerGroup`, `HealthState`, `ProbeResult`, `ProbeError`, `ServerSource`, `DiffNote` |

### Discovery

| File | Role |
|------|------|
| `Services/AgentRegistry.swift` | `AgentRegistry.known`: exact config paths and labels of the agents mcpock knows. Also `AgentBadge` (logo lookup, monograms, display names) |
| `Services/ConfigScanner.swift` | Bounded, TCC-safe sweep of `~/.config/*`, `~/Library/Application Support/*` and home dot-folders. Never Documents, Desktop or Downloads; skips symlinks and files no agent loads (`excludedFileSuffixes`: `~/.minimax/mcp/mcp.json`, since MiniMax reads only `~/.minimax/mcp.json`) |
| `Services/ConfigShape.swift` | Recognises a config by its shape (JSON `mcpServers` / `servers` / `mcp`, TOML `[mcp_servers.*]`, YAML `extensions:` / `mcp_servers:`); a file counts only if one entry has a `command` or `url` |
| `Services/ConfigDiscovery.swift` | Merges registry and scan, dedupes by canonical path, keeps `enabled: false` / `disabled: true` / parked entries as turned off (`ServerConfig.turnedOff`, 1.14; a Claude Code name in `deniedMcpServers` too), drops projects whose folder is gone; a command given as a list runs, an entry with no command keeps a Not checked row; `ParsedFileCache` parses a file again only when its mtime, size or inode change (1.11) |
| `Services/ClaudeProjectApproval.swift` | A scanned `.mcp.json` server (only files the scan reaches: inside `~/.config`, `~/Library/Application Support` or a home dot-folder; a `.mcp.json` in an ordinary project folder is not scanned) runs only when Claude Code approved it for that folder (`enabledMcpjsonServers`, `enableAllProjectMcpServers`; project settings only in a trusted folder; disabled wins) |
| `Services/MCPServersTOML.swift`, `GooseConfig.swift`, `MCPServersYAML.swift`, `YAMLBlock.swift` | Small parsers for the TOML/YAML shapes agents write (no third-party TOML/YAML). `YAMLBlock` builds a node tree and reads YAML's multi-line scalars: wrapped plain text (Hermes wraps long paths), multi-line quoted text, `|` / `>` blocks, flow `[]` / `{}` |
| `Services/AkaSource.swift` | aka keeps servers in a database, not a file: `GET http://127.0.0.1:6464/api/mcp/servers`, then launches each the way aka does (`bun x`, `python`, `bun run`). Asked only when `AkaListener` finds aka itself on the port (the user's process, inside an app validly signed as `ai.pipali`, or an aka source folder) |
| `Services/ConfigShape.swift` (`GrokBotConfig`) | 1.12: Grok Bot's `~/.grokbot/settings.json` `mcpBoxServers` names become `builtin` rows with no command (they run in xAI's cloud); `AgentRegistry.cloudHosts` gives the row's "Runs in xAI's cloud" wording |
| `AgentRegistry.installedEmptyAgents` / `HealthMonitor.serverlessAgents` | 1.12.1: Grok Bot is listed once installed (its app or `~/.grokbot`), with no servers: `AgentSections.build(emptyAgents:)` and `SettingsAgentsPane.entries(emptyAgents:)` add it with `AgentRegistry.listedWhenEmpty`'s line. 1.13: `settingsOnlyWhenEmpty` keeps Grok Bot's empty row off the panel (`serverlessAgentsOnPanel`), in Settings only |
| `AkaSource.answer` / `AkaSource.needsAccess` | 1.12.2: a 401 or 403 from aka's sidecar lists aka without servers as "Needs access" (calm), through the same serverless-agent path; token handling waits for aka's read-only token |

### The server switch (1.14)

How a switch changes another app's file, only on her click. (The tool switch,
the tool filter and Connect are the other three; all of them write through
`SwitchWriter`.)

| File | Role |
|------|------|
| `Services/Switch/ServerSwitch.swift` | `SwitchMechanism`: how each agent says off (Claude Code's `deniedMcpServers` in `~/.claude/settings.json`, never `~/.claude.json`; `enabled` in TOML and YAML; OpenCode's two shapes; `.parkOutside` for Claude Desktop and Grok Build; `.park`, under `_mcpock_disabled` in the same file, is kept for entries already parked that way and used by no agent). `edited` returns the new text, `verify` checks it is the old one with exactly that change (JSON compared as data, TOML and YAML line by line and through the readers) |
| `Services/Switch/ParkedStore.swift` | Claude Desktop rewrites its config at launch and drops keys it does not know (seen with the real app, 2026-11-10), and a logged-in Grok Build may rewrite `mcp.json` too, so their switched-off entries are moved, as written, into `~/Library/Application Support/mcpock/parked/<agent>.json` (0600) and back on Turn On. The store is written before the config loses the entry and cleaned after it has it again; discovery lists what is in it as turned off The store also keeps the names of the entry's neighbours (`Place`), and Turn On puts it back between them with `JSONSpanEditor.insertMember(after:before:)`: the same place, the same bytes. A store from before 1.18 has no place and the entry goes last. |
| 1.18 additions | `SwitchMechanism.jsonDisabled`: Cline's own `"disabled": true` under `mcpServers.<name>`. `.parkOutside(key:)` now names the object the servers sit in: `mcpServers` for Claude Desktop, Grok Build and Windsurf, `servers` for VS Code (its schema allows no unknown key, so nothing may wait inside that file). A Hermes profile's `config.yaml` (a scan-found file) is switched like Hermes's own, never while it still waits for her OK. `ClaudeProjectOff.swift` reads which Claude Code projects switched a server off (`disabledMcpServers`), for the card's "Off in one project" line: read only. `JSONSpanEditor.removeMember` keeps the comments around an entry it takes out. |
| `Services/Switch/JSONSpanEditor.swift` | Span-level JSON / JSONC edits: one member or element in or out, every other character kept (comments, order, indentation) |
| `Services/Switch/LineSwitch.swift` | `TOMLSwitch`, `YAMLSwitch`: one line changed or added; a layout they can't change safely returns nil, never a guess |
| `Services/Switch/SwitchPlan.swift` | `SwitchPlanner` builds a `SwitchPlan` (per file: plain words, when it counts, masked changed lines) without writing; `SwitchWriter` checks the file is still what the sheet showed, copies it to `backups/` (0600, newest 60), writes a temp file beside it and renames. A symlinked config is written where it really is. While hosting tests only the temporary folder may be written |
| `HealthMonitor.switchPlan` / `applySwitch`, `PanelState.askSwitch` / `confirmSwitch` | A flip opens the sheet (`SwitchSheet` in `DetailCardView`, in place of the card's details); only its button writes. Off in demo mode (`switchesEnabled`) |
| `HealthState.off`, `PanelSection.Kind.turnedOff` | A declaration switched off is listed and never started; a row off in every agent sits in the Turned off fold (`TurnedOffFold`), a row off in some says "Off in Grok Build" |

### Probing

| File | Role |
|------|------|
| `Services/StdioProbe.swift` | spawn → `initialize` → `notifications/initialized` → `tools/list` (only when needed) → terminate; builds the failure reason |
| `Services/ProcessRunner.swift` | Pipes, message reads with timeout, stderr capture, process-**tree** kill (SIGTERM, then SIGKILL); reader threads poll and stop after teardown; at most 256 unread messages |
| `Services/ConfigVariables.swift` | Fills `${VAR}`, `${VAR:-x}`, `${env:VAR}`, `${workspaceFolder}` in a copy of the config before a probe; one it can't fill (outside env values) reads "Not checked" |
| `Services/MCPMessageBuffer.swift` | `[UInt8]`-backed reader: newline-delimited JSON, tolerates `Content-Length` frames and leading noise |
| `Services/MCPJSONRPC.swift` | Request builders, response matching by id, tool parsing |
| `Services/HTTPProbe.swift` | Streamable HTTP: POST JSON-RPC, replays `Mcp-Session-Id`, parses JSON or SSE frames, closes the session |
| `Services/HeadersHelper.swift` | Runs Claude Code's `headersHelper` for an http/sse entry (`/bin/sh -c`, 10 s, process tree reaped, only PATH, HOME and similar plus the server's own env) and merges its headers over the static ones; its output is never logged or stored |
| `Services/ProbeSession.swift` | The probes' ephemeral `URLSession`: redirects followed only to the same scheme, host and port, so headers never reach another host |
| `Services/SSEProbe.swift` | Legacy SSE: GET the stream, read the `endpoint` event, POST, read replies from the stream. Falls back to `HTTPProbe` when the URL isn't really SSE, or when the endpoint names another host |
| `Services/PathResolver.swift` | `~` expansion, env merge, the server's own PATH first, then common bin folders (just before `/usr/bin`), `ELECTRON_RUN_AS_NODE=1` for app-bundle commands |
| `Services/ShellEnvironment.swift` | The login shell's environment (`$SHELL -l -i -c env -0`, 5 s), read once per launch before the first check: the base for starting servers and filling `${VAR}` (1.11) |
| `Services/ListeningPorts.swift` | Who listens on a local port: a quick connect first, then `lsof` with a 3 s kill; used by aka's check and `HostApps` (1.11) |
| `Services/HostApps.swift` | The Mac app a server belongs to (the server's own program inside an `.app`, never Xcode's developer tools or an argument's file; a launcher naming one; a local port an app was seen on, via `lsof` off the main thread, re-checked once per session and forgotten when a plain server answers there). A failing server whose app is closed is `.needsApp` ("Needs Waypoint open"), not broken. `launchedApp` (1.17): a command that is the app's own main program (`CFBundleExecutable`) is never started while the app is closed, since starting it opens the app; the probe is skipped (`ProbeResult.appWasClosed`) |
| `Services/SessionDrops.swift` | 1.12: servers an open Claude Code session lost. Reads `~/.claude/sessions/*.json` (a session is open while its pid runs and is not newer than the session) and those sessions' connect/failure lines in `~/Library/Caches/claude-cli-nodejs/<folder>/mcp-logs-<server>/*.jsonl` (tail only). `HealthMonitor.refreshSessionDrops` after each full cycle and on panel open; `ServerGroup.droppedInSession` (healthy rows Claude Code declares) puts it among what needs her, with the row's words "Lost in a session" and the card note |

### What the UI says (pure, unit-tested)

| File | Role |
|------|------|
| `Services/PanelSections.swift` | What needs her and how much (`needsYou`, `needsYouRank`), and what a search matches (name, an agent's label, a tool's name). The list's order is `PanelEntry.order` in `Views/PanelListView.swift` |
| `Theme/Tokens.swift` | 1.19: the sizes the panel and card share (type, row height, gaps, radii, icon sizes, hover timing), named after the design rules they come from |
| `Services/PanelOverview.swift` | The counts and calls the top of the panel says (`PanelTopView` in `Views/PanelListView.swift`): servers, tools, agents, the calls of each of the last 30 days and their total. It also counts the claude.ai connectors that need her |
| `Services/ServerIcons.swift`, `Views/ServerIconView.swift` | 1.18: a mono icon per server (Simple Icons glyphs and SF Symbols, matched by name, package or URL host; a plain two-bar glyph when none is known). The icon carries the state: nothing while fine, a small `HealthMark` on its corner otherwise. Her own pictures win: a file named like the server in `~/Library/Application Support/mcpock/ServerIcons/` (`ServerIcons.userDirectory`, off in demo mode and tests), read only. The plain icon is asset `server-glyph` (two stacked server units); the menu bar mark is `mcpock-glyph` |
| `Services/AgentSections.swift` | One section per agent with its servers: what `MapModel` builds the list's agents from. 1.5.3: a server counts for an agent only when that agent's own declaration fails, or it differs and that agent is an odd one out |
| `Services/Differs.swift` | "Set up differently": a source whose launch target differs from the majority (aka never counts). 1.5.2: `fingerprints` (SHA-256 of each launch target, deduped) for "Mark as intended" |
| `Services/ShortReason.swift`, `PanelText.swift`, `CardText.swift`, `MenuText.swift` | Every short line, footer summary, card sentence and menu text |
| `Services/HealthHistory.swift` | 1.21, pure: a server's worst state per day with its short reason and the seconds of trouble (`record` after every check, the stretch since the check before capped at 30 minutes), 90 days kept, `marks(for:span:)` for the card's strip, `HealthHistoryText` for its line. `HealthMonitor.recordHealth` writes `health.json` (private, beside `usage.json`) off the main thread; `HealthStrip` (`Views/WindowTop.swift`) draws a dot per day, and a tall mark in its colour for a day with trouble |
| `Services/MenuBarShows.swift` | 1.21, pure: what stands beside the menu bar icon (nothing, how many need her, fine of all in use). `StatusIconView.image(for:asksYou:text:)` draws the number into the one image the menu bar keeps |
| `Services/ToolWatch.swift` | 1.20, pure: a tool's hash and size as the server sent it (`MCPJSONRPC.parseTools` fills them), `ToolBaseline` (names and hashes she last looked at, in preferences), `ToolChange` (new, gone, changed: the row's calm note and the card's lines with OK), and the tool list's size in tokens (bytes / 4, without the tools every agent hides) |
| `Services/NextStep.swift` | 1.13: the "Next step" line under a reason, one pure function: on the card, in `MCPockStatus.Server.nextStep`, so in `status.md` and `mcpock_problems` too. Fixed wording, never a server's own text |
| `Services/ConfigWatcher.swift` | 1.13: notices a changed config (a `DispatchSource` on the file and on its folder, `O_EVTONLY`; a change is an inode, size or modified-time move; settles 1.5 s, at most one call per 10 s). `HealthMonitor.configFilesChanged` reads the files and checks only servers new or changed by the edit. Only `AgentRegistry.known` paths and allowed scan files. Reads only, off in Manual |
| `Services/ErrorExport.swift` | The report of failing servers behind Copy All Problems on the panel's footer |
| `Services/ServerReport.swift` | 1.5.3: the details ⌘C copies for a fine row and the Ask an Agent prompt, built on `StatusSnapshot.server` so they carry the status file's masking |
| `Services/StatusSnapshot.swift`, `SecretMask.swift` | Builds the status file; masks tokens, URL secrets and every env/header value |
| `Services/ConnectSnippets.swift` | What Settings > Agents copies: per-agent snippets and the Copy for Claude prompt |
| `Services/AgentConnect/AgentHost.swift` | The connection state on Settings > Agents' rows (1.10.7): whether each agent's file already has an `mcpock` entry, read with the scan's own readers, and the line to paste. Read-only |
| `Services/AgentConnect/AgentConnector.swift` | Connect and Remove (1.21): text in, text out per format (`JSONSpanEditor`, line edits for TOML and YAML), read back and compared by `verify`, then written by `SwitchWriter`. nil means "not laid out in a way mcpock can change": the file is left alone. Claude Code through its own `claude mcp` command, after `SwitchWriter.backUp` |

### Views

| File | Role |
|------|------|
| `Views/MenuBarPanelView.swift`, `PanelState.swift`, `PanelChrome.swift`, `PanelBackdrop.swift` | The 380 x 588 panel: the top, the search field, the list, the footer, the backdrop (menu material in Light, soft dark in Dark, Apple's `.glassEffect` in Glass). `PanelState` keeps the selection (the open card is the selection), the search, the folds, Hide and its Undo, and the keys: the arrows walk `listIDs`, the list's rows as drawn, and open each card |
| `Views/PanelListView.swift` | 22 Dec 2026: the panel as Kika picked it. `PanelTopView` (one line, the counts, tokens saved in the corner, the calls strip; built on `WindowTop`), `PanelListHeader` (SERVERS / CALLS, a right-click sorts: `ListSort`), `PanelServerList` (what needs her, pinned, the rest by name or by calls, the Turned off and Hidden folds, drawn as headings with `FoldHeading`), `PanelServerRow` (icon, name, an agent's ask, the pin, then a dot and a word, or the calls) |
| `Services/MapModel.swift` | Everything the list holds: servers, claude.ai connectors and the names typed for agents managed online, with their agents and folders, and what needs her in order (`needs`). Pure. It began as the model of a map view, which never shipped |
| `Views/WindowTop.swift` | 22 Dec 2026: the one top of both windows: dot and name, a line under it, the big number in the corner, a strip of days (`CallsStrip`, `HealthStrip`), with nothing written under it until the pointer is on a day (`DayWords`). What stands side by side is on one line: the names, the lines under them, the first row of dots, SERVERS and the last of the card's first facts (`PanelListHeader.line`), the footers. Also `SearchBox` and `onLeftEdge()`, so both windows keep one left and one right edge (`Tokens.edge`) |
| `Views/MapCardView.swift` | The card beside the panel for a connector or a typed address (a server opens `DetailCardView`), with the same top and footer |
| `Shared/NeedsYouColor.swift` | The one blue of what needs her but is not broken, for the panel, the card, the menu bar and the widgets |
| `Views/GlassPanelController.swift` | mcpock's own panel on macOS 27+ (Glass since 1.8, every look since 1.21.1): its own `NSStatusItem` (expanded-interface session) and a clear borderless `GlassPanelWindow` hosting the same `MenuBarPanelView`; the MenuBarExtra item is for macOS 26 only (`GlassPanelStyle.usesOwnPanel`) |
| `Views/ServerRowView.swift`, `HealthMark.swift`, `AgentBadgeView.swift` | A server's right-click menu (`ServerContextMenu`: check again, pause, pin, hide or Show in the list, mark as intended, copy errors, ask an agent) and the actions behind it; the health mark; agent logos |
| `Views/DetailCardPresenter.swift`, `DetailCardView.swift` | The card as a child panel beside the panel, always as tall as the panel: its top and footer stay, and between them scroll the problem box (`CardText.problems` picks why / differs / marked), the facts (`CardText.facts`), the agents with a switch each, then the tools (`CardText.toolLists`: used ones first with their calls, the rest folded with one switch; `ToolSwitchRow`, one line each). One Copy in its footer, beside the tools search and Check again |
| `Views/ConfigPathMenu.swift` | One right-click menu for every config path (Show in Finder, Copy Path, Open Config with a confirmation); what needs a missing file is grey |
| `Views/StatusIconView.swift`, `SpinnableIcon.swift` | Menu-bar icon; the refresh glyph's spin |
| `Views/Settings*.swift`, `Services/SettingsLauncher.swift` | Settings window: General, Agents (one row per agent on this Mac, with its connection), About: 480 x 540, the parts in `SettingsParts.swift` |
| `Services/AppWindow.swift` | The one way to make a real window (Settings, What's New): 480 x 540, traffic lights at 26, 26, never sized from its content |
| `Services/WhatsNew.swift`, `Services/WhatsNewLauncher.swift`, `Views/WhatsNewView.swift` | What's new: `docs/release-notes/<version>.md` (bundled) in a small window, once after an update and from the right-click menu |
| `Services/AppPreferences.swift` (`TestCallLeftovers`) | Removes, at every launch, what the 1.10.7 test builds' test calls left: four settings and `test-requests/` |
| `Services/StatusItemRightClick.swift` | Right-click on the menu-bar icon, and the footer's gear: Settings, Check for Updates, What's New, Quit |
| `Services/GlobalHotKey.swift` | The panel shortcut from any app (1.10; her own keys since 1.12, `PanelShortcut`, default Control-Option-M): a Carbon `RegisterEventHotKey` (no permission prompt), on/off and the recorder in Settings > General, let go while recording; `PanelToggle` opens mcpock's own panel directly (macOS 27+, `toggleFromShortcut`, on the pointer's screen) or clicks the MenuBarExtra item (macOS 26) |
| `Theme/Theme.swift` | Colour tokens (Light semantic, Dark soft dark), fonts, `AppearanceApplier` |

### Hiding single tools (1.15)

Same sheet, writer, backups and checks as the server switch; only the edits are new.

| File | Role |
|------|------|
| `Services/Switch/ToolSwitch.swift` | `ToolMechanism`: each agent's own per-tool setting (Claude Code `mcp__<server>__<tool>` in `permissions.deny` of `~/.claude/settings.json`; Codex `disabled_tools`; Grok `[disabled_mcp_tools]` `<server> = [...]`, keeping its own `__managed_gateway_connectors`; Hermes `tools.exclude`, refused when `include` is set; Goose `available_tools`, an allow list, so hiding writes the other tools and showing all writes `[]`; OpenCode v2 `permissions` deny rules, appended last). `hidden` reads, `edited` writes and `verify` checks: JSON compared as data with mcpock's own rules taken out, TOML and YAML as a short run of changed lines plus the reader. Lists are written on one line; a list over several lines is left alone. Showing everything again removes what mcpock added, so the file is as it was. `TOMLList` and `YAMLEntry` are the line editors |
| `Services/Switch/ToolPlan.swift` | `ToolPlanner.plan` builds a `SwitchPlan` with `tools` set (plain words, when it counts); agents with no setting are `skipped` and shown as greyed rows. `hiddenTools` reads what each declaration hides |
| `HealthMonitor.toolPlan` / `hiddenTools`, `PanelState.askToolSwitch` / `untickedPaths` / `ticked` | A tool switch, **Hide all** or **Show all** opens the sheet; unticked files are left out of the write. After a write the status file is written anew |
| `CardText.toolSections` | The card's tools: used (most calls first), not used in the window, hidden in every agent that can hide tools; one hidden in only some stays in place with "Hidden in Codex" |
| `UsageStore.toolUsage` | Calls per tool in the window and the last day on record, across every agent's records (usage.json version 4; files from before are read once more from the start for the tool counts only) |
| `StatusSnapshot` `hiddenTools` | Per agent, in `status.json`, `mcpock_switches` and `mcpock_server` |
| `StatusSnapshot` `toolCalls` / `usageWindow` | 1.16: each tool's calls in the Usage window and its last day, the card's numbers, in `mcpock_server`; rewritten when `UsageStore.onCountsChanged` fires |

### The tool filter (1.18)

For agents with no setting for hiding single tools (Grok Build, Claude Desktop, VS Code, Cline, Windsurf). A third write, through the same sheet, writer, backups and checks.

| File | Role |
|------|------|
| `Shared/ToolFilterCore.swift` | The rules, pure: how the helper is invoked (`mcpock-mcp filter --hide-file <path> -- <command> <args>`), the hide file (`{"hide": [...]}`), and what happens to one message: a tool list loses the hidden tools, a call to one is answered by the filter, a batch with such a call is answered whole, the server's first answer (`initialize`, or `server/discover`) gets one note at the end of its instructions that names the hidden tools (`hiddenNote`, so an agent does not take a hidden tool for a missing one), everything else passes byte for byte. `HideList` keeps the last good list when the file goes missing |
| `mcpock-mcp/FilterProxy.swift` | The filter itself, a mode of the bundled helper: starts the real server (found on PATH, started directly) with the environment and folder the agent gave the entry, reads the hide file again when it changes, and on a stop signals the server's whole process group. No log, no network |
| `Services/Switch/ToolFilter.swift` | `wrapped` / `unwrapped`: only the entry's `command` and `args` change, checked as data (`verify`). `recognized`: an entry counts as filtered only in an agent's own known file, when it starts a helper inside an app bundle and its hide file sits in `~/Library/Application Support/mcpock/filter/`; anything else is shown and checked as written. `FilterPlanner` builds the `SwitchPlan` (`filter` set): refused from a disk image or a translocated copy, takes the filter off an entry that waits in `ParkedStore`, and empties the hide file on Remove |
| `ConfigDiscovery.parseEntry` | Reads through a recognized filter: `command` and `args` are the server's own, `filterFile` and `filterHelper` are kept. A filtered entry whose helper is gone is reported broken by `HealthMonitor.probeServer` (the agent can't start it) |
| `ToolMechanism.filter` | With the filter on, a tool switch writes only the hide file (mcpock's own: no backup, so it never uses up the 60) |
| `CardText.filterNotice` / `filteredLine`, `DetailCardView.FilterNotice` | The card's offer ("… can't hide single tools. mcpock's filter can." Set up) and the way back (Remove) |

### Not on this Mac (1.18)

| File | Role |
|------|------|
| `Services/ClaudeConnectors.swift` | The Claude account's connectors, as Claude Code lists them: `claude mcp list` parsed for the `claude.ai …` lines (name, host only, state), off by default. Asked when the panel opens and the last ask is older than 30 minutes (the time and the list are saved), on Refresh, and never while mcpock's own check runs. Never written |
| `Services/ManagedOnline.swift` | Agents whose servers live on the vendor's site (Grok web, ChatGPT, Grok Build web, Gemini, Muse): a row per product with an agent on this Mac (or, for Muse, its app or folder), a link, and the server names she typed. Nothing is read. A name typed with its address (`bridge https://…`) is a row of its own, asked like any remote server with no key (`ManagedOnline.check`): it answers, or not; a 401 or 403 counts as answering. Asked when the panel opens (every 30 minutes at most) and on Refresh; only the host is shown |

### Asks from agents (1.16)

| File | Role |
|------|------|
| `Shared/AgentAsk.swift` | `AgentAsk` (one request), `AskRecord` (what became of it: waiting, done, no, expired; `serverGone` says it ended because no config has its server any more, a field and not a state of its own so an older helper still reads the file), `AskBox` (the `asks/` folder: write a new 0600 file with O_EXCL, at most 10; read only plain files of this user, mode 0600, `<uuid>.json`, ask keys only; a day's lifetime) |
| `MCPStatusServer` `mcpock_ask` | Checks the ask against the status file (`StatusReport.checkAsk`), refuses duplicates, writes it, and tells the agent what to say to the user. The client's name comes from `initialize` |
| `Services/Asks/AskCenter.swift` | The app's side: reads and watches the folder, removes what is not an ask, ends asks after a day, and at once when their server is gone (`isListed`, asked again after every read of the configs through `HealthMonitor.onConfigsRead`; unknown until the first read, so nothing ends at launch), keeps the week's answers in `asks-answered.json` (with the ids already notified and reminded), feeds `status.json` |
| `Services/Asks/AskNotifier.swift` | One notification per new ask and one reminder in its last hour, under the same id so there is never more than one, no sound; a click opens the server's card (`PanelState.showAsk`), or `AskWindowController` when the panel doesn't come up: the icon is hidden, or macOS 27.3, where a `MenuBarExtra` button has no action and a click from code does nothing (Glass opens its own panel, `GlassPanelController`) |
| `Services/Asks/NotificationAccess.swift` | Whether macOS shows mcpock's notifications, for the line in Settings > General and its button to System Settings |
| `Views/AskViews.swift`, `PanelState.answerAsk` / `answerAskOnTop` | `PanelAsks` on top of the panel's list (it scrolls with it, and SERVERS under it), and the same ask on its server's card, each with Yes / No; Yes opens the usual sheet on the card with the agent's reason on top, and only its confirm ends the ask as done. The panel's top line says "1 agent asks you" (`PanelTopView.title`), never "All fine". The icon (`StatusIconView` `asksYou`) and the server's row show a dot |

### Usage counts (1.7)

| File | Role |
|------|------|
| `Services/Usage/UsageReader.swift` | The contract: `UsageEvent` (agent, server, date and, since 1.15, the tool name; nothing else), `UsageCursor` (where each source stopped, and the newest call counted from it: a source that starts over counts only newer calls), `UsageReader` |
| `Services/Usage/UsageStore.swift` | Runs the readers off the main thread, daily buckets per (agent, normalized server) and per tool, windows 7 / 30 days / all time, persists counts and cursors to `usage.json`; refresh at most every 10 min after a full cycle |
| `Services/Usage/UsageReaders.swift` | `UsageReaders.all`: the readers in use |
| `Services/Usage/ClaudeCodeUsageReader.swift` | `~/.claude/projects/**/*.jsonl`, `mcp__<server>__<tool>`, byte offsets per file |
| `Services/Usage/GrokUsageReader.swift` | `~/.grok/sessions/*/*/events.jsonl`, `mcp_tool_call_started` (server and tool already split) |
| `Services/Usage/CursorUsageReader.swift` (the label in code and in stored files stays `Cursor`; `AgentBadge.displayNames` shows it as Grok Build) | Cursor's `state.vscdb` (SQLite, read-only; Grok Build moved its chats elsewhere, then `hasRecord` is false and its calls are "not known"), `cursorDiskKV` bubbles with `toolFormerData.name` `mcp-<server>-<tool>`, terminal statuses only, last rowid |
| `Services/Usage/HermesUsageReader.swift` | `~/.hermes/state.db` and each profile's own (`role = 'tool'` rows named `mcp_…`), profiles reported as "Hermes · <name>" |

Where every other agent keeps its calls: [USAGE-SOURCES.md](USAGE-SOURCES.md).

### Desktop widgets (1.8)

| File | Role |
|------|------|
| `Shared/AppGroup.swift` | The App Group id (`P5RB3W3D58.com.mcpock`) and its container URL |
| `Shared/WidgetSnapshot.swift` | `MCPockWidgetSnapshot`: the widgets' small shape of the data, `build(from: MCPockStatus)` |
| `Shared/WidgetSnapshotStore.swift` | Pure read/write of that snapshot as a file in a given directory |
| `mcpock/Services/Widgets/WidgetSnapshotWriter.swift` | App-only: coalesces writes into the App Group container, then asks `WidgetReloadPolicy` whether to call `WidgetCenter.reloadAllTimelines()` |
| `mcpock/Services/Widgets/WidgetReloadPolicy.swift` | Pure: reload only on a real display change, at most once a minute |
| `mcpockWidgets/` (target `mcpockWidgets`, `.appex`) | One widget in three sizes (22 Dec 2026, `Views/StatusWidgetView.swift`): small says if anything needs her with the calls of the last days as dot columns (`CallsDots`); medium and large show a big number, the calls against the month before and, on large, the most used servers. A shared `TimelineProvider` reads the App Group snapshot, `.after(15 min)` fallback refresh. The widgets use their own grey (`WidgetColors.grey`): the system's secondary read 3.95:1 on a light widget |
| `HealthMonitor.widgetCalls`, set in `MCPockApp` | 22 Dec 2026: what the widget says about calls: 60 days of calls per day (the last 30 shown, the 30 before for the change), the tool count, and the three most used servers (`UsageStore.totals`, one pass). Nil with Usage off |

`MCPockStatus.perAgent` (optional field, `StatusSnapshot.build`) still fills
the snapshot's `agents`, for the status file and older widgets.

### The helper (`mcpock-mcp`) and shared code

| File | Role |
|------|------|
| `mcpock-mcp/main.swift` | stdin loop: one JSON-RPC line in, at most one out |
| `Shared/MCPockStatus.swift` | The status file's model (schema 1). Compiled into the app and the helper |
| `Shared/MCPStatusServer.swift` | `initialize`, `ping`, `tools/list`, `tools/call`, the setup skill (`skills/list`, `skills/get`, `resources/list`, `resources/read`), empty prompts; and the same without a handshake (spec 2026-07-28): `server/discover`, requests with their version in `_meta`, results with `resultType`, the server's name and, on lists, `ttlMs` and `cacheScope` |
| `Shared/SetupSkill.swift` | The first-time setup skill, served as the MCP Skills extension says (SEP-2640, `io.modelcontextprotocol/skills`). The text is `skills/setup/SKILL.md`, bundled at `Contents/Resources/skills/setup/SKILL.md`, found from the helper's own path and read once at start, so an update of the app never changes it under an open session. With no file there the server doesn't mention skills |
| `Shared/StatusReport.swift` | The text answers of `mcpock_status`, `mcpock_problems`, `mcpock_server` and `mcpock_switches` (1.14: what is off, and where; 1.16: tool calls, asks), and `mcpock_ask`'s checks and answer, including "isn't running" and "results are old" |

The helper also compiles `MCPJSONRPC.swift` and `Models.swift` from the app
(see `project.yml`). It is embedded at `mcpock.app/Contents/Helpers/mcpock-mcp`
and signed with the app.

---

## 3. One refresh, end to end

**Two cadences, kept apart on purpose.**

- **Discovery** (registry + scan + aka) runs when the monitor starts (at
  launch, 1.7.1), on **Check again**, and on the footer's round arrow
  (`startRefreshAll()` → `refreshAll()`). A timer round (`timerTick`, 1.12)
  reads only the known files: the registry paths and the files the last full
  scan found (`discoverKnownFiles` → `ConfigDiscovery.discover(knownScanFiles:)`
  → `ConfigScanner.scan(files:)`), no folder walk; `ParsedFileCache` parses a
  file again only when its stamp changed. It runs in `Task.detached(priority: .utility)` (the
  replaceable `HealthMonitor.discover` closure, stubbed in tests), then `HealthMonitor.merged`
  folds it into `servers` on the main actor: a server whose id and probe spec
  are unchanged keeps its health, tools and backoff; a changed spec starts over
  as `.unknown`. Hidden, pinned and paused choices are never pruned.
- **Probing** runs on the timer (Settings > General > Check servers: 1 min to
  4 h, 15 min by default since 1.12, or Manual = no timer), after a Refresh, and per server on **Check
  again**. Everything goes through `refreshNow(force:)` → `runProbeCycle`.

**Who gets launched.** Spawning has side effects (an OAuth server can open a
browser login), so `shouldProbe` filters first:

- **Paused** servers are never launched, not even by Refresh.
- **Needs <App> open**: a check that fails while the server's Mac app is closed reads `.needsApp`, a calm state with no backoff, never among what needs her or counted as broken. Opening the app checks its servers again after a moment. A server that is the app's own program is not started at all while the app is closed (1.17, Native Screen reopened at every check).
- **Backoff:** after repeated failures a server is re-checked after 5 min,
  then 15 min, then hourly. Refresh (`force: true`) skips backoff, never pause.
- **Self-managed** (`"builtin": true`: servers that run inside their host
  app) are never probed; they show a neutral dash.
- **Dedup:** identical probe specs (same command, args, env and folder, or
  same URL and headers) are probed once and the result is shared.

**One cycle.**

1. A `TaskGroup` probes every due target in parallel, off the main actor.
   On a timer round, tools are fetched only when a server moves **into**
   healthy; Refresh (`force`) and Check again always fetch them.
2. Each result is applied on the main actor as soon as it arrives
   (`apply(_:at:)`), so the list fills in live.
3. **Smoothing** (`smoothedState`): one transient failure (a timeout) shows
   slow; a second one, or any definitive failure (spawn error, non-zero
   exit), shows broken. HTTP 401/403 is a stable
   "needs sign-in" that never escalates. Any success resets to healthy.
4. `groupByName` collapses instances with the same normalised name into one
   `ServerGroup` (worst state wins) and attaches "set up differently" notes.
   A row marked as intended whose fingerprints still match gets them
   in `acknowledgedDiffers` instead, and an empty `differs` (1.5.2).
5. The panel's list, the menu-bar icon (`iconState`), the widgets and the
   status file (coalesced write after 800 ms) all update from that.

**stdio probe.**

```
resolve command (PATH, ~, env; app-bundle binary → ELECTRON_RUN_AS_NODE=1)
  → spawn (ProcessRunner)
  → write initialize (one JSON object + "\n")    read reply by id, 20 s budget (retried once)
  → write notifications/initialized
  → write tools/list (only if needed)           read reply by id
  → terminateAndReap(): SIGTERM the tree, wait, SIGKILL the tree
```

On failure the reason includes the exit code and the tail of stderr, for
example `Non-zero exit (1) — Error: MISSING_API_KEY`.

**Servers with no handshake.** The MCP spec of 2026-07-28 drops `initialize`:
every request carries its version in `_meta`, and a server answers
`server/discover`. The probe still opens with `initialize`, which every older
server needs. Only when that is refused does it send `server/discover`
(3 s to answer on stdio): a result that lists a version from 2026-07-28 on, or
one of the spec's own error codes (-32020 to -32099), is such a server, and
`tools/list` then goes out with the version in `_meta` and no
`notifications/initialized`. One that names another version is asked once more
with it. Any other answer, or none, leaves the error the server gave to
`initialize` (`MCPJSONRPC.discoverOutcome`).

**HTTP probe.** `initialize` (POST) → keep `Mcp-Session-Id` → replay it and
`MCP-Protocol-Version` on the next POSTs → `DELETE` the session. Replies can
be JSON or SSE frames. A config typed `sse` is tried as legacy SSE first and
falls back to streamable HTTP, because many configs label streamable servers
`sse`. A refused `initialize` (a JSON-RPC error, a 400 or a 404) is followed by
`server/discover` as above, with the `MCP-Protocol-Version` and `Mcp-Method`
headers the spec of 2026-07-28 wants; such a server has no session, so nothing
is replayed or deleted.

---

## 4. The panel, the card and the helper

- **The panel is a fixed 380 x 588, and the card is always as tall.** `MenuBarExtra` sizes its window once and
  never resizes it, so every block has a fixed height and the list gets what
  the chrome leaves (`listHeight(searchOpen:)`, `PanelLayoutTests`).
- **The detail card is a child `NSPanel`** beside the panel
  (`SidePanel` helpers). It can never become key: the MenuBarExtra window
  closes the moment it loses key, so a card that took focus would close its
  own parent. Keyboard input stays in the panel and `PanelState`'s key monitor
  drives both windows. Compare (titled "Compare setups") swaps the card's
  content instead of opening a sheet for the same reason.
- **On macOS 27+ the panel is not the MenuBarExtra window, in any look.** macOS
  27.3 no longer opens that window from code (its button has no action), so the
  shortcut, the welcome and a clicked notification opened nothing. It also
  blurs the desktop with its own material before the panel's glass sees it, so
  Glass inside it only showed a white haze. `GlassPanelController` shows the
  panel in a clear `NSPanel` instead, opened and closed by the menu bar's
  expanded-interface session, or by the shortcut without one; outside clicks,
  Escape (after card, compare and search, `PanelState.requestClose`) and
  another mcpock window taking key end it with `session.cancel()`. The content
  view is installed on open and removed on close, so its
  `onAppear`/`onDisappear` still run.
- **Settings is an `NSWindow` of fixed size** (`SettingsLauncher`), never sized
  from its content (that caused an AppKit constraint-loop crash in 2026-08).
- **The status file** is written by `StatusWriter` only from the running app
  (never from the unit-test host). `mcpock-mcp` reads it and nothing else. It
  says when the app isn't running (pid gone) or when results are old (older
  than 3 check intervals, at least 10 min; 1 h in Manual).

---

## 5. Threading

- `HealthMonitor` and `PanelState` are `@MainActor`; all state they publish
  changes on the main actor.
- Probes are `nonisolated` and run in a `TaskGroup`.
- `ProcessRunner` is `@unchecked Sendable` and guards its state with
  `OSAllocatedUnfairLock`. A read races a timeout in a child task group.
- **Single flight:** a timer tick rides an in-flight cycle; a forced refresh
  waits for it (`awaitInFlightCycle`) and then runs its own. Per-server
  refresh waits too.
- **`isRefreshing` comes from a hold count** (`refreshHolds`): each probe
  cycle holds it, and `startRefreshAll()` takes a hold synchronously on the
  tap, before the Task hop and discovery, so the footer spins at once (1.5.1).
  Never assign `isRefreshing` directly. The card's Check again spins from
  `PanelState.checkingNames`, also set synchronously; 1.5.3: the row's
  `HealthMark` turns into a spinning arc from the same set.

---

## 6. Rules that must not regress

1. **No orphan processes.** Probes end in `terminateAndReap`, which signals the
   whole process tree (`npx` → `node` is the classic leak). Both terminate paths
   claim termination once; a reaped pid is never signalled again (pid reuse).
   `ProcessCleanupTests`.
2. **Timeout-raced continuations resume on cancel** (`withTaskCancellationHandler`
   in `waitForMessage`), or a silent server deadlocks the probe and leaks. Fast
   mocks never hit this path: check probe changes against a slow or silent
   server. `testReadMessageTimesOutWithoutHanging`.
3. **stdio is newline-delimited JSON**, not `Content-Length` frames. Test mocks
   must speak NDJSON too.
4. **stderr is drained before waiters are woken**, or failures regress to "No response".
5. **Streamable HTTP needs `Mcp-Session-Id` replayed** on every follow-up.
6. **Every probe trigger goes through `refreshNow()`**; never loop on
   `await task.value` for a task another continuation clears (the v1.4.1
   100% CPU bug).
7. **Discovery stays off the main thread** and out of `runProbeCycle()`.
8. **`start()` is idempotent** (`hasStarted`): `onAppear` fires on every panel
   open, and Manual mode must not re-probe on open.
9. **`MCPMessageBuffer` stays `[UInt8]`-backed** and its noise skip stays a loop
   (a `Data` index crash and a stack overflow both happened). A negative
   `Content-Length` throws. `MCPMessageBufferTests`.
10. **The scan stays TCC-safe**: no Documents/Desktop/Downloads roots, symlinks
    skipped, the one-endpoint gate kept, `excludedDirs` entries lowercase.
    `ConfigScannerTests`.
11. **Nothing secret leaves the app.** The status file carries env and header
    **names** only; `SecretMask` masks the rest. `StatusSnapshotTests`,
    `SecretMaskTests`.
12. **mcpock writes another app's config only in four cases, on her click:**
    the server switch (1.14), the tool switch (1.15) and the tool filter's Set
    up and Remove (1.18), after the sheet showed the change, and Connect and
    Remove (1.21), which add or take out mcpock's own entry (for Claude Code
    through its own `claude mcp` command): `SwitchWriter`
    is the single write path, every write is checked (`ServerSwitch.verify`),
    backed up and done in one rename, and a file that changed since the sheet
    is refused. No other feature writes a config. The helper writes no
    config: `mcpock_ask` (1.16) leaves one checked request file (0600, at most
    10) in `asks/`, and only her Yes, through the same sheet and confirm, runs
    the switch (`PanelState.answerAsk`). Open Config asks first, with Cancel
    as the default button.
    `ServerSwitchTests`, `SwitchPlanTests`, `SwitchPanelTests`, `ToolSwitchTests`, `AgentAskTests`.
13. **Sandbox off; the only entitlement is the App Group** the widgets read
    their snapshot from. No sandbox is needed to spawn servers and read configs
    under `~`. Hardened runtime is added only when `scripts/release.sh`
    signs with Developer ID.
14. **Theme through `AppearanceApplier`**, only on mcpock's own windows: the
    menu-bar icon always follows the system bar. A `MenuBarExtra` label keeps
    only one image, so the badged icon is drawn as a single `NSImage`.
15. **The panel has a fixed height**, and child panels never become key.
16. **"Mark as intended" stores fingerprints, never targets** (a URL can hold
    a token), and only silences the differs note: an acknowledged row is still
    probed and its failures still count. `DifferentOnPurposeTests`.
17. **⌘C's details and Ask an Agent go through `StatusSnapshot.server`**
    (1.5.3), so the clipboard gets the status file's masking. Ask an Agent
    asks the agent to investigate and advise, never to change anything first.
    `ServerReportTests`.
18. **Per-agent attribution** (1.5.3): an agent in the majority of a server
    set up differently sees it as fine; only the odd ones out count it.
    `AgentSectionsTests`.
19. **A hidden server's row has an id of its own** (`PanelServerList.hiddenID`):
    with the id of the row it gets back in the list, it kept its dimmed look
    there after "Show in the List". The arrow keys walk `PanelState.listIDs`,
    and the list scrolls to the row as drawn.
20. **Animations end.** Nothing in the panel repeats forever: the spinning
    arcs are `TimelineView`s that stop with their state, and Reduce Motion
    is respected.
21. **Usage readers only read, and keep four facts.** Agent, server, tool, date:
    never arguments, results or chat text. SQLite stores open read-only
    (never a write, never a WAL checkpoint). `UsageTests` and each reader's tests.
22. **Usage starts after discovery.** Grok Build and Hermes split call names
    against the known server names, and a cursor never goes back, so
    `MCPockApp` starts `UsageStore` only once `monitor.groups` has names.
23. **Settings copy before anything reads defaults** (`MCPockApp.init`,
    1.6.1): `HealthMonitor.init` loads hidden, paused and marked servers once.
24. **The own panel's status item is made once, at launch**, never from a
    defaults notification: creating an `NSStatusItem` writes defaults, which
    posts `UserDefaults.didChangeNotification` (following the theme that way
    created items without end and crashed at launch, 1.8 development). It has
    its own `autosaveName`: AppKit saves visibility per creation slot, and the
    MenuBarExtra item's "hidden" slot made the icon vanish.
25. **`HealthMonitor.groups` is cached per change** (`groupsCache`, cleared by
    `servers` and `differsAcknowledged`). Anything new it depends on must
    clear the cache too, or rows go stale. `testGroupsFollowTheServerList`.
26. **`UpdateController` never starts while hosting unit tests** (1.9.0,
    same `isHostingTests` guard as `StatusWriter` and
    `WidgetSnapshotWriter` in `MCPockApp.init`): a test run must never reach
    the network, touch Sparkle's real "last checked" defaults, or show its
    permission prompt. `scripts/release.sh` signs Sparkle's nested
    `Autoupdate` and `Updater.app` with Developer ID before the app, same as
    the helper and the widget, and removes the unused XPC services first
    (mcpock isn't sandboxed) — never `--deep` there either.
27. **Tests never touch the real clipboard.** Every copy goes through
    `PanelState.copyToPasteboard`, which writes to a named pasteboard while
    hosting tests: the test host runs on the developer's own Mac. Tests read
    `PanelState.pasteboard`, never `NSPasteboard.general`.
    `testCopyingInATestLeavesTheRealClipboardAlone`.

---

## 7. Adding an agent

- **It writes a standard shape** (`mcpServers` JSON, `[mcp_servers.*]` TOML,
  `extensions:` or `mcp_servers:` YAML) in `~/.config`, `~/Library/Application
  Support` or a home dot-folder: the scan already finds it. Add a row to
  `AgentRegistry.known` only for a clean label or a path the scan can't reach.
- **It has a new shape:** add a `ConfigShape` case and a parser that
  normalises into the JSON entry shape (`command`/`args`/`env`/`url`/`headers`),
  plus fixtures in `ConfigFormatTests` / `ConfigShapeTests`.
- **Logo:** add an `agent-<name>.imageset` (vector template, cleaned SVG) and a
  `logoNames` / `logoAliases` entry; `AgentBadgeTests` checks every mapped
  asset loads. Credit it in `docs/THIRD-PARTY.md`.
- **Connect snippet:** add a `ConnectSnippets.targets` row with its format.

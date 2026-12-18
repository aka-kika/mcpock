<p align="center"><img src="docs/images/mcpock-app-icon-light.png" width="128" alt="mcpock icon"></p>

# mcpock

<p align="center">
  <a href="#install"><img src="https://img.shields.io/badge/macOS-26%2B-555?logo=apple" alt="macOS 26 or later"></a>
  <a href="docs/DEVELOPING.md"><img src="https://img.shields.io/badge/Swift-SwiftUI-F05138?logo=swift&logoColor=white" alt="Swift and SwiftUI"></a>
  <a href="#install"><img src="https://img.shields.io/badge/signed%20%26%20notarized-Developer%20ID-6b8e6b" alt="Signed and notarized by Apple"></a>
  <a href="#connect-an-agent"><img src="https://img.shields.io/badge/MCP-5%20tools-7a8fb0" alt="MCP server with 5 tools"></a>
  <a href="docs/THIRD-PARTY.md"><img src="https://img.shields.io/badge/dependencies-1%20(Sparkle)-6b8e6b" alt="One dependency: Sparkle"></a>
  <a href="docs/release-notes/1.19.0.md"><img src="https://img.shields.io/badge/version-1.19.0-7a8fb0" alt="Version 1.19.0"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-888" alt="MIT License"></a>
</p>

<p align="center"><a href="https://mcpock.com">mcpock.com</a> · <a href="https://github.com/aka-kika/mcpock/releases/latest">latest release</a></p>

A small Mac menu bar app for the MCP servers your AI agents use: see what is broken, turn servers on and off per agent, and hide the tools you never use, so they stop loading every time. MCP (Model Context Protocol) servers are the small programs that give agents like Claude Code, Cursor or Codex their extra tools. mcpock knows where 19 agents keep their servers, finds them, starts each one the way the agent would, and checks that it answers: fine, broken, slow, waiting for a sign-in, or set up differently from one agent to the next. It changes a config only when you flip a switch, and shows you the change first.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/mcpock-panel-servers-dark.png">
    <img src="docs/images/mcpock-panel-servers-light.png" width="380" align="top" alt="mcpock's panel on the Servers tab, with made-up demo servers: three numbers on top (14 servers in 7 agents, 27 of 30 tools on, 337 calls in 30 days), the line '4 servers need you' ending in '1 broken · 3 need you', then under Needs you postgres (quit on start), figma (slow), notion (needs sign-in) and stripe (set up differently in Cursor and Claude Desktop), and under All servers brave-search, context7, filesystem and github, each with its icon, its calls and its tools, such as '60 calls' and '6/8 tools'.">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/mcpock-card-broken-dark.png">
    <img src="docs/images/mcpock-card-broken-light.png" width="340" align="top" alt="The card of the broken demo server postgres: a red diamond and the word Broken, '3 calls since Nov 22', a box 'Why it is broken' with the error from Codex (connect ECONNREFUSED 127.0.0.1:5432), the next step in plain words, a link that shows the config file in Finder and the buttons Ask an agent and Copy errors, then the one agent that uses it with its config file, and Check again, Pin and Hide.">
  </picture>
</p>

- macOS 26 or later, Apple Silicon. Lives in the menu bar only: no Dock icon, no window.
- Swift and SwiftUI, one dependency (Sparkle, for signed updates).
- Reads Claude Code, Claude Desktop, Cursor, Windsurf, Codex, Grok, Goose, Hermes, OpenCode, VS Code and more, plus any standard MCP config it finds.
- Turns a server or a single tool off per agent, shows each change before it writes, and ships its own small MCP server, so you can say "check my mcpock" to an agent.

## Problems first, in plain words

When you use more than one agent, the same MCP server ends up in several config files, each written a little differently. One day a tool quietly stops working in one agent and not the others, and the agent rarely says why. mcpock gives you one place to look.

It starts each local server (or calls a remote one), does the MCP handshake, asks for its tool list, then stops it. It does this every 15 minutes by default (1 minute to 4 hours, or only when you click Refresh), and checks a server again within seconds when you save its config.

Three numbers sit on top of both tabs, each in the middle of its own third of the panel: **Servers**, **Tools on** (how many of all, "27 of 30 total") and **Calls** (with Usage counts on, the calls of the last 30 days), each with a thin bar under it: how many servers are fine, how many tools are on, calls per day. When something needs you, one line under them says so ("4 servers need you", and what kind: "1 broken · 3 need you"); click it to list only those. On the **Servers** tab every server has its own icon: a mono mark for well-known servers, a plain two-bar server mark for the rest. A server that is fine shows the icon alone. Any other state is a small mark on the icon's corner, a shape and not only a colour:

| Mark on the icon | Means |
|------------------|-------|
| None | Fine: it started and listed its tools |
| Ring (amber) | Slow (no answer in 20 s, tried twice; 10 s for a remote server) or needs sign-in (HTTP 401/403) |
| Ring (grey) | Still checking |
| Diamond (red) | Broken: could not start, quit on start, or refused the handshake |
| Dash (grey) | Turned off or paused by you, runs inside its own app, signed in by the agent, a `${VAR}` it cannot fill, or its Mac app is closed |

Each row ends in its tools: "7 tools", or "5/7 tools" when some are turned off, or "No tools" for a broken server that never listed any. With Usage counts on, its calls stand beside them ("60 calls"; a dash when there is no count), and the arrows at the top of the list sort it by calls, least used first, to show what you could remove or replace; **7 d**, **30 d** and **All** beside them set the time span. A row that needs you ends in its next step as a button (**Allow**, **Check again**, **Ask an agent** or **Compare**). The list starts with *Needs you*, then your pinned servers, then *All servers*; the ones you turned off everywhere fold away at the end, and under them **Changed this week** lists the servers that were added to an agent, removed from one, or changed their tools in the last 7 days. To give a server your own icon, see the [FAQ](docs/FAQ.md).

Click a row for its card: the full error with **Copy errors** and **Ask an agent**, which agents use the server and where their configs live, its tools with each one's calls and size, its calls in your time span and since the first one on record ("60 calls in 30 days · 91 since Oct 18"), and **Check again**, **Pin** and **Hide**. **Health** on the card shows the last 7 or 30 days, one mark a day (a dash for a fine day, a bar for a day with trouble), and says it in words: "Fine 28 of 30 days. Last problem 15 Dec: could not start, about 2 h."

The menu bar icon stays plain while all is fine; no blinking, no notifications. A number beside it is your choice in Settings > General: how many servers need you, or how many are fine ("4/6"). Control-Option-M opens the panel from any app, and the arrow keys, Return, Cmd-F and Cmd-R work as you would expect.

## One line per agent

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/mcpock-panel-agents-dark.png">
    <img src="docs/images/mcpock-panel-agents-light.png" width="380" alt="mcpock's panel on the Agents tab, with made-up demo data: the same three numbers on top and the line '4 servers need you', then one line per agent, each with its logo (Claude Desktop, Codex / ChatGPT desktop, Cursor, Goose, Hermes, Claude Code and Grok), with a ring or a diamond where one of its servers needs you and a count such as '2/3 servers', and under them the Claude account section with three connectors: Linear not answering, Canva off in shop, Gmail fine with 41 calls.">
  </picture>
</p>

The panel opens on the **Agents** tab: one line per agent, the ones that need you first, each saying how many of its servers are on ("21/29 servers"). Open one to see its servers and its config file. Turn on **Usage counts** in Settings > General to see how many times each agent called its servers in the last 30 days, on the open agent's first line, and each tool's calls on a server's card (read from Claude Code, Grok, Cursor and Hermes history on your Mac; off on a new install, while an install from before 1.13 that never touched the setting kept counting).

Two more sections follow the agents, for servers that are not in a file on your Mac:

- **Claude account:** the claude.ai connectors of your account, as Claude Code lists them: connected, not answering, needs sign-in, or off in a project, and with Usage counts on, how many times Claude Code called each. Off until you turn on **Include claude.ai connectors** in Settings > Agents, because mcpock has to ask Claude Code, and Claude Code starts its servers to answer. It asks at most every 30 minutes.
- **Managed online:** Grok web, ChatGPT, Cursor cloud, Gemini and the Muse app keep their servers on their own sites, where mcpock can't read them. Each gets a row that opens its page; type their server names in Settings > Agents if you want them listed. A name with its address after it (`feed https://example.com/mcp`) gets a row of its own: Answers or Not answering.

<p align="center"><img src="docs/images/mcpock-desktop-widgets-dark.png" width="524" alt="mcpock's four desktop widgets in dark mode, with made-up demo servers: Status, a ring of all servers with the number 4 that need you inside; Problems, the same ring beside the three servers that need you, postgres not answering, figma slow and notion needs sign-in; and Agents in small and medium, a ring per agent with the agent's logo inside."></p>

Desktop widgets show the same at a glance: **Status** (small), **Problems** (medium) and **Agents** (small and medium). Right-click the desktop, **Edit Widgets…**, and search for mcpock.

## Set up differently, side by side

When one agent launches a different command or address for the same server than the others (often an old path), the row says so, and **Compare** on the card shows each agent's version side by side, with secret values hidden. The same runtime in another folder is not a difference. If the agents are meant to differ, choose **Mark as intended**; the note comes back by itself if an agent's setup changes later.

When a server drops inside a Claude Code session that is still open, its row says "Lost in 1 open Claude Code session: run /mcp there", even while mcpock's own check reaches it.

## You flip the switches

A switch beside each agent on a server's card turns that server on or off there, and a switch beside each tool hides that tool from your agents. mcpock uses each agent's own setting where it has one (Claude Code's blocked and deny lists, `enabled` and `disabled_tools` lines in Codex, Grok, Goose, Hermes (its profiles too) and OpenCode, `disabled` in Cline), shows you the change first and saves a backup of the file. Claude Desktop, Cursor, VS Code and Windsurf have no off setting, so a server you turn off there waits in mcpock's own folder and moves back when you turn it on, into the same place in the file it came from. Nothing is deleted, and one click turns it back.

The switches work in 11 agents: Claude Code, Claude Desktop, Cursor, Windsurf, VS Code, Cline, Codex, Grok, Goose, Hermes and OpenCode. The other 8 that mcpock reads (Antigravity, Continue, Grok Bot, Kimi Code, MiniMax, Muse Code, aka and Tinycast) are read only: mcpock checks their servers and shows what is wrong, and changes nothing there.

Agents can't flip a switch. They can only ask: an ask shows on the server's card with its reason and Yes and No, and only your Yes changes anything, through the same sheet. Everything else mcpock does only reads.

## Hide single tools where the agent can't

Cursor, Claude Desktop, VS Code, Cline and Windsurf have no setting for hiding one tool of a server. For those, a server's card offers mcpock's **filter**: press **Set up**, read the change, confirm. That agent then starts mcpock's small helper, the helper starts the server and leaves out the tools you turn off. The server's own command, arguments and keys stay in the entry, word for word, and **Remove** on the card puts the entry back as it was. The agent is told which tools are hidden (one short note with their names), so it never takes a hidden tool for a missing one and can ask you to show it.

The filter is for servers that run as a command, not for remote ones (a URL). Its entry holds the path of mcpock.app, so remove the filter before you move or delete mcpock; until then that agent can't start the server, and mcpock shows it as broken and says why.

## Connect an agent

mcpock includes `mcpock-mcp`, a small MCP server that only reads the status file mcpock writes after each check. In this role it never starts a server and never changes a config. (The same helper is what the tool filter starts, in a separate mode, for an agent you set the filter up for.)

**The easy way:** Settings > **Connect** > **Copy for Claude**, then paste into Claude Code. **By hand:** Settings > Connect shows which agents already have mcpock, with the right line for each. For Claude Code:

```bash
claude mcp add --scope user mcpock -- /Applications/mcpock.app/Contents/Helpers/mcpock-mcp
```

For agents that use `mcpServers` JSON (Claude Desktop, Cursor, Windsurf, Cline and most others):

```json
{
  "mcpServers": {
    "mcpock": {
      "command": "/Applications/mcpock.app/Contents/Helpers/mcpock-mcp",
      "args": []
    }
  }
}
```

Then ask your agent to "check my mcpock". The tools it gets:

| Tool | Answers |
|------|---------|
| `mcpock_status` | Counts: how many servers are fine, broken, slow, need a sign-in or are set up differently, and when mcpock last checked |
| `mcpock_problems` | Every server that needs attention, with the reason, the agents and the config files involved |
| `mcpock_server` | Everything about one server, by name, with each tool's calls and last use (when Usage counts are on), roughly how big its tool list is, and whether its tools changed since you last looked |
| `mcpock_switches` | Which servers are turned off, and in which agents, which tools are hidden, and what became of each ask |
| `mcpock_ask` | Asks you to hide or show a tool, or turn a server off or on, with a reason. Changes nothing by itself |

The first four only read. Secrets are masked. If mcpock isn't running, hasn't checked yet, or its results are old, the answer says so.

## Privacy

- To check a local server, mcpock runs the exact command from your config, the same thing your agent runs, then stops it and its child processes. Paused servers are never started.
- mcpock's own network connections are to the remote MCP servers in your configs and to mcpock.com to check for updates. No accounts, no analytics. With claude.ai connectors turned on, it runs `claude mcp list`, and Claude Code talks to claude.ai as it always does.
- It writes to an agent's config in three cases only, each after showing you the change and saving a backup: a server on or off, a tool hidden or shown, the tool filter set up or removed.
- Anything that looks like an API key is masked wherever mcpock shows or stores it. The status file for agents holds env and header names, never their values.
- Usage counts keep only the agent, the server name, the tool name and the day: never a message, an argument, a result or a file path.
- A server's health by day is kept on this Mac for 90 days: a state, a short reason with keys hidden, and roughly how long.
- Why no App Store: its sandbox would stop mcpock from starting servers and reading configs in your home folder.

Every detail: [docs/PRIVACY.md](docs/PRIVACY.md).

## Install

```bash
brew install --cask aka-kika/tap/mcpock
```

Or download `mcpock.dmg` from [mcpock.com](https://mcpock.com) or the [Releases](https://github.com/aka-kika/mcpock/releases) page, open it and drag **mcpock** to Applications. It is signed and notarized by Apple and updates itself (Sparkle; you are asked before the first automatic check).

Needs macOS 26 or later on Apple Silicon. Launch it and look for its icon in the menu bar. If one of your servers lives in Documents, Desktop or Downloads, macOS asks whether mcpock may open that folder: click **Allow**, since mcpock has to start the server from there. Turn on **Open at Login** in Settings > General if you want it always there.

## Docs

- [docs/SUPPORTED-AGENTS.md](docs/SUPPORTED-AGENTS.md): every agent mcpock reads, its config file and format, and the special cases.
- [docs/PRIVACY.md](docs/PRIVACY.md): what mcpock runs, reads, writes and sends.
- [docs/FAQ.md](docs/FAQ.md): what each state means, what to do about it, and how to uninstall (remove the tool filter first).
- [docs/DEVELOPING.md](docs/DEVELOPING.md): build, test, how it works, adding an agent, release.
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): the module map, one refresh step by step, the rules that must not regress.
- [docs/THIRD-PARTY.md](docs/THIRD-PARTY.md): Sparkle, the agent logos and the server icons, with their licenses.
- [docs/THANKS.md](docs/THANKS.md): the open-source Mac apps mcpock's interface learned from, with thanks to their authors.
- [docs/release-notes/](docs/release-notes/): what changed in each version.

## Release

Each version's notes are in [docs/release-notes/](docs/release-notes/); the newest is [1.19.0](docs/release-notes/1.19.0.md). Signed and notarized DMGs are on the [Releases](https://github.com/aka-kika/mcpock/releases) page and mcpock.com. How a release is built: [docs/DEVELOPING.md](docs/DEVELOPING.md#release).

## Contributing

Issues and pull requests are welcome. mcpock is small on purpose: read [CONTRIBUTING.md](CONTRIBUTING.md) first.

## License

MIT. See [LICENSE](LICENSE).

---

Made by **Kika** ([aka-kika](https://github.com/aka-kika), [akakika.com](https://akakika.com)).

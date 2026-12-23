# mcpock — Observability: what fits, what doesn't

A decision record for the recurring question: *"Which tools are actually used,
which are slow, which hallucinate, which leak tokens — the Datadog for MCP. Should
that be part of mcpock?"* Companion to the out-of-scope list in
[CONTRIBUTING.md](../CONTRIBUTING.md#out-of-scope) and
[docs/ARCHITECTURE.md](ARCHITECTURE.md) (how it fits together).

**Status (v1.21):** decision recorded. Usage counts (option 2 below, counts only)
shipped in 1.7, the size of a tool list and the tokens saved in 1.20 and 1.21, health by
day in 1.21. Error rates, result sizes and per-call latency are not built. Anything else here needs a deliberate
product decision before implementation — the app is intentionally small.

---

## The constraint that decides everything

mcpock is **not in the MCP data path.** On each check it spawns each server *itself*
(`StdioProbe` / `HTTPProbe`), runs its own `initialize` + `tools/list` handshake,
then tears the process down (see [ARCHITECTURE.md §3](ARCHITECTURE.md)). It does not
observe the real Claude Code / Grok Build / Claude Desktop → server
traffic. (One exception carries it: a server with mcpock's tool filter is started
by mcpock's helper, which passes every message on and keeps none of it.) So real tool **invocations**, their latency, and their token usage are
invisible from where it sits today.

That single fact separates what is honestly buildable *inside* mcpock from what
would be a different product.

## The four asks vs. what mcpock can actually see

| Ask | Feasible in mcpock? | Why |
|-----|---------------------|-----|
| **Which leak tokens** | Built in 1.20 (sizes) | mcpock fetches `tools/list` and keeps each tool's name, description, a short hash and its size (`MCPJSONRPC.parseTools`, `ToolWatch`), not the schema. The serialized size of names + descriptions + `inputSchema` is the *fixed context cost* each server injects into every request — the dominant real-world token leak (a many-tool server with fat schemas silently eats the context budget on every call). |
| **Which are slow** | Partial | It can time its own handshake (responsiveness / cold-start), but not real per-call latency under real payloads. Probes record only how long a slow start took. |
| **Which are actually used** | Built in 1.7 (counts) | Read-only readers of each agent's own history: Claude Code transcripts (`~/.claude/projects/**/*.jsonl`), Grok, Cursor (before it became Grok Build) and Hermes (`Services/Usage/`, see [ARCHITECTURE.md](ARCHITECTURE.md)). They count calls per agent and server; no arguments, results, latency or tokens. |
| **Which hallucinate** | Never | Hallucination is an LLM-output property, not an MCP-server signal. MCP carries nothing to measure it. Claiming it would be dishonest. |

## Recommendation

**Do not fold a full "Datadog for MCP" into mcpock.** A proxy/gateway that captures
real calls contradicts three explicit product constraints — read-only; never write
MCP configs ([out of scope](../CONTRIBUTING.md#out-of-scope)); "only build what
was specified, no drive-by features" — and turns a passive widget into an active
middleman. That is a separate product.

A high-signal, honest subset *does* fit what mcpock already is (a read-only observer
of the same `~/` surfaces). Ranked by fit:

1. **Fits now (zero pivot) — context weight + responsiveness.** The context
   cost of each server's tool list (1.20) and a small history of its health by
   day (1.21) are built; handshake latency is not.
   Answers **"which leak tokens"** (the schema-bloat sense — the one that actually
   matters) and **"which are slow"** (responsiveness). Reuses `MCPJSONRPC.parseTools`,
   `MCPToolInfo`, `ServerSnapshot`, `HealthMonitor.runProbeCycle`, `ServerRowView`,
   and the `AppPreferences` / UserDefaults idiom — no new dependency.
2. **Fits with effort (still read-only) — usage from transcripts.** Built in 1.7
   as counts only: readers parse each agent's own history (Claude Code, Grok,
   Cursor before it became Grok Build, Hermes) for how often each agent called each server, shown as
   counts of the last 30 days. This is where **"which tools are actually used"**
   truly comes from. Error rates, result sizes and real latency / tokens per tool
   are not built.
3. **Never fits — hallucination detection.** Belongs to a prompt / agent-eval tool,
   not a server monitor.

**Full-fidelity capture** (real args / results / tokens via a proxy the client
talks *through*) should be a **separate companion product** if wanted — it requires
rewriting the user's MCP configs (out of scope) and long-lived processes (vs. the
current spawn-probe-kill model).

## Bottom line

- **Is "the Datadog for MCP" a good idea?** Yes — but most of it lives *outside*
  mcpock's read-only, out-of-band vantage point.
- **Should it be part of *this* tool?** Only the honest slice: **context / token
  weight + probe latency** (fits today) and **usage from the agents' own
  history** (read-only; counts shipped in 1.7). Drop hallucination.
  Keep the proxy as a separate product.

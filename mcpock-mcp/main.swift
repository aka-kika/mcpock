import Foundation

// mcpock-mcp: mcpock's MCP server (round 7). Speaks MCP over stdio
// (newline-delimited JSON-RPC) and answers from the status file the app writes,
// ~/Library/Application Support/mcpock/status.json. It never probes a server and
// never writes an agent's config: mcpock_ask (1.16) only leaves a request in
// ~/Library/Application Support/mcpock/asks/ for the user to answer. `MCPOCK_STATUS_FILE` points it at another file (tests);
// the old `MCPBAR_STATUS_FILE` (1.6.0 transition) is still read as a fallback.
//
// Bundled at mcpock.app/Contents/Helpers/mcpock-mcp; Settings > Connect copies
// the snippet each agent needs.

// `mcpock-mcp filter …` (22 Nov): the tool filter, a different job from the
// status server below. It never returns.
if CommandLine.arguments.dropFirst().first == ToolFilterCore.mode {
    FilterProxy.run(Array(CommandLine.arguments.dropFirst()))
}

let environment = ProcessInfo.processInfo.environment
let statusURL: URL = (environment["MCPOCK_STATUS_FILE"] ?? environment["MCPBAR_STATUS_FILE"])
    .map { URL(fileURLWithPath: $0) }
    ?? MCPockStatus.defaultDirectory().appendingPathComponent(MCPockStatus.fileName)

if CommandLine.arguments.contains("--help") || CommandLine.arguments.contains("-h") {
    print("""
        mcpock-mcp: mcpock's MCP server (stdio).
        Add it to an agent's MCP config as a stdio server with this file's path as the command.
        Tools: mcpock_status, mcpock_problems, mcpock_server, mcpock_switches (read only), and
        mcpock_ask (asks the user in mcpock; changes nothing on its own).
        Skill: setup, the first-time walk through mcpock (say "set up mcpock").
        Reads: \(statusURL.path)
        """)
    exit(0)
}

let server = MCPStatusServer(loadStatus: { StatusLoad.read(from: statusURL) })
let output = FileHandle.standardOutput

// Read in pieces and cap a message at 1 MB: `readLine` would grow without limit
// on a client that never sends a newline (r3 b1c9). A too-long message gets
// -32600 and the server keeps serving.
var reader = StdinLineReader()
let input = FileHandle.standardInput

func answer(_ event: StdinLineReader.Event) {
    let reply: String?
    switch event {
    case .line(let line): reply = server.handle(line: line)
    case .tooLong: reply = server.tooLongReply()
    }
    if let reply { output.write(Data((reply + "\n").utf8)) }
}

while true {
    let chunk = input.availableData
    if chunk.isEmpty { break }
    reader.feed(chunk).forEach(answer)
}
if let last = reader.finish() { answer(last) }

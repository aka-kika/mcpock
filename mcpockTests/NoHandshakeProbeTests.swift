import XCTest
@testable import mcpock

/// The MCP spec of 2026-07-28 has no `initialize`: every request carries its
/// version in `_meta`, and a server answers `server/discover`. The probe still
/// opens with `initialize` (every older server needs it) and asks the new way
/// only when that is refused. Each test runs a local fake server.
final class NoHandshakeProbeTests: XCTestCase {

    // MARK: Reading the answers

    func testDiscoverOutcome() {
        let sent = MCPJSONRPC.modernVersion
        let fine: [String: Any] = ["result": ["resultType": "complete", "supportedVersions": ["2026-07-28", "2025-11-25"]]]
        XCTAssertEqual(MCPJSONRPC.discoverOutcome(fine, sent: sent), .modern(version: "2026-07-28"))

        let newer: [String: Any] = ["result": ["supportedVersions": ["2027-03-30", "2027-09-28"]]]
        XCTAssertEqual(MCPJSONRPC.discoverOutcome(newer, sent: sent), .modern(version: "2027-09-28"))

        let unsupported: [String: Any] = ["error": [
            "code": -32022, "message": "Unsupported protocol version",
            "data": ["supported": ["2027-03-30", "2025-11-25"], "requested": sent],
        ]]
        XCTAssertEqual(MCPJSONRPC.discoverOutcome(unsupported, sent: sent), .retry(version: "2027-03-30"))

        let nothingElse: [String: Any] = ["error": ["code": -32022, "message": "Unsupported protocol version",
                                                    "data": ["supported": [sent]]]]
        XCTAssertEqual(MCPJSONRPC.discoverOutcome(nothingElse, sent: sent), .refused("Unsupported protocol version"))

        let headers: [String: Any] = ["error": ["code": -32020, "message": "Header mismatch"]]
        XCTAssertEqual(MCPJSONRPC.discoverOutcome(headers, sent: sent), .refused("Header mismatch"))

        // What an older server says to a method it never heard of.
        let unknownMethod: [String: Any] = ["error": ["code": -32601, "message": "Method not found"]]
        XCTAssertEqual(MCPJSONRPC.discoverOutcome(unknownMethod, sent: sent), .legacy)
        let notInitialized: [String: Any] = ["error": ["code": -32002, "message": "Server not initialized"]]
        XCTAssertEqual(MCPJSONRPC.discoverOutcome(notInitialized, sent: sent), .legacy)
        // A result that lists no version, or only versions with a handshake.
        XCTAssertEqual(MCPJSONRPC.discoverOutcome(["result": [String: Any]()], sent: sent), .legacy)
        let old: [String: Any] = ["result": ["supportedVersions": ["2025-11-25"]]]
        XCTAssertEqual(MCPJSONRPC.discoverOutcome(old, sent: sent), .legacy)
    }

    /// `initialize` is never sent again with a version that has no handshake.
    func testRetryVersionLeavesOutVersionsWithNoHandshake() {
        let sent = MCPJSONRPC.protocolVersion
        let onlyNew: [String: Any] = ["error": ["code": -32601, "message": "Unknown method initialize",
                                                "data": ["supported": ["2026-07-28"]]]]
        XCTAssertNil(MCPJSONRPC.retryVersion(after: onlyNew, sent: sent))
        let both: [String: Any] = ["error": ["code": -32602, "message": "Unsupported protocol version",
                                             "data": ["supported": ["2026-07-28", "2025-11-25"]]]]
        XCTAssertEqual(MCPJSONRPC.retryVersion(after: both, sent: sent), "2025-11-25")
    }

    func testModernRequestsCarryTheirVersion() throws {
        let request = MCPJSONRPC.toolsListRequest(id: 2, modernVersion: "2026-07-28")
        let meta = try XCTUnwrap((request["params"] as? [String: Any])?["_meta"] as? [String: Any])
        XCTAssertEqual(meta["io.modelcontextprotocol/protocolVersion"] as? String, "2026-07-28")
        XCTAssertEqual((meta["io.modelcontextprotocol/clientInfo"] as? [String: Any])?["name"] as? String, "mcpock")
        XCTAssertNotNil(meta["io.modelcontextprotocol/clientCapabilities"] as? [String: Any])
        XCTAssertEqual(MCPJSONRPC.discoverRequest()["method"] as? String, "server/discover")
    }

    func testModernHeadersWinOverTheConfigs() {
        let headers = HTTPProbe.modernHeaders(
            ["Authorization": "Bearer x", "mcp-protocol-version": "2025-06-18", "MCP-METHOD": "initialize"],
            version: "2026-07-28", method: "tools/list")
        XCTAssertEqual(headers, [
            "Authorization": "Bearer x", "MCP-Protocol-Version": "2026-07-28", "Mcp-Method": "tools/list",
        ])
    }

    func testWhichRefusalsAreAskedTheNewWay() {
        XCTAssertTrue(HTTPProbe.mayHaveNoHandshake(ProbeError.handshakeRejected("no")))
        XCTAssertTrue(HTTPProbe.mayHaveNoHandshake(ProbeError.httpError(400, "")))
        XCTAssertTrue(HTTPProbe.mayHaveNoHandshake(ProbeError.httpError(404, "")))
        XCTAssertFalse(HTTPProbe.mayHaveNoHandshake(ProbeError.httpError(401, "")))
        XCTAssertFalse(HTTPProbe.mayHaveNoHandshake(ProbeError.httpError(500, "")))
        XCTAssertFalse(HTTPProbe.mayHaveNoHandshake(URLError(.timedOut)))
    }

    // MARK: stdio

    /// A stdio server in python: `body` handles one message `msg` with id
    /// `mid` and sets `out`, or leaves it None to stay silent.
    private func stdioConfig(_ body: String) throws -> (ServerConfig, URL) {
        let script = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcpock-nohandshake-\(UUID().uuidString).py")
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false)
            .map { "    " + $0 }.joined(separator: "\n")
        try """
        import sys, json
        V = 'io.modelcontextprotocol/protocolVersion'
        def version(msg): return ((msg.get('params') or {}).get('_meta') or {}).get(V)
        for line in sys.stdin:
            msg = json.loads(line)
            mid = msg.get('id')
            out = None
        \(lines)
            if out is not None:
                sys.stdout.write(json.dumps(out) + '\\n'); sys.stdout.flush()
        """.write(to: script, atomically: true, encoding: .utf8)
        let config = ServerConfig(
            id: "t:nohandshake", name: "nohandshake", source: .code, projectPath: nil, transport: .stdio,
            command: "/usr/bin/python3", args: [script.path], env: [:], url: nil, headers: [:])
        return (config, script)
    }

    /// A server that only speaks 2026-07-28: `initialize` is a method it does
    /// not have, and everything else needs the version in `_meta`.
    func testStdioServerWithNoHandshakeIsHealthy() async throws {
        let (config, script) = try stdioConfig("""
        if msg.get('method') == 'initialize':
            out = {'jsonrpc':'2.0','id':mid,'error':{'code':-32601,'message':'Method not found: initialize. This server speaks 2026-07-28.'}}
        elif mid is None:
            sys.stderr.write('unexpected notification ' + str(msg.get('method'))); sys.exit(3)
        elif version(msg) != '2026-07-28':
            out = {'jsonrpc':'2.0','id':mid,'error':{'code':-32602,'message':'Missing protocol version'}}
        elif msg.get('method') == 'server/discover':
            out = {'jsonrpc':'2.0','id':mid,'result':{'resultType':'complete','supportedVersions':['2026-07-28'],'capabilities':{'tools':{}},'ttlMs':0,'cacheScope':'public'}}
        elif msg.get('method') == 'tools/list':
            out = {'jsonrpc':'2.0','id':mid,'result':{'resultType':'complete','tools':[{'name':'echo','description':'Echo'}],'ttlMs':0,'cacheScope':'public'}}
        """)
        defer { try? FileManager.default.removeItem(at: script) }
        let result = await StdioProbe.probe(config: config, fetchTools: true)
        XCTAssertEqual(result.state, .healthy, result.failureReason ?? "")
        XCTAssertEqual(result.tools?.map(\.name), ["echo"])
        XCTAssertNil(result.slowStartSeconds)
    }

    /// It has no handshake and names a newer version: asked once more with it.
    func testStdioServerNamesANewerVersion() async throws {
        let (config, script) = try stdioConfig("""
        if msg.get('method') == 'initialize':
            out = {'jsonrpc':'2.0','id':mid,'error':{'code':-32601,'message':'Method not found'}}
        elif version(msg) != '2027-03-30':
            out = {'jsonrpc':'2.0','id':mid,'error':{'code':-32022,'message':'Unsupported protocol version','data':{'supported':['2027-03-30'],'requested':version(msg)}}}
        elif msg.get('method') == 'server/discover':
            out = {'jsonrpc':'2.0','id':mid,'result':{'resultType':'complete','supportedVersions':['2027-03-30'],'capabilities':{}}}
        elif msg.get('method') == 'tools/list':
            out = {'jsonrpc':'2.0','id':mid,'result':{'resultType':'complete','tools':[{'name':'later','description':''}]}}
        """)
        defer { try? FileManager.default.removeItem(at: script) }
        let result = await StdioProbe.probe(config: config, fetchTools: true)
        XCTAssertEqual(result.state, .healthy, result.failureReason ?? "")
        XCTAssertEqual(result.tools?.map(\.name), ["later"])
    }

    /// An older server that refuses `initialize` keeps the reason it gave,
    /// whatever it says to `server/discover`.
    func testOlderStdioServerKeepsItsOwnError() async throws {
        let (config, script) = try stdioConfig("""
        if msg.get('method') == 'initialize':
            out = {'jsonrpc':'2.0','id':mid,'error':{'code':-32000,'message':'License key missing'}}
        elif mid is not None:
            out = {'jsonrpc':'2.0','id':mid,'error':{'code':-32601,'message':'Method not found'}}
        """)
        defer { try? FileManager.default.removeItem(at: script) }
        let result = await StdioProbe.probe(config: config, fetchTools: true)
        XCTAssertEqual(result.state, .broken)
        XCTAssertFalse(result.transientFailure)
        XCTAssertTrue(result.failureReason?.contains("License key missing") ?? false, result.failureReason ?? "")
        XCTAssertFalse(result.failureReason?.contains("Method not found") ?? true, result.failureReason ?? "")
    }

    /// One that says nothing to `server/discover` is not waited on for the
    /// whole budget, and is not tried a second time as "slow".
    func testOlderStdioServerThatStaysSilentIsNotHeldUp() async throws {
        let (config, script) = try stdioConfig("""
        if msg.get('method') == 'initialize':
            out = {'jsonrpc':'2.0','id':mid,'error':{'code':-32000,'message':'License key missing'}}
        """)
        defer { try? FileManager.default.removeItem(at: script) }
        let start = ContinuousClock.now
        let result = await StdioProbe.probe(config: config, fetchTools: true)
        let took = ContinuousClock.now - start
        XCTAssertEqual(result.state, .broken)
        XCTAssertFalse(result.transientFailure)
        XCTAssertTrue(result.failureReason?.contains("License key missing") ?? false, result.failureReason ?? "")
        XCTAssertLessThan(took, StdioProbe.discoverWait + .seconds(5))
    }

    // MARK: HTTP

    private func startServer(_ script: String) throws -> (Process, String) {
        try ProbeR3Tests().startServer(script)
    }

    private func httpConfig(_ url: String, headers: [String: String] = [:]) -> ServerConfig {
        ServerConfig(
            id: "t:nohandshake-http", name: "nohandshake-http", source: .code, projectPath: nil, transport: .http,
            command: nil, args: [], env: [:], url: url, headers: headers)
    }

    /// The python for an HTTP server with no handshake that speaks `speaks`.
    /// It checks the headers the spec wants on every POST against the body,
    /// refuses a session header, and answers GET and DELETE with 405.
    private func modernHTTPServer(speaks: String) -> String {
        """
        import sys, json, http.server, socketserver
        SPEAKS = '\(speaks)'
        V = 'io.modelcontextprotocol/protocolVersion'
        class H(http.server.BaseHTTPRequestHandler):
            protocol_version = 'HTTP/1.1'
            def log_message(self, *a): pass
            def reply(self, code, obj):
                out = json.dumps(obj).encode()
                self.send_response(code); self.send_header('Content-Type','application/json')
                self.send_header('Content-Length', str(len(out))); self.end_headers(); self.wfile.write(out)
            def refuse(self, mid, code, message, data=None):
                error = {'code': code, 'message': message}
                if data: error['data'] = data
                self.reply(400, {'jsonrpc':'2.0','id':mid,'error':error})
            def do_POST(self):
                n = int(self.headers.get('Content-Length', 0)); msg = json.loads(self.rfile.read(n) or b'{}')
                mid = msg.get('id')
                if self.headers.get('Mcp-Session-Id'):
                    return self.refuse(mid, -32020, 'This server has no sessions')
                if self.headers.get('Mcp-Method') != msg.get('method'):
                    return self.refuse(mid, -32020, 'Header mismatch: Mcp-Method is missing or differs from the body')
                asked = ((msg.get('params') or {}).get('_meta') or {}).get(V)
                if self.headers.get('MCP-Protocol-Version') != asked:
                    return self.refuse(mid, -32020, 'Header mismatch: MCP-Protocol-Version differs from the body')
                if asked != SPEAKS:
                    return self.refuse(mid, -32022, 'Unsupported protocol version', {'supported':[SPEAKS],'requested':asked})
                if msg.get('method') == 'server/discover':
                    return self.reply(200, {'jsonrpc':'2.0','id':mid,'result':{'resultType':'complete','supportedVersions':[SPEAKS],'capabilities':{'tools':{}},'ttlMs':0,'cacheScope':'public'}})
                if msg.get('method') == 'tools/list':
                    return self.reply(200, {'jsonrpc':'2.0','id':mid,'result':{'resultType':'complete','tools':[{'name':'echo','description':'Echo'}],'ttlMs':0,'cacheScope':'public'}})
                self.reply(404, {'jsonrpc':'2.0','id':mid,'error':{'code':-32601,'message':'Method not found'}})
            def do_GET(self):
                self.send_response(405); self.send_header('Content-Length', '0'); self.end_headers()
            do_DELETE = do_GET
        class S(socketserver.ThreadingMixIn, http.server.HTTPServer): daemon_threads = True
        with S(('127.0.0.1', 0), H) as httpd:
            sys.stdout.write(str(httpd.server_address[1]) + "\\n"); sys.stdout.flush()
            httpd.serve_forever()
        """
    }

    /// `initialize` arrives without the headers the spec wants and gets a 400;
    /// `server/discover` and `tools/list` then go out with them.
    func testHTTPServerWithNoHandshakeIsHealthy() async throws {
        let (server, port) = try startServer(modernHTTPServer(speaks: "2026-07-28"))
        defer { server.stopForTest() }
        // A config's own version header (set for an older server) must not win.
        let config = httpConfig("http://127.0.0.1:\(port)/mcp", headers: ["MCP-Protocol-Version": "2025-06-18"])
        let result = await HTTPProbe.probe(config: config, fetchTools: true)
        XCTAssertEqual(result.state, .healthy, result.failureReason ?? "")
        XCTAssertEqual(result.tools?.map(\.name), ["echo"])
    }

    func testHTTPServerNamesANewerVersion() async throws {
        let (server, port) = try startServer(modernHTTPServer(speaks: "2027-03-30"))
        defer { server.stopForTest() }
        let result = await HTTPProbe.probe(config: httpConfig("http://127.0.0.1:\(port)/mcp"), fetchTools: true)
        XCTAssertEqual(result.state, .healthy, result.failureReason ?? "")
        XCTAssertEqual(result.tools?.map(\.name), ["echo"])
    }

    /// An older server that answers 400 to everything keeps its own reason.
    func testOlderHTTPServerKeepsItsOwnError() async throws {
        let (server, port) = try startServer("""
        import sys, json, http.server, socketserver
        class H(http.server.BaseHTTPRequestHandler):
            protocol_version = 'HTTP/1.1'
            def log_message(self, *a): pass
            def do_POST(self):
                n = int(self.headers.get('Content-Length', 0)); msg = json.loads(self.rfile.read(n) or b'{}')
                text = 'Workspace id missing' if msg.get('method') == 'initialize' else 'Bad request'
                out = json.dumps({'jsonrpc':'2.0','id':msg.get('id'),'error':{'code':-32600,'message':text}}).encode()
                self.send_response(400); self.send_header('Content-Type','application/json')
                self.send_header('Content-Length', str(len(out))); self.end_headers(); self.wfile.write(out)
        class S(socketserver.ThreadingMixIn, http.server.HTTPServer): daemon_threads = True
        with S(('127.0.0.1', 0), H) as httpd:
            sys.stdout.write(str(httpd.server_address[1]) + "\\n"); sys.stdout.flush()
            httpd.serve_forever()
        """)
        defer { server.stopForTest() }
        let result = await HTTPProbe.probe(config: httpConfig("http://127.0.0.1:\(port)/mcp"), fetchTools: true)
        XCTAssertEqual(result.state, .broken)
        XCTAssertTrue(result.failureReason?.contains("Workspace id missing") ?? false, result.failureReason ?? "")
    }
}

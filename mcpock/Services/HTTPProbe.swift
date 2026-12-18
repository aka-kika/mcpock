import Foundation

enum HTTPProbe {
    static let probeTimeout: TimeInterval = 10
    /// The initialized notice and the closing DELETE are best-effort: a server
    /// that sits on them must not add a full probe timeout each (review 2026-10-16 #14).
    static let notificationTimeout: TimeInterval = 3
    static let closeTimeout: TimeInterval = 2

    /// Probe an HTTP/SSE MCP server via JSON-RPC POST.
    static func probe(config: ServerConfig, fetchTools: Bool) async -> ProbeResult {
        let deadline = ContinuousClock.now + .seconds(probeTimeout)
        guard let helper = config.headersHelper, !helper.isEmpty else {
            return await probeResolved(config: config, fetchTools: fetchTools, deadline: deadline)
        }
        // Claude Code's headersHelper: fetch fresh headers first. A failing helper
        // is the server's error, not a misleading 401 from probing without them.
        let helperCap: Duration
        do {
            let seconds = try timeoutInterval(until: deadline, cap: TimeInterval(probeTimeout))
            helperCap = .seconds(Int64(seconds.rounded(.down)))
        } catch {
            return ProbeResult(
                state: .broken,
                failureReason: ProbeError.timeout(.seconds(Int64(probeTimeout))).localizedDescription,
                tools: nil,
                transientFailure: true
            )
        }
        let fetched = await HeadersHelper.run(
            helper: helper, serverName: config.name, serverURL: config.url ?? "",
            env: config.env, workingDirectory: config.projectPath,
            timeout: helperCap
        )
        switch fetched {
        case .failure(let error):
            return ProbeResult(
                state: .broken, failureReason: error.localizedDescription, tools: nil,
                transientFailure: false
            )
        case .success(let helperHeaders):
            let merged = config.withHeaders(HeadersHelper.merge(static: config.headers, helper: helperHeaders))
            let result = await probeResolved(config: merged, fetchTools: fetchTools, deadline: deadline)
            // A server may echo a header back in an error: the helper's values
            // never leave the probe, so scrub them from the reason here.
            let known = SecretMask.knownSecrets(env: [:], headers: helperHeaders)
            return ProbeResult(
                state: result.state,
                failureReason: result.failureReason.map { SecretMask.scrub($0, known: known) },
                tools: result.tools,
                transientFailure: result.transientFailure,
                needsAttention: result.needsAttention
            )
        }
    }

    private static func probeResolved(
        config: ServerConfig, fetchTools: Bool, deadline: ContinuousClock.Instant
    ) async -> ProbeResult {
        guard let urlString = config.url, let url = URL(string: urlString) else {
            return ProbeResult(
                state: .broken,
                failureReason: ProbeError.invalidURL(config.url ?? "").localizedDescription,
                tools: nil
            )
        }

        // One budget for the whole probe: the SSE attempt, a fall-through to the
        // streamable path, each request in it. Before, every step had its own 10 s
        // and a slow server took 25 to 50 s (review 2026-10-16 #14).

        // Legacy SSE transport: a GET opens the event stream and announces a POST
        // endpoint; responses arrive on the stream. Posting JSON-RPC straight to the
        // stream URL (what the streamable path does) answers 405 or hangs, so every
        // real SSE server used to probe as broken. Configs also mislabel streamable
        // servers as `sse`, so a URL that doesn't serve an event stream falls
        // through to the streamable probe below.
        if config.transport == .sse,
           let sse = await SSEProbe.probe(url: url, headers: config.headers, fetchTools: fetchTools, deadline: deadline) {
            return sse
        }

        // Headers for the session opened by initialize, kept for the final cleanup
        // DELETE even when a later step throws.
        var sessionHeaders: [String: String]?

        let result: ProbeResult
        do {
            // The handshake every older server needs. One that refuses it may
            // have no handshake at all (spec 2026-07-28): then it is asked
            // `server/discover`, and only an older server keeps its error.
            var handshake: (json: [String: Any], sessionId: String?, version: String)?
            var modern: String?
            do {
                let opened = try await initialize(url: url, headers: config.headers, deadline: deadline)
                try MCPJSONRPC.validateInitializeResponse(opened.json)
                handshake = opened
            } catch let refusal where mayHaveNoHandshake(refusal) {
                guard let version = try await discover(url: url, headers: config.headers, deadline: deadline)
                else { throw refusal }
                modern = version
            }

            var headers = config.headers
            if let handshake {
                // Streamable-HTTP servers assign an Mcp-Session-Id on initialize and reject
                // follow-up requests that omit it. Replay it plus the negotiated protocol version.
                if headers["MCP-Protocol-Version"] == nil {
                    headers["MCP-Protocol-Version"] = handshake.version
                }
                if let sessionId = handshake.sessionId {
                    headers["Mcp-Session-Id"] = sessionId
                    sessionHeaders = headers
                }

                // Best-effort initialized notification (some servers require it)
                if let notifyBody = try? MCPJSONRPC.encode(MCPJSONRPC.initializedNotification()) {
                    _ = try? await postJSON(
                        url: url, body: notifyBody, headers: headers, deadline: deadline, expectResponse: false,
                        timeout: notificationTimeout
                    )
                }
            }

            var tools: [MCPToolInfo]?
            if fetchTools {
                let toolsBody: Data
                if let modern {
                    toolsBody = try MCPJSONRPC.encode(MCPJSONRPC.toolsListRequest(id: 2, modernVersion: modern))
                    headers = modernHeaders(config.headers, version: modern, method: "tools/list")
                } else {
                    toolsBody = try MCPJSONRPC.encode(MCPJSONRPC.toolsListRequest(id: 2))
                }
                let (toolsResponse, _) = try await postJSON(url: url, body: toolsBody, headers: headers, deadline: deadline)
                tools = try MCPJSONRPC.parseTools(from: toolsResponse)
            }

            result = ProbeResult(state: .healthy, failureReason: nil, tools: tools)
        } catch {
            result = ProbeResult(
                state: .broken,
                failureReason: (error as? ProbeError)?.localizedDescription ?? error.localizedDescription,
                tools: nil,
                transientFailure: isTransient(error),
                needsAttention: (error as? ProbeError)?.needsAttention ?? false
            )
        }

        // End the session the probe opened (streamable HTTP: DELETE with the session
        // id) so a probe every minute doesn't accumulate server-side sessions.
        // Best-effort — servers without session teardown answer 405 and that's fine.
        if let sessionHeaders {
            await closeSession(url: url, headers: sessionHeaders)
        }
        // The stream may only have been slow: a legacy SSE server on a cold
        // start can take over 3 s to name its endpoint, and POSTing to its
        // stream URL then fails. With the plain path failed too, the rest of
        // the budget goes to waiting for that endpoint (review 2026-10-30, 1258).
        if config.transport == .sse, result.state != .healthy, !isAuthFailure(result) {
            let left = deadline - ContinuousClock.now
            if left > .zero,
               let slow = await SSEProbe.probe(url: url, headers: config.headers, fetchTools: fetchTools,
                                               deadline: deadline, endpointWait: left),
               slow.state == .healthy {
                return slow
            }
        }
        return result
    }

    private static func isAuthFailure(_ result: ProbeResult) -> Bool { result.needsAttention }

    /// `initialize`, asked once more with the version a refusing server names
    /// (r3 a1f3). The refusal may come as a JSON-RPC error in a 200 or in the
    /// body of a 4xx. Returns the answer, the session id and the version the
    /// probe settled on.
    private static func initialize(
        url: URL, headers: [String: String], deadline: ContinuousClock.Instant
    ) async throws -> (json: [String: Any], sessionId: String?, version: String) {
        func attempt(_ version: String) async throws -> (json: [String: Any], sessionId: String?) {
            let body = try MCPJSONRPC.encode(
                MCPJSONRPC.initializeRequest(id: MCPJSONRPC.initializeID, protocolVersion: version))
            return try await postJSON(url: url, body: body, headers: headers, deadline: deadline)
        }
        let first: (json: [String: Any], sessionId: String?)
        do {
            first = try await attempt(MCPJSONRPC.protocolVersion)
        } catch ProbeError.httpError(let status, let body) {
            guard let json = try? MCPJSONRPC.parseJSONObject(Data(body.utf8)),
                  let retry = MCPJSONRPC.retryVersion(after: json, sent: MCPJSONRPC.protocolVersion)
            else { throw ProbeError.httpError(status, body) }
            let second = try await attempt(retry)
            return (second.json, second.sessionId, MCPJSONRPC.negotiatedVersion(second.json, sent: retry))
        }
        if let retry = MCPJSONRPC.retryVersion(after: first.json, sent: MCPJSONRPC.protocolVersion) {
            let second = try await attempt(retry)
            return (second.json, second.sessionId, MCPJSONRPC.negotiatedVersion(second.json, sent: retry))
        }
        return (first.json, first.sessionId, MCPJSONRPC.negotiatedVersion(first.json, sent: MCPJSONRPC.protocolVersion))
    }

    /// True for a refused `initialize` that a server with no handshake would
    /// give: a JSON-RPC error, or the 400 (headers missing) or 404 (method not
    /// found) the spec of 2026-07-28 tells it to answer. A sign-in page, a
    /// timeout or a server error is none of these.
    static func mayHaveNoHandshake(_ error: Error) -> Bool {
        switch error as? ProbeError {
        case .handshakeRejected: return true
        case .httpError(let status, _): return status == 400 || status == 404
        default: return false
        }
    }

    /// The headers the spec of 2026-07-28 wants on every POST: the version,
    /// which must match the body's, and the method. They win over a config's
    /// own, or the server answers 400.
    static func modernHeaders(_ headers: [String: String], version: String, method: String) -> [String: String] {
        var out = headers.filter {
            let name = $0.key.lowercased()
            return name != "mcp-protocol-version" && name != "mcp-method"
        }
        out["MCP-Protocol-Version"] = version
        out["Mcp-Method"] = method
        return out
    }

    /// Asks a server that refused `initialize` the way the spec of 2026-07-28
    /// does. Returns the version to go on with, or nil for a server that is
    /// not of that kind (any other answer, or none): the caller then reports
    /// the `initialize` error it already has. A no-handshake server that names
    /// another version, in a 200 or in the body of a 400, is asked once more.
    private static func discover(
        url: URL, headers: [String: String], deadline: ContinuousClock.Instant
    ) async throws -> String? {
        var version = MCPJSONRPC.modernVersion
        for _ in 0..<2 {
            let answer: [String: Any]
            do {
                let body = try MCPJSONRPC.encode(MCPJSONRPC.discoverRequest(version: version))
                answer = try await postJSON(
                    url: url, body: body,
                    headers: modernHeaders(headers, version: version, method: "server/discover"),
                    deadline: deadline
                ).json
            } catch ProbeError.httpError(_, let text) {
                guard let json = try? MCPJSONRPC.parseJSONObject(Data(text.utf8)) else { return nil }
                answer = json
            } catch {
                return nil
            }
            switch MCPJSONRPC.discoverOutcome(answer, sent: version) {
            case .modern(let agreed): return agreed
            case .retry(let other): version = other
            case .refused(let message): throw ProbeError.handshakeRejected(message)
            case .legacy: return nil
            }
        }
        return nil
    }

    /// A request's timeout: what is left of the probe's budget, at most `cap`.
    /// Nothing left is a timeout already.
    static func timeoutInterval(until deadline: ContinuousClock.Instant, cap: TimeInterval) throws -> TimeInterval {
        let left = deadline - ContinuousClock.now
        guard left > .zero else { throw URLError(.timedOut) }
        let seconds = Double(left.components.seconds) + Double(left.components.attoseconds) / 1e18
        return min(cap, seconds)
    }

    /// Best-effort session teardown; errors are irrelevant to the probe verdict.
    private static func closeSession(url: URL, headers: [String: String]) async {
        var request = URLRequest(url: url, timeoutInterval: closeTimeout)
        request.httpMethod = "DELETE"
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        _ = try? await ProbeSession.shared.data(for: request)
    }

    /// A slow-starting or momentarily-unreachable HTTP server is transient (smoothed to amber);
    /// an explicit protocol/HTTP error is definitive. A refused connection is
    /// definitive too: nothing listens, which is not slow (r3 a9ec).
    static func isTransient(_ error: Error) -> Bool {
        if let probeError = error as? ProbeError { return probeError.isTransient }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut, .networkConnectionLost, .notConnectedToInternet:
                return true
            default:
                return false
            }
        }
        return false
    }

    /// POST a JSON-RPC body and return the parsed response plus any Mcp-Session-Id header.
    private static func postJSON(
        url: URL,
        body: Data,
        headers: [String: String],
        deadline: ContinuousClock.Instant,
        expectResponse: Bool = true,
        timeout: TimeInterval = probeTimeout
    ) async throws -> (json: [String: Any], sessionId: String?) {
        var request = URLRequest(url: url, timeoutInterval: try timeoutInterval(until: deadline, cap: timeout))
        request.httpMethod = "POST"
        request.httpBody = body
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        // Set last: a config's own Accept or Content-Type would make a streamable
        // server answer 406 to the probe's body (r3 3c71).
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")

        // Streamed, not `data(for:)`: a Streamable-HTTP server may answer on an
        // event stream it keeps open, and waiting for its end timed out every
        // probe of a working server (review 2026-10-17 #6). Closed on return.
        let (bytes, response) = try await ProbeSession.shared.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse else {
            throw ProbeError.protocolError("Invalid HTTP response")
        }
        // The request's timeout only covers silence; a stream that keeps
        // talking without ever answering stops at the shared deadline.
        let sessionId = http.value(forHTTPHeaderField: "Mcp-Session-Id")

        if !(200...299).contains(http.statusCode) {
            let data = try await collect(bytes, limit: 64 * 1024, deadline: deadline, throwsOverLimit: false)
            let bodyText = String(data: data, encoding: .utf8) ?? ""
            throw ProbeError.httpError(http.statusCode, bodyText)
        }

        if !expectResponse {
            return ([:], sessionId)
        }

        // The request's id: the answer must be for it, not a notification or
        // another request on the same stream (review 2026-10-17 #12).
        let id = (try? MCPJSONRPC.parseJSONObject(body))?["id"] as? Int

        // SSE-style response: read events until the answer arrives.
        if let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased(),
           contentType.contains("text/event-stream") {
            return (try await answer(in: bytes, id: id, deadline: deadline), sessionId)
        }

        let data = try await collect(bytes, limit: MCPMessageBuffer.maxBodyBytes, deadline: deadline)
        if data.isEmpty {
            throw ProbeError.noData
        }

        // Plain JSON first: a JSON answer whose text holds "data:" (a tool
        // description, a tool's output) is still JSON.
        do {
            let json = try MCPJSONRPC.parseJSONObject(data)
            if let id, isForAnotherRequest(json, id: id) {
                throw ProbeError.protocolError("The answer was for another request")
            }
            return (json, sessionId)
        } catch {
            // Some servers return SSE without the content type.
            if let text = String(data: data, encoding: .utf8), text.contains("data:"),
               let parsed = try? parseSSEJSON(data, id: id) {
                return (parsed, sessionId)
            }
            throw error
        }
    }

    /// The whole body, at most `limit` bytes: past it, the cut text (an error
    /// page) or an error (an answer too large to be real).
    static func collect(
        _ bytes: URLSession.AsyncBytes, limit: Int, deadline: ContinuousClock.Instant, throwsOverLimit: Bool = true
    ) async throws -> Data {
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count >= limit {
                if throwsOverLimit { throw ProbeError.protocolError("Message too large") }
                break
            }
            // Every byte, not every 4096th: a server dripping one byte at a
            // time kept this loop alive for about an hour (r3 3e24).
            if ContinuousClock.now > deadline { throw URLError(.timedOut) }
        }
        return data
    }

    /// The answer on an event stream, returned as soon as its `data:` line
    /// arrives, the same way `parseSSEJSON` reads a finished body. Data lines
    /// that only make JSON together (one event split over lines) are joined.
    static func answer(
        in bytes: URLSession.AsyncBytes, id: Int?, deadline: ContinuousClock.Instant
    ) async throws -> [String: Any] {
        var pending = ""
        var lastJSON: [String: Any]?
        var sawLine = false
        var lines = SSELineSplitter()
        for try await byte in bytes {
            // Every byte, as `collect` does: `bytes.lines` only came back at a
            // line break, so a server dripping a line that never ended held
            // the probe, and the whole check, until mcpock quit (ds-1).
            if ContinuousClock.now > deadline { throw URLError(.timedOut) }
            guard let line = lines.feed(byte) else { continue }
            sawLine = true
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("data:") else { continue }
            let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload.isEmpty || payload == "[DONE]" { continue }
            pending = pending.isEmpty ? payload : pending + "\n" + payload
            guard let obj = (try? JSONSerialization.jsonObject(with: Data(pending.utf8))) as? [String: Any] else {
                if pending.utf8.count > MCPMessageBuffer.maxBodyBytes { pending = "" }
                continue
            }
            pending = ""
            if let id {
                if MCPJSONRPC.isResponse(obj, to: id) { return obj }
                continue
            }
            if obj["result"] != nil || obj["error"] != nil { return obj }
            lastJSON = obj
        }
        // The last line, when the stream ended without a line break.
        if let line = lines.finish() {
            sawLine = true
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("data:") {
                let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
                let joined = pending.isEmpty ? payload : pending + "\n" + payload
                if let obj = (try? JSONSerialization.jsonObject(with: Data(joined.utf8))) as? [String: Any] {
                    if let id {
                        if MCPJSONRPC.isResponse(obj, to: id) { return obj }
                    } else if obj["result"] != nil || obj["error"] != nil {
                        return obj
                    } else {
                        lastJSON = obj
                    }
                }
            }
        }
        if let lastJSON { return lastJSON }
        if !sawLine { throw ProbeError.noData }
        throw ProbeError.protocolError(id == nil ? "No JSON in SSE stream" : "No answer to request \(id!) in SSE stream")
    }

    /// An answer carrying another request's id. A null or missing id (a
    /// server's parse error) is not, so its error message still shows.
    static func isForAnotherRequest(_ message: [String: Any], id: Int) -> Bool {
        if let number = message["id"] as? NSNumber { return number.intValue != id }
        if let string = message["id"] as? String { return string != String(id) }
        return false
    }

    /// The JSON-RPC answer in an SSE body. With `id`, only the answer to that
    /// request counts; without, the first message with a result or error,
    /// else the last JSON message.
    static func parseSSEJSON(_ data: Data, id: Int? = nil) throws -> [String: Any] {
        guard let text = String(data: data, encoding: .utf8) else {
            throw ProbeError.protocolError("Invalid SSE encoding")
        }
        var lastJSON: [String: Any]?
        // Split on any line ending, not the Character "\n": Swift treats "\r\n" as one
        // Character, so servers that end SSE lines with CRLF (sse-starlette, for
        // one) came through as a single line and probed as broken.
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("data:") else { continue }
            let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload.isEmpty || payload == "[DONE]" { continue }
            if let payloadData = payload.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any] {
                if let id {
                    if MCPJSONRPC.isResponse(obj, to: id) { return obj }
                    continue
                }
                lastJSON = obj
                // Prefer responses with id/result/error
                if obj["result"] != nil || obj["error"] != nil {
                    return obj
                }
            }
        }
        if let lastJSON { return lastJSON }
        throw ProbeError.protocolError(id == nil ? "No JSON in SSE stream" : "No answer to request \(id!) in SSE stream")
    }
}

/// Splits an event stream into lines one byte at a time, so the caller can
/// check its deadline between bytes. A line ends at "\n", "\r\n" or "\r"
/// (the SSE rule). A line longer than an MCP message can be is dropped.
struct SSELineSplitter {
    private var buffer: [UInt8] = []
    private var afterCR = false
    private var overLimit = false

    /// The finished line when `byte` ends one, else nil.
    mutating func feed(_ byte: UInt8) -> String? {
        if afterCR {
            afterCR = false
            if byte == 0x0A { return nil }
        }
        if byte == 0x0A || byte == 0x0D {
            afterCR = byte == 0x0D
            return take()
        }
        if overLimit { return nil }
        buffer.append(byte)
        if buffer.count > MCPMessageBuffer.maxBodyBytes {
            buffer.removeAll(keepingCapacity: false)
            overLimit = true
        }
        return nil
    }

    /// What is left when the stream ends: a last line with no break, or nil.
    mutating func finish() -> String? {
        if buffer.isEmpty { overLimit = false; return nil }
        return take()
    }

    private mutating func take() -> String {
        let line = overLimit ? "" : String(decoding: buffer, as: UTF8.self)
        buffer.removeAll(keepingCapacity: true)
        overLimit = false
        return line
    }
}

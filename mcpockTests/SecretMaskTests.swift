import XCTest
@testable import mcpock

/// Round 7: nothing secret may reach `status.json`. These pin down the masking
/// of command lines, URLs and free text.
final class SecretMaskTests: XCTestCase {
    private let dots = SecretMask.dots

    func testSecretFlagValuesAreMasked() {
        let line = SecretMask.commandLine(
            command: "npx",
            args: ["-y", "firecrawl-mcp", "--api-key", "fc-1234567890abcdef1234", "--token=abc123secret", "--port", "8080"]
        )
        XCTAssertEqual(line, "npx -y firecrawl-mcp --api-key \(dots) --token=\(dots) --port 8080")
    }

    func testHeaderArgumentsKeepNamesOnly() {
        let line = SecretMask.commandLine(
            command: "npx",
            args: ["mcp-remote", "https://mcp.example.com/sse", "--header", "Authorization: Bearer abcdef123456"]
        )
        XCTAssertEqual(line, "npx mcp-remote https://mcp.example.com/sse --header Authorization: \(dots)")
        XCTAssertFalse(line.contains("abcdef123456"))
    }

    func testEnvStyleArgumentsAreMasked() {
        let line = SecretMask.commandLine(command: "env", args: ["GITHUB_TOKEN=ghp_abcdefghijklmnop1234", "DEBUG=1", "server"])
        XCTAssertEqual(line, "env GITHUB_TOKEN=\(dots) DEBUG=1 server")
    }

    func testTokenLookingArgumentsAreMasked() {
        let line = SecretMask.commandLine(command: "run", args: ["sk-proj-abcdefghijklmnopqrstuvwxyz", "a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f8"])
        XCTAssertEqual(line, "run \(dots) \(dots)")
    }

    func testOrdinaryArgumentsAndPathsStay() {
        let args = ["-y", "@modelcontextprotocol/server-filesystem", "/Users/me/Documents/some-long-folder-name-here", "--stdio"]
        XCTAssertEqual(SecretMask.commandLine(command: "npx", args: args), "npx " + args.joined(separator: " "))
    }

    func testKnownValuesAreMaskedWhereverTheyAppear() {
        let known = SecretMask.knownSecrets(env: ["API_KEY": "hunter2hunter2", "PORT": "8080", "HOME_DIR": "/Users/k"],
                                            headers: ["Authorization": "Bearer tok_live_998877"])
        XCTAssertTrue(known.contains("hunter2hunter2"))
        XCTAssertTrue(known.contains("tok_live_998877"), "the bearer token alone is known too")
        XCTAssertFalse(known.contains("8080"), "short values are left alone")
        XCTAssertFalse(known.contains("/Users/k"))

        let line = SecretMask.commandLine(command: "server", args: ["--x", "prefix-hunter2hunter2"], known: known)
        XCTAssertFalse(line.contains("hunter2hunter2"))
        let text = SecretMask.scrub("Auth failed for tok_live_998877", known: known)
        XCTAssertFalse(text.contains("tok_live_998877"))
    }

    func testURLsKeepHostAndPathButLoseSecrets() {
        XCTAssertEqual(SecretMask.url("http://127.0.0.1:8742/mcp"), "http://127.0.0.1:8742/mcp")
        let masked = SecretMask.url("https://user:pa55word@example.com/mcp?api_key=abc123&mode=x#frag")
        XCTAssertFalse(masked.contains("pa55word"))
        XCTAssertFalse(masked.contains("abc123"))
        XCTAssertTrue(masked.contains("example.com/mcp"))
        XCTAssertTrue(masked.contains("api_key=\(dots)"))
        let pathToken = SecretMask.url("https://mcp.zapier.com/api/mcp/s/ZjA1YTk0NDEtYWM0ZC00ODk2LWE1ZDAtOTk2/sse")
        XCTAssertEqual(pathToken, "https://mcp.zapier.com/api/mcp/s/\(dots)/sse")
    }

    func testFreeTextScrubsBearerKeyValueAndURLs() {
        let text = SecretMask.scrub(
            "HTTP 401: invalid token=abcd1234efgh, sent Authorization: Bearer xyz987654321 to https://h.io/x?key=zzz999"
        )
        XCTAssertFalse(text.contains("abcd1234efgh"))
        XCTAssertFalse(text.contains("xyz987654321"))
        XCTAssertFalse(text.contains("zzz999"))
        XCTAssertTrue(text.hasPrefix("HTTP 401: invalid token="))
    }

    func testPlainReasonsSurvive() {
        let reasons = [
            "Spawn error: Command not found: xapi-mcp",
            "Non-zero exit (1) — Error: Cannot find module '/Users/k/server/index.js'",
            "Needs authentication (HTTP 401)",
            "Timed out after 10s",
        ]
        for reason in reasons {
            XCTAssertEqual(SecretMask.scrub(reason), reason)
        }
    }

    /// Review 2026-10-16 #10: a key in the URL's user name was kept whenever a
    /// password was there too.
    func testURLUserIsMaskedEvenWithAPassword() {
        let masked = SecretMask.url("https://sk_live_abcdef1234567890:x-oauth-basic@api.example.com/mcp")
        XCTAssertFalse(masked.contains("sk_live_abcdef1234567890"))
        XCTAssertFalse(masked.contains("x-oauth-basic"))
        XCTAssertTrue(masked.contains("api.example.com/mcp"))
    }

    /// A URL-valued env var (`WEBHOOK_URL`) carries its secrets into places
    /// where the URL itself never appears.
    func testURLEnvValuesYieldTheirSecretParts() {
        let known = SecretMask.knownSecrets(
            env: ["WEBHOOK_URL": "https://hooks.example.com/in?sig=s1gn4ture99", "DB": "postgres://admin:pa55w0rdX@db/x"],
            headers: [:]
        )
        let text = SecretMask.scrub("posted s1gn4ture99, then pa55w0rdX failed", known: known)
        XCTAssertFalse(text.contains("s1gn4ture99"))
        XCTAssertFalse(text.contains("pa55w0rdX"))
    }

    /// r3 ed08: plain values under plain names stay readable, even in a URL.
    func testPlainEnvValuesAreNotMasked() {
        let known = SecretMask.knownSecrets(env: ["AWS_REGION": "us-east-1", "NODE_ENV": "staging",
                                                  "GITHUB_TOKEN": "ghp_short1"], headers: [:])
        XCTAssertFalse(known.contains("us-east-1"))
        XCTAssertFalse(known.contains("staging"))
        XCTAssertTrue(known.contains("ghp_short1"))
        XCTAssertEqual(SecretMask.scrub("https://s3.us-east-1.amazonaws.com", known: known),
                       "https://s3.us-east-1.amazonaws.com")
    }

    /// r3 d791: a short key in the server's own URL is masked in every error
    /// text, and a reply body is masked before it is kept.
    func testURLSecretsReachEveryScrub() {
        let config = ServerConfig(id: "x", name: "x", source: ServerSource(label: "Code"), projectPath: nil,
                                  transport: .http, command: nil, args: [], env: [:],
                                  url: "https://mcp.example.com/mcp?k=abc123xyz", headers: [:])
        let known = SecretMask.knownSecrets(of: config)
        XCTAssertTrue(known.contains("abc123xyz"))
        XCTAssertFalse(SecretMask.scrub("Protocol error: bad session for abc123xyz", known: known).contains("abc123xyz"))
        let reply = ProbeError.httpError(500, "Authorization: Bearer sk-abcdefghijklmnop1234").errorDescription ?? ""
        XCTAssertFalse(reply.contains("sk-abcdefghijklmnop1234"))
    }

    /// Review 12 Dec (A10): a server is started with the whole login-shell
    /// environment. A short secret it found there and printed bare reached
    /// the card, the status file and MCP answers: only the config's own
    /// values were masked by value, and a bare word is masked by pattern only
    /// from 16 letters and digits up.
    func testASecretInheritedFromTheLoginShellIsMaskedInEveryErrorText() {
        let config = ServerConfig(id: "x", name: "x", source: ServerSource(label: "Code"), projectPath: nil,
                                  transport: .stdio, command: "npx", args: ["-y", "some-mcp"], env: [:], url: nil, headers: [:])
        let shell = [
            "DB_PASSWORD": "tr0ub4dor&3",                       // short, with punctuation: no pattern catches it
            "NOTES_API_KEY": "k9x2mq7",
            "DATABASE_URL": "postgres://postgres:hunter2pw@localhost:5432/app",
            "SSH_AUTH_SOCK": "/private/tmp/com.apple.launchd.x/Listeners",
            "PATH": "/usr/bin:/bin",
            "EDITOR": "nano -w",
            "AUTH_DEBUG": "true",
        ]
        let stderr = "login failed with tr0ub4dor&3 (key k9x2mq7), db said hunter2pw is wrong for postgres; "
            + "socket /private/tmp/com.apple.launchd.x/Listeners, PATH /usr/bin:/bin"
        // Before the fix: nothing of the shell was known, and the text went out as it was.
        let own = SecretMask.knownSecrets(env: config.env, headers: config.headers)
        XCTAssertTrue(SecretMask.scrub(stderr, known: own).contains("tr0ub4dor&3"), "the patterns alone do not catch it")

        let known = SecretMask.knownSecrets(of: config, base: shell)
        let shown = SecretMask.scrub(stderr, known: known)
        for secret in ["tr0ub4dor&3", "k9x2mq7", "hunter2pw"] {
            XCTAssertFalse(shown.contains(secret), "\(secret) must never be shown")
        }
        XCTAssertTrue(shown.contains("for postgres"), "a URL's user name is no secret: the server's own name stays readable")
        XCTAssertTrue(shown.contains("/private/tmp/com.apple.launchd.x/Listeners"), "a path is left alone")
        XCTAssertTrue(shown.contains("PATH /usr/bin:/bin"))
        XCTAssertEqual(Set(SecretMask.inheritedSecrets(shell)), ["tr0ub4dor&3", "k9x2mq7", "hunter2pw"])
        XCTAssertEqual(SecretMask.inheritedSecrets([:]), [])
        // The failure a probe hands on goes through the same list.
        let result = ProbeResult(state: .broken, failureReason: stderr, tools: nil)
        XCTAssertFalse(result.scrubbingFailure(known: known).failureReason?.contains("tr0ub4dor&3") ?? true)
    }

    // MARK: Second look, 12 Dec

    private var plainStdio: ServerConfig {
        ServerConfig(id: "x", name: "x", source: ServerSource(label: "Code"), projectPath: nil,
                     transport: .stdio, command: "npx", args: ["-y", "some-mcp"], env: [:], url: nil, headers: [:])
    }

    /// Muse 1: every secret part of a URL a shell variable holds is known,
    /// not only the password. What reads as a plain word stays readable.
    func testEverySecretPartOfAShellURLIsKnown() {
        let shell = [
            "HOOK_URL": "https://hooks.example.com/x?key=k9x2mq7zz&sslmode=require",
            "REPO_URL": "https://ghx1234token@git.example.com/team/repo.git",
            "DATABASE_URL": "postgres://postgres:hunter2pw@localhost:5432/app?schema=public",
        ]
        let known = Set(SecretMask.inheritedSecrets(shell))
        XCTAssertEqual(known, ["k9x2mq7zz", "ghx1234token", "hunter2pw"])
        let text = "hook said k9x2mq7zz is wrong; clone as ghx1234token failed; postgres on localhost requires sslmode"
        let shown = SecretMask.scrub(text, known: SecretMask.knownSecrets(of: plainStdio, base: shell))
        XCTAssertFalse(shown.contains("k9x2mq7zz"))
        XCTAssertFalse(shown.contains("ghx1234token"))
        XCTAssertTrue(shown.contains("postgres on localhost requires sslmode"), shown)
    }

    /// The limit, pinned and said in the docs: a token in a variable whose
    /// name does not look secret cannot be known by value.
    func testATokenUnderANameThatDoesNotLookSecretIsNotKnown() {
        XCTAssertEqual(SecretMask.inheritedSecrets(["CUSTOM_CRED": "tr0ub4dor&3", "MY_SETTING": "k9x2mq7zz"]), [])
    }

    /// Muse 3: a server that prints its settings as JSON, HTML or a URL
    /// writes the same secret in another spelling.
    func testAKnownSecretIsMaskedInItsEscapedFormsToo() {
        let secret = "tr0ub4dor&3"
        for spelled in [#"tr0ub4dor\u00263"#, "tr0ub4dor%263", "tr0ub4dor&amp;3"] {
            let shown = SecretMask.scrub("dial failed, tried \(spelled) twice", known: [secret])
            XCTAssertFalse(shown.contains(spelled), "\(spelled) is the same secret")
            XCTAssertEqual(shown, "dial failed, tried \(SecretMask.dots) twice")
        }
        let odd = #"p"w\d/9x<y>"#
        for spelled in [#"p\"w\\d\/9x<y>"#, #"p\"w\\d/9x<y>"#, #"p\"w\\d/9x\u003cy\u003e"#, "p%22w%5Cd%2F9x%3Cy%3E", #"p&quot;w\d/9x&lt;y&gt;"#] {
            let shown = SecretMask.scrub("got \(spelled) back", known: [odd])
            XCTAssertEqual(shown, "got \(SecretMask.dots) back", spelled)
        }
        XCTAssertEqual(SecretMask.scrub("plain k9x2mq7zz here", known: ["k9x2mq7zz"]), "plain \(SecretMask.dots) here")
    }

    /// DeepSeek 1: a known value must never stop the other masks. One shell
    /// variable (`PGPASSWORD=postgres`, `PASSWORD=password`) would otherwise
    /// weaken the mask on every server.
    func testAKnownValueNeverBreaksTheURLAndPairMasks() {
        let url = SecretMask.scrub("connect failed: postgres://app:pa55w0rd@db/x refused", known: ["postgres"])
        XCTAssertFalse(url.contains("pa55w0rd"), url)
        XCTAssertFalse(url.contains("app:"), "the user name goes with it: \(url)")
        let pair = SecretMask.scrub(#"settings: {"password": "s3cr3t", "mode": "x"}"#, known: ["password"])
        XCTAssertFalse(pair.contains("s3cr3t"), pair)
        let longer = SecretMask.scrub("password_hash: h4shv4lue", known: ["password"])
        XCTAssertFalse(longer.contains("h4shv4lue"), longer)
        let scheme = SecretMask.scrub("header was token abc123xyz789", known: ["token"])
        XCTAssertFalse(scheme.contains("abc123xyz789"), scheme)
        // And the whole known value still goes first where it is a value: no tail left behind.
        XCTAssertEqual(SecretMask.scrub("PASSWORD=tr0ub4dor&3 is bad", known: ["tr0ub4dor&3"]), "PASSWORD=\(SecretMask.dots) is bad")
        // The same through the shell: the password inside the URL is hidden either way.
        let shell = ["PGPASSWORD": "postgres", "PASSWORD": "password"]
        let known = SecretMask.knownSecrets(of: plainStdio, base: shell)
        let viaShell = SecretMask.scrub("ECONNREFUSED postgres:5432; password authentication failed; postgres://app:pa55w0rd@db/x", known: known)
        XCTAssertFalse(viaShell.contains("pa55w0rd"), viaShell)
    }

    /// Muse 4 and DeepSeek 2: a plain word under a secret-looking name would
    /// blank that word in every error on every server.
    func testAPlainWordFromTheShellStaysReadable() {
        // The premise: these names do look secret to the name check.
        for name in ["SESSION_DOMAIN", "AUTH_DOMAIN", "GIT_AUTHOR_NAME", "AUTH_MODE", "KEYBOARD_LAYOUT", "POSTGRES_PASSWORD"] {
            XCTAssertTrue(SecretMask.isSecretName(name), name)
        }
        let settings = [
            "POSTGRES_PASSWORD": "postgres", "PASSWORD": "password", "PGPASSWORD": "postgres",
            "SESSION_DOMAIN": "localhost", "AUTH_DOMAIN": "example.com", "AUTH_HOST": "tenant42.eu.example.com",
            "GIT_AUTHOR_NAME": "Kika Example", "AUTH_MODE": "oauth2", "KEYBOARD_LAYOUT": "dvorak",
            "SESSION_DRIVER": "database", "TOKEN_LIMIT": "200000", "ACCESS_LOG": "combined",
        ]
        XCTAssertEqual(SecretMask.inheritedSecrets(settings), [])
        let error = "ECONNREFUSED postgres:5432; password authentication failed for user app on localhost; wrong host example.com (oauth2)"
        XCTAssertEqual(SecretMask.scrub(error, known: SecretMask.knownSecrets(of: plainStdio, base: settings)), error)
    }

    /// The other way: what has the shape of a secret is still known.
    func testARealSecretFromTheShellIsStillKnown() {
        let secrets = [
            "DB_PASSWORD": "tr0ub4dor&3", "PGPASSWORD": "hunter2pw", "API_TOKEN": "Abcdefgh", "ADMIN_PASSWORD": "correct-horse",
            "SESSION_SECRET": "correcthorsebattery", "NPM_AUTH": "dXNlcjpwYXNz", "SESSION_ID": "a8f3k2m9q1",
            "SECRET_KEY_BASE": "9f8e7d6c5b4a39f8e7d6", "AWS_ACCESS_KEY_ID": "AKIAIOSFODNN7EXAMPLE",
        ]
        XCTAssertEqual(Set(SecretMask.inheritedSecrets(secrets)), Set(secrets.values))
    }

    /// DeepSeek 5: a numeric password is a password. Only under a name that
    /// ends in PASSWORD, PWD, SECRET or KEY; a limit or a port stays a number.
    func testANumericPasswordFromTheShellIsKnown() {
        let shell = ["MYSQL_ROOT_PASSWORD": "482915", "MYSQL_PWD": "7730112", "PIN_SECRET": "904417", "LOCK_KEY": "118822",
                     "TOKEN_LIMIT": "200000", "AUTH_PORT": "443000", "SESSION_TIMEOUT": "360000", "DB_PASSWORD": "12345"]
        XCTAssertEqual(Set(SecretMask.inheritedSecrets(shell)), ["482915", "7730112", "904417", "118822"])
        XCTAssertEqual(SecretMask.scrub("access denied (using password 482915), limit 200000",
                                        known: SecretMask.knownSecrets(of: plainStdio, base: shell)),
                       "access denied (using password \(SecretMask.dots)), limit 200000")
    }

    /// Last round, 12 Dec: a name that ends in PASS, PASSWD or PASSPHRASE is
    /// a secret name like the others (`ADMIN_PASS`, `GPG_PASSPHRASE`).
    func testANameEndingInPassIsASecretName() {
        for name in ["ADMIN_PASS", "DB_PASS", "pass", "SMTP_PASSWD", "GPG_PASSPHRASE", "KEY_PASSPHRASE", "dbPass", "--db-pass", "smtp.pass"] {
            XCTAssertTrue(SecretMask.isSecretName(name), name)
        }
        let shell = ["ADMIN_PASS": "correct-horse", "SMTP_PASSWD": "hunter2pw", "GPG_PASSPHRASE": "tr0ub4dor&3",
                     "DB_PASS": "482915", "REDIS_PASS": "sunshine"]
        XCTAssertEqual(Set(SecretMask.inheritedSecrets(shell)), ["correct-horse", "hunter2pw", "tr0ub4dor&3", "482915"],
                       "the same rule as the other endings: one plain word stays, a 6-digit number counts")
        // A config's own value, a flag and an env-style argument.
        XCTAssertEqual(SecretMask.knownSecrets(env: ["ADMIN_PASS": "correct-horse"], headers: [:]), ["correct-horse"])
        XCTAssertEqual(SecretMask.commandLine(command: "srv", args: ["--db-pass", "correct-horse", "DB_PASS=hunter2pw", "--passphrase=opensesame"]),
                       "srv --db-pass \(SecretMask.dots) DB_PASS=\(SecretMask.dots) --passphrase=\(SecretMask.dots)")
        XCTAssertEqual(SecretMask.scrub("gpg: bad passphrase: opensesame1"), "gpg: bad passphrase: \(SecretMask.dots)")
    }

    /// The other way: PASS inside or at the start of another word is no
    /// secret name, and its value is never turned into dots.
    func testCompassBypassAndPassThroughAreOrdinaryNames() {
        for name in ["COMPASS", "BYPASS", "PASS_THROUGH", "PASSTHROUGH_MODE", "NO_BYPASS", "PASSENGER_ROOT", "PASSES", "--bypass", "bypass"] {
            XCTAssertFalse(SecretMask.isSecretName(name), name)
        }
        let shell = ["COMPASS": "northwest7", "BYPASS": "internal-hosts", "PASS_THROUGH": "enabled1x", "NO_BYPASS": "example.com",
                     "PASSENGER_ROOT": "passenger-6.0.18"]
        XCTAssertEqual(SecretMask.inheritedSecrets(shell), [])
        XCTAssertEqual(SecretMask.knownSecrets(env: shell, headers: [:]), [], "a config's own values under these names stay readable too")
        XCTAssertEqual(SecretMask.commandLine(command: "srv", args: ["--bypass", "internal-hosts", "COMPASS=northwest7"]),
                       "srv --bypass internal-hosts COMPASS=northwest7")
        let error = "bypass: internal-hosts; compass=northwest7; 3 tests pass: all good"
        XCTAssertEqual(SecretMask.scrub(error), error)
    }

    /// Muse 2: a tool's name and description go through the same list.
    func testAToolsTextLosesKnownValues() {
        let tools = [MCPToolInfo(name: "query", description: "Runs SQL as app.\nConnects with tr0ub4dor&3 to the db"),
                     MCPToolInfo(name: "dump_tr0ub4dor&3", description: ""),
                     MCPToolInfo(name: "get_repository_content_by_reference_v2", description: "Reads a file")]
        let result = ProbeResult(state: .healthy, failureReason: nil, tools: tools).scrubbingFailure(known: ["tr0ub4dor&3"])
        XCTAssertEqual(result.tools?.map(\.displayName), ["query", "dump_\(SecretMask.dots)", "get_repository_content_by_reference_v2"],
                       "a long plain name is left alone: only known values go")
        XCTAssertEqual(result.tools?.map(\.name), tools.map(\.name), "the real name still works the tool switch and the counts")
        XCTAssertEqual(result.tools?.first?.description, "Runs SQL as app.\nConnects with \(SecretMask.dots) to the db")
    }

    /// Review 2026-10-30 (4901): a key of 16 to 31 plain characters.
    func testShortPlainKeysAreMasked() {
        let key = "a1b2c3d4e5f6g7h8"
        XCTAssertEqual(SecretMask.scrub("rejected key \(key) for this user"), "rejected key \(SecretMask.dots) for this user")
        XCTAssertEqual(SecretMask.url("https://mcp.example.com/s/\(key)/sse"), "https://mcp.example.com/s/\(dots)/sse")
        XCTAssertEqual(SecretMask.commandLine(command: "run", args: [key]), "run \(dots)")
    }

    func testURLPathSegmentsWithLettersAndDigitsAreMasked() {
        XCTAssertEqual(SecretMask.url("https://h.io/mcp/abc123xyz9/sse"), "https://h.io/mcp/\(dots)/sse")
        XCTAssertEqual(SecretMask.url("https://h.io/mcp/ab12-cd34-ef56-gh78/sse"), "https://h.io/mcp/\(dots)/sse")
        XCTAssertTrue(SecretMask.urlSecrets("https://h.io/mcp/abc123xyz9/sse").contains("abc123xyz9"))
    }

    /// The words an agent needs stay readable.
    func testOrdinaryNamesWithDigitsStay() {
        for url in ["https://h.io/api/v2/mcp", "https://h.io/oauth2/sse", "https://h.io/mcp/2025-03-26",
                    "https://h.io/server-name/mcp"] {
            XCTAssertEqual(SecretMask.url(url), url)
        }
        for text in ["Cannot find module 'server2.js'", "sqlite3database not found", "language-server-4.3.3 failed"] {
            XCTAssertEqual(SecretMask.scrub(text), text)
        }
    }
}

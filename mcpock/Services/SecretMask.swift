import Foundation
import os

/// Masks anything that could be a secret before it leaves the app in the
/// status file (round 7). Env and header **values** never get that far (the
/// snapshot carries names only); this handles the places a secret can still
/// hide: command-line arguments (`--api-key sk-…`, `--header "Authorization:
/// Bearer …"`, `TOKEN=…`), URLs (passwords, query values, token-like path
/// segments) and failure texts (a server that echoes its key into stderr).
///
/// Errs on the side of masking: a masked non-secret costs a little context,
/// a leaked key costs a rotation. Pure; `SecretMaskTests` pins it down.
enum SecretMask {
    static let dots = "\u{2022}\u{2022}\u{2022}\u{2022}"

    /// Words that make a flag, env-style name, query key or header secret-ish.
    private static let secretWords = [
        "key", "token", "secret", "password", "passwd", "passphrase", "pwd", "auth", "bearer",
        "credential", "cookie", "session", "private", "signature", "access",
    ]

    /// Prefixes of well-known API key formats.
    private static let tokenPrefixes = [
        "sk-", "sk_", "pk_", "rk_", "ghp_", "gho_", "ghu_", "ghs_", "ghr_", "github_pat_",
        "glpat-", "xoxb-", "xoxp-", "xoxa-", "xoxs-", "ntn_",
        "secret_", "lin_api_", "pplx-", "gsk_", "hf_", "r8_", "tvly-", "fc-", "sq0",
        "shpat_", "shpss_", "whsec_", "npm_", "dop_v1_", "sg.",
    ]

    /// Prefixes that only mean "key" in their exact case (AWS, Google, JWT).
    private static let exactPrefixes = ["AKIA", "ASIA", "AIza", "eyJ"]

    static func isSecretName(_ name: String) -> Bool {
        let lower = name.lowercased()
        return secretWords.contains { lower.contains($0) } || endsInPass(name)
    }

    /// `ADMIN_PASS`, `--db-pass`, `smtp.pass`, `dbPass`: PASS as the name's
    /// last word (12 Dec: these never counted as secret names). Only there:
    /// `COMPASS`, `BYPASS` and `PASS_THROUGH` are ordinary names.
    static func endsInPass(_ name: String) -> Bool {
        guard let last = name.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).last else { return false }
        if last.lowercased() == "pass" { return true }
        return last.hasSuffix("Pass") && last.dropLast(4).last?.isLowercase == true
    }

    /// A word that looks like a credential on its own: a known key prefix, a
    /// long run of letters and digits with no path or URL punctuation, or a
    /// shorter one (16 to 31) of nothing but letters and digits, at least two
    /// of each: keys that short reached the status files unmasked (review
    /// 2026-10-30, 4901). Punctuation keeps such a word out: `some-tool-v2.1.3`
    /// is a name, not a key.
    static func looksLikeToken(_ word: String) -> Bool {
        let lower = word.lowercased()
        if word.count >= 16, tokenPrefixes.contains(where: { lower.hasPrefix($0) })
            || exactPrefixes.contains(where: { word.hasPrefix($0) }) {
            return true
        }
        if word.count >= 16, isMixedWord(word) { return true }
        guard word.count >= 32 else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_+=."))
        guard word.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return false }
        let hasDigit = word.contains { $0.isNumber }
        let hasLetter = word.contains { $0.isLetter }
        return hasDigit && hasLetter
    }

    /// One path segment of a URL: a place a key often sits with nothing else
    /// around it (`/mcp/abc123xyz9/sse`), so a shorter one counts. Short ones
    /// with digits stay (`v2`, `oauth2`, `2025-03-26`): an agent needs them to
    /// fix a wrong address.
    static func looksLikePathToken(_ segment: String) -> Bool {
        if looksLikeToken(segment) { return true }
        if segment.count >= 10, isMixedWord(segment) { return true }
        let bare = segment.filter { $0 != "-" && $0 != "_" }
        return segment.count >= 16 && bare.count >= 12 && isMixedWord(bare)
    }

    /// Only ASCII letters and digits, at least two of each.
    private static func isMixedWord(_ word: String) -> Bool {
        guard word.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return false }
        return word.filter(\.isNumber).count >= 2 && word.filter(\.isLetter).count >= 2
    }

    // MARK: - Command lines

    /// The command line as mcpock shows it (`ServerConfig.commandLine`), with
    /// every secret-looking argument masked. `known` = values that must never
    /// appear (the config's env and header values), masked wherever they occur.
    static func commandLine(command: String?, args: [String], known: [String] = []) -> String {
        var out: [String] = []
        if let command, !command.isEmpty { out.append(scrub(command, known: known)) }
        var previous: String?
        for arg in args {
            out.append(maskArgument(arg, after: previous, known: known))
            previous = arg
        }
        return out.joined(separator: " ")
    }

    static func maskArgument(_ arg: String, after previous: String?, known: [String] = []) -> String {
        // The value after a secret flag: `--api-key sk-…`, `-k …`, `--token …`.
        if let previous, previous.hasPrefix("-"), !previous.contains("="), !arg.hasPrefix("-") {
            let flag = previous.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            if ["header", "headers", "h"].contains(flag.lowercased()) {
                return maskHeaderLine(arg)
            }
            if isSecretName(flag) || flag == "k" { return dots }
        }
        // `--api-key=sk-…`, `--url=https://…?key=…`.
        if arg.hasPrefix("-"), let eq = arg.firstIndex(of: "=") {
            let flag = String(arg[..<eq])
            let value = String(arg[arg.index(after: eq)...])
            if isSecretName(flag) { return flag + "=" + dots }
            if flag.trimmingCharacters(in: CharacterSet(charactersIn: "-")).lowercased().hasPrefix("header") {
                return flag + "=" + maskHeaderLine(value)
            }
            return flag + "=" + maskValue(value, known: known)
        }
        // `API_KEY=…` (env-style, as `env` or a wrapper script takes them).
        if !arg.hasPrefix("-"), let eq = arg.firstIndex(of: "="),
           arg[..<eq].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }), eq != arg.startIndex {
            let name = String(arg[..<eq])
            if isSecretName(name) { return name + "=" + dots }
        }
        // `Authorization: Bearer …` passed on its own.
        if let colon = arg.firstIndex(of: ":"), !arg.contains("://"),
           isSecretName(String(arg[..<colon])) {
            return maskHeaderLine(arg)
        }
        return maskValue(arg, known: known)
    }

    /// One value: a URL is masked as a URL, a token-looking word entirely,
    /// anything else only where a known secret appears in it.
    private static func maskValue(_ value: String, known: [String]) -> String {
        if value.contains("://") { return url(value, known: known) }
        if looksLikeToken(value) { return dots }
        return scrub(value, known: known)
    }

    /// `Authorization: Bearer abc` → `Authorization: ••••`. Every header value
    /// is masked, as in the detail card.
    static func maskHeaderLine(_ line: String) -> String {
        guard let colon = line.firstIndex(of: ":") else { return dots }
        let name = line[..<colon].trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? dots : "\(name): \(dots)"
    }

    // MARK: - URLs

    /// A URL with its password (and a lone user, often a token), every query
    /// value and any token-like path segment masked. Host and path stay: they
    /// are what an agent needs to fix a wrong address.
    static func url(_ text: String, known: [String] = []) -> String {
        guard var parts = URLComponents(string: text), parts.scheme != nil else {
            return scrub(text, known: known)
        }
        // Both, each on its own: `https://sk_live_…:x-oauth-basic@host` puts
        // the key in the user name (review 2026-10-16 #10).
        if parts.password != nil { parts.password = dots }
        if let user = parts.user, !user.isEmpty { parts.user = dots }
        if let items = parts.queryItems, !items.isEmpty {
            parts.queryItems = items.map { URLQueryItem(name: $0.name, value: $0.value == nil ? nil : dots) }
        }
        if !parts.path.isEmpty {
            let segments = parts.path.split(separator: "/", omittingEmptySubsequences: false).map { segment -> String in
                let text = String(segment)
                return looksLikePathToken(text) || known.contains(where: { isMaskable($0) && text.contains($0) }) ? dots : text
            }
            parts.path = segments.joined(separator: "/")
        }
        if let fragment = parts.fragment, !fragment.isEmpty { parts.fragment = dots }
        // URLComponents percent-encodes the dots; show them as written.
        return (parts.string ?? text).removingPercentEncoding ?? (parts.string ?? text)
    }

    // MARK: - Free text

    /// Free text (a failure reason, a stderr tail): known secret values, bearer
    /// tokens, `key=value` pairs with a secret-ish key, URLs and token-like
    /// words are masked; the rest is left as is.
    ///
    /// The order matters (second look 12 Dec, D1). A known value goes first,
    /// whole, so no pattern can cut it and leave its tail. But not where it is
    /// the word a pattern needs to see: with `postgres` known,
    /// `postgres://app:pw@db` lost its scheme, was no URL any more, and the
    /// password stayed; with `password` known, `"password": "s3cr3t"` lost its
    /// key word. Those places are left for the patterns and masked after them.
    static func scrub(_ text: String, known: [String] = []) -> String {
        let values = spellings(of: known)
        var out = values.isEmpty ? text : hide(values, in: text, sparing: patternWords(in: text))
        out = replace(Pattern.authScheme, in: out) { match in
            let word = match.split(separator: " ", maxSplits: 1).first.map(String.init) ?? ""
            return word + " " + dots
        }
        out = replace(Pattern.secretPair, in: out) { match in
            guard let range = match.range(of: #"["']?\s*[:=]\s*["']?"#, options: .regularExpression) else { return dots }
            return String(match[..<range.upperBound]) + dots
        }
        out = replace(Pattern.url, in: out) {
            URLComponents(string: $0)?.scheme != nil ? url($0, known: known) : $0
        }
        out = replace(Pattern.tokenLike, in: out) { looksLikeToken($0) ? dots : $0 }
        for value in values { out = out.replacingOccurrences(of: value, with: dots) }
        return out
    }

    /// Only the known values, wherever they turn up, in any of their
    /// spellings: for a text the patterns must not touch (a tool's name, where
    /// a long plain name would read as a key).
    static func hideKnown(_ text: String, known: [String]) -> String {
        var out = text
        for value in spellings(of: known) { out = out.replacingOccurrences(of: value, with: dots) }
        return out
    }

    /// Every spelling of the known values worth masking, longest first.
    private static func spellings(of known: [String]) -> [String] {
        Array(Set(known.filter(isMaskable).flatMap(forms(of:)))).sorted { ($0.count, $0) > ($1.count, $1) }
    }

    /// A secret as a server may print it besides as it is (second look 12 Dec,
    /// Muse 3): inside JSON (`\"`, `\\`, `\/`, and `\u0026` for `&` as Go
    /// writes it), inside HTML (`&amp;`) and percent-encoded in a URL (`%26`).
    /// A value of letters, digits and `-._~` reads the same in all of them.
    static func forms(of secret: String) -> [String] {
        guard secret.unicodeScalars.contains(where: { !Self.unreserved.contains($0) }) else { return [secret] }
        var out: Set<String> = [secret]
        for slash in [false, true] {
            let json = jsonEscaped(secret, slash: slash)
            out.insert(json)
            out.insert(json.replacingOccurrences(of: "&", with: "\\u0026").replacingOccurrences(of: "<", with: "\\u003c")
                .replacingOccurrences(of: ">", with: "\\u003e"))
        }
        let html = secret.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        out.insert(html)
        out.insert(html.replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&#39;"))
        for kept in [unreserved, unreserved.union(CharacterSet(charactersIn: "!*'()"))] {
            guard let encoded = secret.addingPercentEncoding(withAllowedCharacters: kept) else { continue }
            out.insert(encoded)
            out.insert(encoded.replacingOccurrences(of: "%20", with: "+"))
            out.insert(lowercasingHex(encoded))
        }
        return Array(out)
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    private static func jsonEscaped(_ text: String, slash: Bool) -> String {
        var out = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "/": out += slash ? "\\/" : "/"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 { out += String(format: "\\u%04x", scalar.value) } else { out.unicodeScalars.append(scalar) }
            }
        }
        return out
    }

    /// `%2F` as `%2f`: both are written.
    private static func lowercasingHex(_ encoded: String) -> String {
        var out = ""
        var left = 0
        for character in encoded {
            if character == "%" { left = 2; out.append(character); continue }
            if left > 0 { left -= 1; out += character.lowercased() } else { out.append(character) }
        }
        return out
    }

    /// Where a pattern reads its own word in `text`: a URL's scheme, the key
    /// of a `key: value` pair, the word before a bearer token.
    private static func patternWords(in text: String) -> [NSRange] {
        let ns = text as NSString
        let all = NSRange(location: 0, length: ns.length)
        var words: [NSRange] = []
        for match in Pattern.secretPair.matches(in: text, range: all) {
            words.append(NSUnionRange(match.range(at: 1), match.range(at: 2)))
        }
        for match in Pattern.authScheme.matches(in: text, range: all) { words.append(match.range(at: 1)) }
        for match in Pattern.url.matches(in: text, range: all) {
            let colon = ns.range(of: "://", options: [], range: match.range)
            if colon.location != NSNotFound { words.append(NSRange(location: match.range.location, length: NSMaxRange(colon) - match.range.location)) }
        }
        return words
    }

    /// `text` with every occurrence of `values` (longest first) replaced by the
    /// dots, except one that sits wholly inside a `spared` range. Overlapping
    /// finds are masked as one, so no part of either is left.
    private static func hide(_ values: [String], in text: String, sparing spared: [NSRange]) -> String {
        let ns = text as NSString
        var masked = [Bool](repeating: false, count: ns.length)
        var any = false
        for value in values {
            var from = 0
            while from < ns.length {
                let found = ns.range(of: value, options: [], range: NSRange(location: from, length: ns.length - from))
                guard found.location != NSNotFound, found.length > 0 else { break }
                from = found.location + 1
                if spared.contains(where: { found.location >= $0.location && NSMaxRange(found) <= NSMaxRange($0) }) { continue }
                for index in found.location..<NSMaxRange(found) { masked[index] = true }
                any = true
            }
        }
        guard any else { return text }
        var out = ""
        var index = 0
        while index < ns.length {
            var end = index
            while end < ns.length, masked[end] == masked[index] { end += 1 }
            out += masked[index] ? dots : ns.substring(with: NSRange(location: index, length: end - index))
            index = end
        }
        return out
    }

    /// Values from a config's env and headers that must never appear anywhere.
    /// Short or obviously harmless values (flags, numbers, paths, plain URLs)
    /// are left out so masking them doesn't blank half a command line.
    static func knownSecrets(env: [String: String], headers: [String: String]) -> [String] {
        var values: [String] = []
        for (name, value) in env {
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            if isNumericSecret(name: name, value: trimmed) { values.append(trimmed) }
            guard isKnown(trimmed) else { continue }
            // A URL value (`WEBHOOK_URL=https://user:pass@host/?key=…`): its
            // secret parts count wherever they turn up (review 2026-10-16 #10).
            if trimmed.contains("://") { values += urlSecrets(trimmed) }
            // Only secret-looking names or token-like values: AWS_REGION or
            // NODE_ENV blanked "us-east-1" everywhere, even inside a URL, and
            // Compare could not be read (r3 ed08).
            if isSecretName(name) || looksLikeToken(trimmed) {
                values.append(trimmed)
            }
        }
        for value in headers.values {
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            if isKnown(trimmed) { values.append(trimmed) }
            // "Bearer abc…": the token alone can turn up elsewhere too.
            if let token = trimmed.split(separator: " ").last.map(String.init), token != trimmed, isKnown(token) {
                values.append(token)
            }
        }
        return values
    }

    /// Everything of one config that must never appear: env and header
    /// secrets plus the credential parts of its own URL, which no scrub was
    /// given before (r3 d791), plus the secrets every server inherits from
    /// the login shell (`inheritedSecrets`). `base`: the environment the
    /// server is started with besides its own (`ProcessRunner`'s
    /// `baseEnvironment`); the app's `knownSecrets(of:)` passes the login
    /// shell's (in `ShellEnvironment.swift`: this file is also built into the
    /// helper and the widgets, which start no server).
    static func knownSecrets(of config: ServerConfig, base: [String: String]) -> [String] {
        knownSecrets(env: config.env, headers: config.headers) + (config.url.map(urlSecrets) ?? []) + inheritedSecrets(base)
    }

    /// Secrets of the environment every probe inherits. A server gets the
    /// whole login-shell environment, and one that prints a variable it found
    /// there (in an error, or a dump of its settings) put a short value on the
    /// card, in the status file and in an MCP answer: only the config's own
    /// values were masked by value, and the patterns in `scrub` catch a bare
    /// word only from 16 letters and digits up (review 12 Dec, A10).
    ///
    /// This list goes to every server, so one plain word in it would blank
    /// that word in every error of every server (`POSTGRES_PASSWORD=postgres`
    /// made "ECONNREFUSED postgres:5432" unreadable; `SESSION_DOMAIN`,
    /// `AUTH_DOMAIN` and `GIT_AUTHOR_NAME` all look secret to `isSecretName`).
    /// So a value is taken by its name and its shape (second look 12 Dec):
    /// - the name ends in a secret word (`…_PASSWORD`, `…_TOKEN`, `…_API_KEY`,
    ///   `…_AUTH`): any value that does not read as one plain word
    ///   (`hasSecretShape`), and a number of 6 digits and up when the name
    ///   ends in PASSWORD, PWD, SECRET or KEY;
    /// - a secret word elsewhere in the name (`AWS_ACCESS_KEY_ID`,
    ///   `SESSION_ID`, `SECRET_KEY_BASE`): only what looks like a key itself
    ///   (`looksLikeAKey`), never a host name, a sentence or a word;
    /// - a URL in any variable: its password, a lone user (often a token), its
    ///   query values and token-like path segments, by the same two rules.
    /// Left out: a path (`SSH_AUTH_SOCK`), what `isKnown` calls too short, and
    /// a token under a name that does not look secret (it cannot be known).
    static func inheritedSecrets(_ base: [String: String]) -> [String] {
        if let hit = inheritedCache.withLock({ $0?.base == base ? $0?.secrets : nil }) { return hit }
        var values: [String] = []
        for (name, value) in base {
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            if trimmed.contains("://") { values += inheritedURLSecrets(trimmed) }
            guard isSecretName(name), !trimmed.hasPrefix("/"), !trimmed.hasPrefix("~") else { continue }
            if isNumericSecret(name: name, value: trimmed) { values.append(trimmed) }
            guard isKnown(trimmed) else { continue }
            if endsInSecretWord(name) ? hasSecretShape(trimmed) : looksLikeAKey(trimmed) { values.append(trimmed) }
        }
        let secrets = Array(Set(values)).sorted()
        inheritedCache.withLock { $0 = (base, secrets) }
        return secrets
    }

    /// The secret parts of a URL from the shell. Unlike `urlSecrets` (a
    /// config's own URL), a login name or a setting stays readable:
    /// `postgres://postgres:…@host/db?sslmode=require` gives its password only.
    private static func inheritedURLSecrets(_ text: String) -> [String] {
        guard let parts = URLComponents(string: text), parts.scheme != nil else { return [] }
        var found: [String] = []
        if let password = parts.password, isMaskable(password), hasSecretShape(password) { found.append(password) }
        if let user = parts.user, isKnown(user), parts.password == nil ? hasSecretShape(user) : looksLikeAKey(user) {
            found.append(user)
        }
        for item in parts.queryItems ?? [] {
            guard let value = item.value, isKnown(value) else { continue }
            if isSecretName(item.name) ? hasSecretShape(value) : looksLikeAKey(value) { found.append(value) }
        }
        found += parts.path.split(separator: "/").map(String.init).filter { isKnown($0) && looksLikePathToken($0) }
        return found
    }

    /// The words a name ends in when its value is the secret itself.
    private static let closingWords = [
        "key", "token", "secret", "password", "passwd", "passphrase", "pwd", "auth", "bearer", "credential", "credentials", "cookie",
        "signature",
    ]

    /// `DB_PASSWORD`, `OPENAI_API_KEY`, `authToken`: the last word of the name
    /// is a secret word. Not `AUTH_DOMAIN`, `SESSION_DRIVER`, `AWS_ACCESS_KEY_ID`.
    static func endsInSecretWord(_ name: String) -> Bool {
        let last = name.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).last.map { $0.lowercased() } ?? ""
        return closingWords.contains { last.hasSuffix($0) } || endsInPass(name)
    }

    /// Not one plain word: a digit, a symbol, mixed case, or 12 characters
    /// and up. `postgres` and `password` are plain; `hunter2pw`, `tr0ub4dor&3`,
    /// `correct-horse` and `Abcdefgh` are not.
    static func hasSecretShape(_ value: String) -> Bool {
        if value.count >= 12 || looksLikeToken(value) { return true }
        if value.contains(where: { !$0.isLetter }) { return true }
        return value.contains(where: \.isUppercase) && value.contains(where: \.isLowercase)
    }

    /// A key by its looks alone: token-like, or 8 characters and up with at
    /// least two digits and two letters and nothing of a host name, a path or
    /// a sentence in it (`a8f3k2m9q1`; not `tenant42.eu.example.com`, `oauth2`).
    static func looksLikeAKey(_ value: String) -> Bool {
        if looksLikeToken(value) { return true }
        guard value.count >= 8, !value.contains(where: { $0.isWhitespace || ".:/".contains($0) }) else { return false }
        return value.filter(\.isNumber).count >= 2 && value.filter(\.isLetter).count >= 2
    }

    /// A password of digits only (`MYSQL_ROOT_PASSWORD=482915`): 6 and up,
    /// under a name that ends in PASSWORD, PASS, PWD, SECRET or KEY. A limit, a port
    /// or a timeout (`TOKEN_LIMIT=200000`) stays a number.
    static func isNumericSecret(name: String, value: String) -> Bool {
        guard value.count >= 6, value.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
        let last = name.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).last.map { $0.lowercased() } ?? ""
        return ["password", "passwd", "passphrase", "pwd", "secret", "key"].contains { last.hasSuffix($0) } || endsInPass(name)
    }

    /// The last environment looked at and its secrets: asked for every row on
    /// every status write, and the environment changes at most once.
    private static let inheritedCache = OSAllocatedUnfairLock<(base: [String: String], secrets: [String])?>(initialState: nil)

    /// The parts of a URL that can hold a credential: user, password, query
    /// values and token-like path segments.
    static func urlSecrets(_ text: String) -> [String] {
        guard let parts = URLComponents(string: text), parts.scheme != nil else { return [] }
        var found = [parts.user, parts.password].compactMap { $0 }
        found += (parts.queryItems ?? []).compactMap(\.value)
        found += parts.path.split(separator: "/").map(String.init).filter(looksLikePathToken)
        return found.filter(isKnown)
    }

    /// Long enough and not a plain word mcpock would otherwise blank everywhere.
    private static func isKnown(_ value: String) -> Bool {
        isMaskable(value) && Double(value) == nil
    }

    /// What `scrub` masks by value when a list names it: 6 characters and up.
    /// A number is on a list only as a password (`isNumericSecret`).
    private static func isMaskable(_ value: String) -> Bool {
        value.count >= 6 && !["true", "false", "production", "development"].contains(value.lowercased())
    }

    /// `scrub`'s patterns, compiled once: it runs for every group and source
    /// on each status write, and compiling four expressions per call was pure
    /// waste (review, 2026-09-26). Literal patterns, so the `try!` can't fail.
    private enum Pattern {
        static let authScheme = try! NSRegularExpression(pattern: #"(?i)\b(bearer|basic|token)\s+[A-Za-z0-9._~+/=\-]{6,}"#)
        static let secretPair = try! NSRegularExpression(
            pattern: #"(?i)\b([A-Za-z_\-]*(?:key|token|secret|password|passwd|passphrase|pwd|auth|credential)[A-Za-z_\-]*)(["']?\s*[:=]\s*["']?)([^\s"'&,;]{3,})"#)
        static let url = try! NSRegularExpression(pattern: #"[A-Za-z][A-Za-z0-9+.\-]*://[^\s"'<>]+"#)
        static let tokenLike = try! NSRegularExpression(pattern: #"[A-Za-z0-9_\-+=.]{16,}"#)
    }

    private static func replace(_ regex: NSRegularExpression, in text: String, _ transform: (String) -> String) -> String {
        let ns = text as NSString
        var result = ""
        var last = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            result += transform(ns.substring(with: match.range))
            last = match.range.location + match.range.length
        }
        result += ns.substring(from: last)
        return result
    }
}

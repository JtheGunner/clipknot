import Foundation

/// A web address taken apart the way a browser does it. `URL` is not used: it refuses addresses a
/// browser opens, and its answers differ between platforms.
struct SafePasteAddress: Sendable, Equatable {
    let scheme: String
    /// Lower case and in its ASCII form, without user name, port and closing dot.
    let host: String
    let port: Int?
    /// Lower case, each without its slashes.
    let path: [String]
    let query: String
    /// The path a single-page app keeps behind `#`.
    let fragmentPath: [String]

    init?(_ address: String) {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .filter { !$0.isNewline && $0 != "\t" }
        guard !text.isEmpty else { return nil }
        var rest = text[...]
        // The page behind it is what counts; a `blob:` belongs to the site that made it.
        while let wrapper = Self.wrappers.first(where: rest.hasPrefix) {
            rest = rest.dropFirst(wrapper.count)
        }
        if let colon = rest.firstIndex(of: ":"),
            rest[..<colon].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }),
            // `localhost:3000` is a host with a port.
            !rest[rest.index(after: colon)...].prefix(1).allSatisfy(\.isNumber)
        {
            scheme = String(rest[..<colon])
            rest = rest[rest.index(after: colon)...]
        } else {
            // Safari shows an address without its scheme.
            guard
                rest.prefix(while: { !"/?#".contains($0) }).contains(where: {
                    $0 == "." || $0 == ":"
                })
            else { return nil }
            scheme = "https"
        }
        rest = rest.drop { $0 == "/" || $0 == "\\" }
        let authority = rest.prefix { !"/\\?#".contains($0) }
        rest = rest[authority.endIndex...]
        // What stands in front of the last `@` is a user name, however much it looks like a host.
        var name = authority.split(separator: "@", omittingEmptySubsequences: false).last ?? ""
        var number: Int?
        if !name.hasSuffix("]"), let colon = name.lastIndex(of: ":") {
            number = Int(name[name.index(after: colon)...])
            name = name[..<colon]
        }
        // Full-width letters and dots lead to the same place as plain ones.
        var plain = Self.decoded(name).precomposedStringWithCompatibilityMapping
            .replacingOccurrences(of: "\u{3002}", with: ".").lowercased()
        while plain.hasSuffix(".") { plain.removeLast() }
        host = plain
        port = number
        let hash = rest.firstIndex(of: "#")
        let fragment = hash.map { rest[$0...].dropFirst() } ?? ""
        rest = rest[..<(hash ?? rest.endIndex)]
        let mark = rest.firstIndex(of: "?")
        query = mark.map { String(rest[$0...].dropFirst()) } ?? ""
        path = Self.segments(rest[..<(mark ?? rest.endIndex)])
        let route = fragment.hasPrefix("!") ? fragment.dropFirst() : fragment
        fragmentPath =
            route.hasPrefix("/") ? Self.segments(route.prefix { $0 != "?" }) : []
        if isWeb, host.isEmpty { return nil }
    }

    private static let wrappers = ["view-source:", "blob:", "filesystem:"]

    private static func decoded(_ text: Substring) -> String {
        text.contains("%")
            ? text.removingPercentEncoding?.lowercased() ?? String(text) : String(text)
    }

    /// `/a/./b/../c` is `/a/c`.
    private static func segments(_ path: Substring) -> [String] {
        path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).reduce(into: []) { result, part in
            switch decoded(part) {
            case ".": break
            case "..": _ = result.popLast()
            case let segment: result.append(segment)
            }
        }
    }

    /// Browsers leave out the usual port, people may write it.
    var effectivePort: Int { port ?? (scheme == "http" ? 80 : 443) }

    var isWeb: Bool { scheme == "https" || scheme == "http" }
    private var labels: [Substring] { host.split(separator: ".") }

    /// The host itself or one below it. `claude.ai.evil.com` and `notclaude.ai` are neither.
    static func host(_ host: String, isIn domain: some StringProtocol) -> Bool {
        host == domain || host.hasSuffix("." + domain)
    }

    /// - Parameter site: a host, or a host with the beginning of a path.
    func isPart(of site: String) -> Bool {
        let parts = site.split(separator: "/")
        return Self.host(host, isIn: parts[0])
            && zip(parts.dropFirst(), path).allSatisfy { $0 == $1 } && path.count >= parts.count - 1
    }

    // MARK: - Logins

    private static let loginSegments: Set<String> = [
        "login", "log-in", "log_in", "signin", "sign-in", "sign_in", "logon", "signon", "signup",
        "sign-up", "sign_up", "register", "auth", "authenticate", "authorize", "sso", "oauth",
        "oauth2", "saml", "saml2", "2fa", "mfa", "otp", "two-factor", "password", "passwords",
        "reset-password", "forgot-password", "password-reset", "password_reset", "change-password",
        "wp-login.php", "login.php", "login.html", "login.aspx",
    ]
    private static let loginHosts: Set<String> = [
        "login", "signin", "sign-in", "auth", "sso", "accounts", "idp", "adfs", "oauth", "passport",
        "keycloak", "identity", "vaultwarden", "bitwarden",
    ]

    /// Whether the address is that of a login page: by the last or the first part of the path, as
    /// a whole. An article called `/blog/how-to-login` is none.
    ///
    /// - Parameter site: a known or likely AI tool. There only the beginning of the path counts:
    ///   a project may be called `login`, and what is pasted into it reaches a model.
    func isLogin(onAISite site: String?) -> Bool {
        if let site {
            let route = path.dropFirst(max(site.split(separator: "/").count - 1, 0))
            return [route.first, fragmentPath.first].contains {
                $0.map(Self.loginSegments.contains) ?? false
            }
        }
        if let first = labels.first, labels.count > 1, Self.loginHosts.contains(String(first)) {
            return true
        }
        return [path, fragmentPath].contains { path in
            guard let first = path.first, let last = path.last else { return false }
            return Self.loginSegments.contains(first)
                // Deep in a site such a name is content: `/acme/app/blob/main/login`.
                || path.count <= 3 && Self.loginSegments.contains(last)
        }
    }

    // MARK: - AI tools nobody listed

    static let aiLabels: Set<String> = [
        "gpt", "llm", "llms", "chatgpt", "chatbot", "openai", "copilot", "ollama", "librechat",
        "openwebui", "webui", "genai", "aichat", "lobechat", "anythingllm", "gemini",
    ]
    private static let chatSegments: Set<String> = [
        "chat", "chats", "c", "conversation", "conversations", "assistant", "playground", "ask",
    ]

    /// General signs: the first label of the host says so (`chat.acme.com`, `team-gpt.acme.com`),
    /// or a `.ai` site has a chat. A label further inside counts for nothing.
    var looksLikeAI: Bool {
        let labels = labels.first == "www" ? labels.dropFirst() : labels[...]
        guard let first = labels.first else { return false }
        if labels.count > 2 || labels.count == 2 && labels.last != "ai" && isInternal {
            let words = first.split(separator: "-").map(String.init)
            if first == "chat" || words.contains("ai")
                || words.contains(where: Self.aiLabels.contains)
            {
                return true
            }
        }
        return labels.last == "ai" && path.prefix(2).contains(where: Self.chatSegments.contains)
    }

    private var isInternal: Bool {
        ["local", "lan", "internal", "intern", "corp", "home", "localdomain", "localhost", "test"]
            .contains(labels.last.map(String.init) ?? "")
    }

    /// Google answers with a model under the address of its search.
    var isSearchWithAI: Bool {
        labels.dropLast().suffix(2).contains("google") && path.first == "search"
            && query.split(separator: "&").contains("udm=50")
    }

    var localTool: String? {
        guard ["localhost", "127.0.0.1", "[::1]", "0.0.0.0"].contains(host) else { return nil }
        return port.flatMap { SafePasteTargetDirectory.localPorts[$0] }
    }

    /// GitLab's editor lives under every GitLab address.
    var isWebEditor: Bool { zip(path, path.dropFirst()).contains { $0 == "-" && $1 == "ide" } }
}

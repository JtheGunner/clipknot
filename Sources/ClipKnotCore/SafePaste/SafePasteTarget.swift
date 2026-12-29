import Foundation

/// What kind of place a paste goes to. The raw values are the names of the JSON protocol.
public enum SafePasteTargetClass: String, Sendable, Codable, CaseIterable {
    case aiChat = "ai-chat"
    case terminal
    case editor
    case login
    case other
}

/// Where a paste would go, as far as the host can see it.
public struct SafePasteTarget: Sendable, Codable, Equatable {
    /// A macOS bundle identifier, or the name of an executable.
    public var app: String?
    /// The address of the front tab, if `app` is a browser.
    public var url: String?
    public var title: String?
    /// The programs that run in the terminal, as names or command lines.
    public var processes: [String]?
    /// The keyboard is in the text window of an editor, not in its terminal or a chat. Nil when
    /// that is unknown.
    public var isInTextWindow: Bool?

    public init(
        app: String? = nil, url: String? = nil, title: String? = nil, processes: [String]? = nil,
        isInTextWindow: Bool? = nil
    ) {
        self.app = app
        self.url = url
        self.title = title
        self.processes = processes
        self.isInTextWindow = isInTextWindow
    }

    public struct Classification: Sendable, Equatable {
        public let targetClass: SafePasteTargetClass
        /// The name of the program or site, if it is known: `ChatGPT`.
        public let tool: String?
        /// An editor whose AI panel is a text field like any other: from outside it cannot be told
        /// from the file next to it.
        public let hasAIPanel: Bool
        /// A place in an editor that only holds text: no terminal, no chat.
        public let isTextWindow: Bool

        init(
            _ targetClass: SafePasteTargetClass, tool: String? = nil, hasAIPanel: Bool = false,
            isTextWindow: Bool = false
        ) {
            self.targetClass = targetClass
            self.hasAIPanel = hasAIPanel
            self.isTextWindow = isTextWindow
            self.tool = tool.flatMap { $0.isEmpty ? nil : $0 }
        }
    }

    // MARK: - Classification

    /// A web page counts as an AI chat only when something says so: most fields people paste into
    /// are in mails, forms and tickets. Without any app the place counts as a chat, because then
    /// nothing at all is known.
    public func classified() -> Classification {
        let name = Self.appName(app)
        let address = url.flatMap(SafePasteAddress.init)
        let known = SafePasteTargetDirectory.apps[name]
        if let known, known.targetClass == .login { return .init(.login, tool: known.tool) }
        if known == nil, Self.isBrowser(name) || address != nil {
            if address?.isWeb != true,
                SafePasteTargetDirectory.browsersWithChatInAddressBar.contains(name)
            {
                return .init(.aiChat)
            }
            return Self.page(address, title: title)
        }
        if let known, known.targetClass == .aiChat { return .init(.aiChat, tool: known.tool) }
        // Before the programs in its terminal, which are not what gets the paste.
        if let known, known.targetClass == .editor, known.isPlain || isInTextWindow == true {
            return .init(.editor, tool: known.tool, isTextWindow: true)
        }
        if let agent = agent { return agent }
        if let known {
            if known.targetClass == .terminal, let agent = agentInTitle { return agent }
            // A page shown inside an editor.
            if let address {
                let page = Self.page(address, title: nil)
                if page.targetClass == .aiChat { return page }
            }
            return .init(known.targetClass, tool: known.tool, hasAIPanel: known.hasAIPanel)
        }
        guard !name.isEmpty else { return .init(.aiChat) }
        if Self.shellRuns(processes) { return agentInTitle ?? .init(.terminal) }
        if name == "applicationframehost", let tool = Self.toolSigning(title) {
            return .init(.aiChat, tool: tool)
        }
        return .init(Self.looksLikeAI(app: name) ? .aiChat : .other)
    }

    /// Whether it depends on the place in this app what a paste gets, see `isInTextWindow`.
    public static func hasTextWindow(app: String?) -> Bool {
        let known = SafePasteTargetDirectory.apps[appName(app)]
        return known?.targetClass == .editor && known?.isPlain == false
    }

    /// Whether the address bar of this browser only takes addresses and searches. In the browsers
    /// of AI companies it is the field of a chat.
    public static func hasPlainAddressBar(app: String?) -> Bool {
        let name = appName(app)
        return SafePasteTargetDirectory.browsers.contains(name)
            && !SafePasteTargetDirectory.browsersWithChatInAddressBar.contains(name)
    }

    /// Whether the app shows web pages: a browser, or a page installed as an app.
    public static func showsPages(app: String?) -> Bool { isBrowser(appName(app)) }

    /// Lower case, without a folder and without `.exe`.
    static func appName(_ app: String?) -> String {
        let trimmed = (app ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let name = trimmed.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init)
        guard let name else { return "" }
        for suffix in [".exe", ".app"] where name.count > suffix.count && name.hasSuffix(suffix) {
            // `com.example.app` is a bundle identifier, `Example.app` is a file.
            if suffix == ".app", name.dropLast(suffix.count).contains(".") { continue }
            return String(name.dropLast(suffix.count))
        }
        return name
    }

    private static func isBrowser(_ name: String) -> Bool {
        SafePasteTargetDirectory.browsers.contains(name)
            || SafePasteTargetDirectory.webAppPrefixes.contains(where: name.hasPrefix)
    }

    /// The last hope for an app nobody listed: a name that says what it is.
    private static func looksLikeAI(app name: String) -> Bool {
        let parts = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard !parts.contains("macpaw") else { return false }
        return name.hasPrefix("ai.")
            || parts.contains { SafePasteAddress.aiLabels.contains($0) || $0 == "claude" }
    }

    // MARK: - Pages

    private static func page(_ address: SafePasteAddress?, title: String?) -> Classification {
        // A tab that cannot be read is left to its title.
        guard let address else {
            let tool = toolSigning(title, names: SafePasteTargetDirectory.titleNamesOfSites)
            return tool.map { .init(.aiChat, tool: $0) } ?? .init(.other)
        }
        guard address.isWeb else {
            if SafePasteTargetDirectory.loginExtensions.contains(address.host) {
                return .init(.login)
            }
            // An extension, or a tool opened as a file.
            return toolSigning(title).map { .init(.aiChat, tool: $0) } ?? .init(.other)
        }
        let known = SafePasteTargetDirectory.sites.first { address.isPart(of: $0.site) }
        let site = known?.entry
        let tool = site?.tool ?? toolSigning(title) ?? address.localTool
        let isAI =
            site.map { $0.targetClass == .aiChat }
            ?? (tool != nil || address.isSearchWithAI || address.looksLikeAI)
        if site?.targetClass == .login || address.isLogin(onAISite: isAI ? known?.site ?? "" : nil)
        {
            return .init(.login, tool: site?.tool)
        }
        if isAI { return .init(.aiChat, tool: tool) }
        if let site { return .init(site.targetClass, tool: site.tool) }
        return .init(address.isWebEditor ? .editor : .other)
    }

    /// The self-hosted tool that signs the title: `Rename a branch | Open WebUI`. A page about the
    /// tool has the name in the middle, or its own name behind it.
    private static func toolSigning(_ title: String?, names: [String: String] = [:]) -> String? {
        guard var title else { return nil }
        // The name of the browser and what it adds, such as that of a profile.
        for browser in [" - Google Chrome", " - Microsoft Edge", " — Mozilla Firefox", " - Brave"] {
            if let range = title.range(of: browser, options: .backwards) {
                title = String(title[..<range.lowerBound])
            }
        }
        var last = title[...]
        for separator in [" | ", " - ", " – ", " — ", " · ", " • "] {
            if let range = last.range(of: separator, options: .backwards) {
                last = last[range.upperBound...]
            }
        }
        let name = last.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return SafePasteTargetDirectory.titleNames[name] ?? names[name]
    }

    // MARK: - Agents

    private static func shellRuns(_ processes: [String]?) -> Bool {
        (processes ?? []).contains {
            SafePasteTargetDirectory.shells.contains(
                programName($0.split(separator: " ").first ?? ""))
        }
    }

    private var agent: Classification? {
        (processes ?? []).lazy.compactMap(Self.agent(in:)).first.map { .init(.aiChat, tool: $0) }
    }

    /// Claude Code and others write themselves into the title: `✳ Claude Code`, `~ — claude — 80×24`.
    private var agentInTitle: Classification? {
        guard let title else { return nil }
        if title.hasPrefix("✳") { return .init(.aiChat, tool: "Claude Code") }
        for word in title.lowercased().split(whereSeparator: \.isWhitespace) {
            let word = word.trimmingCharacters(in: CharacterSet(charactersIn: ":,()[]*\"'"))
            if SafePasteTargetDirectory.titleAgents.contains(word) {
                return .init(.aiChat, tool: SafePasteTargetDirectory.agents[word])
            }
        }
        return nil
    }

    /// The agent a process is, from its name or its whole command line.
    static func agent(in process: String) -> String? {
        let line = process.replacingOccurrences(of: "\\", with: "/").lowercased()
        let agents = SafePasteTargetDirectory.agents
        let words = line.split(whereSeparator: \.isWhitespace)
        guard let first = words.first else { return nil }
        let program = programName(first)
        if let agent = agents[program] { return agent }
        // Claude Code is installed under its version number, and that is the name it runs under.
        let version = first.split(separator: "/").last ?? first
        if words.count == 1, version.split(separator: ".").count == 3,
            version.allSatisfy({ $0 == "." || $0.isASCII && $0.isNumber })
        {
            return "Claude Code"
        }
        // The program and what it runs, but not every file it is given: `vim /src/aider/x.py`.
        let isInterpreter = SafePasteTargetDirectory.interpreters.contains(
            String(program.prefix { $0 != "." }))
        let isWrapper = SafePasteTargetDirectory.wrappers.contains(program)
        let path = isInterpreter || isWrapper ? line : String(first)
        if let found = SafePasteTargetDirectory.agentPaths.first(where: { path.contains($0.0) }) {
            return found.1
        }
        if program == "gh", words.dropFirst().first == "copilot" { return agents["copilot"] }
        // A folder with a space in its name.
        if line.first == "/" || line.dropFirst().hasPrefix(":/"),
            let agent = agents[programName(line[...])]
        {
            return agent
        }
        if isWrapper {
            return words.dropFirst().lazy.filter { !$0.hasPrefix("-") }
                .compactMap { agents[programName($0)] }.first
        }
        guard isInterpreter else { return nil }
        var isModule = false
        for word in words.dropFirst() {
            if isModule { return agents[String(word.prefix { $0 != "." })] }
            if word == "-m" {
                isModule = true
            } else if !word.hasPrefix("-"), !word.allSatisfy(\.isNumber) {
                return agents[programName(word)]
            }
        }
        return nil
    }

    /// The last part of a path, without quotes and the endings programs and scripts have. A login
    /// shell is called `-zsh`.
    static func programName(_ word: Substring) -> String {
        var name = String(word.split(separator: "/").last ?? word)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'`();"))
        while name.hasPrefix("-") { name.removeFirst() }
        for suffix in [".exe", ".cmd", ".bat", ".ps1", ".js", ".mjs", ".cjs", ".py", ".sh"]
        where name.count > suffix.count && name.hasSuffix(suffix) {
            name.removeLast(suffix.count)
            break
        }
        return name
    }
}

import Foundation
import Testing

@testable import ClipKnotCore

/// The app in front as a test sets it.
final class FakeFront: @unchecked Sendable {
    struct State {
        var front: SafePasteTargetSource.App? = .init(bundleID: "com.apple.TextEdit", processID: 1)
        var focused: SafePasteTargetSource.App?
        var title: String?
        var url: String?
        var processes: [String] = []
        var addressReads = 0
    }

    private let lock = NSLock()
    private var state = State()

    func set(_ change: (inout State) -> Void) { lock.withLock { change(&state) } }
    var addressReads: Int { lock.withLock { state.addressReads } }

    func show(_ bundleID: String, processID: Int32, processes: [String] = []) {
        set {
            $0.front = .init(bundleID: bundleID, processID: processID)
            $0.processes = processes
        }
    }
    func showEditor() { show("com.apple.TextEdit", processID: 1) }
    func showChat() { show("com.openai.chat", processID: 2) }
    func showOther() { show("com.apple.finder", processID: 3) }
    func showTerminal(_ processes: [String] = ["-zsh"]) {
        show("com.apple.Terminal", processID: 4, processes: processes)
    }

    var source: SafePasteTargetSource {
        SafePasteTargetSource(
            frontmostApp: { [self] in lock.withLock { state.front } },
            focusedApp: { [self] in lock.withLock { state.focused } },
            windowTitle: { [self] _ in lock.withLock { state.title } },
            browserAddress: { [self] _ in
                lock.withLock {
                    state.addressReads += 1
                    return state.url
                }
            },
            processes: { [self] _ in lock.withLock { state.processes } })
    }
}

@Suite struct SafePasteTargetReaderTests {
    private let front = FakeFront()
    private let clock = ManualClock()

    private func reader(_ rules: SafePasteRules = SafePasteRules()) -> SafePasteTargetReader {
        SafePasteTargetReader(
            source: front.source, classify: { rules.rule(for: $0) },
            now: { [clock] in clock.time })
    }

    @Test func aBrowserTabCountsByItsAddress() {
        front.show("com.google.Chrome", processID: 7)
        front.set {
            $0.title = "News"
            $0.url = "https://www.example.org/news"
        }
        let reader = reader()
        #expect(!reader.current(forPaste: true).protectsClips)
        // The tab changes under the same window: the title tells.
        front.set {
            $0.title = "ChatGPT"
            $0.url = "https://chatgpt.com/c/1"
        }
        #expect(reader.current(forPaste: true).isAIChat)
        #expect(reader.current(forPaste: true).host == "chatgpt.com")
    }

    @Test func aTabThatCannotBeReadIsProtected() {
        front.show("com.google.Chrome", processID: 7)
        #expect(reader().current(forPaste: true).isAIChat)
    }

    @Test func theAddressIsNotAskedForAtEveryLook() {
        front.show("com.google.Chrome", processID: 7)
        front.set {
            $0.title = "News"
            $0.url = "https://www.example.org/"
        }
        let reader = reader()
        for _ in 0..<5 {
            _ = reader.current(forPaste: false)
            clock.advance(0.25)
        }
        #expect(front.addressReads == 1)
        // A paste wants to know it better.
        _ = reader.current(forPaste: true)
        #expect(front.addressReads == 2)
        clock.advance(3)
        _ = reader.current(forPaste: false)
        #expect(front.addressReads == 3)
    }

    @Test func aPasteWithNothingInFrontIsProtected() {
        front.set { $0.front = nil }
        #expect(reader().current(forPaste: true).protectsClips)
    }

    @Test func aFloatingChatWindowCountsForAPaste() {
        front.showOther()
        front.set { $0.focused = .init(bundleID: "com.openai.chat", processID: 9) }
        #expect(reader().current(forPaste: true).isAIChat)
        #expect(!reader().current(forPaste: false).isAIChat)
    }

    @Test func aTerminalWithAnAgentIsAChat() {
        front.showTerminal()
        let reader = reader()
        #expect(reader.current(forPaste: true).kind == "terminal")
        front.showTerminal(["node /opt/homebrew/bin/claude --continue"])
        clock.advance(1)
        #expect(reader.current(forPaste: true).isAIChat)
    }
}

@Suite struct SafePasteRulesTests {
    private func rule(_ rules: SafePasteRules, _ app: String, _ processes: [String] = [])
        -> SafePasteTargetRule
    {
        rules.rule(for: SafePasteFacts(bundleID: app, processes: processes))
    }

    @Test func itIsOffUntilSomebodySwitchesItOn() {
        #expect(!SafePasteRules().isEnabled)
        #expect(SafePasteRules(isSwitchedOn: true).isEnabled)
        #expect(SafePasteRules(managed: .valid(SafePastePolicy(), warnings: [])).isEnabled)
        #expect(
            !SafePasteRules(
                managed: .valid(SafePastePolicy(), warnings: []), isSwitchedOn: false
            ).isEnabled)
    }

    @Test func theUserCanLoosenTerminalsAndEditorsButNoChat() {
        let choices = SafePasteControl.Choices(terminals: .withAITool, protectsEditors: false)
        let strict = SafePasteRules(isSwitchedOn: true)
        let loose = SafePasteRules(isSwitchedOn: true, choices: choices)
        #expect(rule(strict, "com.apple.Terminal", ["-zsh"]).protectsClips)
        #expect(!rule(loose, "com.apple.Terminal", ["-zsh"]).protectsClips)
        #expect(rule(loose, "com.apple.Terminal", ["claude"]).protectsClips)
        #expect(rule(strict, "com.apple.dt.Xcode").protectsClips)
        #expect(!rule(loose, "com.apple.dt.Xcode").protectsClips)
        #expect(rule(loose, "com.openai.chat").protectsClips)
        let cursor = rule(loose, "com.todesktop.230313mzl4w4u92")
        #expect(cursor.protectsClips && cursor.protectsAnswers)
    }

    @Test func aLockedPolicyIsNotLoosened() {
        var policy = SafePastePolicy()
        policy.locked = true
        policy.organisation = "Example GmbH"
        let rules = SafePasteRules(
            managed: .valid(policy, warnings: []), isSwitchedOn: false,
            choices: .init(terminals: .withAITool, protectsEditors: false))
        #expect(rules.isEnabled && rules.isLocked)
        #expect(rules.organisation == "Example GmbH")
        #expect(rule(rules, "com.apple.Terminal", ["-zsh"]).protectsClips)
        #expect(rule(rules, "com.apple.dt.Xcode").protectsClips)
    }

    @Test func aBrokenPolicyMeansTheStrictestRules() {
        let rules = SafePasteRules(managed: .broken(.unreadable), isSwitchedOn: false)
        #expect(rules.isEnabled && rules.isLocked)
        #expect(rules.original == .forbidden)
        #expect(rule(rules, "com.apple.Terminal", ["-zsh"]).protectsAnswers)
    }

    @Test func patternsAndAllowedValuesOfThePolicyReachTheForms() throws {
        let json = """
            {"version": 1, "patterns": [{"label": "CUSTOMER_ID", "pattern": "KD-[0-9]{8}"}],
             "allowedValues": ["\(ContentHashing.exactHash(Fixture.token))"]}
            """
        let policy = try SafePastePolicy.read(Data(json.utf8)).policy
        let forms = SafePasteRules(managed: .valid(policy, warnings: [])).forms()
        var vault = SafePasteVault()
        let clip = SafePasteClip(text: "KD-12345678 " + Fixture.token)
        let result = forms.protect(clip, isSecret: false, vault: &vault, now: Date())
        guard case .changed(let safe, let replaced, _) = result else {
            Issue.record("nothing was replaced")
            return
        }
        #expect(replaced == 1)
        #expect(safe.items.first?.text?.hasPrefix("CK_CUSTOMER_ID_1_") == true)
        #expect(safe.items.first?.text?.hasSuffix(Fixture.token) == true)
    }
}

@Suite struct ManagedSafePastePolicyTests {
    private let folder: URL
    private var file: URL { folder.appendingPathComponent("policy.json") }

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("safe-paste-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func write(_ text: String, mode: Int = 0o644) throws {
        try Data(text.utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
    }

    private func load(owner: UInt32 = getuid()) -> ManagedSafePastePolicy {
        .load(from: file, owner: owner)
    }

    @Test func withoutAFileThereIsNoPolicy() {
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(load() == .absent)
        #expect(ManagedSafePastePolicy.stamp(of: file) == nil)
    }

    @Test func aFileOfTheOwnerCounts() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try write(#"{"version": 1, "locked": true, "lockd": true}"#)
        #expect(load().policy?.locked == true)
        #expect(load().warnings.count == 1)
        let stamp = ManagedSafePastePolicy.stamp(of: file)
        try write(#"{"version": 1}"#)
        #expect(ManagedSafePastePolicy.stamp(of: file) != stamp)
    }

    @Test func aFileOthersCouldHaveWrittenIsNotTrusted() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let loose = #"{"version": 1, "enabled": false}"#
        try write(loose, mode: 0o664)
        #expect(load() == .broken(.notProtected))
        try write(loose, mode: 0o646)
        #expect(load() == .broken(.notProtected))
        try write(loose)
        #expect(load(owner: getuid() + 1) == .broken(.notProtected))
        #expect(load(owner: getuid() + 1).policy == .strict)
        let link = folder.appendingPathComponent("link.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        #expect(
            ManagedSafePastePolicy.load(from: link, owner: getuid()) == .broken(.notProtected))
    }

    @Test func aFileThatIsWrongNamesTheField() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try write(#"{"version": 1, "locked": "yes"}"#)
        guard case .broken(.invalid(let message)) = load() else {
            Issue.record("the file was accepted")
            return
        }
        #expect(message.contains("locked"))
    }
}

@Suite struct TerminalProgramsTests {
    private func process(
        _ id: Int32, parent: Int32, _ name: String, front: Bool, terminal: Bool = true
    ) -> TerminalProcess {
        TerminalProcess(
            id: id, parent: parent, group: id, foregroundGroup: front ? id : 999,
            hasTerminal: terminal, name: name)
    }

    @Test func onlyTheForegroundOfTheTerminalsOfTheAppCounts() {
        let processes = [
            process(10, parent: 1, "Terminal", front: false, terminal: false),
            process(11, parent: 10, "login", front: false),
            process(12, parent: 11, "zsh", front: false),
            process(13, parent: 12, "claude", front: true),
            process(14, parent: 12, "vim", front: false),
            process(20, parent: 1, "iTerm2", front: false, terminal: false),
            process(21, parent: 20, "aider", front: true),
        ]
        #expect(TerminalPrograms.foreground(of: 10, in: processes).map(\.name) == ["claude"])
        #expect(TerminalPrograms.foreground(of: 20, in: processes).map(\.name) == ["aider"])
    }

    @Test func aMultiplexerGivesTheProgramsOfItsServer() {
        let processes = [
            process(10, parent: 1, "Terminal", front: false, terminal: false),
            process(11, parent: 10, "tmux: client", front: true),
            process(30, parent: 1, "tmux: server", front: false, terminal: false),
            process(31, parent: 30, "codex", front: true),
            process(40, parent: 1, "gemini", front: true),
        ]
        #expect(
            TerminalPrograms.foreground(of: 10, in: processes).map(\.name)
                == ["tmux: client", "codex"])
    }

    @Test func theArgumentsAreReadAndTheEnvironmentIsNot() {
        var bytes: [UInt8] = [2, 0, 0, 0]
        bytes += Array("/usr/bin/node".utf8) + [0, 0, 0]
        bytes += Array("node".utf8) + [0] + Array("/opt/claude".utf8) + [0]
        bytes += Array("API_KEY=secret".utf8) + [0]
        #expect(TerminalPrograms.arguments(in: bytes[...]) == "node /opt/claude")
        #expect(TerminalPrograms.arguments(in: [1, 0]) == nil)
        #expect(TerminalPrograms.arguments(in: [9, 0, 0, 0, 65][...]) == nil)
    }
}

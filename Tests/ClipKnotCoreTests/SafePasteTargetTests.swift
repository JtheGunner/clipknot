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

    private func reader() -> SafePasteTargetReader {
        SafePasteTargetReader(
            source: front.source, classify: SafePasteTargetRule.init,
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

@Suite struct SafePasteTargetRuleTests {
    private func rule(_ app: String, _ processes: [String] = []) -> SafePasteTargetRule {
        SafePasteTargetRule(SafePasteFacts(bundleID: app, processes: processes))
    }

    @Test func chatsTerminalsAndEditorsAreProtectedAndNothingElse() {
        #expect(rule("com.openai.chat").protectsClips)
        #expect(rule("com.apple.Terminal", ["-zsh"]).protectsClips)
        #expect(rule("com.apple.dt.Xcode").protectsClips)
        #expect(!rule("com.apple.finder").protectsClips)
        #expect(!rule("com.apple.TextEdit").protectsAnswers)
        #expect(!rule("com.apple.TextEdit").protectsClips)
    }

    @Test func anAnswerKeepsItsPlaceholdersOnlyWhereAnAIReads() {
        #expect(rule("com.openai.chat").protectsAnswers)
        #expect(rule("com.apple.Terminal", ["claude"]).protectsAnswers)
        #expect(!rule("com.apple.Terminal", ["-zsh"]).protectsAnswers)
        #expect(!rule("com.apple.dt.Xcode").protectsAnswers)
        #expect(rule("com.todesktop.230313mzl4w4u92").protectsAnswers, "Cursor")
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

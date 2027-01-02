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
        /// What Accessibility says, from the inside out.
        var pages: [String] = []
        var isAllowed = true
        var processes: [String] = []
        var addressReads = 0
        var isInTextWindow: Bool? = false
        var isInAddressBar = false
        /// How often nothing is known yet.
        var silentLooks = 0
        var pauses = 0
    }

    private let lock = NSLock()
    private var state = State()

    private func isSilent() -> Bool {
        guard state.silentLooks > 0 else { return false }
        state.silentLooks -= 1
        return true
    }

    func set(_ change: (inout State) -> Void) { lock.withLock { change(&state) } }
    var pauses: Int { lock.withLock { state.pauses } }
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
            isAllowed: { [self] in lock.withLock { state.isAllowed } },
            frontmostApp: { [self] in lock.withLock { state.front } },
            focusedApp: { [self] in lock.withLock { state.focused } },
            windowTitle: { [self] _ in lock.withLock { state.title } },
            pageAddresses: { [self] _ in lock.withLock { state.pages } },
            browserAddress: { [self] _ in
                lock.withLock {
                    state.addressReads += 1
                    return isSilent() ? nil : state.url
                }
            },
            processes: { [self] _ in lock.withLock { state.processes } },
            isInTextWindow: { [self] _ in lock.withLock { isSilent() ? nil : state.isInTextWindow }
            },
            isInAddressBar: { [self] _ in lock.withLock { state.isInAddressBar } })
    }
}

@Suite struct SafePasteTargetReaderTests {
    private let front = FakeFront()
    private let clock = ManualClock()

    private func reader() -> SafePasteTargetReader {
        SafePasteTargetReader(
            source: front.source, classify: SafePasteTargetRule.init,
            now: { [clock] in clock.time }, pause: { [front] in front.set { $0.pauses += 1 } })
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

    /// Such a page has a terminal or a chat that cannot be told from a file.
    @Test(arguments: ["https://vscode.dev/", "https://colab.research.google.com/drive/1"])
    func anOnlineCodeEditorIsProtected(url: String) {
        front.show("com.google.Chrome", processID: 7)
        front.set {
            $0.title = "notes"
            $0.url = url
        }
        #expect(reader().current(forPaste: true).protectsClips)
    }

    @Test func aTabThatCannotBeReadGetsTheOriginal() {
        front.show("com.google.Chrome", processID: 7)
        #expect(!reader().current(forPaste: true).protectsClips)
        front.set { $0.title = "Deploy script - Claude" }
        #expect(reader().current(forPaste: true).isAIChat)
    }

    @Test func accessibilityTellsThePageOfAnyBrowser() {
        front.show("org.mozilla.firefox", processID: 7)
        front.set { $0.pages = ["https://mail.google.com/mail/u/0/"] }
        #expect(!reader().current(forPaste: true).protectsClips)
        front.set { $0.pages = ["https://claude.ai/new"] }
        #expect(reader().current(forPaste: true).isAIChat)
        #expect(front.addressReads == 0, "The browser itself is not asked then")
    }

    /// A frame in a chat, and the panel of a chat next to a page.
    @Test func aChatAroundThePageCounts() {
        front.show("com.google.Chrome", processID: 7)
        for pages in [
            ["https://frame.example.com/", "https://chatgpt.com/"],
            ["https://gemini.google.com/app", "chrome://glic/"],
        ] {
            front.set { $0.pages = pages }
            #expect(reader().current(forPaste: true).isAIChat)
        }
    }

    @Test func withoutThePermissionEveryPlaceGetsTheOriginal() {
        front.set {
            $0.isAllowed = false
            $0.front = nil
        }
        let reader = reader()
        #expect(reader.current(forPaste: true) == .other)
        front.showChat()
        #expect(reader.current(forPaste: true) == .other)
        front.showTerminal()
        #expect(reader.current(forPaste: false) == .other)
        front.set { $0.isAllowed = true }
        #expect(reader.current(forPaste: false).protectsClips)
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

    /// Nothing but the place of the keyboard changes, and no time passes.
    @Test func theTerminalOfAnEditorIsToldFromItsTextWindowAtOnce() {
        front.show("com.microsoft.VSCode", processID: 8, processes: ["claude"])
        front.set { $0.isInTextWindow = true }
        let reader = reader()
        for forPaste in [true, false] {
            front.set { $0.isInTextWindow = true }
            #expect(!reader.current(forPaste: forPaste).protectsClips)
            #expect(!reader.current(forPaste: forPaste).protectsAnswers)
            front.set { $0.isInTextWindow = false }
            #expect(reader.current(forPaste: forPaste).isAIChat)
        }
    }

    /// PhpStorm says nothing for a moment after it came to the front, and never in its terminal.
    @Test func anEditorGetsAMomentToAnswerAfterTheChange() {
        front.show("com.jetbrains.PhpStorm", processID: 8)
        front.set {
            $0.isInTextWindow = true
            $0.silentLooks = 4
        }
        let reader = reader()
        #expect(!reader.current(forPaste: false).protectsClips)
        #expect(front.pauses == 4)
        front.set { $0.isInTextWindow = nil }
        #expect(reader.current(forPaste: false).protectsClips, "Its terminal is no change of app")
        #expect(front.pauses == 4)
    }

    @Test func anEditorThatStaysSilentIsProtected() {
        front.show("com.jetbrains.PhpStorm", processID: 8)
        front.set { $0.isInTextWindow = nil }
        #expect(reader().current(forPaste: true).protectsClips)
        #expect(front.pauses == SafePasteTargetReader.triesAfterChange)
    }

    @Test func aBrowserGetsAMomentToAnswerAfterTheChange() {
        front.show("com.google.Chrome", processID: 7)
        front.set {
            $0.url = "https://www.example.org/"
            $0.silentLooks = 2
        }
        #expect(!reader().current(forPaste: false).protectsClips)
    }

    @Test func theAddressBarAboveAChatGetsTheOriginal() {
        front.show("com.google.Chrome", processID: 7)
        front.set {
            $0.title = "ChatGPT"
            $0.url = "https://chatgpt.com/c/1"
        }
        let reader = reader()
        #expect(reader.current(forPaste: true).isAIChat)
        front.set { $0.isInAddressBar = true }
        #expect(!reader.current(forPaste: true).protectsClips)
        #expect(!reader.current(forPaste: false).protectsAnswers)
        front.set { $0.isInAddressBar = false }
        #expect(reader.current(forPaste: false).isAIChat)
        // Its address bar is a chat.
        front.show("com.openai.atlas", processID: 9)
        front.set { $0.isInAddressBar = true }
        #expect(reader.current(forPaste: true).isAIChat)
    }

    @Test func aTerminalHasNoTextWindow() {
        front.showTerminal()
        front.set { $0.isInTextWindow = true }
        #expect(reader().current(forPaste: true).protectsClips)
    }
}

/// The paths are what VS Code and PhpStorm said on a Mac, up to the fourth element.
@Suite struct SafePasteEditorFocusTests {
    private typealias Element = SafePasteEditorFocus.Element

    private let file = [
        Element(role: "AXTextArea", label: "main.ts, Editor", classes: ["native-edit-context"]),
        Element(role: "AXGroup", classes: ["overflow-guard"]),
        Element(role: "AXGroup", classes: ["monaco-editor", "vs-dark", "focused"]),
        Element(role: "AXGroup", classes: ["editor-instance"]),
    ]
    private let phpStormFile = [
        Element(role: "AXTextArea", label: "Editor for index.php"),
        Element(role: "AXScrollArea"), Element(role: "AXRadioButton"),
        Element(role: "AXTabGroup"),
    ]

    @Test func aFileIsTheTextWindow() {
        #expect(SafePasteEditorFocus.isTextWindow(file))
        #expect(SafePasteEditorFocus.isTextWindow(phpStormFile))
    }

    @Test func aTerminalIsNot() {
        #expect(
            !SafePasteEditorFocus.isTextWindow([
                Element(
                    role: "AXTextField", label: "Terminal 1", classes: ["xterm-helper-textarea"]),
                Element(role: "AXGroup", classes: ["xterm-helpers"]),
                Element(role: "AXGroup", classes: ["xterm-screen"]),
                Element(role: "AXGroup", classes: ["terminal", "xterm", "focus"]),
            ]))
        var terminal = phpStormFile
        terminal[0].label = "Terminal Editor"
        #expect(!SafePasteEditorFocus.isTextWindow(terminal))
        // The one of PhpStorm answers with an error.
        #expect(!SafePasteEditorFocus.isTextWindow([]))
    }

    /// A chat has the text field of a file, but sits in something else.
    @Test func aChatIsNot() {
        var chat = file
        chat[3].classes = ["chat-editor-container"]
        #expect(!SafePasteEditorFocus.isTextWindow(chat))
        var prompt = file
        prompt[0].classes = ["aislash-editor-input"]
        #expect(!SafePasteEditorFocus.isTextWindow(prompt))
        var panel = phpStormFile
        panel[2].role = "AXGroup"
        #expect(!SafePasteEditorFocus.isTextWindow(panel))
    }

    @Test func theAddressBarIsAFieldInTheToolbarOfTheWindow() {
        func isAddressBar(_ roles: String...) -> Bool {
            SafePasteEditorFocus.isAddressBar(roles.map { Element(role: $0) })
        }
        #expect(isAddressBar("AXTextField", "AXGroup", "AXToolbar", "AXGroup", "AXWindow"))
        #expect(!isAddressBar("AXTextField", "AXGroup", "AXGroup", "AXWindow"))
        #expect(!isAddressBar("AXTextArea", "AXGroup", "AXToolbar", "AXWindow"))
        // A toolbar that a page made up.
        #expect(!isAddressBar("AXTextField", "AXToolbar", "AXWebArea"))
        #expect(!isAddressBar("AXTextField", "AXToolbar", "AXGroup"), "Not followed to the end")
        #expect(!isAddressBar())
    }

    @Test func aPathThatEndsEarlyIsNot() {
        for count in 0..<4 {
            #expect(!SafePasteEditorFocus.isTextWindow(Array(file.prefix(count))))
        }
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

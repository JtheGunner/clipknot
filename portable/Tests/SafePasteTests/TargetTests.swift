import Foundation
import Testing

@testable import ClipKnotCore

@Suite struct SafePasteTargetTests {
    private func page(_ url: String?, title: String? = nil, app: String? = "com.google.Chrome")
        -> SafePasteTargetClass
    {
        SafePasteTarget(app: app, url: url, title: title).classified().targetClass
    }

    private func terminal(_ processes: [String]?, title: String? = nil) -> SafePasteTargetClass {
        SafePasteTarget(app: "com.apple.Terminal", title: title, processes: processes)
            .classified().targetClass
    }

    @Test(arguments: [
        "https://chatgpt.com/c/1", "claude.ai/new", "HTTPS://CLAUDE.AI./new",
        "https://claude.ai:443/",
        "https://user:pw@claude.ai/x", "https://www.perplexity.ai/search",
        "https://x.com/i/grok?x=1",
        "https://github.com/copilot/c/1", "https://huggingface.co/chat/",
        "https://www.google.com/search?q=x&udm=50", "https://www.google.co.uk/search?udm=50&q=x",
        "https://m365.cloud.microsoft/chat", "https://www.office.com/chat",
        "https://ai.acme-corp.com/", "https://ai.acme.com/", "https://team-gpt.acme.com/",
        "http://llm.local/", "https://something.ai/chat/12", "http://localhost:11434/",
        "https://app.devin.ai/sessions/12", "https://jules.google.com/session/12",
        "https://replit.com/@someone/login", "https://chatgpt.com/g/login",
        "view-source:https://claude.ai/", "blob:https://claude.ai/1b2c", "https://claude%2eai/new",
        "https://ｃｌａｕｄｅ.ai/", "https://claude。ai/", "https://github.com/./x/../copilot",
        "https://github.com/%63opilot", "https:\\\\claude.ai\\new",
    ])
    func protectsAITools(_ url: String) {
        #expect(page(url) == .aiChat)
    }

    @Test(arguments: [
        "https://claude.ai.evil.com/", "https://notclaude.ai/", "https://claude.ai@evil.com/",
        "https://evil.com/claude.ai", "https://evil.com/?u=https://chatgpt.com/",
        "https://evil.com/#https://claude.ai/", "https://x.com/i/bookmarks", "https://x.com/grok",
        "https://github.com/copilot-extensions/x", "https://openai.com/pricing",
        "https://chat.google.com/room/1", "https://www.google.com/search?q=udm=50",
        "https://huggingface.co/bert", "https://scale.ai/about", "https://maintain.example.com/",
        "chrome://settings/", "https://dai.example.com/", "http://localhost:3000/",
        "https://www.bing.com/search?q=chat",
    ])
    func leavesOtherPagesAlone(_ url: String) {
        #expect(page(url) == .other)
    }

    @Test(arguments: [
        "https://accounts.google.com/v3/signin", "https://github.com/login",
        "https://gitlab.acme.com/users/sign_in", "https://claude.ai/login",
        "https://chatgpt.com/auth/login", "https://auth.openai.com/log-in",
        "https://huggingface.co/chat/login", "https://chat.acme.com/auth?redirect=/",
        "https://acme.okta.com/", "https://1234.signin.aws.amazon.com/console",
        "https://login.microsoftonline.com/common/oauth2/v2.0/authorize",
        "https://app.example.com/#/login", "https://my.1password.com/vaults",
        "https://sso.acme.com/",
        "https://example.com/wp-login.php",
    ])
    func recognisesLogins(_ url: String) {
        #expect(page(url) == .login)
    }

    @Test(arguments: [
        "https://mail.google.com/mail/u/0/#inbox?compose=new", "https://outlook.office.com/mail/",
        "https://mail.proton.me/u/0/inbox", "https://acme.slack.com/archives/C1",
        "https://chat.google.com/room/1", "https://chat.acme.com/", "https://web.whatsapp.com/",
        "https://teams.microsoft.com/v2/", "https://acme.atlassian.net/browse/A-1",
        "https://github.com/acme/api/issues/new", "http://localhost:8080/",
    ])
    func givesAnyOtherPageTheOriginal(_ url: String) {
        #expect(!page(url).isProtectedPage, "\(page(url))")
    }

    @Test func leavesATabThatCannotBeReadToItsTitle() {
        #expect(page(nil, title: "Inbox (3) - Gmail") == .other)
        #expect(page(nil) == .other)
        #expect(page("") == .other)
        #expect(page(nil, app: "com.google.Chrome.app.fmgjjmmmlfnkbppncabfkddbjimcfncm") == .other)
        #expect(page(nil, title: "Deploy script - Claude") == .aiChat)
        #expect(page(nil, title: "ChatGPT — Mozilla Firefox") == .aiChat)
        #expect(page(nil, title: "Gemini - Google Chrome - Jane") == .aiChat)
        #expect(page(nil, title: "Claude Monet - Wikipedia") == .other)
        #expect(page("https://example.com/", title: "Claude") == .other)
        // A new tab of such a browser is a chat.
        #expect(page(nil, app: "com.openai.atlas") == .aiChat)
        #expect(SafePasteTarget().classified().targetClass == .aiChat)
    }

    @Test func readsTheTitleOfSelfHostedToolsOnly() {
        #expect(page("https://tools.acme.com/", title: "Rename a branch | Open WebUI") == .aiChat)
        #expect(page("http://localhost:3000/", title: "LibreChat - Google Chrome") == .aiChat)
        #expect(
            page("https://en.wikipedia.org/wiki/ChatGPT", title: "ChatGPT - Wikipedia") == .other)
        #expect(
            page("https://blog.example.com/x", title: "How to host Open WebUI | Blog") == .other)
    }

    @Test(arguments: [
        "claude", "-claude", "/opt/homebrew/bin/codex", "node /usr/local/bin/claude --resume",
        "node --max-old-space-size=4096 /usr/lib/node_modules/@anthropic-ai/claude-code/cli.js",
        "/Users/x/.local/share/claude/versions/2.1.3", "2.1.3", "python3.12 -m aider",
        "/usr/bin/python3 /home/x/.local/bin/aider --model x", "npx -y @openai/codex",
        "sudo -u dev claude", "ssh -t host claude", "bash -c \"claude --continue\"",
        "C:\\Users\\Jane Doe\\bin\\claude.exe", "\"claude.cmd\"", "gh copilot suggest",
        "ollama run llama3", "cursor-agent", "uvx --from aider-chat aider",
        "/Users/Jane Doe/.local/bin/claude", "docker exec -it box opencode", "q chat", "goose",
    ])
    func seesAnAgentInATerminal(_ process: String) {
        #expect(terminal(["-zsh", process]) == .aiChat)
    }

    @Test(arguments: [
        "vim claude.md", "less /src/aider/README", "git log gemini", "node server.js",
        "python3 manage.py runserver", "ssh -q web-2", "claude-notes", "grep -r codex .",
        "tmux", "sudo apt install jq", "node", "python3 -m http.server", "cat /src/claude-code/x",
    ])
    func takesOtherProgramsForWhatTheyAre(_ process: String) {
        #expect(terminal(["-zsh", process]) == .terminal)
    }

    @Test(arguments: [
        "org.electerm.electerm", "org.contourterminal.Contour", "com.emtec.zoc8",
        "org.the-meiers.coolterm", "org.xquartz.X11",
    ])
    func knowsLessCommonTerminals(_ app: String) {
        #expect(SafePasteTarget(app: app, title: "x").classified().targetClass == .terminal)
    }

    @Test func readsTheTitleOfATerminal() {
        #expect(terminal(nil, title: "✳ Fix the build") == .aiChat)
        #expect(terminal([], title: "api — claude — 80×24") == .aiChat)
        #expect(terminal(nil, title: "~/src/claude — zsh") == .terminal)
        #expect(terminal(nil, title: "deploy — -zsh — 80×24") == .terminal)
    }

    @Test func knowsAppsByEitherName() {
        func app(_ name: String, title: String? = nil, processes: [String]? = nil)
            -> SafePasteTargetClass
        {
            SafePasteTarget(app: name, title: title, processes: processes).classified().targetClass
        }
        #expect(app("com.openai.chat") == .aiChat)
        #expect(app("C:\\Program Files\\ChatGPT\\ChatGPT.exe") == .aiChat)
        #expect(app("com.todesktop.230313mzl4w4u92") == .editor)
        #expect(app("Cursor.exe", processes: ["claude"]) == .aiChat)
        #expect(app("dev.zed.Zed") == .editor)
        #expect(app("com.microsoft.VSCode") == .editor)
        #expect(app("com.apple.TextEdit", title: "Untitled") == .other)
        #expect(app("Code.exe", processes: ["claude"]) == .aiChat)
        #expect(app("WindowsTerminal.exe") == .terminal)
        #expect(app("1Password.exe", processes: ["claude"]) == .login)
        #expect(app("com.acme.chatgpt-wrapper") == .aiChat)
        #expect(app("ai.unknown.thing") == .aiChat)
        #expect(app("com.acme.shell", processes: ["-zsh"]) == .terminal)
        #expect(app("ApplicationFrameHost.exe", title: "ChatGPT") == .aiChat)
        #expect(app("com.macpaw.site.Gemini2") == .other)
        #expect(app("com.example.app") == .other)
        #expect(app("com.apple.mail", title: "Claude") == .other)
    }

    /// Clips and answers arrive as they are in a file; next to it they do not.
    @Test func theTextWindowOfAnEditorGetsTheOriginal() {
        func decision(_ app: String, _ isInTextWindow: Bool?) -> SafePasteDecision {
            SafePasteTarget(app: app, processes: ["claude"], isInTextWindow: isInTextWindow)
                .decision()
        }
        for app in ["com.microsoft.VSCode", "com.jetbrains.PhpStorm", "com.google.android.studio"] {
            #expect(!decision(app, true).protectsClips)
            #expect(!decision(app, true).protectsAnswers)
            #expect(decision(app, false).protectsClips)
            #expect(decision(app, nil).protectsClips)
        }
        #expect(!decision("com.todesktop.230313mzl4w4u92", true).protectsClips, "Cursor")
        #expect(decision("com.openai.chat", true).protectsClips)
        #expect(!SafePasteTarget(app: "com.sublimetext.4").decision().protectsClips)
    }

    @Test func readsTheTitleOfAFile() {
        #expect(page("file:///srv/ui.html", title: "Rename a branch | Open WebUI") == .aiChat)
        #expect(page("file:///srv/report.html", title: "Report") == .other)
    }

    @Test func namesTheTool() {
        #expect(SafePasteTarget(url: "https://chatgpt.com/").classified().tool == "ChatGPT")
        #expect(
            SafePasteTarget(app: "com.apple.Terminal", processes: ["claude"]).classified().tool
                == "Claude Code")
        #expect(SafePasteTarget(app: "com.example.app").classified().tool == nil)
    }
}

extension SafePasteTargetClass {
    fileprivate var isProtectedPage: Bool { self == .aiChat || self == .terminal }
}

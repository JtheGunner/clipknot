import Foundation

/// The programs and web addresses `SafePasteTarget` knows by name. Public
/// knowledge that ages.
///
/// Names are compared in lower case and as a whole. Nothing here is a substring rule.
enum SafePasteTargetDirectory {
    struct Entry: Sendable {
        let targetClass: SafePasteTargetClass
        let tool: String
        /// An editor with a chat of its own.
        var hasAIPanel = false
        /// An editor without a terminal and without a chat.
        var isPlain = false
    }

    // MARK: - Apps

    /// By macOS bundle identifier and by the name of the executable, without `.exe`.
    static let apps: [String: Entry] = {
        var result: [String: Entry] = [:]
        func add(_ targetClass: SafePasteTargetClass, _ list: [(String, [String])]) {
            for (tool, names) in list {
                for name in names { result[name] = Entry(targetClass: targetClass, tool: tool) }
            }
        }
        add(.aiChat, aiApps)
        for (tool, names) in aiEditors {
            for name in names {
                result[name] = Entry(targetClass: .editor, tool: tool, hasAIPanel: true)
            }
        }
        add(.terminal, terminals)
        add(.editor, editors)
        for (tool, names) in plainEditors {
            for name in names {
                result[name] = Entry(targetClass: .editor, tool: tool, isPlain: true)
            }
        }
        add(.login, passwordManagers)
        return result
    }()

    private static let aiApps: [(String, [String])] = [
        ("ChatGPT", ["com.openai.chat", "chatgpt", "com.openai.chatgpt"]),
        ("Codex", ["com.openai.codex", "codex"]),
        ("Claude", ["com.anthropic.claudefordesktop", "com.anthropic.claude", "claude"]),
        (
            "Perplexity",
            ["ai.perplexity.mac", "ai.perplexity.macv3", "ai.perplexity.desktop", "perplexity"]
        ),
        (
            "Copilot",
            [
                "com.microsoft.copilot-mac", "com.microsoft.copilot", "com.microsoft.m365copilot",
                "copilot", "m365copilot", "microsoft.copilot", "mscopilot",
            ]
        ),
        ("Gemini", ["com.google.gemini", "com.google.geminimacos", "gemini"]),
        ("Grok", ["ai.x.grokapp", "ai.x.grok", "grok"]),
        ("DeepSeek", ["com.deepseek.chat", "deepseek"]),
        ("Le Chat", ["ai.mistral.chat", "le chat"]),
        ("Poe", ["com.quora.poe.electron", "com.quora.app.experts", "com.quora.poe", "poe"]),
        ("Kimi", ["com.moonshot.kimichat", "com.moonshot.kimi", "kimi"]),
        ("Doubao", ["com.bot.pc.doubao", "com.larus.nova", "doubao"]),
        ("Qwen", ["com.alibaba.qwen", "com.aliyun.tongyi", "qwen", "tongyi"]),
        ("Raycast", ["com.raycast.macos", "com.raycast-x.macos", "raycast"]),
        ("Msty", ["app.msty.app", "com.msty.app", "cloud.msty.studio", "msty", "mstystudio"]),
        ("LM Studio", ["ai.elementlabs.lmstudio", "lm studio", "lm-studio", "lmstudio"]),
        ("Jan", ["jan.ai.app", "ai.jan.app", "jan"]),
        ("Ollama", ["com.electron.ollama", "com.ollama.ollama", "ollama app", "ollama"]),
        (
            "Cherry Studio",
            [
                "com.kangfenmao.cherrystudio", "com.cherryai.cherrystudio", "cherry studio",
                "cherry-studio",
            ]
        ),
        (
            "AnythingLLM",
            ["com.anythingllm.app", "com.anythingllm", "anythingllm", "anythingllmdesktop"]
        ),
        ("GPT4All", ["io.gpt4all.gpt4all", "gpt4all", "chat"]),
        ("Open WebUI", ["com.openwebui.desktop", "open webui", "open-webui"]),
        ("LobeHub", ["com.lobehub.lobehub-desktop", "lobehub", "lobechat"]),
        ("Chatbox", ["xyz.chatboxapp.app", "xyz.chatboxapp.ce", "chatbox"]),
        (
            "BoltAI",
            ["co.podzim.boltgpt", "co.podzim.boltgpt-setapp", "com.boltai.boltai", "boltai"]
        ),
        ("TypingMind", ["com.typingmind.desktop", "com.typingmind", "typingmind"]),
        ("MindMac", ["app.mindmac.macos", "mindmac"]),
        ("MacGPT", ["com.jordibruin.macgpt"]),
        ("Enchanted", ["subj.enchanted", "com.aidendev.enchanted"]),
        ("NotebookLM", ["com.google.notebooklm", "notebooklm"]),
        ("Pieces", ["com.pieces.x", "com.pieces.pfd", "pieces"]),
        ("Monica", ["im.monica.app", "monica"]),
        ("Sider", ["ai.sider.app", "sider"]),
        ("Merlin", ["ai.getmerlin.app"]),
        ("Goose", ["com.block.goose", "goose"]),
        ("OpenCode", ["ai.opencode.desktop", "opencode"]),
        ("Conductor", ["com.conductor.app", "conductor"]),
        ("Cluely", ["com.cluely.app", "cluely"]),
        ("Witsy", ["com.nabocorp.witsy", "witsy"]),
        ("Factory", ["com.factory.app", "ai.factory.app", "factory"]),
    ]

    private static let aiEditors: [(String, [String])] = [
        ("Cursor", ["com.todesktop.230313mzl4w4u92", "com.cursor.cursor", "cursor"]),
        (
            "Windsurf",
            [
                "com.exafunction.windsurf", "com.exafunction.windsurf-next", "windsurf",
                "windsurf - next",
            ]
        ),
        (
            "Zed",
            [
                "dev.zed.zed", "dev.zed.zed-preview", "dev.zed.zed-nightly", "dev.zed.zed-dev",
                "zed", "zed-editor",
            ]
        ),
        ("Kiro", ["dev.kiro.desktop", "dev.kiro.app", "kiro"]),
        ("Trae", ["com.trae.app", "cn.trae.app", "com.trae.solo", "trae", "trae cn"]),
        ("Antigravity", ["com.google.antigravity", "antigravity"]),
        ("Void", ["com.voideditor.code", "com.voideditor.void"]),
        ("PearAI", ["com.pearai.pearai", "pearai"]),
        ("Melty", ["com.melty.app"]),
    ]

    private static let terminals: [(String, [String])] = [
        ("Terminal", ["com.apple.terminal"]),
        ("iTerm2", ["com.googlecode.iterm2", "com.googlecode.iterm2-beta", "iterm2"]),
        ("Ghostty", ["com.mitchellh.ghostty", "com.mitchellh.ghostty.debug", "ghostty"]),
        // A shell first; an agent that runs in it is seen among the processes.
        ("Warp", ["dev.warp.warp-stable", "dev.warp.warp-preview", "dev.warp.warp", "warp"]),
        ("kitty", ["net.kovidgoyal.kitty", "kitty"]),
        ("Alacritty", ["org.alacritty", "io.alacritty", "alacritty"]),
        ("WezTerm", ["com.github.wez.wezterm", "wezterm", "wezterm-gui"]),
        ("Hyper", ["co.zeit.hyper", "hyper"]),
        ("Tabby", ["org.tabby", "tabby"]),
        ("Rio", ["com.raphaelamorim.rio", "rio"]),
        ("Wave", ["dev.commandline.waveterm", "wave", "waveterm"]),
        ("Termius", ["com.termius-dmg.mac", "com.termius.mac", "termius"]),
        ("SecureCRT", ["com.vandyke.securecrt", "securecrt"]),
        ("Royal TSX", ["com.lemonmojo.royaltsx.app", "royalts"]),
        ("Prompt", ["com.panic.prompt.3", "com.panic.prompt"]),
        ("cmux", ["com.cmuxterm.app"]),
        ("electerm", ["org.electerm.electerm", "electerm"]),
        ("Contour", ["org.contourterminal.contour", "contour"]),
        ("ZOC", ["com.emtec.zoc7", "com.emtec.zoc8", "com.emtec.zoc9"]),
        ("CoolTerm", ["org.the-meiers.coolterm"]),
        // Its windows belong to other programs, most of the time to xterm.
        ("XQuartz", ["org.xquartz.x11", "org.macosforge.xquartz.x11"]),
        (
            "Windows Terminal",
            ["windowsterminal", "windowsterminalpreview", "wt", "openconsole", "conhost"]
        ),
        ("PowerShell", ["powershell", "pwsh", "powershell_ise"]),
        ("Command Prompt", ["cmd"]),
        ("mintty", ["mintty", "git-bash", "git-cmd"]),
        ("ConEmu", ["conemu", "conemu64", "conemuc", "conemuc64", "cmder"]),
        ("PuTTY", ["putty", "puttytel", "plink", "kitty_portable"]),
        ("MobaXterm", ["mobaxterm", "mobaxterm_personal"]),
        ("Xshell", ["xshell"]),
        ("WSL", ["wsl", "wslhost", "ubuntu", "debian", "bash"]),
        (
            "Terminal",
            [
                "gnome-terminal", "gnome-terminal-server", "org.gnome.terminal",
                "org.gnome.console",
                "org.gnome.ptyxis", "konsole", "org.kde.konsole", "xterm", "xfce4-terminal",
                "tilix",
                "terminator", "foot",
            ]
        ),
    ]

    /// They get the original as a whole.
    private static let plainEditors: [(String, [String])] = [
        ("Script Editor", ["com.apple.scripteditor2"]),
        (
            "Sublime Text",
            [
                "com.sublimetext.4", "com.sublimetext.3", "com.sublimetext.2", "sublime_text",
                "subl",
            ]
        ),
        ("TextMate", ["com.macromates.textmate", "com.macromates.textmate.preview"]),
        ("CotEditor", ["com.coteditor.coteditor"]),
    ]

    /// Editors with a terminal or a chat in them, or that may have one. TextEdit is no editor here.
    private static let editors: [(String, [String])] = [
        (
            "VS Code",
            [
                "com.microsoft.vscode", "com.microsoft.vscodeinsiders", "com.vscodium",
                "com.vscodium.codium", "com.visualstudio.code.oss", "code", "code - insiders",
                "code - oss", "vscodium", "codium",
            ]
        ),
        ("Xcode", ["com.apple.dt.xcode"]),
        ("Android Studio", ["com.google.android.studio", "studio64", "studio"]),
        (
            "IntelliJ IDEA",
            ["com.jetbrains.intellij", "com.jetbrains.intellij.ce", "idea64", "idea"]
        ),
        ("PyCharm", ["com.jetbrains.pycharm", "com.jetbrains.pycharm.ce", "pycharm64", "pycharm"]),
        ("WebStorm", ["com.jetbrains.webstorm", "webstorm64", "webstorm"]),
        ("PhpStorm", ["com.jetbrains.phpstorm", "phpstorm64", "phpstorm"]),
        ("GoLand", ["com.jetbrains.goland", "goland64", "goland"]),
        ("RubyMine", ["com.jetbrains.rubymine", "rubymine64", "rubymine"]),
        ("CLion", ["com.jetbrains.clion", "clion64", "clion"]),
        ("Rider", ["com.jetbrains.rider", "rider64", "rider"]),
        ("RustRover", ["com.jetbrains.rustrover", "rustrover64", "rustrover"]),
        ("DataGrip", ["com.jetbrains.datagrip", "datagrip64", "datagrip"]),
        ("DataSpell", ["com.jetbrains.dataspell", "dataspell64", "dataspell"]),
        ("AppCode", ["com.jetbrains.appcode"]),
        ("Fleet", ["fleet.app", "com.jetbrains.fleet", "fleet"]),
        ("Visual Studio", ["com.microsoft.visual-studio", "devenv"]),
        ("BBEdit", ["com.barebones.bbedit"]),
        ("Nova", ["com.panic.nova"]),
        ("CodeEdit", ["app.codeedit.codeedit"]),
        ("MacVim", ["org.vim.macvim", "gvim", "vim", "nvim-qt", "neovide", "com.neovide.neovide"]),
        ("VimR", ["com.qvacua.vimr"]),
        ("Emacs", ["org.gnu.emacs", "emacs", "runemacs"]),
        ("Eclipse", ["org.eclipse.platform.ide", "org.eclipse.sdk.ide", "eclipse"]),
        ("NetBeans", ["org.apache.netbeans", "netbeans64"]),
        ("Notepad", ["notepad"]),
        ("Notepad++", ["notepad++"]),
        ("UltraEdit", ["com.idmcomp.uex", "uedit64", "uedit32"]),
        ("RStudio", ["com.rstudio.desktop", "org.rstudio.rstudio", "rstudio"]),
        ("Positron", ["co.posit.positron", "positron"]),
        ("Spyder", ["org.spyder-ide.spyder", "spyder"]),
        ("JupyterLab", ["org.jupyter.jupyterlab-desktop", "jupyterlab"]),
        ("Lapce", ["io.lapce", "lapce"]),
        ("Lite XL", ["com.lite-xl", "lite-xl"]),
        ("Geany", ["org.geany.geany", "geany"]),
        ("Kate", ["org.kde.kate", "kate"]),
        ("gedit", ["org.gnome.gedit", "org.gnome.texteditor", "gedit"]),
        ("Atom", ["com.github.atom", "atom"]),
        ("Brackets", ["io.brackets.appshell", "brackets"]),
        ("Arduino IDE", ["cc.arduino.ide2", "arduino ide"]),
        ("DBeaver", ["org.jkiss.dbeaver.core.product", "dbeaver"]),
        ("Postman", ["com.postmanlabs.mac", "postman"]),
    ]

    private static let passwordManagers: [(String, [String])] = [
        (
            "1Password",
            [
                "com.1password.1password", "com.1password.1password-launcher",
                "com.agilebits.onepassword7", "com.agilebits.onepassword-osx", "1password",
            ]
        ),
        ("Passwords", ["com.apple.passwords"]),
        ("Keychain Access", ["com.apple.keychainaccess"]),
        // The macOS login and permission windows.
        (
            "macOS",
            [
                "com.apple.loginwindow", "com.apple.securityagent",
                "com.apple.localauthentication.uiagent", "com.apple.authkituiservice",
            ]
        ),
        ("Bitwarden", ["com.bitwarden.desktop", "bitwarden"]),
        ("KeePassXC", ["org.keepassxc.keepassxc", "keepassxc"]),
        (
            "KeePass",
            ["keepass", "keepass2", "com.keepassium.mac", "com.markmcguill.strongbox.mac"]
        ),
        ("MacPass", ["com.hicknhacksoftware.macpass"]),
        ("LastPass", ["com.lastpass.lastpassmacdesktop", "com.lastpass.lastpass", "lastpass"]),
        ("Dashlane", ["com.dashlane.dashlanephonefinal", "com.dashlane.dashlane", "dashlane"]),
        ("Enpass", ["in.sinew.enpass-desktop", "in.sinew.walletx", "enpass"]),
        (
            "Proton Pass",
            ["me.proton.pass.electron", "me.proton.pass.catalyst", "protonpass", "proton pass"]
        ),
        ("NordPass", ["com.nordpass.macos.app", "com.nordsec.nordpass", "nordpass"]),
        (
            "Keeper",
            [
                "com.callpod.keepermac.lite", "com.keepersecurity.passwordmanager",
                "keeperpasswordmanager",
            ]
        ),
        (
            "RoboForm",
            ["com.sibersystems.roboform", "com.siber.roboform", "roboform", "robotaskbaricon"]
        ),
        ("Secrets", ["com.outercorner.secrets", "com.outercorner.osx.secrets"]),
        ("Authy", ["com.authy.authy-mac", "authy desktop"]),
        ("Windows sign-in", ["credentialuibroker", "logonui", "consent", "credwiz"]),
    ]

    // MARK: - Browsers

    static let browsersWithChatInAddressBar: Set<String> = [
        "com.openai.atlas", "ai.perplexity.comet", "company.thebrowser.dia", "atlas", "comet",
        "dia",
    ]

    static let browsers: Set<String> = [
        "com.apple.safari", "com.apple.safaritechnologypreview", "com.google.chrome",
        "com.google.chrome.beta", "com.google.chrome.dev", "com.google.chrome.canary",
        "org.chromium.chromium", "org.chromium.thorium", "com.microsoft.edgemac",
        "com.microsoft.edgemac.beta", "com.microsoft.edgemac.dev", "com.microsoft.edgemac.canary",
        "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly",
        "org.mozilla.librewolf", "io.gitlab.librewolf-community", "net.waterfox.waterfox",
        "app.zen-browser.zen", "com.brave.browser", "com.brave.browser.beta",
        "com.brave.browser.nightly", "company.thebrowser.browser", "company.thebrowser.dia",
        "com.openai.atlas", "ai.perplexity.comet", "com.operasoftware.opera",
        "com.operasoftware.operagx", "com.operasoftware.operaair", "com.operasoftware.operaneon",
        "com.vivaldi.vivaldi", "com.duckduckgo.macos.browser", "com.kagi.kagimacos",
        "org.torproject.torbrowser", "org.mullvad.mullvadbrowser",
        "ru.yandex.desktop.yandex-browser",
        "com.sigmaos.sigmaos.macos", "io.wavebox.wavebox", "com.pushplaylabs.sidekick",
        "company.thebrowser.arc", "net.imput.helium", "com.ghostery.browser", "org.gnome.epiphany",
        "chrome", "google-chrome", "chromium", "chromium-browser", "msedge", "msedgewebview2",
        "firefox", "librewolf", "waterfox", "zen", "brave", "brave-browser", "arc", "dia", "atlas",
        "comet", "opera", "opera_gx", "vivaldi", "duckduckgo", "iexplore", "tor", "mullvadbrowser",
        "thorium", "floorp", "palemoon", "whale", "browser", "safari",
    ]

    /// Web pages installed as apps: Chrome, Edge and Brave name them after the browser.
    static let webAppPrefixes = [
        "com.google.chrome.app.", "com.apple.safari.webapp.", "com.microsoft.edgemac.app.",
        "com.brave.browser.app.", "org.chromium.chromium.app.", "com.vivaldi.vivaldi.app.",
    ]

    // MARK: - Web addresses

    /// A host stands for itself and everything below it. With a path it is that part of the site
    /// only. The first entry that fits wins, so the narrow ones come first.
    static let sites: [(site: String, entry: Entry)] =
        list(.login, loginSites) + list(.aiChat, aiSites) + list(.terminal, terminalSites)
        + list(.editor, editorSites) + list(.other, otherSites)

    private static func list(
        _ targetClass: SafePasteTargetClass, _ sites: [(String, [String])]
    ) -> [(site: String, entry: Entry)] {
        sites.flatMap { tool, names in
            names.map { ($0, Entry(targetClass: targetClass, tool: tool)) }
        }
    }

    private static let aiSites: [(String, [String])] = [
        ("ChatGPT", ["chatgpt.com", "chat.openai.com", "chat.com"]),
        ("OpenAI Platform", ["platform.openai.com"]),
        ("Sora", ["sora.com"]),
        ("Claude", ["claude.ai"]),
        ("Claude Console", ["console.anthropic.com", "platform.claude.com"]),
        ("Gemini", ["gemini.google.com", "bard.google.com", "business.gemini.google"]),
        ("Google AI Studio", ["aistudio.google.com", "makersuite.google.com"]),
        (
            "NotebookLM",
            ["notebooklm.google.com", "notebooklm.google", "notebooklm.cloud.google.com"]
        ),
        ("Google AI Mode", ["google.com/ai", "labs.google"]),
        ("Vertex AI", ["console.cloud.google.com/vertex-ai"]),
        ("Jules", ["jules.google.com", "jules.google"]),
        ("Firebase Studio", ["studio.firebase.google.com", "idx.google.com"]),
        (
            "Microsoft 365 Copilot",
            [
                "m365.cloud.microsoft", "copilot.cloud.microsoft", "microsoft365.com/chat",
                "office.com/chat", "copilotstudio.microsoft.com",
                "copilotstudio.preview.microsoft.com",
            ]
        ),
        ("Copilot", ["copilot.microsoft.com", "bing.com/chat", "bing.com/copilotsearch"]),
        ("Azure AI Foundry", ["ai.azure.com", "oai.azure.com"]),
        ("Amazon Bedrock", ["console.aws.amazon.com/bedrock"]),
        ("PartyRock", ["partyrock.aws"]),
        (
            "GitHub Copilot",
            ["github.com/copilot", "github.com/spark", "github.com/marketplace/models"]
        ),
        ("Perplexity", ["perplexity.ai", "pplx.ai"]),
        ("Grok", ["grok.com", "grok.x.ai", "x.com/i/grok", "twitter.com/i/grok", "console.x.ai"]),
        ("Le Chat", ["chat.mistral.ai", "console.mistral.ai"]),
        ("DeepSeek", ["chat.deepseek.com"]),
        ("Poe", ["poe.com"]),
        ("HuggingChat", ["huggingface.co/chat", "huggingface.co/playground", "hf.space"]),
        ("OpenRouter", ["openrouter.ai"]),
        ("Kimi", ["kimi.com", "kimi.ai", "kimi.moonshot.cn"]),
        ("Qwen", ["chat.qwen.ai", "qwen.ai", "tongyi.aliyun.com", "tongyi.com", "qianwen.com"]),
        ("Doubao", ["doubao.com"]),
        ("Ernie Bot", ["yiyan.baidu.com", "chat.baidu.com"]),
        ("Yuanbao", ["yuanbao.tencent.com"]),
        ("Z.ai", ["chat.z.ai", "chatglm.cn"]),
        ("MiniMax", ["agent.minimax.io", "chat.minimax.io", "hailuoai.com"]),
        ("You.com", ["you.com"]),
        ("Phind", ["phind.com"]),
        ("Duck.ai", ["duck.ai", "duckduckgo.com/duckchat"]),
        ("Brave Leo", ["search.brave.com/ask"]),
        ("Kagi Assistant", ["kagi.com/assistant", "assistant.kagi.com"]),
        ("Meta AI", ["meta.ai"]),
        ("Character.AI", ["character.ai"]),
        ("Pi", ["pi.ai"]),
        ("Groq", ["console.groq.com", "chat.groq.com"]),
        ("Cohere", ["coral.cohere.com", "dashboard.cohere.com", "chat.cohere.com"]),
        ("Together AI", ["chat.together.ai", "api.together.ai", "api.together.xyz"]),
        ("Fireworks AI", ["app.fireworks.ai"]),
        ("Cerebras", ["inference.cerebras.ai", "chat.cerebras.ai"]),
        ("LMArena", ["lmarena.ai", "arena.ai", "chat.lmsys.org"]),
        ("T3 Chat", ["t3.chat"]),
        ("TypingMind", ["typingmind.com"]),
        ("Lumo", ["lumo.proton.me"]),
        ("Venice", ["venice.ai"]),
        ("Manus", ["manus.im"]),
        ("Genspark", ["genspark.ai"]),
        ("Monica", ["monica.im"]),
        ("Sider", ["sider.ai"]),
        ("Langdock", ["app.langdock.com"]),
        ("DeepL Write", ["deepl.com/write"]),
        ("neuroflash", ["app.neuro-flash.com"]),
        ("Dust", ["dust.tt"]),
        ("Glean", ["app.glean.com"]),
        ("Notion AI", ["notion.so/ai", "notion.com/ai"]),
        ("v0", ["v0.dev", "v0.app"]),
        ("Bolt", ["bolt.new"]),
        ("Lovable", ["lovable.dev"]),
        ("Replit", ["replit.com"]),
        ("Cursor", ["cursor.com/agents", "cursor.com/chat"]),
        ("Devin", ["app.devin.ai", "devin.ai"]),
        ("Codegen", ["codegen.com"]),
        ("Base44", ["app.base44.com"]),
        ("Tempo", ["app.tempo.new"]),
        ("DeepWiki", ["deepwiki.com"]),
        ("Amp", ["ampcode.com/threads"]),
        ("OpenHands", ["app.all-hands.dev", "app.openhands.dev"]),
        ("Blackbox AI", ["blackbox.ai", "app.blackbox.ai"]),
    ]

    private static let loginSites: [(String, [String])] = [
        (
            "Google",
            ["accounts.google.com", "passwords.google.com", "myaccount.google.com/signinoptions"]
        ),
        (
            "Microsoft",
            [
                "login.microsoftonline.com", "login.microsoftonline.us", "login.microsoft.com",
                "login.live.com", "login.windows.net", "account.live.com", "b2clogin.com",
                "ciamlogin.com",
            ]
        ),
        ("OpenAI", ["auth.openai.com", "auth0.openai.com"]),
        ("xAI", ["accounts.x.ai"]),
        ("Apple", ["appleid.apple.com", "idmsa.apple.com", "account.apple.com"]),
        ("AWS", ["signin.aws.amazon.com", "signin.aws", "awsapps.com/start"]),
        (
            "Identity provider",
            [
                "okta.com", "okta-emea.com", "oktapreview.com", "auth0.com", "onelogin.com",
                "duosecurity.com", "pingone.com", "pingone.eu", "pingidentity.com", "jumpcloud.com",
                "authkit.app", "accounts.dev", "amazoncognito.com",
            ]
        ),
        ("1Password", ["1password.com", "1password.eu", "1password.ca"]),
        ("Bitwarden", ["vault.bitwarden.com", "vault.bitwarden.eu"]),
        ("LastPass", ["lastpass.com"]),
        ("Dashlane", ["app.dashlane.com"]),
        ("Proton", ["pass.proton.me", "account.proton.me"]),
        ("Keeper", ["keepersecurity.com", "keepersecurity.eu"]),
        ("NordPass", ["app.nordpass.com"]),
    ]

    private static let terminalSites: [(String, [String])] = [
        ("Google Cloud Shell", ["shell.cloud.google.com", "ssh.cloud.google.com"]),
        ("Azure Cloud Shell", ["shell.azure.com"]),
        ("AWS CloudShell", ["console.aws.amazon.com/cloudshell"]),
    ]

    private static let editorSites: [(String, [String])] = [
        ("VS Code", ["vscode.dev", "github.dev", "insiders.vscode.dev"]),
        ("Gitpod", ["gitpod.io"]),
        ("CodeSandbox", ["codesandbox.io"]),
        ("StackBlitz", ["stackblitz.com"]),
        ("CodePen", ["codepen.io"]),
        ("JSFiddle", ["jsfiddle.net"]),
        ("Google Colab", ["colab.research.google.com"]),
    ]

    /// People talk here, or the address only looks like an AI tool to the general hints.
    private static let otherSites: [(String, [String])] = [
        (
            "",
            ["chat.google.com", "chat.zalo.me", "chat.stackexchange.com", "chat.stackoverflow.com"]
        )
    ]

    /// Password managers in the browser.
    static let loginExtensions: Set<String> = [
        "nngceckbapebfimnlniiiahkandclblb", "jbkfoedolllekgbhcbcoahefnbanhhlh",
        "aeblfdkhhhdcdjpifhhbdiojplfjncoa", "hdokiejnpimakedhajhdlcegeplioahd",
        "fdjamakpfbbddfjaooikfcpapjohcfmg", "ghmbeldphafepmbegfdlkpapadhbakde",
        "oboonakemofpalcgghocfoadofidjkkk",
    ]

    /// Tools people host themselves, under any address. They sign the page title with their name.
    static let titleNames: [String: String] = [
        "open webui": "Open WebUI", "openwebui": "Open WebUI", "librechat": "LibreChat",
        "lobechat": "LobeChat", "lobehub": "LobeHub", "anythingllm": "AnythingLLM",
        "anything llm": "AnythingLLM", "nextchat": "NextChat", "chatgpt next web": "NextChat",
        "text generation web ui": "Text generation web UI",
        "text generation webui": "Text generation web UI", "big-agi": "big-AGI",
        "chatbot ui": "Chatbot UI", "hollama": "Hollama", "koboldai lite": "KoboldAI",
        "koboldcpp": "KoboldAI", "llama.cpp": "llama.cpp", "sillytavern": "SillyTavern",
        "flowise": "Flowise", "dify": "Dify", "huggingchat": "HuggingChat", "chatgpt": "ChatGPT",
        "onyx": "Onyx", "khoj": "Khoj", "page assist": "Page Assist", "big agi": "big-AGI",
    ]

    /// How well-known AI sites sign their titles. Only for a page whose address cannot be read: any
    /// page may be called `Claude`.
    static let titleNamesOfSites: [String: String] = [
        "claude": "Claude", "gemini": "Gemini", "google gemini": "Gemini", "grok": "Grok",
        "perplexity": "Perplexity", "deepseek": "DeepSeek", "le chat": "Le Chat",
        "microsoft copilot": "Microsoft Copilot", "github copilot": "GitHub Copilot",
        "google ai studio": "Google AI Studio", "notebooklm": "NotebookLM",
    ]

    /// The usual ports of local chat pages. Ports many programs use, such as 3000 and 8080, are
    /// left to the title.
    static let localPorts: [Int: String] = [
        11434: "Ollama", 7860: "Gradio", 3080: "LibreChat", 1337: "Jan", 1234: "LM Studio",
        8188: "ComfyUI",
    ]

    // MARK: - Agents in a terminal

    static let agents: [String: String] = [
        "claude": "Claude Code", "claude-code": "Claude Code", "codex": "Codex", "aider": "aider",
        "gemini": "Gemini CLI", "gemini-cli": "Gemini CLI", "opencode": "OpenCode",
        "cursor-agent": "Cursor CLI", "agent": "Cursor CLI", "goose": "Goose",
        "copilot": "GitHub Copilot CLI", "ghcs": "GitHub Copilot CLI", "amp": "Amp",
        "q": "Amazon Q", "qchat": "Amazon Q", "kiro-cli": "Kiro CLI", "kiro-cli-chat": "Kiro CLI",
        "crush": "Crush", "qwen": "Qwen Code", "ollama": "Ollama", "droid": "Factory Droid",
        "auggie": "Auggie", "plandex": "Plandex", "pdx": "Plandex", "cline": "Cline",
        "roo": "Roo Code", "kilo": "Kilo Code", "kilocode": "Kilo Code", "cn": "Continue",
        "openhands": "OpenHands", "interpreter": "Open Interpreter",
        "open-interpreter": "Open Interpreter", "sgpt": "ShellGPT", "tgpt": "tgpt",
        "chatgpt": "ChatGPT", "aichat": "aichat", "llm": "llm", "mods": "Mods", "gptme": "gptme",
        "grok": "Grok CLI", "kimi": "Kimi CLI", "kimi-cli": "Kimi CLI", "vibe": "Mistral Vibe",
        "mentat": "Mentat", "gptscript": "GPTScript", "oterm": "oterm", "elia": "Elia",
        "parllama": "PAR LLAMA", "lms": "LM Studio", "llama-cli": "llama.cpp",
        "llama-run": "llama.cpp", "llamafile": "llamafile", "forge": "Forge", "rovodev": "Rovo Dev",
        "acli": "Rovo Dev", "junie": "Junie", "trae-cli": "Trae Agent", "swe-agent": "SWE-agent",
        "sweagent": "SWE-agent", "nanocoder": "Nanocoder",
        "codebuff": "Codebuff", "letta": "Letta Code", "pi": "pi", "deepseek": "DeepSeek CLI",
        "cody": "Cody", "tabnine": "Tabnine", "hermes": "Hermes", "openclaw": "OpenClaw",
        "fabric": "Fabric", "warp-cli-agent": "Warp",
    ]

    /// Parts of a path that name the agent when its file does not (`node …/cli.js`).
    static let agentPaths: [(String, String)] = [
        ("@anthropic-ai/claude", "Claude Code"), ("/claude/versions/", "Claude Code"),
        ("/claude-code/", "Claude Code"), ("@openai/codex", "Codex"),
        ("@google/gemini-cli", "Gemini CLI"), ("opencode-ai", "OpenCode"),
        ("/cursor-agent/", "Cursor CLI"), ("@github/copilot", "GitHub Copilot CLI"),
        ("@sourcegraph/amp", "Amp"), ("@ampcode/", "Amp"), ("@qwen-code/", "Qwen Code"),
        ("@charmland/crush", "Crush"), ("@augmentcode/auggie", "Auggie"), ("/aider/", "aider"),
        ("aider-chat", "aider"), ("@continuedev/cli", "Continue"), ("@kilocode/cli", "Kilo Code"),
        ("open-interpreter", "Open Interpreter"), ("@factory/cli", "Factory Droid"),
        ("ollama run", "Ollama"), ("gh copilot", "GitHub Copilot CLI"),
    ]

    /// Agent names distinct enough to be believed in the title of a terminal window, which often
    /// is all that is known.
    static let titleAgents: Set<String> = [
        "claude", "codex", "aider", "gemini", "opencode", "cursor-agent", "qwen", "ollama",
        "copilot", "crush", "auggie", "openhands", "aichat", "gemini-cli", "kiro-cli",
    ]

    /// Programs that run a script: the agent is their first argument.
    static let interpreters: Set<String> = [
        "node", "nodejs", "bun", "deno", "python", "python2", "python3", "pypy3", "ruby", "tsx",
        "ts-node",
    ]

    /// Programs that run another program, named somewhere among their arguments.
    static let wrappers: Set<String> = [
        "sudo", "doas", "env", "nohup", "time", "caffeinate", "npx", "npm", "pnpm", "yarn", "bunx",
        "uvx", "uv", "pipx", "mise", "asdf", "nix", "ssh", "mosh", "docker", "podman", "tmux",
        "screen", "zellij", "script", "winpty", "wsl", "cmd", "powershell", "pwsh", "sh", "bash",
        "zsh", "fish", "exec", "watch", "devcontainer", "kubectl", "orb", "limactl", "direnv", "op",
        "aws-vault", "dotenvx", "infisical", "doppler",
    ]

    static let shells: Set<String> = [
        "sh", "bash", "zsh", "fish", "dash", "ksh", "tcsh", "csh", "nu", "elvish", "xonsh", "pwsh",
        "powershell", "cmd", "login", "tmux",
    ]
}

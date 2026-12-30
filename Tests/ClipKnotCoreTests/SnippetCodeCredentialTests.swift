import Foundation
import Testing

@testable import ClipKnotCore

/// Code that hands a literal value to a credential, in forms the secret detection may not know.
/// All values are invented.
@Suite struct SnippetCodeCredentialTests {
    /// Code with a gap for the value, so that the same code can be judged with and without one.
    struct Form: Sendable, CustomTestStringConvertible {
        let language: SnippetLanguage
        let before: String
        let after: String
        /// Whether a text besides the value stands near the name, so the code is never captured.
        private(set) var isBesideText = false

        /// - Parameter code: holds `§` where the value goes.
        init(_ language: SnippetLanguage, _ code: String) {
            self.language = language
            let parts = code.components(separatedBy: "§")
            before = parts[0]
            after = parts[1]
        }

        var besideText: Form {
            var form = self
            form.isBesideText = true
            return form
        }

        func holding(_ value: String) -> String { before + value + after }
        var testDescription: String { "\(language.rawValue): \(holding("§"))" }
    }

    static let arrow: [Form] = [
        Form(.php, "<?php\nreturn ['password' => '§'];"),
        Form(.php, "<?php\nreturn [\n    \"api_key\" => \"§\",\n];"),
        Form(.php, "<?php\nreturn [\n    'mail_password'              =>\n        '§',\n];"),
        Form(.php, "<?php\n$form = ['label' => \"Don't\", 'Passwort' => '§'];").besideText,
        Form(.ruby, "items.each do |item|\n  connect(:password => '§')\nend"),
    ]

    static let calls: [Form] = [
        Form(.php, "<?php\ndefine('DB_PASSWORD', '§');"),
        Form(.php, "<?php\ndefine( \"AUTH_KEY\", \"§\" );"),
        Form(.php, "<?php\nreturn ['driver' => env('DB_PASSWORD', '§')];"),
        Form(.ruby, "items.each do |item|\n  Demo.const_set(:DB_PASSWORD, '§')\nend"),
        Form(
            .java,
            "import java.util.List;\n\nclass A {\n  void run() {\n"
                + "    System.setProperty(\"db.password\", \"§\");\n  }\n}"),
    ]

    static let typed: [Form] = [
        Form(.swift, "import SwiftUI\n\nstruct Card: View {\n  let password: String = \"§\"\n}"),
        Form(
            .swift, "import SwiftUI\n\nstruct Card: View {\n  var clientSecret: String? = \"§\"\n}"),
        Form(.kotlin, "data class User(val name: String)\n\nval password: String = \"§\""),
        Form(.rust, "const PASSWORD: &str = \"§\";\nfn main() {\n    let mut x = 5;\n}"),
        Form(
            .rust,
            "static TOKEN: &'static str = \"§\";\nfn main() {\n    let mut x = 5;\n}"),
        Form(
            .rust,
            "fn main() {\n    let mut x = 5;\n    let password: String = String::from(\"§\");\n}"),
        Form(.typescript, "const password: string = '§';\nconst port: number = 5;"),
        Form(.python, "from flask import Flask\npassword: str = \"§\""),
        Form(.python, "from flask import Flask\napi_key: Optional[str] = '§'"),
        Form(
            .php,
            "class User extends Model\n{\n    private string $password = '§';\n"
                + "    public function name() { return $this->name; }\n}"),
        Form(.go, "package main\n\nimport \"fmt\"\n\nconst password string = \"§\""),
    ]

    static let plain: [Form] = [
        Form(.php, "<?php\n$password = '§';"),
        Form(.php, "<?php\n$config['db']['password'] = '§';"),
        Form(.go, "package main\n\nimport \"fmt\"\n\nfunc main() {\n\tpassword := \"§\"\n}"),
        Form(.go, "package main\n\nimport \"fmt\"\n\nvar c = Config{\n\tPassword: \"§\",\n}"),
        Form(.java, "import java.util.List;\n\nclass A {\n  String password = \"§\";\n}"),
        Form(.csharp, "using System;\n\nnamespace Demo.App;\n\nvar dbPass = @\"§\";"),
        Form(.c, "#include <stdio.h>\n#define DB_PASSWORD \"§\""),
        Form(.c, "#include <stdio.h>\nchar password[] = \"§\";"),
        Form(.cpp, "#include <iostream>\nstd::string password{\"§\"};"),
        Form(.powershell, "$items = Get-Process\nforeach ($i in $items) { }\n$Password = \"§\""),
        Form(
            .powershell,
            "$items = Get-Process\nforeach ($i in $items) { }\nConnect-Demo -Password '§'"),
        Form(.javascript, "import fs from 'fs';\nconst options = { password: '§' };"),
        Form(.python, "from flask import Flask\napp.config[\"SECRET_KEY\"] = \"§\""),
        Form(.python, "from flask import Flask\npasswd = \"\"\"§\"\"\""),
        Form(.ruby, "items.each do |item|\n  password ||= '§'\nend"),
    ]

    /// Something stands between the name and the value: accessors, a longer type or an accessor body.
    static let declarations: [Form] = [
        property("{ get; set; } = \"§\";"),
        property("{ get; init; } = \"§\";"),
        property("{ get; } = \"§\";"),
        property("{ get; private set; } = @\"§\";"),
        property("\n    {\n        get;\n        set;\n    } = \"§\";"),
        property("{ get; set; } = Settings.Current ?? \"§\";"),
        property("{ get => \"§\"; }"),
        property("{ get { return \"§\"; } }"),
        property("=> \"§\";"),
        Form(.swift, "import SwiftUI\n\nstruct Card: View {\n  var password: String { \"§\" }\n}"),
        Form(
            .swift,
            "import SwiftUI\n\nstruct Card: View {\n  var token: String {\n    return \"§\"\n  }\n}"
        ),
        kotlin("val password: String by lazy { \"§\" }"),
        kotlin("val password: String\n    get() = \"§\""),
        kotlin("val tokens: Map<String, String> = \"§\""),
        Form(.typescript, "interface A {\n  name: string;\n}\nlet password!: string = '§';"),
        Form(
            .typescript,
            "interface A {\n  name: string;\n}\nlet password: string | undefined = '§';"),
        python("password: Annotated[str, Field(min_length=8)] = \"§\""),
        python("password: Annotated[str, Field(alias=\"pw\")] = \"§\"").besideText,
        python("password: Optional[Union[str, List[str]]] = \"§\""),
        Form(.c, "#include <stdio.h>\nchar password[MAXIMUM_PASSWORD_LENGTH] = \"§\";"),
    ]

    static let fallbacks: [Form] = [
        javascript("const password = process.env.DB_PASSWORD || '§';"),
        javascript("const password = process.env.DB_PASSWORD ?? '§';"),
        javascript("const password =\n  process.env.DB_PASSWORD ||\n  '§';"),
        javascript("const password = process.env.DB_PW2 || '§';"),
        javascript("const password = settings.read('db', true)\n  || '§';").besideText,
        javascript("const password = isLocal ? '§' : settings.value;"),
        javascript("const password = isLocal ? '' : '§';"),
        javascript("connect({ user: 'a', password: options.db ?? '§' });").besideText,
        Form(.php, "<?php\n$password = getenv('DB_PASSWORD') ?: '§';"),
        Form(.php, "<?php\nreturn ['password' => $_ENV['DB_PASSWORD'] ?? '§'];"),
        Form(.php, "<?php\nreturn ['password' => $settings['db'] ?? '§'];"),
        Form(.php, "<?php\n$password = isset($_ENV['DB']) ? $_ENV['DB'] : '§';"),
        Form(.php, "<?php\nconnect($password ?? '§');"),
        python("password = os.environ.get(\"DB_PASSWORD\") or \"§\""),
        python("password = os.environ.get(\"DB_PASSWORD\", \"§\")"),
        python("connect(os.environ.get(\"DB_PASSWORD\", \"§\"))"),
        python("password = os.getenv(\"DB_PASSWORD\", \"§\")"),
        python("password = env(\"DB_PASSWORD\", default=\"§\")"),
        python("password = os.environ.get(\"DB\", None) or \"§\"").besideText,
        python("password = given if given else \"§\""),
        ruby("password = ENV['DB_PASSWORD'] || '§'"),
        ruby("connect(ENV.fetch('DB_PASSWORD', '§'))"),
        ruby("connect(ENV.fetch('DB_PASSWORD') { '§' })"),
        kotlin("val password = System.getenv(\"DB_PASSWORD\") ?: \"§\""),
        kotlin("val password: String = settings.read(\"db\") ?: \"§\"").besideText,
        Form(
            .swift,
            "import SwiftUI\n\nstruct Card: View {\n"
                + "  let password = environment[\"DB_PASSWORD\"] ?? \"§\"\n}"),
        Form(
            .java,
            "import java.util.List;\n\nclass A {\n"
                + "  String value = System.getenv().getOrDefault(\"DB_PASSWORD\", \"§\");\n}"),
        Form(
            .csharp,
            "using System;\n\nnamespace Demo.App;\n\n"
                + "var value = Environment.GetEnvironmentVariable(\"DB_PASSWORD\") ?? \"§\";"),
        Form(
            .rust,
            "fn main() {\n    let mut x = 5;\n"
                + "    let y = env::var(\"DB_PASSWORD\").unwrap_or_else(|_| \"§\".to_string());\n}"),
    ]

    /// The value to fall back to is an argument of the lookup or of a Swift subscript.
    static let lookups: [Form] = [
        swift(
            "let password = ProcessInfo.processInfo.environment[\"DB_PASSWORD\", default: \"§\"]"),
        swift("let value = ProcessInfo.processInfo.environment[\"DB_PASSWORD\", default: \"§\"]"),
        swift("let value = config[\"password\", default: \"§\"]"),
        swift("let value = config[.password, default: \"§\"]"),
        swift("let value = config[\n    \"password\",\n    default: \"§\"\n  ]"),
        swift("let password = config[\"db\", default: \"§\"]").besideText,
        python("password = os.environ.get(\"DB\", \"§\")").besideText,
        python("password = env(\"DB\", default=\"§\")").besideText,
        ruby("password = ENV.fetch('DB', '§')").besideText,
        rust("let password = env::var(\"DB\").unwrap_or(\"§\".to_string());").besideText,
        rust("let password = env::var(\"DB\").unwrap_or_else(|_| \"§\".to_string());").besideText,
        Form(.php, "<?php\nreturn ['password' => env('DB', '§')];").besideText,
    ]

    /// `if` as an expression, with the value in either branch.
    static let conditionals: [Form] = [
        kotlin("val password = if (isLocal) \"§\" else given"),
        kotlin("val password = if (isLocal) given else \"§\""),
        kotlin("val password = if (isLocal) \"\" else \"§\""),
        kotlin("val password = if (isLocal) \"§\" else { \"\" }"),
        kotlin("val password: String = if (mode.of(\"db\") == \"local\") \"§\" else given")
            .besideText,
        kotlin("val password =\n    if (isLocal)\n        \"§\"\n    else\n        given"),
        kotlin("val password = if (isLocal)\n    given\nelse\n    \"§\""),
        kotlin("val password = if (isLocal) { \"§\" } else { given }"),
        kotlin("val password = if (isLocal) given else if (isTest) \"§\" else other"),
        rust("let password = if is_local { \"§\" } else { given };"),
        rust("let password = if is_local { given } else { \"§\" };"),
        rust("let password: &str = if is_local { \"\" } else { \"§\" };"),
        rust("let password = if is_local {\n        \"§\"\n    } else {\n        given\n    };"),
        rust("let password = if (a || b) && c { \"§\".to_string() } else { given };"),
        rust("let password = if a { given } else if b == \"x\" { \"§\" } else { other };")
            .besideText,
        swift("let password = if isLocal { \"§\" } else { given }"),
        swift("let password: String = if let given { given } else { \"§\" }"),
        swift("let password = if isLocal {\n    \"§\"\n  } else {\n    given\n  }"),
        ruby("password = if local then '§' else given end"),
        ruby("password = if local then given else '§' end"),
        Form(
            .powershell,
            "$items = Get-Process\nforeach ($i in $items) { }\n"
                + "$Password = if ($isLocal) { '§' } else { $given }"),
    ]

    /// The value is handed to a call, returned or chosen; no assignment leads straight to it.
    static let distant: [Form] = [
        Form(.php, "<?php\n$user->setPassword('§');"),
        Form(.php, "<?php\n$user->password = Hash::make('§');"),
        Form(.php, "<?php\nreturn ['password' => Hash::make('§')];"),
        Form(.php, "<?php\n$password = match ($mode) {\n    1 => '§',\n    default => $given,\n};"),
        Form(.php, "<?php\n$password = <<<EOT\n§\nEOT;"),
        Form(.php, "<?php\n$password = \"\n§\n\";"),
        python("value = config.get(\"password\", \"§\")"),
        python("password = \"\"\"\n§\n\"\"\""),
        python("password = a if b else (\n    c\n    or\n    \"§\"\n)"),
        ruby("password = ENV.fetch('DB_PASSWORD') { '§' }"),
        ruby("password = ENV.fetch('DB') { '§' }").besideText,
        ruby("password = <<~EOT\n    §\n  EOT"),
        Form(
            .java,
            "import java.util.List;\n\nclass A {\n  String getPassword() { return \"§\"; }\n}"),
        kotlin("val password = when (mode) {\n    1 -> \"§\"\n    else -> given\n}"),
        kotlin("val password: String\n    get() { return \"§\" }"),
        kotlin("val password: String\n    get() {\n        return \"§\"\n    }"),
        rust("let password = match a { 1 => \"§\", _ => given };"),
        swift("var password: String { given ?? \"§\" }"),
        swift("let password = switch mode {\n  case 1: \"§\"\n  default: given\n  }"),
        property("{ get; set; } = mode switch { 1 => \"§\", _ => given };"),
        property("\n    {\n        get\n        {\n            return \"§\";\n        }\n    }"),
        Form(
            .csharp,
            "using System;\n\nnamespace Demo.App\n{\n    public class Options\n    {\n"
                + "        public string Password\n        {\n            get\n            {\n"
                + "                return \"§\";\n            }\n        }\n    }\n}"),
        Form(
            .csharp,
            "using System;\n\nnamespace Demo.App;\n\npublic class Options\n{\n"
                + "    [DefaultValue(\"§\")] public string Password { get; set; }\n}"),
        powershell("$Password = if ($a) { $b } elseif ($c) { '§' } else { $d }"),
        powershell("$Password = if ($a) {\n    $b\n}\nelseif ($c) {\n    '§'\n}"),
        powershell("$Password = @\"\n§\n\"@"),
        javascript("const password = `\n§\n`;"),
        javascript("const password = a?b:\"§\";"),
        javascript("const password = a?\"§\":b;"),
        javascript("const password = ['§'][0];"),
        javascript("login('§', password);"),
        Form(.go, "package main\n\nimport \"fmt\"\n\nconst password Text = \"§\""),
    ]

    private static func powershell(_ line: String) -> Form {
        Form(.powershell, "$items = Get-Process\nforeach ($i in $items) { }\n" + line)
    }

    private static func swift(_ line: String) -> Form {
        Form(.swift, "import SwiftUI\n\nstruct Card: View {\n  \(line)\n}")
    }

    private static func rust(_ line: String) -> Form {
        Form(.rust, "fn main() {\n    let mut x = 5;\n    \(line)\n}")
    }

    private static func property(_ rest: String) -> Form {
        Form(
            .csharp,
            "using System;\n\nnamespace Demo.App;\n\npublic class Options\n{\n"
                + "    public string Password \(rest)\n}")
    }

    private static func cpp(_ line: String) -> Form {
        Form(.cpp, "#include <iostream>\n" + line)
    }

    private static func javascript(_ line: String) -> Form {
        Form(.javascript, "import fs from 'fs';\n" + line)
    }

    private static func python(_ line: String) -> Form {
        Form(.python, "from flask import Flask\n" + line)
    }

    private static func ruby(_ line: String) -> Form {
        Form(.ruby, "items.each do |item|\n  \(line)\nend")
    }

    private static func kotlin(_ line: String) -> Form {
        Form(.kotlin, "data class User(val name: String)\n\n" + line)
    }

    static let forms: [Form] = {
        let groups: [[Form]] = [
            arrow, calls, typed, plain, declarations, fallbacks, lookups, conditionals,
            distant,
        ]
        return groups.flatMap { $0 }
    }()

    @Test(arguments: forms)
    func aLiteralValueOfACredentialIsNotCaptured(form: Form) {
        // The same code without a value is captured, so it is the value that decides.
        let withoutValue = form.isBesideText ? nil : form.language
        #expect(SnippetLanguageDetector.detect(form.holding("")) == form.language)
        #expect(SnippetCaptureLanguage.evaluate(form.holding("")) == withoutValue)
        #expect(SnippetCaptureLanguage.evaluate(form.holding("<VALUE>")) == withoutValue)
        for value in ["Ab3xyz9q", "geheim", "correct horse battery"] {
            #expect(SnippetCaptureLanguage.evaluate(form.holding(value)) == nil, "\(value)")
        }
    }

    @Test(arguments: [
        "password", "passwd", "pwd", "db_pwd", "passphrase", "sshPassphrase", "Passwort",
        "KENNWORT", "secret", "clientSecret", "token", "ACCESS_TOKEN", "api_key", "apiKey",
        "private_key", "accessKey", "pass", "DB_PASS", "dbPass", "dbpass", "db_pw",
    ])
    func everyCredentialNameCounts(name: String) {
        #expect(SnippetCaptureLanguage.evaluate("<?php\nreturn ['\(name)' => 'geheim'];") == nil)
    }

    @Test(arguments: ["name", "passport", "bypass", "compass", "monkey", "keyboard", "passed"])
    func otherNamesDoNotCount(name: String) {
        #expect(SnippetCaptureLanguage.evaluate("<?php\nreturn ['\(name)' => 'geheim'];") == .php)
    }

    @Test(arguments: [
        "'password' => ''", "'password' => \"\"", "'password' => '<VALUE>'",
        "'token' => '<GITHUB_TOKEN>'", "'password' => '********'", "'password' => '?'",
        "'password' => env('DB_PASSWORD')", "'password' => env('DB_PASSWORD', '')",
        "'password' => $password", "'password' => \"$password\"", "'password' => \"{$password}\"",
        "'password' => getenv('DB_PASSWORD')", "'password' => config('mail.password')",
        "'password' => $request->input('password', 'none')", "'password' => null",
        "'password' => 'required|string|min:8'", "'password' => 'required|min:8|confirmed'",
        "'password' => ['required', 'string', 'min:8']", "'password' => 'hashed'",
        "'api_token' => 'encrypted:array'", "'password' => 'string'",
        "'password' => 'required_with:email|same:password'",
        "'Authorization' => 'Bearer ' . $token",
        "'Authorization' => \"Bearer $token\"",
        "'label' => str_replace('password', 'secret', $text)",
        "'text' => 'Token: ' . $token",
        "'defined' => defined('DB_PASSWORD')",
        "'password' => $password ?? null", "'password' => $password ?? ''",
        "'password' => getenv('DB_PASSWORD') ?: ''", "'password' => $_ENV['DB_PASSWORD'] ?? ''",
        "'password' => $isNew ? 'required|min:8' : 'nullable|min:8'",
    ])
    func harmlessPHPIsCaptured(entry: String) {
        #expect(
            SnippetCaptureLanguage.evaluate("<?php\nreturn [\n    'a' => 'b',\n    \(entry),\n];")
                == .php)
    }

    @Test(arguments: [
        "return ['password' => 12345678];", "$password = 123456;", "$config['db_passwd'] = 1234;",
        "define('DB_PASSWORD', 12345678);", "$pwd = $given ?? 123456;",
        "$password = getenv('DB') ?: 123456;", "return ['sshPassphrase' => (12345678)];",
        "return ['Passwort' => 123456, 'KENNWORT' => ''];",
    ])
    func aNumberAsPasswordIsNotCaptured(line: String) {
        #expect(SnippetCaptureLanguage.evaluate("<?php\n\(line)") == nil)
    }

    @Test(arguments: [
        "$password = 123;", "$password = 0;", "$password = 1234.5;", "$password = $1234;",
        "const TOKEN_LENGTH = 2048;", "$token_count = 12345;", "$password_min_length = 1000;",
        "$passwordExpiry = 86400;", "return ['token' => 123456];", "$pass = 123456;",
        "define('PASSWORD_TIMEOUT', 10800);", "$passwordExpiry = $given ?? 86400;",
    ])
    func otherNumbersAreCaptured(line: String) {
        #expect(SnippetCaptureLanguage.evaluate("<?php\n\(line)") == .php)
    }

    /// Only whole rules and types are harmless, not a value that merely starts like one.
    @Test(arguments: ["required|Geheim1", "min:hunter2", "strings", "required geheim"])
    func aValueThatOnlyResemblesAValidationRuleCounts(value: String) {
        #expect(
            SnippetCaptureLanguage.evaluate("<?php\nreturn ['password' => '\(value)'];") == nil)
    }

    @Test(arguments: [
        LanguageExample(.python, "from flask import Flask\npassword = os.environ[\"PASSWORD\"]"),
        LanguageExample(
            .javascript,
            "import fs from 'fs';\nfetch(url, { credentials: 'same-origin' });"),
        LanguageExample(
            .javascript,
            "import fs from 'fs';\nconst headers = { Authorization: `Bearer ${token}` };"),
        LanguageExample(
            .swift,
            "import SwiftUI\n\nstruct Card: View {\n"
                + "  enum Keys: String { case accessToken = \"access_token\" }\n}"),
        LanguageExample(
            .typescript, "interface User {\n  password: string;\n  name: string;\n}"),
        LanguageExample(
            .swift,
            "import SwiftUI\n\nstruct Card: View {\n"
                + "  var password: String { fields[\"text\"] }\n}"),
    ])
    func harmlessCodeInOtherLanguagesIsCaptured(example: LanguageExample) {
        #expect(SnippetCaptureLanguage.evaluate(example.text) == example.language)
    }

    /// Harmless code that is left out as well, because another text stands near the name.
    @Test(arguments: [
        LanguageExample(
            .php,
            "<?php\nreturn [\n    'type' => $showPassword ? 'text' : 'password',\n];"),
        LanguageExample(
            .php, "<?php\nreturn [\n    'fields' => ['username', 'password', 'email'],\n];"),
        LanguageExample(
            .php,
            "<?php\nreturn [\n    'sql' => \"UPDATE users SET password = '\" . $hash . \"' WHERE id = 1\",\n];"
        ),
        LanguageExample(
            .php, "<?php\nreturn [\n    'sql' => \"UPDATE users SET password = '\" . $hash,\n];"),
        LanguageExample(
            .php,
            "<?php\nreturn [\n    'sql' => \"UPDATE users SET password = '$hash' WHERE id = 1\",\n];"
        ),
        LanguageExample(
            .php, "<?php\nreturn [\n    'url' => 'https://example.com/?token=' . $token,\n];"),
        LanguageExample(
            .php, "<?php\nreturn [\n    'password' => $input, 'title' => $title ?? 'Unknown',\n];"),
        LanguageExample(
            .php, "<?php\nreturn [\n    'class' => $token == $current ? 'active' : 'inactive',\n];"),
        LanguageExample(
            .php, "<?php\nreturn [\n    'text' => 'Token: ' . ($isValid ? 'valid' : 'invalid'),\n];"
        ),
        LanguageExample(
            .python, "from flask import Flask\nname = input(\"Password: \")\nprint(\"done\")"),
        LanguageExample(.python, "from flask import Flask\ndef login(password: str, name=\"a\"):"),
        LanguageExample(.c, "#include <stdio.h>\n#define TOKEN_LENGTH 20\nputs(\"a\");"),
        LanguageExample(
            .csharp,
            "using System;\n\nnamespace Demo.App;\n\npublic class Options\n{\n"
                + "    public string Password { get; set; }\n"
                + "    public string Token { get; set; } = string.Empty;\n"
                + "    public string Name { get; set; } = \"Demo\";\n}"),
        LanguageExample(
            .swift,
            "import SwiftUI\n\nstruct Card: View {\n  var token: String?\n"
                + "  var title: String = name ?? \"Unknown\"\n}"),
        LanguageExample(
            .python,
            "from flask import Flask\nif not token:\n    name = given or \"unknown\""),
        LanguageExample(
            .kotlin,
            "data class User(val name: String)\n\nfun login(password: String?, title: String) {\n"
                + "    show(title ?: \"Unknown\")\n}"),
        LanguageExample(
            .swift,
            "import SwiftUI\n\nstruct Card: View {\n"
                + "  let password = environment[\"DB_PASSWORD\", default: fallback]\n"
                + "  let title = names[\"title\", default: \"Unknown\"]\n}"),
        LanguageExample(
            .swift,
            "import SwiftUI\n\nstruct Card: View {\n"
                + "  let type = if showPassword { \"text\" } else { \"password\" }\n"
                + "  let token = if isNew { given } else { stored }\n"
                + "  let title = if isNew { \"New\" } else { \"Old\" }\n}"),
        LanguageExample(
            .kotlin,
            "data class User(val name: String)\n\n"
                + "val password = if (mode == \"local\") given else stored\n"
                + "val title = if (isNew) \"New\" else \"Old\""),
        LanguageExample(
            .rust,
            "fn main() {\n    let mut x = 5;\n"
                + "    let token = if is_new { given } else { stored };\n"
                + "    if x > 1 { \"many\" } else { \"one\" };\n}"),
    ])
    func anotherTextNearTheNameCounts(example: LanguageExample) {
        #expect(SnippetLanguageDetector.detect(example.text) == example.language)
        #expect(SnippetCaptureLanguage.evaluate(example.text) == nil)
    }

    @Test(arguments: [
        LanguageExample(.php, "<?php\n$password = $request->input('password');"),
        LanguageExample(.php, "<?php\n$password = env('DB_PASSWORD');"),
        LanguageExample(
            .php,
            """
            class User extends Authenticatable
            {
                protected $fillable = [
                    'name',
                    'email',
                    'password',
                ];

                protected $hidden = ['password', 'remember_token'];

                protected function casts(): array
                {
                    return [
                        'email_verified_at' => 'datetime',
                        'password' => 'hashed',
                    ];
                }

                public function name() { return $this->name; }
            }
            """),
        LanguageExample(
            .php,
            """
            <?php
            $data = $request->validate([
                'email' => 'required|email',
                'password' => 'required|string|min:8|max:1024',
                'name' => 'required|string',
            ]);
            """),
        LanguageExample(
            .csharp,
            """
            using System;

            namespace Demo.App;

            public class Options
            {
                public string Name { get; set; }
                public string Password { get; set; }
            }
            """),
        // Keys and indexes around the name.
        LanguageExample(.php, "<?php\n$token = $row['name'] . $rows[0]['id'] . $list['a'];"),
        LanguageExample(.php, "<?php\n$token = $row[ 'name' ];\nreturn ['user' => $user];"),
        LanguageExample(
            .python,
            "from flask import Flask\ndata = {\n    \"name\": name,\n    \"password\": password,\n"
                + "    \"active\": True,\n    \"age\": age,\n}"),
        LanguageExample(
            .javascript,
            "import fs from 'fs';\nsend({ 'name': name, 'token': token, 'age': age });"),
        // Apostrophes and lifetimes open no string.
        LanguageExample(
            .php, "<?php\n/**\n * Don't keep the user's password, nor the users' tokens.\n */"),
        LanguageExample(
            .rust,
            "fn main() {\n    let mut x = 5;\n}\nfn login<'a>(password: &'a str, b: &'a str) {}"),
        LanguageExample(.java, "import java.util.List;\n\nclass A {\n  // the user's token\n}"),
        // An escape is no letter.
        LanguageExample(.python, "from flask import Flask\nprint(password + \"\\n\")"),
    ])
    func ordinaryCodeWithACredentialNameIsCaptured(example: LanguageExample) {
        #expect(SnippetCaptureLanguage.evaluate(example.text) == example.language)
    }

    /// The value looks like a key, an index or a name at first sight.
    @Test(arguments: [
        LanguageExample(.php, "<?php\n$password = $isLocal ? 'geheim' : $given;"),
        LanguageExample(.php, "<?php\n$passwords = ['geheim'];"),
        LanguageExample(.php, "<?php\nfunction password() {\n    return['geheim'];\n}"),
        LanguageExample(
            .swift,
            "import SwiftUI\n\nstruct Card: View {\n"
                + "  let value = environment[\"DB_PASSWORD\", default: \"geheim\"]\n}"),
        LanguageExample(
            .swift,
            "import SwiftUI\n\nstruct Card: View {\n  func a() {\n    switch password {\n"
                + "    case given, \"geheim\": open()\n    }\n  }\n}"),
        LanguageExample(.php, "<?php\n$password = 'Password123';"),
        LanguageExample(
            .php, "<?php\n$password = 'Password123';\n$passwordAgain = 'Password123';"),
        LanguageExample(.php, "<?php\n$password = 'supersecret';"),
        LanguageExample(.php, "<?php\n$password = 'my-secret-token';"),
        LanguageExample(.php, "<?php\n$password = \"{$prefix}geheim\";"),
        LanguageExample(.php, "<?php\n$password = 12_345_678;"),
        LanguageExample(.java, "import java.util.List;\n\nclass A {\n  def password = 'geheim'\n}"),
        LanguageExample(.python, "from flask import Flask\npassword = b'geheim'"),
    ])
    func aValueIsNotTakenForAKeyOrName(example: LanguageExample) {
        #expect(SnippetLanguageDetector.detect(example.text) == example.language)
        #expect(SnippetCaptureLanguage.evaluate(example.text) == nil)
    }

    /// A string that looks like the name of a credential is a value where one is expected.
    @Test(arguments: [
        LanguageExample(.php, "<?php\nreturn ['password' => 'secret'];"),
        LanguageExample(.php, "<?php\nreturn ['password' => 'password'];"),
        LanguageExample(.php, "<?php\nreturn ['access_token' => 'accessToken'];"),
        LanguageExample(.php, "<?php\n$password = $given ?? 'secret';"),
        LanguageExample(.php, "<?php\n$password = $given ?: 'secret';"),
        LanguageExample(.php, "<?php\n$password = $given or 'secret';"),
        LanguageExample(.php, "<?php\n$isValid = $password === 'secret';"),
        LanguageExample(.php, "<?php\n$password =\n    'secret';"),
        LanguageExample(.php, "<?php\n$password = <<<EOT\nsecret\nEOT;"),
        LanguageExample(.php, "<?php\nfunction password() {\n    return 'secret';\n}"),
        LanguageExample(
            .powershell,
            "$items = Get-Process\nforeach ($i in $items) { }\nif ($Password -eq 'secret') { }"),
        LanguageExample(.python, "from flask import Flask\npassword = \"admin_password\""),
        LanguageExample(.python, "from flask import Flask\npassword = b\"admin_password\""),
        LanguageExample(.python, "from flask import Flask\nf(password=\"admin_password\")"),
        LanguageExample(
            .csharp, "using System;\n\nnamespace Demo.App;\n\nvar password = $\"secret\";"),
        LanguageExample(
            .go, "package main\n\nimport \"fmt\"\n\nfunc main() {\n\tpassword := \"secret\"\n}"),
    ])
    func aNameGivenAsAValueCounts(example: LanguageExample) {
        #expect(SnippetLanguageDetector.detect(example.text) == example.language)
        #expect(SnippetCaptureLanguage.evaluate(example.text) == nil)
    }

    /// Strings inside an interpolation, also with the quotes of the string around it.
    @Test(arguments: [
        javascript("const h = { Authorization: `Bearer ${process.env.API_TOKEN ?? '§'}` };"),
        javascript("const password = `${a ? `${b ?? '§'}` : c}`;"),
        ruby("password = \"#{ENV['DB_PASSWORD'] || '§'}\""),
        python("password = f\"{os.getenv('DB_PASSWORD', '§')}\""),
        python("password = f\"{'§':>10}\""),
        kotlin("val password = \"${x ?: \"§\"}\""),
        swift("let password = \"\\(x ?? \"§\")\""),
        Form(.csharp, "using System;\n\nnamespace Demo.App;\n\nvar password = $\"{x ?? \"§\"}\";"),
        Form(.php, "<?php\n$password = \"{$x->get('§')}\";"),
        powershell("$Password = \"$($x ?? '§')\""),
    ])
    func aValueInsideAnInterpolationCounts(form: Form) {
        #expect(SnippetLanguageDetector.detect(form.holding("geheim")) == form.language)
        #expect(SnippetCaptureLanguage.evaluate(form.holding("geheim")) == nil)
    }

    @Test(arguments: [
        javascript("const password = `${token§}`;"),
        javascript("const password = `${a}:${row['password§']}`;"),
        ruby("password = \"#{ENV['DB_PASSWORD§']}\""),
        ruby("password = \"#{ENV['DB'] || '§'}\""),
        Form(.php, "<?php\n$password = \"{$row['password§']}\";"),
        Form(.php, "<?php\n$password = \"{$row['name§']}\";"),
        python("password = f\"{os.getenv('DB_PASSWORD§')}\""),
    ])
    func anInterpolationWithoutAValueIsHarmless(form: Form) {
        #expect(SnippetCaptureLanguage.evaluate(form.holding("")) == form.language)
    }

    /// A credential name is only excused where it is an argument, an element or an index.
    @Test(arguments: [
        Form(.c, "#include <stdio.h>\n#define DB_PASSWORD \"§\""),
        Form(.cpp, "#include <iostream>\nstd::string password(\"§\");"),
        Form(.cpp, "#include <iostream>\nstd::string password{\"§\"};"),
        swift("var password: String { \"§\" }"),
        ruby("def password\n    \"§\"\n  end"),
        kotlin("val password: String by lazy { \"§\" }"),
        rust("let password = if is_local { \"§\" } else { given };"),
        python("password = (\"§\")"),
        python("password = (\n    \"§\"\n)"),
        python("password = f(x or \"§\")"),
        javascript("const password = () =>(\"§\");"),
        Form(.php, "<?php\n$password = f($x ?? '§');"),
        Form(.php, "<?php\nfunction password() {\n    return('§');\n}"),
        Form(.php, "<?php\n$user->setPassword('§');"),
        Form(.php, "<?php\n$password = $prefix . '§';"),
        powershell("Connect-Demo -Password '§'"),
    ])
    func aCredentialNameOutsideOfArgumentsCounts(form: Form) {
        #expect(SnippetLanguageDetector.detect(form.holding("")) == form.language)
        for value in ["secret", "admin_password", "Password!"] {
            #expect(SnippetCaptureLanguage.evaluate(form.holding(value)) == nil, "\(value)")
        }
    }

    @Test(arguments: [
        Form(.php, "<?php\n$password = $request->input($a, '§');"),
        Form(.php, "<?php\n$password = $request->only(['id' => $a], [$b, '§']);"),
        Form(.php, "<?php\n$password = array('§', 'token');"),
        rust("println!(\"§\"); let password = given;"),
        python("password = data[\"§\"]"),
        python("password = getpass(\"§\")"),
    ])
    func aCredentialNameAsAnArgumentIsHarmless(form: Form) {
        #expect(SnippetCaptureLanguage.evaluate(form.holding("remember_token")) == form.language)
    }

    /// Punctuation makes a name a possible password; only the colon of a label does not.
    @Test(arguments: [
        "env('DB_PASSWORD', 'Secret!')", "Hash::make('MyPassword!')", "Hash::make('Password?')",
        "f(['Secret.'])", "f('(secret)')",
    ])
    func aNameWithPunctuationIsNotExcused(call: String) {
        #expect(SnippetCaptureLanguage.evaluate("<?php\n$password = \(call);") == nil)
        #expect(SnippetCaptureLanguage.evaluate("<?php\n$password = ask('Password: ');") == .php)
    }

    /// A string without an end on its line: cut off, or continued with a backslash.
    @Test(arguments: [
        javascript("const password = \"§"), javascript("const password = \"§\\\nabc\";"),
        Form(.c, "#include <stdio.h>\nchar *password = \"§\\\nabc\";"),
        python("password = '§"),
    ])
    func aStringWithoutAnEndCounts(form: Form) {
        #expect(SnippetLanguageDetector.detect(form.holding("geheim")) == form.language)
        #expect(SnippetCaptureLanguage.evaluate(form.holding("geheim")) == nil)
    }

    /// The value stands on a further line of a string whose quotes do not span lines by themselves:
    /// behind a backslash at the end of the line, or in a raw string of C++.
    @Test(arguments: [
        javascript("const password = \"\\\n§\";"), javascript("const password = '\\\n§';"),
        javascript("const password = \"\\\r\n§\";"),
        javascript("const password = \"\\\n\\\n§\";"),
        javascript("const password = \"\\\n§"),
        javascript("// a 5\" screen\nconst password = \"\\\n§\";"),
        Form(.typescript, "const port: number = 5;\nconst password: string = \"\\\n§\";"),
        python("password = \"\\\n§\""),
        Form(.c, "#include <stdio.h>\nchar *password = \"\\\n§\";"),
        cpp("std::string password = \"\\\n§\";"),
        cpp("std::string password = R\"(\n§\n)\";"),
        cpp("std::string password = R\"(\n\n---\n§)\";"),
        cpp("std::string password = u8R\"x-1(\n)\"\n§\n)x-1\";"),
        cpp("std::string password = R\"(\n§"),
        cpp("// a 5\" screen\nstd::string password = R\"(\n§\n)\";"),
    ])
    func aFurtherLineOfAStringCounts(form: Form) {
        #expect(SnippetLanguageDetector.detect(form.holding("geheim")) == form.language)
        #expect(SnippetCaptureLanguage.evaluate(form.holding("geheim")) == nil)
    }

    @Test(arguments: [
        LanguageExample(.cpp, "#include <iostream>\nstd::string password = R\"(\n)\";\nrun(name);"),
        LanguageExample(.cpp, "#include <iostream>\nstd::string password = \"\\\n\";\nrun(name);"),
    ])
    func anEmptyStringOverSeveralLinesIsHarmless(example: LanguageExample) {
        #expect(SnippetCaptureLanguage.evaluate(example.text) == example.language)
    }

    /// A quote glued to an operator or prefix opens a string.
    @Test(arguments: [
        powershell("if ($Password -eq'§') { }"), python("password = t'§'"),
    ])
    func aQuoteBehindAnOperatorOrPrefixCounts(form: Form) {
        #expect(SnippetLanguageDetector.detect(form.holding("geheim")) == form.language)
        #expect(SnippetCaptureLanguage.evaluate(form.holding("geheim")) == nil)
    }

    @Test(arguments: [
        rust("let password = §u64;"), rust("let password = §_usize;"),
        javascript("const password = §n;"), javascript("const password = `${x ?? §}`;"),
        Form(.java, "import java.util.List;\n\nclass A {\n  long password = §L;\n}"),
    ])
    func aNumberWithASuffixCounts(form: Form) {
        #expect(SnippetCaptureLanguage.evaluate(form.holding("12")) == form.language)
        #expect(SnippetCaptureLanguage.evaluate(form.holding("12345678")) == nil)
    }

    /// A stray quote further up must not hide a string that has no end on its line.
    @Test(arguments: [
        Form(.php, "<?php\n// a 5\" screen\n$password = \"§"),
        Form(.php, "<?php\n// a 5\" screen\n$password = \"\n§\n\";"),
        Form(.php, "<?php\n// a 5\" screen\n$password = \"\n{$prefix}\n§\n\";"),
        Form(.php, "<?php\n// a 5\" screen\nfunction password() {\n    return \"\n§\";\n}"),
        ruby("# a 5\" screen\n  password = \"\n§\n\""),
        powershell("# a 5\" screen\n$Password = @\"\n§\n\"@"),
        javascript("// a ` sign\nconst password = `\n§\n`;"),
        rust("// a 5\" screen\n    let password = r#\"\n§\n\"#;"),
        powershell("# a 5\" screen\nConnect-Demo -Password @\"\n§\n\"@"),
        powershell("# a 5\" screen\nif ($Password -eq \"\n§\n\") { }"),
        ruby("# a 5\" screen\n  password_is \"\n§\n\""),
        javascript("// a ` sign\nconst password = \"§"),
    ])
    func aStrayQuoteDoesNotHideAStringWithoutAnEnd(form: Form) {
        #expect(SnippetLanguageDetector.detect(form.holding("geheim")) == form.language)
        #expect(SnippetCaptureLanguage.evaluate(form.holding("geheim")) == nil)
    }

    /// The closing quote of a string over several lines opens none.
    @Test(arguments: [
        LanguageExample(.php, "<?php\n$a = \"\n  x\n\";\n$password = $b;\n$c = f($d);"),
        LanguageExample(.php, "<?php\n$password = $b;\n$c = \"\n\n\";\n$c = f($d);"),
        LanguageExample(
            .python, "from flask import Flask\npassword = \"\"\"\n\"\"\"\nname = given\nrun(name)"),
        LanguageExample(
            .ruby, "items.each do |item|\n  password = \"\n\"\n  name = given\n  run(name)\nend"),
    ])
    func aClosingQuoteOpensNoString(example: LanguageExample) {
        #expect(SnippetCaptureLanguage.evaluate(example.text) == example.language)
    }

    @Test(arguments: [
        Form(.php, "<?php\n$password = <<<EOT\n{$prefix}\n§\nEOT;"),
        Form(.php, "<?php\n$password = <<<'EOT'\n\n    ---\n    §\n    EOT;"),
        Form(.php, "<?php\n$password = <<<EOT\n---\n§"),
        ruby("password = <<~EOT\n    #{prefix}\n    §\n  EOT"),
        ruby("list <<item\n  password = <<~EOT\n    #{prefix}\n    §\n  EOT"),
    ])
    func theWholeContentOfAHeredocCounts(form: Form) {
        #expect(SnippetLanguageDetector.detect(form.holding("geheim")) == form.language)
        #expect(SnippetCaptureLanguage.evaluate(form.holding("geheim")) == nil)
    }

    @Test func aHeredocEndsAtItsLabel() {
        let code = "<?php\n$password = <<<EOT\n{$prefix}\nEOT;\n$name = $given;"
        #expect(SnippetCaptureLanguage.evaluate(code) == .php)
    }

    /// In a pattern the string in front of `=>` is compared with the credential.
    @Test(arguments: [
        LanguageExample(
            .csharp,
            "using System;\n\nnamespace Demo.App;\n\n"
                + "var a = password switch { \"geheim\" => true, _ => false };"),
        LanguageExample(
            .rust,
            "fn main() {\n    let mut x = 5;\n"
                + "    let a = match password { \"geheim\" => true, _ => false };\n}"),
        LanguageExample(.php, "<?php\n$a = match ($password) { 'geheim' => true };"),
        LanguageExample(
            .php, "<?php\n$a = match ($password) {\n    $b['x'], f(['a' => $c]), 'geheim' => 1,\n};"
        ),
        // Without the bracket nothing proves a key.
        LanguageExample(.php, "$this->run($password);\n'geheim' => $value,"),
    ])
    func aPatternIsNoKey(example: LanguageExample) {
        #expect(SnippetLanguageDetector.detect(example.text) == example.language)
        #expect(SnippetCaptureLanguage.evaluate(example.text) == nil)
    }

    @Test(arguments: [
        LanguageExample(.php, "<?php\n$a = array('user' => $user, 'password' => $password);"),
        LanguageExample(.php, "<?php\n$a = match ($b) { 1 => ['token' => $token, 'user' => $c] };"),
        LanguageExample(
            .php, "<?php\n$a = ['token' => $b[0], 'x' => f($c), 'user' => ')', 'y' => 1];"),
        LanguageExample(
            .ruby, "items.each do |item|\n  a = { 'password' => password, 'user' => user }\nend"),
        LanguageExample(
            .ruby, "items.each do |item|\n  connect('password' => password, 'user' => user)\nend"),
    ])
    func keysOfArraysAndHashesDoNotCount(example: LanguageExample) {
        #expect(SnippetCaptureLanguage.evaluate(example.text) == example.language)
    }

    @Test(arguments: [
        "$password =\n    12345678;", "$password =  \n\n    12345678;",
        "f($password = [\n    12345678]);",
        "setPassword(\n    12345678);", "$a = ['password' =>\n    12345678];",
        "$password = $given ??\n    12345678;",
    ])
    func aNumberOnTheNextLineCountsBehindAnOperatorOrBracket(line: String) {
        #expect(SnippetCaptureLanguage.evaluate("<?php\n$b = $c;\n\(line)") == nil)
    }

    @Test(arguments: [
        "$a = $password;\n12345678;", "$password = f(\n    $b, 12345678);", "$password =\n    123;",
        "$password =\n    $b +\n    12345678;", "$passwordExpiry =\n    86400;",
    ])
    func otherNumbersOnTheNextLineDoNotCount(line: String) {
        #expect(SnippetCaptureLanguage.evaluate("<?php\n$b = $c;\n\(line)") == .php)
    }

    @Test(arguments: [
        LanguageExample(.python, "from flask import Flask\npassword = given or'geheim'"),
        LanguageExample(.python, "from flask import Flask\nif password in'geheim': run()"),
        LanguageExample(.php, "<?php\nfunction password() {\n    RETURN'my secret';\n}"),
    ])
    func aQuoteBehindAKeywordOpensAString(example: LanguageExample) {
        #expect(SnippetLanguageDetector.detect(example.text) == example.language)
        #expect(SnippetCaptureLanguage.evaluate(example.text) == nil)
    }

    /// A stray quote turns strings and code around, but only on its own line.
    @Test(arguments: [
        "// a 5\" screen", "// it's the users' choice", "/* ' */", "# \"",
        "?>\n<p>Don't \" worry</p>\n<?php",
    ])
    func aStrayQuoteDoesNotHideAValue(line: String) {
        let start = "<?php\n\(line)\n$a = $b;\n"
        #expect(SnippetCaptureLanguage.evaluate(start + "$name = $given;") == .php)
        #expect(SnippetCaptureLanguage.evaluate(start + "$password = 'geheim';") == nil)
        #expect(SnippetCaptureLanguage.evaluate(start + "$password = \"geheim\";") == nil)
    }

    /// The value counts up to the fifth line behind the name; blank lines are left out.
    @Test(arguments: ["\n", "\n\n", "\n  \t\n\n", "\r\n", "\r\n\r\n"])
    func aValueCountsUpToTheFifthLineBehindTheName(lineBreak: String) {
        func code(linesBetween count: Int) -> String {
            let lines =
                ["<?php", "$password = f("] + (0..<count).map { "    $a\($0)," }
                + ["    'geheim');"]
            return lines.joined(separator: lineBreak)
        }
        #expect(SnippetCaptureLanguage.evaluate(code(linesBetween: 4)) == nil)
        #expect(SnippetCaptureLanguage.evaluate(code(linesBetween: 5)) == .php)
    }

    @Test func aValueInFrontOfTheNameCountsOnTheSameLineOnly() {
        #expect(SnippetCaptureLanguage.evaluate("<?php\nlogin('geheim', $password);") == nil)
        #expect(SnippetCaptureLanguage.evaluate("<?php\nlogin('geheim',\n    $password);") == .php)
        #expect(SnippetCaptureLanguage.evaluate("<?php\nf(1234, $password);") == .php)
    }

    /// The distance on a line does not matter.
    @Test func aValueAtTheEndOfALongLineCounts() {
        let filler = String(repeating: "$a, ", count: 5_000)
        let line = "<?php\n$b = 1;\nlogin($password, \(filler)"
        #expect(SnippetCaptureLanguage.evaluate(line + "$c);") == .php)
        #expect(SnippetCaptureLanguage.evaluate(line + "'geheim');") == nil)
    }

    /// The quote behind a prompt closes a string; what follows it must still be read.
    @Test func aPromptDoesNotHideTheAssignmentBehindIt() {
        let prompt = "from flask import Flask\nname = input(\"Password: \")\n"
        #expect(SnippetCaptureLanguage.evaluate(prompt + "password = \"\"") == .python)
        #expect(SnippetCaptureLanguage.evaluate(prompt + "password = \"geheim\"") == nil)
    }

    @Test(arguments: [
        "PASSWORD='geheim' ./scripts/test.sh --filter Core",
        "UPDATE users SET password = 'geheim' WHERE id = 1;",
        "services:\n  web:\n    image: nginx\n    environment:\n      PASSWORD: 'geheim'",
    ])
    func shellSQLAndYAMLAreNotAffected(text: String) {
        #expect(SnippetFilter.evaluate(text) != nil)
        #expect(SnippetCaptureLanguage.evaluate(text) == SnippetFilter.evaluate(text))
    }

    /// Many names, quotes and keys, and strings and brackets without an end.
    static let units: [String] = [
        "password ", "$password = ", "'password' => ", "'password' => 'hashed', ", "api_key_",
        "password = \"", "password = '", "password\n\"", "password\n'\n", "password \"\\\" ",
        "password \\\"", "\"\\n\" password ", "'$a' password ", "\"$a$b\" password ", "'<a> ",
        "password '<' ", "password \"${\" ", "password = \"'\" ", "don't ", "password don't' ",
        "password\n", "password\n\n\n", "'a'\n", "\"\"\"", "'''", "password \"\"\"\n", "#\"", "@\"",
        "password ['a'", "password $a['password']", "password a[\"b\"][", "password return[''] ",
        "{ 'token': ", "password: a, 'token': b, ", "password , '': ", "a:a:a:password,'token':",
        "password = 1234_ ", "password \"{", "\"{'a'}\" password ", "\"{'\" password ",
        "password \"{\" ", "password \"${x(\"", "\"\\(", "password `${`", "\"{\"{\"",
        "password f('token', ",
        "password =\n", "password =\n1 ", "['a' => ", "{'a' => ", "(]", "[)",
        "match{'password' => ", "password or'", "return'", "password_length = 12345 ", "123'456'",
        "1'",
        "password <<<EOT ", "password <<<EOT\n", "password = <<A\n-\n", "password = \\\"\n",
        "password = \"\\\n", "$a = \"\n", "password\n= '\n= \"\n", "\n  \"\n",
        "<<<A\nA\n", "<<A", "<< ", "-", "(", "pass", " ", "\\", "\"", "'",
    ]

    /// Long runs of one character around a name.
    static let longRuns: [String] = {
        let blanks = String(repeating: " ", count: 80)
        let backslashes = String(repeating: "\\", count: 80)
        let digits = String(repeating: "1", count: 80)
        let word = String(repeating: "a", count: 80)
        return [
            "password\(blanks)", "'token' => '\(backslashes)", "password = \(digits)x ",
            "password\n'token'\(blanks)", "password 'token'\n\(blanks)", "\(word)password",
            "password , \(word): , 'token': ", "password \(word)['token']",
            "\"\\\n", "password\n\"\\\n", "'a' \"\\\n", "password\nR\"(\n", "R\"a(\n)b\"\n",
        ]
    }()

    @Test(arguments: units + longRuns, [SnippetLanguage.php, .csharp, .cpp])
    func theCheckIsLinear(unit: String, language: SnippetLanguage) {
        func text(_ bytes: Int) -> String {
            String(repeating: unit, count: bytes / unit.utf8.count)
        }
        let size = SnippetFilter.Threshold.maximumBytes
        WorkMeter.expectLinearGrowth(
            from: text(size), to: text(2 * size),
            atMost: WorkCount(
                regions: 28_000_000, regexCharacters: 1_100_000, regexBacktracking: 200_000,
                allocatedBytes: 170_000_000)
        ) {
            _ = CodeCredentialCheck.holdsLiteralValue($0, language: language)
        }
    }
}

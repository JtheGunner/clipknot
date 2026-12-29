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

        /// - Parameter code: holds `§` where the value goes.
        init(_ language: SnippetLanguage, _ code: String) {
            self.language = language
            let parts = code.components(separatedBy: "§")
            before = parts[0]
            after = parts[1]
        }

        func holding(_ value: String) -> String { before + value + after }
        var testDescription: String { "\(language.rawValue): \(holding("§"))" }
    }

    static let arrow: [Form] = [
        Form(.php, "<?php\nreturn ['password' => '§'];"),
        Form(.php, "<?php\nreturn [\n    \"api_key\" => \"§\",\n];"),
        Form(.php, "<?php\nreturn [\n    'mail_password'              =>\n        '§',\n];"),
        Form(.php, "<?php\n$form = ['label' => \"Don't\", 'Passwort' => '§'];"),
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
        python("password: Annotated[str, Field(alias=\"pw\")] = \"§\""),
        python("password: Optional[Union[str, List[str]]] = \"§\""),
        Form(.c, "#include <stdio.h>\nchar password[MAXIMUM_PASSWORD_LENGTH] = \"§\";"),
    ]

    static let fallbacks: [Form] = [
        javascript("const password = process.env.DB_PASSWORD || '§';"),
        javascript("const password = process.env.DB_PASSWORD ?? '§';"),
        javascript("const password =\n  process.env.DB_PASSWORD ||\n  '§';"),
        javascript("const password = process.env.DB_PW2 || '§';"),
        javascript("const password = settings.read('db', true)\n  || '§';"),
        javascript("const password = isLocal ? '§' : settings.value;"),
        javascript("const password = isLocal ? '' : '§';"),
        javascript("connect({ user: 'a', password: options.db ?? '§' });"),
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
        python("password = os.environ.get(\"DB\", None) or \"§\""),
        python("password = given if given else \"§\""),
        ruby("password = ENV['DB_PASSWORD'] || '§'"),
        ruby("connect(ENV.fetch('DB_PASSWORD', '§'))"),
        ruby("connect(ENV.fetch('DB_PASSWORD') { '§' })"),
        kotlin("val password = System.getenv(\"DB_PASSWORD\") ?: \"§\""),
        kotlin("val password: String = settings.read(\"db\") ?: \"§\""),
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
        swift("let password = config[\"db\", default: \"§\"]"),
        python("password = os.environ.get(\"DB\", \"§\")"),
        python("password = env(\"DB\", default=\"§\")"),
        ruby("password = ENV.fetch('DB', '§')"),
        rust("let password = env::var(\"DB\").unwrap_or(\"§\".to_string());"),
        rust("let password = env::var(\"DB\").unwrap_or_else(|_| \"§\".to_string());"),
        Form(.php, "<?php\nreturn ['password' => env('DB', '§')];"),
    ]

    /// `if` as an expression, with the value in either branch.
    static let conditionals: [Form] = [
        kotlin("val password = if (isLocal) \"§\" else given"),
        kotlin("val password = if (isLocal) given else \"§\""),
        kotlin("val password = if (isLocal) \"\" else \"§\""),
        kotlin("val password = if (isLocal) \"§\" else { \"\" }"),
        kotlin("val password: String = if (mode.of(\"db\") == \"local\") \"§\" else given"),
        kotlin("val password =\n    if (isLocal)\n        \"§\"\n    else\n        given"),
        kotlin("val password = if (isLocal)\n    given\nelse\n    \"§\""),
        kotlin("val password = if (isLocal) { \"§\" } else { given }"),
        kotlin("val password = if (isLocal) given else if (isTest) \"§\" else other"),
        rust("let password = if is_local { \"§\" } else { given };"),
        rust("let password = if is_local { given } else { \"§\" };"),
        rust("let password: &str = if is_local { \"\" } else { \"§\" };"),
        rust("let password = if is_local {\n        \"§\"\n    } else {\n        given\n    };"),
        rust("let password = if (a || b) && c { \"§\".to_string() } else { given };"),
        rust("let password = if a { given } else if b == \"x\" { \"§\" } else { other };"),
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
        ]
        return groups.flatMap { $0 }
    }()

    @Test(arguments: forms)
    func aLiteralValueOfACredentialIsNotCaptured(form: Form) {
        // The same code without a value is captured, so it is the value that decides.
        #expect(SnippetCaptureLanguage.evaluate(form.holding("")) == form.language)
        #expect(SnippetCaptureLanguage.evaluate(form.holding("<VALUE>")) == form.language)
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
        "'access_token' => 'accessToken'", "'Authorization' => 'Bearer ' . $token",
        "'Authorization' => \"Bearer $token\"", "'fields' => ['username', 'password', 'email']",
        "'label' => str_replace('password', 'secret', $text)",
        "'sql' => \"UPDATE users SET password = '\" . $hash . \"' WHERE id = 1\"",
        "'sql' => \"UPDATE users SET password = '\" . $hash",
        "'sql' => \"UPDATE users SET password = '$hash' WHERE id = 1\"",
        "'url' => 'https://example.com/?token=' . $token",
        "'text' => 'Token: ' . $token",
        "'defined' => defined('DB_PASSWORD')",
        "'password' => $password ?? null", "'password' => $password ?? ''",
        "'password' => getenv('DB_PASSWORD') ?: ''", "'password' => $_ENV['DB_PASSWORD'] ?? ''",
        "'password' => $isNew ? 'required|min:8' : 'nullable|min:8'",
        "'password' => $input, 'title' => $title ?? 'Unknown'",
        "'class' => $token == $current ? 'active' : 'inactive'",
        "'type' => $showPassword ? 'text' : 'password'",
        "'text' => 'Token: ' . ($isValid ? 'valid' : 'invalid')",
    ])
    func harmlessPHPIsCaptured(entry: String) {
        #expect(
            SnippetCaptureLanguage.evaluate("<?php\nreturn [\n    \(entry),\n    'a' => 'b',\n];")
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
        LanguageExample(
            .python, "from flask import Flask\nname = input(\"Password: \")\nprint(\"done\")"),
        LanguageExample(.python, "from flask import Flask\npassword = os.environ[\"PASSWORD\"]"),
        LanguageExample(.python, "from flask import Flask\ndef login(password: str, name=\"a\"):"),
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
        LanguageExample(.c, "#include <stdio.h>\n#define TOKEN_LENGTH 20\nputs(\"a\");"),
        LanguageExample(
            .typescript, "interface User {\n  password: string;\n  name: string;\n}"),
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
            .swift,
            "import SwiftUI\n\nstruct Card: View {\n"
                + "  var password: String { fields[\"text\"] }\n}"),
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
    func harmlessCodeInOtherLanguagesIsCaptured(example: LanguageExample) {
        #expect(SnippetCaptureLanguage.evaluate(example.text) == example.language)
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

    /// Near misses: names without a value, open quotes and brackets, blanks and harmless values.
    static let nearMisses: [String] = [
        "'password' => ", "'password' => 'hashed', ", "password: String ", "password = \"",
        "define('DB_PASSWORD', ", "$config['password'", "\"Password: \" ", "api_key_",
        "#define ", "pass", "-", "(",
        "Password { get; set; } = ", "Password { get; ", "password {", "password: String { return ",
        "password: Annotated[str, ", "password: a[b[c[", "password: Map<String, ", "password: a, ",
        "$password ?? ", "$password ?? '' ", "password = x || ", "password = x ?? '' ",
        "password = f(a(b(", "password = (x ? '' : ", "password: x ? ", "password = x\n || ",
        "getenv('DB_PASSWORD') ?: ", "os.environ.get('DB_PASSWORD', ", "password)))",
        "password = [",
        "password = 1234_ ",
        "config['password', default: ", "config['password', default: '' ", "password, ",
        "password = a.unwrap_or(", "password = c['a', default: ",
        "password = env('DB', ", "password = env(",
        "password = if ", "if ", "password = if (", "password = if (a) ", "password = if (a) '' ",
        "password = if a { ", "password = if a { '' } else { ", "password = if a { b } else ",
        "password = if a { {b} ", "password = if a then ",
        "password: String = if a {{ ", "password = if a {}\n",
        "password = if (a)\n", "password = if a\nelse\n", "{ if ", "else ",
    ]

    /// Long runs of one character around a name.
    static let longRuns: [String] = {
        let blanks = String(repeating: " ", count: 80)
        let backslashes = String(repeating: "\\", count: 80)
        let digits = String(repeating: "1", count: 80)
        return [
            "password\(blanks)", "'token' => '\(backslashes)", "password = \(digits)x ",
            "password = x\(blanks)?", "password: a\(blanks)",
            "password = if (a)\(blanks)", "password = if a {\(blanks)",
            "password = if " + String(repeating: "if ", count: 80),
            "password = if " + String(repeating: "(if ", count: 80),
            "password = if " + String(repeating: "{ if a ", count: 80),
            "password = if a { " + String(repeating: "if b ", count: 80) + "} ",
        ]
    }()

    @Test(arguments: nearMisses + longRuns)
    func theCheckIsLinear(unit: String) {
        func text(_ bytes: Int) -> String {
            String(repeating: unit, count: bytes / unit.utf8.count)
        }
        let size = SnippetFilter.Threshold.maximumBytes
        PerformanceBudget.expectLinearGrowth(from: text(size), to: text(2 * size)) {
            _ = CodeCredentialCheck.holdsLiteralValue($0)
        }
    }
}

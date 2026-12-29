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

    @Test(arguments: arrow + calls + typed + plain)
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
    ])
    func harmlessPHPIsCaptured(entry: String) {
        #expect(
            SnippetCaptureLanguage.evaluate("<?php\nreturn [\n    \(entry),\n    'a' => 'b',\n];")
                == .php)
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

    /// Text full of near misses: names without a value, open quotes, blanks and harmless values.
    @Test(arguments: [
        "'password' => ", "'password' => 'hashed', ", "password: String ", "password = \"",
        "define('DB_PASSWORD', ", "$config['password'", "\"Password: \" ", "api_key_",
        "password" + String(repeating: " ", count: 80),
        "'token' => '" + String(repeating: "\\", count: 80),
        "#define ", "pass", "-", "(",
    ])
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

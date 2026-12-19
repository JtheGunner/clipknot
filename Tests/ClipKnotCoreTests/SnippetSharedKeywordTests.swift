import Foundation
import Testing

@testable import ClipKnotCore

/// Keywords that two languages share, and names that only start like a keyword.
@Suite struct SnippetSharedKeywordTests {
    @Test(
        arguments: [
            // PowerShell constants and PHP variables
            ("$type = $nullable ? 1 : 2;", [SnippetLanguage.php, .plaintext]),
            ("$count = $falsePositives + 1;", [.php, .plaintext]),
            ("$a = $trueValue;", [.php, .plaintext]),
            ("$type = $nullable ? 1 : 2;\n$this->run();", [.php]),
            ("$a = $null", [.powershell]),
            ("$a = $true;", [.powershell]),
            ("$path = $env:PATH", [.powershell]),
            // `any` in Swift and TypeScript
            ("var store: any Store = MemoryStore()", [.swift, .plaintext]),
            ("var store: any (Store & Sendable) = MemoryStore()", [.swift, .plaintext]),
            ("let store: any Store = MemoryStore()", [.swift, .plaintext]),
            ("import Foundation\nvar store: any Store = MemoryStore()", [.swift]),
            ("let x: any = 1;", [.typescript]),
            ("var x: any = 1;", [.typescript]),
            ("var x: any[] = [];", [.typescript]),
            ("var x: string | null = null;", [.typescript]),
            ("let a: any[] = [];", [.typescript]),
            ("interface A {\n  a: any[];\n}", [.typescript]),
            ("const f = (x: any) => x;", [.typescript]),
            // String interpolation in Swift and jq
            ("for f in *.json; do\n  jq -r '\"\\(.name) \\(.id)\"' \"$f\"\ndone", [.plaintext]),
            (".[] | \"\\(.name)\"", [.plaintext]),
            ("for f in *; do\n  jq '\"\\(length) items\"' \"$f\"\ndone", [.plaintext]),
            ("\"\\(name)\"", [.swift]),
            ("print(\"Hi \\(user.name)\")", [.swift]),
            ("let s = \"\\(count) items\"", [.swift]),
            // `import os` in Python and Swift
            ("import os", [.python]),
            ("import Foundation\nimport os", [.swift]),
            ("import os\nimport SwiftUI", [.swift]),
            ("import os.log\nimport Foundation", [.swift]),
            (
                "import os\n\nlet logger = Logger(subsystem: \"a\", category: \"b\")",
                [.swift, .plaintext]
            ),
            ("import os\n\nname = os.getcwd()", [.python]),
            // Names that start like `function`
            ("functionBuilder(items) {\n}", [.plaintext]),
            ("function add(a, b) {\n}", [.javascript]),
            ("function(a) {\n}", [.javascript]),
            // `package` with `var` and `const` in Go and Kotlin
            ("package demo\n\nconst val MAX = 5", [.kotlin]),
            ("package demo\n\nvar count: Int = 0", [.kotlin, .plaintext]),
            ("package demo\n\nvar count = 0", [.kotlin, .go, .plaintext]),
            ("package demo\n\nvar count int = 0", [.go]),
            ("package demo\n\nconst limit = 5", [.go]),
            // `sealed class` in C# and Kotlin
            ("sealed class Cache {\n}", [.csharp, .kotlin, .plaintext]),
            ("using System;\nsealed class Cache {\n}", [.csharp]),
            ("sealed class Result {\n    data class Ok(val value: Int) : Result()\n}", [.kotlin]),
            ("sealed class Shape(val name: String)", [.kotlin]),
            // `System.out` in Java and Kotlin
            ("fun main() {\n    System.out.println(\"hi\")\n}", [.kotlin]),
            ("System.out.println(\"hi\");", [.java]),
            ("System.out.printf(\n    \"%d\", 1);", [.java]),
            // Closures in Ruby and Rust
            ("fn adder() -> impl Fn(i32) -> i32 { |x| x + 1 }", [.rust]),
            ("items.map { |item| item.name }", [.ruby]),
            // `Option` and `const` in Rust and TypeScript
            ("const user: Option<User> = some(ada);", [.typescript, .javascript, .plaintext]),
            ("let name: Option<string> = none;", [.typescript, .javascript, .plaintext]),
            ("const MAX: usize = 5;", [.rust]),
            ("let name: Option<String> = None;", [.rust]),
            // Instance variables in Ruby and lists in Perl
            ("class Cart\n  def total\n    @sum = (a + b) * 2\n  end\nend", [.ruby]),
            ("@names = ('a', 'b');\n$user->save();", [.plaintext]),
            ("@names = (\n  'a',\n);\n$user->save();", [.plaintext]),
            // Base classes in C++ and Swift
            ("#include <vector>\nstruct Window : View {\n};", [.cpp]),
            ("struct Card: View {\n}", [.swift]),
            // Delegates in Kotlin and computed properties in Swift
            (
                "var selected: String? by remember { mutableStateOf(null) }",
                [.kotlin, .plaintext]
            ),
            ("var names: List<String> by lazy { load() }", [.kotlin, .plaintext]),
            ("var title: String { name }", [.swift]),
            // Error checks in Go and Swift
            (
                "URLSession.shared.dataTask(with: url) { data, response, err in\n    if err != nil {\n"
                    + "        print(err!)\n        return\n    }\n}",
                [.swift, .plaintext]
            ),
            ("if err != nil {\n\treturn err\n}", [.go]),
            ("if err != nil {\n\treturn nil, fmt.Errorf(\"load: %w\", err)\n}", [.go]),
            ("if err != nil {\n\tlog.Fatal(err)\n}", [.go]),
            ("data, err := load()\nif err != nil {\n\tretry()\n}", [.go]),
            // Lambdas in C# and JavaScript
            ("var greet = () => Console.WriteLine(\"Hi\");", [.csharp, .plaintext]),
            ("const greet = () => run();", [.javascript]),
            ("var add = (a, b) => a + b;", [.javascript]),
            // Pairs that were fine already
            ("public sealed class Cache\n{\n    public int Size { get; set; }\n}", [.csharp]),
            ("if let Some(x) = find(1) {\n    println!(\"{}\", x);\n}", [.rust]),
            ("foreach ($rows as $row) {\n}", [.php]),
            ("foreach ($row in $rows) {\n    Write-Host $row\n}", [.powershell]),
            ("foreach (var row in rows) {\n}", [.csharp]),
            ("import { a } from \"b\";\nasync function run() {\n}", [.javascript]),
            ("class Foo(Bar):\n    def run(self):\n        pass", [.python]),
            ("require 'config.php';\n$app->run();", [.php]),
            ("const name = 'a';", [.javascript]),
            ("let total: i32 = 5;", [.rust]),
            ("import java.util.List;", [.java]),
            ("import kotlin.math.max", [.kotlin]),
            ("import \"fmt\"", [.plaintext]),
            ("constructor(private val name: String) {\n}", [.kotlin, .plaintext]),
            ("constructor(private name: string) {\n}", [.typescript]),
            ("declare(strict_types=1);\n$a->run();", [.php]),
            ("raise ArgumentError, \"x\"\nputs \"a\"", [.ruby]),
            ("if ! grep -q a b; then\n  echo \"x\"\nfi", [.plaintext, .shell]),
        ] as [(String, [SnippetLanguage])])
    func sharedWordsDoNotDecide(text: String, allowed: [SnippetLanguage]) {
        let language = SnippetLanguageDetector.suggestion(for: text)
        #expect(allowed.contains(language), "\(language)")
    }

    @Test(
        .serialized,
        arguments: [
            "import os\n", "let ", "$a = $null", "\\(a", "\"\\(a) ", "jq ", "var a: any ",
            "package a\n", "System.out.print", "@a = (", "fn a { |", "/*\n", "/* */\n", "/** ",
            "# [a](https://a)\n", "\"\"\"\n[a](b", "=begin\n",
        ])
    func hostileKeywordsStayFast(unit: String) {
        let long = String(
            repeating: unit, count: SnippetFilter.Threshold.maximumBytes / unit.utf8.count)
        let line = String(
            repeating: unit.filter { $0 != "\n" },
            count: SnippetLanguageDetector.maximumLineLength / unit.utf8.count)
        let wide = String(repeating: line + "\n", count: 60)
        let started = Date()

        for text in [long, wide] { _ = SnippetLanguageDetector.detect(text) }

        #expect(Date().timeIntervalSince(started) < PerformanceBudget.limit(0.5))
    }
}

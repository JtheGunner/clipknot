import Foundation
import Testing

@testable import ClipKnotCore

/// Texts that once got the wrong language.
@Suite struct SnippetKnownMistakeTests {
    private static let nestedYAML =
        "metadata:\n  labels:\n"
        + (1...30).map { "    key\($0): value\($0)" }.joined(separator: "\n")

    // MARK: - TypeScript

    @Test(arguments: [
        "const [name, setName] = useState<string>('');",
        "const [user, setUser] = useState<User | null>(null);",
        "const items = new Map<string, number>();\nconst names = load<string[]>();",
        "const user = data as User;",
        "const user = JSON.parse(\"{}\") as User;",
        "const sizes = [\"s\", \"m\"] as const;",
        "const { id } = data as Item<string>;",
        "let count = useRef<number>(0);",
    ])
    func aTypeArgumentOrCastIsTypeScript(text: String) {
        #expect(SnippetLanguageDetector.detect(text) == .typescript)
    }

    @Test(arguments: [
        ("const a = 1; // known as User\nconst b = 2;", SnippetLanguage.javascript),
        ("const a = \"sold as New\";", .javascript),
        ("const ok = a < b && c > (d);", .javascript),
        ("let items = Array<String>()\nguard let first = items.first else { return }", .swift),
        ("using System.Linq;\nvar items = new List<string>();", .csharp),
        ("#include <vector>\nconst auto a = static_cast<int>(b);", .cpp),
    ])
    func otherLanguagesWithTheSameWordsKeepTheirs(text: String, expected: SnippetLanguage) {
        #expect(SnippetLanguageDetector.detect(text) == expected)
    }

    // MARK: - Strings over several lines

    @Test(
        arguments: [
            (
                "function body() {\n  return `\n- [ ] one\n- [x] two\n`;\n}\nmodule.exports = body;",
                .javascript
            ),
            ("return `\n- [ ] one\n- [x] two\n`;", .plaintext),
            ("if (a) return \"\nimport os\n\";", .plaintext),
            ("var sql = @\"\nimport os\nimport sys\n\";", .plaintext),
            ("string html = $@\"\nimport os\n\";", .plaintext),
            ("string html = @$\"\nimport os\n\";", .plaintext),
            ("Console.WriteLine(@\"\nconst a = 1;\n\");", .csharp),
            ("Console.WriteLine(@\"say \"\"hi\"\"\nconst a = 1;\n\");", .csharp),
            ("Console.WriteLine(@\"C:\\\");\nConsole.WriteLine(\"b\");", .csharp),
            ("return @\"\nimport os\n\";", .plaintext),
            ("let text = r#\"\nconst a = 1;\n\"#;", .plaintext),
            ("let text = r##\"\n- [ ] \"# one\n\"##;", .plaintext),
            ("fn main() {\n    let text = br#\"\nconst a = 1;\n\"#;\n}", .rust),
            ("let mut a = r#\"say \"hi\" \"#;\nprintln!(\"{a}\");", .rust),
            ("echo \"\nimport os\n\"", .plaintext),
            ("echo -e \"\n- [ ] one\n\"", .plaintext),
            ("print \"\nimport os\n\"", .plaintext),
            ("<?php\necho \"\n- [ ] one\n\";", .php),
            ("jq -r '\n  .items[]\n  | \"\\(length)\"\n' data.json", .plaintext),
            ("curl -s https://example.com | jq '\n  \"\\(length)\"\n'", .plaintext),
        ] as [(String, SnippetLanguage)])
    func theTextOfAStringIsNoEvidence(text: String, expected: SnippetLanguage) {
        #expect(SnippetLanguageDetector.suggestion(for: text) == expected)
    }

    /// The same words in front of a lone quote hide nothing.
    @Test(arguments: [
        ("We print \"open\n\n- [ ] one", SnippetLanguage.markdown),
        ("echo \"open\nimport os", .python),
        ("a = @\"open\nimport os", .python),
        ("a = r#\"open\nimport os", .python),
    ])
    func aLoneQuoteHidesNothing(text: String, expected: SnippetLanguage) {
        #expect(SnippetLanguageDetector.detect(text) == expected)
    }

    // MARK: - Heredocs

    // Typed on its own: inside `@Test` the compiler of Xcode 27.3 gives up on the expression.
    private static let heredocs: [String] = [
        "cat > app.yaml <<EOF\n" + nestedYAML + "\nEOF",
        "set -e\ncat > app.yaml <<EOF\n" + nestedYAML + "\nEOF",
        "mycli <<EOF\n" + nestedYAML + "\nEOF",
        "mycli <<eof\nimport os\neof",
        "mycli load <<'my-end'\nimport os\nmy-end",
    ]

    @Test(arguments: heredocs)
    func theBodyOfAHeredocIsNoEvidence(text: String) {
        #expect(SnippetLanguageDetector.suggestion(for: text) == .plaintext)
    }

    @Test func aHeredocInsideAYAMLFileKeepsItsLanguage() {
        let text =
            "on: push\njobs:\n  build:\n    steps:\n      - run: |\n"
            + "          cat > a.txt <<EOF\n          b\n          EOF"

        #expect(SnippetLanguageDetector.detect(text) == .yaml)
        #expect(SnippetLanguageDetector.detect(Self.nestedYAML) == .yaml)
    }

    @Test func aShiftWithoutAnEndIsNoHeredoc() {
        #expect(SnippetLanguageDetector.detect("total <<width\nimport os") == .python)
    }

    // MARK: - Documents

    @Test(arguments: [
        "SECOND\nimport os",
        "Setup:\n\nimport os",
        "# Title\n\nSee [docs](https://example.com).\n\nimport os\nimport sys\nprint(f\"a\")\nx = 1",
        "<div align=\"center\">\n  <h1>Tool</h1>\n  <p>Fast</p>\n</div>\n\nA small tool for teams.",
        "<h1 align=\"center\">Tool</h1>\n\nInstall it with Homebrew.",
        "<p>\nimport os\nimport sys",
        "<p>\nconst a = 1;",
        "<div class=\"a\">\nconst a = 1;",
    ])
    func aDocumentWithCodeHasNoLanguage(text: String) {
        #expect(SnippetLanguageDetector.suggestion(for: text) == .plaintext)
    }

    @Test(arguments: [
        ("SECOND\nimport os\nimport sys", SnippetLanguage.python),
        ("# Title\n\ntext = \"[docs](https://example.com)\"\nimport os", .python),
        ("# Title\n\nSee [docs](https://example.com).\n\n```py\nimport os\n```", .markdown),
        ("<p>\nRun this:\n\n```py\nimport os\n```", .markdown),
        ("<div align=\"center\">\n  <p>Fast</p>\n</div>", .html),
        ("<p>Fast</p>\nA small tool for teams.", .html),
        ("<script>\nconst a = 1;", .javascript),
    ])
    func similarTextsKeepTheirLanguage(text: String, expected: SnippetLanguage) {
        #expect(SnippetLanguageDetector.detect(text) == expected)
    }

    // MARK: - PHP

    @Test(arguments: [
        "<p><?= $name ?></p>", "<?= $name ?>", "<a href=\"<?= url('/') ?>\">Home</a>",
        "<ul>\n  <?= $items ?>\n</ul>",
    ])
    func theShortTagIsPHP(text: String) {
        #expect(SnippetLanguageDetector.detect(text) == .php)
    }

    @Test(arguments: ["The tag <?= $name ?> prints a value.", "<p>Use `<?= $name ?>` here.</p>"])
    func aMentionedShortTagIsNoPHP(text: String) {
        #expect(SnippetLanguageDetector.detect(text) != .php)
    }

    // MARK: - Limits

    /// `SnippetFilter` decides first and also controls automatic capture, so this stays.
    @Test(arguments: ["export = Math.max;", "export default settings;"])
    func exportStaysShell(text: String) {
        #expect(SnippetLanguageDetector.detect(text) == .shell)
        #expect(SnippetFilter.evaluate(text) == .shell)
    }

    @Test(
        .serialized,
        arguments: [
            "a = @\"", "a = @\"\n", "a = @\"\"", "r#\"", "a = r#\"\n", "r##\"\"# ", "echo \"\n",
            "return `", "return -a ", "jq '", "jq '\n", "jq a | ", "<?=", "<?= ", "<p>a<?=a",
            "a <<b\n", "a b ", "[a](/b) ", "[a](", "# a\n[a](/b)\n", "const a = b<c ",
            "const a = b as ", "const a = b as C<", "const [a", "<p align=", "print -a\"",
        ])
    func hostileTextsStayFast(unit: String) {
        let long = String(
            repeating: unit, count: SnippetFilter.Threshold.maximumBytes / unit.utf8.count)
        let line = String(
            repeating: unit.filter { $0 != "\n" },
            count: SnippetLanguageDetector.maximumLineLength / unit.utf8.count)
        let wide = String(repeating: line + "\n", count: 60)
        let started = Date()

        for text in [long, wide, "# a\n" + wide] { _ = SnippetLanguageDetector.detect(text) }

        #expect(Date().timeIntervalSince(started) < PerformanceBudget.limit(0.5))
    }
}

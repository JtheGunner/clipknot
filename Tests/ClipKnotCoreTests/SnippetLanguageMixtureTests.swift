import Foundation
import Testing

@testable import ClipKnotCore

/// Texts with a part that proves one language and something else around it. The part must not
/// decide for the whole text.
@Suite struct SnippetLanguageMixtureTests {
    private static let python = "def add(a, b):\n    return a + b"
    private static let header = "<div align=\"center\">\n  <img src=\"logo.png\">\n</div>"

    @Test(arguments: [
        "\(header)\n\nRun this:\n\n```sh\nmake all\n```",
        "\(header)\n\n```html\n<p>Hi</p>\n```\n\nDone.",
        "<!-- badges -->\n" + "\(header)\n\n| a | b |\n|---|---|\n| 1 | 2 |",
    ])
    func markdownBelowAnElementIsMarkdown(text: String) {
        #expect(SnippetLanguageDetector.detect(text) == .markdown)
    }

    @Test(arguments: [
        // HTML first
        "<p>Hi</p>\n\(python)",
        "<!DOCTYPE html>\n<html>\n<body>Hi</body>\n</html>\n\(python)",
        "<p>Hi</p>\n<br>\nlet mut x = 5;",
        "<p>Hi\n<p>you\n\(python)",
        "<ul>\n<li>a\n<li>b\n</ul>\n\(python)",
        "<div><p>Hi</div>\n\(python)",
        "<p>Hi</p>\nSELECT id FROM users;",
        "<p>Hi</p>\n{\"a\": 1}",
        "<p>Hi</p>\n[server]\nport = 1",
        "<p>Hi</p>\nuse strict;",
        "<p>Hi</p>\n## Setup\n\(python)",
        "\(header)\n\n## Setup",
        // XML first
        "<note><to>Ada</to></note>\n\(python)",
        "<?xml version=\"1.0\"?>\n<note>\n  <to>Ada</to>\n</note>\n\n\(python)",
        "<note><to>Ada</to></note>\nSELECT id FROM users;",
        "<note><to>Ada</to></note>\nsee you",
        // Markup last
        "\(python)\n\n<p>Hi</p>",
        "\(python)\n\n<note>\n  <to>Ada</to>\n</note>",
        // PHP
        "\(python)\n\n<?php\necho 'hi';",
        "<?php echo 'hi'; ?>\n\(python)",
        "<?php echo 'hi'; ?>\n<p>Hi</p>\n\(python)",
        // Markdown
        "```js\nconst a = 1;\n```\n\(python)",
        "```js\nconst a = 1;\n```\nSELECT id FROM users;",
        // Dockerfile and configuration files
        "FROM node:20\n\(python)",
        "FROM node:20\nSELECT id FROM users;",
        "FROM node:20\n\n[server]\nport = 1",
        "FROM node:20\nthis is the image we use",
        "[server]\nport = 1\n\(python)",
        "[server]\nport = 1\n\nSELECT id FROM users;",
        "[server]\nport = 1\n<p>Hi</p>",
        // JSON
        "{\"a\": 1}\n\(python)\n" + "let mut x = 5;",
    ])
    func unrelatedLanguagesNextToEachOtherProveNothing(text: String) {
        #expect(SnippetLanguageDetector.suggestion(for: text) == .plaintext)
    }

    @Test(arguments: [
        ("<script>\nconst x = 1;\nif (a<b) { run(); }\n</script>\n<p>Hi</p>", SnippetLanguage.html),
        ("<div>\n<style>\na { color: red; }\n</style>\n</div>", .html),
        ("<SCRIPT>\nconst x = 1;\n</SCRIPT>\n<p>Hi</p>", .html),
        ("<html>\n<head>\n<script>\nconst x = 1;", .html),
        ("<p>One\n<p>Two", .html),
        ("<p>Hi</p>\nHello there", .html),
        ("<b>Note</b> and <i>more</i>\n<br>\nbye", .html),
        ("<pre>\n\(python)\n</pre>", .html),
        ("<rss>\n<link>a</link>\n<code>\n\(python)\n</code>\n</rss>", .xml),
        ("<link>\n  <item>1</item>\n</link>", .xml),
        ("<svg width=\"9\">\n  <path d=\"M0 0\"/>\n</svg>", .xml),
        ("<?php $a = 1; ?>\n<script>\nconst x = 1;\n</script>\n<p>Hi</p>", .php),
        ("<p><?php echo $name; ?></p>", .php),
        ("FROM node:20\nRUN npm ci && \\\n    npm test\nUSER node\nONBUILD RUN ls", .dockerfile),
        ("FROM node:20\nRUN <<EOF\nnpm ci\nnpm test\nEOF\nCMD [\"node\"]", .dockerfile),
        ("const a = 1;\nconst b = (\n<p>Hi</p>\n);", .javascript),
    ])
    func embeddedLanguagesStayPartOfTheirContainer(text: String, expected: SnippetLanguage) {
        #expect(SnippetLanguageDetector.detect(text) == expected)
    }

    @Test(arguments: [
        ("$name = \"demo\";", SnippetLanguage.plaintext),
        ("$count = 5;\n$total = $count + 1;", .plaintext),
        ("function add($a, $b) {\n    return $a + $b\n}", .plaintext),
        ("$name = \"demo\";\nGet-ChildItem -Path $name;\nWrite-Host \"done\";", .powershell),
        ("$name = \"demo\";\necho $this->title;\n$this->run($name);", .php),
        ("$rows = array(1, 2);\nforeach ($rows as $row) {\n    echo $row;\n}", .php),
        ("function add(int $a, int $b): int {\n    return $a + $b;\n}", .php),
    ])
    func dollarVariablesAloneAreNoPHP(text: String, expected: SnippetLanguage) {
        #expect(SnippetLanguageDetector.suggestion(for: text) == expected)
    }

    @Test(arguments: [
        "$ids = [1];",
        "$x = [FOO];",
        "$a = [1, 2];",
        "$a = [FOO, BAR];",
        "$a = [1] + $b;",
        "$a = [FOO] + $b;",
        "$a = [FOO] ?: $b;",
        "$a = [FOO] == $b;",
        "$a = [FOO][0];",
        "$a = [FOO][BAR];",
        "$a = [[FOO], [BAR]];",
        "$a = [1]",
        "$a = [FOO]",
    ])
    func arraysOfPHPAreNoPowerShell(text: String) {
        let language = SnippetLanguageDetector.suggestion(for: text)
        #expect([.php, .plaintext].contains(language), "\(language)")
    }

    @Test(arguments: [
        "$x = [int]5",
        "$x = [int] $y",
        "$x = [string]$y;",
        "$d = [datetime]\"2026-01-01\"",
        "$d = [datetime]'2026-01-01'",
        "$r = [math]::Round($y)",
        "$r = [int][math]::Floor($y)",
        "$m = [int]::MaxValue",
        "$o = [PSCustomObject]@{\n    Name = 'a'\n}",
        "$f = [xml](Get-Content a.xml)",
        "$s = [scriptblock]{ 1 }",
    ])
    func castsAndStaticMembersArePowerShell(text: String) {
        #expect(SnippetLanguageDetector.detect(text) == .powershell)
    }

    /// The text of a string that spans several lines belongs to the program around it.
    @Test(
        arguments: [
            (
                "const Card = styled.div`\n  padding: 4px;\n  @media (max-width: 600px) {\n"
                    + "    padding: 0;\n  }\n`;",
                [SnippetLanguage.javascript, .plaintext]
            ),
            (
                "const Card = styled.div`\n  .title {\n    color: red;\n  }\n`;",
                [.javascript, .plaintext]
            ),
            ("const card = css`\n  .title {\n    color: red;\n  }\n`;", [.javascript]),
            ("$html = <<<HTML\n<script>\nconst a = 1;\n</script>\nHTML;", [.php, .plaintext]),
            (
                "$html = <<<HTML\n<script>\nconst a = 1;\n</script>\nHTML;\n$this->show($html);",
                [.php]
            ),
            ("const body = `## Todo\n- [ ] Tests\n`;", [.javascript]),
            ("$body = \"## Todo\n- [ ] Tests\n\";", [.php, .plaintext]),
            ("$body = '## Todo\n- [ ] Tests\n';", [.php, .plaintext]),
            ("$body = \"## Todo\n- [ ] Tests\n\";\n$this->send($body);", [.php]),
            ("show(\"| a | b |\n|---|---|\n| 1 | 2 |\", 1);", [.plaintext]),
            ("const a = `${x ? `\n- [ ] y` : \"\"}\n- [ ] z\n`;", [.javascript]),
            ("const page = `\n<?php echo 1; ?>\n`;", [.javascript]),
            ("const page = `\n<p>Hi</p>\n`;", [.javascript]),
            ("const a = `import os\nimport sys\n`;", [.javascript]),
            ("code = \"\"\"\nconst a = 1;\n\"\"\"\nimport os", [.python]),
            ("code = \"\"\"const a = 1;\nconst b = 2;\"\"\"\nimport os", [.python]),
            ("class Job:\n    \"\"\"Runs\n    const a = 1;\n    \"\"\"", [.python]),
            ("[a]\nb = \"\"\"\nconst a = 1;\n\"\"\"", [.toml]),
            ("require 'set'\ntext = <<~JS\n  const a = 1;\nJS", [.ruby]),
            ("const a = `x ${b} y`;\nconst c = `z`;", [.javascript]),
            ("console.log(`a\nb`); const d = `c\n- [ ] d`;", [.javascript]),
        ] as [(String, [SnippetLanguage])])
    func theTextOfAStringIsNoEvidence(text: String, allowed: [SnippetLanguage]) {
        let language = SnippetLanguageDetector.suggestion(for: text)
        #expect(allowed.contains(language), "\(language)")
    }

    /// A quote without a partner must not hide what follows.
    @Test(arguments: [
        ("// don't use `this\nconst a = 1;", SnippetLanguage.javascript),
        ("const a = `${open\nconst b = 1;", .javascript),
        ("x = \"\"\"open\nimport os", .python),
        ("const a = 1; // it's \"open\nconst b = 2;", .javascript),
        ("const q = /\"/;\nconst a = 1;", .javascript),
        ("# it's = \"open\nimport os", .python),
        ("x = \"open\nimport os\ny = \"z\"", .python),
        ("x = '''open\nimport os", .python),
        ("$a = \"C:\\\"\nGet-ChildItem -Path \"C:\\Temp\"", .powershell),
        ("fn first<'a>(x: &'a str) -> &'a str {\n    x\n}\nlet mut y = 'a';", .rust),
        ("impl<'a> Reader<'a> {\n    fn run(&'a self) {\n    }\n}", .rust),
        ("char q = '\"';\nint main(void) {\n}", .c),
        ("Use the `foo command, it's = `good\n\n- [ ] one\n- [ ] two", .markdown),
        ("Don't: \"open\n\n```js\nconst a = 1;\n```", .markdown),
        ("Example: `a`\n\n```js\nconst a = `\n```\n\n- [ ] `b`", .markdown),
        ("A 5\" pipe and a \"\"\" mark\n\n- [ ] one", .markdown),
        ("| `a` | \"b |\n|---|---|\n| 'c | d |", .markdown),
    ])
    func anUnbalancedQuoteHidesNothing(text: String, expected: SnippetLanguage) {
        #expect(SnippetLanguageDetector.detect(text) == expected)
    }

    @Test(
        .serialized,
        arguments: [
            "a = `${ ", "a = `\n", "a = \"", "a = \"\n", "= '", "\"\"\" x ", "'''\n", "a`b\n",
            "a = \"\\", "= <<~A\n", "a = `b`;\n", "(`", "{`${{\n", "a = \"b\n\"; ",
        ])
    func hostileStringsStayFast(unit: String) {
        let line = String(
            repeating: unit.filter { $0 != "\n" },
            count: SnippetLanguageDetector.maximumLineLength / unit.utf8.count)
        // A text longer than a snippet may be is not looked at, so half of it is compared with all.
        func texts(_ half: Int) -> [String] {
            let long = String(
                repeating: unit,
                count: SnippetFilter.Threshold.maximumBytes / 2 * half / unit.utf8.count)
            let wide = String(repeating: line + "\n", count: 30 * half)
            return [long, wide, "<p>a</p>\n" + wide]
        }

        WorkMeter.expectLinearGrowth(
            from: texts(1), to: texts(2),
            atMost: WorkCount(
                regions: 62_000_000, regexCharacters: 14_000_000, regexBacktracking: 590_000,
                allocatedBytes: 500_000_000)
        ) { texts in
            for text in texts { _ = SnippetLanguageDetector.detect(text) }
        }
    }

    @Test(
        .serialized,
        arguments: [
            "<p>", "</p>", "<p></b>", "<script>", "<p>x</p>\n", "x <p>\n", "<?php ?>",
            "<?php echo; ",
            "<note></note>", "<note>\n", "</a>\n", "FROM a:b\n", "RUN <<A\n", "```js\n",
            "$a = [b]", "$a = [b][b]\n",
        ])
    func hostileMixturesStayFast(unit: String) {
        // A text longer than a snippet may be is not looked at, so half of it is compared with all.
        func texts(_ half: Int) -> [String] {
            let count = (SnippetFilter.Threshold.maximumBytes - 10) / 2 * half / unit.utf8.count
            let long = String(repeating: unit, count: count)
            let nested =
                String(repeating: "<p>", count: 2_500 * half)
                + String(repeating: "</b>", count: 2_000 * half)
            return [long, "<p>" + long, "<p/>\n" + long, nested]
        }

        WorkMeter.expectLinearGrowth(
            from: texts(1), to: texts(2),
            atMost: WorkCount(
                regions: 40_000_000, regexCharacters: 8_600_000, regexBacktracking: 400_000,
                allocatedBytes: 310_000_000)
        ) { texts in
            for text in texts { _ = SnippetLanguageDetector.detect(text) }
        }
    }
}

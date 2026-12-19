import Foundation
import Testing

@testable import ClipKnotCore

/// Only a fenced block, a table or a task list proves Markdown. Headings, lists, links and bold
/// words also occur in notes, comments and code.
@Suite struct SnippetMarkdownTests {
    private static let link = "[the guide](https://example.com/guide)"
    private static let header = "<div align=\"center\">\n  <img src=\"logo.png\">\n</div>"

    @Test(arguments: [
        "Run:\n\n```\nmake\n```",
        "~~~sh\nmake all\n~~~",
        "# Title\n\n| a | b |\n|:---|---:|\n| 1 | 2 |",
        "a | b\n--- | ---\n1 | 2",
        "* [ ] one\n* [X] two",
        "+ [x] one",
        "- [ ] **Bold** task\n- [ ] - dash",
        "- [ ] `x` + [link](./a.md)",
        "Example:\n\n```js\n/**\n * Adds, see \(link).\n */\nfunction add(a, b) {\n}\n```",
        "Example:\n\n```js\n/**\n * Adds\n```\n\n## Next\n\n* one */",
        "Example:\n\n```python\nhelp = \"\"\"\n```\n\n- [ ] one\n\nMore \"\"\" here",
        "/* is a glob\n\n- [ ] one",
    ])
    func aStrongSignIsMarkdown(text: String) {
        #expect(SnippetLanguageDetector.detect(text) == .markdown)
    }

    @Test(arguments: [
        "# Setup\n\nInstall the tool first. See the [guide](https://example.com/guide).\n\n- one\n- two",
        "## Setup\n\n* one\n* two",
        "* see \(link)\n* two",
        " * see \(link)\n * two",
        "# \(link)\n\nA short text.",
        "# Setup\n\nSee \(link).",
        "/* is a glob\n\n## Setup\n\n* one\n* two",
        "## Setup\n\n**Important:** read \(link).",
        // Below an element
        "\(header)\n\n## Setup\n\nInstall it first.\n\n- one\n- two",
        "\(header)\n\n## Setup\n\nSee the [guide](https://example.com/guide).",
        "\(header)\n\n# Title\n\n- one\n- two",
        "\(header)\n\n# Title\n\nSome text.",
        "\(header)\n\nSee \(link).",
        "\(header)\n\n**Fast** and small.",
        "\(header)\n\nStart with `<?php echo 1;` here.\n\n## Setup\n\n- one",
        "<Note>Read this</Note>\n\n## Setup\n\n- one\n- two",
        // Next to a line of code
        "## Setup\n\nSee \(link).\n\nimport os",
        "## Setup\n\n- one\n- two\n\nimport os",
        "## Usage\n\nimport os\nprint(os.getcwd())\n\n## License\n\n[MIT](./LICENSE)",
        "## Usage\n\n- call run()\n- call stop()\n\nconst a = run();\nconst b = stop();\nconst c = 1;",
        "## Setup\n\nSee \(link) and [more](./more.md).\n\nconst a = 1;",
    ])
    func headingsListsAndLinksAloneArePlaintext(text: String) {
        #expect(SnippetLanguageDetector.suggestion(for: text) == .plaintext)
    }

    @Test(arguments: [
        ("# Compute the total\n\ntotal = (\n    first\n    + second\n)", SnippetLanguage.plaintext),
        ("# Compute the total\n\nimport os\n\ntotal = (\n    first\n    + second\n)", .python),
        ("return handlers[type](event.data)\n    + offset", .plaintext),
        ("const fn = handlers[type](event.data);\nconst total = first\n    + second;", .javascript),
        ("## Paths\nimport os\n\n## Names\nimport sys", .python),
        ("## See \(link).\nimport os\ntotal = (\n    first\n    - second\n)", .python),
        ("## Allowed hosts\nhosts:\n  - a.example.com\n  - b.example.com", .plaintext),
    ])
    func codeWithMarksOfMarkdownIsNoMarkdown(text: String, expected: SnippetLanguage) {
        #expect(SnippetLanguageDetector.suggestion(for: text) == expected)
    }

    /// Strong signs that belong to a comment, a string or an expression of a program.
    @Test(arguments: [
        // Comments
        ("/**\n * [ ] first\n * [x] second\n */\nconst a = 1;", SnippetLanguage.javascript),
        ("/*\n- [ ] first\n*/\nconst a = 1;", .javascript),
        ("/*\n| a | b |\n|---|---|\n| 1 | 2 |\n*/\nconst a = 1;", .javascript),
        ("/**\n@example\n```\nrun();\n```\n*/\nconst a = 1;", .javascript),
        ("/**\n * Adds.\n * ```js\n * add(1, 2)\n * ```\n */\nconst a = 1;", .javascript),
        ("/// Adds.\n/// ```swift\n/// add(1, 2)\n/// ```\nimport Foundation", .swift),
        ("// - [ ] first\nconst a = 1;", .javascript),
        ("# - [ ] first\n# | a | b |\n# |---|---|\nimport os", .python),
        ("<#\n- [ ] first\n```powershell\nGet-Date\n```\n#>\nGet-Date", .powershell),
        ("=begin\n- [ ] first\n=end\nrequire 'set'", .ruby),
        ("/**\n * [ ] first\n * [x] second", .plaintext),
        // Documentation and other strings
        ("def run():\n    \"\"\"\n    - [ ] first\n    \"\"\"\n    return 1\nimport os", .python),
        ("\"\"\"\n| a | b |\n|---|---|\n\"\"\"\nimport os", .python),
        ("\"\"\"Adds.\n\n```python\nadd(1, 2)\n```\n\"\"\"\nimport os", .python),
        ("import os\nREADME = \"\"\"\n# Title\n\n```sh\nls\n```\n\"\"\"", .python),
        ("import Foundation\nlet text = \"\"\"\n    - [ ] first\n    \"\"\"", .swift),
        ("const a = 1;\nconst text = `\n- [ ] first\n`;", .javascript),
        ("const a = 1;\nshow(`\n| a | b |\n|---|---|\n`);", .javascript),
        ("require 'set'\nbody = <<~MD\n  - [ ] first\nMD", .ruby),
        ("$this->run();\n$a = <<<MD\n- [ ] first\nMD;", .php),
        // Expressions
        ("import os\nresult = (\n    left\n    + [x] + right\n)", .python),
        ("const a = b || c;\nconst d = a\n  || b;", .javascript),
        ("if (a || b) {\n---\n}", .plaintext),
    ])
    func aStrongSignInsideOfCodeIsNoMarkdown(text: String, expected: SnippetLanguage) {
        #expect(SnippetLanguageDetector.suggestion(for: text) == expected)
    }

    @Test(
        .serialized,
        arguments: [
            "- [ ] a\n", "+ [x] + ", "a | b\n---|---\n", "\"\"\"\n", "a = `\n", "`", "<<~A\n",
            "<<A ", "](./a) ", "**a", "[a](https://a", "| --- |",
        ])
    func hostileDocumentsStayFast(unit: String) {
        let long = String(
            repeating: unit, count: SnippetFilter.Threshold.maximumBytes / unit.utf8.count)
        let line = String(
            repeating: unit.filter { $0 != "\n" },
            count: SnippetLanguageDetector.maximumLineLength / unit.utf8.count)
        let wide = String(repeating: line + "\n", count: 60)
        let started = Date()

        for text in [long, wide, "<p>a</p>\n" + wide] { _ = SnippetLanguageDetector.detect(text) }

        #expect(Date().timeIntervalSince(started) < PerformanceBudget.limit(0.5))
    }
}

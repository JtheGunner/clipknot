import Foundation
import Testing

@testable import ClipKnotCore

/// A comment above the code describes it and must not change its language.
@Suite struct SnippetLanguageCommentTests {
    private static let link = "[the guide](https://example.com/guide)"

    private static func comments(for language: SnippetLanguage) -> [String] {
        let block = [
            "/**\n * Does one thing, see \(link).\n * - first\n * - second\n */",
            "/*\n  See \(link).\n\n  - first\n  - second\n*/",
            "/* See \(link). */",
        ]
        let line = [
            "// See \(link).", "// # Title\n//\n// - first, see \(link)\n// - second",
            "/// See \(link).\n/// - first",
        ]
        let hash = [
            "# See \(link).", "# See \(link).\n", "# Demo\n\n# See \(link).",
            "# Demo\n#\n# - first, see \(link)\n# - second",
        ]
        switch language {
        case .css: return block
        case .c, .cpp, .csharp, .go, .java, .javascript, .kotlin, .rust, .scss, .swift,
            .typescript:
            return block + line
        case .php, .hcl: return block + line + hash
        case .python:
            return hash + ["\"\"\"\nDoes one thing, see \(link).\n\n- first\n- second\n\"\"\""]
        case .powershell: return hash + ["<#\nSee \(link).\n\n- first\n- second\n#>"]
        case .ruby: return hash + ["=begin\nSee \(link).\n\n- first\n- second\n=end"]
        case .dockerfile, .toml: return hash
        case .ini: return hash + ["; See \(link).\n; - first"]
        case .html, .xml: return ["<!-- See \(link). -->", "<!--\nSee \(link).\n\n- first\n-->"]
        case .markdown: return ["<!-- See \(link). -->"]
        // JSON has no comments; the others belong to the filter.
        default: return []
        }
    }

    private static let commented: [LanguageExample] = NewLanguageExamples.positive.flatMap {
        example in
        // An XML declaration and a doctype have to come first, and PHP has no comments outside its
        // tags.
        example.text.hasPrefix("<?") || example.text.hasPrefix("<!DOCTYPE")
            || (example.language == .php && example.text.hasPrefix("<"))
            ? []
            : comments(for: example.language).map {
                LanguageExample(example.language, $0 + "\n" + example.text)
            }
    }

    @Test(arguments: commented)
    func aCommentOnTopKeepsTheLanguage(example: LanguageExample) {
        #expect(
            SnippetLanguageDetector.detect(example.text) == example.language,
            "\(example.text)")
    }

    @Test func everyLanguageWithCommentsIsCovered() {
        #expect(
            Set(Self.commented.map(\.language))
                == NewLanguageExamples.languages.subtracting([.json]))
    }

    @Test(arguments: [
        "/**\n * Adds two numbers, see \(link).\n */\npublic class Demo {\n}",
        "/**\n * Adds two numbers, see \(link).\n * - first",
        "# See \(link).\nnothing else",
        "// See \(link).\n// - first\nint count = 5;",
    ])
    func aCommentAloneIsNoMarkdown(text: String) {
        #expect(SnippetLanguageDetector.suggestion(for: text) == .plaintext)
    }

    @Test(arguments: [
        "## Setup\n\n* one\n* two",
        "* see \(link)\n* two",
        " * see \(link)\n * two",
        "# \(link)\n\nA short text.",
        "# Setup\n\nSee \(link).",
        "Example:\n\n```js\n/**\n * Adds, see \(link).\n */\nfunction add(a, b) {\n}\n```",
        "Example:\n\n```js\n/**\n * Adds\n```\n\n## Next\n\n* one */",
        "/* is a glob\n\n## Setup\n\n* one\n* two",
    ])
    func realMarkdownStaysMarkdown(text: String) {
        #expect(SnippetLanguageDetector.detect(text) == .markdown)
    }
}

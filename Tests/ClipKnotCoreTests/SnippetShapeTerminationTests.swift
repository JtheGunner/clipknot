import Foundation
import Testing

@testable import ClipKnotCore

/// The shape runs inside the database write of every snippet add and over every stored snippet
/// in migration 13, so a scanner that stops advancing hangs the app. These inputs must all
/// finish quickly, and the shape must keep its invariants on any of them.
@Suite struct SnippetShapeTerminationTests {
    private static let punctuation = Array("!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~")

    /// The shape is deterministic and keeps the line count of the trimmed input.
    private func checkedShape(_ text: String, _ language: SnippetLanguage) -> String {
        let shape = SnippetShape.of(text, language: language)
        #expect(shape == SnippetShape.of(text, language: language))
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let expectedLines = trimmed.split(
            omittingEmptySubsequences: false, whereSeparator: \.isNewline
        ).count
        let shapeLines = shape.split(
            omittingEmptySubsequences: false, whereSeparator: \.isNewline
        ).count
        #expect(shapeLines == expectedLines, "\(text.debugDescription)")
        return shape
    }

    @Test(arguments: SnippetLanguage.allCases)
    func everyPunctuationPairTerminates(language: SnippetLanguage) {
        for first in Self.punctuation {
            for second in Self.punctuation {
                let pair = "\(first)\(second)"
                _ = checkedShape(pair, language)
                _ = checkedShape("cmd a\(pair)b \(pair) c", language)
            }
        }
    }

    @Test(arguments: SnippetLanguage.allCases)
    func everyPunctuationTripleTerminates(language: SnippetLanguage) {
        for first in Self.punctuation {
            for second in Self.punctuation {
                for third in Self.punctuation {
                    _ = checkedShape("x \(first)\(second)\(third) y", language)
                }
            }
        }
    }

    @Test(arguments: [
        "diff <(ls a) <(ls b)", "tee >(gzip)", "source <(kubectl completion zsh)",
        "cat <(", "cat >(", "a<(b", "x >(y >(z", "echo $(", "echo $( ls ( )", "2>(x)",
        "cmd <(<(<(", "echo `a", "echo \"a $(b\"", "x\\", "<", ">", "&>", "2>&", "<<<",
    ])
    func processSubstitutionAndOpenGroupsTerminate(text: String) {
        _ = checkedShape(text, .shell)
    }

    @Test func processSubstitutionIsOneLiteralWord() {
        #expect(
            SnippetShape.of("diff <(ls a) <(ls b)", language: .shell) == "diff <(ls a) <(ls b)")
        #expect(SnippetShape.of("tee >(gzip)", language: .shell) == "tee >(gzip)")
    }

    @Test func commandSubstitutionStaysOneWord() {
        // `$( … )` used to split into words after the `$`.
        #expect(SnippetShape.of("echo $(ls -la)", language: .shell) == "echo $(ls -la)")
    }

    // One language per shape rule; `plaintext` stands for every language that stays literal.
    @Test(.serialized, arguments: [SnippetLanguage.shell, .sql, .yaml, .plaintext])
    func adversarialMegabyteInputsTerminate(language: SnippetLanguage) {
        let megabyte = 1_048_576
        let inputs = [
            SizedText(.once("\""), .many("a", megabyte)),
            SizedText(.once("'"), .many("a b", megabyte / 3)),
            SizedText(.once("`"), .many("a", megabyte)),
            SizedText("$(", megabyte / 2),
            SizedText("(", megabyte),
            SizedText(")", megabyte),
            SizedText("<(", megabyte / 2),
            SizedText(">(", megabyte / 2),
            SizedText("<( ", megabyte / 3),
            SizedText("a <(b) ", megabyte / 7),
            SizedText("x\r\n", megabyte / 3),
            SizedText("😀 é ", megabyte / 8),
            SizedText("& ", megabyte / 2),
            SizedText("!a ", megabyte / 3),
            SizedText("- ", megabyte / 2),
            SizedText("[{", megabyte / 2),
            SizedText("2>&1 ", megabyte / 5),
            SizedText("> x ", megabyte / 4),
            SizedText("<<", megabyte / 2),
            SizedText("\\", megabyte),
            SizedText("a: ", megabyte / 3),
            SizedText("'", megabyte),
            SizedText("--", megabyte / 2),
            SizedText("sudo ", megabyte / 5),
            SizedText("ssh -p ", megabyte / 7),
        ]
        for input in inputs {
            let text = input.text()
            WorkMeter.expectLinearGrowth(
                from: input.text(halves: 1, dividedBy: 8), to: input.text(dividedBy: 8),
                input.testDescription
            ) { _ = SnippetShape.of($0, language: language) }
            WorkMeter.expectWork(
                atMost: WorkCount(
                    regions: 400_000_000, regexCharacters: 1_000, regexBacktracking: 100,
                    allocatedBytes: 1_000_000_000), input.testDescription
            ) {
                _ = checkedShape(text, language)
            }
        }
    }

    @Test func crlfLinesKeepTheirCount() {
        #expect(SnippetShape.of("cd /a\r\nls /b", language: .shell) == "cd \u{1}path\nls \u{1}path")
        #expect(
            SnippetShape.hash(of: "a: 1\r\nb: 2", language: .yaml)
                == SnippetShape.hash(of: "a: 1\nb: 2", language: .yaml))
    }
}

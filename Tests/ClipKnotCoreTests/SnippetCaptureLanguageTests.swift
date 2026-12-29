import Testing

@testable import ClipKnotCore

@Suite struct SnippetCaptureLanguageTests {
    /// Several lines that come close to the named language without proving it.
    private static let negative: [LanguageExample] = [
        LanguageExample(.c, "int count = 5;\nint total = 7;"),
        LanguageExample(.cpp, "class Demo {\n};"),
        LanguageExample(.csharp, "public class Demo {\n}"),
        LanguageExample(.go, "func run() {\n}"),
        LanguageExample(.java, "public class Demo extends Base {\n}"),
        LanguageExample(.javascript, "let x = 5;\nlet y = 6;"),
        LanguageExample(.kotlin, "fun times (with friends)\nfun quiz(Host: Anna)"),
        LanguageExample(.php, "Write <?php at the start of the file.\nThen save the file."),
        LanguageExample(.powershell, "Get-Together (Samstag)\nStart-Service (neu)"),
        LanguageExample(.python, "class schedule:\n  Monday: maths\n  Tuesday: art"),
        LanguageExample(.ruby, "if you are late\ncall me\nend"),
        LanguageExample(.rust, "pub struct Px {\n    width: u32\n}"),
        LanguageExample(.swift, "let x = 5\nlet y = 6"),
        LanguageExample(.typescript, "type A = 'small'\ntype B = 'large'"),
    ]

    @Test func theReleasedLanguagesAreFixedAndHaveExamples() {
        let released = NewLanguageExamples.capturedLanguages
        #expect(SnippetCaptureLanguage.detectedLanguages == released)
        #expect(Set(NewLanguageExamples.captured.map(\.language)) == released)
        #expect(Set(Self.negative.map(\.language)) == released)
    }

    @Test(arguments: NewLanguageExamples.captured)
    func acceptsSeveralLinesOfAReleasedLanguage(example: LanguageExample) {
        #expect(SnippetCaptureLanguage.evaluate(example.text) == example.language)
    }

    @Test(arguments: negative)
    func rejectsWhatOnlyResemblesAReleasedLanguage(example: LanguageExample) {
        #expect(SnippetCaptureLanguage.evaluate(example.text) == nil)
    }

    @Test(
        arguments: NewLanguageExamples.positive.filter {
            !NewLanguageExamples.capturedLanguages.contains($0.language)
        })
    func rejectsLanguagesThatAreNotReleased(example: LanguageExample) {
        #expect(SnippetLanguageDetector.detect(example.text) == example.language)
        #expect(SnippetCaptureLanguage.evaluate(example.text) == nil)
    }

    @Test(arguments: [
        LanguageExample(.php, "$this->save();"),
        LanguageExample(.javascript, "const total = items.reduce((a, b) => a + b, 0);"),
        LanguageExample(.python, "from flask import Flask"),
    ])
    func aSingleLineNeedsASecondOne(example: LanguageExample) {
        #expect(SnippetLanguageDetector.detect(example.text) == example.language)
        #expect(SnippetCaptureLanguage.evaluate(example.text) == nil)
        #expect(SnippetCaptureLanguage.evaluate("\n  \n\(example.text)\r\n\t\r\n") == nil)
        #expect(
            SnippetCaptureLanguage.evaluate("\(example.text)\n\n\(example.text)")
                == example.language)
    }

    /// Including a single line and a file written by a script, which the detector judges apart.
    @Test(arguments: [
        "git status -s",
        "SELECT id FROM users;",
        "services:\n  web:\n    image: nginx\n    ports:\n      - 8080:80",
        "cat > a.yaml <<EOF\nservices:\n  web:\n    image: nginx\nEOF",
        "ls",
    ])
    func shellSQLAndYAMLStayWithTheFilter(text: String) {
        #expect(SnippetCaptureLanguage.evaluate(text) == SnippetFilter.evaluate(text))
    }

    @Test(arguments: [
        "Please import the class into the function before lunch.\nThen return it to me, thanks.",
        "Der Import der Klasse (class) ruft die function auf.\nBitte prüfen, ob public stimmt!",
        "Agenda:\n- import of the data\n- class planning\n- function of the team",
        "Dear team\nthe meeting moved\nto friday",
        "https://example.com/a/b?import=class&function=1",
        "https://example.com/a.js\nhttps://example.com/b.php?name=$this->name",
        """
        2026-01-05 10:12:01 INFO  Server started on port 8080
        2026-01-05 10:12:02 ERROR Cannot read the file (code 5)
        2026-01-05 10:12:03 WARN  Retry in 5 s: connection refused
        """,
        """
        [2026-01-05 10:12:01] local.ERROR: Call to undefined method App\\Models\\User::name()
        [stacktrace]
        #0 /srv/app/public/index.php(51): App\\Http\\Kernel->handle(Object(Request))
        #1 {main}
        """,
        """
        PHP Fatal error:  Uncaught Error: Call to a member function name() on null in /srv/a.php:3
        Stack trace:
        #0 {main}
          thrown in /srv/a.php on line 3
        """,
        """
        Exception in thread "main" java.lang.IllegalStateException: boom
            at com.example.App.run(App.java:42)
            at com.example.App.main(App.java:10)
        """,
        """
        Traceback (most recent call last):
          File "/srv/app.py", line 3, in <module>
            import missing
        ModuleNotFoundError: No module named 'missing'
        """,
    ])
    func proseURLsAndLogsAreNotCaptured(text: String) {
        #expect(SnippetCaptureLanguage.evaluate(text) == nil)
    }
}

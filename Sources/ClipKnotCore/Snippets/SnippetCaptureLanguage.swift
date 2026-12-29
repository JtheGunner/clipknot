/// Decides whether a text becomes a snippet without asking, and in which language. Automatic
/// capture, "Save as snippet", adopting from the clipboard history and the evaluation all use this
/// decision. Strict, pure and deterministic; runs on already anonymised text.
enum SnippetCaptureLanguage {
    /// The languages captured besides those of `SnippetFilter`. Configuration, markup and
    /// stylesheets are left out: they are only suggested when a snippet is added by hand.
    static let detectedLanguages: Set<SnippetLanguage> = [
        .c, .cpp, .csharp, .go, .java, .javascript, .kotlin, .php, .powershell, .python, .ruby,
        .rust, .swift, .typescript,
    ]

    /// A single line of a programming language is too small to be worth keeping.
    static let minimumDetectedLines = 2

    /// The language to store the text in, or `nil` when it is not captured.
    static func evaluate(_ text: String) -> SnippetLanguage? {
        if let language = SnippetFilter.evaluate(text) { return language }
        guard hasEnoughLines(text), let language = SnippetLanguageDetector.detect(text),
            detectedLanguages.contains(language),
            // The anonymiser does not know every form in which code assigns a value.
            !CodeCredentialCheck.holdsLiteralValue(text, language: language)
        else { return nil }
        return language
    }

    private static func hasEnoughLines(_ text: String) -> Bool {
        text.split(whereSeparator: \.isNewline)
            .lazy.filter { !$0.allSatisfy(\.isWhitespace) }
            .prefix(minimumDetectedLines).count == minimumDetectedLines
    }
}

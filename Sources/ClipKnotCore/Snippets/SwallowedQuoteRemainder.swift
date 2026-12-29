/// Earlier versions took a typographic quote for a letter. When the first word of a value was long
/// enough to count, they replaced it together with its opening quote and kept the rest:
/// `DB_PASSWORD=“Correct7horse battery staple”` became `DB_PASSWORD=<VALUE> battery staple”`.
///
/// What tells such a rest is its closing quote, which nothing on the line opens.
struct SwallowedQuoteRemainder {
    private typealias Scalar = Unicode.Scalar

    /// The opening quotes for each closing one.
    private static let openers: [Scalar: Set<Scalar>] = [
        "”": ["“", "„", "”"], "“": ["„"], "’": ["‘", "‚", "’"], "‘": ["‚"], "»": ["«"], "«": ["»"],
        "›": ["‹"], "‹": ["›"],
    ]
    private static let marks = Set("“”„‘’‚«»‹›".unicodeScalars)

    let placeholders: [String]

    init(ignoringPlaceholderCase: Bool) {
        placeholders =
            SnippetAnonymizer.placeholders.map { $0 }
            + (ignoringPlaceholderCase
                ? SnippetAnonymizer.placeholders.map { $0.lowercased() } : [])
    }

    /// The text without such rests, read in one pass.
    func removed(from text: String) -> String {
        guard text.contains("<"), text.unicodeScalars.contains(where: Self.marks.contains) else {
            return text
        }
        let scalars = text.unicodeScalars
        var result = String.UnicodeScalarView()
        /// Up to here the text is in `result` or left out.
        var copied = scalars.startIndex
        /// The end of the last placeholder that a rest may follow.
        var placeholderEnd: String.Index?
        /// The quotes that are open on this line.
        var open: [Scalar] = []
        var previous: Scalar?
        var index = scalars.startIndex
        while index < scalars.endIndex {
            let scalar = scalars[index]
            let next = scalars.index(after: index)
            if scalar == "\n" || scalar == "\r" {
                placeholderEnd = nil
                open = []
            } else if scalar == "<", let end = self.placeholderEnd(at: index, in: scalars) {
                let isFollowedByBlank = end < scalars.endIndex && scalars[end] == " "
                placeholderEnd = isFollowedByBlank ? end : nil
                previous = ">"
                index = end
                continue
            } else if Self.marks.contains(scalar) {
                if Self.opens(behind: previous) {
                    open.append(scalar)
                    placeholderEnd = nil
                } else if next < scalars.endIndex, scalars[next].properties.isAlphabetic {
                    // An apostrophe.
                } else if let opener = open.last, Self.openers[scalar]?.contains(opener) == true {
                    open.removeLast()
                    placeholderEnd = nil
                } else if let end = placeholderEnd, open.isEmpty, Self.openers[scalar] != nil {
                    result.append(contentsOf: scalars[copied..<end])
                    copied = next
                    placeholderEnd = nil
                }
            }
            previous = scalar
            index = next
        }
        guard copied > scalars.startIndex else { return text }
        result.append(contentsOf: scalars[copied...])
        return String(result)
    }

    /// Whether a quote behind `previous` opens something: at the start of a word or value.
    private static func opens(behind previous: Scalar?) -> Bool {
        guard let previous else { return true }
        return previous.properties.isWhitespace || "=:([{,;".unicodeScalars.contains(previous)
            || marks.contains(previous)
    }

    private func placeholderEnd(
        at start: String.Index, in scalars: String.UnicodeScalarView
    ) -> String.Index? {
        for placeholder in placeholders
        where scalars[start...].starts(with: placeholder.unicodeScalars) {
            return scalars.index(start, offsetBy: placeholder.unicodeScalars.count)
        }
        return nil
    }
}

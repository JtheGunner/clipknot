/// Earlier versions took a typographic quote for a letter. When the first word of a value was long
/// enough to count, they replaced it together with its opening quote and kept the rest:
/// `DB_PASSWORD=“Correct7horse battery staple”` became `DB_PASSWORD=<VALUE> battery staple”`.
///
/// What tells such a rest is its closing quote, which nothing in front of it opens.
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
        /// How many quotes of each kind are open. They stay open over a line break, as in a script
        /// behind `bash -c`: what closes one of them is no rest.
        var open: [Scalar: Int] = [:]
        var previous: Scalar?
        var index = scalars.startIndex
        while index < scalars.endIndex {
            let scalar = scalars[index]
            let next = scalars.index(after: index)
            if scalar == "\n" || scalar == "\r" {
                placeholderEnd = nil
            } else if scalar == "<", let end = self.placeholderEnd(at: index, in: scalars) {
                // One that stands alone is a part of the rest behind the one before.
                let isPartOfRest = placeholderEnd != nil && previous == " "
                if !isPartOfRest {
                    let isFollowedByBlank = end < scalars.endIndex && scalars[end] == " "
                    placeholderEnd = isFollowedByBlank ? end : nil
                }
                previous = ">"
                index = end
                continue
            } else if Self.marks.contains(scalar) {
                let following = next < scalars.endIndex ? scalars[next] : nil
                let isGlued = following?.properties.isAlphabetic == true
                if Self.opens(scalar, behind: previous, before: following) {
                    open[scalar, default: 0] += 1
                    placeholderEnd = nil
                } else if isGlued, "’‘‚›‹".unicodeScalars.contains(scalar) {
                    // An apostrophe.
                } else if let opener = Self.openers[scalar]?.first(where: {
                    open[$0, default: 0] > 0
                }) {
                    open[opener, default: 0] -= 1
                    placeholderEnd = nil
                } else if isGlued, "“„«".unicodeScalars.contains(scalar) {
                    open[scalar, default: 0] += 1
                    placeholderEnd = nil
                } else if scalar == "’", previous == "s" || previous == "S" {
                    // More likely `the users’ login` than a rest, and what is removed is lost.
                } else if let end = placeholderEnd, Self.openers[scalar] != nil {
                    result.append(contentsOf: scalars[copied..<end])
                    copied = Self.wordEnd(from: next, in: scalars)
                    placeholderEnd = nil
                    previous = scalar
                    index = copied
                    continue
                }
            }
            previous = scalar
            index = next
        }
        guard copied > scalars.startIndex else { return text }
        result.append(contentsOf: scalars[copied...])
        return String(result)
    }

    /// Whether a quote opens something: at the start of a word or value, unless it can only close.
    private static func opens(
        _ mark: Scalar, behind previous: Scalar?, before following: Scalar?
    ) -> Bool {
        guard let previous else { return true }
        if following?.properties.isWhitespace ?? true {
            if "”’»›".unicodeScalars.contains(mark) || ";,".unicodeScalars.contains(previous) {
                return false
            }
        }
        return previous.properties.isWhitespace || "=:([{,;".unicodeScalars.contains(previous)
            || marks.contains(previous)
    }

    /// The end of what is glued to a closing quote; a shell reads it as a part of the value.
    private static func wordEnd(
        from start: String.Index, in scalars: String.UnicodeScalarView
    ) -> String.Index {
        scalars[start...].firstIndex {
            $0.properties.isWhitespace || ";|&)".unicodeScalars.contains($0)
        } ?? scalars.endIndex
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

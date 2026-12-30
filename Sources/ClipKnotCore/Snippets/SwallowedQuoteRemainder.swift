/// Earlier versions took a typographic quote for a letter. When the first word of a value was long
/// enough to count, they replaced it together with its opening quote and kept the rest:
/// `DB_PASSWORD=“Correct7horse battery staple”` became `DB_PASSWORD=<VALUE> battery staple”`.
///
/// What tells such a rest is its closing quote. But the quote can also be a stray one, an apostrophe
/// (`the users’ login`) or the end of something opened on an earlier line. So this only finds the
/// places; the user decides about each.
struct SwallowedQuoteRemainder {
    private typealias Scalar = Unicode.Scalar

    /// The opening quotes for each closing one.
    private static let openers: [Scalar: [Scalar]] = [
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

    /// The places that may be such rests, read in one pass, in order and without overlap. Each goes
    /// from the placeholder, or from the place before it, to the end of the word its closing quote
    /// is in. A closing quote counts unless its opening quote stands on the same line.
    func places(in text: String) -> [Range<String.Index>] {
        guard text.contains("<"), text.unicodeScalars.contains(where: Self.marks.contains) else {
            return []
        }
        let scalars = text.unicodeScalars
        var places: [Range<String.Index>] = []
        /// Where the next place starts: behind a placeholder or behind the place before.
        var start: String.Index?
        var open = OpenQuotes()
        var previous: Scalar?
        var index = scalars.startIndex
        while index < scalars.endIndex {
            let scalar = scalars[index]
            let next = scalars.index(after: index)
            if scalar == "\n" || scalar == "\r" {
                start = nil
                open.endLine()
            } else if scalar == "<", let end = placeholderEnd(at: index, in: scalars) {
                // One that stands alone is a part of the rest behind the one before.
                let isPartOfRest = start != nil && previous == " "
                if !isPartOfRest { start = Self.start(at: end, in: scalars) }
                previous = ">"
                index = end
                continue
            } else if Self.marks.contains(scalar) {
                let following = next < scalars.endIndex ? scalars[next] : nil
                let isGlued = following?.properties.isAlphabetic == true
                let openers = Self.openers[scalar] ?? []
                if Self.opens(scalar, behind: previous, before: following) {
                    open.add(scalar)
                    start = nil
                } else if isGlued, "’‘‚›‹".unicodeScalars.contains(scalar) {
                    // An apostrophe.
                } else if open.closeOnThisLine(openers) {
                    start = nil
                } else if !open.closeOnEarlierLine(openers), isGlued,
                    "“„«".unicodeScalars.contains(scalar)
                {
                    open.add(scalar)
                    start = nil
                } else if let placeStart = start, !openers.isEmpty {
                    let end = Self.wordEnd(from: next, in: scalars)
                    places.append(placeStart..<end)
                    start = Self.start(at: end, in: scalars)
                    previous = scalar
                    index = end
                    continue
                }
            }
            previous = scalar
            index = next
        }
        return places
    }

    /// The quotes that are still open. They stay open over a line break, as in a script behind
    /// `bash -c`, but one that was never closed looks the same.
    private struct OpenQuotes {
        private var onThisLine: [Scalar: Int] = [:]
        private var onEarlierLines: [Scalar: Int] = [:]

        mutating func add(_ quote: Scalar) { onThisLine[quote, default: 0] += 1 }

        mutating func endLine() {
            guard !onThisLine.isEmpty else { return }
            onEarlierLines.merge(onThisLine, uniquingKeysWith: +)
            onThisLine = [:]
        }

        /// Closes one of `openers` that is open on this line. Returns whether there was one.
        mutating func closeOnThisLine(_ openers: [Scalar]) -> Bool {
            Self.close(openers, in: &onThisLine)
        }

        mutating func closeOnEarlierLine(_ openers: [Scalar]) -> Bool {
            Self.close(openers, in: &onEarlierLines)
        }

        private static func close(_ openers: [Scalar], in counts: inout [Scalar: Int]) -> Bool {
            guard let opener = openers.first(where: { counts[$0, default: 0] > 0 }) else {
                return false
            }
            counts[opener, default: 0] -= 1
            return true
        }
    }

    /// A rest only starts at a blank.
    private static func start(
        at index: String.Index, in scalars: String.UnicodeScalarView
    ) -> String.Index? {
        index < scalars.endIndex && scalars[index] == " " ? index : nil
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

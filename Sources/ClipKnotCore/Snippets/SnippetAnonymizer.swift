import Foundation

/// Replaces every secret in a snippet with a placeholder named after its kind, so a stored
/// snippet stays readable (`DB_PASSWORD=<VALUE>`) without keeping the value anywhere. Where a
/// value behind a credential keyword ends is decided by `AssignedValueScanner`.
public struct SnippetAnonymizer: Sendable {
    /// The detector's token pattern includes `=`, so `NAME=value` can arrive as one
    /// high-entropy match. The name is kept only when it reads like a variable name: upper-case
    /// (`BUILD_SEED`) or lower-case snake case (`build_seed`). Anything else, such as the body of
    /// a base64 value with `==` padding, is redacted whole.
    private static let variableName = try! NSRegularExpression(
        pattern: #"^(?:[A-Z][A-Z0-9_]{0,63}|[a-z][a-z0-9]{0,31}(?:_[a-z0-9]{1,31}){0,7})$"#)
    /// The part after `NAME=` must be long enough to be the secret itself.
    private static let minimumAssignedValueLength = 16
    private static let maximumPasses = 8

    private let detector: SecretDetector

    public init(detector: SecretDetector = SecretDetector()) {
        self.detector = detector
    }

    /// Replaces the detector's matches and the whole value behind every credential keyword, so no
    /// part of a recognised secret stays readable. Anonymising the result again changes nothing.
    public func anonymize(_ text: String) -> String {
        Self.settled(text, by: redacted)
    }

    /// A redaction can make what is left read as a secret, for example by removing the
    /// parenthesis that made a value look like a call. So the pass repeats until it changes
    /// nothing; the limit only bounds the work on contrived text. Such text can cost several passes:
    /// `$(token: "` repeated behind `password="` up to `SnippetCapture.maximumSourceBytes` takes
    /// about 3 s in a release build.
    private static func settled(_ text: String, by pass: (String) -> String) -> String {
        var current = text
        for _ in 0..<maximumPasses {
            let next = pass(current)
            if next == current { break }
            current = next
        }
        return current
    }

    private func redacted(_ text: String) -> String {
        var text = text
        text.makeContiguousUTF8()
        return Self.applying(Self.reading(text, by: redactions), to: text)
    }

    /// Finds the redactions of a text that has contiguous bytes. Typographic quotes are characters
    /// like any other here; `reading` takes care of them.
    private func redactions(in text: String) -> [Redaction] {
        let matches = detector.detectLiterally(in: text).map {
            Redaction(
                range: Self.redactedRange(of: $0, in: text),
                placeholder: Self.placeholder(for: $0.kind), isKeyValue: $0.kind == .keyValueSecret)
        }
        let scan = AssignedValueScanner(
            text: text, detector: detector, matchedRanges: matches.map(\.range)
        ).scan()
        // A value the user allowed stays whole, also where the key/value rule only saw its start.
        let kept = Self.removing(matches, inside: scan.allowedValues)
        return kept + scan.values.map(Redaction.init)
    }

    /// Cleans what an earlier version left behind: a placeholder followed by the rest of the
    /// value it stood for (`<VALUE>;rest`), and what it did not read: values in typographic quotes
    /// and those behind an option whose `--` macOS replaced (`—password`). Nothing else is redacted.
    /// What may be ordinary text stays; see `unclearRemainders`.
    ///
    /// - Parameter ignoringPlaceholderCase: for topics, which are stored in lower case.
    public func removingRemainders(
        from text: String, ignoringPlaceholderCase: Bool = false
    ) -> String {
        Self.settled(text) { current in
            var current = current
            current.makeContiguousUTF8()
            let found = remainderRedactions(
                in: current, ignoringPlaceholderCase: ignoringPlaceholderCase)
            return Self.applying(found, to: current)
        }
    }

    /// The places behind a placeholder that may be the rest of a value or ordinary text, in order
    /// and without overlap: what stands in front of a typographic closing quote whose opening quote
    /// is not on the same line. What `removingRemainders` replaces is not among them.
    ///
    /// - Parameter text: a text with contiguous UTF-8; the ranges are positions in it.
    func unclearRemainders(
        in text: String, ignoringPlaceholderCase: Bool = false
    ) -> [Range<String.Index>] {
        let places = SwallowedQuoteRemainder(ignoringPlaceholderCase: ignoringPlaceholderCase)
            .places(in: text)
        guard !places.isEmpty else { return [] }
        let clear = remainderRedactions(in: text, ignoringPlaceholderCase: ignoringPlaceholderCase)
            .map(\.range).sorted { $0.lowerBound < $1.lowerBound }
        var index = 0
        /// How far the clear ranges that start in front of the end of a place go.
        var reached = text.startIndex
        return places.filter { place in
            while index < clear.count, clear[index].lowerBound < place.upperBound {
                reached = max(reached, clear[index].upperBound)
                index += 1
            }
            return reached <= place.lowerBound
        }
    }

    /// What `removingRemainders` replaces in one pass over a text that has contiguous bytes.
    private func remainderRedactions(
        in text: String, ignoringPlaceholderCase: Bool
    ) -> [Redaction] {
        let remainders = Self.reading(text) { text in
            AssignedValueScanner(
                text: text, detector: detector, remaindersOnly: true,
                ignoringPlaceholderCase: ignoringPlaceholderCase
            ).scan().values.map(Redaction.init)
        }
        let dashed = Self.reading(text, by: redactionsBehindEmDash)
        guard let straightened = StraightenedText(text) else { return remainders + dashed }
        let quoted = Self.reading(text, by: redactions).filter {
            straightened.touchesQuoted($0.range)
        }
        return remainders + dashed + quoted
    }

    /// The redactions directly behind an option with `—`. A value that holds a known key has several,
    /// one right behind the other.
    private func redactionsBehindEmDash(in text: String) -> [Redaction] {
        let starts = SecretDetector.valueStartsBehindEmDash(in: text)
        guard !starts.isEmpty else { return [] }
        var index = 0
        var reached: String.Index?
        return redactions(in: text).sorted { $0.range.lowerBound < $1.range.lowerBound }.filter {
            let start = $0.range.lowerBound
            while index < starts.count, starts[index].upperBound < start { index += 1 }
            let isBehindOption = index < starts.count && starts[index].contains(start)
            let goesOn = reached.map { start <= $0 } ?? false
            guard isBehindOption || goesOn else { return false }
            reached = max(reached ?? start, $0.range.upperBound)
            return true
        }
    }

    /// What `find` finds in a text, with pairs of typographic quotes read like straight ones,
    /// level by level. Where that may hide something, the text is read as it stands too.
    private static func reading(
        _ text: String, levels: Int = StraightenedText.maximumLevels,
        by find: (String) -> [Redaction]
    ) -> [Redaction] {
        guard levels > 0, let straightened = StraightenedText(text) else { return find(text) }
        let read = reading(straightened.text, levels: levels - 1, by: find).map { redaction in
            var mapped = redaction
            mapped.range = straightened.originalRange(of: redaction.range)
            mapped.closing = redaction.closing.map {
                let index = straightened.originalIndex(of: $0.index)
                return AssignedValueScanner.ClosingQuote(
                    index: index, quote: text.unicodeScalars[index])
            }
            return mapped
        }
        return straightened.isAmbiguous ? read + uncovered(find(text), by: read, in: text) : read
    }

    private struct Redaction {
        var range: Range<String.Index>
        /// The specific placeholder of a detector match; nil for an assigned value.
        let placeholder: String?
        var isKeyValue = false
        var closing: AssignedValueScanner.ClosingQuote?

        init(range: Range<String.Index>, placeholder: String, isKeyValue: Bool) {
            self.range = range
            self.placeholder = placeholder
            self.isKeyValue = isKeyValue
        }

        init(_ value: AssignedValueScanner.Value) {
            range = value.range
            placeholder = nil
            closing = value.closing
        }
    }

    /// Drops key/value matches that lie inside one of `ranges`; both are ordered by position.
    private static func removing(
        _ matches: [Redaction], inside ranges: [Range<String.Index>]
    ) -> [Redaction] {
        guard !ranges.isEmpty else { return matches }
        var index = 0
        return matches.filter { match in
            while index < ranges.count, ranges[index].upperBound <= match.range.lowerBound {
                index += 1
            }
            guard match.isKeyValue, index < ranges.count else { return true }
            return match.range.lowerBound < ranges[index].lowerBound
                || match.range.upperBound > ranges[index].upperBound
        }
    }

    /// The redactions that hold more than those in `others` do, besides typographic quotes at
    /// their ends.
    private static func uncovered(
        _ redactions: [Redaction], by others: [Redaction], in text: String
    ) -> [Redaction] {
        var covered: [Range<String.Index>] = []
        for range in others.map(\.range).sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = covered.last, range.lowerBound <= last.upperBound {
                covered[covered.count - 1] =
                    last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                covered.append(range)
            }
        }
        var index = 0
        return redactions.sorted { $0.range.lowerBound < $1.range.lowerBound }.filter {
            let value = StraightenedText.trimmingQuotes($0.range, in: text)
            while index < covered.count, covered[index].upperBound <= $0.range.lowerBound {
                index += 1
            }
            if StraightenedText.isPlaceholderInQuotes(text[$0.range]) { return false }
            return !covered[index...].prefix { $0.lowerBound <= value.lowerBound }
                .contains { $0.upperBound >= value.upperBound }
        }
    }

    /// Overlapping redactions become one. It gets a detector match's own placeholder when that
    /// match covers all of it, otherwise the generic one.
    private static func applying(_ redactions: [Redaction], to text: String) -> String {
        guard !redactions.isEmpty else { return text }
        let ordered = redactions.sorted { $0.range.lowerBound < $1.range.lowerBound }
        let scalars = text.unicodeScalars
        // A string: appending to a view of its scalars copies all of it every time.
        var result = ""
        var cursor = text.startIndex
        var index = 0
        while index < ordered.count {
            let first = index
            var upperBound = ordered[index].range.upperBound
            index += 1
            while index < ordered.count, ordered[index].range.lowerBound < upperBound {
                upperBound = max(upperBound, ordered[index].range.upperBound)
                index += 1
            }
            let union = ordered[first].range.lowerBound..<upperBound
            let overlapping = ordered[first..<index]
            let covering = overlapping.first { $0.placeholder != nil && $0.range == union }
            let replacement = covering?.placeholder ?? placeholder(for: .keyValueSecret)
            result += Substring(scalars[cursor..<union.lowerBound])
            result += replacement
            // A closing quote the redaction takes is written again for its opening quote.
            if let closing = overlapping.lazy.compactMap(\.closing).first,
                closing.index < upperBound
            {
                result.unicodeScalars.append(closing.quote)
            }
            cursor = upperBound
        }
        result += Substring(scalars[cursor...])
        return result
    }

    /// The whole match, except that a plausible `NAME=` before a high-entropy value is kept.
    /// Every doubtful case redacts the whole match, so no part of a secret can stay readable.
    private static func redactedRange(of match: SecretMatch, in text: String)
        -> Range<String.Index>
    {
        guard match.kind == .highEntropyToken else { return match.range }
        let token = text[match.range]
        guard let equals = token.firstIndex(of: "=") else { return match.range }
        let name = String(token[..<equals])
        let value = token[token.index(after: equals)...]
        let isVariableName =
            variableName.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
        guard isVariableName, value.count >= minimumAssignedValueLength,
            value.contains(where: { $0 != "=" })
        else { return match.range }
        return value.startIndex..<match.range.upperBound
    }

    static let placeholders = Set(SecretKind.allCases.map(placeholder))

    static func placeholder(for kind: SecretKind) -> String {
        switch kind {
        case .openAIKey: "<OPENAI_API_KEY>"
        case .anthropicKey: "<ANTHROPIC_API_KEY>"
        case .githubToken: "<GITHUB_TOKEN>"
        case .awsAccessKeyID: "<AWS_ACCESS_KEY_ID>"
        case .slackToken: "<SLACK_TOKEN>"
        case .gitlabToken: "<GITLAB_TOKEN>"
        case .stripeKey: "<STRIPE_KEY>"
        case .googleAPIKey: "<GOOGLE_API_KEY>"
        case .jwt: "<JWT>"
        case .privateKey: "<PRIVATE_KEY>"
        case .keyValueSecret: "<VALUE>"
        case .highEntropyToken: "<TOKEN>"
        }
    }
}

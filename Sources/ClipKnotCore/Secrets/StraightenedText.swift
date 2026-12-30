/// A text with its pairs of typographic quotes (`“…”`, `„…“`, `‘…’`, `«…»`) written as straight
/// ones, so that the detection reads a value in them like any quoted value. macOS puts such quotes
/// in place of typed straight ones; which pair depends on the region.
///
/// Only for reading: what is found is mapped back, and the text itself keeps its quotes.
struct StraightenedText {
    let text: String

    /// How many levels of pairs in pairs are read. `text` keeps the pairs inside a pair, so
    /// reading it goes on with the next level.
    static let maximumLevels = 4

    /// Whether the original text has straight quotes too, or a pair is not closed. The quotes of
    /// `text` can then hide what the original text shows, so that has to be read as well.
    let isAmbiguous: Bool

    private let original: String
    /// The straightened quotes by position, as byte offsets in both texts.
    private var quotes: [Quote] = []
    /// What stands between the quotes of the pairs, as byte offsets in the original text, ordered
    /// and not overlapping.
    private var contents: [Range<Int>] = []

    private struct Quote {
        let offset: Int
        let originalOffset: Int
        let originalLength: Int
    }

    /// Nil when there is nothing to straighten, as in nearly every text.
    init?(_ original: String) {
        var original = original
        original.makeContiguousUTF8()
        let pairs =
            original.utf8.withContiguousStorageIfAvailable { bytes -> [QuotePairs.Pair] in
                var pairs = QuotePairs(bytes: bytes)
                return pairs.read()
            } ?? []
        guard !pairs.isEmpty else { return nil }

        var straight: [UInt8] = []
        straight.reserveCapacity(original.utf8.count)
        let source = Array(original.utf8)
        var cursor = 0
        func replace(_ mark: Range<Int>, with quote: UInt8, in quotes: inout [Quote]) {
            straight.append(contentsOf: source[cursor..<mark.lowerBound])
            quotes.append(
                Quote(
                    offset: straight.count, originalOffset: mark.lowerBound,
                    originalLength: mark.count))
            straight.append(quote)
            cursor = mark.upperBound
        }
        for pair in pairs {
            replace(pair.opening, with: pair.quote, in: &quotes)
            if let closing = pair.closing {
                let start = straight.count
                replace(closing, with: pair.quote, in: &quotes)
                if pair.masksQuote {
                    for index in start..<straight.count - 1 where straight[index] == pair.quote {
                        straight[index] = UInt8(ascii: "_")
                    }
                }
            }
            let content = pair.opening.upperBound..<pair.contentEnd
            if let last = contents.last, content.lowerBound <= last.upperBound {
                contents[contents.count - 1] =
                    last.lowerBound..<max(last.upperBound, content.upperBound)
            } else {
                contents.append(content)
            }
        }
        straight.append(contentsOf: source[cursor...])
        isAmbiguous =
            pairs.contains { $0.closing == nil }
            || source.contains { $0 == UInt8(ascii: "\"") || $0 == UInt8(ascii: "'") }
        text = String(decoding: straight, as: UTF8.self)
        self.original = original
    }

    /// Where `range` of `text` stands in the original text.
    func originalRange(of range: Range<String.Index>) -> Range<String.Index> {
        originalIndex(of: range.lowerBound)..<originalIndex(of: range.upperBound)
    }

    func originalIndex(of index: String.Index) -> String.Index {
        let offset = text.utf8.distance(from: text.startIndex, to: index)
        let before = Self.count(of: quotes) { $0.offset < offset }
        var originalOffset = offset
        if before > 0 {
            let quote = quotes[before - 1]
            originalOffset =
                quote.originalOffset + quote.originalLength + offset - quote.offset - 1
        }
        return original.utf8.index(original.startIndex, offsetBy: originalOffset)
    }

    /// Whether a part of `range` of the original text lies between two straightened quotes, or
    /// behind an unclosed one.
    func touchesQuoted(_ range: Range<String.Index>) -> Bool {
        let lower = original.utf8.distance(from: original.startIndex, to: range.lowerBound)
        let upper = original.utf8.distance(from: original.startIndex, to: range.upperBound)
        let before = Self.count(of: contents) { $0.lowerBound < upper }
        return before > 0 && contents[before - 1].upperBound > lower
    }

    /// `range` of the original text without typographic quotes at its ends, which a reader that
    /// does not know them takes for a part of a value.
    static func trimmingQuotes(
        _ range: Range<String.Index>, in original: String
    ) -> Range<String.Index> {
        let scalars = original.unicodeScalars
        var (lower, upper) = (range.lowerBound, range.upperBound)
        while lower < upper, marks.contains(scalars[lower]) { lower = scalars.index(after: lower) }
        while lower < upper {
            let last = scalars.index(before: upper)
            guard marks.contains(scalars[last]) else { break }
            upper = last
        }
        return lower..<upper
    }

    /// Whether `value`, read without knowing typographic quotes, is a placeholder in such quotes,
    /// also with something behind them (`“<VALUE>”;`). There is nothing left to replace.
    static func isPlaceholderInQuotes(_ value: Substring) -> Bool {
        let content = value.unicodeScalars.drop(while: marks.contains)
        guard content.startIndex > value.startIndex, content.first == "<" else { return false }
        return SnippetAnonymizer.placeholders.contains { placeholder in
            guard content.starts(with: placeholder.unicodeScalars) else { return false }
            let behind = content.dropFirst(placeholder.unicodeScalars.count).first
            return behind.map(marks.contains) ?? true
        }
    }

    private static let marks = Set("“”„‘’‚«»‹›".unicodeScalars)

    /// How many elements at the front of a sorted list satisfy `condition`.
    private static func count<Element>(
        of sorted: [Element], where condition: (Element) -> Bool
    ) -> Int {
        var range = 0..<sorted.count
        while !range.isEmpty {
            let middle = range.lowerBound + range.count / 2
            range =
                condition(sorted[middle])
                ? middle + 1..<range.upperBound : range.lowerBound..<middle
        }
        return range.lowerBound
    }
}

/// Finds the typographic quotes that belong together, in one pass over the lines of a text.
private struct QuotePairs {
    struct Pair {
        let opening: Range<Int>
        /// Nil when the quote is not closed on its line.
        let closing: Range<Int>?
        let contentEnd: Int
        /// The straight quote that stands for both.
        let quote: UInt8
        /// Whether the content holds that quote itself, which must not end the value.
        var masksQuote = false
    }

    private static let double = UInt8(ascii: "\"")
    private static let single = UInt8(ascii: "'")

    let bytes: UnsafeBufferPointer<UInt8>
    /// The straight quote of a string that is open on this line.
    private var openQuote: UInt8?
    /// The last search for a closing quote, by opening quote. It holds for every such opening
    /// quote in front of its end, so no part of a line is searched twice.
    private var searches: [Unicode.Scalar: Search] = [:]
    /// Closing quotes of pairs that were left out. They open nothing, unless a value starts there.
    private var skippedClosings: Set<Int> = []

    private struct Search {
        /// Nil when the line has no closing quote.
        var closing: Range<Int>?
        /// Where the content ends: at the closing quote or with the line.
        var end: Int
        /// The last place of each straight quote in the content.
        var straightQuotes: [UInt8: Int] = [:]
        /// Whether the closing quote stands where a value starts. Kept here, as it is asked for
        /// every opening quote and may have a long blank in front.
        var closingOpensValue = false
    }

    init(bytes: UnsafeBufferPointer<UInt8>) { self.bytes = bytes }

    mutating func read() -> [Pair] {
        var pairs: [Pair] = []
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == UInt8(ascii: "\n") || byte == UInt8(ascii: "\r") {
                openQuote = nil
                searches.removeAll(keepingCapacity: true)
            } else if byte == UInt8(ascii: "\\") {
                // An escaped quote neither opens nor closes; an escaped line break ends the line.
                if index + 1 < bytes.count, [Self.double, Self.single].contains(bytes[index + 1]) {
                    index += 1
                }
            } else if byte == Self.double || byte == Self.single {
                if openQuote == byte {
                    openQuote = nil
                } else if openQuote == nil, byte == Self.double || !followsWord(index) {
                    // `'` in a word is an apostrophe; `"` opens a string there too (`-p"…"`).
                    openQuote = byte
                }
            } else if let mark = mark(at: index) {
                index = readPair(from: index, mark, into: &pairs)
                continue
            }
            index += 1
        }
        return pairs
    }

    /// Reads the pair that `mark` opens, if it opens one, and returns where to go on.
    private mutating func readPair(
        from index: Int, _ mark: Unicode.Scalar, into pairs: inout [Pair]
    ) -> Int {
        let start = index + Self.length(of: mark)
        let closers = Self.closers(of: mark)
        // `’` in a word is an apostrophe.
        guard !closers.isEmpty, !Self.isSingle(mark) || !followsWord(index),
            !skippedClosings.contains(index)
        else { return start }
        let search = search(for: closers, of: mark, from: start)
        guard let closing = search.closing else {
            guard followsAssignment(index) else { return start }
            // Later pairs on the line are read too: they stand inside this value.
            let quote = openQuote == Self.double ? Self.single : Self.double
            pairs.append(
                Pair(opening: index..<start, closing: nil, contentEnd: search.end, quote: quote))
            openQuote = openQuote ?? quote
            return start
        }
        // A quote the content holds would end the value early, and so would the one of a string
        // around the pair.
        let usable: [UInt8] = [Self.double, Self.single].filter { $0 != openQuote }
        let free = usable.first { (search.straightQuotes[$0] ?? 0) < start }
        guard free != nil || isValue(at: index) else {
            // The pairs in its content are read instead.
            if !search.closingOpensValue { skippedClosings.insert(closing.lowerBound) }
            return start
        }
        pairs.append(
            Pair(
                opening: index..<start, closing: closing, contentEnd: search.end,
                quote: free ?? usable[0], masksQuote: free == nil))
        return closing.upperBound
    }

    private mutating func search(
        for closers: [Unicode.Scalar], of mark: Unicode.Scalar, from start: Int
    ) -> Search {
        if let known = searches[mark], start <= known.end { return known }
        var search = Search(end: start)
        while search.end < bytes.count {
            let byte = bytes[search.end]
            if byte == UInt8(ascii: "\n") || byte == UInt8(ascii: "\r") { break }
            if byte == Self.double || byte == Self.single {
                search.straightQuotes[byte] = search.end
            }
            guard let other = self.mark(at: search.end) else {
                search.end += 1
                continue
            }
            let next = search.end + Self.length(of: other)
            if closers.contains(other), !Self.isSingle(other) || !isWord(at: next) {
                search.closing = search.end..<next
                search.closingOpensValue =
                    followsAssignment(search.end) || followsGluedOption(search.end)
                    || (isBlank(search.end - 1) && isValue(at: search.end))
                break
            }
            search.end = next
        }
        searches[mark] = search
        return search
    }

    // MARK: - Marks

    private func mark(at index: Int) -> Unicode.Scalar? {
        if bytes[index] == 0xC2, index + 1 < bytes.count {
            switch bytes[index + 1] {
            case 0xAB: return "«"
            case 0xBB: return "»"
            default: return nil
            }
        }
        guard bytes[index] == 0xE2, index + 2 < bytes.count, bytes[index + 1] == 0x80 else {
            return nil
        }
        switch bytes[index + 2] {
        case 0x98...0x9A, 0x9C...0x9E, 0xB9, 0xBA:
            return Unicode.Scalar(0x2000 + UInt32(bytes[index + 2] & 0x3F))
        default: return nil
        }
    }

    private static func length(of mark: Unicode.Scalar) -> Int { mark.value < 0x800 ? 2 : 3 }

    private static func isSingle(_ mark: Unicode.Scalar) -> Bool {
        mark == "‘" || mark == "’" || mark == "‚"
    }

    private static func closers(of mark: Unicode.Scalar) -> [Unicode.Scalar] {
        switch mark {
        case "“", "”": ["”"]
        case "„": ["“", "”"]
        case "‘", "’": ["’"]
        case "‚": ["‘", "’"]
        case "«": ["»"]
        case "»": ["«"]
        case "‹": ["›"]
        case "›": ["‹"]
        default: []
        }
    }

    // MARK: - Surroundings

    private func followsWord(_ index: Int) -> Bool {
        guard index > 0, !followsGluedOption(index) else { return false }
        // The end of a typographic quote or dash is no letter.
        if index >= 3, bytes[index - 3] == 0xE2, bytes[index - 2] == 0x80 { return false }
        if index >= 2, bytes[index - 2] == 0xC2 { return false }
        return Self.isWord(bytes[index - 1])
    }

    /// Whether a short option such as `-p` stands right in front, as in `mysql -p'…'`.
    private func followsGluedOption(_ index: Int) -> Bool {
        guard index >= 2, bytes[index - 2] == UInt8(ascii: "-"), bytes[index - 1] < 0x80,
            Self.isWord(bytes[index - 1])
        else { return false }
        return index == 2 || bytes[index - 3] <= 0x20
    }

    private func isWord(at index: Int) -> Bool {
        index < bytes.count && mark(at: index) == nil && Self.isWord(bytes[index])
    }

    private static func isWord(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "a")...UInt8(ascii: "z"),
            UInt8(ascii: "A")...UInt8(ascii: "Z"), 0x80...:
            true
        default: false
        }
    }

    /// Whether the quote at `index` starts the value of a key or of an option (`-p“…”`,
    /// `--password “…”`). Elsewhere the content may be code with quotes of its own.
    private func isValue(at index: Int) -> Bool {
        if followsAssignment(index) { return true }
        var before = index - 1
        while before >= 0, index - before < Self.maximumOptionLength, isBlank(before) {
            before -= 1
        }
        while before >= 0, index - before < Self.maximumOptionLength, !isBlank(before),
            bytes[before] != UInt8(ascii: "\n")
        {
            before -= 1
        }
        let start = before + 1
        if bytes[start] == UInt8(ascii: "-") { return true }
        // `—password “…”`: macOS put the dash in place of a typed `--`. One with a blank behind it
        // belongs to a sentence.
        return start + 3 < index && bytes[start] == 0xE2 && bytes[start + 1] == 0x80
            && bytes[start + 2] == 0x94 && isWord(at: start + 3)
    }

    private static let maximumOptionLength = 64

    private func isBlank(_ index: Int) -> Bool { bytes[index] == 0x20 || bytes[index] == 0x09 }

    private func followsAssignment(_ index: Int) -> Bool {
        var before = index - 1
        while before >= 0, isBlank(before) { before -= 1 }
        return before >= 0
            && (bytes[before] == UInt8(ascii: "=") || bytes[before] == UInt8(ascii: ":"))
    }
}

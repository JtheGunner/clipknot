import Foundation

/// The name a secret travels under: `CK_GITHUB_TOKEN_1_K7QXR`.
///
/// The form is a plain identifier, because it has to survive Markdown, JSON, YAML, shell and a
/// language model. The tag at the end is random per secret. It makes a placeholder that a model
/// invents or misnumbers fail to resolve, instead of returning somebody else's value.
public struct SafePastePlaceholder: Sendable, Equatable, Hashable, Codable {
    static let prefix = "CK"
    /// No vowels, so a tag never forms a word, and nothing that is easily misread (0/O, 1/I, 3/E).
    static let tagAlphabet = Array("BCDFGHJKLMNPQRSTVWXZ2456789")
    static let tagLength = 5

    /// Upper-case words joined by `_`, such as `GITHUB_TOKEN`.
    public let label: String
    public let number: Int
    public let tag: String

    public init(label: String, number: Int, tag: String) {
        self.label = label
        self.number = number
        self.tag = tag
    }

    public var text: String { "\(Self.prefix)_\(label)_\(number)_\(tag)" }

    static func randomTag() -> String {
        var generator = SystemRandomNumberGenerator()
        return String((0..<tagLength).map { _ in tagAlphabet.randomElement(using: &generator)! })
    }

    /// A placeholder read from text, also in the forms a model or a Markdown renderer makes of it:
    /// another letter case, `-` or an escaped `\_` instead of `_`.
    struct Occurrence {
        let placeholder: SafePastePlaceholder
        let range: Range<String.Index>
        /// The same as UTF-8 offsets.
        let bytes: Range<Int>
        /// The letter, digit or `_` that touches it on each side, if any. `CK_…_K7QXR_OLD` is not
        /// the placeholder but a name made from it.
        let gluedBefore: Unicode.Scalar?
        let gluedAfter: Unicode.Scalar?
    }

    /// The placeholders in `text`, in order. Text in front of a placeholder can read as the start of
    /// one, as in `CK-notes-CK_SECRET_1_K7QXR`, so a reading that `isKnown` refuses is dropped in
    /// favour of one that starts later in it.
    ///
    /// Read by bytes: what follows a placeholder, such as a combining mark, may join its last letter
    /// to one character, and it has to be found all the same.
    static func occurrences(in text: String, isKnown: (Self) -> Bool) -> [Occurrence] {
        var text = text
        return text.withUTF8 { bytes in
            var found: [(placeholder: Self, range: Range<Int>)] = []
            var cursor = 0
            while let start = nextStart(in: bytes, from: cursor) {
                guard let reading = reading(in: bytes, at: start) else {
                    cursor = start + 1
                    continue
                }
                if !isKnown(reading.placeholder) {
                    var inner = start + 1
                    while let next = nextStart(in: bytes, from: inner),
                        next < reading.range.upperBound
                    {
                        if let nested = Self.reading(in: bytes, at: next),
                            nested.range.upperBound <= reading.range.upperBound
                        {
                            break
                        }
                        inner = next + 1
                    }
                    if let next = nextStart(in: bytes, from: inner),
                        next < reading.range.upperBound
                    {
                        cursor = next
                        continue
                    }
                }
                found.append(reading)
                cursor = reading.range.upperBound
            }
            return found
        }.map { found in
            let start = text.utf8.index(text.startIndex, offsetBy: found.range.lowerBound)
            let end = text.utf8.index(start, offsetBy: found.range.count)
            return Occurrence(
                placeholder: found.placeholder, range: start..<end, bytes: found.range,
                gluedBefore: glue(before: start, in: text.unicodeScalars),
                gluedAfter: glue(after: end, in: text.unicodeScalars))
        }
    }

    private typealias Bytes = UnsafeBufferPointer<UInt8>

    private static func nextStart(in bytes: Bytes, from start: Int) -> Int? {
        var index = start
        while index + 1 < bytes.count {
            if bytes[index] | 0x20 == UInt8(ascii: "c"),
                bytes[index + 1] | 0x20 == UInt8(ascii: "k")
            {
                return index
            }
            index += 1
        }
        return nil
    }

    /// `CK`, up to eight words, a number of up to six digits and the tag, with a separator between.
    private static func reading(in bytes: Bytes, at start: Int) -> (
        placeholder: Self, range: Range<Int>
    )? {
        var words: [String] = []
        var position = start + 2
        while words.count <= 8, let begin = separatorEnd(in: bytes, at: position) {
            var end = begin
            while end < bytes.count, end - begin <= 32, isWord(bytes[end]) { end += 1 }
            let word = bytes[begin..<end]
            guard (1...32).contains(word.count) else { return nil }
            if !words.isEmpty, word.count <= 6, word.allSatisfy({ (0x30...0x39).contains($0) }),
                let tagStart = separatorEnd(in: bytes, at: end), tagStart + tagLength <= bytes.count
            {
                let tag = String(
                    decoding: bytes[tagStart..<tagStart + tagLength], as: UTF8.self
                ).uppercased()
                if tag.utf8.allSatisfy(tagBytes.contains) {
                    let number = word.reduce(0) { $0 * 10 + Int($1 - 0x30) }
                    return (
                        Self(label: words.joined(separator: "_"), number: number, tag: tag),
                        start..<tagStart + tagLength
                    )
                }
            }
            if words.isEmpty, (0x30...0x39).contains(word[word.startIndex]) { return nil }
            words.append(String(decoding: word, as: UTF8.self).uppercased())
            position = end
        }
        return nil
    }

    private static let tagBytes = Set(String(tagAlphabet).utf8)

    private static func isWord(_ byte: UInt8) -> Bool {
        (0x30...0x39).contains(byte) || (0x61...0x7A).contains(byte | 0x20)
    }

    /// Where a separator that starts at `start` ends: `_`, escaped or not, `-` or `%5F`.
    private static func separatorEnd(in bytes: Bytes, at start: Int) -> Int? {
        guard start < bytes.count else { return nil }
        if bytes[start] == UInt8(ascii: "-") { return start + 1 }
        if bytes[start] == UInt8(ascii: "%") {
            return start + 2 < bytes.count && bytes[start + 1] == UInt8(ascii: "5")
                && bytes[start + 2] | 0x20 == UInt8(ascii: "f") ? start + 3 : nil
        }
        var index = start
        while index < bytes.count, index - start < 4, bytes[index] == UInt8(ascii: "\\") {
            index += 1
        }
        return index < bytes.count && bytes[index] == UInt8(ascii: "_") ? index + 1 : nil
    }

    /// Every stretch of five letters in a text that could be a tag, packed into a number, so a new
    /// tag can avoid them all.
    static func possibleTags(in text: String) -> Set<UInt64> {
        var result: Set<UInt64> = []
        var window: UInt64 = 0
        var length = 0
        for byte in text.utf8 {
            let upper = (0x61...0x7A).contains(byte) ? byte & 0xDF : byte
            guard tagBytes.contains(upper) else {
                length = 0
                continue
            }
            window = (window << 8 | UInt64(upper)) & 0xFF_FFFF_FFFF
            length += 1
            if length >= tagLength { result.insert(window) }
        }
        return result
    }

    static func packed(_ tag: String) -> UInt64 {
        tag.utf8.reduce(0) { $0 << 8 | UInt64($1) }
    }

    static func glue(before index: String.Index, in scalars: String.UnicodeScalarView)
        -> Unicode.Scalar?
    {
        guard index > scalars.startIndex else { return nil }
        let previous = scalars.index(before: index)
        let scalar = scalars[previous]
        guard isGlue(scalar) else { return nil }
        // The letter of an escape (`\n`, `\t`) or of `%3D` ends that, not a name.
        let lead = scalars[..<previous].suffix(2)
        if "nrt".unicodeScalars.contains(scalar), lead.last == "\\" { return nil }
        if lead.count == 2, lead.first == "%", scalar.properties.isASCIIHexDigit,
            lead.last?.properties.isASCIIHexDigit == true
        {
            return nil
        }
        return scalar
    }

    static func glue(after index: String.Index, in scalars: String.UnicodeScalarView)
        -> Unicode.Scalar?
    {
        guard index < scalars.endIndex else { return nil }
        let scalar = scalars[index]
        if isGlue(scalar) { return scalar }
        // `…-old`, `…\_OLD`: the name goes on behind a separator.
        guard scalar == "-" || scalar == "\\" else { return nil }
        let next = scalars.index(after: index)
        guard next < scalars.endIndex else { return nil }
        let follows = scalar == "-" ? isGlue(scalars[next]) : scalars[next] == "_"
        return follows ? scalar : nil
    }

    private static func isGlue(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "_" || scalar.properties.isAlphabetic || ("0"..."9").contains(scalar)
    }
}

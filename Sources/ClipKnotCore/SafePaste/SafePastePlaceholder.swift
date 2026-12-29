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
        /// The letter, digit or `_` that touches it on each side, if any. `CK_…_K7QXR_OLD` is not
        /// the placeholder but a name made from it.
        let gluedBefore: Unicode.Scalar?
        let gluedAfter: Unicode.Scalar?
    }

    private static let separator = #"(?:\\{0,4}_|-|%5[Ff])"#
    private static let pattern = try! NSRegularExpression(
        pattern: "(?i)CK" + separator + "([A-Z][A-Z0-9]{0,31}(?:" + separator
            + "[A-Z0-9]{1,32}){0,7}?)" + separator + #"(\d{1,6})"# + separator + "(["
            + String(tagAlphabet) + "]{5})")
    private static let separators = try! NSRegularExpression(pattern: separator)

    /// The placeholders in `text`, in order. Text in front of a placeholder can read as the start of
    /// one, as in `CK-notes-CK_SECRET_1_K7QXR`, so a reading that `isKnown` refuses is dropped in
    /// favour of one that starts later in it.
    static func occurrences(in text: String, isKnown: (Self) -> Bool) -> [Occurrence] {
        guard mayHoldPlaceholder(text) else { return [] }
        let scalars = text.unicodeScalars
        var result: [Occurrence] = []
        var cursor = text.startIndex
        while let match = pattern.firstMatch(in: text, range: NSRange(cursor..., in: text)),
            let found = occurrence(match, in: text, scalars: scalars)
        {
            if isKnown(found.placeholder) {
                result.append(found)
                cursor = found.range.upperBound
                continue
            }
            let inner = NSRange(
                scalars.index(found.range.lowerBound, offsetBy: 2)..<found.range.upperBound,
                in: text)
            if let match = pattern.firstMatch(in: text, range: inner),
                let nested = occurrence(match, in: text, scalars: scalars)
            {
                cursor = nested.range.lowerBound
            } else {
                result.append(found)
                cursor = found.range.upperBound
            }
        }
        return result
    }

    private static func occurrence(
        _ match: NSTextCheckingResult, in text: String, scalars: String.UnicodeScalarView
    ) -> Occurrence? {
        guard let range = Range(match.range, in: text),
            let label = Range(match.range(at: 1), in: text),
            let digits = Range(match.range(at: 2), in: text), let number = Int(text[digits]),
            let tag = Range(match.range(at: 3), in: text)
        else { return nil }
        let name = String(text[label])
        return Occurrence(
            placeholder: SafePastePlaceholder(
                label: separators.stringByReplacingMatches(
                    in: name, range: NSRange(name.startIndex..., in: name), withTemplate: "_"
                ).uppercased(),
                number: number, tag: text[tag].uppercased()),
            range: range,
            gluedBefore: glue(before: range.lowerBound, in: scalars),
            gluedAfter: glue(after: range.upperBound, in: scalars))
    }

    /// Most text holds no `CK` at all; the pattern is not run on it.
    private static func mayHoldPlaceholder(_ text: String) -> Bool {
        var previousWasC = false
        for byte in text.utf8 {
            let lower = byte | 0x20
            if previousWasC, lower == UInt8(ascii: "k") { return true }
            previousWasC = lower == UInt8(ascii: "c")
        }
        return false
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

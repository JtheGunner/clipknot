import Foundation

public enum AbbreviationError: Error, Equatable, Sendable {
    case tooShort
    case tooLong
    case containsWhitespace
    case containsControlCharacter
}

/// The rules for the abbreviations that expand into a snippet or a template. Case matters.
public enum Abbreviation {
    public static let minimumLength = 2
    public static let maximumLength = 32

    /// The form an abbreviation is stored and compared in: without surrounding whitespace, in
    /// Unicode NFC.
    public static func normalised(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
    }

    /// Why a normalised abbreviation cannot be used; nil when it can.
    public static func problem(in text: String) -> AbbreviationError? {
        if text.contains(where: \.isWhitespace) { return .containsWhitespace }
        let isUntypeable = text.unicodeScalars.contains {
            $0.properties.generalCategory == .control
                || $0.properties.generalCategory == .privateUse
        }
        if isUntypeable { return .containsControlCharacter }
        if text.count < minimumLength { return .tooShort }
        if text.count > maximumLength { return .tooLong }
        return nil
    }

    /// Two abbreviations conflict when they are equal or one contains the other: the shorter one
    /// would fire while the longer one is being typed.
    public static func conflict(_ first: String, _ second: String) -> Bool {
        let (short, long) =
            first.count <= second.count
            ? (Array(first), Array(second)) : (Array(second), Array(first))
        return long.indices.contains { long[$0...].starts(with: short) }
    }
}

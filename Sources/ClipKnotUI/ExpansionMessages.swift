import ClipKnotCore

/// What the areas say about abbreviations.
enum ExpansionMessages {
    static var rules: String {
        String(
            localized:
                "\(Abbreviation.minimumLength) to \(Abbreviation.maximumLength) characters without spaces, case matters. Recommended: start with a special character, for example “;sig”."
        )
    }

    static func label(_ abbreviation: String) -> String {
        String(localized: "Abbreviation \(abbreviation)")
    }

    /// Why an abbreviation was not taken; nil when it was.
    static func problem(of outcome: TextExpansionOutcome) -> String? {
        switch outcome {
        case .saved, .removed: nil
        case .invalid(let error): describe(error)
        case .conflict(let conflict): describe(conflict)
        case .ownerNotFound: String(localized: "The element no longer exists.")
        }
    }

    static func describe(_ error: AbbreviationError) -> String {
        switch error {
        case .tooShort:
            String(
                localized:
                    "The abbreviation needs at least \(Abbreviation.minimumLength) characters.")
        case .tooLong:
            String(
                localized:
                    "The abbreviation can have at most \(Abbreviation.maximumLength) characters.")
        case .containsWhitespace: String(localized: "The abbreviation cannot contain spaces.")
        case .containsControlCharacter:
            String(localized: "The abbreviation contains a character that cannot be typed.")
        }
    }

    static func describe(_ conflict: AbbreviationConflict) -> String {
        switch conflict.owner {
        case .snippet:
            String(
                localized:
                    "Collides with the abbreviation “\(conflict.abbreviation)” of the snippet “\(conflict.ownerTitle)”. Abbreviations cannot be the same or contain each other."
            )
        case .template:
            String(
                localized:
                    "Collides with the abbreviation “\(conflict.abbreviation)” of the template “\(conflict.ownerTitle)”. Abbreviations cannot be the same or contain each other."
            )
        }
    }
}

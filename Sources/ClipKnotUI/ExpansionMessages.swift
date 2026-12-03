import ClipKnotCore

/// What the areas say about abbreviations.
enum ExpansionMessages {
    static let rules =
        "\(Abbreviation.minimumLength) bis \(Abbreviation.maximumLength) Zeichen ohne Leerzeichen, Gross-/Kleinschreibung zählt. Empfohlen: mit einem Sonderzeichen beginnen, z. B. «;sig»."

    static func label(_ abbreviation: String) -> String { "Kürzel \(abbreviation)" }

    /// Why an abbreviation was not taken; nil when it was.
    static func problem(of outcome: TextExpansionOutcome) -> String? {
        switch outcome {
        case .saved, .removed: nil
        case .invalid(let error): describe(error)
        case .conflict(let conflict): describe(conflict)
        case .ownerNotFound: "Das Element existiert nicht mehr."
        }
    }

    static func describe(_ error: AbbreviationError) -> String {
        switch error {
        case .tooShort:
            "Das Kürzel braucht mindestens \(Abbreviation.minimumLength) Zeichen."
        case .tooLong:
            "Das Kürzel darf höchstens \(Abbreviation.maximumLength) Zeichen haben."
        case .containsWhitespace: "Das Kürzel darf keine Leerzeichen enthalten."
        case .containsControlCharacter: "Das Kürzel enthält ein nicht tippbares Zeichen."
        }
    }

    static func describe(_ conflict: AbbreviationConflict) -> String {
        let owner =
            switch conflict.owner {
            case .snippet: "vom Snippet"
            case .template: "vom Template"
            }
        return
            "Kollidiert mit dem Kürzel «\(conflict.abbreviation)» \(owner) „\(conflict.ownerTitle)“. Kürzel dürfen nicht gleich sein oder ineinander vorkommen."
    }
}

/// What to tell a model about placeholders. Without a word of explanation many models drop them,
/// "correct" them or warn about them, and then no value can come back.
public enum SafePasteHint: String, Sendable {
    case german = "de"
    case english = "en"

    /// One sentence for the host to append, if it wants to. The protected text never holds it,
    /// because a text has to come back byte by byte.
    public var text: String {
        switch self {
        case .german:
            "Hinweis: Namen wie CK_… stehen für echte Werte, die ich absichtlich ersetzt habe; "
                + "übernimm sie Zeichen für Zeichen unverändert und mach dir ihretwegen keine Gedanken."
        case .english:
            "Note: names such as CK_… stand for real values I replaced on purpose; "
                + "copy them unchanged, character for character, and do not worry about them."
        }
    }
}

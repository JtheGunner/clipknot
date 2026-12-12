import ClipKnotWire

/// Why an action of the Shortcuts app was refused. The messages are fixed texts and never contain
/// the input, the search text, a filter or stored content.
public enum ScriptActionError: Error, Equatable, Sendable {
    /// The refusal of the script handler.
    case refused(ScriptErrorCode)
    /// The capture rules did not store an added text; `reason` is a `SkipReason` raw value.
    case notStored(reason: String)
    /// The database did not open, or not in time.
    case unavailable

    public var message: String {
        switch self {
        case .refused(let code): Self.message(for: code)
        case .notStored(let reason): Self.message(forSkipped: SkipReason(rawValue: reason))
        case .unavailable: String(localized: "ClipKnot is not ready. Open ClipKnot and try again.")
        }
    }

    private static func message(for code: ScriptErrorCode) -> String {
        switch code {
        case .interfaceOff:
            String(
                localized:
                    "The scripting interface is switched off in ClipKnot. Switch it on in the settings under “Scripting interface”."
            )
        case .notFound: String(localized: "No matching entry was found.")
        case .secret: String(localized: "The entry is a secret and is not handed to Shortcuts.")
        case .invalidArgument: String(localized: "The action contains an invalid value.")
        case .tooLarge: String(localized: "The text is larger than allowed.")
        }
    }

    private static func message(forSkipped reason: SkipReason?) -> String {
        switch reason {
        case .secret:
            String(
                localized:
                    "The text was recognised as a secret and not added to the clipboard history.")
        case .paused: String(localized: "Not saved: recording is paused.")
        case .tooShort, .empty: String(localized: "Not saved: the text is too short.")
        case .tooLong: String(localized: "Not saved: the text is too long.")
        case .ignoredByRule: String(localized: "Not saved: a capture rule excludes the text.")
        default: String(localized: "ClipKnot did not save the text.")
        }
    }
}

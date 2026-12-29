import Foundation

/// Everything ClipKnot offers a global shortcut for.
public enum ShortcutAction: String, CaseIterable, Codable, Sendable {
    case openPalette
    case openSnippetPalette
    case pasteNextQueued
    case newNote
    case pastePreviousItem
    case pasteWithLastFilter
    case pasteOriginal
    case pastePlaceholders

    /// Only available while safe paste is on.
    public static let ofSafePaste: [ShortcutAction] = [.pasteOriginal, .pastePlaceholders]

    /// Tells the hotkeys of this process apart. The values are fixed, and new actions get new
    /// numbers.
    public var hotKeyIdentifier: UInt32 {
        switch self {
        case .openPalette: 1
        case .openSnippetPalette: 2
        case .pasteNextQueued: 3
        case .newNote: 79
        case .pastePreviousItem: 77
        case .pasteWithLastFilter: 78
        case .pasteOriginal: 80
        case .pastePlaceholders: 81
        }
    }

    /// The module the action belongs to; the action is unavailable while the module is off.
    public var module: AppModule? {
        switch self {
        case .openSnippetPalette: .snippets
        case .newNote: .notes
        case .openPalette, .pasteNextQueued, .pastePreviousItem, .pasteWithLastFilter,
            .pasteOriginal, .pastePlaceholders:
            nil
        }
    }

    /// Shown in the settings window.
    public var title: String {
        switch self {
        case .openPalette: String(localized: "Open search palette")
        case .openSnippetPalette: String(localized: "Open snippet search")
        case .pasteNextQueued: String(localized: "Paste next queued entry")
        case .newNote: String(localized: "New note")
        case .pastePreviousItem: String(localized: "Paste previous item")
        case .pasteWithLastFilter: String(localized: "Paste current entry with last filter")
        case .pasteOriginal: String(localized: "Paste the original (safe paste)")
        case .pastePlaceholders:
            String(localized: "Paste with placeholders (safe paste)")
        }
    }

    /// The combination used until the user picks another one.
    public var defaultShortcut: KeyShortcut {
        let controlOption: ShortcutModifiers = [.control, .option]
        let keyCode =
            switch self {
            case .openPalette: 9  // V
            case .openSnippetPalette: 1  // S
            case .pasteNextQueued: 45  // N
            case .newNote: 40  // K
            case .pastePreviousItem: 35  // P
            case .pasteWithLastFilter: 3  // F
            case .pasteOriginal: 31  // O
            case .pastePlaceholders: 37  // L
            }
        return KeyShortcut(keyCode: keyCode, modifiers: controlOption)
    }
}

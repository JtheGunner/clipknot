/// What the palette searches. The declaration order is the Tab order and the order of the switcher
/// segments.
public enum PaletteMode: CaseIterable, Sendable {
    case clipboard
    /// Suggested, pinned and starred clipboard history entries.
    case suggestions
    case snippets
    case templates
    /// The paste queue, in paste order.
    case queue

    /// Whether the rows are clipboard history entries, whose ids can be looked up as such.
    public var showsClipboardEntries: Bool { self == .clipboard || self == .suggestions }

    /// The module the mode belongs to; the mode is not available while the module is off.
    public var module: AppModule? {
        switch self {
        case .snippets: .snippets
        case .templates: .templates
        case .clipboard, .suggestions, .queue: nil
        }
    }

    /// Whether the palette may show the mode, given which modules are on.
    public func isAvailable(isEnabled: (AppModule) -> Bool) -> Bool {
        module.map(isEnabled) ?? true
    }

    /// The available mode that follows in the order, starting over after the last one. This mode
    /// itself when it is the only one available, the clipboard when none is.
    public func next(isAvailable: (PaletteMode) -> Bool) -> PaletteMode {
        let order = Self.allCases
        let start = order.firstIndex(of: self) ?? 0
        return (1...order.count)
            .map { order[(start + $0) % order.count] }
            .first(where: isAvailable) ?? .clipboard
    }

    /// The label of the switcher segment.
    public var title: String {
        switch self {
        case .clipboard: String(localized: "Clipboard")
        case .suggestions: String(localized: "Suggestions")
        case .snippets: "Snippets"
        case .templates: "Templates"
        case .queue: String(localized: "Queue")
        }
    }

    /// The hint in the empty search field.
    public var placeholder: String {
        switch self {
        case .clipboard: String(localized: "Search the clipboard … (@Pasteboard filters)")
        case .suggestions: String(localized: "Suggestions (typing searches the clipboard)")
        case .snippets: String(localized: "Search snippets …")
        case .templates: String(localized: "Search templates …")
        case .queue: String(localized: "Queue (⌥↑ ⌥↓ reorder, ⌘⌫ remove)")
        }
    }
}

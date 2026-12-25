/// A key press as the event tap sees it. Held in memory only, never stored or logged.
public struct KeyStroke: Sendable, Equatable {
    public let keyCode: Int
    /// What the keyboard layout produces for the key; empty for a dead key.
    public let characters: String
    public let command: Bool
    public let control: Bool
    public let option: Bool

    public init(
        keyCode: Int, characters: String, command: Bool = false, control: Bool = false,
        option: Bool = false
    ) {
        self.keyCode = keyCode
        self.characters = characters
        self.command = command
        self.control = control
        self.option = option
    }
}

/// What a key press means for the typed text.
public enum KeyInput: Sendable, Equatable {
    case text(String)
    case deleteBackward
    /// The cursor moved or the text ended: what was typed so far no longer counts.
    case reset
    /// Something was typed that cannot be known, such as a dead key.
    case unknown

    /// Virtual key codes that move the cursor or end the input: Return, Tab, Escape, keypad
    /// Enter, Help, Home, Page Up, Forward Delete, End, Page Down and the four arrows.
    private static let resettingKeyCodes: Set<Int> = [
        36, 48, 53, 76, 114, 115, 116, 117, 119, 121, 123, 124, 125, 126,
    ]
    private static let backspaceKeyCode = 51

    public static func classify(_ stroke: KeyStroke) -> KeyInput {
        if stroke.command || stroke.control { return .reset }
        // Option+Backspace deletes a word. Other Option combinations type characters.
        if stroke.keyCode == backspaceKeyCode { return stroke.option ? .reset : .deleteBackward }
        if resettingKeyCodes.contains(stroke.keyCode) { return .reset }
        if stroke.characters.isEmpty { return .unknown }
        // Function keys report characters from the private use area.
        let isTyped = stroke.characters.unicodeScalars.allSatisfy {
            $0.properties.generalCategory != .control
                && $0.properties.generalCategory != .privateUse
        }
        return isTyped ? .text(stroke.characters) : .reset
    }
}

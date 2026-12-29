import Foundation

/// Tells the text window of a code editor from everything else in the same app: its terminal, its
/// chats and their input fields. Only what is known for certain counts as the text window, because
/// that one gets the original.
public enum SafePasteEditorFocus {
    /// What Accessibility says about the element with the keyboard or one around it.
    public struct Element: Sendable, Equatable {
        public var role: String
        public var label: String
        /// The classes of a web page, for the editors that are built as one.
        public var classes: [String]

        public init(role: String, label: String = "", classes: [String] = []) {
            self.role = role
            self.label = label
            self.classes = classes
        }
    }

    /// How many elements `isTextWindow` looks at.
    public static let depth = 4

    /// - Parameter path: the element with the keyboard, then those around it, from the inside out.
    public static func isTextWindow(_ path: [Element]) -> Bool {
        guard path.count >= depth, path[0].role == "AXTextArea" else { return false }
        return isVSCode(path) || isJetBrains(path) || isXcode(path[0])
    }

    /// VS Code and what is made from it. A chat uses the same text field, but not directly in an
    /// `editor-instance`, also when it opens inside a file.
    private static func isVSCode(_ path: [Element]) -> Bool {
        !textFields.isDisjoint(with: path[0].classes)
            && path[1].classes.contains("overflow-guard")
            && path[2].classes.contains("monaco-editor")
            && path[3].classes.contains("editor-instance")
    }

    private static let textFields: Set<String> = [
        "native-edit-context", "inputarea", "ime-text-area",
    ]

    /// A file is a tab of the editor area. The terminal tells nothing about itself.
    private static func isJetBrains(_ path: [Element]) -> Bool {
        let label = path[0].label.lowercased()
        return label.contains("editor") && !label.contains("terminal")
            && path[1...3].map(\.role) == ["AXScrollArea", "AXRadioButton", "AXTabGroup"]
    }

    // MARK: - Browsers

    /// How far `isAddressBar` follows the elements outwards.
    public static let addressBarDepth = 16

    /// A page can call anything a toolbar, so the way must lead past no page up to the window.
    public static func isAddressBar(_ path: [Element]) -> Bool {
        let roles = path.map(\.role)
        guard let field = roles.first, ["AXTextField", "AXComboBox"].contains(field) else {
            return false
        }
        return roles.contains("AXToolbar") && roles.last == "AXWindow"
            && !roles.contains("AXWebArea")
    }

    private static func isXcode(_ element: Element) -> Bool { element.label == "Source Editor" }
}

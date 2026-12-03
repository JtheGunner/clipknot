import CoreGraphics

/// Marks the events ClipKnot posts itself, so its own key tap does not read them back.
enum SyntheticEvent {
    /// "ClipKnot" as bytes.
    private static let marker: Int64 = 0x436C_6970_4B6E_6F74

    static func mark(_ event: CGEvent?) {
        event?.setIntegerValueField(.eventSourceUserData, value: marker)
    }

    static func isMarked(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == marker
    }
}

extension PasteOutcome {
    /// The hint shown when an entry was not pasted; nil after a successful paste.
    public var notice: String? {
        switch self {
        case .pasted: nil
        case .copiedOnly(.accessibilityMissing):
            String(localized: "Copied only – allow Accessibility in Settings to paste.")
        case .copiedOnly(.noTargetApp):
            String(localized: "Copied only – no other app in the foreground.")
        case .copiedOnly(.focusNotReturned):
            String(localized: "Copied only – the previous app could not be activated.")
        // Safe paste says why itself.
        case .copiedOnly(.notPrepared): nil
        case .copyFailed: String(localized: "Copying failed.")
        }
    }
}

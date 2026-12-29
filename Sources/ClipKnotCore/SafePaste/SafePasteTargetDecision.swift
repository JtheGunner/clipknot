/// What a paste into a target does.
public struct SafePasteDecision: Sendable, Equatable {
    public let target: SafePasteTarget.Classification
    /// An ordinary clip arrives with placeholders.
    public let protectsClips: Bool
    /// An answer copied from an AI chat arrives with placeholders as well.
    public let protectsAnswers: Bool
}

extension SafePasteTarget {
    public func decision() -> SafePasteDecision {
        let target = classified()
        return switch target.targetClass {
        case .aiChat: .init(target: target, protectsClips: true, protectsAnswers: true)
        case .terminal: .init(target: target, protectsClips: true, protectsAnswers: false)
        case .editor where target.isTextWindow:
            .init(target: target, protectsClips: false, protectsAnswers: false)
        case .editor:
            // Its terminal, a chat in it, or a place nobody can tell.
            .init(target: target, protectsClips: true, protectsAnswers: target.hasAIPanel)
        case .login, .other: .init(target: target, protectsClips: false, protectsAnswers: false)
        }
    }
}

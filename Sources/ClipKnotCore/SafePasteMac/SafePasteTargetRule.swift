import Foundation

/// What is known about the app in front.
public struct SafePasteFacts: Sendable, Equatable {
    public var bundleID: String?
    /// Address of the front tab of a browser; nil when it could not be read.
    public var url: String?
    public var title: String?
    /// The programs in the foreground of the terminals of this app.
    public var processes: [String]
    /// The keyboard is in the text window of an editor.
    public var isInTextWindow: Bool

    public init(
        bundleID: String? = nil, url: String? = nil, title: String? = nil, processes: [String] = [],
        isInTextWindow: Bool = false
    ) {
        self.bundleID = bundleID
        self.url = url
        self.title = title
        self.processes = processes
        self.isInTextWindow = isInTextWindow
    }
}

/// What a target gets. The classification behind it is plugged in, see `SafePasteTargetReader`.
public struct SafePasteTargetRule: Sendable, Equatable {
    /// The kind of target: `ai-chat`, `terminal`, `editor`, `login`, `other`.
    public var kind: String
    /// An ordinary clip arrives with placeholders.
    public var protectsClips: Bool
    /// An answer copied from an AI chat arrives with placeholders as well.
    public var protectsAnswers: Bool
    /// What is copied here is an answer. In another place that keeps answers with placeholders,
    /// such as an editor with an AI chat in it, only a text with known placeholders is one.
    public var isAIChat: Bool

    public init(
        kind: String, protectsClips: Bool, protectsAnswers: Bool,
        isAIChat: Bool
    ) {
        self.kind = kind
        self.protectsClips = protectsClips
        self.protectsAnswers = protectsAnswers
        self.isAIChat = isAIChat
    }

    /// The rule for a target. It follows the decision, not the class: an editor with an AI chat in
    /// it is an editor and keeps the placeholders of an answer all the same.
    public init(_ facts: SafePasteFacts) {
        let decision = SafePasteTarget(
            app: facts.bundleID, url: facts.url, title: facts.title,
            processes: facts.processes.isEmpty ? nil : facts.processes,
            isInTextWindow: facts.isInTextWindow
        ).decision()
        self.init(
            kind: decision.target.targetClass.rawValue,
            protectsClips: decision.protectsClips, protectsAnswers: decision.protectsAnswers,
            isAIChat: decision.target.targetClass == .aiChat)
    }

    /// For a target that cannot be told: nothing real gets there.
    public static let aiChat = SafePasteTargetRule(
        kind: "ai-chat", protectsClips: true, protectsAnswers: true, isAIChat: true)
    public static let other = SafePasteTargetRule(
        kind: "other", protectsClips: false, protectsAnswers: false, isAIChat: false)

    /// The rule for a paste that may arrive in either: the stricter one.
    public func stricter(with other: SafePasteTargetRule) -> SafePasteTargetRule {
        if other.protectsClips != protectsClips { return other.protectsClips ? other : self }
        return other.protectsAnswers && !protectsAnswers ? other : self
    }
}

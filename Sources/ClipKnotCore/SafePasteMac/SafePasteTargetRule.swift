import Foundation

/// What is known about the app in front.
public struct SafePasteFacts: Sendable, Equatable {
    public var bundleID: String?
    /// Address of the front tab of a browser; nil when it could not be read.
    public var url: String?
    public var title: String?
    /// The programs in the foreground of the terminals of this app.
    public var processes: [String]

    public init(
        bundleID: String? = nil, url: String? = nil, title: String? = nil, processes: [String] = []
    ) {
        self.bundleID = bundleID
        self.url = url
        self.title = title
        self.processes = processes
    }
}

/// What a target gets. The classification behind it is plugged in, see `SafePasteTargetReader`.
public struct SafePasteTargetRule: Sendable, Equatable {
    /// The kind of target, for the log: `ai-chat`, `terminal`, `editor`, `login`, `other`.
    public var kind: String
    /// The AI tool in it, if one was recognised.
    public var tool: String?
    /// An ordinary clip arrives with placeholders.
    public var protectsClips: Bool
    /// An answer copied from an AI chat arrives with placeholders as well.
    public var protectsAnswers: Bool
    /// What is copied here is an answer. In another place that keeps answers with placeholders,
    /// such as an editor with an AI chat in it, only a text with known placeholders is one.
    public var isAIChat: Bool
    /// For the log: the app, and the host of the page in a browser.
    public var app: String?
    public var host: String?

    public init(
        kind: String, tool: String? = nil, protectsClips: Bool, protectsAnswers: Bool,
        isAIChat: Bool, app: String? = nil, host: String? = nil
    ) {
        self.kind = kind
        self.tool = tool
        self.protectsClips = protectsClips
        self.protectsAnswers = protectsAnswers
        self.isAIChat = isAIChat
        self.app = app
        self.host = host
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

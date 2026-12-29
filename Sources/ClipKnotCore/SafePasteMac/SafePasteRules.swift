import Foundation

/// What holds on this Mac: the policy of the organisation, if there is one, together with the
/// choices of the user. A value; made anew after every change.
public struct SafePasteRules: Sendable {
    public let managed: ManagedSafePastePolicy
    /// With the choices of the user.
    private let policy: SafePastePolicy
    /// Without what the user loosened, for the places that are not theirs to loosen.
    private let strictPolicy: SafePastePolicy

    public let isEnabled: Bool

    public init(
        managed: ManagedSafePastePolicy = .absent, isSwitchedOn: Bool? = nil,
        choices: SafePasteControl.Choices = .init()
    ) {
        self.managed = managed
        var user = SafePastePolicy()
        user.enabled = isSwitchedOn
        let base = managed.policy ?? SafePastePolicy()
        strictPolicy = base.merged(with: user)
        let loosened = SafePastePolicy.Behaviour(paste: .allow, pasteAnswer: .allow)
        if choices.terminals == .withAITool { user.behaviours[.terminal] = loosened }
        if !choices.protectsEditors { user.behaviours[.editor] = loosened }
        policy = base.merged(with: user)
        // Without a policy the feature is off until the user switches it on.
        isEnabled = managed.policy == nil ? isSwitchedOn ?? false : policy.isEnabled
    }

    /// The user cannot switch it off or loosen anything.
    public var isLocked: Bool { managed.policy?.locked ?? false }
    public var organisation: String? { managed.policy?.organisation }
    public var original: SafePastePolicy.Original { policy.allowsOriginal }
    public var vaultLifetime: TimeInterval { policy.vaultLifetime }
    /// The log belongs to the organisation, so its lines name the policy as it was installed.
    public var auditPolicy: SafePastePolicy? {
        managed.policy.flatMap { $0.isAuditEnabled ? $0 : nil }
    }

    public func forms(recognizer: (any TextRecognizing)? = nil) -> SafePasteForms {
        .standard(
            engine: policy.makeEngine(),
            detector: SecretDetector(allowedHashes: policy.allowedValues), recognizer: recognizer)
    }

    /// The rule for a target. It follows the decision, not the class: an editor with an AI chat in
    /// it is an editor and keeps the placeholders of an answer all the same.
    public func rule(for facts: SafePasteFacts) -> SafePasteTargetRule {
        let target = SafePasteTarget(
            app: facts.bundleID, url: facts.url, title: facts.title,
            processes: facts.processes.isEmpty ? nil : facts.processes)
        var decision = strictPolicy.decision(for: target)
        // Switching the editors off is not meant for one that hands the text to an AI.
        if decision.target.targetClass != .editor || decision.pasteAnswer == .allow {
            decision = policy.decision(for: target)
        }
        return SafePasteTargetRule(
            kind: decision.target.targetClass.rawValue, tool: decision.target.tool,
            protectsClips: decision.paste == .protect,
            protectsAnswers: decision.pasteAnswer == .protect,
            isAIChat: decision.target.targetClass == .aiChat, app: facts.bundleID,
            host: facts.url.flatMap { URL(string: $0)?.host })
    }
}

/// The rules in force, readable from any thread.
public final class CurrentSafePasteRules: @unchecked Sendable {
    private let lock = NSLock()
    private var rules: SafePasteRules

    public init(_ rules: SafePasteRules = SafePasteRules()) { self.rules = rules }

    public var value: SafePasteRules {
        get { lock.withLock { rules } }
        set { lock.withLock { rules = newValue } }
    }
}

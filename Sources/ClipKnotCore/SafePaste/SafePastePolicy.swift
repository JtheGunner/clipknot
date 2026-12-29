import Foundation

/// What a team or a user decided about safe paste: one JSON file, installed by device management,
/// or the user's own settings in the same form. See `docs/safe-paste-teams.md`.
///
/// A field that is absent decides nothing. Unknown fields are reported, not refused, so an older
/// ClipKnot reads a newer file. Anything else that is wrong makes the whole file invalid: half a
/// policy would look like protection that is not there (`SafePastePolicy.strict`).
public struct SafePastePolicy: Sendable, Equatable {
    public enum Action: String, Sendable, Codable {
        case protect
        case allow
    }

    /// What a paste into one class of target does. Absent means the built-in behaviour.
    public struct Behaviour: Sendable, Equatable {
        public var paste: Action?
        public var pasteAnswer: Action?
    }

    /// Whether the original may go into a protected place when the user asks for it.
    public enum Original: String, Sendable, Codable, CaseIterable {
        case allowed
        /// Allowed, once one of `SafePasteAudit.Reason` is picked.
        case reason
        case forbidden
    }

    /// A place the built-in list does not know, or knows as something else.
    public struct ExtraTarget: Sendable, Equatable {
        public enum Place: Sendable, Equatable {
            case app(String)
            case host(String, port: Int?)
            /// A program in a terminal.
            case process(String)
        }
        public let place: Place
        public let targetClass: SafePasteTargetClass
        public let tool: String?
        /// Added by a user under a locked policy: it may protect a place, but not open one.
        var onlyTightens = false
    }

    /// A pattern of the organisation, such as a customer number.
    public struct OwnPattern: Sendable, Equatable {
        public let label: String
        public let pattern: SafePastePolicyPattern
    }

    public struct Audit: Sendable, Equatable {
        public var isEnabled: Bool?
        public var folder: String?
        /// Whether the log may name the host of a web page.
        public var namesHosts: Bool?
    }

    public static let supportedVersion = 1

    /// The administrator's name for this state of the policy. It goes into the log.
    public var revision: String?
    public var organisation: String?
    public var enabled: Bool?
    public var locked = false
    public var behaviours: [SafePasteTargetClass: Behaviour] = [:]
    public var extraTargets: [ExtraTarget] = []
    /// Places in which nothing is replaced.
    public var exempt: [ExtraTarget.Place] = []
    public var patterns: [OwnPattern] = []
    /// `ContentHashing.exactHash` of values that are no secrets, such as the keys of a test system.
    public var allowedValues: Set<String> = []
    public var original: Original?
    public var vaultLifetimeHours: Int?
    public var audit = Audit()

    public init() {}

    /// Stands in for a policy that cannot be read: on, not to be switched off, nothing exempt.
    public static let strict: SafePastePolicy = {
        var policy = SafePastePolicy()
        policy.enabled = true
        policy.locked = true
        for target in [SafePasteTargetClass.aiChat, .terminal, .editor] {
            policy.behaviours[target] = Behaviour(paste: .protect, pasteAnswer: .protect)
        }
        policy.original = .forbidden
        return policy
    }()

    // MARK: - Decisions

    public var isEnabled: Bool { enabled ?? true }
    public var allowsOriginal: Original { original ?? .allowed }
    /// The log is off until somebody asks for it.
    public var isAuditEnabled: Bool { audit.isEnabled ?? false }
    public var vaultLifetime: TimeInterval {
        vaultLifetimeHours.map { TimeInterval($0) * 3_600 } ?? SafePasteVault.defaultLifetime
    }

    /// `revision`, or a hash if the administrator gave none.
    public var identifier: String {
        revision ?? "sha256-" + ContentHashing.exactHash(canonicalText).prefix(12)
    }

    public func behaviour(of target: SafePasteTargetClass) -> (paste: Action, pasteAnswer: Action) {
        let builtIn: (paste: Action, pasteAnswer: Action) =
            switch target {
            case .aiChat: (.protect, .protect)
            case .terminal, .editor: (.protect, .allow)
            case .login, .other: (.allow, .allow)
            }
        let own = behaviours[target]
        return (own?.paste ?? builtIn.paste, own?.pasteAnswer ?? builtIn.pasteAnswer)
    }

    public struct Decision: Sendable, Equatable {
        public let target: SafePasteTarget.Classification
        /// For an ordinary clip.
        public let paste: Action
        /// For an answer copied from an AI chat.
        public let pasteAnswer: Action
    }

    public func decision(for target: SafePasteTarget) -> Decision {
        let kind = target.classified(extra: extraTargets)
        guard isEnabled, !isExempt(target) else {
            return Decision(target: kind, paste: .allow, pasteAnswer: .allow)
        }
        var behaviour = behaviour(at: kind)
        let managed = extraTargets.filter { !$0.onlyTightens }
        if managed.count < extraTargets.count {
            // Without what the user added, the place may be one the policy protects more.
            let other = self.behaviour(at: target.classified(extra: managed))
            if other.paste == .protect { behaviour.paste = .protect }
            if other.pasteAnswer == .protect { behaviour.pasteAnswer = .protect }
        }
        return Decision(target: kind, paste: behaviour.paste, pasteAnswer: behaviour.pasteAnswer)
    }

    private func behaviour(at place: SafePasteTarget.Classification)
        -> (paste: Action, pasteAnswer: Action)
    {
        var behaviour = behaviour(of: place.targetClass)
        // What is pasted may reach a model, unless the policy decided about editors itself.
        if place.hasAIPanel, behaviours[place.targetClass]?.pasteAnswer == nil {
            behaviour.pasteAnswer = .protect
        }
        return behaviour
    }

    private func isExempt(_ target: SafePasteTarget) -> Bool {
        let app = SafePasteTarget.appName(target.app)
        let address = target.url.flatMap(SafePasteAddress.init)
        return exempt.contains { $0.matches(app: app, address: address) }
    }

    /// The engine with this policy's patterns and allowed values.
    public func makeEngine() -> SafePasteEngine {
        let detector = SecretDetector(allowedHashes: allowedValues)
        guard !patterns.isEmpty else { return SafePasteEngine(detector: detector) }
        return SafePasteEngine(detector: detector) { [patterns, allowedValues] text in
            SafePastePolicyPattern.findings(of: patterns, in: text, allowedHashes: allowedValues)
        }
    }

    // MARK: - Merging

    /// What holds when the organisation decided this and the user decided `user`.
    ///
    /// A locked policy can only be made stricter. Otherwise the user's choice comes first, except
    /// for the log, which belongs to the organisation that configured it.
    public func merged(with user: SafePastePolicy) -> SafePastePolicy {
        var result = self
        result.patterns += user.patterns.filter { !patterns.contains($0) }
        guard locked else {
            result.enabled = user.enabled ?? enabled
            result.behaviours.merge(user.behaviours) { managed, own in
                Behaviour(
                    paste: own.paste ?? managed.paste,
                    pasteAnswer: own.pasteAnswer ?? managed.pasteAnswer)
            }
            result.extraTargets = user.extraTargets + extraTargets
            result.exempt += user.exempt
            result.allowedValues.formUnion(user.allowedValues)
            result.original = user.original ?? original
            result.vaultLifetimeHours = user.vaultLifetimeHours ?? vaultLifetimeHours
            if audit == Audit() { result.audit = user.audit }
            return result
        }
        for target in SafePasteTargetClass.allCases {
            // An undecided field stays undecided: spelled out, it would loosen AI editors.
            let managed = behaviours[target]
            guard let own = user.behaviours[target] else { continue }
            result.behaviours[target] = Behaviour(
                paste: own.paste == .protect ? .protect : managed?.paste,
                pasteAnswer: own.pasteAnswer == .protect ? .protect : managed?.pasteAnswer)
        }
        result.extraTargets += user.extraTargets.filter { $0.targetClass == .aiChat }.map {
            var target = $0
            target.onlyTightens = true
            return target
        }
        let strictness = Original.allCases
        result.original = [allowsOriginal, user.allowsOriginal].max {
            strictness.firstIndex(of: $0)! < strictness.firstIndex(of: $1)!
        }
        if let own = user.vaultLifetimeHours {
            let limit = vaultLifetimeHours ?? Int(SafePasteVault.defaultLifetime / 3_600)
            result.vaultLifetimeHours = min(own, limit)
        }
        return result
    }
}

extension SafePastePolicy.ExtraTarget {
    func matches(process: String) -> Bool {
        guard case .process(let name) = place else { return false }
        let line = process.replacingOccurrences(of: "\\", with: "/").lowercased()
        return line.split(whereSeparator: \.isWhitespace).prefix(2)
            .contains { SafePasteTarget.programName($0) == name }
    }
}

extension SafePastePolicy.ExtraTarget.Place {
    func matches(app: String, address: SafePasteAddress?) -> Bool {
        switch self {
        case .app(let name): name == app
        case .host(let host, let port):
            address.map {
                $0.isWeb && SafePasteAddress.host($0.host, isIn: host)
                    && (port == nil || port == $0.effectivePort)
            } ?? false
        case .process: false
        }
    }
}

import Foundation

/// The engine behind one JSON request and one JSON answer, for the hosts that are not written in
/// Swift: the browser extension, the Windows guard and the test harness. One object per line.
///
/// `protect`, `restore`, `load`, `export`, `import`, `forget`, and for all sessions together
/// `configure`, `classify`, `audit`, `report`. Sessions do not see each other.
public final class SafePasteService {
    private struct Request: Decodable {
        struct Mapping: Decodable {
            let placeholder: String
            let value: String
        }
        let op: String
        var session: String?
        var text: String?
        var entries: [Mapping]?
        var vault: SafePasteVault?
        /// False hands out a value in a link the user confirmed.
        var checksLinks: Bool?
        /// `protect`: the language of the sentence that explains the placeholders to a model.
        var hint: String?

        /// `classify`: either the target as one object, or its fields side by side.
        var target: SafePasteTarget?
        var bundleId: String?
        var exe: String?
        var url: String?
        var title: String?
        var processes: [String]?

        var event: SafePasteAudit.Event?
        var previous: String?
        var logs: [SafePasteAuditReport.Log]?
        var anchors: [String: String]?

        /// The two forms as one; the object wins where both name a field.
        var place: SafePasteTarget {
            SafePasteTarget(
                app: target?.app ?? bundleId ?? exe, url: target?.url ?? url,
                title: target?.title ?? title, processes: target?.processes ?? processes)
        }
    }

    /// `configure`, read on its own: a policy of the wrong shape has to end in the strictest
    /// behaviour, not in a request that is merely refused.
    private struct Configuration: Decodable {
        let op: String
        /// The object, or the text of the file. The text also shows when the file is broken.
        var policy: SafePasteJSON?
        /// The user's own choices, in the same form.
        var settings: SafePasteJSON?
    }

    /// What a host has to know of the policy that now holds.
    private struct Effective: Encodable {
        struct Audit: Encodable {
            let enabled: Bool
            let folder: String?
            let hosts: Bool
        }
        let enabled: Bool
        let locked: Bool
        let organisation: String?
        let revision: String
        let original: String
        let vaultLifetimeHours: Int
        let audit: Audit

        init(_ policy: SafePastePolicy) {
            enabled = policy.isEnabled
            locked = policy.locked
            organisation = policy.organisation
            revision = policy.identifier
            original = policy.allowsOriginal.rawValue
            vaultLifetimeHours = Int(policy.vaultLifetime / 3_600)
            audit = Audit(
                enabled: policy.isAuditEnabled, folder: policy.audit.folder,
                hosts: policy.audit.namesHosts ?? false)
        }
    }

    private struct Response: Encodable {
        var ok = true
        var text: String?
        var replaced: Int?
        var placeholders: [String]?
        var blocked: Bool?
        var hint: String?
        var restored: Int?
        var unresolved: [String]?
        var withheld: [String]?
        var vault: SafePasteVault?
        var error: String?
        var target: SafePasteTargetClass?
        /// The same as `target`.
        var `class`: SafePasteTargetClass?
        var tool: String?
        var paste: SafePastePolicy.Action?
        var pasteAnswer: SafePastePolicy.Action?
        var line: String?
        var report: SafePasteAuditReport?
        var csv: String?
        var integrityCsv: String?
        var effective: Effective?
        var warnings: [String]?
    }

    private var engine: SafePasteEngine
    private var policy = SafePastePolicy()
    private var vaults: [String: SafePasteVault] = [:]

    public init(engine: SafePasteEngine = SafePasteEngine()) {
        self.engine = engine
    }

    public func answer(_ request: Data) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let response: Response
        do {
            let configuration = try? JSONDecoder().decode(Configuration.self, from: request)
            if let configuration, configuration.op == "configure" {
                response = configure(configuration)
            } else {
                response = perform(try JSONDecoder().decode(Request.self, from: request))
            }
        } catch  where SafePasteServiceSalvage.mayBeConfigure(request) {
            response = refusePolicy()
        } catch {
            // The error may quote the request, so it is not passed on.
            response = Response(ok: false, blocked: true, error: "invalid request")
        }
        return (try? encoder.encode(response)) ?? Data(#"{"ok":false,"blocked":true}"#.utf8)
    }

    private func perform(_ request: Request) -> Response {
        let session = request.session ?? "default"
        var vault = vaults[session] ?? SafePasteVault()
        defer { vaults[session] = vault }
        vault.expire(lifetime: policy.vaultLifetime)
        let text = request.text ?? ""
        switch request.op {
        case "protect":
            let result = engine.protect(text, vault: &vault)
            return Response(
                text: result.text, replaced: result.placeholders.count,
                placeholders: result.placeholders.map(\.text), blocked: result.isBlocked,
                hint: result.placeholders.isEmpty
                    ? nil : request.hint.map { (SafePasteHint(rawValue: $0) ?? .english).text })
        case "restore":
            let result = engine.restore(
                text, vault: vault, checksLinks: request.checksLinks ?? true)
            return Response(
                text: result.text, restored: result.restored, unresolved: result.unresolved,
                withheld: result.withheld)
        case "load":
            for mapping in request.entries ?? [] {
                let found = SafePastePlaceholder.occurrences(in: mapping.placeholder) { _ in true }
                guard let placeholder = found.first?.placeholder else { continue }
                vault.add(placeholder, value: mapping.value)
            }
            return Response()
        case "export":
            return Response(vault: vault)
        case "import":
            vault = request.vault ?? SafePasteVault()
            return Response()
        case "forget":
            vault.removeAll()
            return Response()
        case "classify":
            let decision = policy.decision(for: request.place)
            return Response(
                target: decision.target.targetClass, class: decision.target.targetClass,
                tool: decision.target.tool, paste: decision.paste,
                pasteAnswer: decision.pasteAnswer)
        case "audit":
            // Only an explicit no ends the log here: whether to keep one is the host's switch.
            guard policy.audit.isEnabled != false else { return Response() }
            let line = request.event.flatMap {
                SafePasteAudit(policy: policy).line(for: $0, after: request.previous)
            }
            guard let line else { return Response(ok: false, error: "invalid event") }
            return Response(line: line)
        case "report":
            let report = SafePasteAuditReport(
                logs: request.logs ?? [], anchors: request.anchors ?? [:])
            return Response(
                report: report, csv: report.csv, integrityCsv: report.integrityCSV)
        case "configure":
            // The rest of the request can be read, its policy cannot: `1e999`, half a surrogate.
            return refusePolicy()
        default:
            return Response(ok: false, blocked: true, error: "unknown operation")
        }
    }

    // MARK: - Policy

    /// For a `configure` that cannot be read. It counts as a broken file.
    private func refusePolicy() -> Response {
        configure(Configuration(op: "configure", policy: .string("")))
    }

    /// A policy that cannot be read is replaced by the strictest one, never by none.
    private func configure(_ request: Configuration) -> Response {
        var warnings: [String] = []
        var errors: [String] = []
        func read(_ json: SafePasteJSON?, name: String) -> SafePastePolicy? {
            do {
                switch json {
                case nil, .null: return nil
                case .string(let text):
                    let (policy, found) = try SafePastePolicy.read(Data(text.utf8))
                    warnings += found.map { "\(name): \($0)" }
                    return policy
                case .some(let json):
                    let (policy, found) = try SafePastePolicy.read(json)
                    warnings += found.map { "\(name): \($0)" }
                    return policy
                }
            } catch {
                let message = (error as? SafePastePolicyError)?.message ?? "cannot be read"
                errors.append("\(name): \(message)")
                return .strict
            }
        }
        var managed = read(request.policy, name: "policy") ?? SafePastePolicy()
        if !errors.isEmpty {
            // What was stricter before the file broke stays, such as the patterns.
            managed = managed.merged(with: policy)
        }
        var own = read(request.settings, name: "settings") ?? SafePastePolicy()
        if own == .strict, !errors.isEmpty, !managed.locked {
            // Broken settings of the user must not switch off what the organisation decided.
            own = SafePastePolicy.strict.merged(with: managed)
        }
        policy = managed.merged(with: own)
        engine = policy.makeEngine()
        return Response(
            ok: errors.isEmpty, error: errors.isEmpty ? nil : errors.joined(separator: "; "),
            effective: Effective(policy), warnings: warnings.isEmpty ? nil : warnings)
    }
}

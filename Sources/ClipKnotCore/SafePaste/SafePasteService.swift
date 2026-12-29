import Foundation

/// The engine behind one JSON request and one JSON answer per line, for the evaluation in
/// `eval/safe-paste`. The app calls the engine itself.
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

        /// `classify`: either the target as one object, or its fields side by side.
        var target: SafePasteTarget?
        var bundleId: String?
        var exe: String?
        var url: String?
        var title: String?
        var processes: [String]?

        /// The two forms as one; the object wins where both name a field.
        var place: SafePasteTarget {
            SafePasteTarget(
                app: target?.app ?? bundleId ?? exe, url: target?.url ?? url,
                title: target?.title ?? title, processes: target?.processes ?? processes)
        }
    }

    private struct Response: Encodable {
        var ok = true
        var text: String?
        var replaced: Int?
        var placeholders: [String]?
        var blocked: Bool?
        var restored: Int?
        var unresolved: [String]?
        var withheld: [String]?
        var vault: SafePasteVault?
        var error: String?
        var target: SafePasteTargetClass?
        /// The same as `target`.
        var `class`: SafePasteTargetClass?
        var tool: String?
        var paste: String?
        var pasteAnswer: String?
    }

    private let engine: SafePasteEngine
    private var vaults: [String: SafePasteVault] = [:]

    public init(engine: SafePasteEngine = SafePasteEngine()) {
        self.engine = engine
    }

    public func answer(_ request: Data) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let response: Response
        do {
            response = perform(try JSONDecoder().decode(Request.self, from: request))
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
        vault.expire()
        let text = request.text ?? ""
        switch request.op {
        case "protect":
            let result = engine.protect(text, vault: &vault)
            return Response(
                text: result.text, replaced: result.placeholders.count,
                placeholders: result.placeholders.map(\.text), blocked: result.isBlocked)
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
            let decision = request.place.decision()
            return Response(
                target: decision.target.targetClass, class: decision.target.targetClass,
                tool: decision.target.tool, paste: decision.protectsClips ? "protect" : "allow",
                pasteAnswer: decision.protectsAnswers ? "protect" : "allow")
        default:
            return Response(ok: false, blocked: true, error: "unknown operation")
        }
    }
}

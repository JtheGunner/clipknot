import Foundation

/// JSON as it stands, so a policy can be checked field by field and every problem named.
enum SafePasteJSON: Sendable, Codable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([SafePasteJSON])
    case object([String: SafePasteJSON])

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([SafePasteJSON].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: SafePasteJSON].self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value):
            if let whole = Int(exactly: value) {
                try container.encode(whole)
            } else {
                try container.encode(value)
            }
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    /// The same text for the same content, whatever the order of the fields.
    var canonicalText: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

/// Why a policy is refused. The text names the field, never its content.
public struct SafePastePolicyError: Error, Equatable, Sendable {
    public let message: String
    init(_ field: String, _ problem: String) {
        message = field.isEmpty ? problem : "\(field): \(problem)"
    }
}

// MARK: - Reading

extension SafePastePolicy {
    public static let maximumBytes = 512 * 1_024
    static let maximumListLength = 2_000
    static let maximumPatterns = 50
    /// Up to 90 days, down to one hour.
    static let lifetimeHours = 1...2_160

    /// Reads the text of a policy file.
    ///
    /// - Returns: the policy, and the unknown fields it holds. Those are worth showing: a
    ///   misspelled `locked` would otherwise go unnoticed.
    public static func read(_ data: Data) throws -> (policy: SafePastePolicy, warnings: [String]) {
        guard data.count <= maximumBytes else { throw SafePastePolicyError("", "file too large") }
        var data = data
        // Notepad and PowerShell write a byte order mark.
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { data = Data(data.dropFirst(3)) }
        guard let json = try? JSONDecoder().decode(SafePasteJSON.self, from: data) else {
            throw SafePastePolicyError("", "not valid JSON")
        }
        return try read(json)
    }

    static func read(_ json: SafePasteJSON) throws -> (policy: SafePastePolicy, warnings: [String])
    {
        var policy = SafePastePolicy()
        var reader = try Reader(json, field: "")
        guard let version = try reader.integer("version") else {
            throw SafePastePolicyError("version", "missing")
        }
        guard version == supportedVersion else {
            throw SafePastePolicyError("version", "not supported, only \(supportedVersion) is")
        }
        policy.revision = try reader.string("revision", limit: 64)
        if let revision = policy.revision,
            revision.isEmpty
                || !revision.allSatisfy({
                    $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0))
                })
        {
            throw SafePastePolicyError("revision", "only letters, digits, '.', '_' and '-'")
        }
        policy.organisation = try reader.string("organisation", limit: 200)
        policy.enabled = try reader.bool("enabled")
        policy.locked = try reader.bool("locked") ?? false
        if var targets = try reader.object("targets") {
            for target in SafePasteTargetClass.allCases {
                guard var fields = try targets.object(target.rawValue) else { continue }
                policy.behaviours[target] = Behaviour(
                    paste: try fields.choice("paste"), pasteAnswer: try fields.choice("pasteAnswer")
                )
                reader.warnings += fields.unread
            }
            // A target nobody knows is not ignored: whoever wrote it meant to protect something.
            if let unknown = targets.unread.first {
                throw SafePastePolicyError(unknown, "no such target")
            }
        }
        policy.extraTargets = try reader.objects("extraTargets") { fields in
            guard let target: SafePasteTargetClass = try fields.choice("class") else {
                throw SafePastePolicyError(fields.field + ".class", "missing")
            }
            return ExtraTarget(
                place: try place(&fields), targetClass: target,
                tool: try fields.string("tool", limit: 60))
        }
        policy.exempt = try reader.objects("exempt") { fields in
            let place = try place(&fields)
            guard case .process = place else { return place }
            throw SafePastePolicyError(fields.field, "needs an app or a host")
        }
        policy.patterns = try ownPatterns(&reader)
        for (index, hash) in try reader.strings("allowedValues").enumerated() {
            let hash = hash.lowercased()
            guard hash.utf8.count == 64, hash.allSatisfy(\.isHexDigit) else {
                throw SafePastePolicyError(
                    "allowedValues[\(index)]", "not a SHA-256 hash in hexadecimal")
            }
            policy.allowedValues.insert(hash)
        }
        policy.original = try reader.choice("original")
        policy.vaultLifetimeHours = try reader.integer("vaultLifetimeHours")
        if let hours = policy.vaultLifetimeHours, !lifetimeHours.contains(hours) {
            throw SafePastePolicyError(
                "vaultLifetimeHours",
                "must be from \(lifetimeHours.lowerBound) to \(lifetimeHours.upperBound)")
        }
        if var audit = try reader.object("audit") {
            policy.audit = Audit(
                isEnabled: try audit.bool("enabled"),
                folder: try audit.string("folder", limit: 1_000),
                namesHosts: try audit.bool("hosts"))
            reader.warnings += audit.unread
        }
        return (policy, (reader.warnings + reader.unread).map { "\($0): unknown field" })
    }

    private static func ownPatterns(_ reader: inout Reader) throws -> [OwnPattern] {
        let patterns = try reader.objects("patterns") { fields in
            let label = try fields.string("label", limit: 32) ?? ""
            let words = label.utf8.split(
                separator: UInt8(ascii: "_"), omittingEmptySubsequences: false)
            let isLabel = words.allSatisfy { word in
                (0x41...0x5A).contains(word.first ?? 0)
                    && word.allSatisfy { (0x41...0x5A).contains($0) || (0x30...0x39).contains($0) }
            }
            guard isLabel, words.count <= 8 else {
                throw SafePastePolicyError(
                    fields.field + ".label",
                    "upper-case words joined by '_', each starting with a letter")
            }
            let limit = SafePastePolicyPattern.maximumLength
            guard let text = try fields.string("pattern", limit: limit) else {
                throw SafePastePolicyError(fields.field + ".pattern", "missing")
            }
            do {
                return OwnPattern(label: label, pattern: try SafePastePolicyPattern(text))
            } catch let error as SafePastePolicyError {
                throw SafePastePolicyError(fields.field + ".pattern", error.message)
            }
        }
        guard patterns.count <= maximumPatterns else {
            throw SafePastePolicyError("patterns", "more than \(maximumPatterns)")
        }
        return patterns
    }

    private static func place(_ fields: inout Reader) throws -> ExtraTarget.Place {
        let app = try fields.string("app", limit: 255)
        let host = try fields.string("host", limit: 255)
        let process = try fields.string("process", limit: 255)
        guard [app, host, process].compactMap(\.self).count == 1 else {
            throw SafePastePolicyError(fields.field, "needs exactly one of app, host, process")
        }
        if let host { return try place(host: host, field: fields.field + ".host") }
        let name =
            app.map(SafePasteTarget.appName)
            ?? SafePasteTarget.programName((process ?? "").lowercased()[...])
        guard !name.isEmpty else { throw SafePastePolicyError(fields.field, "empty name") }
        return app == nil ? .process(name) : .app(name)
    }

    /// A host with an optional port. `*.acme.com` is taken as `acme.com`, which covers it.
    private static func place(host: String, field: String) throws -> ExtraTarget.Place {
        let name = host.hasPrefix("*.") ? host.dropFirst(2) : host[...]
        guard !name.isEmpty, !name.contains(where: { "/\\?#@* \t".contains($0) }),
            let address = SafePasteAddress("https://" + name),
            address.host.allSatisfy({ $0.isLetter || $0.isNumber || ".-_[]:".contains($0) }),
            // A bare `com` would take in half of the web.
            address.host.contains(".") || address.host.contains(":") || address.host == "localhost"
        else {
            throw SafePastePolicyError(field, "must be a host name such as ai.example.com")
        }
        return .host(address.host, port: address.port)
    }

    /// Takes the fields of an object one by one and knows which were left over.
    private struct Reader {
        let field: String
        var warnings: [String] = []
        private var fields: [String: SafePasteJSON]
        private var read: Set<String> = []

        init(_ json: SafePasteJSON, field: String) throws {
            guard case .object(let fields) = json else {
                throw SafePastePolicyError(field, "must be an object")
            }
            self.fields = fields
            self.field = field
        }

        /// `$schema` and `comment` are for people and their editors.
        var unread: [String] {
            fields.keys.filter { !read.contains($0) && $0 != "$schema" && $0 != "comment" }
                .sorted().map { path(String($0.prefix(60))) }
        }

        private func path(_ name: String) -> String { field.isEmpty ? name : field + "." + name }

        private mutating func take(_ name: String) -> SafePasteJSON? {
            read.insert(name)
            return fields[name] == .null ? nil : fields[name]
        }

        mutating func bool(_ name: String) throws -> Bool? {
            switch take(name) {
            case nil: return nil
            case .bool(let value): return value
            default: throw SafePastePolicyError(path(name), "must be true or false")
            }
        }

        mutating func integer(_ name: String) throws -> Int? {
            guard let value = take(name) else { return nil }
            guard case .number(let number) = value, let whole = Int(exactly: number) else {
                throw SafePastePolicyError(path(name), "must be a whole number")
            }
            return whole
        }

        mutating func string(_ name: String, limit: Int) throws -> String? {
            switch take(name) {
            case nil: return nil
            case .string(let value) where value.utf8.count <= limit: return value
            case .string: throw SafePastePolicyError(path(name), "longer than \(limit) bytes")
            default: throw SafePastePolicyError(path(name), "must be text")
            }
        }

        mutating func choice<Choice: RawRepresentable>(_ name: String) throws -> Choice?
        where Choice.RawValue == String {
            guard let text = try string(name, limit: 100) else { return nil }
            guard let choice = Choice(rawValue: text) else {
                throw SafePastePolicyError(path(name), "no such value")
            }
            return choice
        }

        mutating func object(_ name: String) throws -> Reader? {
            try take(name).map { try Reader($0, field: path(name)) }
        }

        private mutating func list(_ name: String) throws -> [SafePasteJSON] {
            switch take(name) {
            case nil: return []
            case .array(let values) where values.count <= maximumListLength: return values
            case .array:
                throw SafePastePolicyError(path(name), "more than \(maximumListLength) entries")
            default: throw SafePastePolicyError(path(name), "must be a list")
            }
        }

        mutating func strings(_ name: String) throws -> [String] {
            try list(name).enumerated().map { index, value in
                guard case .string(let text) = value else {
                    throw SafePastePolicyError(path("\(name)[\(index)]"), "must be text")
                }
                return text
            }
        }

        mutating func objects<Value>(_ name: String, _ make: (inout Reader) throws -> Value) throws
            -> [Value]
        {
            var values: [Value] = []
            for (index, value) in try list(name).enumerated() {
                var fields = try Reader(value, field: path("\(name)[\(index)]"))
                values.append(try make(&fields))
                warnings += fields.unread
            }
            return values
        }
    }
}

// MARK: - Writing

extension SafePastePolicy: Codable {
    public init(from decoder: any Decoder) throws {
        self = try Self.read(SafePasteJSON(from: decoder)).policy
    }

    public func encode(to encoder: any Encoder) throws { try json.encode(to: encoder) }

    var canonicalText: String { json.canonicalText }

    private var json: SafePasteJSON {
        var fields: [String: SafePasteJSON] = [
            "version": .number(Double(Self.supportedVersion)), "locked": .bool(locked),
        ]
        fields["revision"] = revision.map(SafePasteJSON.string)
        fields["organisation"] = organisation.map(SafePasteJSON.string)
        fields["enabled"] = enabled.map(SafePasteJSON.bool)
        fields["original"] = original.map { .string($0.rawValue) }
        fields["vaultLifetimeHours"] = vaultLifetimeHours.map { .number(Double($0)) }
        if !behaviours.isEmpty {
            var targets: [String: SafePasteJSON] = [:]
            for (target, behaviour) in behaviours {
                var cells: [String: SafePasteJSON] = [:]
                cells["paste"] = behaviour.paste.map { .string($0.rawValue) }
                cells["pasteAnswer"] = behaviour.pasteAnswer.map { .string($0.rawValue) }
                targets[target.rawValue] = .object(cells)
            }
            fields["targets"] = .object(targets)
        }
        fields["extraTargets"] = Self.list(extraTargets) { target in
            var cells = target.place.json
            cells["class"] = .string(target.targetClass.rawValue)
            cells["tool"] = target.tool.map(SafePasteJSON.string)
            return .object(cells)
        }
        fields["exempt"] = Self.list(exempt) { .object($0.json) }
        fields["patterns"] = Self.list(patterns) {
            .object(["label": .string($0.label), "pattern": .string($0.pattern.text)])
        }
        fields["allowedValues"] = Self.list(allowedValues.sorted()) { .string($0) }
        if audit != Audit() {
            var cells: [String: SafePasteJSON] = [:]
            cells["enabled"] = audit.isEnabled.map(SafePasteJSON.bool)
            cells["folder"] = audit.folder.map(SafePasteJSON.string)
            cells["hosts"] = audit.namesHosts.map(SafePasteJSON.bool)
            fields["audit"] = .object(cells)
        }
        return .object(fields)
    }

    private static func list<Value>(_ values: [Value], _ json: (Value) -> SafePasteJSON)
        -> SafePasteJSON?
    {
        values.isEmpty ? nil : .array(values.map(json))
    }
}

extension SafePastePolicy.ExtraTarget.Place {
    fileprivate var json: [String: SafePasteJSON] {
        switch self {
        case .app(let name): ["app": .string(name)]
        case .process(let name): ["process": .string(name)]
        case .host(let host, let port):
            ["host": .string(port.map { "\(host):\($0)" } ?? host)]
        }
    }
}

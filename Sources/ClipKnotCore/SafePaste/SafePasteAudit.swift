import Foundation

/// The log a team can switch on: one JSON object per line, with counts and never with content.
///
/// Everything that comes from a host is checked against what the engine itself knows. A line
/// cannot carry a value, a placeholder, a title or an address, even if a host sends one by mistake.
///
/// Each line ends with the SHA-256 of itself and names that of the line before. Without a key this
/// shows accidents and careless edits; what it does not show is in `docs/safe-paste-teams.md`.
public struct SafePasteAudit: Sendable {
    public enum Kind: String, Sendable, Codable, CaseIterable {
        /// Secrets left as placeholders.
        case protected
        /// Placeholders got their values back.
        case restored
        /// A value was kept out of a link.
        case withheld
        /// The text could not be made safe, so nothing left.
        case blocked
        /// The user put the original into a protected place.
        case originalPasted = "original-pasted"
        case disabled
        case enabled
        case policyChanged = "policy-changed"
    }

    /// Why somebody pasted an original. A list, because free text would end up holding secrets.
    public enum Reason: String, Sendable, Codable, CaseIterable {
        case notASecret = "not-a-secret"
        case testValue = "test-value"
        case signIn = "sign-in"
        case toolNeedsIt = "tool-needs-it"
        case other
    }

    public struct Event: Sendable, Codable, Equatable {
        public var kind: String
        public var target: String?
        public var app: String?
        /// Written only if the policy lets the log name hosts.
        public var host: String?
        /// How many per label, such as `GITHUB_TOKEN`.
        public var counts: [String: Int]?
        public var reason: String?

        public init(
            kind: Kind, target: SafePasteTargetClass? = nil, app: String? = nil,
            host: String? = nil, counts: [String: Int]? = nil, reason: Reason? = nil
        ) {
            self.kind = kind.rawValue
            self.target = target?.rawValue
            self.app = app
            self.host = host
            self.counts = counts
            self.reason = reason?.rawValue
        }
    }

    /// Changes with what the engine finds or writes.
    public static let engineVersion = "1.0"
    static let start = String(repeating: "0", count: 64)
    /// Everything in front of this is what the hash of a line covers.
    private static let hashField = #","hash":""#
    private static let ownLabels = Set(
        SecretKind.allCases.map(SafePasteScanner.label) + SafePasteProviderRules.rules.map(\.label))

    /// A line as it is read back.
    struct Record: Codable, Equatable {
        var n: Int
        var time: String
        var kind: String
        var target: String?
        var app: String?
        var host: String?
        var counts: [String: Int]?
        var reason: String?
        var policy: String
        var engine: String
        var previous: String
    }

    private let policy: SafePastePolicy

    public init(policy: SafePastePolicy) { self.policy = policy }

    /// The next line of the log, without a line break; nil if the event names no known kind.
    ///
    /// - Parameter previous: the last line of the log, or of the file before it.
    public func line(for event: Event, after previous: String?, now: Date = Date()) -> String? {
        guard let kind = Kind(rawValue: event.kind) else { return nil }
        let previous = previous?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let before = Self.parse(previous)
        var record = Record(
            n: (before?.record.n ?? 0) + 1, time: Self.timestamp(now), kind: kind.rawValue,
            policy: policy.identifier, engine: Self.engineVersion,
            // A line cut off by a crash stays visible as damaged; the log goes on behind it.
            previous: before?.hash
                ?? (previous.isEmpty ? Self.start : ContentHashing.exactHash(previous)))
        record.target = event.target.flatMap(SafePasteTargetClass.init)?.rawValue
        record.app = event.app.map(appName)
        record.host = policy.audit.namesHosts == true ? event.host.map(hostName) : nil
        record.counts = event.counts.flatMap(counts)
        record.reason = event.reason.map { (Reason(rawValue: $0) ?? .other).rawValue }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(record) else { return nil }
        let body = String(decoding: data.dropLast(), as: UTF8.self)
        return body + Self.hashField + ContentHashing.exactHash(body) + "\"}"
    }

    // MARK: - What may be written

    private static func timestamp(_ date: Date) -> String {
        date.formatted(.iso8601)
    }

    /// Only names somebody listed. A name that merely looks harmless may be a password.
    private func appName(_ app: String) -> String {
        let name = SafePasteTarget.appName(app)
        if SafePasteTargetDirectory.apps[name] != nil
            || SafePasteTargetDirectory.browsers.contains(name)
            || namedPlaces.contains(.app(name))
        {
            return name
        }
        let webApp = SafePasteTargetDirectory.webAppPrefixes.first(where: name.hasPrefix)
        return webApp.map { String($0.dropLast()) } ?? "unknown"
    }

    /// The listed site or the place of the policy, not the host below it, which can be anything.
    /// A host that only looks like an AI tool is written as it is: finding those is what a team
    /// lets the log name hosts for.
    private func hostName(_ host: String) -> String {
        guard let address = SafePasteAddress(host.contains("://") ? host : "https://" + host),
            address.isWeb
        else { return "unknown" }
        for case .host(let name, let port) in namedPlaces
        where SafePastePolicy.ExtraTarget.Place.host(name, port: port).matches(
            app: "", address: address)
        {
            return name
        }
        if let known = SafePasteTargetDirectory.sites.first(where: { address.isPart(of: $0.site) })
        {
            return String(known.site.prefix { $0 != "/" })
        }
        let isHarmless =
            address.host.utf8.count <= 100
            && address.host.utf8.allSatisfy {
                (0x61...0x7A).contains($0) || (0x30...0x39).contains($0) || $0 == 0x2D || $0 == 0x2E
            }
            && SafePasteScanner(detector: SecretDetector()).findings(in: address.host).isEmpty
        return address.looksLikeAI && isHarmless ? address.host : "unknown"
    }

    private var namedPlaces: [SafePastePolicy.ExtraTarget.Place] {
        policy.extraTargets.map(\.place) + policy.exempt
    }

    /// Labels the engine or the policy gives. Any other is counted, but not written.
    private func counts(_ counts: [String: Int]) -> [String: Int]? {
        let known = Self.ownLabels.union(policy.patterns.map(\.label))
        var result: [String: Int] = [:]
        for (label, count) in counts where count > 0 {
            result[known.contains(label) ? label : "OTHER", default: 0] += min(count, 1_000_000)
        }
        return result.isEmpty ? nil : result
    }

    // MARK: - Reading

    /// - Returns: nil if the line is no whole line of a log or was changed.
    static func parse(_ line: String) -> (record: Record, hash: String)? {
        guard line.hasSuffix("\"}"),
            let field = line.range(of: hashField, options: .backwards)
        else { return nil }
        let hash = String(line[field.upperBound...].dropLast(2))
        let body = String(line[..<field.lowerBound])
        guard hash == ContentHashing.exactHash(body),
            let record = try? JSONDecoder().decode(Record.self, from: Data((body + "}").utf8))
        else { return nil }
        return (record, hash)
    }

    public struct Verification: Sendable, Codable, Equatable {
        /// Lines that were read, whole or not.
        public var lines = 0
        /// Numbers of lines, from 1, that were changed or cut off.
        public var damaged: [Int] = []
        /// Numbers of lines that do not follow on the line before them: something was removed,
        /// added or put in another order.
        public var gaps: [Int] = []
        /// The number the first entry gives itself. Above 1, earlier entries are elsewhere.
        public var firstNumber: Int?
        public var lastNumber: Int?
        /// Worth noting elsewhere: it proves everything up to here.
        public var lastHash: String?
        /// Whether the noted hash is still there, or the first entry follows on it; nil if none
        /// was given.
        public var holdsAnchor: Bool?

        /// False if entries are missing at the beginning. That is normal once old files are
        /// deleted, so by itself it is no damage: an anchor tells the two apart.
        public var startsAtBeginning: Bool { firstNumber == nil || firstNumber == 1 }

        public var isIntact: Bool { damaged.isEmpty && gaps.isEmpty && holdsAnchor != false }
    }

    /// Checks the lines of a log, oldest first.
    ///
    /// - Parameter anchor: the hash of an entry, noted earlier where nobody could change it.
    public static func verify(_ log: String, anchor: String? = nil) -> Verification {
        check(lines(of: log), anchor: anchor).verification
    }

    static func lines(of log: String) -> [Substring] {
        log.split(whereSeparator: \.isNewline)
    }

    static func check(_ lines: [Substring], anchor: String?) -> (
        verification: Verification, records: [Record]
    ) {
        var result = Verification()
        var records: [Record] = []
        var expected: String?
        for line in lines {
            result.lines += 1
            guard let (record, hash) = parse(String(line)) else {
                result.damaged.append(result.lines)
                expected = ContentHashing.exactHash(
                    line.trimmingCharacters(in: .whitespacesAndNewlines))
                continue
            }
            if let expected, record.previous != expected { result.gaps.append(result.lines) }
            // The first entry of all has none before it.
            if expected == nil, record.n == 1, record.previous != start {
                result.gaps.append(result.lines)
            }
            expected = hash
            if records.isEmpty, record.previous == anchor { result.holdsAnchor = true }
            records.append(record)
            result.firstNumber = result.firstNumber ?? record.n
            result.lastNumber = record.n
            result.lastHash = hash
            if hash == anchor { result.holdsAnchor = true }
        }
        if anchor != nil, result.holdsAnchor == nil { result.holdsAnchor = false }
        return (result, records)
    }
}

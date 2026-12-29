import Foundation

/// The logs of many devices as one table. The logs are collected by the organisation with its own
/// means; this only counts and checks what it is given.
public struct SafePasteAuditReport: Sendable, Codable, Equatable {
    public struct Log: Sendable, Codable {
        /// Whatever name the organisation collects the log under.
        public var device: String
        public var text: String

        public init(device: String, text: String) {
            self.device = device
            self.text = text
        }
    }

    public struct Row: Sendable, Codable, Equatable {
        /// In UTC.
        public let day: String
        public let device: String
        public let target: String
        public let kind: String
        /// Empty for an event that is about no secret, such as `disabled`.
        public let label: String
        /// Events, and the secrets in them.
        public internal(set) var events: Int
        public internal(set) var secrets: Int
    }

    public struct Device: Sendable, Codable, Equatable {
        public let device: String
        public let isIntact: Bool
        /// See `SafePasteAudit.Verification.startsAtBeginning`.
        public let startsAtBeginning: Bool
        public let integrity: SafePasteAudit.Verification
    }

    public private(set) var rows: [Row]
    public private(set) var devices: [Device]

    /// - Parameter anchors: by device, the hash of an entry noted earlier.
    public init(logs: [Log], anchors: [String: String] = [:]) {
        struct Key: Hashable { let day, device, target, kind, label: String }
        var totals: [Key: (events: Int, secrets: Int)] = [:]
        devices = []
        // A device whose log is gone altogether is the one to ask about.
        let missing = Dictionary(uniqueKeysWithValues: anchors.keys.map { ($0, [Log]()) })
        let all = Dictionary(grouping: logs, by: \.device).merging(missing) { given, _ in given }
        for (device, logs) in all.sorted(by: { $0.key < $1.key }) {
            // Files of one device in the order they were written. One that was collected twice
            // counts once.
            let files = Set(logs.map(\.text)).map(SafePasteAudit.lines).filter { !$0.isEmpty }
                .map { lines in (Self.beginning(of: lines), lines) }
                .sorted { ($0.0.time, $0.0.n) < ($1.0.time, $1.0.n) }
            let (integrity, records) = SafePasteAudit.check(
                files.flatMap(\.1), anchor: anchors[device])
            devices.append(
                Device(
                    device: device, isIntact: integrity.isIntact,
                    startsAtBeginning: integrity.startsAtBeginning, integrity: integrity))
            for record in records {
                let counts = record.counts ?? ["": 0]
                for (label, count) in counts {
                    let key = Key(
                        day: String(record.time.prefix(10)), device: device,
                        target: record.target ?? "", kind: record.kind, label: label)
                    let total = totals[key] ?? (0, 0)
                    totals[key] = (total.events + 1, total.secrets + count)
                }
            }
        }
        rows = totals.map { key, total in
            Row(
                day: key.day, device: key.device, target: key.target, kind: key.kind,
                label: key.label, events: total.events, secrets: total.secrets)
        }.sorted {
            ($0.day, $0.device, $0.target, $0.kind, $0.label)
                < ($1.day, $1.device, $1.target, $1.kind, $1.label)
        }
    }

    private static func beginning(of lines: [Substring]) -> (time: String, n: Int) {
        lines.lazy.compactMap { SafePasteAudit.parse(String($0)) }.first
            .map { ($0.record.time, $0.record.n) } ?? ("", 0)
    }

    // MARK: - CSV

    public var csv: String {
        Self.table(
            ["day", "device", "target", "kind", "label", "events", "secrets"],
            rows.map {
                [$0.day, $0.device, $0.target, $0.kind, $0.label, "\($0.events)", "\($0.secrets)"]
            })
    }

    public var integrityCSV: String {
        Self.table(
            [
                "device", "intact", "lines", "damaged", "gaps", "first", "last", "last_hash",
                "anchor_found", "from_beginning",
            ],
            devices.map { device in
                let integrity = device.integrity
                return [
                    device.device, "\(device.isIntact)", "\(integrity.lines)",
                    integrity.damaged.map(String.init).joined(separator: " "),
                    integrity.gaps.map(String.init).joined(separator: " "),
                    integrity.firstNumber.map(String.init) ?? "",
                    integrity.lastNumber.map(String.init) ?? "", integrity.lastHash ?? "",
                    integrity.holdsAnchor.map(String.init) ?? "",
                    "\(device.startsAtBeginning)",
                ]
            })
    }

    private static func table(_ header: [String], _ rows: [[String]]) -> String {
        ([header] + rows).map { $0.map(cell).joined(separator: ",") + "\r\n" }.joined()
    }

    /// Quoted where needed. A spreadsheet must not take a cell for a formula, and the names in a
    /// log come from many computers.
    private static func cell(_ text: String) -> String {
        let isFormula = text.first.map { "=+-@\t\r".contains($0) } ?? false
        let text = isFormula ? "'" + text : text
        guard text.contains(where: { ",\"".contains($0) || $0.isNewline }) else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

import Foundation

/// What the secret detection would report in a stored clipboard history. It holds numbers only,
/// never a text, so it is safe to share.
public struct SecretEvaluationReport: Sendable, Equatable {
    public let examined: Int
    public let bytes: Int
    /// Entries with at least one finding.
    public let flagged: Int
    /// Entries by the kind of their first finding.
    public let kinds: [String: Int]
    /// Entries whose only findings have medium confidence.
    public let uncertain: Int
    /// Entries of one line without blanks that are flagged: a single value copied on its own.
    public let singleValues: Int
    public let seconds: Double

    public func rendered() -> String {
        let share = examined == 0 ? 0 : Double(flagged) / Double(examined) * 1_000
        var lines = [
            "Examined entries: \(examined) (\(bytes / 1_024) KB)",
            "Entries with a finding: \(flagged) (\(Self.number(share)) of 1,000)",
            "  of these with medium confidence only: \(uncertain)",
            "  of these a single value without blanks: \(singleValues)",
        ]
        for (kind, count) in kinds.sorted(by: { ($1.value, $0.key) < ($0.value, $1.key) }) {
            lines.append("  \(kind): \(count)")
        }
        lines.append("Time: \(Self.number(seconds * 1_000)) ms")
        return lines.joined(separator: "\n") + "\n"
    }

    private static func number(_ value: Double) -> String {
        String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}

/// Runs the detection over the entries of a clipboard history that are stored as plain text. An
/// earlier version found no secret in them or the user kept them on purpose, so every finding is
/// either a secret that was missed or a false alarm.
public enum SecretEvaluation {
    public static func run(
        database: Database, detector: SecretDetector = SecretDetector()
    ) throws -> SecretEvaluationReport {
        let texts = try database.read { connection in
            try connection.query(
                "SELECT text FROM contents WHERE deleted_at IS NULL AND kind != ?",
                [.text(ContentKind.secret.rawValue)]
            ) { $0.text(0) }
        }
        var bytes = 0
        var flagged = 0
        var uncertain = 0
        var singleValues = 0
        var kinds: [String: Int] = [:]
        let elapsed = ContinuousClock().measure {
            for text in texts {
                bytes += text.utf8.count
                let matches = detector.detect(in: text)
                guard let first = matches.first else { continue }
                flagged += 1
                kinds[first.kind.rawValue, default: 0] += 1
                if matches.allSatisfy({ $0.confidence == .medium }) { uncertain += 1 }
                if !text.contains(where: \.isWhitespace) { singleValues += 1 }
            }
        }
        return SecretEvaluationReport(
            examined: texts.count, bytes: bytes, flagged: flagged, kinds: kinds,
            uncertain: uncertain, singleValues: singleValues, seconds: elapsed / .seconds(1))
    }
}

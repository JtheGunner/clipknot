import Foundation

/// A stretch of text that must not leave, and the label of its placeholder.
public struct SafePasteFinding: Sendable, Equatable {
    public let range: Range<String.Index>
    public let label: String

    public init(range: Range<String.Index>, label: String) {
        self.range = range
        self.label = label
    }
}

/// Finds what has to be replaced: the detector's matches, each widened to the whole value behind
/// its key, and tokens of further providers (`SafePasteProviderRules`).
struct SafePasteScanner: Sendable {
    let detector: SecretDetector

    /// Ordered by position, not overlapping.
    func findings(in text: String) -> [SafePasteFinding] {
        let matches = detector.detect(in: text).map {
            SafePasteFinding(
                range: SnippetAnonymizer.redactedRange(of: $0, in: text),
                label: Self.label(for: $0.kind))
        }
        // Every value that is a secret was recognised by a rule as well, at least in part. A value
        // only the scanner reports is as a rule a message, such as `"token": "Paste your token"`.
        var assigned: [SafePasteFinding] = []
        if !matches.isEmpty {
            let scan = AssignedValueScanner(
                text: text, detector: detector, matchedRanges: matches.map(\.range)
            ).scan()
            for value in scan.values
            where matches.contains(where: { $0.range.overlaps(value.range) }) {
                assigned += Self.withoutClosingQuote(value, in: text)
            }
        }
        let providers = SafePasteProviderRules.findings(in: text).filter {
            !detector.isAllowed(text[$0.range])
        }
        return Self.united(providers + matches + assigned, in: text)
    }

    /// The scanner may take the closing quote and what is glued behind it. The quote stays in the
    /// text, so the text still reads as what it is.
    private static func withoutClosingQuote(
        _ value: AssignedValueScanner.Value, in text: String
    ) -> [SafePasteFinding] {
        guard let closing = value.closing, value.range.contains(closing.index) else {
            return [.init(range: value.range, label: "SECRET")]
        }
        let behind = text.unicodeScalars.index(after: closing.index)
        return [value.range.lowerBound..<closing.index, behind..<value.range.upperBound]
            .filter { !$0.isEmpty }.map { .init(range: $0, label: "SECRET") }
    }

    /// Overlapping findings become one. The label of the first one that covers all of it wins,
    /// then any that is more specific than the generic one.
    static func united(_ findings: [SafePasteFinding], in text: String) -> [SafePasteFinding] {
        let ordered = findings.enumerated().sorted {
            ($0.element.range.lowerBound, $0.offset) < ($1.element.range.lowerBound, $1.offset)
        }.map(\.element)
        var result: [SafePasteFinding] = []
        var index = 0
        while index < ordered.count {
            let first = index
            var upperBound = ordered[index].range.upperBound
            index += 1
            while index < ordered.count, ordered[index].range.lowerBound < upperBound {
                upperBound = max(upperBound, ordered[index].range.upperBound)
                index += 1
            }
            let union = ordered[first].range.lowerBound..<upperBound
            let group = ordered[first..<index]
            let whole = group.first { $0.range == union && $0.label != "SECRET" }
            result.append(.init(range: union, label: whole?.label ?? "SECRET"))
        }
        return result
    }

    static func label(for kind: SecretKind) -> String {
        switch kind {
        case .openAIKey: "OPENAI_KEY"
        case .anthropicKey: "ANTHROPIC_KEY"
        case .githubToken: "GITHUB_TOKEN"
        case .awsAccessKeyID: "AWS_KEY_ID"
        case .slackToken: "SLACK_TOKEN"
        case .gitlabToken: "GITLAB_TOKEN"
        case .stripeKey: "STRIPE_KEY"
        case .googleAPIKey: "GOOGLE_KEY"
        case .jwt: "JWT"
        case .privateKey: "PRIVATE_KEY"
        case .keyValueSecret: "SECRET"
        case .highEntropyToken: "TOKEN"
        }
    }
}

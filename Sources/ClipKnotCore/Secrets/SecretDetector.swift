import Foundation

/// Finds credentials in copied text using known token formats, key/value hints and entropy.
/// Pure and deterministic: no I/O, no state.
public struct SecretDetector: Sendable {
    struct Rule: Sendable {
        /// What a captured value has to pass to count.
        enum Check: Sendable {
            /// The pattern alone identifies the secret.
            case none
            /// A value assigned to a credential key.
            case assigned
            /// A value its position marks as a password: anything but a placeholder or a mask.
            case position
            case urlPassword
            case mysqlPassword
            case passwordOption
            /// A quoted value with spaces or `;`, which the key/value rule reads only in part.
            case quotedPhrase
            /// Like `assigned`, or like `quotedPhrase` for a value with spaces.
            case assignedOrPhrase
            /// The same for `Name=value` in a string, which may also be a command that follows.
            case stringAssignment
            /// An assigned value with `;`, unless a variable and a further command.
            case assignmentLine
        }

        let kind: SecretKind
        let confidence: SecretConfidence
        let pattern: String
        /// Capture groups of which one holds the secret; 0 means the whole match.
        var groups = [0]
        var check = Check.none
        /// Whether the last group is unquoted, so a `)` closing a substitution around the
        /// command is not part of the value.
        var trimsLastGroup = false
        /// Set when the value may go on behind the captured group.
        var wordRest: WordRest?
        /// Whether the rule only reports a value that goes on behind the captured group.
        var requiresWordRest = false
        /// Literals every match holds: one of each group. A text without them is not scanned.
        var requiredLiterals: [[String]] = []
        /// What every match begins with.
        var start = SecretRuleStarts.Kind.anywhere

        /// Whether the position of the value, not its look, makes it a secret.
        var isPositional: Bool {
            switch check {
            case .position, .urlPassword, .mysqlPassword, .passwordOption: true
            case .none, .assigned, .quotedPhrase, .assignedOrPhrase, .stringAssignment,
                .assignmentLine:
                false
            }
        }
    }

    /// Prefix rules must not start inside a longer word ("task-scheduler-…" is not an sk- key).
    private static let boundary = #"(?<![A-Za-z0-9_\-])"#

    // Order matters: the first rule claiming a range wins, so specific prefixes come before
    // the generic ones (sk-ant- before sk-, tokens before positions before keys). Quantifiers
    // are capped so one huge token-like run cannot exhaust ICU's backtracking stack and
    // silently end the scan.
    private static let rules: [Rule] =
        tokenRules + credentialFormRules + assignmentRules
        + [keyValueRule, shortStartRule, quotedPhraseRule]

    /// Most known formats are found by `SecretScan`. These need an expression.
    private static let tokenRules: [Rule] = [
        Rule(
            kind: .privateKey, confidence: .high,
            pattern:
                #"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY(?: BLOCK)?-----(?:[\s\S]{0,16384}?-----END (?:[A-Z0-9]+ )*PRIVATE KEY(?: BLOCK)?-----)?"#,
            requiredLiterals: [["-----begin"]]),
        Rule(
            kind: .privateKey, confidence: .high, pattern: SecretKeyFiles.putty,
            requiredLiterals: [["putty-user-key-file-"], ["private-lines:"]]),
        Rule(
            kind: .privateKey, confidence: .high, pattern: SecretKeyFiles.ssh2,
            requiredLiterals: [["---- begin ssh2 "]]),
        Rule(
            kind: .openAIKey, confidence: .high,
            pattern: boundary
                + #"sk-(?!ant-)(?=[A-Za-z0-9_\-]*\d)(?:proj-|svcacct-)?[A-Za-z0-9_\-]{20,512}"#,
            requiredLiterals: [["sk-"]]),
        Rule(
            kind: .slackToken, confidence: .high,
            pattern:
                #"https://hooks\.slack\.com/services/T[A-Za-z0-9]+/B[A-Za-z0-9]+/[A-Za-z0-9]{20,64}"#,
            requiredLiterals: [["hooks.slack.com"]]),
    ]

    private static let keyValueRule = Rule(
        kind: .keyValueSecret, confidence: .medium,
        // `$` in front of a quote starts an ANSI-C string.
        pattern: keywordAssignmentPattern + #"(?:\$?["'])?"# + authorizationSchemePattern
            + #"([^\s"',;]{\#(minimumValueLength),\#(maximumValueLength)})"#,
        groups: [1], check: .assigned, wordRest: .assigned, start: .value)

    /// A key that names a credential, up to and including its `:` or `=`. The name may carry a
    /// prefix or suffix (DB_PASSWORD, aws_secret_access_key) because the start is anchored at the
    /// beginning of an identifier-like run, which keeps the scan linear. `SnippetAnonymizer` uses
    /// it as well to find where an assigned value ends.
    static let keywordAssignmentPattern =
        #"(?i)"# + credentialNamePattern + #"["']?\s{0,8}"# + assignmentOperatorPattern
        + #"\s{0,8}"#
    /// An identifier that names a credential. The parameter of a query that names the next page of
    /// a list is none; its first letter is asked for first, because most words fail there and the
    /// lookbehinds are slow.
    static let credentialNamePattern: String = identifierPattern(holding: credentialKeyWords)
    /// The words of which the name of a credential holds one.
    static let credentialKeyWords: String =
        "api[_-]?key|secret|token|passw(?:or)?d|passwort|kennwort|authorization|credentials?"
    /// Not named like the constant: an overload in the long patterns is more than the compiler of
    /// Xcode 16.4 resolves in time.
    static func identifierPattern(holding words: String) -> String {
        #"(?<![A-Za-z0-9_\-.])(?!(?=[cnp])(?:(?<=[?&])|(?<=&amp;))"# + pageTokenNamePattern + "=)"
            + #"[A-Za-z0-9_\-.]{0,64}?(?:"# + words + #")[A-Za-z0-9_\-.]{0,32}"#
    }
    /// `:=`, `::=`, `==`, `===`, `:` or `=`.
    static let assignmentOperatorPattern = #"(?::{1,2}=|={1,3}|:)"#
    /// An optional authorisation scheme between the key and its value.
    static let authorizationSchemePattern = #"(?:(?:bearer|basic|token)\s{1,4})?"#
    /// Length limits of the value the key/value rule captures.
    static let minimumValueLength = 8
    static let maximumValueLength = 512

    static let compiled: [(Rule, NSRegularExpression)] = rules.map {
        // The patterns are constants covered by tests, so a failure is a programmer error.
        ($0, try! NSRegularExpression(pattern: $0.pattern))
    }

    static let identifierLike = try! NSRegularExpression(
        pattern: #"^[A-Za-z_][A-Za-z0-9_.]*$"#)
    /// A published port or port range, as in `-p3306:3306`. Either side may be a variable:
    /// `-p"${DB_PORT}:3306"`, `-p$(PORT):3306`.
    private static let portNumber =
        #"(?:\d{1,5}(?:-\d{1,5})?"#
        + #"|\$\$?+(?:\{[^{}]{0,64}+\}|\([^()]{0,64}+\)|[A-Za-z_][A-Za-z0-9_]*+))"#
    private static let portMapping = try! NSRegularExpression(
        pattern: #"^(?:\d{1,3}(?:\.\d{1,3}){3}:)?"# + portNumber + "(?::" + portNumber
            + #"){1,2}(?:/(?:tcp|udp))?$"#)
    /// The name of a variable that holds a port: `PORT`, `DB_PORT`, `dbport`, `hostPort`. A word
    /// that only holds the letters is none: `Passport`, `import`.
    private static let portName =
        #"(?:[A-Za-z0-9_]*?(?:_|(?<=[a-z0-9])(?=P)))?"#
        + #"(?i:(?:db|host|my|mysql|sql|server|local|container)?port)(?![a-z])"#
    /// `$name:1234` is a password made of a variable and a number, unless the name says port.
    private static let variableAndNumber = try! NSRegularExpression(
        pattern: #"^\$(?!"# + portName + #")[A-Za-z_][A-Za-z0-9_]*+:\d{1,5}$"#)

    /// Minimum Shannon entropy in bits per character for an unknown token.
    let entropyThreshold: Double
    private let allowedHashes: Set<String>

    /// - Parameter allowedHashes: `ContentHashing.exactHash` of matched values the user marked as
    ///   "not a secret". Hashes are stored instead of the values themselves.
    public init(entropyThreshold: Double = 4.0, allowedHashes: Set<String> = []) {
        self.entropyThreshold = entropyThreshold
        self.allowedHashes = allowedHashes
    }

    struct Claim {
        let range: Range<String.Index>
        /// `nil` for ranges the user allowed: they still block wider overlapping matches.
        let match: SecretMatch?
    }

    /// All secrets found in `text`, ordered by position. Overlapping findings keep the first rule.
    public func detect(in text: String, includingEntropyTokens: Bool = true) -> [SecretMatch] {
        guard text.utf8.withContiguousStorageIfAvailable({ _ in }) == nil else {
            return detect(inContiguous: text, includingEntropyTokens: includingEntropyTokens)
        }
        // A string bridged from the pasteboard has no bytes to read, and its indices differ from
        // those of the copy that has.
        var copy = text
        copy.makeContiguousUTF8()
        // Each step goes on from the last match, as every one from the start reads the text again.
        var (seen, reached) = (copy.startIndex, text.startIndex)
        func index(_ next: String.Index) -> String.Index {
            let distance = copy.utf8.distance(from: seen, to: next)
            reached = text.utf8.index(reached, offsetBy: distance)
            seen = next
            return reached
        }
        return detect(inContiguous: copy, includingEntropyTokens: includingEntropyTokens).map {
            let lower = index($0.range.lowerBound)
            return SecretMatch(
                kind: $0.kind, confidence: $0.confidence,
                range: lower..<index($0.range.upperBound))
        }
    }

    private func detect(
        inContiguous text: String, includingEntropyTokens: Bool,
        levels: Int = StraightenedText.maximumLevels
    ) -> [SecretMatch] {
        guard levels > 0, let straightened = StraightenedText(text) else {
            return detect(inStraight: text, includingEntropyTokens: includingEntropyTokens)
        }
        let read: [SecretMatch] = detect(
            inContiguous: straightened.text, includingEntropyTokens: includingEntropyTokens,
            levels: levels - 1
        ).compactMap {
            let range = straightened.originalRange(of: $0.range)
            guard !isAllowed(text[range]), !isAllowedWithQuotes(range, in: text) else { return nil }
            return SecretMatch(kind: $0.kind, confidence: $0.confidence, range: range)
        }
        guard straightened.isAmbiguous else { return read }
        // Both are ordered by position; of two that overlap, the one read with the quotes stays.
        var index = 0
        let literal = detect(inStraight: text, includingEntropyTokens: includingEntropyTokens)
            .filter { match in
                while index < read.count, read[index].range.upperBound <= match.range.lowerBound {
                    index += 1
                }
                let overlaps =
                    index < read.count && read[index].range.lowerBound < match.range.upperBound
                return !overlaps && !StraightenedText.isPlaceholderInQuotes(text[match.range])
            }
        return (read + literal).sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// What is found when typographic quotes are characters like any other. `text` has contiguous
    /// bytes.
    func detectLiterally(in text: String) -> [SecretMatch] {
        detect(inStraight: text, includingEntropyTokens: true)
    }

    /// Whether the user marked the value together with the typographic quotes around it, which
    /// earlier versions took for a part of it.
    private func isAllowedWithQuotes(_ range: Range<String.Index>, in text: String) -> Bool {
        guard !allowedHashes.isEmpty, range.lowerBound > text.startIndex,
            range.upperBound < text.endIndex
        else { return false }
        let scalars = text.unicodeScalars
        let start = scalars.index(before: range.lowerBound)
        return isAllowed(text[start..<scalars.index(after: range.upperBound)])
    }

    private func detect(inStraight text: String, includingEntropyTokens: Bool) -> [SecretMatch] {
        text.utf8.withContiguousStorageIfAvailable {
            detect(in: text, bytes: $0, includingEntropyTokens: includingEntropyTokens)
        } ?? []
    }

    private func detect(
        in text: String, bytes: UnsafeBufferPointer<UInt8>, includingEntropyTokens: Bool
    ) -> [SecretMatch] {
        let scan = SecretScan(bytes)
        func range(_ offsets: Range<Int>) -> Range<String.Index> {
            Self.indices(ofBytes: offsets, in: text)
        }
        // The kind of text is only looked at when there is something to judge.
        var document: SecretDocument?
        /// Leaves out what the code around it explains.
        func credentials(_ claims: [Claim]) -> [Claim] {
            claims.filter {
                !isExplained($0, in: text, passwords: scan.passwords, document: &document)
            }
        }
        func claims(_ findings: [SecretScan.Finding]) -> [Claim] {
            findings.map {
                claim(
                    kind: $0.kind, confidence: $0.confidence, range: range($0.range), in: text)
            }
        }

        let tokens = claims(scan.tokens)
        var found: [Claim] = []
        var tokenIndex = 0
        // Keys that reach over an end of a region, such as a whole private key on one line.
        var crossing: [Claim] = []
        for region in scan.regions {
            let starts = SecretRuleStarts(
                UnsafeBufferPointer(rebasing: bytes[region]), words: Self.wordsOfFreeRules)
            // Without a place for any rule, only the known formats are left, which come later.
            if starts.isEmpty { continue }
            let part = String(text[range(region)])
            // Known formats come first: a value that holds one is matched around it.
            var known: [Claim] = []
            while tokenIndex < scan.tokens.count,
                scan.tokens[tokenIndex].range.lowerBound < region.upperBound
            {
                let token = scan.tokens[tokenIndex]
                tokenIndex += 1
                guard token.range.lowerBound >= region.lowerBound else {
                    if token.range.upperBound > region.lowerBound {
                        crossing.append(tokens[tokenIndex - 1])
                    }
                    continue
                }
                let end = min(token.range.upperBound, region.upperBound)
                if end < token.range.upperBound { crossing.append(tokens[tokenIndex - 1]) }
                let offsets =
                    token.range.lowerBound - region.lowerBound..<end - region.lowerBound
                known.append(
                    claim(
                        kind: token.kind, confidence: token.confidence,
                        range: Self.indices(ofBytes: offsets, in: part), in: part))
            }
            found += ruleClaims(in: part, starts: starts, known: known).map {
                let start = part.utf8.distance(from: part.startIndex, to: $0.range.lowerBound)
                let length = part.utf8.distance(from: $0.range.lowerBound, to: $0.range.upperBound)
                let offsets = region.lowerBound + start..<region.lowerBound + start + length
                return Claim(
                    range: range(offsets),
                    match: $0.match.map {
                        SecretMatch(
                            kind: $0.kind, confidence: $0.confidence, range: range(offsets))
                    })
            }
        }
        var result = Self.merge(crossing, adding: credentials(found))
        result = Self.merge(result, adding: credentials(tokens))
        let named = Self.withoutOverlaps(credentials(claims(scan.values)))
        result = Self.merge(result, adding: named)
        if includingEntropyTokens {
            result = Self.merge(
                result, adding: credentials(randomTokens(scan, in: text, bytes: bytes)))
        }
        let matches = result.compactMap(\.match)
        // Someone may paste a key several times into a note.
        guard let document, document.isLong else { return matches }
        return Self.withoutTables(
            Self.withoutRepeated(
                matches, except: Set(named.lazy.map { text[$0.range] }), in: text),
            in: text, document: document)
    }

    /// Drops random runs that stand in the text again and again. A key stands in one place, or in
    /// two; what each of many entries repeats identifies something. A value that a name calls a
    /// credential stays, however often it stands there.
    private static func withoutRepeated(
        _ matches: [SecretMatch], except named: Set<Substring>, in text: String
    ) -> [SecretMatch] {
        func isRun(_ match: SecretMatch) -> Bool {
            match.kind == .highEntropyToken && match.confidence == .medium
        }
        guard matches.lazy.filter(isRun).count >= mostUses else { return matches }
        var uses: [Substring: Int] = [:]
        for match in matches where isRun(match) { uses[text[match.range], default: 0] += 1 }
        return matches.filter {
            !isRun($0) || uses[text[$0.range], default: 0] < mostUses
                || named.contains(text[$0.range])
        }
    }

    private static let mostUses = 3

    /// Whether what stands around a finding shows that it is no credential. `text` has contiguous
    /// bytes. Known formats speak for themselves, except for a header without its key.
    private func isExplained(
        _ claim: Claim, in text: String, passwords: Set<Int>, document: inout SecretDocument?
    ) -> Bool {
        guard let match = claim.match else { return false }
        let start = text.utf8.distance(from: text.startIndex, to: match.range.lowerBound)
        let length = text.utf8.distance(from: match.range.lowerBound, to: match.range.upperBound)
        let range = start..<(start + length)
        return text.utf8.withContiguousStorageIfAvailable {
            let surroundings = SecretSurroundings(bytes: $0)
            if match.kind == .privateKey { return surroundings.isBareHeader(range) }
            let kind = document ?? SecretDocument($0)
            document = kind
            guard match.kind == .keyValueSecret || match.kind == .highEntropyToken else {
                return surroundings.isDocumentedKey(range, in: kind)
            }
            // The stars of a mask may have been read as the ones around a bold word.
            var masked = range.lowerBound
            while masked > 0, range.lowerBound - masked < 64, $0[masked - 1] == UInt8(ascii: "*") {
                masked -= 1
            }
            if SecretStandIn.standsForSecret($0[masked..<range.upperBound]) { return true }
            if match.kind == .highEntropyToken {
                if SecretStandIn.namesThing($0[range]) { return true }
                // `#/components/schemas/…` is a place in the same document.
                if $0[range].starts(with: "#/".utf8) || surroundings.isPublicPage(range) {
                    return true
                }
                guard match.confidence == .medium else { return false }
                if surroundings.isPublished(range) { return true }
            }
            return surroundings.isHarmless(range, isPassword: passwords.contains(start))
                || surroundings.isSample(range, in: kind)
                || surroundings.isIdentifier(range, in: kind)
                || surroundings.isPartOfCode(range, in: kind)
        } ?? false
    }

    /// Sorted by position; of two that overlap, the first stays.
    private static func withoutOverlaps(_ claims: [Claim]) -> [Claim] {
        var kept: [Claim] = []
        for claim in claims.sorted(by: { $0.range.lowerBound < $1.range.lowerBound })
        where kept.last.map({ $0.range.upperBound <= claim.range.lowerBound }) ?? true {
            kept.append(claim)
        }
        return kept
    }

    /// What the rules ask for that may start anywhere.
    private static let wordsOfFreeRules = SecretRuleStarts.WordTable(
        rules.filter { $0.start == .anywhere }.flatMap { $0.requiredLiterals.joined() })

    /// What the expressions find in `text`, together with the keys that are `known` already.
    private func ruleClaims(
        in text: String, starts: SecretRuleStarts, known: [Claim]
    ) -> [Claim] {
        var claims = known
        let literals =
            starts.holdsWord || starts.isUncertain ? LiteralIndex(text) : nil

        for (rule, regex) in Self.compiled {
            let matches: [RuleMatch]
            if rule.start != .anywhere, !starts.isUncertain {
                matches = Self.matches(of: rule, regex, at: starts, in: text)
            } else if let literals, literals.holds(rule.requiredLiterals) {
                matches = Self.matches(of: rule, regex, in: text)
            } else {
                continue
            }
            if matches.isEmpty { continue }
            var found: [Claim] = []
            var claimIndex = 0
            // A value that goes on may reach over later matches, which are not read again.
            var readUpTo = text.startIndex
            // Within a word that did not count, no other word is followed, so that a long run of
            // glued matches is read once.
            var rejectedUpTo = text.startIndex
            var failedSearches = FailedQuoteSearches()
            for result in matches {
                guard
                    let value = Self.value(
                        of: result, rule: rule, after: readUpTo,
                        followingWordsFrom: rejectedUpTo, in: text,
                        failedSearches: &failedSearches)
                else { continue }
                let range: Range<String.Index>
                // Only a positional value is matched around an earlier claim; any other word
                // that runs into one would be dropped as a whole.
                if let word = value.word, Self.passes(word: word, rule: rule, in: text),
                    rule.isPositional || !Self.overlaps(word, claims)
                {
                    range = word
                    readUpTo = word.upperBound
                } else {
                    rejectedUpTo = value.word?.upperBound ?? rejectedUpTo
                    guard let captured = value.captured else { continue }
                    readUpTo = captured.upperBound
                    guard Self.passes(text[captured], check: rule.check) else { continue }
                    range = captured
                }
                // A password that holds a known token is matched around it, so that no part of
                // it stays unmatched. A value the user allowed stays whole.
                let parts =
                    rule.isPositional && !isAllowed(text[range])
                    ? Self.uncovered(range, by: claims, from: &claimIndex) : [range]
                found += parts.map {
                    claim(kind: rule.kind, confidence: rule.confidence, range: $0, in: text)
                }
            }
            claims = Self.merge(claims, adding: found)
        }

        return claims
    }

    public func containsSecret(in text: String, includingEntropyTokens: Bool = true) -> Bool {
        !detect(in: text, includingEntropyTokens: includingEntropyTokens).isEmpty
    }

    /// What a match may report: the whole word the value goes on to, and the captured value,
    /// which counts when the word does not.
    private struct Value {
        let word: Range<String.Index>?
        /// `nil` for a rule that only reports a value that goes on.
        let captured: Range<String.Index>?
    }

    /// The value of a match; nil when no group of the rule took part, or when the value starts in
    /// front of `readUpTo`.
    private static func value(
        of result: RuleMatch, rule: Rule, after readUpTo: String.Index,
        followingWordsFrom wordStart: String.Index, in text: String,
        failedSearches: inout FailedQuoteSearches
    ) -> Value? {
        for group in rule.groups {
            guard group == result.group else { continue }
            let range = result.value
            guard range.lowerBound >= readUpTo else { return nil }
            var word: Range<String.Index>?
            if let rest = rule.wordRest, range.lowerBound >= wordStart {
                word = shellWord(
                    startingWith: range, rest: rest, in: text, failedSearches: &failedSearches)
            }
            if rule.requiresWordRest { return Value(word: word, captured: nil) }
            // The `$` of `$'…'` alone is no value to fall back to, nor is the start of Perl's
            // `$ENV{'NAME'}`.
            if word != nil, ["$", "$ENV{"].contains(text[range]) {
                return Value(word: word, captured: nil)
            }
            guard rule.trimsLastGroup, group == rule.groups.last else {
                return Value(word: word, captured: range)
            }
            var value = text[range]
            var unopened = value.filter { $0 == ")" }.count - value.filter { $0 == "(" }.count
            while unopened > 0, value.last == ")" {
                value.removeLast()
                unopened -= 1
            }
            return Value(
                word: word, captured: value.isEmpty ? nil : value.startIndex..<value.endIndex)
        }
        return nil
    }

    private static func passes(word: Range<String.Index>, rule: Rule, in text: String) -> Bool {
        let value = text[word]
        // A new finding, which has to be as long as what the key/value rule reports.
        if rule.requiresWordRest, value.count < minimumValueLength { return false }
        // A shell word may keep the quote that opened it: `"$A""$B"`, `"$PASS"$SUFFIX`.
        if rule.wordRest == .shell, value.first == "\"", isComposedOfReferences(value.dropFirst()) {
            return false
        }
        return passes(value, check: rule.check)
    }

    /// Whether a claim holds a part of `range`. The claims are sorted and do not overlap.
    private static func overlaps(_ range: Range<String.Index>, _ claims: [Claim]) -> Bool {
        var low = 0
        var high = claims.count
        while low < high {
            let middle = (low + high) / 2
            if claims[middle].range.upperBound <= range.lowerBound {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low < claims.count && claims[low].range.lowerBound < range.upperBound
    }

    private static func passes(_ value: Substring, check: Rule.Check) -> Bool {
        switch check {
        case .none:
            true
        case .assigned:
            looksLikeSecretValue(value)
        case .position:
            !isPlaceholder(value) && !isComposedOfReferences(value) && !isMask(value)
                && !isConcatenation(value)
        case .urlPassword:
            passes(value, check: .position) && !isPortAndQuery(value)
                && !isQuotedReference(value)
        case .mysqlPassword:
            passes(value, check: .position)
                && (!matches(portMapping, value) || matches(variableAndNumber, value))
        case .passwordOption:
            passesPasswordOption(value)
        case .quotedPhrase:
            looksLikeSecretPhrase(value) || looksLikeValueWithSemicolon(value)
        case .assignedOrPhrase:
            looksLikeSecretValueOrPhrase(value)
        case .stringAssignment:
            // The quote the expression took for an opening one may close a string.
            openQuote(at: value.startIndex, in: value.base) != nil
                && !isCommandBehindAssignment(value) && looksLikeSecretValueOrPhrase(value)
        case .assignmentLine:
            value.count >= minimumValueLength && looksLikeSecretValue(value)
                && !isPlaceholder(value.prefix { $0 != ";" })
        }
    }

    private static func looksLikeSecretValueOrPhrase(_ value: Substring) -> Bool {
        value.contains(where: \.isWhitespace)
            ? looksLikeSecretPhrase(value) : looksLikeSecretValue(value)
    }

    /// `NAME=$VALUE ./run` or `NAME=abc psql -h db`: a variable, or options and paths behind it.
    private static func isCommandBehindAssignment(_ value: Substring) -> Bool {
        let words = value.split(whereSeparator: \.isWhitespace)
        guard words.count > 1, let first = words.first else { return false }
        return isPlaceholder(first)
            || words.dropFirst().contains { word in
                ["-", "./", "/", "$", "&", "|", "<", ">"].contains(where: word.hasPrefix)
            }
    }

    private static func passesPasswordOption(_ value: Substring) -> Bool {
        let argument = passwordArgument(value)
        return argument.count >= minimumValueLength && !argument.hasPrefix("-")
            && !isNextEmDashOption(argument) && !isConcatenation(value)
            && looksLikeSecretValue(argument)
    }

    /// `—password —username me`: the next option, whose `--` macOS replaced as well. Behind the
    /// real `--password` such a word counts as a value.
    private static func isNextEmDashOption(_ argument: Substring) -> Bool {
        guard argument.first == "—", argument.dropFirst().first?.isLowercase == true else {
            return false
        }
        let front = argument.base.unicodeScalars[..<argument.startIndex]
        let between = " \t\r\n\\\"'$([".unicodeScalars
        guard let end = front.lastIndex(where: { !between.contains($0) }) else { return false }
        let option = "—password".unicodeScalars
        return front[...end].suffix(option.count).elementsEqual(option)
    }

    /// The range in `text`, also when it ends within a character: a joiner or an accent behind a
    /// key belongs to the key's last letter, and `Range(_:in:)` gives nothing there.
    static func indices(of range: NSRange, in text: String) -> Range<String.Index>? {
        guard range.location != NSNotFound else { return nil }
        let lower = text.utf16.index(text.startIndex, offsetBy: range.location)
        return lower..<text.utf16.index(lower, offsetBy: range.length)
    }

    static func matches(_ regex: NSRegularExpression, _ value: Substring) -> Bool {
        let text = String(value)
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// The parts of `range` that no claim holds yet. Calls come with ascending ranges.
    private static func uncovered(
        _ range: Range<String.Index>, by claims: [Claim], from index: inout Int
    ) -> [Range<String.Index>] {
        while index < claims.count, claims[index].range.upperBound <= range.lowerBound {
            index += 1
        }
        var parts: [Range<String.Index>] = []
        var cursor = range.lowerBound
        for claim in claims[index...] {
            guard claim.range.lowerBound < range.upperBound else { break }
            if cursor < claim.range.lowerBound { parts.append(cursor..<claim.range.lowerBound) }
            cursor = max(cursor, claim.range.upperBound)
        }
        if cursor < range.upperBound { parts.append(cursor..<range.upperBound) }
        return parts
    }

    func claim(
        kind: SecretKind, confidence: SecretConfidence, range: Range<String.Index>, in text: String
    ) -> Claim {
        let allowed = isAllowed(text[range])
        return Claim(
            range: range,
            match: allowed ? nil : SecretMatch(kind: kind, confidence: confidence, range: range))
    }

    /// Whether the user marked exactly this value as "not a secret".
    func isAllowed(_ value: Substring) -> Bool {
        !allowedHashes.isEmpty && allowedHashes.contains(ContentHashing.exactHash(String(value)))
    }

    /// Merges two position-sorted lists in linear time, dropping new claims that overlap an
    /// existing one. Both inputs are sorted and internally non-overlapping.
    private static func merge(_ existing: [Claim], adding new: [Claim]) -> [Claim] {
        guard !new.isEmpty else { return existing }
        var merged: [Claim] = []
        merged.reserveCapacity(existing.count + new.count)
        var i = 0
        for candidate in new {
            while i < existing.count, existing[i].range.upperBound <= candidate.range.lowerBound {
                merged.append(existing[i])
                i += 1
            }
            var j = i
            var overlaps = false
            while j < existing.count, existing[j].range.lowerBound < candidate.range.upperBound {
                overlaps = true
                j += 1
            }
            if !overlaps { merged.append(candidate) }
        }
        merged.append(contentsOf: existing[i...])
        return merged.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }
}

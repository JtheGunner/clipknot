/// What only the whole text shows: many findings of one shape are data, not credentials.
extension SecretDetector {
    /// Drops findings that belong to a table: test vectors, a list of made-up names, a value that
    /// every example of a file repeats. Only files are judged, never a short text.
    static func withoutTables(
        _ matches: [SecretMatch], in text: String, document: SecretDocument
    ) -> [SecretMatch] {
        guard !matches.isEmpty, document.isLong else { return matches }
        return text.utf8.withContiguousStorageIfAvailable { bytes in
            var columns: [[UInt8]: Set<Substring>] = [:]
            var uses: [Substring: Int] = [:]
            var numbered: SecretNumberedNames?
            var named: [Substring: Int] = [:]
            let surroundings = SecretSurroundings(bytes: bytes)
            let findings = matches.map { match in
                let value = text[match.range]
                let start = text.utf8.distance(from: text.startIndex, to: match.range.lowerBound)
                let isRun = match.kind == .highEntropyToken && match.confidence == .medium
                let length = text.utf8.distance(
                    from: match.range.lowerBound, to: match.range.upperBound)
                let bytes = bytes[start..<(start + length)]
                let isNumbered =
                    match.kind == .keyValueSecret && SecretNumberedNames.isNumbered(bytes)
                let name =
                    isRun || isNumbered ? surroundings.plainName(before: start) : []
                if match.kind == .keyValueSecret, isWord(bytes) { named[value] = 0 }
                if isRun, isNamedColumn(name) { columns[name, default: []].insert(value) }
                if match.kind == .keyValueSecret { uses[value, default: 0] += 1 }
                return (
                    match: match, name: name, isNumbered: isNumbered,
                    isGenerated: isGenerated(bytes),
                    isPlain: isNumbered && SecretNumberedNames.endsWithNumber(bytes)
                )
            }
            let isSource = document.isCode || document.isManual
            if findings.contains(where: \.isNumbered) { numbered = SecretNumberedNames(bytes) }
            if !named.isEmpty { count(&named, in: text) }
            return findings.filter { finding in
                let value = text[finding.match.range]
                // Settings and notes hold the passwords of many accounts, code lists names. Where
                // the numbers count up, the values are names in any text.
                if finding.isNumbered, let numbered,
                    isSource && numbered.isList && finding.isPlain
                        || numbered.isList(behind: finding.name, thatCounts: !isSource)
                {
                    return false
                }
                // The name of a database or a product stands in other places as well.
                if isSource, let total = named[value],
                    total - uses[value, default: 0] >= otherUses
                {
                    return false
                }
                if finding.match.kind == .highEntropyToken, let values = columns[finding.name],
                    values.count >= rows
                {
                    return false
                }
                // What the examples of a file repeat was made up, unless it is a generated key.
                return finding.match.kind != .keyValueSecret || !isSource
                    || uses[value, default: 0] < rows || finding.isGenerated
            }
            .map(\.match)
        } ?? matches
    }

    /// Whether the value looks random. `S3cr3tP4ssw0rd` has as many digits, but its letters still
    /// follow each other as in words.
    private static func isGenerated(_ value: Slice<UnsafeBufferPointer<UInt8>>) -> Bool {
        guard value.count >= 12 else { return false }
        let randomness = SecretRandomness(value)
        guard randomness.longestRepeat < 4 else { return false }
        return value.count >= 30 && randomness.bits >= 100
            || randomness.bits >= 36 && randomness.digits > (randomness.isMixedCase ? 0 : 1)
                && (randomness.isHex || randomness.wordShare < 0.5 || randomness.isMixedCase
                    || SecretPasswordShape.isUnspellable(value, inCode: true))
    }

    /// So many values under one name are a table.
    private static let rows = 4
    private static let otherUses = 2

    /// A word, also with a small number behind it.
    private static func isWord(_ value: SecretSurroundings.Value) -> Bool {
        value.count >= 3 && value.count <= 24
            && (value.allSatisfy(ASCIISet.letters.contains)
                || SecretNumberedNames.isNumbered(value))
    }

    /// Counts how often each of the words stands in `text` on its own.
    private static func count(_ words: inout [Substring: Int], in text: String) {
        for word in text.utf8.split(whereSeparator: { !ASCIISet.word.contains($0) })
        where word.count <= 24 {
            if let count = words[Substring(word)] { words[Substring(word)] = count + 1 }
        }
    }

    /// Names that say nothing about the value, as in the variables of a deployment.
    private static let openNames = NameWords.set(
        "value val data default string text content env arg args name")

    /// Whether many values behind `name` show what they are. Keys of many accounts may stand in
    /// one file under the name of a credential.
    private static func isNamedColumn(_ name: [UInt8]) -> Bool {
        guard name.count > 1, !openNames.contains(name) else { return false }
        return !credentialMarks.contains { mark in
            name.indices.contains { name[$0...].starts(with: mark) }
        }
    }

    private static let credentialMarks = [
        "key", "secret", "token", "pass", "pwd", "auth", "cred", "login", "pat", "psk", "seed",
        "private", "bearer", "url", "dsn", "connection",
    ]
    .map { Array($0.utf8) }

}

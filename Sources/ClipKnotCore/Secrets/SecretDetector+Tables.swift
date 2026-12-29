/// What only the whole text shows: many findings of one shape are data, not credentials.
extension SecretDetector {
    /// Drops findings that belong to a table: test vectors, a list of made-up names, a value that
    /// every example of a file repeats. Only files are judged, never a short text.
    static func withoutTables(
        _ matches: [SecretMatch], in text: String, document: SecretDocument?
    ) -> [SecretMatch] {
        guard matches.count >= rows, let document, document.isLong else { return matches }
        return text.utf8.withContiguousStorageIfAvailable { bytes in
            var columns: [[UInt8]: Set<Substring>] = [:]
            var uses: [Substring: Int] = [:]
            var numbered = 0
            let surroundings = SecretSurroundings(bytes: bytes)
            let findings = matches.map { match in
                let value = text[match.range]
                let start = text.utf8.distance(from: text.startIndex, to: match.range.lowerBound)
                let isRun = match.kind == .highEntropyToken && match.confidence == .medium
                let name = isRun ? surroundings.plainName(before: start) : []
                let isNumbered = match.kind == .keyValueSecret && isNumberedName(value)
                if isNamedColumn(name) { columns[name, default: []].insert(value) }
                if match.kind == .keyValueSecret { uses[value, default: 0] += 1 }
                if isNumbered { numbered += 1 }
                return (match: match, name: name, isNumbered: isNumbered)
            }
            let isSource = document.isCode || document.isManual
            return findings.filter { finding in
                if finding.isNumbered, isSource, numbered >= longList { return false }
                if let values = columns[finding.name], values.count >= rows { return false }
                return finding.match.kind != .keyValueSecret || !isSource
                    || uses[text[finding.match.range], default: 0] < rows
            }
            .map(\.match)
        } ?? matches
    }

    /// So many values under one name are a table.
    private static let rows = 4
    /// So many names with a number at the end are a list of them.
    private static let longList = 8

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

    /// `user1`, `token12`: up to 16 characters, letters and then a small number.
    private static func isNumberedName(_ value: Substring) -> Bool {
        let bytes = value.utf8
        guard bytes.count <= 16 else { return false }
        let name = bytes.prefix { ASCIISet.letters.contains($0) || $0 == 0x5F || $0 == 0x2D }
        let number = bytes.count - name.count
        return name.count >= 3 && 1...3 ~= number
            && bytes.suffix(number).allSatisfy(ASCIISet.decimal.contains)
    }
}

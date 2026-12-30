/// Values that say by their build that they are none: what somebody blacked out before passing a
/// text on, a reference to the place that holds the secret, and the names machines give to things.
enum SecretStandIn {
    typealias Value = Slice<UnsafeBufferPointer<UInt8>>

    private static let longest = 128

    // MARK: - Blacked out

    /// `REDACTED_1a2b3c`, `****5678`, `sk-...a1B2`, `process.env.DB_PASSWORD`.
    static func standsForSecret(_ value: Value) -> Bool {
        guard value.count >= 4, value.count <= longest else { return false }
        return isRedacted(value) || isMaskWithRest(value) || isEnvironmentReference(value)
            || isVaultReference(value) || isSlot(value)
    }

    /// `@@DB_PASSWORD2@@`, which a tool fills in. The marks in front may be read as no part of it.
    private static func isSlot(_ value: Value) -> Bool {
        guard value.count > 4, value.suffix(2).elementsEqual("@@".utf8) else { return false }
        return value.dropLast(2).drop { $0 == UInt8(ascii: "@") }
            .allSatisfy { ASCIISet.upperAlphanumeric.contains($0) || $0 == 0x5F }
    }

    private static let redactions = NameWords.set(
        "redacted censored sanitized sanitised anonymized anonymised")
    /// These are ordinary words in a password as well, so they count only in capitals.
    private static let capitalRedactions = NameWords.set("masked hidden removed")

    /// `REDACTED_FOR_REVIEW_2`, `redacted-7f3a`: the word for it, and next to it only names and
    /// short numbers. `Redacted!Tiger2024x` is a password.
    private static func isRedacted(_ value: Value) -> Bool {
        guard
            value.allSatisfy({ ASCIISet.dotted.contains($0) || $0 == UInt8(ascii: ":") })
        else { return false }
        let parts = value.split(whereSeparator: { "_-.:".utf8.contains($0) })
        guard let first = parts.first else { return false }
        let word = first.prefix(while: ASCIISet.letters.contains)
        let name = word.map { $0 | 0x20 }
        let isInCapitals = !value.contains { $0 >= 0x61 && $0 <= 0x7A }
        guard redactions.contains(name) || isInCapitals && capitalRedactions.contains(name),
            first.count - word.count <= 6
        else { return false }
        return parts.dropFirst().allSatisfy { part in
            part.count <= 8 && part.allSatisfy(ASCIISet.hex.contains)
                || part.allSatisfy(ASCIISet.letters.contains) && SecretCodeShape.isName(part)
        }
    }

    /// A mask and what is left visible of the value: at most eight characters.
    private static func isMaskWithRest(_ value: Value) -> Bool {
        var hidden = 0
        var visible = 0
        var run = 0
        var previous: UInt8 = 0
        for (index, byte) in zip(value.indices, value) {
            run = byte == previous ? run + 1 : 1
            previous = byte
            let next = index + 1 < value.endIndex ? value[index + 1] : 0
            guard next != byte else { continue }
            // The last character of a run.
            let isMask =
                byte == UInt8(ascii: "*") && run >= 4
                || byte | 0x20 == UInt8(ascii: "x") && run >= 4
                || byte == UInt8(ascii: ".") && run == 3
            if isMask {
                hidden += byte == UInt8(ascii: ".") ? 8 : run
            } else {
                visible += byte == UInt8(ascii: "-") ? 0 : run
            }
        }
        return visible <= 8 && (hidden >= 8 || hidden >= 4 && value.first == UInt8(ascii: "*"))
    }

    /// `process.env.PASSWORD`, `import.meta.env.API_KEY`: code reads the value from there, also
    /// when a tool put the expression in quotes.
    private static func isEnvironmentReference(_ value: Value) -> Bool {
        for start in ["process.env.", "import.meta.env."] where value.starts(with: start.utf8) {
            let name = value.dropFirst(start.utf8.count)
            return !name.isEmpty
                && name.allSatisfy { ASCIISet.upperAlphanumeric.contains($0) || $0 == 0x5F }
        }
        return false
    }

    /// `vault:secret/data/db#password`: the place in a vault and the name of the entry.
    private static func isVaultReference(_ value: Value) -> Bool {
        guard value.starts(with: "vault:".utf8), let mark = value.lastIndex(of: UInt8(ascii: "#")),
            value[..<mark].contains(UInt8(ascii: "/"))
        else { return false }
        return value[(mark + 1)...].allSatisfy(ASCIISet.dotted.contains)
            && SecretCodeShape.isName(value[(mark + 1)...])
    }

    // MARK: - Names of things

    /// `mail-writer-6d9f7c8b54-qx7mz`, `pvc-<UUID>`, `vpc-0d7a…`, `targetgroup/web/9c4e…`.
    static func namesThing(_ value: Value) -> Bool {
        guard value.count >= 16, value.count <= longest else { return false }
        return isPod(value) || isNumberedResource(value) || isResourcePath(value)
    }

    /// The letters and digits Kubernetes draws names from: none that could spell a word.
    private static let podCharacters = ASCIISet("bcdfghjklmnpqrstvwxz2456789")

    /// The name of a deployment, the hash of its template and five random characters.
    private static func isPod(_ value: Value) -> Bool {
        let parts = value.split(separator: UInt8(ascii: "-"), omittingEmptySubsequences: false)
        guard parts.count > 2, parts[parts.count - 1].count == 5,
            (8...10).contains(parts[parts.count - 2].count),
            parts.suffix(2).allSatisfy({ $0.allSatisfy(podCharacters.contains) })
        else { return false }
        return parts.dropLast(2).allSatisfy { part in
            part.count <= 16 && part.contains(where: ASCIISet.lowercase.contains)
                && part.allSatisfy {
                    ASCIISet.lowercase.contains($0) || ASCIISet.decimal.contains($0)
                }
                && SecretCodeShape.isName(part)
        }
    }

    private static let resources = NameWords.set(
        "vpc subnet sg eni ami igw rtb acl nat vol snap eipalloc pvc pv lt")

    /// The kind of a thing in a cloud or cluster, and its number.
    private static func isNumberedResource(_ value: Value) -> Bool {
        let kind = value.prefix { $0 != UInt8(ascii: "-") }
        guard kind.count < value.count, resources.contains(Array(kind)) else { return false }
        let number = value.dropFirst(kind.count + 1)
        return number.count == 17 && number.allSatisfy(ASCIISet.hex.contains)
            || SecretSurroundings.isUUID(number)
    }

    /// Words divided by `/`, and a number in hexadecimal digits at the end.
    private static func isResourcePath(_ value: Value) -> Bool {
        let parts = value.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false)
        guard parts.count > 2, let number = parts.last, (16...32).contains(number.count),
            number.allSatisfy(ASCIISet.hex.contains)
        else { return false }
        let names = parts.dropLast()
        return names.allSatisfy { name in
            !name.isEmpty
                && name.split(separator: UInt8(ascii: "-")).allSatisfy {
                    $0.allSatisfy(ASCIISet.lowercase.contains) && SecretCodeShape.isName($0)
                }
        } && !NameWords(value[..<number.startIndex]).speakOfCredential
    }
}

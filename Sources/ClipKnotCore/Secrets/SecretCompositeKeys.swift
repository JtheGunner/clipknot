/// Keys that consist of several parts, of which none alone is the key: `<id>:<secret>`,
/// `<a>.<b>.<c>`, the address of a webhook. Each is found by a fixed piece in it and reported as a
/// whole, so that no part of it stays readable.
struct SecretCompositeKeys {
    typealias Bytes = UnsafeBufferPointer<UInt8>

    /// The piece the search starts from.
    enum Anchor: Sendable, CaseIterable {
        case telegram, terraform, firebase, asana, asanaRefresh, asanaOld, salesforce
        case discordM, discordN, discordO, encodedKey, keyBody, shortKeyBody, curveKeyBody
        case oracle, airtable, lambda, paseto, pgpass, entra

        /// What stands there.
        var literals: [String] {
            switch self {
            case .telegram: [":A"]
            case .terraform: [".atlasv1."]
            case .firebase: [":APA91b"]
            case .asana: ["1/"]
            case .asanaRefresh: ["2/"]
            case .asanaOld: ["0/"]
            case .salesforce: ["00D"]
            // The Base64 of a number of 17 to 19 digits.
            case .discordM: ["MT", "MD", "Mj", "Mz"]
            case .discordN: ["ND", "NT", "Nj", "Nz"]
            case .discordO: ["OD", "OT"]
            // `-----BEGIN ` in Base64.
            case .encodedKey: ["LS0tLS1CRUdJTiB"]
            case .keyBody: ["MII"]
            case .shortKeyBody: ["MIG", "MHcCAQEEI", "MC4CAQAwBQYDK2Vw"]
            case .curveKeyBody: ["b3BlbnNzaC1rZXktdjE"]
            case .oracle: ["jdbc:oracle:"]
            case .airtable: ["pat"]
            case .lambda: ["secret_"]
            case .entra: ["7Q~", "8Q~"]
            case .pgpass: [":5432:"]
            case .paseto: ["v1.", "v2.", "v3.", "v4."]
            }
        }
    }

    let bytes: Bytes

    /// The key around the anchor at `index`, with its kind.
    func key(_ anchor: Anchor, at index: Int) -> (range: Range<Int>, kind: SecretKind)? {
        let range: Range<Int>? =
            switch anchor {
            case .telegram: telegram(colon: index)
            case .terraform: terraform(dot: index)
            case .firebase: firebase(colon: index)
            case .asana, .asanaRefresh, .asanaOld: asana(at: index)
            case .salesforce: salesforce(at: index)
            case .discordM, .discordN, .discordO: discord(at: index)
            case .encodedKey: encodedKey(at: index)
            case .keyBody, .shortKeyBody, .curveKeyBody: keyBody(at: index)
            case .oracle: oracle(at: index)
            case .airtable: parts(at: index + 3, [14, 64], from: index)
            case .lambda: lambda(at: index)
            case .entra: entra(mark: index)
            case .pgpass: pgpass(port: index)
            case .paseto: paseto(at: index)
            }
        guard let range else { return nil }
        let isPrivateKey =
            switch anchor {
            case .encodedKey, .keyBody, .shortKeyBody, .curveKeyBody: true
            default: false
            }
        return (range, isPrivateKey ? .privateKey : .highEntropyToken)
    }

    // MARK: - Reading

    private func end(from start: Int, _ set: ASCIISet, atMost limit: Int = .max) -> Int {
        var end = start
        while end < bytes.count, end - start < limit, set.contains(bytes[end]) { end += 1 }
        return end
    }

    private func start(before end: Int, _ set: ASCIISet, atMost limit: Int) -> Int {
        var start = end
        while start > 0, end - start < limit, set.contains(bytes[start - 1]) { start -= 1 }
        return start
    }

    /// Whether neither a letter nor a digit stands in front of `index`.
    private func isFree(_ index: Int) -> Bool {
        index == 0 || !ASCIISet.alphanumeric.contains(bytes[index - 1])
    }

    private func holds(_ literal: StaticString, at index: Int) -> Bool {
        guard index >= 0, index + literal.utf8CodeUnitCount <= bytes.count else { return false }
        for offset in 0..<literal.utf8CodeUnitCount
        where bytes[index + offset] != literal.utf8Start[offset] { return false }
        return true
    }

    private func isRandom(_ range: Range<Int>, bits: Double = 60) -> Bool {
        let randomness = SecretRandomness(bytes[range])
        return randomness.bits >= bits && randomness.bitsPerCharacter >= 2.7
            && randomness.longestRepeat < 6
    }

    // MARK: - Services

    /// `<number of the bot>:A<34 characters>`. In an address `bot` stands in front.
    private func telegram(colon: Int) -> Range<Int>? {
        let start = start(before: colon, .decimal, atMost: 12)
        let end = end(from: colon + 1, .url)
        guard colon - start >= 5, colon - start <= 11, (33...37).contains(end - colon - 1),
            isFree(start) || start >= 3 && holds("bot", at: start - 3),
            isRandom(colon + 1..<end)
        else { return nil }
        return start..<end
    }

    /// `<14 characters>.atlasv1.<60 and more>`.
    private func terraform(dot: Int) -> Range<Int>? {
        let start = start(before: dot, .alphanumeric, atMost: 20)
        let body = dot + 9
        let end = end(from: body, .url)
        guard dot - start >= 10, end - body >= 40, isRandom(body..<end) else { return nil }
        return start..<end
    }

    /// The old key of a Firebase server and the address of a device: `<id>:APA91b…`.
    private func firebase(colon: Int) -> Range<Int>? {
        let start = start(before: colon, .url, atMost: 40)
        let end = end(from: colon + 1, .url)
        guard colon - start >= 6, end - colon >= 60 else { return nil }
        return start..<end
    }

    /// `1/<number>:<32 hex digits>`, `2/<number>/<number>:<32 hex digits>`, `0/<32 hex digits>`.
    private func asana(at start: Int) -> Range<Int>? {
        guard isFree(start), start == 0 || !"/.-_".utf8.contains(bytes[start - 1]) else {
            return nil
        }
        var index = start + 2
        for _ in 0..<2 {
            let next = end(from: index, .decimal, atMost: 20)
            guard next - index >= 12, next < bytes.count else { break }
            guard bytes[next] == UInt8(ascii: ":") || bytes[next] == UInt8(ascii: "/") else {
                break
            }
            index = next + 1
        }
        guard index > start + 2 || bytes[start] == UInt8(ascii: "0") else { return nil }
        let end = end(from: index, .alphanumeric)
        guard end - index == 32, bytes[index..<end].allSatisfy(ASCIISet.hex.contains),
            isRandom(index..<end)
        else { return nil }
        return start..<end
    }

    /// A session: the number of the organisation, `!` and some hundred bits.
    private func salesforce(at start: Int) -> Range<Int>? {
        guard isFree(start) else { return nil }
        let mark = end(from: start, .alphanumeric, atMost: 19)
        guard mark - start == 15 || mark - start == 18, mark < bytes.count,
            bytes[mark] == UInt8(ascii: "!")
        else { return nil }
        let end = end(from: mark + 1, .dotted)
        return end - mark > 60 ? start..<end : nil
    }

    /// `<number in Base64>.<6 characters>.<27 and more>`.
    private func discord(at start: Int) -> Range<Int>? {
        guard isFree(start) else { return nil }
        let first = end(from: start, .alphanumeric, atMost: 30)
        guard (23...28).contains(first - start), first < bytes.count,
            bytes[first] == UInt8(ascii: ".")
        else { return nil }
        let second = end(from: first + 1, .url, atMost: 9)
        guard (5...7).contains(second - first - 1), second < bytes.count,
            bytes[second] == UInt8(ascii: ".")
        else { return nil }
        let end = end(from: second + 1, .url)
        guard (27...45).contains(end - second - 1), isRandom(second + 1..<end) else { return nil }
        return start..<end
    }

    /// Parts of exact lengths with a dot between them, behind a fixed start.
    private func parts(at first: Int, _ lengths: [Int], from start: Int) -> Range<Int>? {
        guard isFree(start) else { return nil }
        var index = first
        for (number, length) in lengths.enumerated() {
            if number > 0 {
                guard index < bytes.count, bytes[index] == UInt8(ascii: ".") else { return nil }
                index += 1
            }
            let next = end(from: index, .alphanumeric, atMost: length + 1)
            guard next - index == length else { return nil }
            index = next
        }
        return start..<index
    }

    /// `secret_<name>_<32 hex digits>.<32 characters>`.
    private func lambda(at start: Int) -> Range<Int>? {
        guard isFree(start) else { return nil }
        let dot = end(from: start, .url, atMost: 120)
        guard dot < bytes.count, bytes[dot] == UInt8(ascii: "."), dot - start >= 40,
            bytes[(dot - 32)..<dot].allSatisfy(ASCIISet.hex.contains)
        else { return nil }
        let end = end(from: dot + 1, .alphanumeric)
        guard end - dot > 24, isRandom(dot + 1..<end) else { return nil }
        return start..<end
    }

    /// The secret of an app in Microsoft Entra: 40 characters, the fourth to sixth of them `8Q~`.
    private func entra(mark: Int) -> Range<Int>? {
        let start = mark - 3
        guard start >= 0,
            start == 0 || !ASCIISet.any.contains(bytes[start - 1]) || bytes[start - 1] == 0x3D
        else { return nil }
        var end = start
        while end < bytes.count, ASCIISet.dotted.contains(bytes[end]) || bytes[end] == 0x7E {
            end += 1
        }
        while end > mark, bytes[end - 1] == UInt8(ascii: ".") { end -= 1 }
        return (37...44).contains(end - start) ? start..<end : nil
    }

    /// A line of a .pgpass: `host:5432:database:user:password`.
    private func pgpass(port: Int) -> Range<Int>? {
        let host = start(before: port, .dotted, atMost: 128)
        guard host < port, host == 0 || bytes[host - 1] == 0x0A else { return nil }
        var index = port + 6
        for _ in 0..<2 {
            let next = bytes[index...].prefix(64).firstIndex(of: UInt8(ascii: ":"))
            guard let next, next > index,
                bytes[index..<next].allSatisfy({ ASCIISet.dotted.contains($0) || $0 == 0x2A })
            else { return nil }
            index = next + 1
        }
        var end = index
        while end < bytes.count, bytes[end] > 0x20 { end += 1 }
        guard end - index >= 4, !SecretValueReader.standsForValue(bytes[index..<end]) else {
            return nil
        }
        return index..<end
    }

    /// `v4.local.<payload>`: like a JSON web token, but encrypted or signed by version.
    private func paseto(at start: Int) -> Range<Int>? {
        guard isFree(start), start == 0 || bytes[start - 1] != UInt8(ascii: ".") else {
            return nil
        }
        let body: Int
        if holds("local.", at: start + 3) {
            body = start + 9
        } else if holds("public.", at: start + 3) {
            body = start + 10
        } else {
            return nil
        }
        // The start may repeat within what follows, so only a sample of that is judged.
        let sample = end(from: body, .dotted, atMost: 256)
        guard sample - body >= 60, isRandom(body..<sample) else { return nil }
        return start..<end(from: sample, .dotted)
    }

    /// `jdbc:oracle:thin:<user>/<password>@<host>`: user, password and host are not kept apart as
    /// in other addresses, so all of it counts.
    private func oracle(at start: Int) -> Range<Int>? {
        var end = start
        var at: Int?
        var slash: Int?
        while end < bytes.count, end - start < 512, bytes[end] > 0x20,
            !"\"'`<>;,".utf8.contains(bytes[end])
        {
            if bytes[end] == UInt8(ascii: "@") { at = at ?? end }
            if bytes[end] == UInt8(ascii: "/"), at == nil { slash = slash ?? end }
            end += 1
        }
        guard let at, let slash, at - slash > 1, at - slash < 128,
            !SecretValueReader.standsForValue(bytes[(slash + 1)..<at]),
            !bytes[(slash + 1)..<at].elementsEqual("password".utf8)
        else { return nil }
        while end > at, ").".utf8.contains(bytes[end - 1]), !bytes[at..<end].contains(0x28) {
            end -= 1
        }
        return start..<end
    }

    // MARK: - Private keys without their frame

    /// The file of a private key in Base64. The words behind `BEGIN` tell it from a certificate.
    private func encodedKey(at start: Int) -> Range<Int>? {
        guard start == 0 || !ASCIISet.base64.contains(bytes[start - 1]) || bytes[start - 1] == 0x3D
        else { return nil }
        let head = start + 15
        // `RSA PRIVATE`, `PRIVATE KEY`, `OPENSSH PRIV`, `EC PRIVATE`, `ENCRYPTED P`, `DSA PRIV`.
        guard
            holds("SU0EgUFJJVkFUR", at: head) || holds("QUklWQVRFIEtFW", at: head)
                || holds("PUEVOU1NIIFBSSV", at: head) || holds("FQyBQUklWQVRF", at: head)
                || holds("FTkNSWVBURUQgU", at: head) || holds("EU0EgUFJJV", at: head)
        else { return nil }
        let end = wrappedEnd(from: start)
        return end - start >= 100 ? start..<end : nil
    }

    /// PKCS#1, PKCS#8 or SEC1 in Base64 without `-----BEGIN`: a sequence that starts with the
    /// number of its version, which no certificate and no public key does.
    private func keyBody(at start: Int) -> Range<Int>? {
        guard start == 0 || !ASCIISet.base64.contains(bytes[start - 1]) || bytes[start - 1] == 0x3D
        else { return nil }
        // With the frame around it the expression for whole keys reads it.
        for before in max(5, start - 40)..<max(5, start) where holds("-----", at: before - 5) {
            return nil
        }
        if holds("MII", at: start) {
            // Three characters hold the length, then `02 01 00` and the start of the next field.
            guard holds("IBA", at: start + 6),
                holds("ADAN", at: start + 8) || holds("AAKC", at: start + 8)
                    || holds("AAKB", at: start + 8) || holds("AAJB", at: start + 8)
                    || holds("ADCC", at: start + 8)
            else { return nil }
        } else if holds("MIG", at: start) {
            guard holds("AgEAMB", at: start + 4) || holds("AgEBBD", at: start + 4) else {
                return nil
            }
        }
        let end = wrappedEnd(from: start)
        return end - start >= 60 ? start..<end : nil
    }

    /// The end of Base64 that may go on over several lines.
    private func wrappedEnd(from start: Int) -> Int {
        var stop = end(from: start, .base64)
        while true {
            var next = stop
            var breaks = 0
            while next < bytes.count, next - stop < 24 {
                if bytes[next] == 0x0A {
                    breaks += 1
                    next += 1
                } else if holds("\\n", at: next) || holds("\\r", at: next) {
                    breaks += 1
                    next += 2
                } else if bytes[next] <= 0x20 {
                    next += 1
                } else {
                    break
                }
            }
            guard breaks == 1, stop - start >= 48 else { return stop }
            let nextStop = end(from: next, .base64)
            // A short last line ends with the text around it, not with a further word.
            guard nextStop - next >= 48 || nextStop - next >= 4 && isLastLine(next..<nextStop)
            else { return stop }
            stop = nextStop
        }
    }

    private func isLastLine(_ range: Range<Int>) -> Bool {
        guard range.upperBound == bytes.count || "\"'`\n\r<".utf8.contains(bytes[range.upperBound])
        else { return false }
        return bytes[range.upperBound - 1] == UInt8(ascii: "=")
            || SecretRandomness(bytes[range]).digits > 0
    }
}

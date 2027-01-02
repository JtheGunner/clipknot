/// Web addresses that are a credential themselves: whoever knows the address of a webhook may
/// write to it, and some services take the key of an account as a part of the path.
struct SecretAddressKeys {
    typealias Bytes = UnsafeBufferPointer<UInt8>

    let bytes: Bytes

    private static let longest = 1_024

    struct Key {
        let range: Range<Int>
        let kind: SecretKind
    }

    /// The key in the address whose `://` stands at `mark`, and where the address ends.
    func key(at mark: Int) -> Key? {
        var start = mark
        while start > 0, mark - start < 12, ASCIISet.alphanumeric.contains(bytes[start - 1]) {
            start -= 1
        }
        let host = mark + 3
        var hostEnd = host
        var at: Int?
        while hostEnd < bytes.count, hostEnd - host < 256,
            !Self.ends(bytes[hostEnd]) || endOfSlot(at: hostEnd) != nil,
            !"/?#".utf8.contains(bytes[hostEnd])
        {
            if bytes[hostEnd] == UInt8(ascii: "@") { at = hostEnd }
            hostEnd = endOfSlot(at: hostEnd) ?? hostEnd + 1
        }
        if let at {
            return user(host..<at, hostEnd: hostEnd).map {
                Key(range: $0, kind: .highEntropyToken)
            }
        }
        guard hostEnd < bytes.count, bytes[hostEnd] == UInt8(ascii: "/") else { return nil }
        // Nearly every address ends here, so the rest of it is only read when it may matter.
        guard let form = form(host: host..<hostEnd, path: hostEnd + 1) else { return nil }
        // An address is copied with its other letters encoded; `，请…` is the sentence around it.
        var end = hostEnd
        while end < bytes.count, end - start < Self.longest, bytes[end] < 0x80,
            !Self.ends(bytes[end])
        {
            end += 1
        }
        while end > hostEnd, ".:!?*_~".utf8.contains(bytes[end - 1]) { end -= 1 }
        switch form {
        case .slack:
            guard end - hostEnd >= 30, SecretRandomness(bytes[hostEnd..<end]).longestRepeat < 8
            else { return nil }
            return Key(range: start..<end, kind: .slackToken)
        case .webhook:
            guard holdsRandomPart(hostEnd..<end) else { return nil }
            return Key(range: start..<end, kind: .highEntropyToken)
        case .opener: return Key(range: start..<end, kind: .highEntropyToken)
        case .keyInPath:
            return randomPart(hostEnd..<end).map { Key(range: $0, kind: .highEntropyToken) }
        case .version(let key):
            return versionedKey(key..<end).map { Key(range: $0, kind: .highEntropyToken) }
        }
    }

    /// The end of `${DOMAIN}`, `{{ host }}` or `<your-host>` in the place of a host: the rest of
    /// the address may be real all the same.
    private func endOfSlot(at index: Int) -> Int? {
        guard "${<".utf8.contains(bytes[index]) else { return nil }
        var end = index
        while end < bytes.count, "${<".utf8.contains(bytes[end]) { end += 1 }
        let start = end
        while end < bytes.count, end - start < 64,
            ASCIISet.dotted.contains(bytes[end]) || bytes[end] == 0x20
        {
            end += 1
        }
        guard end > start, end < bytes.count else { return nil }
        if end - 1 > index, start == index + 1, bytes[index] == UInt8(ascii: "$") { return end }
        guard "}>".utf8.contains(bytes[end]) else { return nil }
        while end < bytes.count, "}>".utf8.contains(bytes[end]) { end += 1 }
        return end
    }

    private static func ends(_ byte: UInt8) -> Bool {
        byte <= 0x20 || "\"'`<>\\,;|()[]{}$".utf8.contains(byte)
    }

    /// Whether `index` lies in an address, whose parts are judged by the address.
    func isWithin(_ index: Int) -> Bool {
        var start = index
        let limit = max(0, index - Self.longest)
        while start > limit, bytes[start - 1] > 0x20, !"\"'`<>".utf8.contains(bytes[start - 1]) {
            start -= 1
            if bytes[start] == UInt8(ascii: ":"), start + 2 < bytes.count,
                bytes[start + 1] == 0x2F, bytes[start + 2] == 0x2F
            {
                return true
            }
        }
        return false
    }

    /// The signature of a link, which opens it to everyone: `…&sign=<hex>`,
    /// `…&sig=sha256%3A<hex>`. Its name says so, whatever a digest looks like elsewhere.
    func signature(namedAt name: Int, end: Int) -> Range<Int>? {
        guard name > 0, "?&;-_".utf8.contains(bytes[name - 1]), isWithin(name) else { return nil }
        var start = end
        while start < bytes.count, start - end < 12, ASCIISet.alphanumeric.contains(bytes[start]) {
            start += 1
        }
        // The name of the algorithm in front of the digest.
        if start < bytes.count, bytes[start] == UInt8(ascii: ":") {
            start += 1
        } else if start + 2 < bytes.count, bytes[start..<(start + 3)].elementsEqual("%3A".utf8) {
            start += 3
        } else {
            start = end
        }
        var stop = start
        while stop < bytes.count, stop - start <= 128, ASCIISet.hex.contains(bytes[stop]) {
            stop += 1
        }
        if (32...128).contains(stop - start),
            stop == bytes.count || !ASCIISet.url.contains(bytes[stop]),
            SecretRandomness(bytes[start..<stop]).bits >= 80
        {
            return end..<stop
        }
        // Not only hex: the whole parameter, also where it starts with `-` or `_`.
        stop = end
        while stop < bytes.count, stop - end <= 1_024,
            ASCIISet.url.contains(bytes[stop]) || "%~+/=".utf8.contains(bytes[stop])
        {
            stop += 1
        }
        let randomness = SecretRandomness(bytes[end..<stop])
        guard stop - end >= 20, stop - end <= 1_024, randomness.bits >= 75,
            randomness.isMixedCase, randomness.digits > 0, randomness.longestRepeat < 6
        else { return nil }
        return end..<stop
    }

    /// The parameter that lets its holder in, such as the code of an invitation: `…?code=<random>`.
    func opener(namedAt name: Int, end: Int) -> Range<Int>? {
        guard name > 0, "?&#;".utf8.contains(bytes[name - 1]) else { return nil }
        guard let part = opener(at: end) ?? exchangeCode(namedAt: name, end: end), isWithin(name)
        else { return nil }
        return part
    }

    /// `…/callback?code=…&state=…`: what a login hands over to be exchanged for a token may be
    /// shorter, as the rest of the address says what it is.
    private func exchangeCode(namedAt name: Int, end: Int) -> Range<Int>? {
        var stop = end
        while stop < bytes.count, stop - end < 256, ASCIISet.url.contains(bytes[stop]) { stop += 1 }
        guard (12...255).contains(stop - end), bytes[name] | 0x20 == UInt8(ascii: "c") else {
            return nil
        }
        let randomness = SecretRandomness(bytes[end..<stop])
        guard
            randomness.digits > 2 && randomness.letters > 2 && randomness.digitChanges > 3
                || randomness.isMixedCase && randomness.bits >= 80,
            randomness.bits >= 40, randomness.longestRepeat < 5,
            !SecretCodeShape.isSequence(bytes[end..<stop])
        else { return nil }
        let path = bytes[max(0, name - 48)..<name]
        return bytes[stop...].starts(with: "&state=".utf8)
            || Self.exchanges.contains { word in
                path.indices.contains { path[$0...].starts(with: word) }
            } ? end..<stop : nil
    }

    private static let exchanges = list("callback oauth /cb? redirect state= /auth")

    /// The random word at `index`, if it is as long as something nobody may guess.
    private func opener(at index: Int) -> Range<Int>? {
        var stop = index
        while stop < bytes.count, stop - index <= 256, ASCIISet.url.contains(bytes[stop]) {
            stop += 1
        }
        let part = bytes[index..<stop]
        guard (20...256).contains(part.count),
            stop == bytes.count || Self.ends(bytes[stop]) || "/?#&.".utf8.contains(bytes[stop])
        else { return nil }
        let randomness = SecretRandomness(part)
        guard randomness.bits >= 70, randomness.digits > 1, randomness.letters > 1,
            randomness.longestRepeat < 6, !SecretCodeShape.isSequence(part)
        else { return nil }
        // Otherwise it is a title of several words and numbers.
        return randomness.isHex && part.count >= 32
            || randomness.isMixedCase || randomness.digitChanges > 4 && randomness.wordShare < 0.6
            ? index..<stop : nil
    }

    // MARK: - Forms

    private enum Form {
        case slack, webhook, keyInPath
        case version(Int)
        case opener
    }

    /// Services that only take webhooks, whatever the path looks like.
    private static let hookHosts = list(
        "webhook.office.com logic.azure.com hooks.zapier.com hook.integromat.com make.com "
            + "hooks.airtable.com webhook.site hc-ping.com pipedream.net maker.ifttt.com "
            + "connect.pabbly.com hooks.glip.com sctapi.ftqq.com events.hookdeck.com "
            + "hooks.stripe.com webhooks.workato.com hooks.chime.aws api.day.app")
    /// Services whose clients put the key of the account into the path.
    private static let keyHosts = list(
        "infura.io alchemyapi.io alchemy.com quiknode.pro ankr.com getblock.io chainstack.com "
            + "blastapi.io nodereal.io moralis-nodes.com chainnodes.org drpc.org tenderly.co "
            + "helius-rpc.com unifiedra.io blockpi.network exchangerate-api.com darksky.net "
            + "thunderforest.com pokt.network")
    private static let hookSegments = list(
        "hook hooks webhook webhooks webhookb2 incomingwebhook incoming-webhook incoming "
            + "trigger triggers ingest notify robot catch")
    /// The first part of a host that takes nothing but webhooks.
    private static let hookLabels = list("hook hooks webhook webhooks ingest")
    /// The part of a path whose next part lets everyone in who has it: `/invite/<random>`,
    /// `/reset-password/<random>`. A public thing is not addressed that way.
    private static let openers = Set(
        list(
            "share shared sharing invite invites invitation invitations join reset resets "
                + "reset-password reset_password password-reset password_reset resetpassword "
                + "recover recovery verify verify-email verify_email verification confirm "
                + "confirmation activate activation magic magic-link magiclink unsubscribe push "
                + "one-time-login passwordless feed feeds ical rss calendar bot ping access guest "
                + "private token tokens sub subscribe subscription"))

    private static func list(_ words: String) -> [[UInt8]] {
        words.split(separator: " ").map { Array($0.utf8) }
    }

    private func form(host: Range<Int>, path: Int) -> Form? {
        let name = bytes[host]
        if name.elementsEqual("hooks.slack.com".utf8)
            || name.elementsEqual("hooks.slack-gov.com".utf8)
        {
            return .slack
        }
        if let last = name.last {
            for service in Self.hookHosts
            where service.last == last && Self.ends(name, with: service) {
                return .webhook
            }
            for service in Self.keyHosts
            where service.last == last && Self.ends(name, with: service) {
                return .keyInPath
            }
        }
        let label = name.prefix { $0 != UInt8(ascii: ".") }
        if Self.hookLabels.contains(where: { label.elementsEqual($0) }), !holdsQuery(path) {
            return .webhook
        }
        if endsWithSecretOfID(path) { return .webhook }
        // `/api/webhooks/…`, `/hooks/…`, `/open-apis/bot/v2/hook/…`.
        var segment = path
        for _ in 0..<5 {
            var end = segment
            while end < bytes.count, end - segment < 40, ASCIISet.url.contains(bytes[end]) {
                end += 1
            }
            guard end < bytes.count, bytes[end] == UInt8(ascii: "/") else { return nil }
            let word = bytes[segment..<end]
            if word.count >= 4,
                "hwitnrc".utf8.contains(word[word.startIndex]),
                Self.hookSegments.contains(where: { word.elementsEqual($0) })
            {
                return .webhook
            }
            segment = end + 1
            if (3...15).contains(word.count),
                "sijrvcamupofbgt".utf8.contains(word[word.startIndex]),
                Self.openers.contains(Array(word))
            {
                if opener(at: segment) != nil { return .opener }
                continue
            }
            // `https://host/v2/<key>`: behind a version stands what is asked for, and a random
            // word that ends the address there is the account it is asked for.
            if (2...3).contains(word.count), word.first == UInt8(ascii: "v"),
                word.dropFirst().allSatisfy(ASCIISet.decimal.contains)
            {
                var last = segment
                while last < bytes.count, last - segment <= 128, ASCIISet.url.contains(bytes[last])
                {
                    last += 1
                }
                if last - segment >= 32 { return .version(segment) }
                // `/v1/client/subscribe/<key>`
                guard last < bytes.count, bytes[last] == UInt8(ascii: "/") else { return nil }
            }
        }
        return nil
    }

    /// `…/T01AB23CD/B45EF67GH/<random>`, `…/2041873/<ID>/<random>`: two IDs in a row and a
    /// random end are an account, a place in it and the secret that opens it. An ordinary address
    /// puts a word in front of each ID. A `private-<random>` part says itself what it is.
    private func endsWithSecretOfID(_ path: Int) -> Bool {
        var ids = 0
        var start = path
        for _ in 0..<10 {
            var end = start
            while end < bytes.count, end - start < 256,
                ASCIISet.dotted.contains(bytes[end])
                    || bytes[end] == UInt8(ascii: "%")
            {
                end += 1
            }
            guard end > start else { return false }
            let part = bytes[start..<end]
            if part.count >= 28, part.starts(with: "private-".utf8), holdsRandomPart(start..<end) {
                return true
            }
            guard end < bytes.count, bytes[end] == UInt8(ascii: "/") else {
                let randomness = SecretRandomness(part)
                return ids > 1 && part.count >= 20 && !randomness.isHex && randomness.bits >= 75
                    && randomness.digits > 0 && randomness.symbols < 4
                    && (randomness.isMixedCase || randomness.digitChanges > 5)
                    && (end == bytes.count || Self.ends(bytes[end]))
            }
            ids = Self.isID(part) ? ids + 1 : 0
            start = end + 1
        }
        return false
    }

    private static func isID(_ part: Slice<Bytes>) -> Bool {
        let digits = part.count(where: ASCIISet.decimal.contains)
        return digits == part.count && digits > 4
            || part.count >= 8 && part.allSatisfy(ASCIISet.upperAlphanumeric.contains)
    }

    private func versionedKey(_ range: Range<Int>) -> Range<Int>? {
        guard range.count >= 32, range.count <= 128,
            bytes[range].allSatisfy(ASCIISet.url.contains),
            let key = randomPart(range), key == range,
            SecretRandomness(bytes[range]).symbols < 4
        else { return nil }
        return key
    }

    /// Whether the address goes on with parameters; one of them holds the secret then.
    private func holdsQuery(_ path: Int) -> Bool {
        var end = path
        while end < bytes.count, end - path < Self.longest, !Self.ends(bytes[end]) {
            if bytes[end] == UInt8(ascii: "?") { return true }
            end += 1
        }
        return false
    }

    /// The host is `service` or lies below it.
    private static func ends(_ host: Slice<Bytes>, with service: [UInt8]) -> Bool {
        guard host.count >= service.count, host.suffix(service.count).elementsEqual(service) else {
            return false
        }
        return host.count == service.count
            || host[host.endIndex - service.count - 1] == UInt8(ascii: ".")
    }

    // MARK: - Parts

    private func holdsRandomPart(_ range: Range<Int>) -> Bool { randomPart(range) != nil }

    /// The first part of a path or query that nobody chose as a name.
    private func randomPart(_ range: Range<Int>) -> Range<Int>? {
        var start = range.lowerBound
        while start < range.upperBound {
            var end = start
            while end < range.upperBound, ASCIISet.url.contains(bytes[end]) { end += 1 }
            if end - start >= 16 {
                let randomness = SecretRandomness(bytes[start..<end])
                if randomness.bits >= 45, randomness.bitsPerCharacter >= 2.5,
                    randomness.digits > 0 || randomness.wordShare < 0.5,
                    randomness.longestRepeat < 6, randomness.letters > 0,
                    !SecretCodeShape.isSequence(bytes[start..<end])
                {
                    return start..<end
                }
            }
            start = end + 1
        }
        return nil
    }

    /// A token in the place of the user: `https://<token>@host`, `https://<token>:x-oauth-basic@`.
    private func user(_ range: Range<Int>, hostEnd: Int) -> Range<Int>? {
        let colon = bytes[range].firstIndex(of: UInt8(ascii: ":"))
        let name = range.lowerBound..<(colon ?? range.upperBound)
        if let colon {
            let password = bytes[(colon + 1)..<range.upperBound]
            guard
                password.isEmpty || password.elementsEqual("x-oauth-basic".utf8)
                    || password.elementsEqual("x".utf8)
            else { return nil }
        }
        // The key of a Sentry address, 32 hex digits, is part of every page that reports to it.
        guard name.count >= 20, bytes[name].allSatisfy(ASCIISet.url.contains) else {
            return nil
        }
        let randomness = SecretRandomness(bytes[name])
        guard randomness.bits >= 60, randomness.bitsPerCharacter >= 2.7, randomness.digits > 1,
            !(randomness.isHex && name.count == 32 && colon == nil && isProject(from: hostEnd))
        else { return nil }
        return name
    }

    /// Whether the path is only a number, as the one of a project in a Sentry address.
    private func isProject(from start: Int) -> Bool {
        guard start < bytes.count, bytes[start] == UInt8(ascii: "/") else { return false }
        let path = bytes[(start + 1)...].prefix { !Self.ends($0) }
        return !path.isEmpty && path.allSatisfy(ASCIISet.decimal.contains)
    }
}

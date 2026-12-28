import Foundation

/// Web addresses are full of random values that open nothing: click IDs, document IDs, playlists.
/// In an `http(s)` URL the place of a random value decides whether it counts.
extension SecretDetector {
    /// The name of a query parameter that points to the next page of a list: `page_token`,
    /// `nextPageToken`, `continuation_token`. Written for a case-insensitive expression.
    static let pageTokenNamePattern =
        #"(?:(?:(?:next|prev|previous)[_\-]?)?page|next|prev|previous|continuation|pagination)"#
        + #"[_\-]?token"#

    /// The parts of the URLs in a text where a random value is no credential: the path, and every
    /// parameter whose name does not speak of one. Positions are asked for in ascending order.
    struct OrdinaryURLParts {
        private let parts: [Range<String.Index>]
        private var next = 0

        init(in text: String) {
            parts = SecretDetector.ordinaryURLParts(in: text)
        }

        mutating func contains(_ position: String.Index) -> Bool {
            while next < parts.count, parts[next].upperBound <= position { next += 1 }
            return next < parts.count && parts[next].contains(position)
        }
    }

    private static let webScheme = try! NSRegularExpression(pattern: #"(?i)https?://"#)
    private static let pageTokenName = try! NSRegularExpression(
        pattern: "(?i)^" + pageTokenNamePattern + "$")

    /// Words of a parameter name that make its value a credential: `X-Amz-Signature`, `authKey`.
    private static let credentialWords: Set<String> = [
        "assertion", "auth", "authorization", "bearer", "code", "credential", "credentials", "hmac",
        "jwt", "key", "kennwort",
        "oauth", "otp", "pass", "passcode", "passphrase", "passwd", "password", "passwort", "pw",
        "pwd",
        "saml", "samlart", "samlrequest", "samlresponse", "sas", "secret", "session", "sessionid",
        "sid", "sig", "sign", "signature", "ticket",
        "token", "verifier",
    ]
    /// The same at the end of a name written as one word: `apikey`, `authtoken`.
    private static let credentialEndings = [
        "code", "key", "password", "secret", "sessid", "session", "sessionid", "signature", "token",
    ]

    /// Words of a path whose link acts for its owner: it resets a password, confirms an address or
    /// accepts an invitation.
    private static let credentialPathWords: Set<String> = [
        "activate", "activation", "confirm", "confirmation", "invitation", "invite", "magic",
        "password", "passwort", "reset", "token", "verification", "verify",
    ]

    /// Parameters of links that share a file. Like the ID in the path, they open what the sender
    /// chose to share, so such a link counts as ordinary.
    private static let sharingNames: Set<String> = ["resourcekey", "rlkey"]

    private static func ordinaryURLParts(in text: String) -> [Range<String.Index>] {
        var parts: [Range<String.Index>] = []
        var readUpTo = text.startIndex
        let whole = NSRange(text.startIndex..., in: text)
        for result in webScheme.matches(in: text, range: whole) {
            // A URL inside another one belongs to the parameter or path that holds it.
            guard let scheme = Range(result.range, in: text), scheme.lowerBound >= readUpTo
            else { continue }
            let url = scheme.upperBound..<endOfURL(from: scheme.upperBound, in: text)
            readUpTo = url.upperBound
            appendOrdinaryParts(of: text[url], to: &parts)
        }
        return parts
    }

    /// Where the URL ends in any text: at a blank, a quote, a tag or a backslash.
    private static func endOfURL(from start: String.Index, in text: String) -> String.Index {
        text.unicodeScalars[start...].firstIndex {
            $0.properties.isWhitespace || "\"'<>`\\".unicodeScalars.contains($0)
        } ?? text.endIndex
    }

    /// `rest` is a URL behind its `://`.
    private static func appendOrdinaryParts(
        of rest: Substring, to parts: inout [Range<String.Index>]
    ) {
        let queryStart = rest.firstIndex { $0 == "?" || $0 == "#" } ?? rest.endIndex
        let address = rest[..<queryStart]
        var end = endOfValue(address)
        if !holdsCredential(address: address), !mentionsCredential(address) {
            parts.append(address.startIndex..<end)
        }
        // Behind a separator the URL may be over, so only a named parameter still counts as one.
        var mayBeOver = end < queryStart
        var start = queryStart
        while start < rest.endIndex {
            let partStart = rest.index(after: start)
            let partEnd = rest[partStart...].firstIndex { "?&#".contains($0) } ?? rest.endIndex
            let part = rest[partStart..<partEnd]
            let value = value(of: part)
            end = endOfValue(value ?? part)
            if value != nil || !mayBeOver, !mentionsCredential(part) {
                parts.append(partStart..<end)
            }
            mayBeOver = mayBeOver || end < partEnd
            start = partEnd
        }
    }

    /// Where a path or a value ends for certain. A URL may hold these characters, but they also
    /// separate it from what follows, so a token behind one is judged on its own.
    private static func endOfValue(_ value: Substring) -> String.Index {
        value.firstIndex { ",;|()[]{}".contains($0) } ?? value.endIndex
    }

    /// The value of `name=value` in a query; nil without a proper name.
    private static func value(of part: Substring) -> Substring? {
        // `&amp;` is the `&` of a URL in markup.
        let part = part.hasPrefix("amp;") ? part.dropFirst(4) : part
        guard let equals = part.firstIndex(of: "="), equals > part.startIndex,
            part[..<equals].utf8.count <= 128,
            part[..<equals].allSatisfy({
                $0.isLetter || $0.isNumber || "_-.[]%$~:".contains($0)
            })
        else { return nil }
        return part[part.index(after: equals)...]
    }

    /// Whether a part of a URL speaks of a credential: in the name of a parameter, or in another
    /// URL, path or query it holds, percent-encoded or not, as in the links of redirects:
    /// `?url=https%3A%2F%2Fhost%2F%3Fsig%3D…`.
    private static func mentionsCredential(_ part: Substring) -> Bool {
        var decoded = part
        // A redirect of a redirect is encoded twice.
        for _ in 0..<3 where decoded.contains("%") {
            // What cannot be decoded cannot be cleared.
            guard let next = String(decoded).removingPercentEncoding else { return true }
            decoded = next[...]
        }
        return decoded.split(whereSeparator: { "?&#;,".contains($0) }).contains { piece in
            if piece.split(separator: "=").dropLast().contains(where: namesCredential) {
                return true
            }
            if let scheme = piece.range(of: "://") {
                return holdsCredential(address: piece[scheme.upperBound...])
            }
            return piece.contains("/") && holdsCredential(path: piece.split(separator: "/"))
        }
    }

    /// Whether host and path hold a user with a password, or a path that is the credential.
    private static func holdsCredential(address: Substring) -> Bool {
        let segments = address.split(separator: "/", omittingEmptySubsequences: false)
        guard let authority = segments.first else { return false }
        if authority.contains("@") { return true }
        // Anything but a port behind the `:` is the start of a password with a `/`.
        if let colon = authority.firstIndex(of: ":"),
            !authority[authority.index(after: colon)...].allSatisfy(\.isNumber)
        {
            return true
        }
        if authority.lowercased().hasPrefix("hooks.") { return true }
        return holdsCredential(path: Array(segments.dropFirst()))
    }

    /// Whether the path belongs to a webhook, to a Telegram bot or to a link that acts for its
    /// owner, such as one for resetting a password.
    private static func holdsCredential(path segments: [Substring]) -> Bool {
        segments.contains { segment in
            let start = segment.prefix(64)
            let lowered = start.lowercased()
            return lowered.hasPrefix("webhook") || lowered == "hook" || lowered == "hooks"
                || (lowered.hasPrefix("bot") && lowered.contains(":"))
                || words(of: start).contains(where: credentialPathWords.contains)
        }
    }

    private static func namesCredential(_ name: Substring) -> Bool {
        guard !name.isEmpty, !matches(pageTokenName, name) else {
            return false
        }
        let lowered = name.lowercased()
        guard !sharingNames.contains(lowered) else { return false }
        return credentialEndings.contains(where: lowered.hasSuffix)
            || words(of: name).contains(where: credentialWords.contains)
    }

    /// The words of a name in lower case: `X-Amz-Signature` and `xAmzSignature` have three.
    private static func words(of name: Substring) -> [String] {
        var words: [String] = []
        var word = ""
        var previous: Character?
        for character in name {
            let startsWord = character.isUppercase && previous?.isLowercase == true
            if startsWord || !(character.isLetter || character.isNumber) {
                if !word.isEmpty { words.append(word) }
                word = ""
            }
            if character.isLetter || character.isNumber { word += character.lowercased() }
            previous = character
        }
        if !word.isEmpty { words.append(word) }
        return words
    }
}

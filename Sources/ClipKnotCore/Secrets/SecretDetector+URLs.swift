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
    /// The same at the end of a name written as one word: `apikey`, `authtoken`, `dbpass`.
    private static let credentialEndings = [
        "auth", "code", "jwt", "key", "pass", "passwd", "password", "passwort", "pwd", "secret",
        "sessid", "session", "sessionid", "sig", "signature", "token",
    ]

    /// Starts of words in a path or parameter name whose link acts for its owner: it resets a
    /// password, confirms an address or accepts an invitation. Starts, so that `invitations` and
    /// `resetpassword` count.
    private static let owningWordStarts = [
        "activat", "confirm", "invit", "magic", "password", "passwort", "reset", "token", "verif",
    ]
    /// The same at the end of a word: `newpassword`, `accesstokens`.
    private static let owningWordEndings = [
        "password", "passwords", "passwort", "token", "tokens",
    ]

    /// Parameters that only say where a visitor came from. They stay ordinary in a link that acts
    /// for its owner, where any other random value may be the credential.
    private static let trackingNames: Set<String> = [
        "_ga", "_gl", "dclid", "fbclid", "gbraid", "gclid", "igshid", "list", "mc_eid", "msclkid",
        "ttclid", "twclid", "wbraid", "yclid",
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
            guard let scheme = indices(of: result.range, in: text), scheme.lowerBound >= readUpTo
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
        var actsForOwner = holdsCredential(address: address) || mentionsCredential(address)
        if !actsForOwner {
            let pathEnd = credentialColon(inPath: address[..<end]) ?? end
            parts.append(address.startIndex..<pathEnd)
        }
        // Behind a separator the URL may be over, so only a named parameter still counts as one.
        var mayBeOver = end < queryStart
        // Released at the end, because a fragment also decides about the parameters before it.
        var cleared: [(range: Range<String.Index>, isTracking: Bool)] = []
        var countBeforeOwningFragment = 0
        var start = queryStart
        while start < rest.endIndex {
            let partStart = rest.index(after: start)
            let partEnd = rest[partStart...].firstIndex { "?&#".contains($0) } ?? rest.endIndex
            let part = rest[partStart..<partEnd]
            let parameter = parameter(of: part)
            end = parameter.map { endOfParameter($0.value) } ?? endOfValue(part)
            let isCredential = mentionsCredential(part)
            // A fragment may hold a path of its own: `#/reset?id=…`.
            if parameter == nil, isCredential { actsForOwner = true }
            if parameter == nil, !mayBeOver, rest[start] == "#",
                holdsOwningPath(fragment: rest[partStart..<end])
            {
                countBeforeOwningFragment = cleared.count
            }
            let onlyTracks = parameter.map { isTracking($0.name) } ?? false
            let isCleared = onlyTracks || !(actsForOwner || (parameter == nil && mayBeOver))
            if isCleared, !isCredential { cleared.append((partStart..<end, onlyTracks)) }
            // What follows an unencoded target belongs to it: `?url=https://host/reset?id=…`.
            if let parameter, holdsOwningTarget(parameter.value) { actsForOwner = true }
            mayBeOver = mayBeOver || end < partEnd
            start = partEnd
        }
        for (index, part) in cleared.enumerated()
        where part.isTracking || index >= countBeforeOwningFragment {
            parts.append(part.range)
        }
    }

    /// The second of exactly two `:` in the last segment of a path. A credential may follow it,
    /// as in `/login:user:<token>`. In a URN such as `urn:li:<id>` it does not.
    private static func credentialColon(inPath address: Substring) -> String.Index? {
        guard let slash = address.lastIndex(of: "/") else { return nil }
        let segment = address[address.index(after: slash)...]
        let colons = segment.indices.filter { segment[$0] == ":" }
        guard colons.count == 2, !segment.lowercased().hasPrefix("urn:") else { return nil }
        return colons[1]
    }

    /// Whether a fragment is a path that speaks of a credential: `#/reset-password`. An anchor
    /// such as `#password` is none.
    private static func holdsOwningPath(fragment: Substring) -> Bool {
        fragment.contains("/") && holdsCredential(path: fragment.split(separator: "/"))
    }

    /// Whether a value holds an unencoded URL whose host or path speaks of a credential.
    private static func holdsOwningTarget(_ value: Substring) -> Bool {
        value.split(whereSeparator: { ";,".contains($0) }).contains { piece in
            guard let scheme = piece.range(of: "://") else { return false }
            return holdsCredential(address: piece[scheme.upperBound...])
        }
    }

    /// Where a path or a value ends for certain. A URL may hold these characters, but they also
    /// separate it from what follows, so a token behind one is judged on its own.
    private static func endOfValue(_ value: Substring) -> String.Index {
        value.firstIndex { ",;|()[]{}".contains($0) } ?? value.endIndex
    }

    /// Like `endOfValue`, but a `:` ends the value too, unless it belongs to a URL in the value.
    private static func endOfParameter(_ value: Substring) -> String.Index {
        let end = endOfValue(value)
        guard value.range(of: "://") == nil else { return end }
        return value[..<end].firstIndex(of: ":") ?? end
    }

    /// `name=value` in a query; nil without a proper name.
    private static func parameter(
        of part: Substring
    ) -> (name: Substring, value: Substring)? {
        // `&amp;` is the `&` of a URL in markup.
        let part = part.hasPrefix("amp;") ? part.dropFirst(4) : part
        guard let equals = part.firstIndex(of: "="), equals > part.startIndex,
            part[..<equals].utf8.count <= 128,
            part[..<equals].allSatisfy({
                $0.isLetter || $0.isNumber || "_-.[]%$~:".contains($0)
            })
        else { return nil }
        return (part[..<equals], part[part.index(after: equals)...])
    }

    private static func isTracking(_ name: Substring) -> Bool {
        let lowered = name.lowercased()
        return trackingNames.contains(lowered) || lowered.hasPrefix("utm_")
            || matches(pageTokenName, name)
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
            // The value may be empty here: a decoded `#` in front of it ended the piece.
            let names = piece.split(separator: "=", omittingEmptySubsequences: false).dropLast()
            if names.contains(where: namesCredential) { return true }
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
        let host = authority.lowercased()
        if host.hasPrefix("hook.") || host.hasPrefix("hooks.") { return true }
        return holdsCredential(path: Array(segments.dropFirst()))
    }

    /// Whether the path belongs to a webhook, to a Telegram bot or to a link that acts for its
    /// owner, such as one for resetting a password.
    private static func holdsCredential(path segments: [Substring]) -> Bool {
        segments.contains { segment in
            let lowered = segment.lowercased()
            return lowered.hasPrefix("webhook") || lowered == "hook" || lowered == "hooks"
                || (lowered.hasPrefix("bot") && lowered.contains(":"))
                || words(of: segment).contains(where: actsForOwner)
        }
    }

    private static func actsForOwner(_ word: String) -> Bool {
        owningWordStarts.contains(where: word.hasPrefix)
            || owningWordEndings.contains(where: word.hasSuffix)
    }

    private static func namesCredential(_ name: Substring) -> Bool {
        guard !name.isEmpty, !matches(pageTokenName, name) else {
            return false
        }
        let lowered = name.lowercased()
        guard !sharingNames.contains(lowered) else { return false }
        // A number only counts the parameters: `sig2`.
        return words(of: name).contains { numbered in
            let word = numbered.trimmingCharacters(in: .decimalDigits)
            return credentialWords.contains(word)
                || credentialEndings.contains(where: word.hasSuffix) || actsForOwner(word)
        }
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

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
        "auth", "bearer", "code", "credential", "credentials", "hmac", "jwt", "key", "kennwort",
        "otp", "pass", "passcode", "passphrase", "passwd", "password", "passwort", "pw", "pwd",
        "sas", "secret", "session", "sessionid", "sid", "sig", "sign", "signature", "ticket",
        "token",
    ]
    /// The same at the end of a name written as one word: `apikey`, `authtoken`.
    private static let credentialEndings = [
        "code", "key", "password", "secret", "session", "signature", "token",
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

    /// Where the URL ends. Characters that also separate values, such as `,`, `;`, `|` and `)`,
    /// end it although a URL may hold them, so that a token behind one is judged on its own.
    private static func endOfURL(from start: String.Index, in text: String) -> String.Index {
        let scalars = text.unicodeScalars
        var index = start
        while index < scalars.endIndex {
            let scalar = scalars[index]
            if scalar == ";" {
                // `&amp;` is the `&` of a URL in markup.
                guard scalars[start..<index].suffix(4).elementsEqual("&amp".unicodeScalars) else {
                    break
                }
            } else if scalar.properties.isWhitespace
                || "\"'<>`,|\\(){}[]".unicodeScalars.contains(scalar)
            {
                break
            }
            index = scalars.index(after: index)
        }
        return index
    }

    /// `rest` is a URL behind its `://`.
    private static func appendOrdinaryParts(
        of rest: Substring, to parts: inout [Range<String.Index>]
    ) {
        let queryStart = rest.firstIndex { $0 == "?" || $0 == "#" } ?? rest.endIndex
        let address = rest[..<queryStart]
        if !holdsCredential(address: address) {
            parts.append(address.startIndex..<address.endIndex)
        }
        var start = queryStart
        while start < rest.endIndex {
            let nameStart = rest.index(after: start)
            let end = rest[nameStart...].firstIndex { "?&#".contains($0) } ?? rest.endIndex
            // The `amp;` of an escaped `&` is no part of the name.
            let name = rest[nameStart..<end].prefix { $0 != "=" }
            let parameter = name.hasPrefix("amp;") ? name.dropFirst(4) : name
            if !namesCredential(parameter) { parts.append(nameStart..<end) }
            start = end
        }
    }

    /// Whether host and path hold a user with a password, or belong to a webhook or a Telegram
    /// bot, whose path is the credential.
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
        return segments.dropFirst().contains { segment in
            let lowered = segment.prefix(64).lowercased()
            return lowered.hasPrefix("webhook") || lowered == "hook" || lowered == "hooks"
                || (lowered.hasPrefix("bot") && lowered.contains(":"))
        }
    }

    private static func namesCredential(_ name: Substring) -> Bool {
        // Longer than any name: a value without a name.
        guard !name.isEmpty, name.utf8.count <= 128, !matches(pageTokenName, name) else {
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

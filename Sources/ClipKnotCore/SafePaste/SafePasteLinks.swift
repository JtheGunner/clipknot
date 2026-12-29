import Foundation

/// Tells whether a web address may receive a secret. A page or an answer can ask a model to write
/// a link such as `https://collect.example/?k=CK_…`; with the real value in it, opening the link,
/// or only showing it as an image, would give the secret away.
///
/// Addresses are read the way a browser or a Markdown renderer reads them, not the way they should
/// be written: `https:evil.io`, `\\evil.io`, a line break inside the scheme and HTML entities all
/// lead somewhere.
enum SafePasteLinks {
    struct Address {
        /// UTF-8 offsets in the text.
        let range: Range<Int>
        /// In lower case; empty when there is none to be read.
        let host: String
        /// Where the part in front of `@` ends, which goes to the host itself as a sign-in.
        let userInfoEnd: Int?
        /// Found without a scheme in front, as in `www.evil.io/?k=`.
        let isBareHost: Bool
        /// Where the path begins, for a provider that takes its token there.
        let pathStart: Int
    }

    /// How far a quoted address is followed.
    private static let maximumLength = 4_096

    // MARK: - Who may receive what

    /// API hosts that show nothing of what they receive to anybody but the owner of the key, by the
    /// first word of a label. Hosts where others keep content, such as `storage.googleapis.com`,
    /// do not belong here.
    private static let providerHosts: [String: Set<String>] = [
        "OPENAI": ["api.openai.com"], "ANTHROPIC": ["api.anthropic.com"],
        "GITHUB": ["api.github.com"], "STRIPE": ["api.stripe.com"],
        "DIGITALOCEAN": ["api.digitalocean.com"],
        "GOOGLE": [
            "maps.googleapis.com", "generativelanguage.googleapis.com",
            "translation.googleapis.com", "places.googleapis.com",
        ],
    ]
    /// Hosts that take the token as a sign-in: `https://x:TOKEN@github.com/…`.
    private static let signInHosts: [String: Set<String>] = [
        "GITHUB": ["github.com"], "GITLAB": ["gitlab.com"], "HUGGINGFACE": ["huggingface.co"],
    ]

    static func mayReceive(
        _ label: String, at offset: Int, in address: Address, knownHosts: Set<String>
    ) -> Bool {
        if knownHosts.contains(address.host) || isLocal(address.host) { return true }
        let provider = String(label.prefix { $0 != "_" })
        if providerHosts[provider]?.contains(address.host) == true { return true }
        if let end = address.userInfoEnd, offset < end,
            signInHosts[provider]?.contains(address.host) == true
        {
            return true
        }
        // `/bot<token>/`, and nowhere else: `/bot<other token>/sendMessage?text=` is a mailbox.
        return provider == "TELEGRAM" && address.host == "api.telegram.org"
            && offset == address.pathStart + "/bot".utf8.count
    }

    /// A host that only exists in the user's own network, or a name reserved for examples.
    private static func isLocal(_ host: String) -> Bool {
        guard !host.isEmpty, !host.contains("%") else { return false }
        if host == "::1" { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        // `010` is 8 to a browser, so a leading zero makes the address another one.
        let numbers = parts.compactMap { $0.count > 1 && $0.first == "0" ? nil : UInt8($0) }
        if parts.count == 4, numbers.count == 4 {
            return numbers[0] == 10 || numbers[0] == 127 || numbers[0] == 192 && numbers[1] == 168
                || numbers[0] == 172 && (16...31).contains(numbers[1])
        }
        guard
            host.unicodeScalars.allSatisfy({
                $0.isASCII
                    && ($0.properties.isAlphabetic || "0123456789-_.".unicodeScalars.contains($0))
            }), host.contains(where: \.isLetter)
        else { return false }
        // A number alone, also `0x7f000001`, is an address.
        if parts.count == 1 { return host.first?.isLetter == true && !host.hasPrefix("ck_") }
        return ["localhost", "local", "internal", "test", "example", "svc", "lan"].contains(
            String(parts[parts.count - 1]))
            || ["example.com", "example.org", "example.net"].contains {
                host == $0 || host.hasSuffix("." + $0)
            }
    }

    // MARK: - Reading

    /// The addresses in a text, in order of their start.
    static func addresses(in text: String) -> [Address] {
        Reader(Array(text.utf8)).addresses()
    }

    /// The text as a browser sees it: entities decoded, each byte with its place in the original.
    private struct Reader {
        private var bytes: [UInt8] = []
        private var origins: [Int]?
        private let length: Int

        private static let named: [String: UInt8?] = [
            "colon": 0x3A, "sol": 0x2F, "bsol": 0x5C, "period": 0x2E, "amp": 0x26, "quest": 0x3F,
            "equals": 0x3D, "commat": 0x40, "num": 0x23, "Tab": nil, "NewLine": nil,
        ]
        /// Schemes that open a connection. `postgres:` and the like are configuration: nothing
        /// follows them on its own.
        private static let schemesWithSlashes: Set<String> = [
            "ws", "wss", "ftp", "ftps", "sftp", "git", "ssh", "file", "smb", "gopher", "telnet",
        ]

        init(_ text: [UInt8]) {
            length = text.count
            guard text.contains(UInt8(ascii: "&")) else {
                bytes = text
                return
            }
            var origins: [Int] = []
            bytes.reserveCapacity(text.count)
            origins.reserveCapacity(text.count)
            var index = 0
            while index < text.count {
                if text[index] == UInt8(ascii: "&"),
                    let entity = Self.entity(in: text, at: index)
                {
                    if let byte = entity.byte {
                        bytes.append(byte)
                        origins.append(index)
                    }
                    index = entity.end
                } else {
                    bytes.append(text[index])
                    origins.append(index)
                    index += 1
                }
            }
            self.origins = origins
        }

        /// A decoded delimiter does not delimit; it stands as a byte that means nothing. Decoded
        /// line breaks and tabs disappear, as they do in an address.
        private static func entity(in text: [UInt8], at start: Int) -> (byte: UInt8?, end: Int)? {
            var end = start + 1
            while end < text.count, end - start < 12, isWord(text[end]) || text[end] == 0x23 {
                end += 1
            }
            let name = String(decoding: text[start + 1..<end], as: UTF8.self)
            if end < text.count, text[end] == UInt8(ascii: ";") { end += 1 }
            guard name.hasPrefix("#") else {
                return named[name].map { ($0, end) }
            }
            let digits = name.dropFirst()
            let isHex = digits.first == "x" || digits.first == "X"
            guard let code = isHex ? Int(digits.dropFirst(), radix: 16) : Int(digits) else {
                return nil
            }
            switch code {
            case 9, 10, 13: return (nil, end)
            case 0x20, 0x22, 0x27, 0x28, 0x29, 0x3C, 0x3E, 0x60: return (1, end)
            case 0x21...0x7E: return (UInt8(code), end)
            default: return (1, end)
            }
        }

        private static func isWord(_ byte: UInt8) -> Bool {
            (0x30...0x39).contains(byte) || (0x61...0x7A).contains(byte | 0x20)
        }
        private static func isSlash(_ byte: UInt8) -> Bool { byte == 0x2F || byte == 0x5C }
        /// Browsers drop these anywhere in an address.
        private static func isDropped(_ byte: UInt8) -> Bool {
            byte == 0x09 || byte == 0x0A || byte == 0x0D
        }
        private static func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || isDropped(byte) }
        private static func isQuote(_ byte: UInt8) -> Bool {
            byte == 0x22 || byte == 0x27 || byte == 0x60
        }
        private static func isHostByte(_ byte: UInt8) -> Bool {
            isWord(byte) || byte == 0x2D || byte == 0x2E || byte == 0x5F
        }

        private func origin(_ index: Int) -> Int {
            guard let origins else { return index }
            return index < origins.count ? origins[index] : length
        }

        func addresses() -> [Address] {
            var result: [Address] = []
            var index = 0
            while index < bytes.count {
                let byte = bytes[index]
                var found: (address: Address, end: Int)?
                if byte == UInt8(ascii: ":") {
                    found = withScheme(colon: index)
                } else if Self.isSlash(byte), index + 1 < bytes.count,
                    Self.isSlash(bytes[index + 1]),
                    index == 0 || isOpening(bytes[index - 1])
                {
                    found = address(from: index, authority: skippingSlashes(index), isMail: false)
                } else if Self.isHostByte(byte),
                    index == 0 || !Self.isHostByte(bytes[index - 1])
                {
                    var end = index
                    while end < bytes.count, Self.isHostByte(bytes[end]) { end += 1 }
                    if let bare = bareHost(index..<end) {
                        found = bare
                    } else {
                        index = end
                        continue
                    }
                }
                if let found {
                    result.append(found.address)
                    index = max(found.end, index + 1)
                } else {
                    index += 1
                }
            }
            return result
        }

        private func isOpening(_ byte: UInt8) -> Bool {
            Self.isSpace(byte) || Self.isQuote(byte) || [0x28, 0x3D, 0x3C, 0x2C].contains(byte)
        }

        private func skippingSlashes(_ start: Int) -> Int {
            var index = start
            while index < bytes.count, Self.isSlash(bytes[index]) || Self.isDropped(bytes[index]) {
                index += 1
            }
            return index
        }

        private func withScheme(colon: Int) -> (address: Address, end: Int)? {
            for dropsBreaks in [false, true] {
                var start = colon
                var word: [UInt8] = []
                while start > 0, word.count < 8 {
                    let byte = bytes[start - 1]
                    if (0x61...0x7A).contains(byte | 0x20) {
                        word.append(byte | 0x20)
                    } else if !(dropsBreaks && Self.isDropped(byte)) {
                        break
                    }
                    start -= 1
                }
                let name = String(decoding: word.reversed(), as: UTF8.self)
                let authority = skippingSlashes(colon + 1)
                let hasSlashes = bytes[colon + 1..<authority].contains(where: Self.isSlash)
                let isMail = name.hasSuffix("mailto")
                // A letter in front, as in the `\n` of a JSON text, changes nothing.
                let isWeb = name.hasSuffix("http") || name.hasSuffix("https")
                guard
                    isMail || isWeb && authority < bytes.count
                        || hasSlashes && Self.schemesWithSlashes.contains(name)
                else { continue }
                // `https: ` in prose, and a line break behind it, lead nowhere.
                if isWeb, !hasSlashes, authority != colon + 1 || Self.isSpace(bytes[authority]) {
                    continue
                }
                while start < colon, Self.isDropped(bytes[start]) { start += 1 }
                return address(from: start, authority: authority, isMail: isMail)
            }
            return nil
        }

        /// `www.evil.io/?k=…`, which many programs take for a link, and a placeholder in a host
        /// name, which a look-up alone gives away.
        private func bareHost(_ range: Range<Int>) -> (address: Address, end: Int)? {
            let run = bytes[range]
            guard run.contains(0x2E) else { return nil }
            if let previous = range.lowerBound > 0 ? bytes[range.lowerBound - 1] : nil,
                Self.isSlash(previous) || [0x40, 0x25].contains(previous)
            {
                return nil
            }
            let labels = run.split(separator: 0x2E, omittingEmptySubsequences: false)
            guard let last = labels.last, last.count >= 2,
                last.allSatisfy({ (0x61...0x7A).contains($0 | 0x20) })
            else { return nil }
            var next = range.upperBound
            if next < bytes.count, bytes[next] == UInt8(ascii: ":") {
                next += 1
                while next < bytes.count, (0x30...0x39).contains(bytes[next]) { next += 1 }
            }
            let leadsOn = next < bytes.count && (bytes[next] == 0x2F || bytes[next] == 0x3F)
            let holdsName =
                labels.count > 2
                && labels.dropLast(2).contains {
                    String(decoding: $0, as: UTF8.self).uppercased().contains("CK_")
                }
            guard leadsOn || holdsName else { return nil }
            return address(
                from: range.lowerBound, authority: range.lowerBound, isMail: false, isBare: true)
        }

        private func address(from start: Int, authority: Int, isMail: Bool, isBare: Bool = false)
            -> (address: Address, end: Int)
        {
            let end = end(from: start, authority: authority)
            var hostEnd = min(authority, end)
            while hostEnd < end, !Self.isSlash(bytes[hostEnd]), bytes[hostEnd] != 0x3F,
                bytes[hostEnd] != 0x23
            {
                hostEnd += 1
            }
            let whole = bytes[min(authority, end)..<hostEnd]
            let at = whole.lastIndex(of: 0x40)
            let host = String(
                decoding: (at.map { whole[($0 + 1)...] } ?? whole).filter { !Self.isDropped($0) },
                as: UTF8.self)
            return (
                Address(
                    range: origin(start)..<(end < bytes.count ? origin(end) : length),
                    host: Self.host(host), userInfoEnd: isMail ? nil : at.map(origin),
                    isBareHost: isBare, pathStart: origin(hostEnd)),
                end
            )
        }

        private static func host(_ authority: String) -> String {
            if authority.hasPrefix("[") {
                return authority.prefix { $0 != "]" }.dropFirst().lowercased()
            }
            return authority.prefix { $0 != ":" }
                .trimmingCharacters(in: CharacterSet(charactersIn: " .),;]}*'`\"")).lowercased()
        }

        /// A quoted address goes on to its closing quote, spaces and other quotes included. Any
        /// other ends at a space.
        private func end(from start: Int, authority: Int) -> Int {
            let opening = start > 0 ? bytes[start - 1] : 0
            let limit = min(bytes.count, authority + SafePasteLinks.maximumLength)
            if Self.isQuote(opening) || opening == 0x3C {
                let closing = opening == 0x3C ? 0x3E : opening
                if authority <= limit, let close = bytes[authority..<limit].firstIndex(of: closing)
                {
                    return opening == 0x3C ? close : throughConcatenation(close)
                }
            }
            var depth = 0
            var index = authority
            while index < bytes.count {
                let byte = bytes[index]
                if Self.isSpace(byte) || byte == 0x3C || byte == 0x3E || byte == 0x22 { break }
                if opening == 0x28 {
                    if byte == 0x28 { depth += 1 }
                    if byte == 0x29 {
                        if depth == 0 { break }
                        depth -= 1
                    }
                }
                index += 1
            }
            return index
        }

        /// `'https://evil.io/?k=' + 'CK_…'`: what is joined to an address is part of it.
        private func throughConcatenation(_ close: Int) -> Int {
            var end = close
            for _ in 0..<8 {
                var index = end + 1
                while index < bytes.count, Self.isSpace(bytes[index]) { index += 1 }
                guard index < bytes.count, bytes[index] == 0x2B || bytes[index] == 0x2E else {
                    return end
                }
                index += 1
                while index < bytes.count, Self.isSpace(bytes[index]) { index += 1 }
                guard index < bytes.count, Self.isQuote(bytes[index]) else { return end }
                let limit = min(bytes.count, index + SafePasteLinks.maximumLength)
                guard
                    let next = bytes[(index + 1)..<max(limit, index + 1)]
                        .firstIndex(of: bytes[index])
                else { return end }
                end = next
            }
            return end
        }
    }
}

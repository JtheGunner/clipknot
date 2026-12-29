import Foundation

/// Tells whether a web address may receive a secret. A page or an answer can ask a model to write
/// a link such as `https://collect.example/?k=CK_…`; with the real value in it, opening the link,
/// or only showing it as an image, would give the secret away.
enum SafePasteLinks {
    private static let address = try! NSRegularExpression(
        pattern: #"(?i)(?:\b(?:https?|wss?|ftp):|(?<=[("'=\s])|^)[\\/]{2,4}[^\s"'`<>]+"#,
        options: [.anchorsMatchLines])
    private static let hostName = try! NSRegularExpression(
        pattern: #"(?i)(?<![a-z0-9.\-])(?:[a-z0-9_](?:[a-z0-9_\-]{0,61}[a-z0-9])?\.){1,8}[a-z][a-z0-9\-]{1,62}(?![a-z0-9\-])"#)

    /// The API hosts of providers, by the first word of a label.
    private static let providerDomains: [String: [String]] = [
        "OPENAI": ["openai.com"], "ANTHROPIC": ["anthropic.com"],
        "GITHUB": ["github.com", "githubusercontent.com"], "GITLAB": ["gitlab.com"],
        "AWS": ["amazonaws.com"], "SLACK": ["slack.com"], "STRIPE": ["stripe.com"],
        "GOOGLE": ["googleapis.com"], "HUGGINGFACE": ["huggingface.co"],
        "DIGITALOCEAN": ["digitalocean.com"], "TELEGRAM": ["api.telegram.org"],
        "SHOPIFY": ["myshopify.com"],
    ]

    static func hosts(in text: String) -> [String] {
        hostName.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text).map { text[$0].lowercased() }
        }
    }

    /// The ranges of the web addresses in a text, each with its host in lower case.
    static func addresses(in text: String) -> [(range: Range<String.Index>, host: String)] {
        guard text.contains("//") || text.contains("\\") else { return [] }
        return address.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            guard let range = Range($0.range, in: text) else { return nil }
            return (range, host(of: text[range]))
        }
    }

    /// Browsers read `\` like `/`, and what stands in front of the last `@` is no host.
    private static func host(of address: Substring) -> String {
        let plain = address.replacingOccurrences(of: "\\", with: "/")
        guard let slashes = plain.range(of: "/+", options: .regularExpression) else { return "" }
        let authority = plain[slashes.upperBound...].prefix { !"/?#".contains($0) }
        var host = authority.split(separator: "@", omittingEmptySubsequences: false).last ?? ""
        if host.hasPrefix("[") { return host.prefix { $0 != "]" }.dropFirst().lowercased() }
        host = host.prefix { $0 != ":" }
        return host.trimmingCharacters(in: CharacterSet(charactersIn: ".),;]}*")).lowercased()
    }

    static func mayReceive(_ label: String, host: String, knownHosts: Set<String>) -> Bool {
        if knownHosts.contains(host) || isLocal(host) { return true }
        let provider = label.prefix { $0 != "_" }
        return providerDomains[String(provider)]?.contains {
            host == $0 || host.hasSuffix("." + $0)
        } ?? false
    }

    /// A host that only exists in the user's own network, or a name reserved for examples.
    private static func isLocal(_ host: String) -> Bool {
        guard !host.isEmpty, !host.contains("%") else { return false }
        if host == "::1" { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { UInt8($0) }
        if parts.count == 4, numbers.count == 4 {
            return numbers[0] == 10 || numbers[0] == 127 || numbers[0] == 192 && numbers[1] == 168
                || numbers[0] == 172 && (16...31).contains(numbers[1])
        }
        guard host.unicodeScalars.allSatisfy({
            $0.isASCII && ($0.properties.isAlphabetic || "0123456789-_.".unicodeScalars.contains($0))
        }), host.contains(where: \.isLetter) else { return false }
        // A number alone, also `0x7f000001`, is an address.
        if parts.count == 1 { return host.first?.isLetter == true && !host.hasPrefix("ck_") }
        return ["localhost", "local", "internal", "test", "example", "svc", "lan"].contains(
            String(parts[parts.count - 1]))
            || ["example.com", "example.org", "example.net"].contains {
                host == $0 || host.hasSuffix("." + $0)
            }
    }
}

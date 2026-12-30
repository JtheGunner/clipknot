import Foundation
import Testing

@testable import ClipKnotCore

/// Values are assembled at runtime so no secret-shaped literal sits in the repository.
private enum Random {
    static let alnum = "aB3dE5fG7hJ9kL1mN2pQ4rS6tU8vW0xYz"

    /// Deterministic pseudo-random characters (fixed-seed LCG), so failures are reproducible.
    static func chars(_ count: Int, seed: UInt32 = 2_463_534_242, alphabet: String = alnum)
        -> String
    {
        let characters = Array(alphabet)
        var state = seed
        return String(
            (0..<count).map { _ in
                state = state &* 1_664_525 &+ 1_013_904_223
                return characters[Int(state >> 16) % characters.count]
            })
    }

    static let id = chars(44)
    static let other = chars(40, seed: 99)
    static let hex = chars(64, seed: 7, alphabet: "0123456789abcdef")
    static let github = "gh" + "p_" + chars(36, seed: 5)
}

/// Shapes of links people copy every day, with made-up values.
private let ordinaryURLs = [
    "https://shop.example.com/p/123?gclid=\(Random.id)_D_BwE",
    "https://shop.example.com/p/123?utm_source=news&fbclid=IwAR\(Random.id)&page=2",
    "https://shop.example.com/p/123?msclkid=\(Random.id)#reviews",
    "https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=PL\(Random.chars(32))",
    "https://www.youtube.com/watch?v=dQw4w9WgXcQ&pp=\(Random.id)%3D%3D",
    "https://docs.google.com/document/d/\(Random.id)/edit",
    "https://docs.google.com/spreadsheets/d/\(Random.id)/edit?gid=0#gid=0",
    "https://drive.google.com/file/d/\(Random.id)/view?usp=sharing",
    "https://drive.google.com/open?id=\(Random.id)",
    "https://www.dropbox.com/scl/fi/\(Random.id)/plan.pdf?rlkey=\(Random.other)&dl=0",
    "https://drive.google.com/file/d/\(Random.id)/view?resourcekey=0-\(Random.other)",
    "https://www.google.com/search?q=swift&ei=\(Random.id)&ved=\(Random.other)",
    "https://www.figma.com/design/\(Random.id)/Board?node-id=1-2",
    "https://app.example.com/items?page_token=\(Random.chars(14))",
    "https://app.example.com/items?page_token=\(Random.id)&size=20",
    "https://app.example.com/items?size=20&nextPageToken=\(Random.id)",
    "https://app.example.com/items?continuation_token=\(Random.id)",
    "https://app.example.com:8443/items/\(Random.id)",
    "http://app.example.com/#/board/\(Random.id)",
    "HTTPS://app.example.com/items/\(Random.id)",
    "https://www.google.com/maps/@46.95,7.32,12z?entry=ttu&g_ep=\(Random.id)",
    "https://en.wikipedia.org/wiki/Mercury_(planet)?gclid=\(Random.id)",
    "https://shop.example.com/a?ids=1,2&gclid=\(Random.id)",
    "https://shop.example.com/a?filter[x]=1&page_token=\(Random.id)",
    "https://www.facebook.com/a/posts/1?__cft__[0]=\(Random.id)&__tn__=R",
    "https://shop.example.com/a;v=1|2?gclid=\(Random.id)",
    "https://app.example.com/a#\(Random.id)",
    "https://app.example.com/reset?gclid=\(Random.id)&utm_id=\(Random.other)",
    "https://app.example.com/tokens?page_token=\(Random.id)",
    "https://app.example.com/a?design=\(Random.id)",
    "https://app.example.com/a?author=\(Random.id)",
    "https://app.example.com/a?passenger=\(Random.id)",
    "https://app.example.com/a?active2=\(Random.id)",
    "https://example.com/r?url=https://example.org:8443/d/\(Random.id)",
    "https://app.example.com/a?t=12:30&gclid=\(Random.id)",
    "https://app.example.com/presets/\(Random.id)",
    "https://app.example.com/a?filter%5Bx%5D=\(Random.id)",
    "https://example.com/r?url=https%3A%2F%2Fexample.org%2Fa%3Fgclid%3D\(Random.id)",
    "https://example.com/r?url=https%3A%2F%2Fexample.org%2Fd%2F\(Random.id)%2Fedit",
    "https://example.com/r?ei=\(Random.id)&url=https://example.org/reset",
    "https://example.com/r?url=https://example.org/reset&gclid=\(Random.id)",
    "https://example.com/r?next=%2Freset&ei=\(Random.id)",
    "https://example.com/r?sig=1&id=\(Random.id)",
    "https://app.example.com/d/\(Random.id)#/tokens",
    "https://app.example.com/?id=\(Random.id)#password",
    "https://app.example.com/?gclid=\(Random.id)#/reset-password",
    "[Link](https://app.example.com/?id=\(Random.id))#/reset-password",
    "https://www.linkedin.com/in/urn:li:fsd_profile:\(Random.id)",
    "https://www.linkedin.com/in/urn:li:\(Random.id)",
    "https://app.example.com/login:\(Random.id)",
    "https://app.example.com/a:b:c#\(Random.id)",
]

/// A URL and the part of it that has to be reported.
private struct ProtectedURL: Sendable, CustomTestStringConvertible {
    let url: String
    let value: String

    init(_ prefix: String, _ value: String, _ suffix: String = "") {
        url = prefix + value + suffix
        self.value = value
    }

    var testDescription: String { url }
}

private let protectedURLs = [
    ProtectedURL("https://admin:", "Qx7" + "KpMmZw", "@example.com/path"),
    ProtectedURL(
        "https://admin:", Random.chars(20, seed: 3) + "/" + Random.chars(20, seed: 8),
        "@example.com/path"),
    ProtectedURL("https://example.com/files/", Random.github),
    ProtectedURL("https://example.com/list?id=", Random.github),
    ProtectedURL("https://example.com/list?page_token=", Random.github),
    ProtectedURL("https://example.com/reset?token=", Random.id),
    ProtectedURL("https://example.com/v1?api_key=", Random.id),
    ProtectedURL("https://example.com/v1?page_token=abcdefgh12&token=", Random.id),
    ProtectedURL("https://example.com/v1?page_token=abcdefgh12&amp;token=", Random.id),
    ProtectedURL("https://example.com/cb#access_token=", Random.id),
    ProtectedURL("https://example.com/#/reset?code=", Random.id),
    ProtectedURL(
        "https://hooks.slack" + ".com/services/T", "0ABCDEFG1/B0ABCDEFG1/" + Random.chars(24)),
    ProtectedURL(
        "https://b.s3.example.com/f.zip?X-Amz-Date=20261228T000000Z&X-Amz-Signature=", Random.hex),
    ProtectedURL("https://storage.example.com/f.zip?X-Goog-Signature=", Random.hex),
    ProtectedURL("https://a.blob.example.net/f?sv=2024-01-01&sig=", Random.id),
    ProtectedURL("https://example.com/v1?key=", Random.id),
    ProtectedURL("https://example.com/v1?subscription-key=", Random.id),
    ProtectedURL("https://example.com/v1?authKey=", Random.id),
    ProtectedURL("https://example.com/cb?state=1&code=", Random.id),
    ProtectedURL("https://meet.example.com/j/123?pwd=", Random.id),
    ProtectedURL("https://example.com/a?u=https://example.org/b?sig=", Random.id),
    ProtectedURL(
        "https://example.com/r?url=https%3A%2F%2Fb.example.org%2Ff%3FX-Amz-Signature%3D", Random.id
    ),
    ProtectedURL(
        "https://example.com/r?url=https%3A%2F%2Fexample.org%2F%3Fa%3D1%26token%3D", Random.id),
    ProtectedURL(
        "https://example.com/r?url=https%253A%252F%252Fexample.org%252F%253Fsig%253D", Random.id),
    ProtectedURL("https://example.com/r?state=token%3D", Random.id),
    ProtectedURL("https://example.com/r?url=https%3A%2F%2Fexample.org%2Fwebhook%2F", Random.id),
    ProtectedURL("https://example.com/r?url=https://example.org/webhook/", Random.id),
    ProtectedURL("https://example.com/r/https%3A%2F%2Fexample.org%2F%3Fsig%3D", Random.id),
    ProtectedURL("https://example.com/a?filter[x]=1&user[session]=", Random.id),
    ProtectedURL("https://example.com/a?ids=1,2&sig=", Random.id),
    ProtectedURL("https://example.com/a?PHPSESSID=", Random.id),
    ProtectedURL("https://example.com/a?JSESSIONID=", Random.id),
    ProtectedURL("https://example.com/a?SAMLResponse=", Random.id),
    ProtectedURL("https://example.com/a?client_assertion=", Random.id),
    ProtectedURL("https://example.com/a?code_verifier=", Random.id),
    ProtectedURL("https://example.com/a?user%5Bsession%5D=", Random.id),
    ProtectedURL(
        "https://example.com/r?url=https%3A%2F%2Fexample.org%2Fa%3Bjsessionid%3D", Random.id),
    ProtectedURL("https://example.com/password/reset/", Random.id),
    ProtectedURL("https://example.com/reset-password/", Random.id),
    ProtectedURL("https://example.com/users/verify/", Random.id),
    ProtectedURL("https://example.com/email/confirm/", Random.id),
    ProtectedURL("https://example.com/invite/", Random.id),
    ProtectedURL("https://example.com/magic-link/", Random.id),
    ProtectedURL("https://example.com/account/activate/", Random.id),
    ProtectedURL("https://example.com/v1/token/", Random.id),
    ProtectedURL("https://example.com/r?next=%2Fpassword-reset%2F", Random.id),
    ProtectedURL("https://example.com/r?url=https%3A%2F%2Fexample.org%2Finvitation%2F", Random.id),
    ProtectedURL("https://example.com/invitations/", Random.id),
    ProtectedURL("https://example.com/invites/", Random.id),
    ProtectedURL("https://example.com/users/confirmations/", Random.id),
    ProtectedURL("https://example.com/passwords/", Random.id),
    ProtectedURL("https://example.com/resetpassword/", Random.id),
    ProtectedURL("https://example.com/passwordreset/", Random.id),
    ProtectedURL("https://example.com/magiclink/", Random.id),
    ProtectedURL("https://example.com/verifyemail/", Random.id),
    ProtectedURL("https://example.com/tokens/", Random.id),
    ProtectedURL("https://example.com/resettoken/", Random.id),
    ProtectedURL("https://example.com/verify?id=", Random.id),
    ProtectedURL("https://example.com/reset-password?", Random.id),
    ProtectedURL("https://example.com/invite#", Random.id),
    ProtectedURL("https://example.com/#/reset?id=", Random.id),
    ProtectedURL("https://example.com/reset?gclid=1&id=", Random.id),
    ProtectedURL("https://example.com/a?sig=%23", Random.id),
    ProtectedURL("https://example.com/a?pwd=%3B", Random.id),
    ProtectedURL("https://example.com/a?key=%26", Random.id),
    ProtectedURL("https://example.com/login?user=me&dbpass=", Random.id),
    ProtectedURL("https://example.com/login?user=me&dbpwd=", Random.id),
    ProtectedURL("https://example.com/login?user=me&userpwd=", Random.id),
    ProtectedURL("https://example.com/login?user=me&sig2=", Random.id),
    ProtectedURL("https://example.com/login?user=me&apisig=", Random.id),
    ProtectedURL("https://example.com/join?invitation=", Random.id),
    ProtectedURL("https://example.com/join?invite=", Random.id),
    ProtectedURL("https://example.com/join?magic=", Random.id),
    ProtectedURL("https://example.com/join?verify=", Random.id),
    ProtectedURL("https://example.com/join?activation=", Random.id),
    ProtectedURL(
        "https://example.com/your-account-is-almost-ready-to-use-so-please-click-here-to-confirm?id=",
        Random.id),
    ProtectedURL("https://example.com/p?ref=1:", Random.id),
    ProtectedURL("https://discord.com/api/webhooks/112233445566778899/", Random.id),
    ProtectedURL("https://flows.example.com/webhook/", Random.id),
    ProtectedURL("https://hooks.example.com/catch/", Random.id),
    ProtectedURL("https://api.telegram.org/bot123456789:", Random.id, "/getMe"),
    ProtectedURL("https://example.com/r?url=https://example.org/reset?id=", Random.id),
    ProtectedURL("https://example.com/r?url=https://example.org/reset?a=1&id=", Random.id),
    ProtectedURL("https://example.com/r?url=https://hook.example.org/a?id=", Random.id),
    ProtectedURL("https://example.com/?id=", Random.id, "#/reset-password"),
    ProtectedURL("https://example.com/?id=", Random.id, "&gclid=1#/reset-password?a=1"),
    ProtectedURL("https://hook.eu1.make.com/", Random.id),
    ProtectedURL("https://example.com/login:user:", Random.id),
]

/// The places a URL is copied from.
private let surroundings: [@Sendable (String) -> String] = [
    { $0 },
    { "Siehe \($0) und melde dich." },
    { "Erste Zeile\n\($0)\nletzte Zeile" },
    { "\"\($0)\"" },
    { "[Link](\($0))" },
    { "<a href=\"\($0)\">Link</a>" },
    { "{\"url\": \"\($0)\"}" },
    { "curl '\($0)'" },
]

@Suite struct SecretDetectorURLTests {
    private let detector = SecretDetector()

    @Test(arguments: ordinaryURLs)
    func ordinaryURLIsNoSecret(_ url: String) {
        for surround in surroundings {
            let text = surround(url)
            #expect(detector.detect(in: text).map { String(text[$0.range]) } == [], "\(text)")
        }
    }

    @Test(arguments: protectedURLs)
    fileprivate func credentialInURLIsReported(_ form: ProtectedURL) {
        for surround in surroundings {
            let text = surround(form.url)
            let wanted = text.range(of: form.value)!
            #expect(
                detector.detect(in: text).contains { $0.range.overlaps(wanted) }, "\(text)")
        }
    }

    /// Not in a Markdown link: a short value in front of a bare `)` reads as code.
    @Test func shortPasswordInAQueryIsReported() {
        let url = "https://example.com/login?user=me&password=" + "Qx7" + "KpMmZw"
        #expect(detector.detect(in: url).map(\.kind) == [.keyValueSecret])
        #expect(detector.detect(in: "Siehe \(url) dort").map(\.kind) == [.keyValueSecret])
    }

    @Test func escapedAmpersandSeparatesParameters() {
        let ordinary = "<a href=\"https://example.com/?a=1&amp;gclid=\(Random.id)&amp;b=2\">x</a>"
        #expect(!detector.containsSecret(in: ordinary))
        let signed = "<a href=\"https://example.com/?a=1&amp;sig=\(Random.id)\">x</a>"
        #expect(detector.containsSecret(in: signed))
    }

    /// Only the URL is judged by its parts; a token next to it is judged as before.
    @Test(arguments: [
        "https://example.com/p \(Random.id)",
        "https://example.com/p\n\(Random.id)",
        "https://example.com/p,\(Random.id)",
        "https://example.com/p|\(Random.id)",
        "https://example.com/p?a=1,\(Random.id)",
        "https://example.com/p?a=1;AccountKey=\(Random.id)",
        "https://example.com/p;AccountKey=ab#\(Random.id)",
        "https://example.com/p|x#\(Random.id)",
        "[Link](https://example.com/p)#\(Random.id)",
        "[Link](https://example.com/p?a)\(Random.id)",
        "[Link](https://example.com/p?a=1)\(Random.id)",
        "Endpoint=https://db.example.com:443/;AccountKey=\(Random.id)",
        "[Link](https://example.com/p)\(Random.id)",
        "\(Random.id) https://example.com/p",
        "ftp://example.com/\(Random.id.prefix(3))?x=\(Random.id)",
    ])
    func tokenNextToURLIsReported(_ text: String) {
        #expect(detector.detect(in: text).map(\.kind) == [.highEntropyToken])
    }

    @Test func pageTokenOutsideAQueryIsReported() {
        #expect(detector.containsSecret(in: "page_token=\(Random.chars(14))"))
        #expect(detector.containsSecret(in: "\"page_token\": \"\(Random.chars(14))\""))
    }

    @Test(arguments: [
        "https://example.com/\(Random.id)?id=\(Random.id) ",
        "https://example.com/?",
        "&id=\(Random.id)",
        "&amp;id=\(Random.id)",
        "/\(Random.id)",
        "%253Fid%253D\(Random.id)",
        "[0]",
        "https://",
        "&url=https://example.org/reset?id=\(Random.id)",
        "&gclid=\(Random.id)#/reset",
        "/a:b:\(Random.id)",
    ])
    func scanStaysLinear(_ unit: String) {
        let text = SizedText(
            .once("https://example.com/?a=1"), .many(unit, 160_000 / unit.count))
        WorkMeter.expectLinearGrowth(
            from: text.text(halves: 1), to: text.text(),
            atMost: WorkCount(
                regions: 55_000_000, regexCharacters: 1_000, regexBacktracking: 100,
                allocatedBytes: 37_000_000)
        ) { _ = detector.detect(in: $0) }
    }

    /// The link of a VPN subscription and a token in the place of the user.
    /// `found` is what the detection reports: the whole link where its path opens something, and
    /// only the token where it stands in the place of the user.
    private static let keyAddresses: [(template: String, value: String, found: [String])] = [
        (
            "https://vpn.example.ch/sub/%", "hR8tK2vQ9m" + "Xz4LpW7bNcF3sD6g",
            ["https://vpn.example.ch/sub/%"]
        ),
        (
            "https://vpn.example.ch/api/v1/client/subscribe/%",
            "9acf34ff1e738bcd" + "6d5daf102a8cfcb8",
            ["https://vpn.example.ch/api/v1/client/subscribe/%"]
        ),
        (
            "https://%:x-oauth-basic@git.example.ch/a/b.git",
            "9acf34ff1e738bcd" + "6d5daf102a8cfcb8", ["%", "x-oauth-basic"]
        ),
        (
            "https://vpn.example.ch/subscription/%", "hR8tK2vQ9m" + "Xz4LpW7bNcF3sD6g",
            ["https://vpn.example.ch/subscription/%"]
        ),
        ("https://%@git.example.ch/a/b.git", "9acf34ff1e738bcd" + "6d5daf102a8cfcb8", ["%"]),
    ]

    @Test(arguments: keyAddresses)
    func findsTheKeyOfAnAddress(template: String, value: String, found: [String]) {
        let url = template.replacingOccurrences(of: "%", with: value)
        let expected = found.map { $0.replacingOccurrences(of: "%", with: value) }
        for text in [url, url + "\n", "Siehe " + url, "Siehe " + url + "\n"] {
            #expect(detector.detect(in: text).map { String(text[$0.range]) } == expected, "\(text)")
        }
    }

    @Test(arguments: [
        "https://9acf34ff1e738bcd6d5daf102a8cfcb8@o12.ingest.example.ch/34",
        "https://example.ch/sub/getting-started-2024", "https://example.ch/subscribe/newsletter",
        "https://vpn.example.ch/sub/<token>", "https://[REDACTED]@git.example.ch/a/b.git",
        "https://vpn.example.ch/sub/REDACTED_1a2b3c",
        "https://vpn.example.ch/subscription/<token>",
        "https://example.ch/subscription/premium-2024",
        "https://vpn.example.ch/api/v1/client/subscribe/[REDACTED]",
        "https://<token>:x-oauth-basic@git.example.ch/a/b.git",
    ])
    func whatLooksLikeSuchAnAddressHoldsNoKey(url: String) {
        for text in [url, url + "\n"] {
            #expect(detector.detect(in: text).map { String(text[$0.range]) } == [], "\(text)")
        }
    }
}

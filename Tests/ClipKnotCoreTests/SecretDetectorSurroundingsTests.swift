import Testing

@testable import ClipKnotCore

/// Values are assembled at runtime so no secret-shaped literal sits in the repository.
private func random(_ count: Int, seed: UInt32 = 77, from alphabet: String = alnum) -> String {
    let characters = Array(alphabet)
    var state = seed
    return String(
        (0..<count).map { _ in
            state = state &* 1_664_525 &+ 1_013_904_223
            return characters[Int(state >> 16) % characters.count]
        })
}

private let alnum = "aB3dE5fG7hJ9kL1mN2pQ4rS6tU8vW0xYz"
private let hex = "0123456789abcdef"

private let code = [
    "let kind = Token::LeftBrace2;",
    "tokens = %w[tLBRACE2 tLPAREN2]",
    "return tokens&.shift",
    "$this->accessToken = $accessToken2;",
    "headers: Bearer $accessToken",
    "token := &hook.Hook[*Model]{}",
    "Secrets: []string{\"abc1\"}",
    "token: Optional[Union['Token2', None]]",
    "this.#link = {token: this.#link.token};",
    "const secret = config.client_secret!;",
    "credential_source = Ec2InstanceMetadata",
    "token: \"keyword.tag-$1\"",
    "client_secret = info$client_secret,",
    "const token = /^[a-z]+[0-9]{2}$/i",
    "password = MYSQL_PASSWORD_2;",
    "https://example.com/cb?token=foo&code=bar&scope=baz",
    "postgres://db:db@localhost/app",
    "mysql://mysqluser:mysqlpassword@localhost:3306/app",
    "postgres://${USER:-app}:${PASSWORD:-secret}@localhost/app",
    "SecretId: \"arn:aws:secretsmanager:eu-west-1:123456789012:secret:App-a1b2c3\"",
    "implementation 'com.auth0:java-jwt:4.6.2'",
    "\"password\": \"Невалиден\"",
]

private let copiedAlone = [
    "sha512-" + random(86) + "==",
    "sha256-" + random(43) + "=",
    "h1:" + random(43) + "=",
    "//example.com/team/project/commit/" + random(40, from: hex),
    "0x" + random(16, from: hex),
    "0x" + random(40, from: hex),
    "FK_" + random(16, from: "0123456789ABCDEF"),
    "iVBORw0KGgo" + random(90),
    "MIIBIjANBgkqhki" + random(200),
]

@Suite struct SecretDetectorSurroundingsTests {
    private let detector = SecretDetector()

    @Test(arguments: code)
    func codeThatNamesACredentialIsNoFinding(_ text: String) {
        #expect(detector.detect(in: text).isEmpty)
    }

    @Test(arguments: copiedAlone)
    func aFormThatSaysWhatItIsNeedsNoWarning(_ text: String) {
        #expect(detector.detect(in: text).isEmpty)
    }

    // Typed on its own: inside `@Test` the compiler of Xcode 27.3 gives up on the expression.
    private static let loneTokens: [String] = [
        random(40), random(43) + "=", "0x" + random(64, from: hex),
        "sdk-" + random(8, seed: 5, from: hex) + "-" + random(4, seed: 6, from: hex)
            + "-4" + random(3, seed: 7, from: hex) + "-a" + random(3, seed: 8, from: hex)
            + "-" + random(12, seed: 9, from: hex),
    ]

    @Test(arguments: loneTokens)
    func aTokenCopiedAloneStaysAFinding(_ text: String) {
        #expect(detector.containsSecret(in: text))
    }

    @Test(arguments: [
        "password: {Summer" + "2024}!", "password: Hallo." + "Welt!", "password=$ecr" + "et123!",
        "postgres://app:Qx7" + "KpMmZw@localhost/app",
    ])
    func aPasswordThatLooksLikeCodeStaysAFinding(_ text: String) {
        #expect(detector.containsSecret(in: text))
    }

    /// The alphabet of an encoder in another order holds every character once, but so does a key.
    @Test func onlyAnAlphabetIsNoKeyForItsDifferentCharacters() {
        let key = "Zq8vN2mXk4Lp9RtW" + "b7YcD3fGh6JsA1eU"
        #expect(detector.detect(in: key).count == 1)
        #expect(detector.detect(in: "<!-- " + key + " -->").count == 1)
        #expect(detector.detect(in: "ybndrfg8ejkmcpqx" + "ot1uwisza345h769").isEmpty)
        let long = "ZYXABCDEFGHIJKLMNOPQRSTUVW" + "zyxabcdefghijklmnopqrstuvw" + "0192837465-_"
        #expect(detector.detect(in: long).isEmpty)
    }

    @Test func linesOfAnEncodedFileAreNoFindings() {
        let lines = (1...12).map { "    '" + random(76, seed: UInt32($0)) + "' +" }
        #expect(detector.detect(in: lines.joined(separator: "\n")).isEmpty)
    }

    /// The part of a long line that is searched may end within a key; that crashed for long ones.
    @Test(arguments: 1_900...1_930)
    func aKeyAcrossTheEndOfARegionIsFoundWhole(length: Int) {
        let header = "eyJ" + "hbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9"
        let key = header + ".eyJ" + random(length) + "." + random(86)
        let text = "Token=" + key + "\n"
        #expect(detector.detect(in: text).map { String(text[$0.range]) } == [key])
    }
}

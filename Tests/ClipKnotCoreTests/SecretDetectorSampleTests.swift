import Testing

@testable import ClipKnotCore

/// Values are assembled at runtime so no secret-shaped literal sits in the repository.
private func random(_ count: Int, seed: UInt32 = 77) -> String {
    let characters = Array("aB3dE5fG7hJ9kL1mN2pQ4rS6tU8vW0xYz")
    var state = seed
    return String(
        (0..<count).map { _ in
            state = state &* 1_664_525 &+ 1_013_904_223
            return characters[Int(state >> 16) % characters.count]
        })
}

/// The file of a library, long enough to be judged as one.
private func source(with line: String) -> String {
    let function = """
        func parse(_ input: String) -> Bool {
            let parts = input.split(separator: ",")
            if parts.isEmpty { return false }
            return check(parts)
        }


        """
    return String(repeating: function, count: 8) + line + "\n\n"
        + String(repeating: function, count: 8)
}

/// Lines of a test or a manual that show a value somebody made up.
private let samples = [
    "let password = \"welcome" + "123\"",
    "client(password: \"mySecret" + "Pass1\")",
    "login(user, password: \"S3cr3t" + "P4ssw0rd\")",
    "secret: \"" + "abcdefgh12345678" + "\"",
    "\"secret\": \"000102030405" + "060708090a0b0c0d0e0f\"",
    "let id = \"AKIA" + "IOSFODNN7EXAMPLE\"",
    "Authorization: Basic " + "dGVzdDp0ZXN0",
    "secret: \"bXkgc2Vj" + "cmV0\"",
    "password: \"T0pS3" + "cr3t\"",
    "\"hashed_password\": \"$2a$10$" + random(53) + "\"",
]

/// The same in a text of any length.
private let references = [
    "secretName: grafana-config",
    "\"api_key_uid\": \"" + "6d15f0c2-83be-4a97-" + "b0c4-27ea9f3158d6\"",
    "'encryption.A256GCM', A256GCM::class",
    "\"$ref\": \"#/components/schemas/io.k8s.api.core.v1.SecretKeySelector\"",
    "  db-password:",
    "var tokenUrl: URLConvertible? = nil",
    "keyid:DF:D3:E9:CF:56:24:11:96:F9:A8:D8:E9:28:55:A2:C6:2E:18",
    "token = %OAuth2.AccessToken{",
    "src=\"/packs/application-e55f2aae30c07fb6d82a.chunk.js\"",
    "state->usedKeyStream = 64*in_batch;",
    "'jwt_bearer' => 'OAuth2\\Storage\\JWTBearerInterface',",
    "token: eyJ" + "hbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9...",
]

@Suite struct SecretDetectorSampleTests {
    private let detector = SecretDetector()

    @Test(arguments: samples)
    func madeUpValueInAFileOfCodeIsNoFinding(_ line: String) {
        #expect(detector.detect(in: source(with: line)).isEmpty)
    }

    @Test(arguments: references)
    func referenceIsNoFinding(_ text: String) {
        #expect(detector.detect(in: text).isEmpty)
    }

    /// The code around a value never hides one that nobody could make up.
    @Test func randomValueInAFileOfCodeStaysAFinding() {
        for seed: UInt32 in 1...20 {
            let value = random(24, seed: seed)
            let text = source(with: "let password = \"\(value)\"")
            #expect(detector.detect(in: text).map { String(text[$0.range]) } == [value])
        }
    }

    /// People use such passwords, so the snippet that holds one is no example.
    @Test func weakPasswordOutsideOfAFileStaysAFinding() {
        for value in ["welcome" + "123", "mySecret" + "Pass1", "Sommer" + "2024!"] {
            #expect(!detector.detect(in: "password: \(value)").isEmpty)
            #expect(!detector.detect(in: "DB_HOST=db\nDB_PASSWORD=\(value)\n").isEmpty)
        }
    }

    @Test func loginInATableStaysAFindingNextToCode() {
        let text = source(with: "| Password | Kasse~" + "Falcon~669 |")
        #expect(!detector.detect(in: text).isEmpty)
    }
}

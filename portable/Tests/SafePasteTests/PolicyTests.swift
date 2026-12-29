import Foundation
import Testing

@testable import ClipKnotCore

@Suite struct SafePastePolicyTests {
    private func policy(_ json: String) throws -> SafePastePolicy {
        try SafePastePolicy.read(Data(json.utf8)).policy
    }

    private func problem(_ json: String) -> String? {
        do {
            _ = try SafePastePolicy.read(Data(json.utf8))
            return nil
        } catch {
            return (error as? SafePastePolicyError)?.message
        }
    }

    private func found(_ pattern: String, in text: String, work: Int? = nil) throws -> [String] {
        let own = SafePastePolicy.OwnPattern(label: "X", pattern: try .init(pattern))
        return SafePastePolicyPattern.findings(of: [own], in: text, work: work)
            .map { String(text[$0.range]) }
    }

    // MARK: - The file

    @Test func readsTheExampleOfTheDocumentation() throws {
        let page = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../docs/safe-paste-teams.md")
        let text = try String(contentsOf: page, encoding: .utf8)
        let start = try #require(text.range(of: "```json\n"))
        let end = try #require(text.range(of: "```", range: start.upperBound..<text.endIndex))
        let (policy, warnings) = try SafePastePolicy.read(
            Data(text[start.upperBound..<end.lowerBound].utf8))
        #expect(warnings.isEmpty)
        #expect(policy.locked)
        #expect(!policy.patterns.isEmpty)
        let again = try SafePastePolicy.read(Data(policy.canonicalText.utf8)).policy
        #expect(again == policy)
        #expect(again.identifier == policy.identifier)
    }

    @Test func reportsUnknownFieldsInsteadOfIgnoringThem() throws {
        let json = #"{"version":1,"lockd":true,"comment":"x","audit":{"enable":true}}"#
        #expect(
            try SafePastePolicy.read(Data(json.utf8)).warnings
                == ["audit.enable: unknown field", "lockd: unknown field"])
    }

    @Test(arguments: [
        ("", "not valid JSON"), ("[]", "must be an object"), ("{}", "version"),
        (#"{"version":2}"#, "version"), (#"{"version":1,"locked":"yes"}"#, "locked"),
        (#"{"version":1,"targets":{"browser":{}}}"#, "targets.browser"),
        (#"{"version":1,"targets":{"editor":{"paste":"ask"}}}"#, "targets.editor.paste"),
        (#"{"version":1,"original":"maybe"}"#, "original"),
        (#"{"version":1,"vaultLifetimeHours":0}"#, "vaultLifetimeHours"),
        (#"{"version":1,"exempt":[{"host":"https://a.com"}]}"#, "exempt[0].host"),
        (#"{"version":1,"exempt":[{"host":"com"}]}"#, "exempt[0].host"),
        (#"{"version":1,"exempt":[{}]}"#, "exempt[0]"),
        (#"{"version":1,"extraTargets":[{"host":"a.com"}]}"#, "extraTargets[0].class"),
        (#"{"version":1,"allowedValues":["secret"]}"#, "allowedValues[0]"),
        (#"{"version":1,"patterns":[{"label":"a b","pattern":"abcd"}]}"#, "patterns[0].label"),
        (#"{"version":1,"patterns":[{"label":"A","pattern":"(a"}]}"#, "patterns[0].pattern"),
        (#"{"version":1,"revision":"a b"}"#, "revision"),
    ])
    func refusesABrokenFile(_ json: String, _ field: String) {
        #expect(problem(json)?.contains(field) == true, "\(problem(json) ?? "accepted")")
    }

    @Test func errorsDoNotQuoteTheContent() {
        let message = problem(#"{"version":1,"allowedValues":["hunter2hunter2"]}"#)
        #expect(message?.contains("hunter2") == false)
    }

    // MARK: - Decisions

    @Test func decidesAsTheTableOfTheDocumentationSays() {
        let policy = SafePastePolicy()
        for (target, paste, answer) in [
            (SafePasteTargetClass.aiChat, SafePastePolicy.Action.protect, .protect),
            (.terminal, .protect, .allow), (.editor, .protect, .allow), (.login, .allow, .allow),
            (.other, .allow, .allow),
        ] as [(SafePasteTargetClass, SafePastePolicy.Action, SafePastePolicy.Action)] {
            #expect(policy.behaviour(of: target) == (paste, answer))
        }
    }

    @Test func appliesExtraAndExemptPlaces() throws {
        let policy = try policy(
            """
            {"version":1,
             "extraTargets":[{"host":"tools.acme.com","class":"ai-chat","tool":"Acme"},
              {"host":"localhost:8080","class":"ai-chat"},{"app":"com.acme.IDE","class":"editor"},
              {"process":"acme-agent","class":"ai-chat"},{"host":"chat.acme.com","class":"other"}],
             "exempt":[{"host":"*.safe.acme.com"},{"app":"Exempt.exe"}]}
            """)
        func decide(_ target: SafePasteTarget) -> SafePastePolicy.Decision {
            policy.decision(for: target)
        }
        #expect(decide(.init(url: "https://eu.tools.acme.com/x")).target.tool == "Acme")
        #expect(decide(.init(url: "http://localhost:8080/")).paste == .protect)
        #expect(decide(.init(url: "http://localhost:3000/")).paste == .allow)
        #expect(decide(.init(url: "https://chat.acme.com/")).paste == .allow)
        #expect(decide(.init(app: "com.acme.ide")).pasteAnswer == .allow)
        #expect(decide(.init(app: "com.acme.ide", processes: ["claude"])).pasteAnswer == .protect)
        #expect(
            decide(.init(app: "com.apple.Terminal", processes: ["/x/acme-agent -v"])).target
                .targetClass == .aiChat)
        #expect(decide(.init(url: "https://ai.safe.acme.com/")).paste == .allow)
        #expect(decide(.init(url: "https://ai.safe.acme.com.evil.io/")).paste == .protect)
        #expect(decide(.init(app: "exempt.exe", processes: ["claude"])).paste == .allow)
    }

    @Test func protectsAnswersInAIEditorsUnlessThePolicyDecides() throws {
        let cursor = SafePasteTarget(app: "Cursor.exe")
        func answer(_ json: String, user: String? = nil) throws -> SafePastePolicy.Action {
            var result = try policy(json)
            if let user { result = result.merged(with: try policy(user)) }
            #expect(result.decision(for: cursor).target.targetClass == .editor)
            #expect(result.decision(for: cursor).paste == .protect)
            return result.decision(for: cursor).pasteAnswer
        }
        let open = #"{"version":1,"targets":{"editor":{"pasteAnswer":"allow"}}}"#
        let paste = #"{"version":1,"targets":{"editor":{"paste":"protect"}}}"#
        let locked = #"{"version":1,"locked":true}"#
        #expect(try answer(#"{"version":1}"#) == .protect)
        #expect(try answer(paste) == .protect)
        #expect(try answer(open) == .allow)
        #expect(
            try answer(#"{"version":1,"extraTargets":[{"app":"cursor","class":"editor"}]}"#)
                == .allow)
        #expect(try answer(locked, user: open) == .protect)
        #expect(try answer(locked, user: paste) == .protect)
        #expect(SafePastePolicy().decision(for: .init(app: "Code.exe")).pasteAnswer == .allow)
    }

    // MARK: - Merging

    @Test func aLockedPolicyCanOnlyBeMadeStricter() throws {
        let managed = try policy(
            #"{"version":1,"locked":true,"original":"reason","vaultLifetimeHours":24}"#)
        let user = try policy(
            """
            {"version":1,"enabled":false,"original":"allowed","vaultLifetimeHours":100,
             "targets":{"ai-chat":{"paste":"allow"},"other":{"paste":"protect"}},
             "extraTargets":[{"host":"chatgpt.com","class":"other"},
              {"host":"a.example.com","class":"ai-chat"}],
             "exempt":[{"host":"claude.ai"}],"audit":{"enabled":false},
             "allowedValues":["\(String(repeating: "a", count: 64))"]}
            """)
        let merged = managed.merged(with: user)
        #expect(merged.isEnabled)
        #expect(merged.allowsOriginal == .reason)
        #expect(merged.vaultLifetimeHours == 24)
        #expect(merged.behaviour(of: .aiChat).paste == .protect)
        #expect(merged.behaviour(of: .other).paste == .protect)
        #expect(merged.exempt.isEmpty)
        #expect(merged.allowedValues.isEmpty)
        #expect(merged.audit.isEnabled == nil)
        #expect(merged.decision(for: .init(url: "https://chatgpt.com/")).paste == .protect)
        #expect(merged.decision(for: .init(url: "https://a.example.com/")).paste == .protect)
    }

    @Test func aChatAddedByAUserNeverOpensALockedPlace() throws {
        let managed = try policy(
            """
            {"version":1,"locked":true,"targets":{"ai-chat":{"paste":"allow","pasteAnswer":"allow"},
             "terminal":{"pasteAnswer":"protect"}}}
            """)
        let user = try policy(
            #"{"version":1,"extraTargets":[{"app":"com.apple.Terminal","class":"ai-chat"}]}"#)
        let decision = managed.merged(with: user).decision(for: .init(app: "com.apple.Terminal"))
        #expect(decision.paste == .protect)
        #expect(decision.pasteAnswer == .protect)
    }

    @Test func aPortCountsAsWritten() throws {
        let policy = try policy(
            #"{"version":1,"extraTargets":[{"host":"b.example.com:443","class":"ai-chat"}]}"#)
        for (url, action) in [
            ("https://b.example.com:443/", SafePastePolicy.Action.protect),
            ("https://b.example.com:8443/", .allow), ("http://b.example.com/", .allow),
        ] {
            #expect(policy.decision(for: .init(url: url)).paste == action, "\(url)")
        }
    }

    @Test func anOpenPolicyIsADefault() throws {
        let managed = try policy(#"{"version":1,"original":"reason","audit":{"enabled":true}}"#)
        let user = try policy(#"{"version":1,"enabled":false,"audit":{"enabled":false}}"#)
        let merged = managed.merged(with: user)
        #expect(!merged.isEnabled)
        #expect(merged.allowsOriginal == .reason)
        #expect(merged.isAuditEnabled)
        #expect(merged.decision(for: .init(url: "https://claude.ai/")).paste == .allow)
    }

    // MARK: - Own patterns

    @Test func matchesLikeARegularExpression() throws {
        #expect(
            try found(#"\bKD-[0-9]{8}\b"#, in: "KD-12345678, xKD-12345678 KD-123456789").count == 1)
        #expect(
            try found("(?i)acme-(?:dev|prod)-[a-z]+", in: "ACME-Prod-Berlin!") == [
                "ACME-Prod-Berlin"
            ])
        #expect(try found("ab(cd)?ef+", in: "abeff abcdef") == ["abeff", "abcdef"])
        #expect(try found("abcd|abcdef", in: "abcdef") == ["abcdef"])
        #expect(try found("^key=.+$", in: "key=1\r\n key=2\nkey=3") == ["key=1", "key=3"])
        #expect(try found(#"[^\s,]{4,6}"#, in: "abcdefgh,ij") == ["abcdef"])
        #expect(try found(#"(?i)MÜLL\w{2}"#, in: "müllér") == ["müllér"])
        #expect(try found(#"\D\W[\]\-a]x"#, in: "a--x") == ["a--x"])
        #expect(try found("a{2,}b{2}", in: "aaabbb 👍🏽aabb") == ["aaabb", "aabb"])
        #expect(try found("(a*)*bbbb", in: "aabbbb") == ["aabbbb"])
        #expect(try found("xabcd|abc[0-9]", in: "xabc1") == ["abc1"])
    }

    @Test(arguments: [
        "", "a", "a*", "abc?d?e?", "(a+)+", "abcd(?=x)", "(?<!a)abcd", #"(abcd)\1"#, "abcd**",
        "abcd+?", "[abcd", "abcd)", "[z-a]bcd", #"abcd\x41"#, "[[:alpha:]]bcd", "abcd{2000}",
        "((abcd{99}){99}){99}", "(((){999}){999}){999}abcd", "abcd{1", "+abcd", #"abcd\"#,
        #"[\W]bcd"#, "abcd{0}", String(repeating: "(", count: 100) + "abcd",
        String(repeating: "a", count: 501),
    ])
    func refusesWhatItCannotDoSafely(_ pattern: String) {
        #expect(throws: SafePastePolicyError.self) { try SafePastePolicyPattern(pattern) }
    }

    @Test func aSlowPatternEndsAndProtectsTheRest() throws {
        let text = String(repeating: "a", count: 200_000)
        let started = Date()
        #expect(try found("(a|a)+(a|aa)+(a+)+b", in: text) == [])
        #expect(Date().timeIntervalSince(started) < 20)
        #expect(try found("(a|aa)+bbb", in: "x" + text, work: 1_000) == [text])
    }

    @Test func ownPatternsAndAllowedValuesReachTheEngine() throws {
        let key = "ghp" + "_" + "a1B2c3D4e5F6g7H8i9J0k1L2m3N4o5P6q7R8"
        let policy = try policy(
            """
            {"version":1,"patterns":[{"label":"CUSTOMER_ID","pattern":"KD-[0-9]{8}"}],
             "allowedValues":["\(ContentHashing.exactHash(key))",
              "\(ContentHashing.exactHash("KD-00000000"))"]}
            """)
        let engine = policy.makeEngine()
        var vault = SafePasteVault()
        let text = "KD-12345678 \(key) KD-00000000 password=KD-87654321"
        let result = engine.protect(text, vault: &vault)
        #expect(result.placeholders.map(\.label) == ["CUSTOMER_ID", "CUSTOMER_ID"])
        #expect(result.text.contains(key))
        #expect(result.text.contains("KD-00000000"))
        #expect(!result.text.contains("KD-12345678"))
        #expect(engine.restore(result.text, vault: vault).text == text)
    }
}

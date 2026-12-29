import Foundation
import Testing

@testable import ClipKnotCore

@Suite struct SafePasteServiceTests {
    private let service = SafePasteService()

    private func ask(_ request: [String: Any]) throws -> [String: Any] {
        let answer = service.answer(try JSONSerialization.data(withJSONObject: request))
        return try #require(try JSONSerialization.jsonObject(with: answer) as? [String: Any])
    }

    @Test func classifiesBothFormsOfATarget() throws {
        for request: [String: Any] in [
            ["target": ["app": "com.google.Chrome", "url": "https://claude.ai/new"]],
            ["bundleId": "com.google.Chrome", "url": "https://claude.ai/new"],
            ["exe": "chrome.exe", "url": "https://claude.ai/new", "title": "Claude"],
        ] {
            let answer = try ask(request.merging(["op": "classify"]) { $1 })
            #expect(answer["target"] as? String == "ai-chat")
            #expect(answer["class"] as? String == "ai-chat")
            #expect(answer["tool"] as? String == "Claude")
            #expect(answer["paste"] as? String == "protect")
            #expect(answer["pasteAnswer"] as? String == "protect")
        }
    }

    @Test func explainsThePlaceholdersNextToTheText() throws {
        let text = "token " + "ghp" + "_" + "a1B2c3D4e5F6g7H8i9J0k1L2m3N4o5P6q7R8"
        for (language, start) in [("de", "Hinweis:"), ("en", "Note:"), ("fr", "Note:")] {
            let answer = try ask(["op": "protect", "text": text, "hint": language])
            let hint = try #require(answer["hint"] as? String)
            #expect(hint.hasPrefix(start))
            let safe = try #require(answer["text"] as? String)
            #expect(!safe.contains(hint))
            let back = try ask(["op": "restore", "text": safe + "\n\n" + hint])
            #expect(back["text"] as? String == text + "\n\n" + hint)
            #expect((back["unresolved"] as? [String])?.isEmpty == true)
        }
        #expect(try ask(["op": "protect", "text": text])["hint"] == nil)
        #expect(try ask(["op": "protect", "text": "hello", "hint": "en"])["hint"] == nil)
    }

    @Test func aBrokenPolicyLeavesTheStrictestBehaviour() throws {
        for policy: Any in ["{\"version\":1", ["version": 9], [1], 5] {
            _ = try ask(["op": "configure"])
            let answer = try ask(["op": "configure", "policy": policy])
            #expect(answer["ok"] as? Bool == false)
            #expect((answer["error"] as? String)?.hasPrefix("policy: ") == true)
            let effective = try #require(answer["effective"] as? [String: Any])
            #expect(effective["locked"] as? Bool == true)
            #expect(effective["original"] as? String == "forbidden")
            let target = try ask(["op": "classify", "exe": "Code.exe"])
            #expect(target["pasteAnswer"] as? String == "protect")
        }
        #expect(try ask(["op": "configure"])["ok"] as? Bool == true)
        #expect(
            try ask(["op": "classify", "exe": "Code.exe"])["pasteAnswer"] as? String == "allow")
    }

    private func isStrict(after request: String) throws -> Bool {
        _ = try ask(["op": "configure"])
        _ = service.answer(Data(request.utf8))
        return try ask(["op": "classify", "exe": "Code.exe"])["pasteAnswer"] as? String == "protect"
    }

    @Test(arguments: [
        #"{"op":"configure","policy":{"version":1"#, #"{"policy":{"version":1},"op":"configure""#,
        #"{"policy":{"version":1e999"#, #"{"\u006fp":"\u0063onfigure","policy":"\ud800"}"#,
        #"{"op":"conf"#, #"{ "settings" : 1e999, "op" : "configure" }"#,
    ])
    func aBrokenConfigureIsStrict(_ request: String) throws {
        #expect(try isStrict(after: request))
    }

    @Test(arguments: [
        #"{"op":"protect","text":"\ud800"}"#, #"{"op":"protect","text":"\"op\":\"configure\""#,
        #"{"op":"protect","text":"x" "op":"configure"}"#, #"{"text":"configure","op":"prot"#,
        #"{"op":"protect","text":{"op":"configure","policy":1}"#, #"{"op":"import","vault":5}"#,
        #"{"op":"","x"#, #"{"op":5}"#, "", "garbage", "[",
        #"{"op":"load","entries":[{"policy":1e999"#,
    ])
    func anyOtherBrokenRequestLeavesThePolicy(_ request: String) throws {
        #expect(try !isStrict(after: request))
    }

    @Test func aPolicyThatBreaksLaterKeepsItsPatterns() throws {
        let policy: [String: Any] = [
            "version": 1, "patterns": [["label": "CUSTOMER_ID", "pattern": "KD-[0-9]{8}"]],
        ]
        _ = try ask(["op": "configure", "policy": policy])
        #expect(try ask(["op": "configure", "policy": "{"])["ok"] as? Bool == false)
        let text = try ask(["op": "protect", "text": "KD-12345678"])["text"] as? String
        #expect(text?.hasPrefix("CK_CUSTOMER_ID_") == true)
        _ = try ask(["op": "configure"])
        #expect(
            try ask(["op": "protect", "text": "KD-87654321"])["text"] as? String == "KD-87654321")
    }

    @Test func brokenSettingsKeepThePatternsOfTheOrganisation() throws {
        let policy: [String: Any] = [
            "version": 1, "enabled": false,
            "patterns": [["label": "CUSTOMER_ID", "pattern": "KD-[0-9]{8}"]],
        ]
        for locked in [false, true] {
            let managed = policy.merging(["locked": locked, "enabled": locked]) { $1 }
            let answer = try ask(["op": "configure", "policy": managed, "settings": "broken"])
            #expect(answer["ok"] as? Bool == false)
            #expect(
                try ask(["op": "classify", "exe": "claude.exe"])["paste"] as? String == "protect")
            let text = try ask(["op": "protect", "text": "KD-12345678"])["text"] as? String
            #expect(text?.hasPrefix("CK_CUSTOMER_ID_") == true)
        }
    }

    @Test func writesAndReportsALog() throws {
        _ = try ask(["op": "configure", "policy": ["version": 1, "revision": "r7"]])
        var lines: [String] = []
        for _ in 0..<2 {
            let answer = try ask([
                "op": "audit", "previous": lines.last ?? "",
                "event": ["kind": "protected", "target": "editor", "counts": ["JWT": 2]],
            ])
            lines.append(try #require(answer["line"] as? String))
        }
        #expect(lines[0].contains(#""policy":"r7""#))
        let answer = try ask([
            "op": "report", "logs": [["device": "a", "text": lines.joined(separator: "\n")]],
        ])
        #expect((answer["csv"] as? String)?.contains("a,editor,protected,JWT,2,4") == true)
        #expect((answer["integrityCsv"] as? String)?.contains("a,true,2") == true)
        #expect(try ask(["op": "audit", "event": ["kind": "x"]])["ok"] as? Bool == false)
        _ = try ask(["op": "configure", "policy": ["version": 1, "audit": ["enabled": false]]])
        #expect(try ask(["op": "audit", "event": ["kind": "disabled"]])["line"] == nil)
    }
}

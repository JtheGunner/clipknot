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

    @Test(arguments: ["", "garbage", "[", #"{"op":5}"#, #"{"op":"import","vault":5}"#])
    func aBrokenRequestHandsOutNothing(_ request: String) {
        let answer = String(decoding: service.answer(Data(request.utf8)), as: UTF8.self)
        #expect(answer.contains(#""ok":false"#) && answer.contains(#""blocked":true"#))
    }
}

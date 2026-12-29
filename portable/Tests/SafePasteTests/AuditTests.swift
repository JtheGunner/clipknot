import Foundation
import Testing

@testable import ClipKnotCore

@Suite struct SafePasteAuditTests {
    private let start = Date(timeIntervalSince1970: 1_790_000_000)

    private func log(
        _ count: Int, policy: SafePastePolicy = SafePastePolicy(), from previous: String? = nil
    ) -> [String] {
        (0..<count).reduce(into: []) { lines, index in
            let event = SafePasteAudit.Event(
                kind: .protected, target: .aiChat, app: "com.openai.chat",
                counts: ["GITHUB_TOKEN": index + 1])
            lines.append(
                SafePasteAudit(policy: policy).line(
                    for: event, after: lines.last ?? previous,
                    now: start + Double(index) * 86_400)!)
        }
    }

    @Test func neverWritesWhatAHostSendsByMistake() throws {
        let key = "ghp" + "_" + "a1B2c3D4e5F6g7H8i9J0k1L2m3N4o5P6q7R8"
        var policy = SafePastePolicy()
        policy.audit.namesHosts = true
        for text in [key, "CK_GITHUB_TOKEN_1_K7QXR", "Offer for Mr Smith.docx,", "a/b?c=\(key)"] {
            var event = SafePasteAudit.Event(kind: .originalPasted)
            event.target = text
            event.app = text
            event.host = "https://\(text)/"
            event.reason = text
            event.counts = [text: 1]
            let line = try #require(SafePasteAudit(policy: policy).line(for: event, after: nil))
            #expect(!line.lowercased().contains(text.lowercased()))
            #expect(!line.contains("K7QXR"))
            #expect(line.contains(#""reason":"other""#))
            #expect(line.contains(#""OTHER":1"#))
        }
        #expect(
            SafePasteAudit(policy: policy).line(for: .init(kind: .protected), after: nil) != nil)
        var event = SafePasteAudit.Event(kind: .protected)
        event.kind = key
        #expect(SafePasteAudit(policy: policy).line(for: event, after: nil) == nil)
    }

    @Test func namesTheHostOnlyIfThePolicyLetsIt() throws {
        var policy = SafePastePolicy()
        let event = SafePasteAudit.Event(kind: .protected, host: "https://chatgpt.com/c/1?q=x")
        #expect(!SafePasteAudit(policy: policy).line(for: event, after: nil)!.contains("chatgpt"))
        policy.audit.namesHosts = true
        #expect(
            SafePasteAudit(policy: policy).line(for: event, after: nil)!
                .contains(#""host":"chatgpt.com""#))
    }

    @Test func noticesChangesInTheMiddle() {
        let lines = log(5)
        #expect(SafePasteAudit.verify(lines.joined(separator: "\n") + "\n").isIntact)
        #expect(SafePasteAudit.verify(lines.joined(separator: "\r\n")).isIntact)

        var changed = lines
        changed[2] = changed[2].replacingOccurrences(
            of: #""GITHUB_TOKEN":3"#, with: #""GITHUB_TOKEN":1"#)
        #expect(SafePasteAudit.verify(changed.joined(separator: "\n")).damaged == [3])

        var removed = lines
        removed.remove(at: 1)
        #expect(SafePasteAudit.verify(removed.joined(separator: "\n")).gaps == [2])

        var swapped = lines
        swapped.swapAt(1, 2)
        #expect(!SafePasteAudit.verify(swapped.joined(separator: "\n")).isIntact)
    }

    @Test func onlyAnAnchorShowsACutOffEndOrARewrittenLog() throws {
        let lines = log(5)
        let anchor = try #require(SafePasteAudit.verify(lines.joined(separator: "\n")).lastHash)
        let cut = lines.dropLast(2).joined(separator: "\n")
        #expect(SafePasteAudit.verify(cut).isIntact)
        #expect(!SafePasteAudit.verify(cut, anchor: anchor).isIntact)
        var other = SafePastePolicy()
        other.revision = "2"
        let rewritten = log(5, policy: other).joined(separator: "\n")
        #expect(SafePasteAudit.verify(rewritten).isIntact)
        #expect(!SafePasteAudit.verify(rewritten, anchor: anchor).isIntact)
        #expect(SafePasteAudit.verify(lines.joined(separator: "\n"), anchor: anchor).isIntact)
    }

    @Test func goesOnBehindALineCutOffByACrash() {
        let broken = String(log(1)[0].dropLast(30))
        let next = log(2, from: broken)
        let result = SafePasteAudit.verify(([broken] + next).joined(separator: "\n"))
        #expect(result.damaged == [1])
        #expect(result.gaps == [])
    }

    @Test func continuesInANewFile() {
        let lines = log(4)
        let second = SafePasteAudit.verify(lines[2...].joined(separator: "\n"))
        #expect(second.isIntact)
        #expect(second.firstNumber == 3)
    }

    @Test func addsUpTheLogsOfManyDevices() throws {
        let lines = log(3)
        let first = lines[..<2].joined(separator: "\n")
        let report = SafePasteAuditReport(
            logs: [
                .init(device: "mac-2", text: lines[2]), .init(device: "mac-2", text: first),
                .init(device: "mac-2", text: first), .init(device: "=mac,1", text: lines[1]),
            ], anchors: ["=mac,1": "gone"])
        #expect(report.devices.map(\.device) == ["=mac,1", "mac-2"])
        #expect(report.devices.map(\.isIntact) == [false, true])
        #expect(report.rows.filter { $0.device == "mac-2" }.map(\.secrets) == [1, 2, 3])
        #expect(report.rows.allSatisfy { $0.events == 1 && $0.day.hasPrefix("2026-09-2") })
        #expect(report.csv.contains("\"'=mac,1\",ai-chat,protected,GITHUB_TOKEN,1,2\r\n"))
        #expect(report.integrityCSV.contains("mac-2,true,3,,,1,3,"))
    }
}

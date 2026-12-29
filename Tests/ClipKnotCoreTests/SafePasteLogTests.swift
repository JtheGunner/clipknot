import Foundation
import Testing

@testable import ClipKnotCore

@Suite struct SafePasteLogTests {
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("safe-paste-log-\(UUID().uuidString)", isDirectory: true)

    private var policy: SafePastePolicy {
        var policy = SafePastePolicy()
        policy.revision = "test-1"
        policy.audit.isEnabled = true
        return policy
    }

    private func event(_ count: Int) -> SafePasteAudit.Event {
        .init(kind: .protected, target: .aiChat, app: "com.openai.chat", counts: ["SECRET": count])
    }

    @Test func theLinesHoldTogetherAcrossTwoRunsAndACrash() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = SafePasteLog(defaultFolder: folder)
        first.append([event(1), event(2)], policy: policy)
        first.flush()
        let file = first.file(for: policy)

        let second = SafePasteLog(defaultFolder: folder)
        second.append([event(3)], policy: policy)
        second.flush()
        #expect(SafePasteAudit.verify(try String(contentsOf: file, encoding: .utf8)).isIntact)

        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"app":"com.op"#.utf8))
        try handle.close()
        second.append([event(4)], policy: policy)
        second.flush()
        let check = SafePasteAudit.verify(try String(contentsOf: file, encoding: .utf8))
        #expect(check.lines == 5)
        #expect(check.damaged == [4])
        #expect(check.gaps.isEmpty)

        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions]
        #expect((mode as? NSNumber)?.intValue == 0o600)
    }

    @Test func nothingIsWrittenUnlessThePolicyAsksForIt() {
        let log = SafePasteLog(defaultFolder: folder)
        log.append([event(1)], policy: SafePastePolicy())
        log.flush()
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func thePolicyNamesTheFolder() {
        let log = SafePasteLog(defaultFolder: folder)
        var policy = policy
        policy.audit.folder = "/Library/Logs/ClipKnot"
        #expect(log.file(for: policy).path == "/Library/Logs/ClipKnot/safe-paste.jsonl")
        policy.audit.folder = "~/Logs"
        #expect(log.file(for: policy).path.hasSuffix("/Logs/safe-paste.jsonl"))
        #expect(!log.file(for: policy).path.contains("~"))
        policy.audit.folder = "logs"
        #expect(log.file(for: policy).deletingLastPathComponent().path == folder.path)
    }

    @Test func anErrorIsReported() async {
        await confirmation { reported in
            let log = SafePasteLog(
                defaultFolder: URL(fileURLWithPath: "/dev/null/nowhere"),
                onError: { _ in reported() })
            log.append([event(1)], policy: policy)
            log.flush()
        }
    }
}

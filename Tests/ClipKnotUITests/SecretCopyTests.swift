import AppKit
import ClipKnotCore
import Foundation
import Testing

@testable import ClipKnotUI

/// Holds back every read once it is closed, until it is opened again.
private final class GatedVault: SecretVault, @unchecked Sendable {
    private let condition = NSCondition()
    private var items: [String: String] = [:]
    private var isClosed = false
    private var waiting = 0

    var hasWaitingRead: Bool { condition.withLock { waiting > 0 } }
    func close() { condition.withLock { isClosed = true } }
    func open() {
        condition.withLock {
            isClosed = false
            condition.broadcast()
        }
    }

    func store(_ secret: String, key: String) throws { condition.withLock { items[key] = secret } }
    func read(key: String) throws -> String? {
        condition.withLock {
            waiting += 1
            defer { waiting -= 1 }
            while isClosed { condition.wait() }
            return items[key]
        }
    }
    func delete(key: String) throws {
        condition.withLock { _ = items.removeValue(forKey: key) }
    }
    func keys() throws -> [String] { condition.withLock { Array(items.keys) } }
}

/// The pasteboard has a name of its own; the general one is never touched.
@MainActor
@Suite struct SecretCopyTests {
    /// The secret arrives in the background. The test holds the main thread up at that moment: a
    /// write that gets through does not run on it.
    @Test func aRetrievedSecretIsCopiedOnTheMainThread() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SecretCopyTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = try Database(
            path: directory.appendingPathComponent("db").path, key: Data(repeating: 7, count: 32))
        try Schema.migrator.migrate(database)
        let vault = GatedVault()
        defer { vault.open() }
        let parker = SecretParker(
            database: database, store: ContentStore(database: database), vault: vault)
        let secret = "sk-ant-api03-" + String(repeating: "aB3dE6gH9k", count: 8)
        #expect(parker.park(secret: secret, context: CopyContext(), copiedAt: Date()))
        let pasteboard = NSPasteboard(
            name: NSPasteboard.Name("secret-copy-test-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let model = ClipboardModel(
            database: database,
            services: ClipboardServices(
                secrets: parker,
                // Never runs `bw`: the secret is still in the vault of this test.
                bitwarden: BitwardenSync(client: BitwardenCLIClient(), parker: parker),
                copyWriter: OwnCopyWriter(pasteboard: pasteboard)),
            thumbnails: ThumbnailCache())
        model.open()
        let parked = try #require(try parker.pending().first)
        model.parkedSecret = parked
        let changeCount = pasteboard.changeCount

        vault.close()
        model.fetchSecret()
        try await TurnWait.require("the secret to be read") { vault.hasWaitingRead }
        vault.open()
        // Only has to be long enough to catch a write that does not wait for this thread.
        usleep(300_000)
        #expect(pasteboard.changeCount == changeCount)

        try await TurnWait.require("the secret to be copied") { !model.isWorkingOnSecret }
        #expect(pasteboard.string(forType: .string) == secret)
    }
}

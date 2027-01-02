import ClipKnotWire
import Darwin
import Foundation
import Testing

@testable import ClipKnotCore

@Suite struct ScriptSocketServerTests {
    private struct Fixture {
        let database: TemporaryDatabase
        let directory: URL
        let socketURL: URL
        let server: ScriptSocketServer
        let store: ContentStore
        let handler: ScriptCommandHandler

        /// Uses a short directory under `/tmp` so the normal tests stay below the socket path limit.
        /// The default timeout is longer than any wait of the client, so a close that a test sees
        /// within such a wait is never the timeout.
        init(
            timeout: TimeInterval = 1_800, nestedDirectories: [String] = [],
            isEnabled: @escaping @Sendable () -> Bool = { true }
        ) throws {
            database = try TemporaryDatabase()
            let root = URL(fileURLWithPath: "/tmp/ck-\(UUID().uuidString.prefix(8))")
            directory = nestedDirectories.reduce(root) {
                $0.appendingPathComponent($1, isDirectory: true)
            }
            socketURL = directory.appendingPathComponent("run", isDirectory: true)
                .appendingPathComponent("s.sock")
            let opened = try database.open()
            store = ContentStore(database: opened)
            handler = ScriptCommandHandler(
                database: opened, search: SearchService(database: opened),
                filters: { [CustomFilter]() }, pipeline: CapturePipeline(store: store),
                clipboard: RecordingScriptClipboard())
            server = ScriptSocketServer(
                socketURL: socketURL, handler: handler, requestTimeoutSeconds: timeout,
                isEnabled: isEnabled)
        }

        var rootDirectory: URL {
            var url = directory
            while url.deletingLastPathComponent().path != "/tmp" {
                url = url.deletingLastPathComponent()
            }
            return url
        }

        /// The reply to the first further client that gets one.
        ///
        /// The server's timeout holds for these clients too. A machine that stands still for that
        /// long while one of them is served costs it its reply, so the one after it asks again. A
        /// server that is still busy with an earlier client does not hang up. It lets the first of
        /// them wait, and that ends the search without a reply.
        func replyToNextClient() throws -> ScriptReply? {
            let started = ContinuousClock.now
            while ContinuousClock.now - started < .seconds(600) {
                let client = try TestSocketClient(connectingTo: socketURL)
                defer { client.close() }
                client.sendIgnoringFailure(try ScriptFraming.encode(ScriptRequest.filters))
                let answer = client.readUntilClosed()
                guard answer.sawClose else { return nil }
                if !answer.data.isEmpty {
                    return try ScriptFraming.decode(ScriptReply.self, from: answer.data)
                }
            }
            return nil
        }

        func remove() {
            server.stop()
            database.remove()
            try? FileManager.default.removeItem(at: rootDirectory)
        }
    }

    private func mode(_ url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.posixPermissions] as? Int ?? -1) & 0o777
    }

    @Test func serverAnswersOneRequestPerConnection() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.server.start()

        let client = try TestSocketClient(connectingTo: fixture.socketURL)
        defer { client.close() }
        try client.send(try ScriptFraming.encode(ScriptRequest.filters))
        let reply = try #require(client.readReply())
        #expect(reply == .filters([]))
        // The server closes after the one reply.
        let rest = client.readUntilClosed()
        #expect(rest.data.isEmpty)
        #expect(rest.sawClose)
    }

    @Test func socketAndDirectoryHavePrivateModes() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.server.start()

        #expect(try mode(fixture.socketURL) == 0o600)
        #expect(try mode(fixture.socketURL.deletingLastPathComponent()) == 0o700)
    }

    @Test func existingDirectoryIsTightenedToPrivateMode() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let runDirectory = fixture.socketURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: runDirectory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o755])
        #expect(try mode(runDirectory) == 0o755)

        try fixture.server.start()

        #expect(try mode(runDirectory) == 0o700)
    }

    @Test func regularFileAtThePathIsKeptAndStartFails() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let runDirectory = fixture.socketURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: runDirectory, withIntermediateDirectories: true)
        try Data("precious".utf8).write(to: fixture.socketURL)

        #expect(throws: ScriptSocketServer.StartError.pathOccupied) {
            try fixture.server.start()
        }
        #expect(try Data(contentsOf: fixture.socketURL) == Data("precious".utf8))
    }

    @Test func liveServerAtThePathIsNotReplaced() throws {
        let first = try Fixture()
        defer { first.remove() }
        try first.server.start()
        let second = ScriptSocketServer(
            socketURL: first.socketURL, handler: first.handler)

        #expect(throws: ScriptSocketServer.StartError.alreadyRunning) {
            try second.start()
        }
        // The first server still answers on its socket, and stopping the failed one changes nothing.
        second.stop()
        let client = try TestSocketClient(connectingTo: first.socketURL)
        defer { client.close() }
        try client.send(try ScriptFraming.encode(ScriptRequest.filters))
        #expect(client.readReply() == .filters([]))
    }

    @Test func stopKeepsASocketFileThatBelongsToSomeoneElse() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.server.start()
        // Another process replaces the file after this server bound it.
        try FileManager.default.removeItem(at: fixture.socketURL)
        let other = try TestSocketClient.bindWithoutListening(at: fixture.socketURL)
        defer { Darwin.close(other) }

        fixture.server.stop()

        #expect(FileManager.default.fileExists(atPath: fixture.socketURL.path))
    }

    @Test func staleSocketFileIsReplaced() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let runDirectory = fixture.socketURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: runDirectory, withIntermediateDirectories: true)
        // A crashed run leaves a bound socket file with nobody listening.
        let stale = try TestSocketClient.bindWithoutListening(at: fixture.socketURL)
        defer { Darwin.close(stale) }
        #expect(FileManager.default.fileExists(atPath: fixture.socketURL.path))

        try fixture.server.start()

        let client = try TestSocketClient(connectingTo: fixture.socketURL)
        defer { client.close() }
        try client.send(try ScriptFraming.encode(ScriptRequest.filters))
        #expect(client.readReply() == .filters([]))
    }

    @Test func stopRemovesTheSocketFile() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.server.start()
        #expect(FileManager.default.fileExists(atPath: fixture.socketURL.path))

        fixture.server.stop()

        #expect(!FileManager.default.fileExists(atPath: fixture.socketURL.path))
    }

    @Test func twoClientsAreServedOneAfterTheOther() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.server.start()

        let first = try TestSocketClient(connectingTo: fixture.socketURL)
        defer { first.close() }
        let second = try TestSocketClient(connectingTo: fixture.socketURL)
        defer { second.close() }
        // The second client sends first, but the server is still waiting on the first client.
        let search = ScriptRequest.search(query: "", kind: nil, limit: 20)
        try second.send(try ScriptFraming.encode(search))
        #expect(second.readReply(waitSeconds: 0.3) == nil)

        let add = ScriptRequest.add(text: "from the first client")
        try first.send(try ScriptFraming.encode(add))
        guard case .added = first.readReply() else {
            Issue.record("the first client was not answered")
            return
        }
        // The second answer holds what the first client added, so it was handled afterwards.
        guard case .entries(let entries) = second.readReply() else {
            Issue.record("the second client was not answered")
            return
        }
        #expect(entries.map(\.preview) == ["from the first client"])
    }

    @Test func silentClientIsDroppedAfterTimeout() throws {
        let fixture = try Fixture(timeout: 0.3)
        defer { fixture.remove() }
        try fixture.server.start()

        let start = ContinuousClock.now
        let silent = try TestSocketClient(connectingTo: fixture.socketURL)
        defer { silent.close() }
        // Queued behind the silent client with its request sent at once, so that this thread has
        // nothing left to do while the server's timeout for it runs.
        let next = try TestSocketClient(connectingTo: fixture.socketURL)
        defer { next.close() }
        try next.send(try ScriptFraming.encode(ScriptRequest.filters))
        // The server hangs up without a reply once the timeout has passed.
        let outcome = silent.readUntilClosed()
        #expect(outcome.data.isEmpty)
        #expect(outcome.sawClose)
        // Not before its time, so it is the timeout that ended the wait.
        #expect(ContinuousClock.now - start >= .milliseconds(250))

        #expect(next.readReply() == .filters([]))
    }

    @Test func oversizedRequestIsRejectedWithoutReply() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.server.start()

        let client = try TestSocketClient(connectingTo: fixture.socketURL)
        defer { client.close() }
        // No newline: the server must stop reading at the limit instead of waiting for the
        // timeout, which is longer than the client waits for the close.
        let oversized = Data(
            repeating: UInt8(ascii: "a"), count: ScriptFraming.maximumMessageBytes + 1)
        client.sendIgnoringFailure(oversized)

        let outcome = client.readUntilClosed()
        #expect(outcome.data.isEmpty)
        #expect(outcome.sawClose)
    }

    @Test func oversizedRequestWithNewlineIsRejectedWithoutReply() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.server.start()

        let client = try TestSocketClient(connectingTo: fixture.socketURL)
        defer { client.close() }
        var oversized = Data(repeating: UInt8(ascii: "a"), count: ScriptFraming.maximumMessageBytes)
        oversized.append(UInt8(ascii: "\n"))
        client.sendIgnoringFailure(oversized)

        let outcome = client.readUntilClosed()
        #expect(outcome.data.isEmpty)
        #expect(outcome.sawClose)
    }

    @Test func slowDripClientIsDroppedAtTheDeadline() throws {
        let fixture = try Fixture(timeout: 0.3)
        defer { fixture.remove() }
        try fixture.server.start()

        let start = ContinuousClock.now
        let client = try TestSocketClient(connectingTo: fixture.socketURL)
        defer { client.close() }
        // One byte every 0.1 s never lets a single wait run out, only the overall deadline does.
        // The client goes on for ten minutes, which only a server without that deadline allows.
        #expect(client.dripUntilClosed(interval: 0.1, maximumSeconds: 600))
        #expect(ContinuousClock.now - start >= .milliseconds(250))
    }

    @Test(arguments: [false, true])
    func stalledReaderIsDroppedWhileTheReplyIsSent(trickle: Bool) throws {
        let fixture = try Fixture(timeout: 0.5)
        defer { fixture.remove() }
        let id = try fixture.store.record(text: String(repeating: "a", count: 900_000)).contentID
        try fixture.server.start()

        // A reply far larger than the socket buffers, read not at all or only a trickle.
        let stalled = try TestSocketClient(connectingTo: fixture.socketURL)
        defer { stalled.close() }
        // The server may have hung up already if the machine stood still since the connection.
        stalled.sendIgnoringFailure(
            try ScriptFraming.encode(ScriptRequest.get(id: id, filter: nil)))
        if trickle {
            // Fast enough that the server can write again and again within its timeout. One that
            // starts anew with every write would therefore send the whole reply.
            stalled.startTrickleRead(seconds: 1_800)
        }

        #expect(try fixture.replyToNextClient() == .filters([]))
        // The server gave the stalled client up: its reply line never ended.
        stalled.stopTrickleRead()
        let rest = stalled.readUntilClosed()
        #expect(rest.sawClose)
        #expect(!rest.data.contains(UInt8(ascii: "\n")))
        #expect(!stalled.trickleReadLineEnd)
    }

    /// The deadline covers the whole request, so a machine that stands still for that long while the
    /// server works on it costs a client its reply. The server must go on with the next one.
    @Test func clientAfterOneThatMissedItsDeadlineIsServed() throws {
        let stoodStill = LockedFlag(false)
        let fixture = try Fixture(
            timeout: 0.5,
            isEnabled: {
                if !stoodStill.value {
                    Thread.sleep(forTimeInterval: 0.6)
                    stoodStill.value = true
                }
                return true
            })
        defer { fixture.remove() }
        try fixture.server.start()

        #expect(try fixture.replyToNextClient() == .filters([]))
        #expect(stoodStill.value)
    }

    @Test func clientThatLeftBeforeItsTurnIsSkipped() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.server.start()

        // The first client holds the serving slot, so the second is gone before it is accepted.
        let first = try TestSocketClient(connectingTo: fixture.socketURL)
        let gone = try TestSocketClient(connectingTo: fixture.socketURL)
        try gone.send(try ScriptFraming.encode(ScriptRequest.add(text: "must not be stored")))
        gone.close()
        first.close()

        // Replying to the second client would end this process with SIGPIPE.
        let next = try TestSocketClient(connectingTo: fixture.socketURL)
        defer { next.close() }
        try next.send(try ScriptFraming.encode(ScriptRequest.filters))
        #expect(next.readReply() == .filters([]))
        let rows = try fixture.database.open().read { connection in
            try connection.query("SELECT text FROM contents") { $0.text(0) }
        }
        #expect(rows.isEmpty)
    }

    @Test func switchedOffServerAnswersInterfaceOffWithoutCallingTheHandler() throws {
        let fixture = try Fixture(isEnabled: { false })
        defer { fixture.remove() }
        try fixture.server.start()

        let client = try TestSocketClient(connectingTo: fixture.socketURL)
        defer { client.close() }
        try client.send(try ScriptFraming.encode(ScriptRequest.add(text: "must not be stored")))

        #expect(client.readReply() == .failure(.interfaceOff))
        let rows = try fixture.database.open().read { connection in
            try connection.query("SELECT text FROM contents") { $0.text(0) }
        }
        #expect(rows.isEmpty)
    }

    @Test func serverChecksTheSwitchForEveryRequest() throws {
        let enabled = LockedFlag(true)
        let fixture = try Fixture(isEnabled: { enabled.value })
        defer { fixture.remove() }
        try fixture.server.start()

        let first = try TestSocketClient(connectingTo: fixture.socketURL)
        defer { first.close() }
        try first.send(try ScriptFraming.encode(ScriptRequest.filters))
        #expect(first.readReply() == .filters([]))

        enabled.value = false
        let second = try TestSocketClient(connectingTo: fixture.socketURL)
        defer { second.close() }
        try second.send(try ScriptFraming.encode(ScriptRequest.filters))
        #expect(second.readReply() == .failure(.interfaceOff))
    }

    @Test func garbageRequestGetsInvalidArgument() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.server.start()

        let client = try TestSocketClient(connectingTo: fixture.socketURL)
        defer { client.close() }
        try client.send(Data("not json at all\n".utf8))

        #expect(client.readReply() == .failure(.invalidArgument))
    }

    @Test func socketWorksForLongDirectoryPaths() throws {
        let fixture = try Fixture(
            nestedDirectories: Array(repeating: "long-directory-name", count: 6))
        defer { fixture.remove() }
        #expect(fixture.socketURL.path.utf8.count > 104)

        try fixture.server.start()

        let client = try TestSocketClient(connectingTo: fixture.socketURL)
        defer { client.close() }
        try client.send(try ScriptFraming.encode(ScriptRequest.filters))
        #expect(client.readReply() == .filters([]))
        fixture.server.stop()
        #expect(!FileManager.default.fileExists(atPath: fixture.socketURL.path))
    }
}

/// A flag that tests flip while a server thread reads it.
final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Bool

    init(_ value: Bool) { current = value }

    var value: Bool {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }
}

/// A plain `AF_UNIX` client, independent of the command-line tool.
final class TestSocketClient: @unchecked Sendable {
    struct Failure: Error {}

    private var descriptor: Int32
    private let readerStopped = LockedFlag(false)
    private let readerSawLineEnd = LockedFlag(false)
    /// Whether the background reader got the end of the reply line.
    var trickleReadLineEnd: Bool { readerSawLineEnd.value }
    private let readerFinished = DispatchGroup()

    init(connectingTo url: URL) throws {
        descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw Failure() }
        var noSignal: Int32 = 1
        setsockopt(
            descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        let status = ScriptSocketAddress.withAddress(for: url) { address, length in
            Darwin.connect(descriptor, address, length)
        }
        guard status == 0 else {
            Darwin.close(descriptor)
            throw Failure()
        }
    }

    /// Binds a socket file and leaves it behind without listening, like a crashed server would.
    static func bindWithoutListening(at url: URL) throws -> Int32 {
        let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw Failure() }
        let status = ScriptSocketAddress.withAddress(for: url) { address, length in
            Darwin.bind(descriptor, address, length)
        }
        guard status == 0 else {
            Darwin.close(descriptor)
            throw Failure()
        }
        return descriptor
    }

    func stopTrickleRead() {
        readerStopped.value = true
        readerFinished.wait()
    }

    func close() {
        // A background reader must be gone before the descriptor is closed and its number reused.
        stopTrickleRead()
        guard descriptor >= 0 else { return }
        Darwin.close(descriptor)
        descriptor = -1
    }

    func send(_ data: Data) throws {
        guard writeAll(data) else { throw Failure() }
    }

    /// For oversized payloads the server may hang up before the whole payload is written.
    func sendIgnoringFailure(_ data: Data) {
        _ = writeAll(data)
    }

    private func writeAll(_ data: Data) -> Bool {
        var sent = 0
        let total = data.count
        return data.withUnsafeBytes { buffer -> Bool in
            while sent < total {
                let count = Darwin.send(
                    descriptor, buffer.baseAddress! + sent, total - sent, 0)
                if count <= 0 { return false }
                sent += count
            }
            return true
        }
    }

    /// Everything the server sends until it closes the connection. `sawClose` tells an end of
    /// stream from `waitSeconds` of silence; the default only ends a test whose server hangs.
    func readUntilClosed(waitSeconds: TimeInterval = 600) -> (data: Data, sawClose: Bool) {
        var received = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while pollReadable(waitSeconds) {
            let count = Darwin.recv(descriptor, &buffer, buffer.count, 0)
            if count <= 0 { return (received, true) }
            received.append(contentsOf: buffer[0..<count])
        }
        return (received, false)
    }

    /// Sends one byte every `interval` seconds. Returns whether the server hung up before
    /// `maximumSeconds` had passed.
    func dripUntilClosed(interval: TimeInterval, maximumSeconds: TimeInterval) -> Bool {
        let started = Date()
        while Date().timeIntervalSince(started) < maximumSeconds {
            guard writeAll(Data("a".utf8)) else { return true }
            Thread.sleep(forTimeInterval: interval)
        }
        return false
    }

    /// Reads up to 4000 bytes every 0.1 s in the background until `seconds` pass or reading is stopped.
    func startTrickleRead(seconds: TimeInterval) {
        readerFinished.enter()
        DispatchQueue.global().async { [self] in
            defer { readerFinished.leave() }
            trickleRead(seconds: seconds)
        }
    }

    private func trickleRead(seconds: TimeInterval) {
        let started = Date()
        var buffer = [UInt8](repeating: 0, count: 4000)
        while Date().timeIntervalSince(started) < seconds, !readerStopped.value {
            let count = Darwin.recv(descriptor, &buffer, buffer.count, MSG_DONTWAIT)
            if count == 0 || (count < 0 && errno != EAGAIN) { return }
            if count > 0, buffer[0..<count].contains(UInt8(ascii: "\n")) {
                readerSawLineEnd.value = true
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    /// The first reply line, or nil when nothing complete arrives within `waitSeconds`.
    func readReply(waitSeconds: TimeInterval = 600) -> ScriptReply? {
        var received = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while !received.contains(UInt8(ascii: "\n")), pollReadable(waitSeconds) {
            let count = Darwin.recv(descriptor, &buffer, buffer.count, 0)
            if count <= 0 { break }
            received.append(contentsOf: buffer[0..<count])
        }
        guard received.contains(UInt8(ascii: "\n")) else { return nil }
        return try? ScriptFraming.decode(ScriptReply.self, from: received)
    }

    private func pollReadable(_ seconds: TimeInterval) -> Bool {
        var entry = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
        return poll(&entry, 1, Int32(seconds * 1000)) > 0
    }
}

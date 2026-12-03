import Foundation
import SQLCipher

/// An encrypted SQLite database (SQLCipher). All access is serialized on one queue.
/// Statements always use bound parameters; never build SQL from user input.
/// The API is not re-entrant: do not call `read` or `write` from inside their closures.
public final class Database: @unchecked Sendable {
    private static let queueKey = DispatchSpecificKey<Void>()
    private let queue = DispatchQueue(label: "li.wuermli.clipknot.database")
    private let connection: Connection
    // Both are only touched on `queue`.
    private var tableObservers: [(table: String, observer: @Sendable () -> Void)] = []
    private var changedTables: Set<String> = []

    /// Opens or creates the database at `path` and unlocks it with a 32-byte `key`. With
    /// `readOnly`, the file must exist and nothing is created, switched to WAL or written.
    public init(path: String, key: Data, readOnly: Bool = false) throws {
        precondition(key.count == 32, "The database key must be 32 bytes")
        var opened: OpaquePointer?
        let flags = readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        guard sqlite3_open_v2(path, &opened, flags, nil) == SQLITE_OK, let handle = opened else {
            let message = opened.map { String(cString: sqlite3_errmsg($0)) } ?? "out of memory"
            sqlite3_close(opened)
            throw DatabaseError.open(message)
        }

        // All fallible setup happens before `self.connection` is assigned, so a failure closes
        // the handle exactly once and never runs `deinit`.
        let setup = Connection(handle: handle)
        do {
            sqlite3_busy_timeout(handle, 5_000)
            let hexKey = key.map { String(format: "%02x", $0) }.joined()
            try setup.execute("PRAGMA key = \"x'\(hexKey)'\"")
            let cipherVersion = try setup.query("PRAGMA cipher_version") { $0.text(0) }
            guard cipherVersion.first?.isEmpty == false else {
                throw DatabaseError.open("SQLCipher is not the linked SQLite library")
            }
            try Self.verifyKey(setup)
            if !readOnly {
                _ = try setup.query("PRAGMA journal_mode = WAL") { $0.text(0) }
                try setup.execute("PRAGMA foreign_keys = ON")
                // REPLACE conflicts delete rows implicitly; the index triggers must fire for those too.
                try setup.execute("PRAGMA recursive_triggers = ON")
            }
        } catch {
            sqlite3_close(handle)
            throw error
        }
        connection = setup
        queue.setSpecific(key: Self.queueKey, value: ())
        // Also reports rows that a foreign key deletes along with their owner.
        sqlite3_update_hook(
            connection.handle,
            { context, _, _, table, _ in
                guard let context, let table else { return }
                let database = Unmanaged<Database>.fromOpaque(context).takeUnretainedValue()
                database.changedTables.insert(String(cString: table))
            }, Unmanaged.passUnretained(self).toOpaque())
    }

    deinit {
        sqlite3_close(connection.handle)
    }

    public func read<T>(_ body: (Connection) throws -> T) throws -> T {
        try onQueue { try body(connection) }
    }

    /// Runs `body` in a transaction that rolls back when it throws.
    public func write<T>(_ body: (Connection) throws -> T) throws -> T {
        var toNotify: [@Sendable () -> Void] = []
        let result = try onQueue {
            changedTables = []
            try connection.execute("BEGIN IMMEDIATE")
            do {
                let result = try body(connection)
                try connection.execute("COMMIT")
                toNotify = tableObservers.filter { changedTables.contains($0.table) }
                    .map(\.observer)
                return result
            } catch {
                try? connection.execute("ROLLBACK")
                throw error
            }
        }
        for observer in toNotify { observer() }
        return result
    }

    /// Runs `observer` on the writing thread after every committed `write` that inserted,
    /// updated or deleted rows of `table`.
    func observeChanges(of table: String, _ observer: @escaping @Sendable () -> Void) {
        queue.sync { tableObservers.append((table, observer)) }
    }

    private func onQueue<T>(_ work: () throws -> T) throws -> T {
        precondition(
            DispatchQueue.getSpecific(key: Self.queueKey) == nil,
            "Database.read/write must not be nested")
        return try queue.sync(execute: work)
    }

    /// A wrong key makes the first read fail with SQLITE_NOTADB. Other failures (a lock, I/O)
    /// are passed through so callers never mistake them for a wrong key.
    private static func verifyKey(_ connection: Connection) throws {
        do {
            _ = try connection.query("SELECT count(*) FROM sqlite_master") { $0.int(0) }
        } catch DatabaseError.step(let code, _) where code == SQLITE_NOTADB {
            throw DatabaseError.wrongKey
        } catch DatabaseError.prepare(let code, _) where code == SQLITE_NOTADB {
            throw DatabaseError.wrongKey
        }
    }
}

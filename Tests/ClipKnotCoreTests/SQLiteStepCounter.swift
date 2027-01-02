import SQLCipher
import Testing

@testable import ClipKnotCore

/// What a block of code made SQLite do. Unlike a duration it is the same in every run, however
/// busy the machine is.
///
/// It sees only SQL. Work inside one virtual machine step (FTS5 matching and ranking, comparing or
/// copying long values, encryption) adds no steps, and Swift code around the statements adds
/// nothing at all. Page reads show a part of the former, such as longer FTS5 lists.
struct SQLiteWork: CustomStringConvertible {
    /// Virtual machine steps of all statements, including those FTS5 runs itself.
    let steps: Int
    /// Pages fetched from the page cache or the file.
    let pageReads: Int

    var description: String { "\(steps) steps, \(pageReads) page reads" }
}

/// How the steps may grow when the stored rows double.
enum SQLiteGrowth: Double {
    /// The work does not depend on the number of rows; a scan or a lost index doubles it.
    case bounded = 1.1
    /// Every row is visited once.
    case linear = 2.2
    /// Linear, plus a small part that grows with the rows by design. The square is 4.
    case nearlyLinear = 3

    /// Fails when `double`, the work beside twice the rows of `single`, grew more than this.
    func expect(
        from single: SQLiteWork, to double: SQLiteWork, _ name: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let steps = Double(double.steps) / Double(single.steps)
        #expect(
            steps < rawValue, "\(name): \(single), then \(double): steps grow \(steps) times",
            sourceLocation: sourceLocation)
        // Even a bounded search reads longer FTS5 lists and deeper trees with more rows.
        let pages = Double(double.pageReads) / Double(single.pageReads)
        #expect(
            pages < max(rawValue, 2.5),
            "\(name): \(single), then \(double): page reads grow \(pages) times",
            sourceLocation: sourceLocation)
    }
}

/// Adds up the virtual machine steps of every statement that finishes or is reset on the
/// connection that writes, which is also the one `read` uses.
final class SQLiteStepCounter {
    private var steps = 0

    /// The work `body` does on `database`. A read on `.search` runs on another connection and is
    /// not seen, so a count of zero fails the test instead of passing every limit.
    static func work(
        on database: Database, sourceLocation: SourceLocation = #_sourceLocation,
        _ body: () throws -> Void
    ) throws -> SQLiteWork {
        let counter = SQLiteStepCounter()
        try database.read { counter.start(on: $0) }
        let result = Result { try body() }
        // The connection keeps an unretained reference; this use keeps the counter alive.
        let work = try database.read { counter.stop(on: $0) }
        try result.get()
        try #require(
            work.steps > 0 && work.pageReads > 0, "Nothing was counted: \(work)",
            sourceLocation: sourceLocation)
        return work
    }

    private func start(on connection: Connection) {
        // Statements that FTS5 keeps prepared still carry the steps of earlier runs.
        var cached = sqlite3_next_stmt(connection.handle, nil)
        while let statement = cached {
            _ = sqlite3_stmt_status(statement, SQLITE_STMTSTATUS_VM_STEP, 1)
            cached = sqlite3_next_stmt(connection.handle, statement)
        }
        _ = Self.pageReads(of: connection)
        let countSteps:
            @convention(c) (
                UInt32, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?
            ) -> Int32 = { _, context, statement, _ in
                guard let context, let statement else { return 0 }
                let counter = Unmanaged<SQLiteStepCounter>.fromOpaque(context).takeUnretainedValue()
                // Reset on reading, or a reused statement would count its earlier runs again.
                counter.steps += Int(
                    sqlite3_stmt_status(
                        OpaquePointer(statement), SQLITE_STMTSTATUS_VM_STEP, 1))
                return 0
            }
        sqlite3_trace_v2(
            connection.handle, UInt32(SQLITE_TRACE_PROFILE), countSteps,
            Unmanaged.passUnretained(self).toOpaque())
    }

    private func stop(on connection: Connection) -> SQLiteWork {
        sqlite3_trace_v2(connection.handle, 0, nil, nil)
        return SQLiteWork(steps: steps, pageReads: Self.pageReads(of: connection))
    }

    /// The page reads since the last call.
    private static func pageReads(of connection: Connection) -> Int {
        [SQLITE_DBSTATUS_CACHE_HIT, SQLITE_DBSTATUS_CACHE_MISS].reduce(0) { sum, operation in
            var current: Int32 = 0
            var highest: Int32 = 0
            sqlite3_db_status(connection.handle, operation, &current, &highest, 1)
            return sum + Int(current)
        }
    }
}

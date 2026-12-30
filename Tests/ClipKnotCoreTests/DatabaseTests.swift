import Foundation
import Testing

@testable import ClipKnotCore

@Suite struct DatabaseTests {
    @Test func dataSurvivesReopeningWithTheSameKey() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }

        try temp.open().write { try $0.execute("INSERT INTO settings VALUES ('a', 'b')") }
        let value = try temp.open().read {
            try $0.query("SELECT value FROM settings WHERE key = 'a'") { $0.text(0) }
        }

        #expect(value == ["b"])
    }

    @Test func fileOnDiskIsNotPlainSQLite() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        try temp.open().write {
            try $0.execute("INSERT INTO settings VALUES ('secret-marker', 'secret-marker')")
        }

        let bytes = try Data(contentsOf: URL(fileURLWithPath: temp.path))

        #expect(!String(decoding: bytes.prefix(16), as: UTF8.self).hasPrefix("SQLite format"))
        #expect(bytes.range(of: Data("secret-marker".utf8)) == nil)
    }

    @Test func wrongKeyIsRejected() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        _ = try temp.open()

        #expect(throws: DatabaseError.wrongKey) {
            try Database(path: temp.path, key: Data(repeating: 7, count: 32))
        }
    }

    @Test func failedWriteRollsBack() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let database = try temp.open()

        #expect(throws: DatabaseError.self) {
            try database.write { connection in
                try connection.execute("INSERT INTO settings VALUES ('x', '1')")
                try connection.execute("INSERT INTO settings VALUES ('x', '2')")
            }
        }

        let count = try database.read {
            try $0.query("SELECT count(*) FROM settings") { $0.int(0) }
        }
        #expect(count == [0])
    }

    @Test func boundParametersDoNotExecuteAsSQL() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let database = try temp.open()
        let hostile = "x'); DROP TABLE settings; --"

        try database.write {
            try $0.execute("INSERT INTO settings VALUES (?, ?)", [.text(hostile), .text("v")])
        }

        let keys = try database.read { try $0.query("SELECT key FROM settings") { $0.text(0) } }
        #expect(keys == [hostile])
    }

    @Test func fullTextTrigramIndexIsAvailable() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let database = try temp.open()

        let hits = try database.write { connection in
            try connection.execute("CREATE VIRTUAL TABLE t USING fts5(body, tokenize='trigram')")
            try connection.execute("INSERT INTO t(body) VALUES ('getUserData()')")
            return try connection.query("SELECT body FROM t WHERE t MATCH 'serDa'") { $0.text(0) }
        }

        #expect(hits == ["getUserData()"])
    }
}

@Suite struct DatabaseRobustnessTests {
    /// Guards opening at the same time in general. It does not prove on its own that SQLCipher is
    /// initialised before the first use: that moment exists once per process and is usually over
    /// when this test runs.
    @Test func manyDatabasesOpenAtTheSameTime() async throws {
        let expected = (0..<32).map(String.init)

        let stored = try await withThrowingTaskGroup(of: [String].self) { group in
            for value in expected {
                group.addTask {
                    let temp = try TemporaryDatabase()
                    defer { temp.remove() }
                    let database = try temp.open()
                    try database.write {
                        try $0.execute("INSERT INTO settings VALUES ('k', ?)", [.text(value)])
                    }
                    return try database.read {
                        try $0.query("SELECT value FROM settings") { $0.text(0) }
                    }
                }
            }
            return try await group.reduce(into: []) { $0 += $1 }
        }

        #expect(stored.sorted() == expected.sorted())
    }

    @Test func textWithEmbeddedNulRoundTrips() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let database = try temp.open()
        let text = "a\0b"

        try database.write {
            try $0.execute("INSERT INTO settings VALUES (?, ?)", [.text("k"), .text(text)])
        }

        let stored = try database.read { try $0.query("SELECT value FROM settings") { $0.text(0) } }
        #expect(stored == [text])
    }

    @Test func emptyTextIsStoredAsEmptyNotNull() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let database = try temp.open()

        try database.write {
            try $0.execute("INSERT INTO settings VALUES (?, ?)", [.text("k"), .text("")])
        }

        let isNull = try database.read {
            try $0.query("SELECT value IS NULL FROM settings") { $0.int(0) }
        }
        #expect(isNull == [0])
    }

    @Test func journalFileIsEncryptedWhileOpen() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let database = try temp.open()
        try database.write {
            try $0.execute("INSERT INTO settings VALUES ('marker-key', 'marker-value')")
        }

        let walPath = temp.path + "-wal"
        if let wal = FileManager.default.contents(atPath: walPath) {
            #expect(wal.range(of: Data("marker-value".utf8)) == nil)
        }
        withExtendedLifetime(database) {}
    }

    @Test func repeatedFailedOpensAreSafe() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        _ = try temp.open()

        for _ in 0..<50 {
            #expect(throws: DatabaseError.wrongKey) {
                try Database(path: temp.path, key: Data(repeating: 9, count: 32))
            }
        }
    }
}

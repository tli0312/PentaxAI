import Foundation
import SQLite3

/// A small wrapper around the SQLite that comes with macOS. Used only from
/// inside the ManualSearchIndex actor, one statement at a time.
final class SQLiteDB: @unchecked Sendable {
    struct Failure: Error, CustomStringConvertible {
        var message: String
        var description: String { "The manual index couldn't be read or written (\(message))." }
    }

    private var handle: OpaquePointer?

    /// Opens (or creates) a database file. ":memory:" for one in memory.
    init(path: String) throws {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK, let db else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            sqlite3_close(db)
            throw Failure(message: message)
        }
        handle = db
        sqlite3_busy_timeout(db, 3000)
    }

    deinit {
        sqlite3_close(handle)
    }

    var lastError: String { handle.map { String(cString: sqlite3_errmsg($0)) } ?? "closed" }

    /// Runs statements that return no rows.
    func execute(_ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(handle, sql, nil, nil, &error) != SQLITE_OK {
            let message = error.map { String(cString: $0) } ?? lastError
            sqlite3_free(error)
            throw Failure(message: message)
        }
    }

    func prepare(_ sql: String) throws -> Statement {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw Failure(message: lastError)
        }
        return Statement(statement, db: self)
    }

    var lastInsertID: Int64 { sqlite3_last_insert_rowid(handle) }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let value = try body()
            try execute("COMMIT")
            return value
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }
}

/// One prepared statement. Values are bound by position, from 1.
final class Statement {
    private let pointer: OpaquePointer
    private unowned let db: SQLiteDB

    /// Tells SQLite to copy bound text and blobs.
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(_ pointer: OpaquePointer, db: SQLiteDB) {
        self.pointer = pointer
        self.db = db
    }

    deinit {
        sqlite3_finalize(pointer)
    }

    @discardableResult
    func bind(_ values: [SQLValue]) -> Statement {
        sqlite3_reset(pointer)
        sqlite3_clear_bindings(pointer)
        for (i, value) in values.enumerated() {
            let index = Int32(i + 1)
            switch value {
            case .null:
                sqlite3_bind_null(pointer, index)
            case .int(let n):
                sqlite3_bind_int64(pointer, index, n)
            case .double(let x):
                sqlite3_bind_double(pointer, index, x)
            case .text(let s):
                sqlite3_bind_text(pointer, index, s, -1, Self.transient)
            case .blob(let data):
                data.withUnsafeBytes { raw in
                    _ = sqlite3_bind_blob(pointer, index, raw.baseAddress, Int32(data.count), Self.transient)
                }
            }
        }
        return self
    }

    /// Runs a statement that returns no rows.
    func run(_ values: [SQLValue] = []) throws {
        bind(values)
        let result = sqlite3_step(pointer)
        guard result == SQLITE_DONE || result == SQLITE_ROW else { throw SQLiteDB.Failure(message: db.lastError) }
    }

    /// Runs a query and reads each row.
    func rows<T>(_ values: [SQLValue] = [], _ read: (Row) throws -> T) throws -> [T] {
        bind(values)
        var out: [T] = []
        while true {
            let result = sqlite3_step(pointer)
            if result == SQLITE_DONE { break }
            guard result == SQLITE_ROW else { throw SQLiteDB.Failure(message: db.lastError) }
            out.append(try read(Row(pointer: pointer)))
        }
        return out
    }
}

enum SQLValue {
    case null
    case int(Int64)
    case double(Double)
    case text(String)
    case blob(Data)
}

/// The current row of a query; columns by position, from 0.
struct Row {
    let pointer: OpaquePointer

    func int(_ column: Int32) -> Int64 { sqlite3_column_int64(pointer, column) }
    func double(_ column: Int32) -> Double { sqlite3_column_double(pointer, column) }
    func isNull(_ column: Int32) -> Bool { sqlite3_column_type(pointer, column) == SQLITE_NULL }

    func text(_ column: Int32) -> String {
        guard let c = sqlite3_column_text(pointer, column) else { return "" }
        return String(cString: c)
    }

    func blob(_ column: Int32) -> Data? {
        guard sqlite3_column_type(pointer, column) == SQLITE_BLOB, let bytes = sqlite3_column_blob(pointer, column) else {
            return nil
        }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(pointer, column)))
    }
}

import Foundation
import SQLite3

public enum SQLiteError: Error, LocalizedError {
    case openFailed(String)
    case prepareFailed(String)
    case stepFailed(String)
    case execFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "SQLite open failed: \(msg)"
        case .prepareFailed(let msg): return "SQLite prepare failed: \(msg)"
        case .stepFailed(let msg): return "SQLite step failed: \(msg)"
        case .execFailed(let msg): return "SQLite exec failed: \(msg)"
        }
    }
}

public enum SQLiteValue: Sendable {
    case text(String)
    case integer(Int64)
    case double(Double)
    case null

    public static func int(_ v: Int) -> SQLiteValue { .integer(Int64(v)) }
    public static func bool(_ v: Bool) -> SQLiteValue { .integer(v ? 1 : 0) }
    public static func optionalText(_ v: String?) -> SQLiteValue { v.map(SQLiteValue.text) ?? .null }
    public static func optionalDouble(_ v: Double?) -> SQLiteValue { v.map(SQLiteValue.double) ?? .null }
    public static func optionalDate(_ v: Date?) -> SQLiteValue {
        guard let v else { return .null }
        return .text(ISO8601DateFormatter.recollect.string(from: v))
    }
    public static func date(_ v: Date) -> SQLiteValue {
        .text(ISO8601DateFormatter.recollect.string(from: v))
    }
}

public extension ISO8601DateFormatter {
    static let recollect: ISO8601DateFormatter = {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fmt
    }()

    static func parseRecollect(_ raw: String) -> Date {
        if let d = recollect.date(from: raw) { return d }
        let fallback = ISO8601DateFormatter()
        return fallback.date(from: raw) ?? Date()
    }
}

/// Lightweight, thread-safe wrapper around system `libsqlite3`.
/// Enforces WAL mode, FOREIGN KEYS = ON, and PRAGMA secure_delete = ON.
public final class SQLiteDatabase: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.harsha.recollect.sqlite", qos: .userInitiated)
    private var db: OpaquePointer?
    public let path: String

    public init(path: String, fileProtection: FileProtectionType? = nil) throws {
        self.path = path
        let dir = URL(fileURLWithPath: path).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(path, &handle, flags, nil)
        guard rc == SQLITE_OK, let opened = handle else {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "code \(rc)"
            if let handle { sqlite3_close(handle) }
            throw SQLiteError.openFailed(msg)
        }
        self.db = opened

        if let fileProtection {
            try? FileManager.default.setAttributes([.protectionKey: fileProtection], ofItemAtPath: path)
        }

        try execute("""
            PRAGMA journal_mode = WAL;
            PRAGMA foreign_keys = ON;
            PRAGMA secure_delete = ON;
            PRAGMA busy_timeout = 5000;
            """)
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    public func execute(_ sql: String) throws {
        try queue.sync {
            try execLocked(sql)
        }
    }

    public func inTransaction<T>(_ block: () throws -> T) throws -> T {
        try queue.sync {
            try execLocked("BEGIN IMMEDIATE;")
            do {
                let result = try block()
                try execLocked("COMMIT;")
                return result
            } catch {
                try? execLocked("ROLLBACK;")
                throw error
            }
        }
    }

    public func run(_ sql: String, bindings: [SQLiteValue] = []) throws {
        try queue.sync {
            try runLocked(sql, bindings: bindings)
        }
    }

    public func runUnlocked(_ sql: String, bindings: [SQLiteValue] = []) throws {
        try runLocked(sql, bindings: bindings)
    }

    public func query<T>(_ sql: String, bindings: [SQLiteValue] = [], map: (OpaquePointer) -> T) throws -> [T] {
        try queue.sync {
            try queryLocked(sql, bindings: bindings, map: map)
        }
    }

    public func queryUnlocked<T>(_ sql: String, bindings: [SQLiteValue] = [], map: (OpaquePointer) -> T) throws -> [T] {
        try queryLocked(sql, bindings: bindings, map: map)
    }

    private func execLocked(_ sql: String) throws {
        guard let db else { throw SQLiteError.execFailed("Database closed") }
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "code \(rc)"
            sqlite3_free(errMsg)
            throw SQLiteError.execFailed(msg)
        }
    }

    private func runLocked(_ sql: String, bindings: [SQLiteValue]) throws {
        let stmt = try prepareLocked(sql, bindings: bindings)
        defer { sqlite3_finalize(stmt) }
        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE || rc == SQLITE_ROW else {
            throw SQLiteError.stepFailed(lastErrorMessage())
        }
    }

    private func queryLocked<T>(_ sql: String, bindings: [SQLiteValue], map: (OpaquePointer) -> T) throws -> [T] {
        let stmt = try prepareLocked(sql, bindings: bindings)
        defer { sqlite3_finalize(stmt) }
        var rows: [T] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                rows.append(map(stmt))
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw SQLiteError.stepFailed(lastErrorMessage())
            }
        }
        return rows
    }

    private func prepareLocked(_ sql: String, bindings: [SQLiteValue]) throws -> OpaquePointer {
        guard let db else { throw SQLiteError.prepareFailed("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let prepared = stmt else {
            throw SQLiteError.prepareFailed(lastErrorMessage())
        }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (idx, value) in bindings.enumerated() {
            let col = Int32(idx + 1)
            switch value {
            case .text(let s): sqlite3_bind_text(prepared, col, s, -1, transient)
            case .integer(let i): sqlite3_bind_int64(prepared, col, i)
            case .double(let d): sqlite3_bind_double(prepared, col, d)
            case .null: sqlite3_bind_null(prepared, col)
            }
        }
        return prepared
    }

    private func lastErrorMessage() -> String {
        guard let db else { return "Database closed" }
        return String(cString: sqlite3_errmsg(db))
    }
}

public enum SQLiteColumn {
    public static func text(_ stmt: OpaquePointer, _ idx: Int32) -> String {
        guard let ptr = sqlite3_column_text(stmt, idx) else { return "" }
        return String(cString: ptr)
    }

    public static func optionalText(_ stmt: OpaquePointer, _ idx: Int32) -> String? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL,
              let ptr = sqlite3_column_text(stmt, idx) else { return nil }
        return String(cString: ptr)
    }

    public static func int(_ stmt: OpaquePointer, _ idx: Int32) -> Int {
        Int(sqlite3_column_int64(stmt, idx))
    }

    public static func int64(_ stmt: OpaquePointer, _ idx: Int32) -> Int64 {
        sqlite3_column_int64(stmt, idx)
    }

    public static func double(_ stmt: OpaquePointer, _ idx: Int32) -> Double {
        sqlite3_column_double(stmt, idx)
    }

    public static func optionalDouble(_ stmt: OpaquePointer, _ idx: Int32) -> Double? {
        sqlite3_column_type(stmt, idx) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, idx)
    }
}

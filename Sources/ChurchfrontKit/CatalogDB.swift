import Foundation
import SQLite3

/// A thin wrapper over the SQLite built into macOS, for the song catalog and Bible files: prepared statements,
/// one connection, no dependencies. Every value is bound, never pasted into SQL.
final class CatalogDB {
    enum DBError: Error, CustomStringConvertible {
        case open(String), prepare(String), step(String)
        var description: String {
            switch self { case .open(let m), .prepare(let m), .step(let m): return m }
        }
    }

    enum Value { case int(Int64), text(String), blob(Data), null }

    private var db: OpaquePointer?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(url: URL, readOnly: Bool = false) throws {
        let flags = readOnly ? SQLITE_OPEN_READONLY : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
        if sqlite3_open_v2(url.path, &db, flags | SQLITE_OPEN_NOMUTEX, nil) != SQLITE_OK {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "cannot open"
            sqlite3_close(db)
            db = nil   // a throwing init still runs deinit, which would close the same handle again
            throw DBError.open("\(url.lastPathComponent): \(msg)")
        }
        sqlite3_busy_timeout(db, 3000)
    }

    deinit { sqlite3_close(db) }

    func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &err) != SQLITE_OK {
            let m = err.map { String(cString: $0) } ?? "error"
            sqlite3_free(err)
            throw DBError.step(m)
        }
    }

    /// Runs one statement; returns its rows as arrays of values.
    @discardableResult
    func query(_ sql: String, _ args: [Value] = []) throws -> [[Value]] {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw DBError.prepare(String(cString: sqlite3_errmsg(db))) }
        defer { sqlite3_finalize(st) }
        for (i, a) in args.enumerated() {
            let n = Int32(i + 1)
            switch a {
            case .int(let v): sqlite3_bind_int64(st, n, v)
            case .text(let v): sqlite3_bind_text(st, n, v, -1, CatalogDB.transient)
            case .blob(let v): _ = v.withUnsafeBytes { sqlite3_bind_blob(st, n, $0.baseAddress, Int32(v.count), CatalogDB.transient) }
            case .null: sqlite3_bind_null(st, n)
            }
        }
        var rows: [[Value]] = []
        while true {
            let rc = sqlite3_step(st)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw DBError.step(String(cString: sqlite3_errmsg(db))) }
            var row: [Value] = []
            for c in 0..<sqlite3_column_count(st) {
                switch sqlite3_column_type(st, c) {
                case SQLITE_INTEGER: row.append(.int(sqlite3_column_int64(st, c)))
                case SQLITE_TEXT: row.append(.text(String(cString: sqlite3_column_text(st, c))))
                case SQLITE_BLOB:
                    let n = Int(sqlite3_column_bytes(st, c))
                    row.append(.blob(n > 0 ? Data(bytes: sqlite3_column_blob(st, c), count: n) : Data()))
                default: row.append(.null)
                }
            }
            rows.append(row)
        }
        return rows
    }

    var lastInsertID: Int64 { sqlite3_last_insert_rowid(db) }

    /// Many writes as one transaction: much faster, and all-or-nothing. Inside a transaction already, the body
    /// joins it, so a single write and a bulk import of the same writes share one code path.
    func transaction<T>(_ body: () throws -> T) throws -> T {
        if sqlite3_get_autocommit(db) == 0 { return try body() }
        try exec("BEGIN IMMEDIATE")
        do {
            let r = try body()
            try exec("COMMIT")
            return r
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }
}

extension CatalogDB.Value {
    var int: Int64? { if case .int(let v) = self { return v }; return nil }
    var text: String? { if case .text(let v) = self { return v }; return nil }
    var blob: Data? { if case .blob(let v) = self { return v }; return nil }
}

/// Compression built into macOS. Songs use LZMA: each is a small block, where LZMA is about 13% smaller than LZFSE
/// and still opens in well under a millisecond. Bibles use LZFSE per book: big blocks, where speed matters more.
enum CatalogCompression {
    static func pack(_ d: Data, _ a: NSData.CompressionAlgorithm = .lzfse) -> Data { (try? (d as NSData).compressed(using: a) as Data) ?? d }
    static func unpack(_ d: Data, _ a: NSData.CompressionAlgorithm = .lzfse) -> Data? { try? (d as NSData).decompressed(using: a) as Data }
}

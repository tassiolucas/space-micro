import Foundation
import SQLite3
import SMCore

/// What Cursor's own database says right now.
struct CursorSnapshot {
    var headers: [ConversationHeader]
    var selectedAgent: String?
    /// Set when the database could not be read this time (callers keep the last good snapshot).
    var error: String?

    static let empty = CursorSnapshot(headers: [], selectedAgent: nil, error: nil)
}

/// Read-only access to Cursor's global state database (state.vscdb, SQLite in WAL mode).
/// Cursor keeps it open and writes to it, so: read-only URI connection, short busy timeout,
/// `query_only`, one short-lived connection per snapshot, and never any write.
/// Blocking: call from a background queue.
final class CursorStore {
    static let selectedAgentKey = "cursor/glass.selectedAgent"
    /// Cap on `composerData:<id>` lookups (big rows) per snapshot.
    static let maxTitleFallbacks = 8

    let path: String

    static var defaultPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb").path
    }

    init(path: String = CursorStore.defaultPath) { self.path = path }

    private enum StoreError: Error { case message(String) }
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)  // SQLITE_TRANSIENT

    func snapshot() -> CursorSnapshot {
        do {
            let db = try openReadOnly()
            defer { sqlite3_close(db) }
            var headers = ConversationHeaderParser.parse(try readHeaderRows(db))
            // Name missing in the header: try composerData:<id> (only for a few, newest first).
            var lookups = 0
            for i in headers.indices where headers[i].name.isEmpty && headers[i].isListable && lookups < Self.maxTitleFallbacks {
                lookups += 1
                let fallback = composerDataName(db, id: headers[i].id)
                if let name = ConversationTitle.resolve(headerName: headers[i].name, composerDataName: fallback) {
                    headers[i].name = name
                }
            }
            let selected = SelectedAgentValue.normalize(try? readValue(db, table: "ItemTable", key: Self.selectedAgentKey))
            return CursorSnapshot(headers: headers, selectedAgent: selected, error: nil)
        } catch StoreError.message(let m) {
            return CursorSnapshot(headers: [], selectedAgent: nil, error: m)
        } catch {
            return CursorSnapshot(headers: [], selectedAgent: nil, error: error.localizedDescription)
        }
    }

    // MARK: - Connection

    private func openReadOnly() throws -> OpaquePointer {
        guard FileManager.default.fileExists(atPath: path) else { throw StoreError.message("state.vscdb não encontrado") }
        var comps = URLComponents()
        comps.scheme = "file"
        comps.path = path            // URLComponents percent-encodes spaces ("Application Support")
        comps.queryItems = [URLQueryItem(name: "mode", value: "ro")]
        guard let uri = comps.string else { throw StoreError.message("caminho inválido") }
        var db: OpaquePointer?
        let rc = sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
        guard rc == SQLITE_OK, let db else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "código \(rc)"
            if let db { sqlite3_close(db) }
            throw StoreError.message("não abriu o banco: \(msg)")
        }
        sqlite3_busy_timeout(db, 250)
        sqlite3_exec(db, "PRAGMA query_only = 1", nil, nil, nil)
        return db
    }

    // MARK: - Queries

    private func query<T>(_ db: OpaquePointer, _ sql: String, _ args: [String] = [],
                          map: (OpaquePointer) -> T) throws -> [T] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            let msg = String(cString: sqlite3_errmsg(db))
            sqlite3_finalize(stmt)
            throw StoreError.message(msg)
        }
        defer { sqlite3_finalize(stmt) }
        for (i, arg) in args.enumerated() { sqlite3_bind_text(stmt, Int32(i + 1), arg, -1, transient) }
        var out: [T] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW { out.append(map(stmt)) }
            else if step == SQLITE_DONE { break }
            else { throw StoreError.message(String(cString: sqlite3_errmsg(db))) }  // e.g. SQLITE_BUSY
        }
        return out
    }

    private func readHeaderRows(_ db: OpaquePointer) throws -> [HeaderRow] {
        func rowFrom(_ s: OpaquePointer) -> HeaderRow? {
            guard let id = text(s, 0) else { return nil }
            return HeaderRow(composerID: id, lastUpdatedAt: number(s, 1), isArchived: flag(s, 2),
                             isSubagent: flag(s, 3), valueJSON: text(s, 4))
        }
        do {
            return try query(db, "SELECT composerId, lastUpdatedAt, isArchived, isSubagent, value FROM composerHeaders",
                             map: rowFrom).compactMap { $0 }
        } catch {
            // Older/newer schema without those columns: the JSON in `value` carries the same fields.
            return try query(db, "SELECT composerId, NULL, NULL, NULL, value FROM composerHeaders",
                             map: rowFrom).compactMap { $0 }
        }
    }

    private func readValue(_ db: OpaquePointer, table: String, key: String) throws -> String? {
        let rows = try query(db, "SELECT value FROM \(table) WHERE key = ?", [key]) { text($0, 0) }
        return rows.first ?? nil
    }

    private func composerDataName(_ db: OpaquePointer, id: String) -> String? {
        // json_extract keeps the (possibly huge) conversation body out of Swift.
        let sql = "SELECT json_extract(CAST(value AS TEXT), '$.name') FROM cursorDiskKV WHERE key = ?"
        let rows = try? query(db, sql, ["composerData:\(id)"]) { text($0, 0) }
        return (rows?.first ?? nil)
    }

    // MARK: - Column helpers

    private func text(_ s: OpaquePointer, _ col: Int32) -> String? {
        switch sqlite3_column_type(s, col) {
        case SQLITE_NULL:
            return nil
        case SQLITE_BLOB:
            let n = Int(sqlite3_column_bytes(s, col))
            guard n > 0, let p = sqlite3_column_blob(s, col) else { return nil }
            return String(data: Data(bytes: p, count: n), encoding: .utf8)
        default:
            guard let c = sqlite3_column_text(s, col) else { return nil }
            return String(cString: c)
        }
    }

    private func number(_ s: OpaquePointer, _ col: Int32) -> Double? {
        sqlite3_column_type(s, col) == SQLITE_NULL ? nil : sqlite3_column_double(s, col)
    }

    private func flag(_ s: OpaquePointer, _ col: Int32) -> Bool? {
        switch sqlite3_column_type(s, col) {
        case SQLITE_NULL: return nil
        case SQLITE_INTEGER, SQLITE_FLOAT: return sqlite3_column_double(s, col) != 0
        default:
            let t = text(s, col)?.lowercased()
            return t == "true" || t == "1"
        }
    }
}

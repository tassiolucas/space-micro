import Foundation
import SQLite3
import SMCore

/// What Cursor's own database says right now.
struct CursorSnapshot {
    var headers: [ConversationHeader]
    var selectedAgent: String?
    var pendingQuestionIDs: Set<String> = []
    var planReadyIDs: Set<String> = []
    var completedIDs: Set<String> = []
    /// Set when the database could not be read this time (callers keep the last good snapshot).
    var error: String?

    static let empty = CursorSnapshot(headers: [], selectedAgent: nil, pendingQuestionIDs: [], planReadyIDs: [], completedIDs: [], error: nil)
}

/// Read-only access to Cursor's global state database (state.vscdb, SQLite in WAL mode).
/// Cursor keeps it open and writes to it, so: read-only URI connection, short busy timeout,
/// `query_only`, one short-lived connection per snapshot, and never any write.
/// Blocking: call from a background queue.
final class CursorStore {
    static let selectedAgentKey = "cursor/glass.selectedAgent"
    static let appUserKey = "src.vs.platform.reactivestorage.browser.reactiveStorageServiceImpl.persistentStorage.applicationUser"
    /// Cap on `composerData:<id>` lookups (big rows) per snapshot.
    static let maxTitleFallbacks = 8

    private let pathLock = NSLock()
    private var currentPath: String

    /// The database being read. It follows the resolved IDE (`IDELocator`): a renamed Cursor build keeps
    /// its state under its own Application Support folder.
    var path: String {
        pathLock.lock()
        defer { pathLock.unlock() }
        return currentPath
    }

    static var applicationSupport: String {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support").path
    }

    static var defaultPath: String {
        IDEStatePath.candidates(product: nil, appName: nil, applicationSupport: applicationSupport).last ?? ""
    }

    init(path: String = CursorStore.defaultPath) { currentPath = path }

    /// Points the store at another database; the cached fast connection is dropped.
    func setPath(_ newPath: String) {
        pathLock.lock()
        let changed = newPath != currentPath
        currentPath = newPath
        pathLock.unlock()
        guard changed else { return }
        fastLock.lock()
        closeFastConnection()
        fastLock.unlock()
    }

    private enum StoreError: Error { case message(String) }
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)  // SQLITE_TRANSIENT

    func snapshot(boundIDs: [String] = []) -> CursorSnapshot {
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
            let pending = Set(boundIDs.filter { hasPendingQuestion(db, conversationID: $0) })
            let completed = Set(boundIDs.filter { isCompleted(db, conversationID: $0) })
            let planReady = Set(boundIDs.filter { hasReadyPlan(db, conversationID: $0) })
            return CursorSnapshot(headers: headers, selectedAgent: selected, pendingQuestionIDs: pending, planReadyIDs: planReady, completedIDs: completed, error: nil)
        } catch StoreError.message(let m) {
            return CursorSnapshot(headers: [], selectedAgent: nil, pendingQuestionIDs: [], planReadyIDs: [], completedIDs: [], error: m)
        } catch {
            return CursorSnapshot(headers: [], selectedAgent: nil, pendingQuestionIDs: [], planReadyIDs: [], completedIDs: [], error: error.localizedDescription)
        }
    }

    /// Result of the fast selected-agent read.
    enum SelectedAgentRead: Equatable {
        /// The key was read: the selected agent id, or nil when none is stored.
        case value(String?)
        /// The database could not be read this time: keep what is known.
        case unavailable
    }

    private let fastLock = NSLock()
    private var fastDB: OpaquePointer?
    private var fastStatement: OpaquePointer?
    /// Inode of the file the fast connection was opened on: a replaced database file gets a new connection.
    private var fastInode: UInt64 = 0

    deinit { closeFastConnection() }

    /// Cheap single-key read of `cursor/glass.selectedAgent` (stored synchronously by Cursor, so it
    /// follows an agent switch almost at once): one prepared statement on a reused read-only connection.
    /// Safe to call from any queue.
    func selectedAgent() -> SelectedAgentRead {
        fastLock.lock()
        defer { fastLock.unlock() }
        if fastDB != nil, Self.inode(of: path) != fastInode { closeFastConnection() }   // file replaced or gone
        if fastDB == nil { openFastConnection() }
        guard let statement = fastStatement else { return .unavailable }
        sqlite3_reset(statement)
        let rc = sqlite3_step(statement)
        var raw: String?
        if rc == SQLITE_ROW { raw = text(statement, 0) }
        sqlite3_reset(statement)
        if rc != SQLITE_ROW, rc != SQLITE_DONE {   // e.g. SQLITE_BUSY: reopen next time
            closeFastConnection()
            return .unavailable
        }
        return .value(SelectedAgentValue.normalize(raw))
    }

    private func openFastConnection() {
        guard let db = try? openReadOnly() else { return }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT value FROM ItemTable WHERE key = ?", -1, &statement, nil) == SQLITE_OK,
              let statement else {
            sqlite3_finalize(statement)
            sqlite3_close(db)
            return
        }
        sqlite3_bind_text(statement, 1, Self.selectedAgentKey, -1, transient)
        fastDB = db
        fastStatement = statement
        fastInode = Self.inode(of: path)
    }

    private static func inode(of path: String) -> UInt64 {
        var info = stat()
        return stat(path, &info) == 0 ? UInt64(info.st_ino) : 0
    }

    private func closeFastConnection() {
        if let statement = fastStatement { sqlite3_finalize(statement) }
        if let db = fastDB { sqlite3_close(db) }
        fastStatement = nil
        fastDB = nil
    }

    /// Models enabled in Cursor's Models page. Nil when the database or the key is unavailable.
    func modelSettings() -> CursorModelSettings? {
        guard let db = try? openReadOnly() else { return nil }
        defer { sqlite3_close(db) }
        guard let raw = try? readValue(db, table: "ItemTable", key: Self.appUserKey),
              let data = raw.data(using: .utf8) else { return nil }
        return CursorModelSettings.parse(data)
    }

    /// Current agent mode id (`agent`, `plan`, `chat`, `debug`, `multitask`…) of one conversation.
    func mode(ofConversation id: String) -> CursorMode? {
        guard let db = try? openReadOnly() else { return nil }
        defer { sqlite3_close(db) }
        let sql = "SELECT json_extract(CAST(value AS TEXT), '$.unifiedMode') FROM cursorDiskKV WHERE key = ?"
        guard let rows = try? query(db, sql, ["composerData:\(id)"], map: { text($0, 0) }),
              let modeID = rows.first ?? nil, !modeID.isEmpty else { return nil }
        return CursorMode.named(modeID)
    }

    /// Mode, model and the model's parameter values (effort…) Cursor is using for one conversation.
    /// Parameters live at `modelConfig.selectedModels[0].parameters` as [{id, value}].
    func liveState(ofConversation id: String) -> (mode: CursorMode?, modelID: String?, parameters: [String: String]) {
        guard let db = try? openReadOnly() else { return (nil, nil, [:]) }
        defer { sqlite3_close(db) }
        let sql = """
            SELECT json_extract(CAST(value AS TEXT), '$.unifiedMode'),
                   COALESCE(json_extract(CAST(value AS TEXT), '$.modelConfig.selectedModels[0].modelId'),
                            json_extract(CAST(value AS TEXT), '$.modelConfig.modelName')),
                   json_extract(CAST(value AS TEXT), '$.modelConfig.selectedModels[0].parameters')
            FROM cursorDiskKV WHERE key = ?
            """
        let rows = try? query(db, sql, ["composerData:\(id)"], map: { (text($0, 0), text($0, 1), text($0, 2)) })
        guard let row = rows?.first else { return (nil, nil, [:]) }
        let mode = row.0.flatMap { $0.isEmpty ? nil : CursorMode.named($0) }
        return (mode, row.1, ModelParameterValues.parse(row.2))
    }

    // MARK: - Connection

    private func openReadOnly() throws -> OpaquePointer {
        let path = self.path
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

    private func hasPendingQuestion(_ db: OpaquePointer, conversationID id: String) -> Bool {
        let sql = """
            SELECT 1 FROM cursorDiskKV
            WHERE key >= ? AND key < ?
              AND CAST(value AS TEXT) LIKE '%"ask_question"%'
              AND json_extract(CAST(value AS TEXT), '$.toolFormerData.name') = 'ask_question'
              AND json_extract(CAST(value AS TEXT), '$.toolFormerData.additionalData.status') = 'pending'
            LIMIT 1
            """
        let rows = try? query(db, sql, ["bubbleId:\(id):", "bubbleId:\(id);"]) { _ in true }
        return !(rows?.isEmpty ?? true)
    }

    private func isCompleted(_ db: OpaquePointer, conversationID id: String) -> Bool {
        let sql = "SELECT json_extract(CAST(value AS TEXT), '$.status') FROM cursorDiskKV WHERE key = ?"
        let rows = try? query(db, sql, ["composerData:\(id)"]) { text($0, 0) }
        return (rows?.first ?? nil) == "completed"
    }

    /// A finished plan waits for Build: the conversation is still in plan mode and holds a completed `create_plan`.
    private func hasReadyPlan(_ db: OpaquePointer, conversationID id: String) -> Bool {
        let modeSQL = "SELECT json_extract(CAST(value AS TEXT), '$.unifiedMode') FROM cursorDiskKV WHERE key = ?"
        let modes = try? query(db, modeSQL, ["composerData:\(id)"]) { text($0, 0) }
        guard (modes?.first ?? nil) == "plan" else { return false }
        let sql = """
            SELECT 1 FROM cursorDiskKV
            WHERE key >= ? AND key < ?
              AND CAST(value AS TEXT) LIKE '%"create_plan"%'
              AND json_extract(CAST(value AS TEXT), '$.toolFormerData.name') = 'create_plan'
              AND json_extract(CAST(value AS TEXT), '$.toolFormerData.status') = 'completed'
            LIMIT 1
            """
        let rows = try? query(db, sql, ["bubbleId:\(id):", "bubbleId:\(id);"]) { _ in true }
        return !(rows?.isEmpty ?? true)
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

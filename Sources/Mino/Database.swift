import Foundation
import SQLite3

enum DatabaseError: LocalizedError {
    case failure(String)
    case damaged
    case incompatible

    var errorDescription: String? {
        switch self {
        case .failure(let message): return message
        case .damaged: return "便签数据库或记录损坏。原文件已保留。"
        case .incompatible: return "此数据格式需要其他版本的 Mino。请保留原文件。"
        }
    }
}

/// Moving a window never rewrites the body. Editing the text around an image
/// changes its UTF-16 position without rewriting its (potentially large) bytes.
final class Database {
    let file: URL
    let isNew: Bool
    private var handle: OpaquePointer?
    private var saved: [UUID: Note] = [:]
    private var hasImageTables = false
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Mino", isDirectory: true).appendingPathComponent("Notes.sqlite")
    }

    init(file: URL) throws {
        self.file = file
        let fm = FileManager.default
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        isNew = !fm.fileExists(atPath: file.path)
        if !isNew, (try fm.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue == 0 {
            throw DatabaseError.damaged
        }
        let flags = SQLITE_OPEN_READWRITE | (isNew ? SQLITE_OPEN_CREATE : 0)
        guard sqlite3_open_v2(file.path, &handle, flags, nil) == SQLITE_OK else { throw failure }
        sqlite3_busy_timeout(handle, 500)
        try execute("PRAGMA synchronous = FULL")
        try execute("PRAGMA foreign_keys = ON")
        if isNew {
            do {
                try execute("""
                BEGIN IMMEDIATE;
                CREATE TABLE notes (id TEXT PRIMARY KEY NOT NULL, meta BLOB NOT NULL, body BLOB NOT NULL);
                PRAGMA user_version = 1;
                COMMIT;
                """)
            } catch {
                try? execute("ROLLBACK")
                throw error
            }
        }
        try statement("PRAGMA user_version") { s in
            guard sqlite3_step(s) == SQLITE_ROW else { throw failure }
            switch sqlite3_column_int(s, 0) {
            case 1: break
            case 2: hasImageTables = true
            default: throw DatabaseError.incompatible
            }
        }
        try statement("PRAGMA quick_check(1)") { s in
            guard sqlite3_step(s) == SQLITE_ROW, let result = sqlite3_column_text(s, 0),
                  String(cString: result) == "ok" else { throw DatabaseError.damaged }
        }
        try readNotes()
        if hasImageTables { try readImages() }
    }

    deinit { sqlite3_close(handle) }

    var notebook: Notebook { Notebook(notes: saved) }

    private var failure: DatabaseError {
        .failure(handle.map { String(cString: sqlite3_errmsg($0)) } ?? "无法打开数据库。")
    }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw failure }
    }

    private func statement(_ sql: String, _ block: (OpaquePointer) throws -> Void) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw failure }
        defer { sqlite3_finalize(stmt) }
        try block(stmt)
    }

    private func readNotes() throws {
        try statement("SELECT id, meta, body FROM notes") { stmt in
            while true {
                let result = sqlite3_step(stmt)
                if result == SQLITE_DONE { return }
                guard result == SQLITE_ROW else { throw failure }
                guard let id = sqlite3_column_text(stmt, 0), let meta = sqlite3_column_blob(stmt, 1),
                      sqlite3_column_type(stmt, 2) == SQLITE_BLOB else { throw DatabaseError.damaged }
                var note = try decoder.decode(Note.self, from: Data(bytes: meta, count: Int(sqlite3_column_bytes(stmt, 1))))
                guard !note.isDraft, note.id.uuidString == String(cString: id), saved[note.id] == nil,
                      (note.status == .trash) == (note.trashedAt != nil) else { throw DatabaseError.damaged }
                if let bytes = sqlite3_column_blob(stmt, 2) {
                    let body = Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 2)))
                    guard let decoded = String(data: body, encoding: .utf8) else { throw DatabaseError.damaged }
                    note.text = decoded
                }
                saved[note.id] = note
            }
        }
    }

    private func readImages() throws {
        try statement("""
            SELECT note_id, slot, position, data FROM images
            LEFT JOIN image_positions USING (note_id, slot) ORDER BY note_id, slot
            """) { s in
            while true {
                let result = sqlite3_step(s)
                if result == SQLITE_DONE { return }
                guard result == SQLITE_ROW else { throw failure }
                guard let key = sqlite3_column_text(s, 0), let id = UUID(uuidString: String(cString: key)),
                      saved[id]?.images.count == Int(sqlite3_column_int64(s, 1)),
                      sqlite3_column_type(s, 2) == SQLITE_INTEGER, sqlite3_column_type(s, 3) == SQLITE_BLOB,
                      let bytes = sqlite3_column_blob(s, 3) else { throw DatabaseError.damaged }
                let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(s, 3)))
                saved[id]?.images.append(NoteImage(offset: Int(sqlite3_column_int64(s, 2)), data: data))
            }
        }
        for note in saved.values where !note.images.isEmpty { try validateImages(in: note) }
    }

    private func validateImages(in note: Note) throws {
        let text = note.text as NSString
        var previous = -1
        for image in note.images {
            guard image.offset > previous, image.offset < text.length,
                  text.character(at: image.offset) == 0xFFFC, !image.data.isEmpty else { throw DatabaseError.damaged }
            previous = image.offset
        }
    }

    private func bind(_ data: Data, to stmt: OpaquePointer, at index: Int32) throws {
        let result = data.withUnsafeBytes { bytes in
            data.isEmpty ? sqlite3_bind_zeroblob(stmt, index, 0)
              : sqlite3_bind_blob64(stmt, index, bytes.baseAddress, UInt64(bytes.count),
                                    unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        guard result == SQLITE_OK else { throw failure }
    }

    func save(_ book: Notebook) throws {
        let next = book.notes.filter { !$0.value.isDraft }
        let removed = saved.keys.filter { next[$0] == nil }
        let changed = next.values.filter { saved[$0.id] != $0 }
        if removed.isEmpty && changed.isEmpty { return }
        // Keep v1 readable by older builds until the first successful image
        // save. From then on they must not edit the text without its images.
        let upgrade = !hasImageTables && changed.contains { !$0.images.isEmpty }
        try execute("BEGIN IMMEDIATE")
        do {
            if upgrade {
                try execute("""
                    CREATE TABLE images (
                        note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
                        slot INTEGER NOT NULL, data BLOB NOT NULL, PRIMARY KEY (note_id, slot)
                    );
                    CREATE TABLE image_positions (
                        note_id TEXT NOT NULL, slot INTEGER NOT NULL, position INTEGER NOT NULL,
                        PRIMARY KEY (note_id, slot),
                        FOREIGN KEY (note_id, slot) REFERENCES images(note_id, slot) ON DELETE CASCADE
                    );
                    PRAGMA user_version = 2;
                    """)
            }
            for id in removed {
                try statement("DELETE FROM notes WHERE id = ?") { s in
                    try setID(id, on: s)
                    guard sqlite3_step(s) == SQLITE_DONE else { throw failure }
                }
            }
            for var note in changed {
                let body = note.text
                let replaceBody = saved[note.id]?.text.utf8.elementsEqual(body.utf8) != true
                if !note.images.isEmpty { try validateImages(in: note) }
                note.text = ""
                let sql = replaceBody
                    ? "INSERT INTO notes (id,meta,body) VALUES (?,?,?) ON CONFLICT(id) DO UPDATE SET meta=excluded.meta, body=excluded.body"
                    : "UPDATE notes SET meta=?2 WHERE id=?1"
                try statement(sql) { s in
                    try setID(note.id, on: s)
                    try bind(encoder.encode(note), to: s, at: 2)
                    if replaceBody { try bind(Data(body.utf8), to: s, at: 3) }
                    guard sqlite3_step(s) == SQLITE_DONE, sqlite3_changes(handle) == 1 else { throw failure }
                }
                try saveImages(note.images, for: note.id)
            }
            try execute("COMMIT")
            if upgrade { hasImageTables = true }
            saved = next
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func saveImages(_ images: [NoteImage], for id: UUID) throws {
        let old = saved[id]?.images ?? []
        func write(_ sql: String, slot: Int, bindValue: (OpaquePointer) throws -> Void) throws {
            try statement(sql) { s in
                try setID(id, on: s)
                guard sqlite3_bind_int64(s, 2, Int64(slot)) == SQLITE_OK else { throw failure }
                try bindValue(s)
                guard sqlite3_step(s) == SQLITE_DONE else { throw failure }
            }
        }
        if old.count > images.count {
            try write("DELETE FROM images WHERE note_id = ? AND slot >= ?", slot: images.count) { _ in }
        }
        for (slot, image) in images.enumerated() {
            let previous = slot < old.count ? old[slot] : nil
            if previous?.data != image.data {
                try write("INSERT INTO images VALUES (?,?,?) ON CONFLICT DO UPDATE SET data=excluded.data", slot: slot) { s in
                    try bind(image.data, to: s, at: 3)
                }
            }
            if previous?.offset != image.offset {
                try write("INSERT OR REPLACE INTO image_positions VALUES (?,?,?)", slot: slot) { s in
                    guard sqlite3_bind_int64(s, 3, Int64(image.offset)) == SQLITE_OK else { throw failure }
                }
            }
        }
    }

    private func setID(_ id: UUID, on s: OpaquePointer) throws {
        let result = sqlite3_bind_text(s, 1, id.uuidString, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard result == SQLITE_OK else { throw failure }
    }

    static func recoveryCopy(of file: URL) -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: file.path) else { return nil }
        let folder = file.deletingLastPathComponent().appendingPathComponent("Recovery-\(UUID().uuidString.prefix(8))")
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            for suffix in ["", "-journal", "-wal", "-shm"] {
                let src = URL(fileURLWithPath: file.path + suffix)
                if fm.fileExists(atPath: src.path) { try fm.copyItem(at: src, to: folder.appendingPathComponent(src.lastPathComponent)) }
            }
            return folder
        } catch { return nil }
    }
}

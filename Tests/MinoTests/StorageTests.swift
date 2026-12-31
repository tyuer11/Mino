#if MINO_TEST
import Foundation
import SQLite3

func runStorageTests() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("Mino-storage-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }

    try verifyTextAndExport(in: root)
    try verifySQLiteRollback(in: root)
    try verifyImagePersistence(in: root)
    try verifyDatabaseRecovery(in: root)
    try verifyMeeting(in: root)
    verifyMonitorGeometry()
    print("PASS SQLite round trips, image migration, rollback, recovery, export, meeting states and display geometry")
}

private func fixture(_ text: String, _ paper: Paper = .malt, _ time: Int = 1) -> Note {
    let stamp = Date(timeIntervalSinceReferenceDate: TimeInterval(time))
    var note = Note(paper: paper, created: stamp, modified: stamp)
    note.edit(text, at: stamp)
    return note
}

private func notebook(_ notes: [Note]) -> Notebook {
    Notebook(notes: Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) }))
}

private func verifyTextAndExport(in root: URL) throws {
    let dbURL = root.appendingPathComponent("export.sqlite")
    let output = root.appendingPathComponent("导出")
    let fm = FileManager.default
    try fm.createDirectory(at: output, withIntermediateDirectories: false)
    let sentinel = Data("已有内容".utf8)
    let existing = output.appendingPathComponent("重名.txt")
    try sentinel.write(to: existing)

    let one = fixture("重名\n第一张", .malt, 1)
    var two = fixture("重名\n第二张", .mint, 2)
    two.status = .hidden
    var empty = fixture("曾有内容", .peach, 3)
    empty.edit("", at: Date(timeIntervalSinceReferenceDate: 13))
    empty.status = .closed
    precondition(!empty.isDraft && empty.title == "无标题便签")
    let special = fixture("\r\n  ../中文:工作\\周记🤝🏿\t..\n\n  正文\u{0}结束  \n", .mist, 4)
    precondition(special.summary == "正文\u{0}结束")
    let clean = NoteExport.filename(for: special)
    precondition(clean.contains("中文") && clean.contains("🤝🏿") && !clean.hasPrefix("."))
    precondition(!clean.contains("/") && !clean.contains(":") && !clean.contains("\\") && !clean.contains("\t"))
    let long = fixture(String(repeating: "薄荷👩🏽‍💻", count: 80), .lilac, 5)
    let stem = NoteExport.filename(for: long)
    precondition(!stem.isEmpty && stem.utf8.count <= 205 && long.title.hasPrefix(stem))
    let valid = [one, two, empty, special, long]
    precondition(Set(valid.map(\.paper)) == Set(Paper.allCases))
    let removed = fixture("不可导出", .mint, 6)
    let blank = fixture(" \t\r\n　")
    precondition(blank.isDraft)
    var notes = notebook(valid + [removed, blank])
    notes.dismiss(removed.id, to: .trash)
    let db = try Database(file: dbURL)
    precondition(db.isNew)
    try db.save(notes)
    let reopened = try Database(file: dbURL)
    let stored = reopened.notebook
    precondition(!reopened.isNew && stored.notes.count == 6 && !stored.notes.values.contains(where: \.isDraft))
    precondition(stored.notes[removed.id]?.status == .trash)
    for note in valid {
        precondition(stored.notes[note.id] == note)
        precondition(stored.notes[note.id]?.text.utf8.elementsEqual(note.text.utf8) == true)
    }
    let failures = NoteExport.write(notes.ordered, to: root.appendingPathComponent("missing"))
    precondition(Set(failures.map(\.id)) == Set(valid.map(\.id)))
    let retry = NoteExport.write(notes.ordered, to: output)
    precondition(retry.isEmpty)
    let urls = try fm.contentsOfDirectory(at: output, includingPropertiesForKeys: nil)
    let payloads = try urls.map { try Data(contentsOf: $0) }
    precondition(urls.count == valid.count + 1 && urls.allSatisfy { $0.pathExtension == "txt" })
    precondition(Set(urls.map(\.lastPathComponent)).isSuperset(of: ["重名 (2).txt", "重名 (3).txt", "无标题便签.txt"]))
    let untouched = try Data(contentsOf: existing)
    precondition(untouched == sentinel)
    for note in valid { precondition(payloads.contains(Data(note.text.utf8))) }
}

// Inject errors using a second connection, with no changes to the production data layer.
private func runSQL(_ sql: String, in file: URL) throws {
    var connection: OpaquePointer?
    defer { sqlite3_close(connection) }
    guard sqlite3_open_v2(file.path, &connection, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK,
          sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK else {
        throw DatabaseError.failure(connection.map { String(cString: sqlite3_errmsg($0)) } ?? "Test SQL failed")
    }
}

private func verifySQLiteRollback(in root: URL) throws {
    let file = root.appendingPathComponent("atomic.sqlite")
    let db = try Database(file: file)
    var a = fixture("原始文本", .malt, 1)
    let b = fixture("接下来要删除", .mint, 2)
    let original = notebook([a, b])
    try db.save(original)
    let later = Date(timeIntervalSinceReferenceDate: 10)
    a.edit(a.text, at: later)
    precondition(a.modified == original.notes[a.id]?.modified)
    a.isPinned = true
    a.placement = Placement(display: "external", x: 20, y: 40, width: 315, height: 215)
    try runSQL("""
        CREATE TRIGGER reject_body BEFORE UPDATE OF body ON notes
        BEGIN SELECT RAISE(ABORT, 'injected test failure'); END;
        """, in: file)
    let moved = notebook([a, b])
    try db.save(moved) // Metadata-only write must not touch the body column.
    precondition(moved.ordered.first?.id == b.id && a.modified == original.notes[a.id]?.modified)
    a.edit("最后一句👋", at: later)
    let changed = notebook([a])
    do {
        try db.save(changed) // The DELETE succeeds before this UPDATE is forced to fail.
        preconditionFailure("Unexpectedly committed a partial transaction")
    } catch DatabaseError.failure(let message) {
        precondition(message.contains("injected test failure"))
    }
    let afterFailure = try Database(file: file).notebook
    precondition(db.notebook.notes == moved.notes && afterFailure.notes == moved.notes)
    try runSQL("DROP TRIGGER reject_body", in: file)
    try db.save(changed)
    let afterRetry = try Database(file: file).notebook
    precondition(afterRetry.notes == changed.notes && afterRetry.notes[a.id]?.modified == later)
}

private func verifyImagePersistence(in root: URL) throws {
    let file = root.appendingPathComponent("images.sqlite")
    func expect(_ sql: String, _ value: Int32) throws {
        var connection: OpaquePointer?
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt); sqlite3_close(connection) }
        guard sqlite3_open_v2(file.path, &connection, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_prepare_v2(connection, sql, -1, &stmt, nil) == SQLITE_OK,
              sqlite3_step(stmt) == SQLITE_ROW else { throw DatabaseError.failure(sql) }
        precondition(sqlite3_column_int(stmt, 0) == value, sql)
    }
    let legacy = fixture("旧文字\u{FFFC}保留")
    try Database(file: file).save(notebook([legacy]))
    try expect("PRAGMA user_version", 1)
    let db = try Database(file: file)
    let first = Data(repeating: 0xAB, count: 16384)
    let second = Data([0, 0xFF, 0x80])
    var note = Note()
    note.edit(NoteContent(text: "\u{FFFC}\u{FFFC}", images: [
        NoteImage(offset: 0, data: first), NoteImage(offset: 1, data: second)
    ]))
    precondition(!note.isDraft)
    let added = notebook([legacy, note])
    try runSQL("CREATE TRIGGER fail_insert BEFORE INSERT ON notes BEGIN SELECT RAISE(ABORT, 'insert failed'); END", in: file)
    do {
        try db.save(added)
        preconditionFailure("Failed first image did not roll back the upgrade")
    } catch DatabaseError.failure(let message) { precondition(message.contains("insert failed")) }
    try expect("PRAGMA user_version", 1)
    try runSQL("DROP TRIGGER fail_insert", in: file)
    try db.save(added)
    try expect("PRAGMA user_version", 2)
    try expect("SELECT COUNT(*) FROM notes WHERE LENGTH(meta) >= 16384", 0)
    let reopened = try Database(file: file)
    precondition(reopened.notebook.notes == added.notes)

    try runSQL("""
        CREATE TRIGGER reject_image BEFORE UPDATE OF data ON images
        BEGIN SELECT RAISE(ABORT, 'image changed'); END;
        """, in: file)
    note.isPinned = true
    try reopened.save(notebook([legacy, note]))
    note.text = "🌿" + note.text
    note.images[0].offset = 2
    note.images[1].offset = 3
    let shifted = notebook([legacy, note])
    try reopened.save(shifted)
    note.images[0] = NoteImage(offset: 2, data: second)
    note.text += "后缀"
    do {
        try reopened.save(notebook([legacy, note]))
        preconditionFailure("Image write failure did not roll back text")
    } catch DatabaseError.failure(let message) { precondition(message.contains("image changed")) }
    let rolledBack = try Database(file: file).notebook
    precondition(reopened.notebook.notes == shifted.notes && rolledBack.notes == shifted.notes)
    try runSQL("DROP TRIGGER reject_image", in: file)
    note.text = shifted.notes[note.id]!.text // Replacement at the same offset with identical text.
    try reopened.save(notebook([legacy, note]))
    let replaced = try Database(file: file).notebook
    precondition(replaced.notes[note.id] == note)

    note.images.removeLast()
    note.text.removeLast()
    var remaining = notebook([legacy, note])
    remaining.dismiss(note.id, to: .trash)
    try reopened.save(remaining)
    let trashed = try Database(file: file).notebook
    precondition(trashed.notes == remaining.notes)
    try runSQL("UPDATE image_positions SET position=100000", in: file)
    do {
        _ = try Database(file: file)
        preconditionFailure("Invalid image position reached the editor")
    } catch DatabaseError.damaged {}
    try runSQL("UPDATE image_positions SET position=2", in: file)
    remaining.erase(note.id)
    try reopened.save(remaining)
    try expect("SELECT COUNT(*) FROM images", 0)
    try expect("SELECT COUNT(*) FROM image_positions", 0)
}

private func verifyDatabaseRecovery(in root: URL) throws {
    let file = root.appendingPathComponent("corrupt.sqlite")
    let original = Data("损坏的 SQLite 测试数据".utf8)
    try original.write(to: file)
    do {
        _ = try Database(file: file)
        preconditionFailure("Existing damaged database replaced")
    } catch is DatabaseError {}
    let sidecar = URL(fileURLWithPath: file.path + "-journal")
    try Data([0x01, 0x80, 0xff]).write(to: sidecar)
    guard let folder = Database.recoveryCopy(of: file) else { preconditionFailure("No recovery copy") }
    precondition(folder.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path)
    for source in [file, sidecar] {
        let untouched = try Data(contentsOf: source)
        let duplicate = try Data(contentsOf: folder.appendingPathComponent(source.lastPathComponent))
        precondition(untouched == duplicate && (source != file || untouched == original))
    }
    let future = root.appendingPathComponent("future.sqlite")
    _ = try Database(file: future)
    try runSQL("PRAGMA user_version = 42", in: future)
    let before = try Data(contentsOf: future)
    do {
        _ = try Database(file: future)
        preconditionFailure("Unexpectedly opened a newer version")
    } catch DatabaseError.incompatible {}
    let after = try Data(contentsOf: future)
    precondition(before == after)

    // The SQLite container may be healthy even though the text in one row is not.
    let invalidBody = root.appendingPathComponent("invalid-utf8.sqlite")
    try Database(file: invalidBody).save(notebook([fixture("原文")]))
    try runSQL("UPDATE notes SET body = x'80FF'", in: invalidBody)
    let corruptBytes = try Data(contentsOf: invalidBody)
    do {
        _ = try Database(file: invalidBody)
        preconditionFailure("Invalid UTF-8 was silently discarded")
    } catch DatabaseError.damaged {}
    let retained = try Data(contentsOf: invalidBody)
    precondition(corruptBytes == retained)
}

private func verifyMeeting(in root: URL) throws {
    var a = fixture("A", .malt, 1)
    a.isPinned = true
    let b = fixture("B", .mint, 2)
    var c = fixture("C", .mist, 3)
    c.isFolded = true
    let d = fixture("D", .peach, 4)
    let e = fixture("E", .lilac, 5)
    var book = notebook([a, b, c, d, Note()])
    for item in [a, b, c] { book.raise(item.id) }
    book.dismiss(d.id, to: .closed)
    func expect(_ open: [Note], _ hidden: [Note]) {
        precondition(Set(book.visible.map(\.id)) == Set(open.map(\.id)))
        precondition(book.hiddenCount == hidden.count && hidden.allSatisfy { book.notes[$0.id]?.status == .hidden })
        precondition(book.notes[d.id]?.status == .closed)
    }
    book.hide(keeping: a.id)
    expect([a], [b, c])
    precondition(!book.notes.values.contains(where: \.isDraft))
    book.hide(keeping: nil)
    book.hide(keeping: nil)
    expect([], [a, b, c])
    let file = root.appendingPathComponent("meeting.sqlite")
    try Database(file: file).save(book)
    book = try Database(file: file).notebook
    expect([], [a, b, c])
    var all = book
    all.restoreHidden()
    precondition(all.visible.map(\.id) == [a.id, b.id, c.id] && all.notes[c.id]?.isFolded == true)
    book.open(b.id)
    expect([b], [a, c])
    book.dismiss(c.id, to: .trash)
    book.open(c.id)
    book.notes[e.id] = e
    book.raise(e.id)
    expect([b, e], [a])
    var undo = book
    undo.restoreDeleted(c.id, undoOpen: true)
    precondition(undo.notes[c.id]?.status == .closed)
    book.restoreHidden()
    expect([a, b, e], [])
    precondition(book.notes[a.id]?.isPinned == true && book.notes[c.id]?.status == .trash)
    book.restoreDeleted(c.id)
    precondition(book.notes[c.id]?.status == .closed && book.notes[c.id]?.trashedAt == nil)
    book.open(c.id)
    precondition(book.notes[c.id]?.isFolded == false)
    book.dismiss(c.id, to: .trash)
    book.erase(nil)
    precondition(book.notes.count == 4 && book.notes[c.id] == nil)
}

private func verifyMonitorGeometry() {
    let left = Monitor(name: "left", area: CGRect(x: -1920, y: 80, width: 1920, height: 1080))
    let main = Monitor(name: "main", area: CGRect(x: 0, y: 24, width: 1280, height: 720))
    let original = CGRect(x: -435, y: 132, width: 396, height: 312)
    let saved = left.placement(original)
    precondition(saved.display == "left" && left.frame(for: saved, folded: false) == original)
    let collapsed = left.frame(for: saved, folded: true)
    precondition(collapsed.size == Note.ballSize && collapsed.midX == original.midX && collapsed.midY == original.midY)
    precondition(left.placement(ofBall: collapsed, restoring: saved) == saved)
    let atEdge = main.ballFrame(centeredAt: CGPoint(x: main.area.maxX, y: main.area.minY))
    let movedBall = main.placement(ofBall: atEdge, restoring: saved)
    precondition(main.frame(for: movedBall, folded: true) == atEdge && main.area.contains(atEdge))
    let restored = main.frame(for: movedBall, folded: false)
    precondition(restored.size == original.size && main.area.contains(restored))
    let fallback = main.frame(for: saved, folded: false)
    precondition(main.area.contains(fallback) && left.frame(for: saved, folded: false) == original)
    let moved = main.placement(fallback.offsetBy(dx: -24, dy: 20))
    precondition(moved.display == "main" && main.frame(for: moved, folded: false).minX == fallback.minX - 24)
    let huge = Placement(display: "left", x: -4000, y: 6000, width: 3000, height: 2000)
    precondition(main.frame(for: huge, folded: false) == main.area)
    let pointer = CGPoint(x: -1100, y: 860)
    let ball = Monitor.dropFrame(at: pointer, size: CGSize(width: 68, height: 68))
    precondition(ball.midX == pointer.x && ball.midY == pointer.y)
    let landing = left.dropped(at: pointer, restoring: moved)
    let opened = left.frame(for: landing, folded: false)
    precondition(landing.display == "left" && opened.midX == ball.midX && opened.midY == ball.midY)
    precondition(opened.size == fallback.size)
    let odd = left.placement(CGRect(x: -1600, y: 200, width: 413, height: 307))
    let centered = left.frame(for: left.dropped(at: pointer, restoring: odd), folded: false)
    precondition(abs(centered.midX - pointer.x) <= 0.5 && abs(centered.midY - pointer.y) <= 0.5)
    let drawer = CGRect(x: -330, y: 340, width: 320, height: 560)
    let displays = [(frame: left.area.insetBy(dx: 0, dy: -80), area: left.area),
                    (frame: main.area.insetBy(dx: 0, dy: -24), area: main.area)]
    for point in [pointer, CGPoint(x: -1, y: 0), CGPoint(x: -1920, y: 1240), CGPoint(x: -960, y: 112)] {
        precondition(Monitor.displayIndex(at: point, in: displays) == 0)
        for previous in [nil, odd, huge] {
            let dropped = left.dropped(at: point, restoring: previous)
            let final = left.frame(for: dropped, folded: false)
            let preview = Monitor.previewCenter(at: point, restoring: previous, in: left.area, sidebar: drawer)
            precondition(left.area.contains(final) && preview == CGPoint(x: final.midX, y: final.midY))
        }
    }
    // An oversized note must already be centered when crossing the drawer edge.
    let inside = CGPoint(x: drawer.minX + 0.5, y: drawer.midY)
    let before = Monitor.previewCenter(at: inside, restoring: huge, in: left.area, sidebar: drawer)
    precondition(abs(before.x - left.area.midX) < 0.2)
    let initial = main.newFrame(avoiding: [])
    precondition(initial.midX == main.area.midX && initial.midY == main.area.midY)
    let nearby = main.newFrame(avoiding: [(initial, true)])
    precondition(main.area.contains(nearby) && !initial.intersects(nearby))
    let sandwich = [(CGRect(x: 0, y: 344, width: 1280, height: 400), true),
                    (CGRect(x: 0, y: 24, width: 1280, height: 240), true)]
    let gap = main.newFrame(avoiding: sandwich)
    precondition(gap.maxY <= 344 && gap.maxY - 75 >= 264)
    let small = Monitor(name: "small", area: CGRect(x: 0, y: 0, width: 340, height: 400))
    let pinned = CGRect(x: 0, y: 0, width: 340, height: 275)
    let partial = small.newFrame(avoiding: [(pinned, true)])
    precondition(small.area.contains(partial) && partial.maxY - 75 >= pinned.maxY)
}
#endif

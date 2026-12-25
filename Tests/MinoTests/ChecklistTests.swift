#if MINO_TEST
import AppKit

private struct ChecklistFailure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String, line: Int = #line) { description = "Checklist L\(line): \(message)" }
}

private func expectChecklist(_ condition: Bool, _ message: String, line: Int = #line) throws {
    if !condition { throw ChecklistFailure(message, line: line) }
}

/// Use the real text system and the window's undo manager, without showing the
/// panel, activating the app, sending desktop input or touching the pasteboard.
@MainActor
private func withChecklistEditor(_ text: String, _ exercise: (NoteEditor, () -> Note) throws -> Void) throws {
    var note = Note(text: text, isDraft: text.isEmpty)
    let actions = NoteActions(changed: { note.edit($0) }, togglePin: {}, toggleFold: {}, close: {},
                              more: { _ in }, moved: {}, retry: {}, saveAs: {}, focused: {})
    let window = NoteWindow(note: note, actions: actions)
    window.alphaValue = 0
    defer { window.orderOut(nil) }
    window.focusEditor()
    guard let editor = window.firstResponder as? NoteEditor else { throw ChecklistFailure("Editor missing") }
    try exercise(editor, { note })
}

@MainActor
func testChecklist() throws {
    let plain = Note(text: "一段普通文字\n在句中使用 ☑ 符号", isDraft: false)
    try expectChecklist(plain.checklistProgress == nil, "An inline symbol is not a task")
    let sample = Note(text: "☑ 发布 👩🏽‍💻\r\n\r\n☐ 安排回访\r\n说明", isDraft: false)
    try expectChecklist(sample.title == "发布 👩🏽‍💻" && sample.summary == "安排回访", "Title or summary leaked a marker")
    try expectChecklist(sample.checklistProgress?.completed == 1 && sample.checklistProgress?.total == 2,
                        "Count only the two tasks, including completed rows")

    // A caret in a numbered paragraph expands to the contiguous list. Preserve
    // both CRLF and the position relative to the contents, even after an emoji.
    try withChecklistEditor("工作\r\n①设计👩🏽‍💻\r\n② 同步进度\r\n说明") { editor, note in
        let location = (editor.string as NSString).range(of: "进度").location
        editor.setSelectedRange(NSRange(location: location, length: 0))
        editor.toggleChecklist()
        let expected = "工作\r\n☐ 设计👩🏽‍💻\r\n☐ 同步进度\r\n说明"
        let newLocation = (expected as NSString).range(of: "进度").location
        try expectChecklist(editor.string.utf8.elementsEqual(expected.utf8) && note().summary == "设计👩🏽‍💻",
                            "Automatic conversion changed line endings or neighboring text")
        try expectChecklist(editor.selectedRange() == NSRange(location: newLocation, length: 0),
                            "Caret moved while replacing a shorter number prefix")
    }

    try withChecklistEditor("☑ 备份\n核对\n\n不要修改") { editor, note in
        let selection = (editor.string as NSString).range(of: "☑ 备份\n核对\n\n")
        editor.setSelectedRange(selection)
        editor.toggleChecklist()
        try expectChecklist(editor.string == "☑ 备份\n☐ 核对\n\n不要修改" &&
                            note().checklistProgress?.completed == 1 && note().checklistProgress?.total == 2,
                            "Mixed conversion reset an existing check or crossed the selection boundary")
        editor.selectAll(nil)
        editor.toggleCompletion()
        try expectChecklist(editor.string == "☑ 备份\n☑ 核对\n\n不要修改",
                            "Completion should leave ordinary paragraphs alone")
    }

    let original = "① 整理资料📚\n② 确认时间👨‍👩‍👧\n保留原文"
    let tasks = "☐ 整理资料📚\n☐ 确认时间👨‍👩‍👧\n保留原文"
    try withChecklistEditor(original) { editor, note in
        guard let undo = editor.undoManager else { throw ChecklistFailure("No window undo manager") }
        undo.removeAllActions()
        @MainActor func selectItems() {
            let suffix = (editor.string as NSString).range(of: "\n保留原文")
            editor.setSelectedRange(NSRange(location: 0, length: suffix.location))
        }
        selectItems()
        editor.toggleChecklist()
        try expectChecklist(editor.string == tasks && note().text == tasks, "Numbered rows did not convert together")
        try expectChecklist(undo.canUndo, "Checklist action missing from Undo")
        undo.undo()
        try expectChecklist(editor.string == original && note().text == original, "Undo must restore numbering and text")
        try expectChecklist(undo.canRedo, "No Redo after conversion")
        undo.redo()
        try expectChecklist(editor.string == tasks && note().text == tasks, "Redo lost markers")
        selectItems()
        editor.toggleCompletion()
        let done = tasks.replacingOccurrences(of: "☐ ", with: "☑ ")
        try expectChecklist(editor.string == done && note().checklistProgress?.completed == 2, "Complete selection")
        selectItems()
        editor.toggleCompletion()
        try expectChecklist(editor.string == tasks && note().checklistProgress?.completed == 0, "Reopen selection")
        selectItems()
        editor.toggleChecklist()
        try expectChecklist(editor.string == "整理资料📚\n确认时间👨‍👩‍👧\n保留原文" && note().checklistProgress == nil,
                            "Removing a list changed its body")
    }

    try withChecklistEditor("上文🌸\n联系客户\n下文") { editor, note in
        let offset = "上文🌸\n联系".utf16.count
        editor.setSelectedRange(NSRange(location: offset, length: 0))
        editor.toggleChecklist()
        try expectChecklist(editor.string == "上文🌸\n☐ 联系客户\n下文", "Caret must affect only the current row")
        editor.setSelectedRange(NSRange(location: offset + 2, length: 0))
        editor.toggleCompletion()
        try expectChecklist(note().text == "上文🌸\n☑ 联系客户\n下文", "Current task not checked")
        editor.setSelectedRange(NSRange(location: "上文🌸\n☑ ".utf16.count, length: 0))
        editor.deleteBackward(nil)
        try expectChecklist(editor.string == "上文🌸\n联系客户\n下文" && note().checklistProgress == nil,
                            "Backspace after the checkbox must remove the whole prefix only")
    }

    try withChecklistEditor("") { editor, note in
        editor.toggleChecklist()
        try expectChecklist(editor.string == "☐ " && note().isDraft &&
                            editor.selectedRange() == NSRange(location: 2, length: 0),
                            "Blank checklist must put the caret after the marker")
        let replaceMarked = NSRange(location: NSNotFound, length: 0)
        let beforeComposition = note().text
        editor.setMarkedText("hui", selectedRange: NSRange(location: 3, length: 0), replacementRange: replaceMarked)
        let composing = editor.string
        editor.toggleChecklist()
        editor.toggleCompletion()
        try expectChecklist(editor.hasMarkedText() && editor.string == composing && note().text == beforeComposition,
                            "Formatting changed uncommitted input")
        editor.insertText("会后整理📝", replacementRange: replaceMarked)
        try expectChecklist(!editor.hasMarkedText() && note().text == "☐ 会后整理📝", "IME candidate was lost")
        editor.toggleCompletion()
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        editor.insertNewline(nil)
        try expectChecklist(editor.string == "☑ 会后整理📝\n☐ " && editor.selectedRange().location == editor.string.utf16.count,
                            "Return after a completed task must start an unchecked item")
        editor.insertNewline(nil)
        try expectChecklist(editor.string == "☑ 会后整理📝\n", "Return on an empty item must exit the list")
        editor.toggleChecklist()
        editor.insertText("安排回访", replacementRange: editor.selectedRange())
        try expectChecklist(editor.string == "☑ 会后整理📝\n☐ 安排回访" && note().text == editor.string,
                            "The last empty paragraph was not editable")
        try verifySavedChecklist(note())
    }
    try withChecklistEditor("清单\n① 购买郁金香\n② 整理收据") { editor, note in
        guard let window = editor.window, let content = window.contentView, let manager = editor.layoutManager,
              let button = content.subviews.first(where: { $0.identifier?.rawValue == "Mino.Checklist" }) as? NSButton
        else { throw ChecklistFailure("Missing note controls") }
        content.layoutSubtreeIfNeeded()
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        button.performClick(nil)
        try expectChecklist(note().text == "清单\n☐ 购买郁金香\n☐ 整理收据", "Footer click did not convert the numbered group")
        let position = editor.selectedRange()
        @MainActor func clickMarker(at offset: Int) throws {
            let glyph = manager.glyphIndexForCharacter(at: offset)
            let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let point = NSPoint(x: editor.textContainerOrigin.x + 8, y: editor.textContainerOrigin.y + line.midY)
            let local = editor.convert(point, to: nil)
            @MainActor func mouse(_ type: NSEvent.EventType, dx: CGFloat = 0) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: NSPoint(x: local.x + dx, y: local.y), modifierFlags: [],
                                   timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                   context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            }
            let original = NSCursor.current
            defer { original.set() }
            let text = editor.string
            let selection = editor.selectedRange()
            for x: CGFloat in [0, 10, -10] {
                editor.mouseMoved(with: mouse(.mouseMoved, dx: x))
                try expectChecklist(NSCursor.current == NSCursor.pointingHand, "Checkbox should show the pointing hand")
            }
            // Repaint just the checkbox. The halo reaches beyond the text
            // container on the left, even though the ring itself fits inside.
            let region = NSRect(x: point.x - 11, y: floor(point.y) - 11, width: 22, height: 22)
            guard let bitmap = editor.bitmapImageRepForCachingDisplay(in: region) else {
                throw ChecklistFailure("Unable to capture checkbox hover")
            }
            editor.cacheDisplay(in: region, to: bitmap)
            let inset = bitmap.pixelsWide / 16, y = bitmap.pixelsHigh / 2
            let left = bitmap.colorAt(x: inset, y: y)?.alphaComponent ?? 0
            let right = bitmap.colorAt(x: bitmap.pixelsWide - 1 - inset, y: y)?.alphaComponent ?? 0
            try expectChecklist(left > 0.05 && abs(left - right) < 0.02, "Clipped checkbox hover halo")
            editor.mouseMoved(with: mouse(.mouseMoved, dx: 35))
            try expectChecklist(NSCursor.current == NSCursor.iBeam, "Returning to text should restore the I-beam")
            try expectChecklist(editor.string == text && editor.selectedRange() == selection,
                                "Hovering changed the task or insertion point")
            NSApp.postEvent(mouse(.leftMouseUp), atStart: true)
            editor.mouseDown(with: mouse(.leftMouseDown))
            _ = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true)
        }
        try clickMarker(at: 3)
        try expectChecklist(note().text == "清单\n☑ 购买郁金香\n☐ 整理收据" && editor.selectedRange() == position,
                            "Mouse check changed caret or wrong line")
        try expectChecklist((editor.textStorage?.attribute(.strikethroughStyle, at: 6, effectiveRange: nil) as? Int) == 1,
                            "Completed row has no strikethrough")
        try clickMarker(at: 3)
        try expectChecklist(note().checklistProgress?.completed == 0, "A completed row could not be unchecked")
        editor.setSelectedRange(NSRange(location: 5, length: 0))
        editor.moveLeft(nil)
        try expectChecklist(editor.selectedRange().location == 2, "Left arrow stopped inside a checkbox")
        editor.moveRight(nil)
        try expectChecklist(editor.selectedRange().location == 5, "Right arrow stopped inside a checkbox")
        let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                     timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                     characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        try expectChecklist(window.performKeyEquivalent(with: enter) && note().checklistProgress?.completed == 1,
                            "Command Return did not toggle the current task")

        let rows = (1...80).map { "☐ 第\($0)项需要先确认客户预约的时间，之后再联系相应的负责人安排会议室。" }
        editor.insertText(rows.joined(separator: "\n"), replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        editor.scrollRangeToVisible(editor.selectedRange())
        let last = editor.string.utf16.count - rows.last!.utf16.count
        try clickMarker(at: last)
        try expectChecklist(note().text.hasSuffix("☑ " + rows.last!.dropFirst(2)) && note().checklistProgress?.completed == 1,
                            "Wrong hit target after wrapping and scrolling")
    }
    print("PASS checkbox cursor, list conversion, completion, Undo/Redo, IME, Return, Backspace and storage")
}

private func verifySavedChecklist(_ note: Note) throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("MinoChecklist-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("test.sqlite")
    let db = try Database(file: url)
    var book = Notebook(notes: [note.id: note])
    book.dismiss(note.id, to: .closed)
    try db.save(book)
    book = try Database(file: url).notebook
    try expectChecklist(book.notes[note.id]?.status == .closed, "Closed task was not retained")
    book.open(note.id)
    book.dismiss(note.id, to: .trash)
    try db.save(book)
    book.restoreDeleted(note.id)
    book.open(note.id)
    try db.save(book)
    guard let result = try Database(file: url).notebook.notes[note.id] else {
        throw ChecklistFailure("No note after restoration")
    }
    try expectChecklist(result.text.utf8.elementsEqual(note.text.utf8) && result.modified == note.modified,
                        "Close and restore changed task text or timestamp")
    try expectChecklist(result.title == "会后整理📝" && result.summary == "安排回访" &&
                        result.checklistProgress?.completed == 1 && result.checklistProgress?.total == 2,
                        "Derived task metadata did not survive reopening")
}
#endif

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
private func withChecklistEditor(_ text: String, images: [NoteImage] = [],
                                 _ exercise: (NoteEditor, () -> Note) throws -> Void) throws {
    var note = Note(text: text, images: images, isDraft: text.isEmpty)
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
        try expectChecklist(editor.string == "☐ 核对\n☑ 备份\n\n不要修改" &&
                            note().checklistProgress?.completed == 1 && note().checklistProgress?.total == 2,
                            "Mixed conversion reset an existing check or crossed the selection boundary")
        editor.selectAll(nil)
        editor.toggleCompletion()
        try expectChecklist(editor.string == "☑ 核对\n☑ 备份\n\n不要修改",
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
        editor.insertText("安排", replacementRange: editor.selectedRange())
        editor.setMarkedText("hui", selectedRange: NSRange(location: 3, length: 0), replacementRange: replaceMarked)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.9))
        try expectChecklist(editor.hasMarkedText() && note().text == "☑ 会后整理📝\n☐ 安排",
                            "The pending move disturbed an IME candidate")
        editor.insertText("回访", replacementRange: replaceMarked)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.9))
        try expectChecklist(editor.string == "☐ 安排回访\n☑ 会后整理📝" && note().text == editor.string &&
                            editor.selectedRange().location == "☐ 安排回访".utf16.count,
                            "Committed text and caret did not move above completed tasks after a pause")
        try verifySavedChecklist(note())
    }
    try testChecklistOrder()
    try testChecklistImages()
    try testChecklistMotion()
    try withChecklistEditor("清单\n① 购买郁金香\n② 整理收据") { editor, note in
        guard let window = editor.window, let content = window.contentView, let manager = editor.layoutManager,
              let button = content.subviews.first(where: { $0.identifier?.rawValue == "Mino.Checklist" }) as? NSButton
        else { throw ChecklistFailure("Missing note controls") }
        content.layoutSubtreeIfNeeded()
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        button.performClick(nil)
        try expectChecklist(note().text == "清单\n☐ 购买郁金香\n☐ 整理收据", "Footer click did not convert the numbered group")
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
        let moved = "清单\n☐ 整理收据\n".utf16.count
        try expectChecklist(note().text == "清单\n☐ 整理收据\n☑ 购买郁金香" &&
                            editor.selectedRange() == NSRange(location: moved - 1, length: 0),
                            "Mouse check moved the wrong line or detached the caret from its task")
        try expectChecklist((editor.textStorage?.attribute(.strikethroughStyle, at: moved + 2, effectiveRange: nil) as? Int) == 1,
                            "Completed row has no strikethrough")
        try clickMarker(at: moved)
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
    print("PASS checkbox cursor, list conversion, stable ordering, row motion, Undo/Redo, IME, Return, Backspace and storage")
}

@MainActor
private func testChecklistImages() throws {
    func png(_ pixel: [UInt8]) -> Data {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 4, bitsPerPixel: 32)!
        bitmap.bitmapData!.update(from: pixel, count: 4)
        return bitmap.representation(using: .png, properties: [:])!
    }
    let red = png([255, 0, 0, 255]), blue = png([0, 0, 255, 255])
    func images(_ text: String, _ data: [Data]) -> [NoteImage] {
        let offsets = text.utf16.enumerated().filter { $0.element == 0xFFFC }.map(\.offset)
        return zip(offsets, data).map { NoteImage(offset: $0, data: $1) }
    }
    let item = "📌\u{FFFC}"
    let numbered = "1. \(item)\r\n2. \(item)\n3. 下文"
    let tasks = "☐ \(item)\r\n☐ \(item)\n☐ 下文"
    let sorted = "☐ \(item)\r\n☐ 下文\n☑ \(item)"
    try withChecklistEditor(numbered, images: images(numbered, [red, blue])) { editor, note in
        editor.selectAll(nil)
        editor.toggleChecklist()
        let original = NoteContent(text: tasks, images: images(tasks, [red, blue]))
        try expectChecklist(note().content == original, "Converting numbers lost an image between prefixes")
        guard let undo = editor.undoManager else { throw ChecklistFailure("No undo manager") }
        undo.removeAllActions()
        editor.setSelectedRange(NSRange(location: 2, length: 0))
        editor.toggleCompletion()
        let moved = NoteContent(text: sorted, images: images(sorted, [blue, red]))
        try expectChecklist(note().content == moved, "Images did not follow their own duplicate tasks")
        undo.undo()
        try expectChecklist(note().content == original, "Undo lost a moved image")
        undo.redo()
        try expectChecklist(note().content == moved, "Redo lost a moved image")
        editor.setSelectedRange(NSRange(location: (sorted as NSString).range(of: "\n☑").location, length: 0))
        editor.insertNewline(nil)
        editor.insertNewline(nil)
        try expectChecklist(note().text == sorted + "\n" && note().images == moved.images,
                            "Exiting a list lost the completed task's image")
    }

    let legacy = "☑ \(item)\r\n☐ \(item)\n☐ 下文"
    try withChecklistEditor(legacy, images: images(legacy, [red, blue])) { editor, note in
        editor.commitText()
        try expectChecklist(editor.string == sorted && note().text == legacy, "Opening a list wrote it back")
        editor.insertText("!", replacementRange: NSRange(location: sorted.utf16.count, length: 0))
        try expectChecklist(note().images == images(sorted, [blue, red]), "Opening split images from their rows")
    }

    let titled = "今日安排\n" + tasks
    try withChecklistEditor(titled, images: images(titled, [red, blue])) { editor, note in
        editor.insertText("今", replacementRange: NSRange(location: 0, length: 4))
        try expectChecklist(note().images == images("今\n" + tasks, [red, blue]), "Restyling a shorter heading lost an image")
        editor.insertText("☑", replacementRange: NSRange(location: 2, length: 1))
        editor.finishChecklistInput()
        try expectChecklist(note().content == NoteContent(text: "今\n" + sorted, images: images("今\n" + sorted, [blue, red])),
                            "Delayed reordering detached images from tasks")
    }
}

@MainActor
private func testChecklistMotion() throws {
    let wrapped = String(repeating: "核对方案", count: 6)
    try withChecklistEditor("☐ \(wrapped)\n☐ 回访\n☑ 记录") { editor, note in
        guard let window = editor.window else { throw ChecklistFailure("Missing note window") }
        window.orderFront(nil) // Transparent, without taking keyboard focus.
        window.contentView?.layoutSubtreeIfNeeded()
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let line = Checklist.Line(editor.string as NSString, at: 0)
        editor.setCompletion([line])
        try expectChecklist(note().text == "☐ 回访\n☑ \(wrapped)\n☑ 记录", "Animation delayed the actual edit")
        if reduced {
            try expectChecklist(editor.checklistMotion == nil, "Reduce Motion was ignored")
        } else {
            guard let motion = editor.checklistMotion,
                  let checked = motion.slices.first(where: \.foreground),
                  let other = motion.slices.first(where: { !$0.foreground }) else {
                throw ChecklistFailure("Missing completion animation")
            }
            try expectChecklist(checked.offset == -other.frame.height && other.offset == checked.frame.height &&
                                checked.frame.height > other.frame.height, "Wrapped rows must move by their actual heights")
        }
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        editor.insertNewline(nil)
        try expectChecklist(editor.checklistMotion == nil, "Typing did not interrupt the previous move")
        editor.insertText("新任务", replacementRange: editor.selectedRange())
        editor.finishChecklistInput()
        try expectChecklist(note().text == "☐ 回访\n☐ 新任务\n☑ \(wrapped)\n☑ 记录", "New item not committed immediately")
        if !reduced {
            guard let new = editor.checklistMotion?.slices.first(where: \.foreground) else {
                throw ChecklistFailure("Missing new-item animation")
            }
            let middle = new.position(at: 0.5, in: editor.visibleRect)
            try expectChecklist(new.frame.minY < middle.minY && middle.minY < new.frame.minY + new.offset,
                                "New task should slide up from its previous position")
            let deadline = Date(timeIntervalSinceNow: 1.5)
            while editor.checklistMotion != nil && Date() < deadline {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            }
            try expectChecklist(editor.checklistMotion == nil && editor.string == note().text,
                                "Animation did not return control to the live editor")
        }
    }
}

@MainActor
private func testChecklistOrder() throws {
    let legacy = "标题\r\n☐ 重复\r\n☑ 完成一\n☐ 重复\r\n☑ 完成二\n☐ 排期👩🏽‍💻\n\n说明\n☑ 旧\n☐ 新"
    let sorted = "标题\r\n☐ 重复\r\n☐ 重复\n☐ 排期👩🏽‍💻\r\n☑ 完成一\n☑ 完成二\n\n说明\n☐ 新\n☑ 旧"
    try withChecklistEditor(legacy) { editor, note in
        editor.commitText()
        try expectChecklist(editor.string.utf8.elementsEqual(sorted.utf8) && note().text == legacy,
                            "Opening a note must order each list independently without writing back")
        guard let undo = editor.undoManager else { throw ChecklistFailure("No undo manager") }
        undo.removeAllActions()
        let caret = "标题\r\n☐ 重复\r\n☐ 重".utf16.count
        editor.setSelectedRange(NSRange(location: caret, length: 0))
        editor.toggleCompletion()
        let checked = "标题\r\n☐ 重复\r\n☐ 排期👩🏽‍💻\n☑ 重复\r\n☑ 完成一\n☑ 完成二\n\n说明\n☐ 新\n☑ 旧"
        try expectChecklist(note().text.utf8.elementsEqual(checked.utf8) &&
                            editor.selectedRange().location == "标题\r\n☐ 重复\r\n☐ 排期👩🏽‍💻\n☑ 重".utf16.count,
                            "Completing a duplicate lost its identity, caret, or line endings")
        undo.undo()
        try expectChecklist(note().text == sorted, "A single Undo must undo the move and the check")
        undo.redo()
        try expectChecklist(note().text == checked, "Redo must restore the moved task")
        let reopen = (editor.string as NSString).range(of: "完成二")
        editor.setSelectedRange(reopen)
        editor.toggleCompletion()
        try expectChecklist(editor.string.hasPrefix("标题\r\n☐ 重复\r\n☐ 排期👩🏽‍💻\n☐ 完成二\r\n☑ 重复") &&
                            editor.selectedRange() == (editor.string as NSString).range(of: "完成二"),
                            "Reopened task or selection did not return to the pending group")
    }

    try withChecklistEditor("☐ 一\n☐ 二\n☐ 三\n☑ 四") { editor, note in
        editor.setSelectedRange((editor.string as NSString).range(of: "☐ 一\n☐ 二\n"))
        editor.toggleCompletion()
        try expectChecklist(note().text == "☐ 三\n☑ 一\n☑ 二\n☑ 四" &&
                            editor.selectedRange() == (editor.string as NSString).range(of: "☑ 一\n☑ 二\n"),
                            "Multi-row selection changed when the tasks moved")
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        editor.insertNewline(nil)
        editor.insertText("新任务✍️", replacementRange: editor.selectedRange())
        editor.insertNewline(nil)
        try expectChecklist(note().text == "☐ 三\n☐ 新任务✍️\n☐ \n☑ 一\n☑ 二\n☑ 四" &&
                            editor.selectedRange().location == "☐ 三\n☐ 新任务✍️\n☐ ".utf16.count,
                            "Return should move the new item and keep the next input row with it")
        editor.insertNewline(nil)
        try expectChecklist(note().text == "☐ 三\n☐ 新任务✍️\n☑ 一\n☑ 二\n☑ 四\n" &&
                            editor.selectedRange().location == editor.string.utf16.count,
                            "Exiting a list split off its completed rows")
    }

    try withChecklistEditor("☑ 已完成") { editor, note in
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        editor.insertNewline(nil)
        editor.insertText("明天", replacementRange: editor.selectedRange())
        try expectChecklist((editor.window as? NoteWindow)?.prepareToLeave() == true &&
                            note().text == "☐ 明天\n☑ 已完成", "Leaving the note forgot the pending move")
    }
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
    try expectChecklist(result.title == "安排回访" && result.summary == "会后整理📝" &&
                        result.checklistProgress?.completed == 1 && result.checklistProgress?.total == 2,
                        "Derived task metadata did not survive reopening")
}
#endif

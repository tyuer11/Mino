#if MINO_TEST
import AppKit
import SQLite3

private struct TestFailure: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
}

private func check(_ ok: Bool, _ message: String, line: Int = #line) throws {
    if !ok { throw TestFailure("Line \(line): \(message)") }
}

@main
enum MinoTests {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.finishLaunching()
        do {
            try runStorageTests()
            try runPreferencesTests()
            testUpdateReminders()
            try testChecklist()
            try testImagePaste()
            try testNoteAppearance()
            try testPaperRelease()
            try testWorkspace()
            try testDrawerMotion()
            try testDrawerPlacement()
            try testDrawerGenie()
            try testDrawerDrag()
            try testDrawer()
            try testDrawerHandle()
            print("All checks passed.")
        } catch {
            fputs("FAIL \(error)\n", stderr)
            exit(1)
        }
    }

    @MainActor private static func wait(_ time: Double) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: time))
    }

    @MainActor private static func testWorkspace() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Mino-window-\(UUID())")
        defer { try? FileManager.default.removeItem(at: url) }
        let file = url.appendingPathComponent("test.sqlite")
        let space = Workspace(database: try Database(file: file))
        space.start()
        defer {
            space.notice.dismiss()
            for win in space.windows.values { win.orderOut(nil) }
        }
        func currentEditor(_ id: UUID) throws -> NoteEditor {
            guard let panel = space.windows[id], let scroll = panel.contentView?.subviews.compactMap({ $0 as? NSScrollView }).first,
                  let editor = scroll.documentView as? NoteEditor else { throw TestFailure("Editor missing") }
            panel.alphaValue = 0
            return editor
        }
        func add(_ text: String) throws -> UUID {
            space.create()
            guard let id = space.book.visible.last?.id else { throw TestFailure("No new draft") }
            let editor = try currentEditor(id)
            editor.insertText(text, replacementRange: editor.selectedRange())
            try check(space.book.notes[id]?.text == text, "Editor callback not connected")
            return id
        }
        guard let draft = space.book.visible.last?.id else { throw TestFailure("First run missing") }
        let field = try currentEditor(draft)
        space.typography = NoteTypography(face: .system, size: 22)
        space.create()
        guard let secondID = space.book.visible.last?.id, let extra = space.windows[secondID],
              let first = space.windows[draft] else { throw TestFailure("Second draft missing") }
        try check(secondID != draft && space.windows.count == 2 && first !== extra, "New reused a draft")
        let secondEditor = try currentEditor(secondID)
        try check([field, secondEditor].allSatisfy { $0.typingAttributes[.font] as? NSFont == space.typography.titleFont },
                  "Font preference did not reach both a new and an existing draft")
        space.typography = NoteTypography()
        try check(extra.firstResponder === secondEditor && first.frame != extra.frame, "Draft focus/placement")
        try check(space.book.notes[draft]?.paper != space.book.notes[secondID]?.paper, "Draft distinction")
        space.pin(draft)
        space.create()
        try check(space.windows.count == 3 && space.book.visible.allSatisfy(\.isDraft), "Three independent drafts")
        try check(space.windows.values.allSatisfy { $0 === first || !$0.frame.intersects(first.frame) }, "Pinned sheet covered a new draft")
        let thirdID = space.book.visible.last!.id
        space.close(secondID)
        space.close(thirdID)
        try check(space.windows[draft] === first && first.level == .floating, "Other draft closed or unpinned")
        field.insertText("   ", replacementRange: field.selectedRange())
        space.close(draft)
        try check(space.database.notebook.notes.isEmpty && space.windows.isEmpty, "Blank was stored")
        space.create()
        guard let a = space.book.visible.last?.id else { throw TestFailure("New draft missing") }
        let editor = try currentEditor(a)
        let win = space.windows[a]!
        let unspecified = NSRange(location: NSNotFound, length: 0)
        editor.setMarkedText("hui", selectedRange: .init(location: 3, length: 0), replacementRange: unspecified)
        space.typography = NoteTypography(face: .system, size: 22)
        try check(win.isComposing && space.book.notes[a]?.text == "", "Marked text reached model")
        space.hide()
        try check(space.book.notes[a]?.status == .open, "Composition lost while hiding")
        editor.insertText("会", replacementRange: unspecified)
        wait(0.15)
        try check(space.book.notes[a]?.status == .hidden && space.database.notebook.notes[a]?.text == "会", "Commit after IME")
        space.restoreAll()
        editor.insertText("议\n明天上午 10 点", replacementRange: editor.selectedRange())
        wait(0.40)
        try check(space.database.notebook.notes[a]?.text == "会议\n明天上午 10 点", "Idle flush")
        let savedAt = space.book.notes[a]?.modified
        let expanded = win.frame
        let selection = NSRange(location: 1, length: 1)
        editor.setSelectedRange(selection)
        func fontSize(_ i: Int) -> CGFloat? {
            (editor.textStorage?.attribute(.font, at: i, effectiveRange: nil) as? NSFont)?.pointSize
        }
        try check(fontSize(0) == 26 && fontSize(3) == 22, "Typography not applied after IME commit")
        space.typography = NoteTypography()
        try check(fontSize(0) == 21 && fontSize(3) == 17 && editor.selectedRange() == selection &&
                  space.book.notes[a]?.modified == savedAt && editor.string == "会议\n明天上午 10 点",
                  "Restoring the font affected editing state or note contents")
        space.pin(a)
        let originalAppearance = win.appearance
        func verifyTextColors(dark: Bool) throws {
            let colors = MinoColors(dark: dark)
            let bodyStart = (editor.string as NSString).range(of: "明天").location
            guard bodyStart != NSNotFound, let storage = editor.textStorage else {
                throw TestFailure("Lost note body during appearance change")
            }
            try check(storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == colors.title &&
                      storage.attribute(.foregroundColor, at: bodyStart, effectiveRange: nil) as? NSColor == colors.body,
                      "Title or body kept the previous appearance")
        }
        win.appearance = NSAppearance(named: .darkAqua)
        for paper in Paper.allCases + [.mint] {
            let current = space.book.notes[a]!.paper
            let palette = NSMenu.paperPalette(selected: current) { space.recolor(a, paper: $0) }
            let chosen = palette.items.filter { $0.accessibilityValue() as? String == "当前纸色" }
            try check(palette.presentationStyle == .palette && palette.items.count == Paper.allCases.count &&
                      chosen.map(\.title) == [current.name], "Paper palette lost its selected color")
            guard let item = palette.item(withTitle: paper.name), item.image != nil else {
                throw TestFailure("Missing paper swatch")
            }
            palette.performActionForItem(at: palette.index(of: item))
            try check(space.database.notebook.notes[a]?.paper == paper, "Paper swatch applied the wrong color")
            try check(editor.insertionPointColor == paper.accent(dark: true) && editor.selectedRange() == selection,
                      "Dark paper did not update the accent or moved the text selection")
        }
        try verifyTextColors(dark: true)
        win.appearance = NSAppearance(named: .aqua)
        try verifyTextColors(dark: false)
        try check(editor.insertionPointColor == Paper.mint.accent(dark: false) && editor.selectedRange() == selection,
                  "Light-mode accent or text selection was not restored")
        win.appearance = originalAppearance
        space.fold(a)
        try check(win.level == .floating && win.frame.size == Note.ballSize &&
                  win.frame.midX == expanded.midX && win.frame.midY == expanded.midY, "Fold to a centered ball")
        func ballEvent(_ type: NSEvent.EventType, at point: CGPoint) {
            let mouse = NSEvent.mouseEvent(with: type, location: win.convertPoint(fromScreen: point),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            win.sendEvent(mouse)
        }
        win.contentView?.layoutSubtreeIfNeeded()
        let center = CGPoint(x: expanded.midX, y: expanded.midY)
        let movedCenter = CGPoint(x: center.x + 16, y: center.y + 10)
        ballEvent(.leftMouseDown, at: center)
        ballEvent(.leftMouseDragged, at: movedCenter)
        ballEvent(.leftMouseUp, at: movedCenter)
        try check(win.frame.size == Note.ballSize && win.frame.midX == movedCenter.x && win.frame.midY == movedCenter.y,
                  "Dragging the ball opened it or failed to move it")
        ballEvent(.leftMouseDown, at: movedCenter)
        ballEvent(.leftMouseUp, at: movedCenter)
        try check(win.frame == expanded.offsetBy(dx: 16, dy: 10) && editor.selectedRange() == selection &&
                  win.firstResponder === editor, "First click did not restore the moved note and selection")
        try check(savedAt == space.book.notes[a]?.modified, "Layout reordered notes")
        let b = try add("B\nAI 访谈")
        let c = try add("C")
        let d = try add("D")
        space.pin(b)
        try check(win.level == .floating && space.windows[b]?.level == .floating, "Multiple pins")
        space.pin(b)
        try check(win.level == .floating && space.windows[b]?.level == .normal, "Independent pin")
        space.fold(c)
        space.close(d)
        space.hide(keeping: a)
        try check(space.book.hiddenCount == 2 && space.book.visible.map(\.id) == [a], "Solo note")
        space.hide()
        let reopened = try Database(file: file).notebook
        try check(reopened.hiddenCount == 3 && reopened.visible.isEmpty && reopened.notes[d]?.status == .closed, "Hidden relaunch")
        space.open(b)
        space.open(b)
        try check(space.book.hiddenCount == 2 && space.windows.values.filter(\.isVisible).count == 1, "Duplicate window")
        space.trash(c)
        let e = try add("E")
        space.restoreAll()
        try check(Set(space.book.visible.map(\.id)) == [a, b, e] && space.windows[a] === win, "Meeting restore")
        try check(space.book.notes[a]?.isPinned == true && space.book.notes[a]?.paper == .mint, "Lost presentation")
        space.restoreDeleted(c)
        try check(space.book.notes[c]?.status == .closed, "Trash restore should not open")
        space.trash(c)
        space.erase(c)
        try check(space.database.notebook.notes[c] == nil, "Erase")
        space.trash(b)
        space.restoreDeleted(b, undoOpen: true)
        try check(space.book.notes[b]?.status == .open, "Undo deletion")
        _ = try currentEditor(b)
        space.close(a)
        space.open(a)
        let fresh = try currentEditor(a)
        try check(fresh.string == "会议\n明天上午 10 点" && space.windows[a]?.level == .floating, "Reopen")
        // Dropping is an explicit, single-note reveal. Keep previous content,
        // selection, window identity, pin, paper and edit time across a move.
        let monitor = Monitor.all[0]
        let pointer = CGPoint(x: monitor.area.midX.rounded(), y: monitor.area.midY.rounded())
        let expected = monitor.frame(for: monitor.dropped(at: pointer, restoring: nil), folded: false)
        space.open(d, droppedAt: pointer)
        guard let dropped = space.windows[d] else { throw TestFailure("Closed note not reopened") }
        try check(dropped.frame == expected && dropped.firstResponder === (try currentEditor(d)), "Drop placement or focus")
        try check(space.database.notebook.notes[d]?.placement == monitor.placement(expected), "Drop was not saved")
        space.close(d)
        let original = space.windows[a]!
        space.fold(a)
        space.hide()
        space.open(a, droppedAt: pointer)
        try check(space.book.hiddenCount == 2 && original === space.windows[a] && original.frame == expected,
                  "Hidden folded drop changed other notes or lost original window")
        try check(original.level == .floating && original.firstResponder === fresh && space.book.notes[a]?.paper == .mint,
                  "Dropped note lost pin, focus or color")
        fresh.setSelectedRange(selection)
        let corner = CGPoint(x: monitor.area.maxX - 1, y: monitor.area.minY + 1)
        space.open(a, droppedAt: corner)
        try check(original === space.windows[a] && original.frame.maxX == monitor.area.maxX &&
                  original.frame.minY == monitor.area.minY && fresh.selectedRange() == selection, "Existing note drop")
        try check(space.book.notes[a]?.modified == savedAt && fresh.string == "会议\n明天上午 10 点", "Drop edited the note")
        space.restoreAll()
        // Fail a real write without changing permissions or the user's database.
        var db: OpaquePointer?
        try check(sqlite3_open(file.path, &db) == SQLITE_OK, "Database probe")
        defer { sqlite3_close(db) }
        try check(sqlite3_exec(db, "CREATE TRIGGER fail BEFORE UPDATE ON notes BEGIN SELECT RAISE(ABORT,'test failure'); END", nil, nil, nil) == SQLITE_OK, "Create trigger")
        space.open(d, droppedAt: pointer)
        try check(space.windows[d] == nil && space.book.notes[d]?.status == .closed, "Failed drop reopened a note")
        fresh.setSelectedRange(NSRange(location: fresh.string.utf16.count, length: 0))
        fresh.insertText(" 新内容", replacementRange: fresh.selectedRange())
        space.hide()
        try check(space.book.hiddenCount == 0 && space.windows[a]?.isVisible == true, "Write failure hid windows")
        try check(space.shouldTerminate() == .terminateCancel, "Exit accepted with dirty notes")
        try check(sqlite3_exec(db, "DROP TRIGGER fail", nil, nil, nil) == SQLITE_OK, "Unlock")
        try check(space.save() && space.database.notebook.notes[a]?.text.hasSuffix("新内容") == true, "Retry lost text")
        space.fold(a)
        try check(space.shouldTerminate() == .terminateNow, "Quit after retry")
        for w in space.windows.values { w.orderOut(nil) }
        let second = Workspace(database: try Database(file: file))
        second.start()
        try check(second.windows.count == 3 && second.windows[a]?.frame.size == Note.ballSize && second.windows[a]?.level == .floating, "Window relaunch")
        for w in second.windows.values { w.orderOut(nil) }
        print("PASS AppKit windows, draft, IME, saves, pin/fold, hide/restore, trash, recovery and restart")
    }

    @MainActor private static func testDrawer() throws {
        var open: UUID?
        var creations = 0
        let actions = DrawerActions(create: { creations += 1 }, open: { open = $0 }, more: { _,_ in }, hideAll: {}, restoreAll: {},
                                    restoreTrash: { _ in }, erase: { _ in }, emptyTrash: {}, settings: {})
        let records = [
            Note(text: "周四选题会\n10:30", isPinned: true, isDraft: false),
            Note(text: "访谈\n整理 AI 内容", paper: .mint, isDraft: false, status: .closed),
            Note(text: "删除\nAI 会议", isDraft: false, status: .trash, trashedAt: Date()), Note()
        ]
        let model = DrawerModel(actions: actions)
        model.reload(records, guarded: false)
        try check(model.rows.count == 3 && model.trashCount == 1 && model.draftCount == 1, "Draft not in list")
        model.editQuery("便签")
        try check(model.rows.isEmpty, "Blank draft matched a query")
        model.editQuery(" 会 ")
        try check(model.rows.count == 1 && model.selected == records[0].id, "CJK search")
        model.editQuery("ai")
        model.enter()
        try check(open == records[1].id, "Case insensitive search")
        model.escape()
        model.step(1)
        model.step(1)
        model.step(-1)
        try check(model.selected == records[0].id && model.query.isEmpty, "Selection")
        model.showTrash(true)
        try check(model.rows.count == 1 && model.rows.first?.status == .trash, "Trash separation")
        model.reset()
        var hidden = records
        hidden[0].status = .hidden
        model.reload(hidden, guarded: true)
        try check(model.guarded && model.rows.isEmpty && model.hiddenCount == 1, "Hidden title leaked")
        model.revealList()
        try check(model.rows.count == 3, "Reveal")
        var mouse = CGPoint.zero
        var dragging = false
        let drawer = DrawerController(actions: actions, pointer: { mouse }, buttonHeld: { dragging })
        drawer.update(notes: records, placement: .edge(left: false), hover: true)
        guard let panel = NSApp.windows.first(where: { $0.title == "Mino · 便签" }),
              let handle = NSApp.windows.first(where: { $0.frame.size == CGSize(width: 16, height: 96) }),
              let tab = handle.contentView else { throw TestFailure("No panel or handle") }
        defer { drawer.hide(); handle.orderOut(nil) }
        let inside = NSPoint(x: handle.frame.midX, y: handle.frame.midY)
        let outside = NSPoint(x: panel.frame.minX - 100, y: panel.frame.midY)
        func send(_ enter: Bool) {
            mouse = enter ? inside : outside
            let event = NSEvent.enterExitEvent(with: enter ? .mouseEntered : .mouseExited, location: .zero,
                 modifierFlags: [], timestamp: 0, windowNumber: handle.windowNumber, context: nil,
                 eventNumber: 0, trackingNumber: 0, userData: nil)!
            if enter { tab.mouseEntered(with: event) } else { tab.mouseExited(with: event) }
        }
        send(true); wait(0.04); send(false); wait(0.21)
        try check(!panel.isVisible, "Accidental reveal")
        dragging = true; send(true); dragging = false; wait(0.22)
        try check(!panel.isVisible, "Drag reveal")
        send(false); send(true); wait(0.24)
        try check(panel.isVisible && !panel.isKeyWindow, "Preview should not take focus")
        wait(0.08)
        let transition = NSApp.windows.first { $0.title == "Mino · 侧栏过渡" }
        if let transition, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            try check(transition.isVisible && transition.ignoresMouseEvents && !transition.isKeyWindow,
                      "GPU transition missing or capturing input")
        }
        send(false); wait(0.25); mouse = inside; wait(0.20)
        try check(transition?.isVisible != true, "Transition did not return to live controls")
        try check(panel.isVisible, "Cancelled close")
        let finalFrame = panel.frame
        mouse = outside
        // Interrupt the exit while the panel is still partially visible.
        let deadline = Date().addingTimeInterval(0.58)
        while panel.alphaValue > 0.89 && Date() < deadline { wait(0.005) }
        let before = panel.alphaValue
        try check(panel.isVisible && before > 0 && before < 1, "Automatic exit did not interpolate")
        mouse = inside
        wait(0.44)
        try check(panel.isVisible && panel.alphaValue == 1 && panel.frame == finalFrame, "Reversal skipped or jumped")
        try check(!panel.isKeyWindow, "Reversing took focus")
        mouse = outside; wait(0.82)
        try check(!panel.isVisible, "Automatic close")

        // Target the actual AppKit controls while the panel is a non-key
        // hover preview. Events go only to the test window.
        func newButtons(_ view: NSView) -> [NSButton] {
            if let btn = view as? NSButton, btn.accessibilityLabel() == "新建便签" { return [btn] }
            return view.subviews.flatMap { newButtons($0) }
        }
        drawer.update(notes: [], placement: .edge(left: false), hover: true)
        for compact in [false, true] {
            send(true)
            wait(0.64)
            guard !panel.isKeyWindow, let root = panel.contentView,
                  let button = newButtons(root).first(where: { ($0.bounds.width < 50) == compact })
            else { throw TestFailure("Missing New control in hover preview") }
            let pt = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
            func click(_ kind: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: kind, location: pt, modifierFlags: [],
                                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            }
            let prior = creations
            NSApp.postEvent(click(.leftMouseUp), atStart: true)
            panel.sendEvent(click(.leftMouseDown))
            wait(0.05)
            try check(creations == prior + 1, "First click should trigger exactly one New")
            drawer.collapse()
            wait(0.43)
            try check(!panel.isVisible, "Explicit dismissal re-opened under stationary cursor")
            send(false)
        }
        drawer.update(notes: records, placement: .edge(left: false), hover: true)
        drawer.showSearch()
        wait(0.64)
        try check(panel.isVisible && panel.firstResponder is NSTextView, "Keyboard focus")
        drawer.collapse()
        wait(0.06)
        drawer.showSearch()
        // The no-display-link fallback itself can take 0.37 + 0.07 seconds.
        // Keep the original stale-close check, allowing a delayed run-loop tick.
        wait(0.44)
        let searchDeadline = Date().addingTimeInterval(0.4)
        while Date() < searchDeadline && panel.isVisible &&
              (panel.alphaValue != 1 || !(panel.firstResponder is NSTextView)) { wait(0.01) }
        try check(panel.isVisible && panel.alphaValue == 1 && panel.firstResponder is NSTextView, "Re-opened search disappeared")
        drawer.hide()
        drawer.update(notes: records, placement: .edge(left: true), hover: false)
        try check(handle.frame.minX == NSScreen.screens[0].visibleFrame.minX, "Left side")
        mouse = NSPoint(x: handle.frame.midX, y: handle.frame.midY)
        try check(tab.accessibilityPerformPress() && panel.isVisible, "Manual opening with hover disabled")
        print("PASS sidebar search, privacy, hover delays, drag, focus, keyboard and left edge")
    }
}
#endif

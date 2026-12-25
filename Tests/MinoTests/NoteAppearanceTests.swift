#if MINO_TEST
import AppKit

private struct NoteAppearanceFailure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = "Note header: " + message }
}

/// Only send events to this offscreen note. The pointer, focus and contents
/// of any open Mino session belong to the user.
@MainActor
func testNoteAppearance() throws {
    var pins = 0, folds = 0
    var menuVisible = false
    let actions = NoteActions(changed: { _ in }, togglePin: { pins += 1 }, toggleFold: { folds += 1 },
                              close: {}, more: { menuVisible = $0.superview?.alphaValue == 1 },
                              moved: {}, retry: {}, saveAs: {}, focused: {})
    var note = Note(text: "读书\n☐ 还书\n周三 9:30 • Studio", isPinned: true, isDraft: false)
    let window = NoteWindow(note: note, actions: actions)
    defer { window.orderOut(nil) }
    window.focusEditor()
    guard let paper = window.contentView, let editor = window.firstResponder as? NoteEditor,
          let scroll = editor.enclosingScrollView,
          let header = paper.subviews.first(where: { $0.identifier?.rawValue == "Mino.NoteHeader" }),
          let ball = paper.subviews.compactMap({ $0 as? PaperBall }).first,
          let tools = header.subviews.first(where: { $0.subviews.contains { $0 is NSButton } })
    else { throw NoteAppearanceFailure("Missing controls") }
    paper.layoutSubtreeIfNeeded()
    let buttons = tools.subviews.compactMap { $0 as? NSButton }
    guard buttons.count == 4, let pin = buttons.first(where: { $0.accessibilityLabel() == "取消置顶" }),
          let more = buttons.first(where: { $0.accessibilityLabel() == "更多选项" }),
          tools.alphaValue == 0, header.frame.maxY == scroll.frame.minY,
          header.frame.height == NoteWindow.topMargin, header.frame.height <= 18 else { throw NoteAppearanceFailure("Idle layout") }
    let source = editor.string as NSString
    for sample in ["读书", "还书", "周三", "Studio"] {
        let index = source.range(of: sample).location
        let expected = sample == "读书" ? NoteTypography().titleFont : NoteTypography().bodyFont
        guard let font = editor.textStorage?.attribute(.font, at: index, effectiveRange: nil) as? NSFont,
              font == expected else { throw NoteAppearanceFailure("Incorrect handwriting for " + sample) }
    }
    // The exact same sheet is captured again for the drop animation.
    // Verify real window alpha, stationary texture and the cut-out corner.
    for mode in [NSAppearance.Name.aqua, .darkAqua] {
        window.appearance = NSAppearance(named: mode)
        paper.layoutSubtreeIfNeeded()
        guard let a = paper.bitmapImageRepForCachingDisplay(in: paper.bounds),
              let b = paper.bitmapImageRepForCachingDisplay(in: paper.bounds) else {
            throw NoteAppearanceFailure("Missing sheet images")
        }
        paper.cacheDisplay(in: paper.bounds, to: a)
        paper.cacheDisplay(in: paper.bounds, to: b)
        let scale = CGFloat(a.pixelsWide) / paper.bounds.width
        var top = Set<Int>()
        for x in stride(from: a.pixelsWide/10, to: a.pixelsWide*9/10, by: 3) {
            guard let y = (0..<Int(6 * scale)).first(where: { (a.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0.5 })
            else { throw NoteAppearanceFailure("Top edge missing") }
            top.insert(y)
        }
        let corner = Int(5 * scale)
        guard top.count > 1, a.colorAt(x: 0, y: 0)?.alphaComponent == 0,
              a.colorAt(x: a.pixelsWide - corner, y: a.pixelsHigh - corner)?.alphaComponent == 0 else {
            throw NoteAppearanceFailure("Opaque background or missing torn edge")
        }
        var tones = Set<Int>()
        for x in 20..<120 {
            let y = Int(170 * scale)
            guard let color = a.colorAt(x: x, y: y), color.alphaComponent == 1,
                  color == b.colorAt(x: x, y: y) else { throw NoteAppearanceFailure("Moving paper grain") }
            tones.insert(Int(color.redComponent * 255))
        }
        guard tones.count >= 4 else { throw NoteAppearanceFailure("Flat paper") }
    }
    let frame = scroll.frame
    let selection = NSRange(location: 0, length: 2)
    editor.setSelectedRange(selection)
    func hover(_ over: Bool) {
        let event = NSEvent.enterExitEvent(with: over ? .mouseEntered : .mouseExited, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, trackingNumber: 0, userData: nil)!
        if over { header.mouseEntered(with: event) } else { header.mouseExited(with: event) }
    }
    let point = pin.convert(NSPoint(x: pin.bounds.midX, y: pin.bounds.midY), to: paper)
    let firstLine = paper.convert(point, to: paper.superview)
    guard header.hitTest(point) == nil, paper.hitTest(firstLine)?.isDescendant(of: scroll) == true,
          pin.isAccessibilityElement(),
          pin.accessibilityPerformPress(), pins == 1 else { throw NoteAppearanceFailure("Hidden controls or AX") }
    hover(true)
    hover(false)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.13))
    guard tools.alphaValue == 0, scroll.frame == frame else { throw NoteAppearanceFailure("Brief crossing opened toolbar") }
    hover(true)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.13))
    for button in buttons {
        guard button.frame.minY >= 8, header.frame.height - button.frame.maxY >= 8,
              button.frame.width >= 28, button.frame.height >= 28 else {
            throw NoteAppearanceFailure("Crowded controls or reduced hit target")
        }
    }
    guard header.frame.maxY == scroll.frame.minY, frame.maxY == scroll.frame.maxY,
          editor.frame.height == scroll.contentSize.height,
          tools.alphaValue == 1, header.hitTest(point) === pin, pin.acceptsFirstMouse(for: nil) else {
        throw NoteAppearanceFailure("First click during reveal")
    }
    hover(false)
    guard tools.alphaValue == 0, scroll.frame == frame, editor.selectedRange() == selection,
          window.firstResponder === editor else { throw NoteAppearanceFailure("Hover moved the editor") }
    guard window.makeFirstResponder(pin), tools.alphaValue == 1 else {
        throw NoteAppearanceFailure("Keyboard focus did not reveal controls")
    }
    window.focusEditor()
    more.performClick(nil)
    guard menuVisible, tools.alphaValue == 0 else { throw NoteAppearanceFailure("Menu visibility") }

    for style in [NoteTypography(face: .system, size: 26), NoteTypography(size: 12), NoteTypography()] {
        window.setTypography(style)
        paper.layoutSubtreeIfNeeded()
        guard editor.string == note.text, editor.selectedRange() == selection,
              editor.typingAttributes[.font] as? NSFont == style.titleFont,
              let storage = editor.textStorage,
              // TextKit resolves the system face to PingFang for Chinese glyphs.
              (storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize == style.titleFont.pointSize,
              (storage.attribute(.font, at: source.range(of: "还书").location, effectiveRange: nil) as? NSFont)?.pointSize == style.bodyFont.pointSize,
              storage.attribute(.font, at: source.range(of: "Studio").location, effectiveRange: nil) as? NSFont == style.bodyFont
        else { throw NoteAppearanceFailure("Restyling lost the text, heading, checklist, caret or selection") }
    }

    note.isFolded = true
    window.apply(note, failed: false)
    window.setContentSize(Note.ballSize)
    paper.layoutSubtreeIfNeeded()
    hover(true)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.13))
    guard !ball.isHidden, ball.frame == paper.bounds, header.isHidden, tools.alphaValue == 0,
          scroll.isHidden, paper.subviews.filter({ !$0.isHidden }).count == 1,
          window.minSize == Note.ballSize, window.maxSize == Note.ballSize else {
        throw NoteAppearanceFailure("Folded paper showed controls or a title")
    }
    guard let image = paper.bitmapImageRepForCachingDisplay(in: paper.bounds)
    else { throw NoteAppearanceFailure("Missing paper ball image") }
    paper.cacheDisplay(in: paper.bounds, to: image)
    guard image.colorAt(x: 0, y: 0)?.alphaComponent == 0,
          image.colorAt(x: image.pixelsWide / 2, y: image.pixelsHigh / 2)?.alphaComponent == 1
    else { throw NoteAppearanceFailure("Paper ball is empty or has square corners") }
    func clickEvent(_ type: NSEvent.EventType) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: NSPoint(x: 34, y: 34), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
    }
    ball.mouseDown(with: clickEvent(.leftMouseDown))
    ball.mouseUp(with: clickEvent(.leftMouseUp))
    guard folds == 1, ball.accessibilityPerformPress(), folds == 2 else {
        throw NoteAppearanceFailure("Paper ball did not respond to single click or VoiceOver")
    }
    try testReadingPosition(actions)
    print("PASS typography, reading position, paper alpha and grain, margin, hover, first click, keyboard, menu, AX and fold")
}

@MainActor
private func testReadingPosition(_ actions: NoteActions) throws {
    let text = (1...180).map { "☐ 阅读第 \($0) 页" }.joined(separator: "\n")
    let window = NoteWindow(note: Note(text: text, isDraft: false), actions: actions)
    defer { window.orderOut(nil) }
    window.focusEditor()
    guard let editor = window.firstResponder as? NoteEditor, let container = editor.textContainer,
          let manager = editor.layoutManager else { throw NoteAppearanceFailure("Missing text layout") }
    window.contentView?.layoutSubtreeIfNeeded()
    manager.ensureLayout(for: container)
    editor.scroll(NSPoint(x: 0, y: 501))
    func firstCharacter() -> Int {
        editor.characterIndexForInsertion(at: NSPoint(x: 5, y: editor.visibleRect.minY + 1))
    }
    let position = firstCharacter()
    guard position > 0 else { throw NoteAppearanceFailure("Long note did not scroll") }
    for style in [NoteTypography(face: .system, size: 26), NoteTypography(size: 12), NoteTypography()] {
        window.setTypography(style)
        window.contentView?.layoutSubtreeIfNeeded()
        guard position == firstCharacter() else { throw NoteAppearanceFailure("Lost visible line when resizing type") }
    }

    // Use the always-visible style so the system fade cannot hide the sample.
    guard let scroll = editor.enclosingScrollView else { throw NoteAppearanceFailure("Missing scroll view") }
    scroll.scrollerStyle = .legacy
    window.contentView?.layoutSubtreeIfNeeded()
    guard let scroller = scroll.verticalScroller else { throw NoteAppearanceFailure("Missing vertical scroller") }
    let knob = scroller.rect(for: .knob)
    guard !knob.isEmpty, let bitmap = scroller.bitmapImageRepForCachingDisplay(in: knob) else {
        throw NoteAppearanceFailure("Missing scroll thumb")
    }
    scroller.cacheDisplay(in: knob, to: bitmap)
    let ink = (0..<bitmap.pixelsWide).filter {
        (bitmap.colorAt(x: $0, y: bitmap.pixelsHigh / 2)?.alphaComponent ?? 0) > 0.1
    }
    let width = CGFloat(ink.count) * knob.width / CGFloat(bitmap.pixelsWide)
    let edge = scroller.convert(NSPoint(x: knob.maxX - 1, y: knob.midY), to: nil)
    guard (2...5).contains(width), knob.width > width + 2, scroller.testPart(edge) == .knob else {
        throw NoteAppearanceFailure("Scroll thumb too thick or native drag target lost")
    }
}
#endif

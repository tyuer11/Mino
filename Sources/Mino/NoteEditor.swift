import AppKit

/// A single, plain-text buffer for both the heading and the body. Formatting
/// changes only attributes, never the string, selected ranges or undo stack.
@MainActor
final class NoteEditor: NSTextView, NSTextStorageDelegate {
    private var committed: String
    private let changed: (String) -> Void
    private var colors = MinoColors(dark: false)
    private var accent: NSColor = .controlAccentColor
    var onChecklistChange: ((Int, Int) -> Void)?
    private var pendingChecklistOrder: DispatchWorkItem?
    var checklistMotion: ChecklistMotion?
    private var hasTasks = false
    private var hoverArea: NSTrackingArea?
    private var hoveredBox: CGRect? {
        didSet {
            guard oldValue != hoveredBox else { return }
            if let oldValue { setNeedsDisplay(oldValue.insetBy(dx: -3, dy: -3)) }
            if let hoveredBox { setNeedsDisplay(hoveredBox.insetBy(dx: -3, dy: -3)) }
        }
    }
    private var styling = false
    private var changedRange: NSRange?
    private var previousLength = 0
    private var previousHeadingEnd = 0
    private var textStyle: TextStyle

    // Cache the fonts and paragraph styles per preference change, including
    // for large checklists where every line gets a separate attribute run.
    private struct TextStyle {
        let typography: NoteTypography
        let titleFont, bodyFont: NSFont
        let title, body, task: NSParagraphStyle

        init(_ typography: NoteTypography) {
            self.typography = typography
            titleFont = typography.titleFont
            bodyFont = typography.bodyFont
            func line(_ height: CGFloat, after: CGFloat = 0, indent: CGFloat = 0) -> NSParagraphStyle {
                let style = NSMutableParagraphStyle()
                style.minimumLineHeight = height
                style.paragraphSpacing = after
                style.headIndent = indent
                style.lineBreakMode = .byWordWrapping
                return style
            }
            title = line(typography.titleHeight, after: 3)
            body = line(typography.lineHeight)
            task = line(max(24, typography.lineHeight), after: 2, indent: 24)
        }
    }

    init(text: String, typography: NoteTypography = NoteTypography(), changed: @escaping (String) -> Void) {
        textStyle = TextStyle(typography)
        let tasks = Checklist.progress(text)
        hasTasks = tasks != nil
        // Show legacy lists in order without marking a note as edited on open.
        committed = tasks?.needsOrdering == true ? Checklist.ordered(text)?.text ?? text : text
        self.changed = changed

        let storage = NSTextStorage()
        let manager = NSLayoutManager()
        storage.addLayoutManager(manager)
        let container = NSTextContainer(size: NSSize(width: 320, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)

        super.init(frame: NSRect(x: 0, y: 0, width: 320, height: 164), textContainer: container)
        storage.delegate = self
        identifier = .init("Mino.NoteEditor")
        setAccessibilityLabel("编辑便签")
        setAccessibilityHelp("按 ⌘⇧L 将当前行或选中行设为待办，按 ⌘回车 勾选或取消完成。")
        isRichText = false
        importsGraphics = false
        usesFontPanel = false
        usesFindBar = false
        allowsUndo = true
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        isHorizontallyResizable = false
        isVerticallyResizable = true
        minSize = .zero
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        autoresizingMask = [.width]
        textContainerInset = NSSize(width: 18, height: 1)
        drawsBackground = false
        focusRingType = .none
        string = committed
        restyleAll()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func setTypography(_ typography: NoteTypography) {
        guard textStyle.typography != typography else { return }
        checklistMotion?.finish()
        let anchor = readingPosition()
        textStyle = TextStyle(typography)
        hoveredBox = nil
        // When an input method is composing, updateStyle keeps the full
        // restyle pending until the marked range is committed.
        restyleAll()
        if let anchor, let manager = layoutManager {
            let glyph = manager.glyphIndexForCharacter(at: anchor.character)
            let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            scroll(NSPoint(x: 0, y: textContainerOrigin.y + line.minY + anchor.fraction * line.height))
        }
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    // Anchor the first visible line to a character, since a font change
    // can move the same paragraph hundreds of points in a long note.
    private func readingPosition() -> (character: Int, fraction: CGFloat)? {
        guard !hasMarkedText(), visibleRect.minY > textContainerOrigin.y,
              let manager = layoutManager, let container = textContainer else { return nil }
        let y = visibleRect.minY - textContainerOrigin.y
        let glyph = manager.glyphIndex(for: NSPoint(x: 0, y: y), in: container)
        guard glyph < manager.numberOfGlyphs else { return nil }
        let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        return (manager.characterIndexForGlyph(at: glyph), (y - line.minY) / max(1, line.height))
    }

    func tint(colors: MinoColors, accent: NSColor) {
        insertionPointColor = accent
        selectedTextAttributes = [.backgroundColor: accent.withAlphaComponent(0.24), .foregroundColor: colors.title]
        let textColorChanged = colors.dark != self.colors.dark
        guard textColorChanged || accent != self.accent else { return }
        self.accent = accent
        self.colors = colors
        // Switching paper colors only changes the caret and drawn controls.
        if textColorChanged { restyleAll() }
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize.width != frame.width { checklistMotion?.finish() }
        super.setFrameSize(newSize)
    }

    override var shouldDrawInsertionPoint: Bool { checklistMotion == nil && super.shouldDrawInsertionPoint }

    override func draw(_ dirtyRect: NSRect) {
        if let checklistMotion {
            checklistMotion.draw(dirtyRect, accent: accent, paint: drawContent)
        } else {
            drawContent(dirtyRect)
        }
    }

    private func drawContent(_ dirtyRect: NSRect) {
        // NSTextView clips to the text container. Restore the original dirty
        // region so the checkbox halo can extend into the left margin.
        NSGraphicsContext.saveGraphicsState()
        super.draw(dirtyRect)
        NSGraphicsContext.restoreGraphicsState()
        forEachCheckbox(in: dirtyRect) { line, rect in
            drawCheckbox(in: rect, completed: line.done == true)
        }
        if string.isEmpty {
            ("写点什么…" as NSString).draw(at: NSPoint(x: textContainerOrigin.x + 3, y: textContainerOrigin.y),
                                      withAttributes: [.foregroundColor: colors.secondary, .font: textStyle.titleFont])
        }
    }

    override func didChangeText() {
        super.didChangeText()
        commitText()
    }

    nonisolated func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                                 range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        // This storage is owned exclusively by the main-thread editor.
        MainActor.assumeIsolated {
            checklistMotion?.finish()
            if !styling { changedRange = changedRange.map { NSUnionRange($0, editedRange) } ?? editedRange }
        }
    }

    override func unmarkText() {
        super.unmarkText()
        // An input method may finish a candidate without a second text change.
        DispatchQueue.main.async { [weak self] in self?.commitText() }
    }

    func commitText() {
        guard !hasMarkedText(), !styling else { return }
        updateStyle()
        guard !committed.utf8.elementsEqual(string.utf8) else {
            // A cancelled IME candidate can leave the text unchanged after
            // the previous delay expired during composition.
            if pendingChecklistOrder != nil { scheduleChecklistOrder(true) }
            return
        }
        committed = string
        let tasks = Checklist.progress(committed)
        let hadTasks = hasTasks
        hasTasks = tasks != nil
        if hadTasks || hasTasks {
            scheduleChecklistOrder(tasks?.needsOrdering == true)
            hoveredBox = nil
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
            onChecklistChange?(tasks?.completed ?? 0, tasks?.total ?? 0)
        }
        changed(committed)
    }

    private func scheduleChecklistOrder(_ needed: Bool) {
        pendingChecklistOrder?.cancel()
        pendingChecklistOrder = nil
        guard needed, undoManager?.isUndoing != true, undoManager?.isRedoing != true else { return }
        let work = DispatchWorkItem { [weak self] in self?.finishChecklistInput() }
        pendingChecklistOrder = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    func finishChecklistInput() {
        guard let pendingChecklistOrder, isEditable, !hasMarkedText(),
              undoManager?.isUndoing != true, undoManager?.isRedoing != true else { return }
        pendingChecklistOrder.cancel()
        self.pendingChecklistOrder = nil
        orderChecklist()
    }

    private func attributes(title: Bool) -> [NSAttributedString.Key: Any] {
        [.font: title ? textStyle.titleFont : textStyle.bodyFont,
         .paragraphStyle: title ? textStyle.title : textStyle.body,
         .foregroundColor: title ? colors.title : colors.body, .baselineOffset: 1]
    }

    private func restyleAll() {
        changedRange = NSRange(location: 0, length: string.utf16.count)
        updateStyle()
    }

    private func updateStyle() {
        guard !hasMarkedText(), !styling, let storage = textStorage, let edits = changedRange else { return }
        changedRange = nil
        styling = true
        defer { styling = false }

        let source = storage.string as NSString
        let first = source.rangeOfCharacter(from: .whitespacesAndNewlines.inverted)
        let heading = first.location == NSNotFound ? NSRange(location: 0, length: 0) : source.lineRange(for: first)

        // Format the changed paragraph only. An inserted/deleted heading
        // can promote/demote another line, so include both title extents.
        let start = min(source.length, edits.location)
        let end = min(source.length, NSMaxRange(edits))
        var dirty = source.lineRange(for: NSRange(location: start, length: end - start))
        if start <= max(previousHeadingEnd, NSMaxRange(heading)) {
            let oldEnd = min(source.length, previousHeadingEnd + max(0, source.length - previousLength))
            dirty = NSRange(location: 0, length: max(oldEnd, NSMaxRange(heading), NSMaxRange(dirty)))
        }
        previousLength = source.length
        previousHeadingEnd = NSMaxRange(heading)
        storage.beginEditing()
        if dirty.length > 0 { storage.setAttributes(attributes(title: false), range: dirty) }
        let updatedTitle = NSIntersectionRange(dirty, heading)
        if updatedTitle.length > 0 { storage.setAttributes(attributes(title: true), range: updatedTitle) }
        var position = dirty.location
        while position < NSMaxRange(dirty) {
            let line = Checklist.Line(source, at: position)
            if let done = line.done {
                let whole = NSRange(location: line.start, length: line.next - line.start)
                storage.setAttributes(taskAttributes(completed: done), range: whole)
                // A fixed indent leaves a hit target for the hand-drawn check
                // and keeps long, wrapped items aligned to the first letter.
                let marker = source.substring(with: NSRange(location: position, length: 2))
                let font = NSFont.systemFont(ofSize: 15)
                let width = (marker as NSString).size(withAttributes: [.font: font]).width
                storage.addAttributes([.foregroundColor: NSColor.clear, .strikethroughStyle: 0,
                                       .font: font], range: NSRange(location: position, length: 2))
                storage.addAttributes([.kern: 24 - width, .cursor: NSCursor.pointingHand],
                                      range: NSRange(location: position, length: 1))
            }
            position = line.next
        }
        storage.endEditing()

        let caret = selectedRange().location
        let inHeading = first.location == NSNotFound || NSLocationInRange(caret, heading)
            || (caret == NSMaxRange(heading) && caret == source.length && string.last?.isNewline == false)
        let row = Checklist.Line(source, at: min(caret, source.length))
        typingAttributes = row.done.map { taskAttributes(completed: $0) } ?? attributes(title: inHeading)
    }

    private func taskAttributes(completed: Bool) -> [NSAttributedString.Key: Any] {
        var style = attributes(title: false)
        style[.paragraphStyle] = textStyle.task
        if completed {
            style[.foregroundColor] = colors.body.withAlphaComponent(colors.dark ? 0.65 : 0.73)
            style[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            style[.strikethroughColor] = colors.body.withAlphaComponent(0.44)
        }
        return style
    }

    // Use TextKit's actual glyph positions, including the scroll offset and
    // variable-height emoji. Never allocate a view per row in a long document.
    private func forEachCheckbox(in rect: NSRect, _ visit: (Checklist.Line, CGRect) -> Void) {
        guard hasTasks, let manager = layoutManager, let container = textContainer else { return }
        let origin = textContainerOrigin
        let region = rect.offsetBy(dx: -origin.x, dy: -origin.y).insetBy(dx: -6, dy: -5)
        let glyphs = manager.glyphRange(forBoundingRect: region, in: container)
        guard glyphs.length > 0 else { return }
        let source = string as NSString
        let chars = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        var index = source.lineRange(for: NSRange(location: chars.location, length: 0)).location
        while index < NSMaxRange(chars) && index < source.length {
            let line = Checklist.Line(source, at: index)
            if line.done != nil {
                let glyph = manager.glyphIndexForCharacter(at: index)
                let fragment = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                let box = CGRect(x: origin.x, y: origin.y + fragment.midY - 7.5, width: 16, height: 16)
                if rect.intersects(box.insetBy(dx: -4, dy: -4)) { visit(line, box) }
            }
            index = line.next
        }
    }

    private func drawCheckbox(in rect: CGRect, completed: Bool) {
        let hovered = rect == hoveredBox
        let shape = NSBezierPath(ovalIn: rect.insetBy(dx: 0.8, dy: 0.8))
        if hovered {
            accent.withAlphaComponent(0.12).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: -2.25, dy: -2.25)).fill()
        }
        if completed {
            accent.setFill()
            shape.fill()
            let tick = NSBezierPath()
            tick.lineWidth = 1.65
            tick.lineJoinStyle = .round
            tick.lineCapStyle = .round
            tick.move(to: CGPoint(x: rect.minX + 4.6, y: rect.minY + 8.1))
            tick.line(to: CGPoint(x: rect.minX + 7.1, y: rect.minY + 10.5))
            tick.line(to: CGPoint(x: rect.minX + 11.6, y: rect.minY + 5.7))
            (colors.dark ? colors.panel : .white).setStroke()
            tick.stroke()
        } else {
            (hovered ? accent : colors.body.withAlphaComponent(colors.dark ? 0.54 : 0.58)).setStroke()
            shape.lineWidth = 1.2
            shape.stroke()
        }
    }

    // NSTextView maintains its own cursor tracking over the entire text area.
    // Use the exact same TextKit hit test for the cursor, highlight and click,
    // even in a pinned panel while another app owns the keyboard.
    private func checkbox(at point: NSPoint) -> (line: Checklist.Line, box: CGRect)? {
        guard hasTasks, !hasMarkedText(), visibleRect.contains(point),
              abs(point.x - textContainerOrigin.x - 8) <= 12 else { return nil }
        var hit: (Checklist.Line, CGRect)?
        let sample = NSRect(x: point.x - 1, y: point.y - 1, width: 2, height: 2)
        forEachCheckbox(in: sample) { line, box in
            if box.insetBy(dx: -4, dy: -4).contains(point) { hit = (line, box) }
        }
        return hit
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard hoverArea == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited,
                                  .activeAlways, .inVisibleRect], owner: self)
        hoverArea = area
        addTrackingArea(area)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard hasTasks && !hasMarkedText() else { return }
        forEachCheckbox(in: visibleRect) { _, box in
            let target = visibleRect.intersection(box.insetBy(dx: -4, dy: -4))
            if !target.isEmpty { addCursorRect(target, cursor: .pointingHand) }
        }
    }

    private func updateCheckCursor(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard visibleRect.contains(point) else { hoveredBox = nil; return }
        let previous = hoveredBox
        hoveredBox = checkbox(at: point)?.box
        if hoveredBox != nil { NSCursor.pointingHand.set() }
        else if previous != nil || hasTasks { NSCursor.iBeam.set() }
    }

    override func cursorUpdate(with event: NSEvent) {
        super.cursorUpdate(with: event)
        updateCheckCursor(event)
    }
    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateCheckCursor(event)
    }
    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        updateCheckCursor(event)
    }
    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        hoveredBox = nil
    }

    override func mouseDown(with event: NSEvent) {
        checklistMotion?.finish()
        let point = convert(event.locationInWindow, from: nil)
        if let hit = checkbox(at: point) {
            window?.makeFirstResponder(self)
            if event.clickCount == 1 { setCompletion([hit.line]) }
            updateCheckCursor(event)
            return
        }
        super.mouseDown(with: event)
        skipMarker()
    }

    // The two stored characters represent a single control. Arrow keys and
    // Home must not leave an invisible insertion point inside the check.
    func skipMarker(backwards: Bool = false) {
        guard hasTasks, !hasMarkedText(), selectedRange().length == 0 else { return }
        let source = string as NSString
        let caret = selectedRange().location
        let line = Checklist.Line(source, at: caret)
        guard line.done != nil, caret < line.start + 2 else { return }
        let position = backwards && line.start > 0
            ? source.rangeOfComposedCharacterSequence(at: line.start - 1).location
            : line.start + 2
        setSelectedRange(NSRange(location: position, length: 0))
    }

    override func moveLeft(_ sender: Any?) { super.moveLeft(sender); skipMarker(backwards: true) }
    override func moveRight(_ sender: Any?) { super.moveRight(sender); skipMarker() }
    override func moveUp(_ sender: Any?) { super.moveUp(sender); skipMarker() }
    override func moveDown(_ sender: Any?) { super.moveDown(sender); skipMarker() }
    override func moveToBeginningOfLine(_ sender: Any?) { super.moveToBeginningOfLine(sender); skipMarker() }
    override func moveToBeginningOfParagraph(_ sender: Any?) { super.moveToBeginningOfParagraph(sender); skipMarker() }
    override func moveToBeginningOfDocument(_ sender: Any?) { super.moveToBeginningOfDocument(sender); skipMarker() }

    override func insertNewline(_ sender: Any?) {
        if !continueChecklist() { super.insertNewline(sender) }
    }

    override func deleteBackward(_ sender: Any?) {
        if !removeCheckboxIfNeeded(forward: false) { super.deleteBackward(sender) }
    }

    override func deleteForward(_ sender: Any?) {
        if !removeCheckboxIfNeeded(forward: true) { super.deleteForward(sender) }
    }

    override func paste(_ sender: Any?) {
        guard let value = NSPasteboard.general.string(forType: .string) else {
            super.pasteAsPlainText(sender)
            return
        }
        insertText(value, replacementRange: selectedRange())
        scrollRangeToVisible(selectedRange())
    }

    // Escape belongs to the input method. An unconsumed Escape must never
    // propagate to NSPanel's default cancel/close behavior.
    override func cancelOperation(_ sender: Any?) {
        if hasMarkedText() { super.cancelOperation(sender) }
    }
}

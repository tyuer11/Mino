import AppKit

/// A single buffer for heading, body and inline images. Formatting changes
/// only presentation, never the content, selected ranges or undo stack.
@MainActor
final class NoteEditor: NSTextView, NSTextStorageDelegate, NSLayoutManagerDelegate {
    private var committed: NoteContent
    private let changed: (NoteContent) -> Void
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
    private var hasPhotoGroups = false
    private var photoPreview: NSPopover?
    var photoHeightLimit = CGFloat.greatestFiniteMagnitude {
        didSet {
            if oldValue != photoHeightLimit { arrangePhotos() }
        }
    }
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

    init(content: NoteContent, typography: NoteTypography = NoteTypography(), changed: @escaping (NoteContent) -> Void) {
        textStyle = TextStyle(typography)
        let tasks = Checklist.progress(content.text)
        hasTasks = tasks != nil
        let initial = content.attributedText()
        // Show legacy lists in order without marking a note as edited on open.
        if tasks?.needsOrdering == true {
            _ = Checklist.ordered(content.text, attributed: initial)
        }
        committed = NoteContent(initial)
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
        setAccessibilityHelp("按 ⌘V 粘贴文字或图片，双击图片可放大预览。按 ⌘⇧L 将当前行或选中行设为待办，按 ⌘回车 勾选或取消完成。")
        // Only import images we handle explicitly. Keep all other text plain.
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
        storage.setAttributedString(initial)
        restyleAll()
        arrangePhotos()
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
        if hasPhotoGroups { arrangePhotos() }
        // Only a light/dark switch also changes the text attributes.
        if textColorChanged { restyleAll() }
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        let resized = newSize.width != frame.width
        if resized { checklistMotion?.finish() }
        super.setFrameSize(newSize)
        if resized && hasPhotoGroups { arrangePhotos() }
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
        // A tilted paper edge can extend into the adjoining line. Ask TextKit
        // to paint the neighbours too, within the original graphics clip.
        super.draw(hasPhotoGroups ? dirtyRect.insetBy(dx: 0, dy: -PhotoPrint.maximumOverhang) : dirtyRect)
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
        guard !hasMarkedText(), !styling, let storage = textStorage else { return }
        updateStyle()
        let content = NoteContent(storage)
        arrangePhotos(in: content)
        guard committed != content else {
            // A cancelled IME candidate can leave the text unchanged after
            // the previous delay expired during composition.
            if pendingChecklistOrder != nil { scheduleChecklistOrder(true) }
            return
        }
        committed = content
        let tasks = Checklist.progress(content.text)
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

    // Newlines and checklist markers are real editing boundaries. Only
    // uninterrupted image characters can share a horizontal row.
    private func photoSlots(for images: [NoteImage], in storage: NSTextStorage) -> [PhotoPrint.Slot?] {
        let measure = textContainer?.size.width ?? 0
        var slots: [PhotoPrint.Slot?] = []
        slots.reserveCapacity(images.count)
        while slots.count < images.count {
            let start = slots.count
            var end = start + 1
            while end < images.count && images[end].offset == images[end - 1].offset + 1 { end += 1 }
            let style = storage.attribute(.paragraphStyle, at: images[start].offset, effectiveRange: nil) as? NSParagraphStyle
            let width = floor(measure - (style?.headIndent ?? 0)) - 1
            slots += PhotoPrint.Slot.rows(count: end - start, width: width)
        }
        return slots
    }

    private func arrangePhotos(in content: NoteContent? = nil) {
        guard let storage = textStorage, !hasMarkedText() else { return }
        // A scrollbar can resize the view in the middle of Undo. Wait for
        // commitText to supply the new attachment offsets in that case.
        if content == nil && !committed.text.utf8.elementsEqual(storage.string.utf8) { return }
        let images = (content ?? committed).images
        let source = storage.string as NSString
        // An explicit blank line or caption always ends a sequence.
        func adjacent(_ index: Int) -> Bool {
            guard index + 1 < images.count else { return false }
            let end = images[index].offset + 1
            let next = images[index + 1].offset
            guard next < source.length, storage.attribute(.attachment, at: next, effectiveRange: nil) is NoteImageAttachment
            else { return false }
            if next == end { return true }
            guard next > end, next - end <= 4 else { return false }
            let line = Checklist.Line(source, at: end - 1)
            guard line.end == end else { return false }
            return next == line.next || (next == line.next + 2 && Checklist.state(in: source, at: line.next) != nil)
        }
        var grouped = false
        var changed = false
        var firstStyle: Int?
        var position = 0
        let slots = photoSlots(for: images, in: storage)
        for (index, image) in images.enumerated() {
            guard image.offset < storage.length,
                  let attachment = storage.attribute(.attachment, at: image.offset, effectiveRange: nil) as? NoteImageAttachment
            else { continue }
            if firstStyle == nil { firstStyle = attachment.firstStyle }
            let more = adjacent(index)
            if more { grouped = true }
            let groupIndex = more || position > 0 ? position : nil
            position = more ? position + 1 : 0
            let stacked = more && slots[index] == nil && slots[index + 1] == nil
            guard attachment.arrange(ordinal: (firstStyle ?? 0) + index, heightLimit: photoHeightLimit,
                                     groupIndex: groupIndex, hasNextPrint: stacked,
                                     ink: groupIndex == nil ? nil : accent, slot: slots[index]) else { continue }
            changed = true
            let range = NSRange(location: image.offset, length: 1)
            layoutManager?.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
            layoutManager?.invalidateDisplay(forCharacterRange: range)
        }
        if hasPhotoGroups != grouped {
            hasPhotoGroups = grouped
            layoutManager?.delegate = grouped ? self : nil
            needsDisplay = true
        } else if grouped && changed {
            needsDisplay = true
        }
    }

    // Keep a pair on one line even if a short caption precedes the first
    // attachment. Never insert line breaks into the user's text.
    nonisolated func layoutManager(_ manager: NSLayoutManager, shouldBreakLineByWordBeforeCharacterAt index: Int) -> Bool {
        guard let storage = manager.textStorage, index < storage.length,
              let image = storage.attribute(.attachment, at: index, effectiveRange: nil) as? NoteImageAttachment
        else { return true }
        return (image.slot?.column ?? 0) == 0
    }

    // Keep one editable glyph and one independent hit target per photo. Move
    // only the line boundaries, leaving the full-size attachment bitmap intact.
    nonisolated func layoutManager(_ manager: NSLayoutManager,
                                   shouldSetLineFragmentRect fragment: UnsafeMutablePointer<NSRect>,
                                   lineFragmentUsedRect used: UnsafeMutablePointer<NSRect>,
                                   baselineOffset baseline: UnsafeMutablePointer<CGFloat>,
                                   in container: NSTextContainer, forGlyphRange glyphs: NSRange) -> Bool {
        guard glyphs.length > 0, let storage = manager.textStorage else { return false }
        let range = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        var i = range.location
        if Checklist.state(in: storage.string as NSString, at: i) != nil { i += 2 }
        guard i < NSMaxRange(range),
              let attachment = storage.attribute(.attachment, at: i, effectiveRange: nil) as? NoteImageAttachment,
              let index = attachment.groupIndex, attachment.slot == nil else { return false }
        let layout = attachment.printLayout(in: fragment.pointee, storage: storage, at: i)
        let top = index > 0 ? layout.topInset : 0
        let descent = fragment.pointee.height - baseline.pointee
        let bottom = attachment.hasNextPrint ? descent + layout.bottomInset : 0
        let reduction = top + bottom
        guard reduction > 0, reduction < fragment.pointee.height * 0.6 else { return false }
        fragment.pointee.size.height -= reduction
        used.pointee.size.height -= reduction
        baseline.pointee -= top
        return true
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
            // A shortened heading can leave oldEnd partway through a task.
            // Restyling the whole task also needs to keep images past oldEnd.
            dirty = source.lineRange(for: NSRange(location: 0, length: max(oldEnd, NSMaxRange(heading), NSMaxRange(dirty))))
        }
        previousLength = source.length
        previousHeadingEnd = NSMaxRange(heading)
        // setAttributes clears stale checklist styles, but it also strips
        // attachment attributes. Restore only those after restyling the rows.
        var attachments: [(NSTextAttachment, NSRange)] = []
        storage.enumerateAttribute(.attachment, in: dirty) { value, range, _ in
            if let image = value as? NSTextAttachment { attachments.append((image, range)) }
        }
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
        for (image, range) in attachments {
            storage.addAttribute(.attachment, value: image, range: range)
            storage.removeAttribute(.strikethroughStyle, range: range)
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
        if event.clickCount == 2, !hasMarkedText(),
           event.modifierFlags.intersection([.shift, .command, .option, .control]).isEmpty,
           let popover = previewForPhoto(at: point) {
            photoPreview?.close()
            photoPreview = popover
            popover.show(relativeTo: CGRect(origin: point, size: CGSize(width: 1, height: 1)),
                         of: self, preferredEdge: .maxY)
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

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        NotePasteboard.imageTypes + [.fileURL, .rtfd] + super.readablePasteboardTypes
    }

    override func paste(_ sender: Any?) {
        if !paste(from: .general) { super.pasteAsPlainText(sender) }
    }

    override func readSelection(from board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        if type == .rtfd || type == .fileURL || NotePasteboard.imageTypes.contains(type) {
            return paste(from: board)
        }
        return super.readSelection(from: board, type: type)
    }

    @discardableResult
    func paste(from board: NSPasteboard) -> Bool {
        guard isEditable else { return false }
        if let value = NotePasteboard.images(from: board) {
            breakUndoCoalescing()
            insertText(value, replacementRange: selectedRange())
            breakUndoCoalescing()
            undoManager?.setActionName("粘贴图片")
        } else if let text = board.string(forType: .string) {
            insertText(text, replacementRange: selectedRange())
        } else {
            return false
        }
        scrollRangeToVisible(selectedRange())
        return true
    }

    override func writeSelection(to board: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        guard let storage = textStorage, storage.containsAttachments(in: selectedRange()) else {
            return super.writeSelection(to: board, types: types)
        }
        return NotePasteboard.write(storage.attributedSubstring(from: selectedRange()), to: board)
    }

    // Escape belongs to the input method. An unconsumed Escape must never
    // propagate to NSPanel's default cancel/close behavior.
    override func cancelOperation(_ sender: Any?) {
        if photoPreview?.isShown == true { photoPreview?.close(); return }
        if hasMarkedText() { super.cancelOperation(sender) }
    }
}

extension NoteEditor: NSPopoverDelegate {
    // Resolve the actual tilted sheet, not the whitespace in its TextKit slot.
    func previewForPhoto(at point: NSPoint) -> NSPopover? {
        guard let manager = layoutManager, let container = textContainer, let storage = textStorage,
              let screen = window?.screen ?? NSScreen.main else { return nil }
        let local = CGPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = manager.glyphIndex(for: local, in: container)
        guard glyph < manager.numberOfGlyphs else { return nil }
        let index = manager.characterIndexForGlyph(at: glyph)
        guard index < storage.length,
              let attachment = storage.attribute(.attachment, at: index, effectiveRange: nil) as? NoteImageAttachment
        else { return nil }
        let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let position = manager.location(forGlyphAt: glyph)
        let layout = attachment.printLayout(width: manager.attachmentSize(forGlyphAt: glyph).width)
        let offset = CGPoint(x: local.x - line.minX - position.x - layout.center.x,
                             y: line.minY + position.y - local.y - layout.center.y)
        guard layout.paper.contains(offset.applying(CGAffineTransform(rotationAngle: -layout.angle))) else { return nil }

        let image = attachment.previewImage
        let scale = min(1, screen.visibleFrame.width * 0.70 / image.size.width,
                        screen.visibleFrame.height * 0.70 / image.size.height)
        let size = CGSize(width: ceil(image.size.width * scale), height: ceil(image.size.height * scale))
        let controller = NSViewController()
        controller.view = NSView(frame: CGRect(x: 0, y: 0, width: size.width + 20, height: size.height + 20))
        let view = NSImageView(frame: controller.view.bounds.insetBy(dx: 10, dy: 10))
        view.image = image
        view.imageScaling = .scaleProportionallyUpOrDown
        view.setAccessibilityLabel("图片预览")
        controller.view.addSubview(view)
        let popover = NSPopover()
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.delegate = self
        return popover
    }

    func popoverDidClose(_ notification: Notification) {
        if notification.object as? NSPopover === photoPreview { photoPreview = nil }
    }
}

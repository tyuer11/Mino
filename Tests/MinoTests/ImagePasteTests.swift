#if MINO_TEST
import AppKit

private struct ImageFailure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String, line: Int = #line) { description = "Image paste L\(line): \(message)" }
}

/// Exercise the real text system without reading or replacing the user's clipboard.
@MainActor
func testImagePaste() throws {
    let board = NSPasteboard.withUniqueName()
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("MinoImage-\(UUID())")
    defer {
        board.releaseGlobally()
        try? FileManager.default.removeItem(at: root)
    }
    let file = root.appendingPathComponent("test.sqlite")
    let space = Workspace(database: try Database(file: file))
    space.start()
    defer { for window in space.windows.values { window.orderOut(nil) } }
    guard let note = space.book.visible.first, let panel = space.windows[note.id],
          let editor = panel.firstResponder as? NoteEditor, let storage = editor.textStorage,
          let manager = editor.layoutManager, let container = editor.textContainer,
          let undo = editor.undoManager else { throw ImageFailure("Draft editor unavailable") }
    panel.alphaValue = 0
    func current() -> Note { space.book.notes[note.id]! }
    func check(_ ok: Bool, _ message: String, line: Int = #line) throws {
        if !ok { throw ImageFailure(message, line: line) }
    }

    let image = NSImage(size: NSSize(width: 800, height: 400), flipped: false) { box in
        NSColor.red.setFill()
        box.fill()
        return true
    }
    let tiff = image.tiffRepresentation!
    let png = NSBitmapImageRep(data: tiff)!.representation(using: .png, properties: [:])!
    let item = NSPasteboardItem()
    item.setString("网页图片地址", forType: .string)
    item.setData(png, forType: .png)
    board.writeObjects([item])
    undo.removeAllActions()
    try check(editor.paste(from: board) && !current().isDraft && current().title == "[图片]" &&
              current().images == [NoteImage(offset: 0, data: png)], "Image should take priority over a URL")
    try check(editor.selectedRange() == NSRange(location: 1, length: 0), "Caret should follow the image")
    let first = current().content
    undo.undo()
    try check(current().text.isEmpty && current().images.isEmpty, "Undo left a ghost image")
    undo.redo()
    try check(current().content == first, "Redo lost image bytes")

    func printLayout(in text: NSAttributedString, at index: Int, width: CGFloat) throws -> PhotoPrint {
        guard index < text.length,
              let image = text.attribute(.attachment, at: index, effectiveRange: nil) as? NoteImageAttachment
        else { throw ImageFailure("Missing photo attachment") }
        return image.printLayout(width: width)
    }

    // TextKit reserves the entire tilted print. Only the inset photo should
    // have the source image's aspect ratio.
    func imageLayout(_ width: CGFloat) throws -> PhotoPrint {
        panel.setContentSize(NSSize(width: width, height: 360))
        panel.contentView?.layoutSubtreeIfNeeded()
        manager.ensureLayout(for: container)
        let size = manager.attachmentSize(forGlyphAt: 0)
        let layout = try printLayout(in: storage, at: 0, width: size.width)
        try check(size.width <= container.size.width && size.width > container.size.width - 3 &&
                  abs(size.height - layout.size.height) <= 1, "TextKit reserved the wrong print size")
        let paper = layout.paper, photo = layout.photo
        let rotated = paper.applying(CGAffineTransform(rotationAngle: layout.angle))
            .offsetBy(dx: layout.center.x, dy: layout.center.y)
        try check(layout.angle != 0 && CGRect(origin: .zero, size: size).contains(rotated), "Tilted paper clipped")
        try check(paper.contains(photo) && photo.width > 0 && abs(photo.height * 2 - photo.width) <= 2,
                  "Photo cropped or stretched")
        let top = paper.maxY - photo.maxY, bottom = photo.minY - paper.minY
        try check(top > 0 && bottom > top && photo.width < paper.width, "Missing instant-photo border")
        return layout
    }
    let wide = try imageLayout(430)
    let narrow = try imageLayout(250)
    try check(wide.photo.width > narrow.photo.width && wide.angle == narrow.angle,
              "Resize changed the tilt or failed to scale")

    // Short screenshots need less paper below the image, for both pins and magnets.
    guard let screenshot = image.cgImage(forProposedRect: nil, context: nil, hints: nil)?
        .cropping(to: CGRect(x: 0, y: 0, width: 600, height: 200)) else { throw ImageFailure("No screenshot") }
    for ordinal in 0..<6 {
        let strip = PhotoPrint(width: 320, heightLimit: 240, aspect: 1 / 3, seed: 73, ordinal: ordinal)
        let square = PhotoPrint(width: 320, heightLimit: 240, aspect: 1, seed: 73, ordinal: ordinal)
        let bottom = strip.photo.minY - strip.paper.minY
        let ratio = bottom / strip.paper.width
        let squareRatio = (square.photo.minY - square.paper.minY) / square.paper.width
        try check(bottom > strip.paper.maxY - strip.photo.maxY && ratio < 0.07 && ratio < 0.8 * squareRatio,
                  "Wide screenshot has an oversized lower border")
        let lowerEdge = strip.center.y + strip.paper.applying(CGAffineTransform(rotationAngle: strip.angle)).minY
        try check((0...9).contains(lowerEdge), "Excess space or clipping below the rotated screenshot")
        guard let rendered = strip.render(screenshot), rendered.isValid, rendered.size == strip.size,
              let bytes = rendered.tiffRepresentation else { throw ImageFailure("Screenshot failed to render") }
        try check(strip.render(screenshot)?.tiffRepresentation == bytes, "Photo texture changed between draws")
    }
    // Every print, including later rows and the narrow stack, should have
    // pencil marks. Changing the ink must therefore change the rendered image.
    for width: CGFloat in [191, 400, 640] {
        let slots = PhotoPrint.Slot.rows(count: 6, width: width)
        var tapeCount = 0
        for (index, slot) in slots.enumerated() {
            let layout = PhotoPrint(width: slot?.width(in: width) ?? width, heightLimit: 440,
                                    aspect: 1 / 3, seed: 73, ordinal: index, groupIndex: index, slot: slot)
            if layout.fastener == .tape { tapeCount += 1 }
            guard let plain = layout.render(screenshot)?.tiffRepresentation,
                  let marked = layout.render(screenshot, ink: .orange)?.tiffRepresentation
            else { throw ImageFailure("Could not render a photo group") }
            try check(marked != plain, "Missing pencil marks on print \(index + 1) at width \(width)")
        }
        try check(tapeCount == 2, "Expected two tape styles per set of six")
    }

    panel.appearance = NSAppearance(named: .darkAqua)
    space.typography = NoteTypography(face: .system, size: 22)
    try check(NoteContent(storage) == first, "Restyling removed the attachment")
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.45))
    let reopened = try Database(file: file)
    try check(reopened.notebook.notes[note.id]?.content == first, "Image-only draft did not autosave")

    // Same U+FFFC at the same position, different bytes.
    board.clearContents()
    board.setData(tiff, forType: .tiff)
    editor.selectAll(nil)
    undo.removeAllActions()
    try check(editor.paste(from: board) && current().images.first?.data == tiff, "TIFF did not replace PNG")
    undo.undo()
    try check(current().content == first, "Undo could not restore the original image")
    editor.selectAll(nil)
    try check(editor.writeSelection(to: board, types: editor.writablePasteboardTypes) &&
              board.data(forType: .png) == png, "Copy did not return a usable, full-size image")

    let prefix = "标题👩🏽‍💻\n"
    editor.insertText(prefix, replacementRange: NSRange(location: 0, length: 0))
    editor.insertText("说明", replacementRange: NSRange(location: storage.length, length: 0))
    let mixed = current().content
    try check(mixed.images == [NoteImage(offset: prefix.utf16.count, data: png)] &&
              current().summary == "[图片]说明", "Typing moved or duplicated the image")
    editor.selectAll(nil)
    try check(editor.writeSelection(to: board, types: editor.writablePasteboardTypes) &&
              board.string(forType: .string) == mixed.plainText, "Plain text leaked an attachment character")
    editor.deleteBackward(nil)
    try check(editor.paste(from: board) && current().content == mixed, "Mixed selection failed to round trip")
    editor.setSelectedRange(NSRange(location: prefix.utf16.count + 1, length: 0))
    undo.removeAllActions()
    editor.deleteBackward(nil)
    try check(current().images.isEmpty && current().text == prefix + "说明", "Backspace deleted adjacent text")
    undo.undo()
    try check(current().content == mixed, "Undo deletion did not restore the image")

    let one = NSPasteboardItem(), duplicate = NSPasteboardItem(), two = NSPasteboardItem()
    one.setData(png, forType: .png)
    duplicate.setData(png, forType: .png)
    two.setData(tiff, forType: .tiff)
    board.clearContents()
    board.writeObjects([one, duplicate, two])
    editor.selectAll(nil)
    let triplet = [NoteImage(offset: 0, data: png), NoteImage(offset: 1, data: png), NoteImage(offset: 2, data: tiff)]
    try check(editor.readSelection(from: board, type: .png) && current().images == triplet,
              "Multi-image paste lost an item or changed the order")
    func angles(in text: NSAttributedString) throws -> [CGFloat] {
        try NoteContent(text).images.map { try printLayout(in: text, at: $0.offset, width: narrow.size.width).angle }
    }
    let pasted = try angles(in: storage)
    try check(pasted.count == 3 && pasted[0] != pasted[1], "Identical photos should have distinct tilts")
    undo.removeAllActions()
    editor.insertText(prefix, replacementRange: NSRange(location: 0, length: 0))
    try check(try angles(in: storage) == pasted, "Typing before the photos changed their tilts")
    undo.undo()
    try check(try angles(in: storage) == pasted, "Undo changed the photo tilts")
    let reloaded = NoteEditor(content: current().content) { _ in }
    reloaded.setFrameSize(editor.frame.size) // Reopen with the same number of columns.
    try check(try angles(in: reloaded.attributedString()) == pasted, "Reopening changed the photo tilts")

    // Project each tilted rectangle into one y-up coordinate system using
    // TextKit's actual attachment baseline, including any checklist indent.
    func projection(_ image: NoteImage) throws -> (paper: CGPath, photo: CGPath, grouped: Bool) {
        let glyph = manager.glyphIndexForCharacter(at: image.offset)
        let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let position = manager.location(forGlyphAt: glyph)
        let layout = try printLayout(in: storage, at: image.offset, width: manager.attachmentSize(forGlyphAt: glyph).width)
        var transform = CGAffineTransform(translationX: line.minX + position.x + layout.center.x,
                                           y: layout.center.y - line.minY - position.y).rotated(by: layout.angle)
        return (CGPath(rect: layout.paper, transform: &transform), CGPath(rect: layout.photo, transform: &transform),
                layout.groupIndex != nil)
    }
    func checkPair(grouped: Bool, startingAt index: Int = 0) throws {
        manager.ensureLayout(for: container)
        let images = current().images
        try check(images.count > index + 1, "Lost a photo when editing its neighbours")
        let a = try projection(images[index]), b = try projection(images[index + 1])
        try check(a.grouped == grouped && b.grouped == grouped, "Unexpected photo grouping")
        let overlap = a.paper.intersection(b.paper)
        if grouped {
            let shift = b.paper.boundingBox.midX - a.paper.boundingBox.midX
            try check((index.isMultiple(of: 2) ? shift > 0 : shift < 0) && !overlap.isEmpty,
                      "Print \(index) did not overlap its neighbour at width \(container.size.width): " +
                      "\(a.paper.boundingBox), \(b.paper.boundingBox)")
            try check(a.photo.intersection(b.paper).isEmpty, "Second print covered the first photo")
        } else {
            try check(overlap.isEmpty, "Separated prints still overlap")
        }
    }
    try checkPair(grouped: true) // Adjacent attachments in one paragraph.
    try checkPair(grouped: true, startingAt: 1)
    let start = prefix.utf16.count
    let tasks = NoteContent(text: prefix + "☐ \u{FFFC}\n☐ \u{FFFC}",
                            images: [NoteImage(offset: start + 2, data: png), NoteImage(offset: start + 6, data: tiff)])
    editor.insertText(tasks.attributedText(), replacementRange: NSRange(location: 0, length: storage.length))
    try checkPair(grouped: true)
    panel.setContentSize(NSSize(width: 430, height: 480))
    panel.contentView?.layoutSubtreeIfNeeded()
    try checkPair(grouped: true)
    for separator in ["\n", "说明\n"] {
        undo.removeAllActions()
        editor.insertText(separator, replacementRange: NSRange(location: start + 4, length: 0))
        try check(current().images.map(\.data) == [png, tiff], "Inserting a caption changed the images")
        try checkPair(grouped: false)
        undo.undo()
        try check(current().content == tasks, "Undo lost the image tasks")
        try checkPair(grouped: true)
    }
    undo.removeAllActions()
    editor.setSelectedRange(NSRange(location: start + 2, length: 0))
    editor.toggleCompletion()
    try check(current().text == prefix + "☐ \u{FFFC}\n☑ \u{FFFC}" && current().images.map(\.data) == [tiff, png],
              "Checking the first photo must move only its own task")
    try checkPair(grouped: true)
    undo.undo()
    try check(current().content == tasks, "Undo did not restore both photos to their original tasks")

    // Count actual text lines instead of relying on the requested column count.
    func checkRows(_ width: CGFloat, _ expected: [Int]) throws {
        let before = current().content, selection = editor.selectedRange()
        panel.setContentSize(NSSize(width: width, height: 480))
        panel.contentView?.layoutSubtreeIfNeeded()
        manager.ensureLayout(for: container)
        let glyphs = before.images.map { manager.glyphIndexForCharacter(at: $0.offset) }
        let rows = Dictionary(grouping: glyphs) { manager.lineFragmentRect(forGlyphAt: $0, effectiveRange: nil).minY }
        let counts = rows.keys.sorted().map { rows[$0]!.count }
        try check(counts == expected, "Expected \(expected) photos per row at \(width) pt, got \(counts)")
        for row in rows.values {
            var lastX: CGFloat = -1
            for glyph in row {
                let x = manager.location(forGlyphAt: glyph).x
                let size = manager.attachmentSize(forGlyphAt: glyph)
                try check(x > lastX && size.width > 0 && x + size.width <= container.size.width + 0.5,
                          "Photos share a column or extend beyond the text area")
                lastX = x
            }
        }
        try check(NoteContent(storage) == before && editor.selectedRange() == selection, "Reflow edited the note or selection")
    }
    func pastePhotos(_ count: Int, after text: String) throws {
        editor.insertText(text, replacementRange: NSRange(location: 0, length: storage.length))
        board.clearContents()
        board.writeObjects((0..<count).map { index in
            let item = NSPasteboardItem()
            if index.isMultiple(of: 2) { item.setData(png, forType: .png) }
            else { item.setData(tiff, forType: .tiff) }
            return item
        })
        try check(editor.paste(from: board) && current().text == text + String(repeating: "\u{FFFC}", count: count),
                  "Visual wrapping inserted or removed characters")
    }
    try checkRows(462, [1, 1]) // Separate tasks cannot share a row.
    try pastePhotos(2, after: "参考📌")
    try checkRows(462, [2])
    let pair = current().content
    editor.setSelectedRange(NSRange(location: pair.images[1].offset, length: 1))
    try checkRows(250, [1, 1])
    try checkRows(462, [2])
    try check(editor.writeSelection(to: board, types: editor.writablePasteboardTypes) &&
              board.data(forType: .tiff) == tiff, "Copy changed the selected photo")
    undo.removeAllActions()
    editor.deleteBackward(nil)
    try check(current().images == [pair.images[0]], "Deleting one photo affected its neighbour")
    undo.undo()
    try check(current().content == pair, "Undo did not restore the original photo bytes")
    editor.insertText("\n", replacementRange: NSRange(location: pair.images[1].offset, length: 0))
    try checkRows(462, [1, 1])
    try pastePhotos(2, after: "☑ ")
    try checkRows(462, [2])
    let marker = manager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
    let photoGlyph = manager.glyphIndexForCharacter(at: current().images[0].offset)
    try check(marker.minY == manager.lineFragmentRect(forGlyphAt: photoGlyph, effectiveRange: nil).minY &&
              manager.location(forGlyphAt: photoGlyph).x >= 23, "Photo row detached from its checkbox or covered it")
    try pastePhotos(5, after: "")
    try checkRows(462, [1, 2, 2])
    let lead = try projection(current().images[0]), next = try projection(current().images[1])
    try check(lead.photo.boundingBox.width > next.photo.boundingBox.width, "An odd group should start with a larger print")
    for image in current().images {
        let photo = try projection(image).photo.boundingBox
        let point = CGPoint(x: editor.textContainerOrigin.x + photo.midX, y: editor.textContainerOrigin.y - photo.midY)
        let detail = editor.previewForPhoto(at: point)?.contentViewController?.view
        let view = detail?.subviews.first as? NSImageView
        try check(view?.image?.size == NSSize(width: 800, height: 400) && (view?.frame.width ?? 0) > photo.width,
                  "Preview missed a tilted print or used the decorated thumbnail")
    }
    try check(editor.previewForPhoto(at: .zero) == nil, "Whitespace should not open a photo")
    try pastePhotos(6, after: "")
    try checkRows(462, [2, 2, 2])
    try checkRows(720, [3, 3])
    try checkRows(462, [2, 2, 2])

    board.clearContents()
    board.setString("普通文本", forType: .string)
    editor.selectAll(nil)
    try check(editor.paste(from: board) && current().text == "普通文本" && current().images.isEmpty, "Text fallback")
    board.clearContents()
    board.setData(Data([1, 2, 3]), forType: .png)
    editor.selectAll(nil)
    try check(!editor.paste(from: board) && current().text == "普通文本", "Malformed image destroyed selection")

    let original = root.appendingPathComponent("图片.png")
    try png.write(to: original)
    board.clearContents()
    board.writeObjects([original as NSURL])
    editor.setSelectedRange(NSRange(location: 2, length: 2))
    try check(editor.paste(from: board) && current().content.plainText == "普通[图片]", "Finder paste")
    try FileManager.default.removeItem(at: original)
    let expected = current().content
    space.close(note.id)
    space.open(note.id)
    guard let restored = space.windows[note.id]?.firstResponder as? NoteEditor else { throw ImageFailure("Reopen") }
    let saved = try Database(file: file).notebook.notes[note.id]
    try check(saved?.content == expected && NoteContent(restored.attributedString()) == expected &&
              expected.images == [NoteImage(offset: 2, data: png)], "Image still depends on source file")
    try check(NoteExport.write([current(), current()], to: root).isEmpty, "Export with duplicate name failed")
    let exported = root.appendingPathComponent("普通[图片] (2).rtfd")
    let document = try NSAttributedString(url: exported, options: [.documentType: NSAttributedString.DocumentType.rtfd],
                                          documentAttributes: nil)
    let attachment = document.attribute(.attachment, at: 2, effectiveRange: nil) as? NSTextAttachment
    try check(document.string == expected.text && attachment?.fileWrapper?.regularFileContents == png,
              "RTFD lost text or original image")
    print("PASS image paste, tilt, overlap and reflow, clipboard formats, Undo and Redo, autosave, reopen and RTFD export")
}
#endif

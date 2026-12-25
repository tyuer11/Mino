import AppKit

extension NoteEditor {
    private struct PrefixEdit {
        var range: NSRange
        var value: String
    }

    /// Replace the affected paragraphs as one native, undoable edit. Apply
    /// prefix deltas to the selection so the caret stays next to the same text.
    private func replacePrefixes(_ edits: [PrefixEdit], name: String) {
        guard let first = edits.first, let last = edits.last else { return }
        let old = selectedRange()
        func mapped(_ index: Int) -> Int {
            var delta = 0
            for edit in edits {
                if index < edit.range.location { break }
                let n = edit.value.utf16.count
                if index < NSMaxRange(edit.range) {
                    return n == edit.range.length ? index + delta : edit.range.location + delta + n
                }
                delta += n - edit.range.length
            }
            return index + delta
        }

        let span = NSRange(location: first.range.location, length: NSMaxRange(last.range) - first.range.location)
        let source = string as NSString
        var pieces: [String] = []
        var cursor = span.location
        for edit in edits {
            if cursor < edit.range.location {
                pieces.append(source.substring(with: NSRange(location: cursor, length: edit.range.location - cursor)))
            }
            pieces.append(edit.value)
            cursor = NSMaxRange(edit.range)
        }
        let replacement = pieces.joined()
        breakUndoCoalescing()
        insertText(replacement, replacementRange: span)
        breakUndoCoalescing()
        undoManager?.setActionName(name)
        let start = old.length == 0 ? mapped(old.location) : (old.location == span.location ? span.location : mapped(old.location))
        let end = mapped(NSMaxRange(old))
        guard start <= end, end <= string.utf16.count else { return }
        setSelectedRange(NSRange(location: start, length: end - start))
    }

    @objc func toggleChecklist() {
        guard isEditable, !hasMarkedText() else { return }
        let source = string as NSString
        let lines = Checklist.lines(source, selection: selectedRange(), expandList: true)
        let items = lines.filter { $0.end > $0.start || lines.count == 1 }
        let remove = items.allSatisfy { $0.done != nil }
        let edits: [PrefixEdit] = items.compactMap { line in
            if !remove && line.done != nil { return nil }
            return PrefixEdit(range: NSRange(location: line.start, length: line.listPrefix(source)),
                              value: remove ? "" : Checklist.pending)
        }
        replacePrefixes(edits, name: remove ? "取消待办列表" : "设为待办列表")
        skipMarker()
        scrollRangeToVisible(selectedRange())
    }

    @objc func toggleCompletion() {
        guard isEditable, !hasMarkedText() else { return }
        let items = Checklist.lines(string as NSString, selection: selectedRange()).filter { $0.done != nil }
        setCompletion(items)
    }

    func setCompletion(_ items: [Checklist.Line]) {
        guard isEditable, !hasMarkedText() else { return }
        let complete = items.contains { $0.done == false }
        let edits = items.filter { $0.done != nil && $0.done != complete }.map { line in
            PrefixEdit(range: NSRange(location: line.start, length: 1), value: complete ? "☑" : "☐")
        }
        let offset = enclosingScrollView?.contentView.bounds.origin
        replacePrefixes(edits, name: complete ? "完成待办" : "重新打开待办")
        if let offset, let scroll = enclosingScrollView {
            scroll.contentView.scroll(to: offset)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    func continueChecklist() -> Bool {
        guard isEditable, !hasMarkedText() else { return false }
        let source = string as NSString
        let selection = selectedRange()
        let line = Checklist.Line(source, at: selection.location)
        guard line.done != nil, NSMaxRange(selection) <= line.end else { return false }
        if line.body(source).allSatisfy({ $0.isWhitespace }) {
            insertText("", replacementRange: NSRange(location: line.start, length: line.end - line.start))
        } else {
            let start = max(line.start + 2, selection.location)
            let replace = NSRange(location: start, length: max(0, NSMaxRange(selection) - start))
            insertText("\n" + Checklist.pending, replacementRange: replace)
        }
        scrollRangeToVisible(selectedRange())
        return true
    }

    func removeCheckboxIfNeeded(forward: Bool) -> Bool {
        let s = selectedRange()
        guard isEditable, !hasMarkedText(), s.length == 0 else { return false }
        let line = Checklist.Line(string as NSString, at: s.location)
        guard line.done != nil, s.location - line.start <= (forward ? 1 : 2) else { return false }
        insertText("", replacementRange: NSRange(location: line.start, length: 2))
        return true
    }
}

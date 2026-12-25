import AppKit

extension NoteEditor {
    private struct PrefixEdit {
        var range: NSRange
        var value: String
    }

    // Merge the edit and the move into one TextKit replacement, so Undo
    // restores both the checkbox and its position in a single step.
    private func editChecklist(_ range: NSRange, value: String, selection: NSRange, name: String, completing: Bool = false) {
        let proposed = (string as NSString).replacingCharacters(in: range, with: value)
        if let ordered = Checklist.ordered(proposed, selection: selection) {
            let inserted = NSRange(location: range.location, length: value.utf16.count)
            let span = NSUnionRange(inserted, ordered.range)
            let old = NSRange(location: span.location, length: span.length - inserted.length + range.length)
            replaceChecklist(old, value: (ordered.text as NSString).substring(with: span),
                             selection: ordered.selection, name: name)
            animateChecklist(ordered.moves, completing: completing)
        } else {
            replaceChecklist(range, value: value, selection: selection, name: name)
        }
    }

    private func replaceChecklist(_ range: NSRange, value: String, selection: NSRange, name: String) {
        breakUndoCoalescing()
        insertText(value, replacementRange: range)
        breakUndoCoalescing()
        undoManager?.setActionName(name)
        if NSMaxRange(selection) <= string.utf16.count { setSelectedRange(selection) }
    }

    func orderChecklist() {
        let selection = selectedRange()
        guard let ordered = Checklist.ordered(string, selection: selection) else { return }
        replaceChecklist(ordered.range, value: (ordered.text as NSString).substring(with: ordered.range),
                         selection: ordered.selection, name: "整理待办")
        if selection != ordered.selection { scrollRangeToVisible(ordered.selection) }
        animateChecklist(ordered.moves, completing: false)
    }

    /// Replace the affected paragraphs as one native, undoable edit. Apply
    /// prefix deltas to the selection so the caret stays next to the same text.
    private func replacePrefixes(_ edits: [PrefixEdit], name: String, completing: Bool = false) {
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
        let start = old.length == 0 ? mapped(old.location) : (old.location == span.location ? span.location : mapped(old.location))
        let end = mapped(NSMaxRange(old))
        editChecklist(span, value: pieces.joined(), selection: NSRange(location: start, length: end - start),
                      name: name, completing: completing)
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
        scrollRangeToVisible(selectedRange())
    }

    func setCompletion(_ items: [Checklist.Line]) {
        guard isEditable, !hasMarkedText() else { return }
        let complete = items.contains { $0.done == false }
        let edits = items.filter { $0.done != nil && $0.done != complete }.map { line in
            PrefixEdit(range: NSRange(location: line.start, length: 1), value: complete ? "☑" : "☐")
        }
        let offset = enclosingScrollView?.contentView.bounds.origin
        replacePrefixes(edits, name: complete ? "完成待办" : "重新打开待办", completing: complete)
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
        if line.isEmpty(source) {
            // A second Return exits the whole list. Keep the completed tail
            // attached to its tasks instead of stranding it below a blank line.
            var last = line
            while last.next < source.length {
                let next = Checklist.Line(source, at: last.next)
                guard next.done == true else { break }
                last = next
            }
            var tail = ""
            if last.end > line.end {
                tail = source.substring(with: NSRange(location: line.next, length: last.end - line.next))
                tail += source.substring(with: NSRange(location: line.end, length: line.next - line.end))
            }
            let span = NSRange(location: line.start, length: last.end - line.start)
            replaceChecklist(span, value: tail, selection: NSRange(location: line.start + tail.utf16.count, length: 0),
                             name: "结束待办列表")
        } else {
            let start = max(line.start + 2, selection.location)
            let replace = NSRange(location: start, length: max(0, NSMaxRange(selection) - start))
            let value = "\n" + Checklist.pending
            editChecklist(replace, value: value, selection: NSRange(location: start + value.utf16.count, length: 0),
                          name: "添加待办")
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

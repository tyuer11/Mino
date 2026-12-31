import Foundation

/// The two plain-text prefixes survive copy, TXT export and older versions of
/// Mino. TextKit ranges are UTF-16 offsets, even for emoji and CRLF documents.
enum Checklist {
    static let pending = "☐ "
    static let checked = "☑ "

    static func state(in text: NSString, at start: Int) -> Bool? {
        guard start >= 0, start + 1 < text.length else { return nil }
        let c = text.character(at: start)
        guard (c == 0x2610 || c == 0x2611), text.character(at: start + 1) == 32 else { return nil }
        return c == 0x2611
    }

    struct Progress {
        var completed = 0
        var total = 0
        var needsOrdering = false
    }

    static func progress(_ text: String) -> Progress? {
        guard text.contains("☐") || text.contains("☑") else { return nil }
        let source = text as NSString
        var i = 0, progress = Progress(), seenChecked = false
        while i < source.length {
            let line = Line(source, at: i)
            if let done = line.done {
                progress.total += 1
                if done {
                    progress.completed += 1
                    seenChecked = true
                } else if seenChecked && !progress.needsOrdering && !line.isEmpty(source) {
                    progress.needsOrdering = true
                }
            } else {
                seenChecked = false
            }
            i = line.next
        }
        return progress.total == 0 ? nil : progress
    }

    struct Line {
        let start: Int
        let end: Int
        let next: Int
        let done: Bool?

        init(_ source: NSString, at position: Int) {
            var a = 0, b = 0, c = 0
            source.getLineStart(&a, end: &b, contentsEnd: &c, for: NSRange(location: position, length: 0))
            start = a
            end = c
            next = b
            done = Checklist.state(in: source, at: a)
        }

        func isEmpty(_ source: NSString) -> Bool {
            let offset = start + (done == nil ? 0 : 2)
            return source.substring(with: NSRange(location: offset, length: end - offset)).allSatisfy(\.isWhitespace)
        }

        // Only interpreted on an explicit conversion. Ordinary typing and
        // reading an old note must never change the user's numbered list.
        func listPrefix(_ source: NSString) -> Int {
            if done != nil { return 2 }
            guard start < end else { return 0 }
            let c = source.character(at: start)
            var i = start
            if (0x2460...0x2473).contains(c) || (0x3251...0x325F).contains(c) || (0x32B1...0x32BF).contains(c) {
                i += 1
            } else if c == 0x2022 || c == 45 || c == 42 {
                guard i + 1 < end, source.character(at: i + 1) == 32 else { return 0 }
                i += 1
            } else {
                while i < end && i - start < 3 && (48...57).contains(source.character(at: i)) { i += 1 }
                guard i > start, i < end else { return 0 }
                let separator = source.character(at: i)
                guard separator == 0x3001 || ((separator == 46 || separator == 41)
                      && i + 1 < end && source.character(at: i + 1) == 32) else { return 0 }
                i += 1
            }
            while i < end && source.character(at: i) == 32 { i += 1 }
            return i - start
        }
    }

    /// An unselected numbered item converts its contiguous list in one action.
    /// Otherwise include only paragraphs touched by the selection.
    static func lines(_ source: NSString, selection: NSRange, expandList: Bool = false) -> [Line] {
        var first = Line(source, at: selection.location)
        let expand = expandList && selection.length == 0 && first.done == nil && first.listPrefix(source) > 0
        while expand && first.start > 0 {
            let previous = Line(source, at: first.start - 1)
            guard previous.done == nil, previous.listPrefix(source) > 0 else { break }
            first = previous
        }
        var result = [first]
        var cursor = first.next
        while cursor < source.length && (expand || cursor < NSMaxRange(selection)) {
            let line = Line(source, at: cursor)
            if expand && (line.done != nil || line.listPrefix(source) == 0) { break }
            result.append(line)
            cursor = line.next
        }
        return result
    }

    /// Adjacent rows that travel together share one range. Source positions
    /// identify them even when two tasks have identical text.
    struct Block {
        let source: Int
        var destination: NSRange
        let completed: Bool
    }

    struct Ordering {
        let text: String
        let range: NSRange
        let selection: NSRange
        let moves: [[Block]]
    }

    /// Keep each run of tasks independent. A new, still-empty input row can
    /// stay where Return put it until there is something to move. If provided,
    /// the attributed copy follows the same row moves, including its images.
    static func ordered(_ text: String, selection: NSRange = NSRange(),
                        attributed: NSMutableAttributedString? = nil) -> Ordering? {
        guard text.contains("☑"), text.contains("☐") else { return nil }
        let source = text as NSString
        var result: NSMutableString?
        var changed: NSRange?
        var mapped = selection
        var moves: [[Block]] = []
        var cursor = 0
        while cursor < source.length {
            let first = Line(source, at: cursor)
            cursor = first.next
            guard first.done == true else { continue }
            var rows = [first]
            while cursor < source.length {
                let row = Line(source, at: cursor)
                guard row.done != nil else { break }
                rows.append(row)
                cursor = row.next
            }
            // Exclude the already sorted tail from TextKit's replacement.
            while rows.last?.done == true { rows.removeLast() }
            let pending = rows.filter { $0.done == false }
            guard pending.contains(where: { !$0.isEmpty(source) }) else { continue }
            let completed = rows.filter { $0.done == true }

            // Keep the separators in their original slots, even for mixed
            // CRLF/LF or an unterminated last line. Map by row, not by title.
            var replacement = ""
            let rich = attributed.map { _ in NSMutableAttributedString(string: "") }
            var start = first.start
            var selected: NSRange?
            var blocks: [Block] = []
            var previousEnd: Int?
            for (slot, row) in zip(rows, pending + completed) {
                let length = row.end - row.start
                let separator = slot.next - slot.end
                if previousEnd == row.start && blocks.last?.completed == row.done {
                    blocks[blocks.count - 1].destination.length += length + separator
                } else {
                    blocks.append(Block(source: row.start, destination: NSRange(location: start, length: length + separator),
                                        completed: row.done == true))
                }
                previousEnd = row.next
                let body = NSRange(location: row.start, length: length)
                let newline = NSRange(location: slot.end, length: separator)
                if let rich, let attributed {
                    rich.append(attributed.attributedSubstring(from: body))
                    rich.append(attributed.attributedSubstring(from: newline))
                } else {
                    replacement += source.substring(with: body)
                    replacement += source.substring(with: newline)
                }
                if selection.length == 0 {
                    if (row.start...row.end).contains(selection.location) {
                        mapped.location = start + selection.location - row.start
                    }
                } else {
                    let part = NSIntersectionRange(selection, NSRange(location: row.start, length: row.next - row.start))
                    if part.length > 0 {
                        let offset = min(length, part.location - row.start)
                        let end = NSMaxRange(part) > row.end ? length + separator : NSMaxRange(part) - row.start
                        let moved = NSRange(location: start + offset, length: end - offset)
                        selected = selected.map { NSUnionRange($0, moved) } ?? moved
                    }
                }
                start += length + separator
            }
            moves.append(blocks)
            let span = NSRange(location: first.start, length: start - first.start)
            if let selected {
                let lower = mapped.location < first.start ? mapped.location : selected.location
                let upper = NSMaxRange(mapped) > start ? NSMaxRange(mapped) : NSMaxRange(selected)
                mapped = NSRange(location: lower, length: upper - lower)
            }
            if let rich {
                attributed?.replaceCharacters(in: span, with: rich)
            } else {
                if result == nil { result = NSMutableString(string: text) }
                result?.replaceCharacters(in: span, with: replacement)
            }
            changed = changed.map { NSUnionRange($0, span) } ?? span
        }
        guard let changed, let ordered = attributed?.string ?? (result as String?) else { return nil }
        return Ordering(text: ordered, range: changed, selection: mapped, moves: moves)
    }
}

extension Note {
    var checklistProgress: Checklist.Progress? { Checklist.progress(text) }
}

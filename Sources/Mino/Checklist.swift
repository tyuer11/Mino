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

    static func progress(_ text: String) -> (completed: Int, total: Int)? {
        guard text.contains("☐") || text.contains("☑") else { return nil }
        let source = text as NSString
        var i = 0, total = 0, completed = 0
        while i < source.length {
            if let done = state(in: source, at: i) {
                total += 1
                if done { completed += 1 }
            }
            i = NSMaxRange(source.lineRange(for: NSRange(location: i, length: 0)))
        }
        return total == 0 ? nil : (completed, total)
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

        func body(_ source: NSString) -> String {
            let offset = start + (done == nil ? 0 : 2)
            return source.substring(with: NSRange(location: offset, length: end - offset))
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
}

extension Note {
    var checklistProgress: (completed: Int, total: Int)? { Checklist.progress(text) }
}

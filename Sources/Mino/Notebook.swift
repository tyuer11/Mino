import AppKit

/// State transitions are applied to a candidate copy before a window is hidden or destroyed.
struct Notebook {
    var notes: [UUID: Note] = [:]
    var ordered: [Note] {
        notes.values.sorted {
            if $0.modified != $1.modified { return $0.modified > $1.modified }
            return $0.created > $1.created
        }
    }
    var visible: [Note] {
        notes.values.filter { $0.status == .open }.sorted { $0.layerOrder < $1.layerOrder }
    }
    var hiddenCount: Int { notes.values.lazy.filter { $0.status == .hidden }.count }

    mutating func raise(_ id: UUID) {
        guard let n = notes[id], n.status == .open else { return }
        let previous = notes.values.map(\.layerOrder).max() ?? 0
        if n.layerOrder != previous || previous == 0 { notes[id]?.layerOrder = previous &+ 1 }
    }

    mutating func open(_ id: UUID) {
        guard let n = notes[id], n.status != .trash else { return }
        notes[id]?.status = .open
        notes[id]?.isFolded = false
        raise(id)
    }

    mutating func dismiss(_ id: UUID, to state: NoteStatus) {
        guard var note = notes[id], note.status != .trash else { return }
        if note.isDraft { notes.removeValue(forKey: id); return }
        note.status = state
        if state == .trash { note.trashedAt = Date() }
        notes[id] = note
    }

    mutating func hide(keeping id: UUID?) {
        if let id, notes[id]?.status != .open { return }
        for n in visible where n.id != id { dismiss(n.id, to: .hidden) }
    }

    mutating func restoreHidden() {
        for n in notes.values where n.status == .hidden { notes[n.id]?.status = .open }
    }

    mutating func restoreDeleted(_ id: UUID, undoOpen: Bool = false) {
        guard notes[id]?.status == .trash else { return }
        let reopen = undoOpen && hiddenCount == 0
        notes[id]?.status = reopen ? .open : .closed
        notes[id]?.trashedAt = nil
    }

    mutating func erase(_ target: UUID?) {
        for n in notes.values where n.status == .trash && (target == nil || n.id == target) {
            notes.removeValue(forKey: n.id)
        }
    }
}

enum NoteExport {
    static func fileExtension(for note: Note) -> String { note.images.isEmpty ? "txt" : "rtfd" }

    static func writeCopy(_ note: Note, to url: URL, overwrite: Bool) throws {
        if note.images.isEmpty {
            try Data(note.text.utf8).write(to: url, options: overwrite ? .atomic : .withoutOverwriting)
            return
        }
        let text = note.content.attributedText()
        let package = try text.fileWrapper(from: NSRange(location: 0, length: text.length),
                                           documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
        if overwrite {
            try package.write(to: url, options: .atomic, originalContentsURL: nil)
        } else {
            // FileWrapper can overwrite an existing directory. Publish the
            // complete package with the same no-overwrite policy as TXT.
            let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(UUID()).rtfd")
            defer { try? FileManager.default.removeItem(at: temporary) }
            try package.write(to: temporary, options: [], originalContentsURL: nil)
            try FileManager.default.moveItem(at: temporary, to: url)
        }
    }

    static func filename(for note: Note) -> String {
        var invalid = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/:\\"))
        // Keep combining sequences (such as emoji professions) intact.
        invalid.remove(charactersIn: "\u{200C}\u{200D}")
        let cleaned = note.title.components(separatedBy: invalid).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        var bytes = 0
        let stem = cleaned.prefix { c in bytes += c.utf8.count; return bytes <= 205 }
        return stem.isEmpty ? "无标题便签" : String(stem)
    }

    static func write(_ notes: [Note], to directory: URL) -> [Note] {
        var failed: [Note] = []
        for note in notes where !note.isDraft && note.status != .trash {
            let name = filename(for: note)
            var count = 1
            while true {
                let suffix = count == 1 ? "" : " (\(count))"
                let url = directory.appendingPathComponent(name + suffix).appendingPathExtension(fileExtension(for: note))
                do {
                    try writeCopy(note, to: url, overwrite: false)
                    break
                } catch let e as CocoaError where e.code == .fileWriteFileExists {
                    count += 1
                } catch {
                    failed.append(note)
                    break
                }
            }
        }
        return failed
    }
}

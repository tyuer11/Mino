import AppKit
import SwiftUI

@MainActor
final class DrawerModel: ObservableObject {
    weak var controller: DrawerController?
    weak var search: NSTextField?
    let actions: DrawerActions

    @Published var typography = NoteTypography()
    @Published var kind = DrawerPlacement.Kind.right
    @Published var topInset: CGFloat = 0
    @Published var islandInsets = EdgeInsets()
    @Published private(set) var inTrash = false
    @Published private(set) var guarded = false
    @Published private(set) var query = ""
    @Published private(set) var rows: [Note] = []
    @Published private(set) var selected: UUID?
    @Published private(set) var hiddenCount = 0
    @Published private(set) var draftCount = 0
    @Published private(set) var openCount = 0
    @Published private(set) var trashCount = 0
    @Published var searchFocused = false
    @Published var updateAvailable = false
    private var records = [Note]()

    init(actions: DrawerActions) { self.actions = actions }
    var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    func reload(_ notes: [Note], guarded: Bool) {
        records = notes
        draftCount = notes.lazy.filter(\.isDraft).count
        hiddenCount = records.filter { $0.status == .hidden }.count
        openCount = notes.filter { $0.status == .open }.count
        trashCount = records.filter { $0.status == .trash }.count
        self.guarded = guarded && hiddenCount > 0
        refresh()
    }

    func reset() {
        inTrash = false
        clearQuery()
        records = []
        rows = []
        guarded = false
        hiddenCount = 0
        draftCount = 0
        openCount = 0
        trashCount = 0
        searchFocused = false
    }

    private func clearQuery() {
        query = ""
        selected = nil
        if let search, !search.stringValue.isEmpty {
            search.stringValue = ""
            search.currentEditor()?.string = ""
        }
    }

    func revealList(trash: Bool = false) {
        guarded = false
        if inTrash != trash { clearQuery() }
        inTrash = trash
        refresh()
    }

    func showTrash(_ on: Bool) {
        controller?.engage()
        revealList(trash: on)
        controller?.focusSearch()
    }

    private func refresh() {
        if guarded { rows = []; selected = nil; return }
        let keyword = term
        var results = records.filter { note in
            if note.isDraft { return !inTrash && keyword.isEmpty }
            return (note.status == .trash) == inTrash &&
             (keyword.isEmpty || note.content.plainText.range(of: keyword, options: .caseInsensitive) != nil
             || note.title.range(of: keyword, options: .caseInsensitive) != nil)
        }
        if inTrash { results.sort { ($0.trashedAt ?? .distantPast) > ($1.trashedAt ?? .distantPast) } }
        rows = results
        if !rows.contains(where: { $0.id == selected }) {
            selected = keyword.isEmpty ? nil : rows.first?.id
        }
    }

    func editQuery(_ value: String) {
        guard value != query else { return }
        query = value
        selected = nil
        refresh()
    }

    func escape() {
        if !query.isEmpty { clearQuery(); refresh(); controller?.focusSearch() }
        else { controller?.collapse() }
    }

    func step(_ delta: Int) {
        guard !rows.isEmpty else { return }
        let prev = rows.firstIndex { $0.id == selected } ?? (delta < 0 ? rows.count : -1)
        selected = rows[min(rows.count - 1, max(0, prev + delta))].id
    }

    func enter() {
        guard !inTrash, let id = selected ?? rows.first?.id else { return }
        open(id)
    }

    func open(_ id: UUID) {
        actions.open(id)
    }

    func create() {
        actions.create()
    }
}

struct DrawerInput: NSViewRepresentable {
    @ObservedObject var model: DrawerModel

    func makeCoordinator() -> Coordinator { Coordinator(model) }
    func makeNSView(context: Context) -> NSTextField {
        let field = Field()
        field.delegate = context.coordinator
        field.model = model
        field.drawsBackground = false
        field.isBordered = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 14)
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        model.search = field
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let hint = model.inTrash ? "搜索废纸篓" : "搜索便签"
        let colors = MinoColors(dark: context.environment.colorScheme == .dark)
        if field.placeholderAttributedString?.string != hint || field.textColor != colors.title {
            field.textColor = colors.title
            field.placeholderAttributedString = NSAttributedString(string: hint, attributes: [.foregroundColor: colors.muted])
            field.setAccessibilityLabel(hint)
        }
    }

    private final class Field: NSTextField {
        weak var model: DrawerModel?
        override func becomeFirstResponder() -> Bool {
            let focused = super.becomeFirstResponder()
            if focused {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.currentEditor() != nil else { return }
                    self.model?.searchFocused = true
                }
            }
            return focused
        }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var needsPanelToBecomeKey: Bool { true }
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        let model: DrawerModel
        init(_ model: DrawerModel) { self.model = model }

        func controlTextDidBeginEditing(_ obj: Notification) {
            model.controller?.engage()
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            model.searchFocused = false
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField,
                  (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
            model.editQuery(field.stringValue)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch commandSelector {
            case #selector(NSResponder.insertNewline(_:)): model.enter()
            case #selector(NSResponder.cancelOperation(_:)): model.escape()
            case #selector(NSResponder.moveUp(_:)): model.step(-1)
            case #selector(NSResponder.moveDown(_:)): model.step(1)
            default: return false
            }
            return true
        }
    }
}

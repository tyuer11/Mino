import AppKit
import SwiftUI

private struct Ink {
    let dark: Bool
    private var colors: MinoColors { MinoColors(dark: dark) }
    var title: Color { Color(nsColor: colors.title) }
    var secondary: Color { Color(nsColor: colors.secondary) }
    var muted: Color { Color(nsColor: colors.muted) }
    var paper: Color { Color(nsColor: colors.panel) }
    var red: Color { Color(nsColor: colors.warning) }
    var pin: Color { Color(nsColor: colors.pin) }
    var edge: Color { title.opacity(dark ? 0.14 : 0.12) }
    var match: Color { Color(nsColor: NSColor(minoHex: dark ? 0x69542E : 0xF3DD9D)) }
}

struct DrawerTip: View {
    let dismiss: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let ink = Ink(dark: scheme == .dark)
        HStack(spacing: 8) {
            Image(systemName: "sidebar.squares.right").foregroundStyle(ink.title)
            Text("点击查看便签，拖动换位置").font(.system(size: 13, weight: .medium))
            Spacer(minLength: 0)
            Button(action: dismiss) {
                Image(systemName: "xmark").frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("关闭提示").help("关闭提示")
        }
        .padding(.leading, 14).padding(.trailing, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(ink.title)
        .background(ink.paper, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(ink.edge, lineWidth: 0.5))
    }
}

struct DrawerBody: View {
    @ObservedObject var model: DrawerModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    private var ink: Ink { Ink(dark: scheme == .dark) }

    var body: some View {
        VStack(spacing: 0) {
            if model.kind == .island {
                // Reserve the camera and menu bar for the drag target. Even
                // the first row of buttons must be entirely below this area.
                DrawerTitleDrag(controller: model.controller).frame(height: model.topInset)
            }
            header
            if model.guarded {
                placeholder("eye.slash", "已暂藏 \(model.hiddenCount) 张便签", "查看列表") {
                    model.controller?.showSearch()
                }
            } else {
                search
                if model.rows.isEmpty {
                    let empty = model.inTrash ? "废纸篓为空" : "还没有便签"
                    placeholder(model.term.isEmpty ? (model.inTrash ? "trash" : "square.and.pencil") : "magnifyingglass",
                                model.term.isEmpty ? empty : "没有匹配的便签",
                                model.inTrash ? nil : "新建便签", action: model.create)
                } else {
                    list
                }
            }
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(ink.title)
        .tint(ink.title)
        .padding(model.islandInsets)
        .background {
            if model.kind == .island {
                DrawerIsland(insets: model.islandInsets).fill(.black)
            } else {
                paper
            }
        }
        .ignoresSafeArea()
    }

    // A rectangular behind-window blur would remain visible outside all four
    // corners on white. Keep the grain and outline inside the paper path.
    private var paper: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .circular)
        return shape.fill(ink.paper)
            .overlay {
                Canvas { context, size in
                    let bounds = CGRect(origin: .zero, size: size)
                    context.clip(to: shape.path(in: bounds))
                    context.withCGContext { PaperTexture.draw(in: $0, bounds: bounds, dark: ink.dark) }
                }
            }
            .overlay(shape.strokeBorder(ink.edge, lineWidth: 0.5))
            .allowsHitTesting(false)
    }

    private var header: some View {
        HStack(spacing: 8) {
            if model.inTrash {
                Image(systemName: "trash").font(.system(size: 17, weight: .medium)).foregroundStyle(ink.title)
            } else {
                StackedPaper(ink: ink, compact: true).frame(width: 23, height: 24)
            }
            Text(model.inTrash ? "废纸篓" : "便签").font(.system(size: 18.5, weight: .semibold))
            if !model.guarded {
                let includesDrafts = !model.inTrash && model.term.isEmpty && model.draftCount > 0
                let count = max(0, model.rows.count - (includesDrafts ? model.draftCount : 0))
                Text(verbatim: includesDrafts ? "已存 \(count)" : "\(count)")
                    .font(.system(size: 13, weight: .regular).monospacedDigit())
                    .foregroundStyle(ink.muted)
                    .frame(minHeight: 20)
                    .help(includesDrafts ? "已保存 \(count) 张，另有 \(model.draftCount) 张空白草稿" : "共 \(count) 张")
            }
            Spacer(minLength: 0)
            if !model.inTrash {
                DrawerPrimary(ink: ink, compact: true, title: "新建便签", plus: true, action: model.create)
            }
            Button { model.controller?.collapse() } label: {
                Image(systemName: model.kind.collapseSymbol)
                    .font(.system(size: 16, weight: .medium)).foregroundStyle(ink.secondary)
                    .frame(width: 30, height: 31)
            }
            .buttonStyle(QuietButton())
            .accessibilityLabel("收起侧栏").help("收起侧栏")
        }
        .padding(.top, 14).padding(.leading, 19).padding(.trailing, 14).padding(.bottom, 11)
        .overlay {
            DrawerTitleDrag(controller: model.controller)
                .padding(.trailing, model.inTrash ? 50 : 93)
        }
    }

    private var search: some View {
        let shape = RoundedRectangle(cornerRadius: 9)
        let focus = ink.title.opacity(contrast == .increased ? 0.85 : 0.34)
        let fill = model.kind == .island ? Color.white.opacity(0.10) : Color.black.opacity(ink.dark ? 0.17 : 0.035)
        return HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(model.searchFocused ? ink.secondary : ink.muted)
            DrawerInput(model: model).frame(height: 19)
            if !model.query.isEmpty {
                Button { model.escape() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 13))
                        .foregroundStyle(ink.secondary).frame(width: 28, height: 28)
                }
                .buttonStyle(.plain).accessibilityLabel("清空搜索").help("清空搜索")
            }
        }
        .padding(.leading, 11).padding(.trailing, 4)
        .frame(height: 35)
        .background(fill, in: shape)
        .overlay {
            shape.strokeBorder(model.searchFocused ? focus : ink.edge, lineWidth: model.searchFocused ? 1 : 0.5)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .onTapGesture { if model.search?.currentEditor() == nil { model.controller?.focusSearch() } }
        .padding(.horizontal, 15).padding(.bottom, 8)
    }

    private var list: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(model.rows) { note in
                        DrawerRow(model: model, note: note, ink: ink)
                            .overlay(alignment: .bottom) {
                                if note.id != model.rows.last?.id {
                                    ink.edge.opacity(0.64).frame(height: 0.5)
                                        .padding(.leading, 54).padding(.trailing, 11)
                                        .allowsHitTesting(false)
                                }
                            }
                            .id(note.id)
                    }
                }
                .padding(.horizontal, 9).padding(.vertical, 4)
            }
            .onChange(of: model.selected) { _, id in
                if let id { scroll.scrollTo(id) }
            }
            .onChange(of: model.query) { _, _ in
                if let id = model.rows.first?.id { scroll.scrollTo(id, anchor: .top) }
            }
        }
    }

    private func placeholder(_ symbol: String, _ title: String, _ button: String?,
                             action: @escaping () -> Void) -> some View {
        VStack(spacing: 14) {
            if symbol == "square.and.pencil" {
                StackedPaper(ink: ink, compact: false).frame(width: 68, height: 68)
            } else if model.kind != .island || model.term.isEmpty {
                Image(systemName: symbol).font(.system(size: 27, weight: .regular))
                    .foregroundStyle(ink.title).frame(width: 60, height: 60)
                    .background(ink.title.opacity(0.07), in: Circle()).accessibilityHidden(true)
            }
            Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(ink.secondary)
            if let button {
                DrawerPrimary(ink: ink, compact: false, title: button, plus: !model.guarded, action: action)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 3) {
            if model.inTrash {
                footerButton("chevron.left", "便签") { model.showTrash(false) }
                Spacer()
                footerButton("trash", "清空废纸篓", danger: true, action: model.actions.emptyTrash)
                    .disabled(model.trashCount == 0).opacity(model.trashCount == 0 ? 0.45 : 1)
            } else {
                if !model.guarded {
                    footerButton("trash", "废纸篓") { model.showTrash(true) }
                    Button(action: model.actions.settings) {
                        Image(systemName: "gearshape").font(.system(size: 14, weight: .medium))
                            .foregroundStyle(ink.secondary).frame(width: 30, height: 30)
                            .overlay(alignment: .topTrailing) {
                                if model.updateAvailable {
                                    Circle().fill(.orange).frame(width: 7, height: 7)
                                        .padding(2).accessibilityHidden(true)
                                }
                            }
                    }
                    .buttonStyle(QuietButton())
                    .accessibilityLabel(model.updateAvailable ? "设置，有新版本可用" : "设置")
                    .help(model.updateAvailable ? "设置 · 有新版本可用" : "设置")
                }
                Spacer(minLength: 0)
                if model.hiddenCount > 0 {
                    footerButton("eye", "恢复 \(model.hiddenCount) 张", action: model.actions.restoreAll)
                } else {
                    footerButton("eye.slash", "全部暂藏", action: model.actions.hideAll)
                        .disabled(model.openCount == 0).opacity(model.openCount == 0 ? 0.45 : 1)
                }
            }
        }
        .padding(.horizontal, 12).frame(height: 50)
        .overlay(alignment: .top) {
            ink.edge.frame(height: 0.5).padding(.horizontal, 16)
        }
    }

    private func footerButton(_ symbol: String, _ text: String, danger: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 13))
                Text(text).font(.system(size: 12.5, weight: .medium))
            }
            .foregroundStyle(danger ? ink.red : ink.secondary)
            .padding(.horizontal, 8).frame(height: 31)
        }
        .buttonStyle(QuietButton())
    }
}

private struct QuietButton: ButtonStyle {
    @State private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .background {
                RoundedRectangle(cornerRadius: 8)
                    .fill(.primary.opacity(configuration.isPressed ? 0.13 : hovered ? 0.065 : 0))
                    .animation(.easeOut(duration: 0.12), value: hovered)
            }
            .onHover { hovered = $0 }
    }
}

/// The native overlay receives the first click on an inactive, nonactivating panel.
private struct DrawerPrimary: View {
    let ink: Ink
    let compact: Bool
    let title: String
    let plus: Bool
    let action: () -> Void
    @State private var over = false
    @State private var pressed = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Group {
            if compact {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(over || pressed ? ink.title : ink.secondary)
                    .frame(width: 30, height: 31)
                    .background {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(.primary.opacity(pressed ? 0.13 : over ? 0.065 : 0))
                    }
                    .frame(width: 34, height: 34)
            } else {
                HStack(spacing: 6) {
                    if plus { Image(systemName: "plus").font(.system(size: 12, weight: .semibold)) }
                    Text(title).font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(ink.paper)
                .padding(.horizontal, 16).frame(height: 34)
                .background(ink.title.opacity(pressed ? 0.72 : over ? 0.86 : 1), in: Capsule())
            }
        }
        .accessibilityHidden(true)
        .scaleEffect(pressed && !still ? (compact ? 0.93 : 0.975) : 1)
        .animation(.easeOut(duration: 0.11), value: over)
        .animation(.easeOut(duration: 0.07), value: pressed)
        .overlay {
            DrawerClick(label: title, over: $over, pressed: $pressed) { _ in action() }
        }
    }
}

private struct DrawerRow: View {
    @ObservedObject var model: DrawerModel
    let note: Note
    let ink: Ink
    @State private var hover = false
    @State private var overMenu = false
    @State private var rowPressed = false
    @State private var pressed = false
    private var selected: Bool { model.selected == note.id }
    private var highlighted: Bool { hover || overMenu }
    private var status: String {
        if note.isDraft { return "草稿" }
        switch note.status {
        case .open: return "已开"
        case .closed: return "已关"
        case .hidden: return "暂藏"
        case .trash: return "已删除"
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            if model.inTrash {
                contents
                Button { model.actions.restoreTrash(note.id) } label: {
                    Text("恢复").foregroundStyle(ink.title).font(.system(size: 13, weight: .medium))
                        .frame(width: 37, height: 30)
                }.buttonStyle(QuietButton())
                Button { model.actions.erase(note.id) } label: {
                    Image(systemName: "trash").foregroundStyle(ink.red).frame(width: 28, height: 28)
                }.buttonStyle(QuietButton()).accessibilityLabel("永久删除").help("永久删除")
            } else {
                contents.accessibilityHidden(true)
                Color.clear.frame(width: 32, height: 34)
            }
        }
        .padding(.leading, 11).padding(.trailing, 7).frame(height: 64)
        .background {
            RoundedRectangle(cornerRadius: 8)
                .fill(ink.title.opacity(rowPressed ? 0.16 : selected ? 0.11 : highlighted ? 0.06 : 0))
                .animation(.easeOut(duration: 0.12), value: highlighted)
        }
        .overlay {
            if !model.inTrash {
                DrawerDrag(note: note, status: status, model: model, over: $hover, pressed: $rowPressed)
            }
        }
        .overlay(alignment: .trailing) {
            if !model.inTrash { more.padding(.trailing, 7) }
        }
    }

    private var contents: some View {
        HStack(spacing: 12) {
            PaperGlyph(paper: note.paper, ink: ink, draft: note.isDraft).frame(width: 31, height: 33)
                .shadow(color: .black.opacity(ink.dark ? 0.24 : 0.12), radius: 1.2, y: 1)
            DrawerSummary(note: note, term: model.term, ink: ink, typography: model.typography)
                .equatable().frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, minHeight: 61, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var more: some View {
        ZStack {
            VStack(spacing: 3) {
                if note.isPinned {
                    Image(systemName: "pin.fill").font(.system(size: 12.5))
                        .foregroundStyle(ink.pin)
                        .rotationEffect(.degrees(26))
                }
                if !note.isPinned || note.status != .open || note.isDraft {
                    Text(status).font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(selected || (note.status == .open && !note.isDraft) ? ink.secondary : ink.muted)
                }
            }.opacity(highlighted ? 0 : 1)
            Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(ink.title).frame(width: 30, height: 30)
                .background(ink.title.opacity(pressed ? 0.18 : overMenu ? 0.095 : 0), in: RoundedRectangle(cornerRadius: 8))
                .opacity(highlighted ? 1 : 0)
        }
        .accessibilityHidden(true)
        .frame(width: 32, height: 34)
        .animation(.easeOut(duration: 0.12), value: highlighted)
        .overlay {
            DrawerClick(label: "便签选项", over: $overMenu, pressed: $pressed) { anchor in
                model.controller?.showMenu(note.id, at: anchor)
            }
        }
    }
}

/// Hovers, keyboard selection and pin changes never rescan note text. A committed
/// edit changes "modified" and a different query selects a different snippet.
private struct DrawerSummary: View, Equatable {
    let note: Note
    let term: String
    let ink: Ink
    let typography: NoteTypography

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.typography == rhs.typography && lhs.note.id == rhs.note.id && lhs.note.modified == rhs.note.modified &&
        lhs.note.paper == rhs.note.paper && lhs.note.isDraft == rhs.note.isDraft &&
        lhs.term == rhs.term && lhs.ink.dark == rhs.ink.dark
    }

    var body: some View {
        let lines = excerpts
        let progress = note.isDraft ? nil : note.checklistProgress
        VStack(alignment: .leading, spacing: 4) {
            highlight(lines.title).font(Font(typography.listFont))
                .foregroundStyle(note.isDraft ? ink.secondary : ink.title)
            if progress != nil || !lines.detail.isEmpty {
                HStack(spacing: 7) {
                    if let progress {
                        HStack(spacing: 4) {
                            Image(systemName: progress.completed == progress.total ? "checkmark.circle.fill" : "checklist")
                            Text(verbatim: "\(progress.completed)/\(progress.total)").monospacedDigit()
                        }
                        .font(.system(size: 11.5, weight: .medium, design: .rounded))
                        .foregroundStyle(ink.secondary)
                        .fixedSize()
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("共 \(progress.total) 项，已完成 \(progress.completed) 项")
                    }
                    if !lines.detail.isEmpty {
                        highlight(lines.detail).font(.system(size: 12.5)).foregroundStyle(ink.secondary)
                    }
                }
            }
        }.lineLimit(1)
    }

    private var excerpts: (title: String, detail: String) {
        if note.isDraft { return ("空白便签", "写入后自动保存") }
        let text = note.content.plainText as NSString
        func excerpt(startingAt start: Int) -> (String, Int) {
            guard start < text.length else { return ("", text.length) }
            let span = NSRange(location: start, length: text.length - start)
            var first = text.rangeOfCharacter(from: .whitespacesAndNewlines.inverted, options: [], range: span)
            while first.location != NSNotFound, Checklist.state(in: text, at: first.location) != nil,
                  first.location == text.lineRange(for: first).location {
                let next = first.location + 2
                let rest = NSRange(location: next, length: text.length - next)
                first = text.rangeOfCharacter(from: .whitespacesAndNewlines.inverted, options: [], range: rest)
            }
            guard first.location != NSNotFound else { return ("", text.length) }
            var match: NSRange?
            var line = text.lineRange(for: first)
            if !term.isEmpty {
                // Search inside the title, then the rest of the body in one pass.
                let hit = text.range(of: term, options: .caseInsensitive, range: start == 0 ? line : span)
                if hit.location != NSNotFound { match = hit; line = text.lineRange(for: hit) }
            }
            let end = NSMaxRange(line)
            var offset = line.location
            if let match, match.location > offset + 10 { offset = match.location - 4 }
            let clipped = text.rangeOfComposedCharacterSequences(for:
                NSRange(location: offset, length: min(100, end - offset)))
            let raw = text.substring(with: clipped)
            let display = offset == line.location ? unmarked(raw) : raw
            let result = display.trimmingCharacters(in: .whitespacesAndNewlines)
            return ((offset > line.location ? "…" : "") + result, end)
        }
        let (title, next) = excerpt(startingAt: 0)
        return (title.isEmpty ? "无标题便签" : title, excerpt(startingAt: next).0)
    }

    private func unmarked(_ string: String) -> String {
        guard string.hasPrefix(Checklist.pending) || string.hasPrefix(Checklist.checked) else { return string }
        return String(string.dropFirst(2))
    }

    private func highlight(_ snippet: String) -> Text {
        let visibleTerm = unmarked(term)
        guard !visibleTerm.isEmpty else { return Text(verbatim: snippet) }
        var result = AttributedString(snippet)
        var offset = result.startIndex
        while offset < result.endIndex, let range = result[offset...].range(of: visibleTerm, options: .caseInsensitive),
              range.upperBound > offset {
            result[range].foregroundColor = ink.title
            result[range].backgroundColor = ink.match
            offset = range.upperBound
        }
        return Text(result)
    }
}

/// Echo each sheet’s ink and folded corner in the list.
private struct PaperGlyph: View {
    let paper: Paper
    let ink: Ink
    var draft = false
    var logo = false

    var body: some View {
        let mark = logo ? ink.title : Color(nsColor: paper.accent(dark: ink.dark))
        let sheet = logo ? ink.paper : Color(nsColor: paper.color(dark: ink.dark))
        Canvas { canvas, size in
            canvas.scaleBy(x: size.width / 34, y: size.height / 36)
            var face = Path()
            face.move(to: .init(x: 6, y: 0.5))
            face.addLine(to: .init(x: 28, y: 0.5))
            face.addQuadCurve(to: .init(x: 33.5, y: 6), control: .init(x: 33.5, y: 0.5))
            face.addLine(to: .init(x: 33.5, y: 23.8))
            face.addQuadCurve(to: .init(x: 32, y: 27), control: .init(x: 33.5, y: 25.5))
            face.addLine(to: .init(x: 25, y: 34))
            face.addQuadCurve(to: .init(x: 21.8, y: 35.5), control: .init(x: 23.5, y: 35.5))
            face.addLine(to: .init(x: 6, y: 35.5))
            face.addQuadCurve(to: .init(x: 0.5, y: 30), control: .init(x: 0.5, y: 35.5))
            face.addLine(to: .init(x: 0.5, y: 6))
            face.addQuadCurve(to: .init(x: 6, y: 0.5), control: .init(x: 0.5, y: 0.5))
            face.closeSubpath()
            canvas.fill(face, with: .color(sheet))
            canvas.fill(face, with: .color(mark.opacity(logo ? 0.08 : ink.dark ? 0.14 : 0.04)))
            canvas.stroke(face, with: .color(mark.opacity(logo ? 0.85 : ink.dark ? 0.44 : 0.30)),
                          lineWidth: logo ? 1.8 : 0.8)
            var corner = Path()
            corner.move(to: .init(x: 21.8, y: 35.5))
            corner.addQuadCurve(to: .init(x: 24, y: 33), control: .init(x: 24, y: 35.5))
            corner.addLine(to: .init(x: 24, y: 30))
            corner.addQuadCurve(to: .init(x: 28, y: 26), control: .init(x: 24, y: 26))
            corner.addLine(to: .init(x: 31, y: 26))
            corner.addQuadCurve(to: .init(x: 33.5, y: 23.8), control: .init(x: 33.5, y: 26))
            corner.addQuadCurve(to: .init(x: 32, y: 27), control: .init(x: 33.5, y: 25.5))
            corner.addLine(to: .init(x: 25, y: 34))
            corner.addQuadCurve(to: .init(x: 21.8, y: 35.5), control: .init(x: 23.5, y: 35.5))
            if logo {
                canvas.fill(corner, with: .color(mark.opacity(0.8)))
            } else {
                canvas.drawLayer { fold in
                    fold.addFilter(.shadow(color: .black.opacity(0.22), radius: 1, x: -0.6, y: -0.5))
                    fold.fill(corner, with: .linearGradient(
                        Gradient(colors: [ink.dark ? mark.opacity(0.8) : .white, mark.opacity(0.36)]),
                        startPoint: CGPoint(x: 25, y: 27), endPoint: CGPoint(x: 30, y: 32)))
                }
            }
            if !draft {
                let line = mark.opacity(logo ? 1 : ink.dark ? 0.94 : 0.8)
                let widths: [CGFloat] = logo ? [19, 12] : [16, 20, 11]
                for (i, width) in widths.enumerated() {
                    let rect = CGRect(x: 7, y: (logo ? 10.5 : 9) + 6 * CGFloat(i),
                                      width: width, height: logo ? 2.8 : (i == 0 ? 2.1 : 1.3))
                    canvas.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(line))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct StackedPaper: View {
    let ink: Ink
    let compact: Bool
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: compact ? 4 : 10)
                .strokeBorder(ink.title.opacity(0.5), lineWidth: compact ? 1 : 2.5)
                .rotationEffect(.degrees(-13))
                .offset(x: compact ? -2 : -6, y: compact ? -2 : -5)
            PaperGlyph(paper: .malt, ink: ink, logo: true)
                .offset(x: compact ? 1.5 : 5, y: compact ? 1 : 3)
        }
        .padding(compact ? 2.5 : 6).accessibilityHidden(true)
    }
}

/// Use the same stable AppKit anchor for hover, mouse and keyboard actions.
/// All visible controls are drawn by SwiftUI and share the full button hit area.
private struct DrawerClick: NSViewRepresentable {
    let label: String
    @Binding var over: Bool
    @Binding var pressed: Bool
    let action: (NSView) -> Void

    func makeNSView(context: Context) -> HitButton {
        let button = HitButton()
        button.isBordered = false
        button.title = ""
        button.target = button
        button.action = #selector(HitButton.invoke)
        button.setAccessibilityElement(true)
        button.setAccessibilityRole(.button)
        return button
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: HitButton, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 30, height: 30))
    }

    func updateNSView(_ button: HitButton, context: Context) {
        button.command = action
        button.track = { over = $0 }
        button.press = { pressed = $0 }
        button.toolTip = label
        button.setAccessibilityLabel(label)
    }

    final class HitButton: NSButton {
        var command: ((NSView) -> Void)?
        var track: ((Bool) -> Void)?
        var press: ((Bool) -> Void)?
        private var area: NSTrackingArea?

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let area { removeTrackingArea(area) }
            let tracking = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, .activeAlways], owner: self)
            addTrackingArea(tracking)
            area = tracking
        }
        override func resetCursorRects() {
            super.resetCursorRects()
            if isEnabled { addCursorRect(bounds, cursor: .pointingHand) }
        }
        override func mouseEntered(with event: NSEvent) { track?(true) }
        override func mouseExited(with event: NSEvent) { track?(false) }
        override func mouseDown(with event: NSEvent) {
            press?(true)
            defer { press?(false) }
            super.mouseDown(with: event)
        }
        @objc func invoke() { command?(self) }
        override func accessibilityPerformPress() -> Bool {
            guard isEnabled else { return false }
            invoke()
            return true
        }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
}

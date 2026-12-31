import AppKit

/// Each sheet has its own window and first responder. Opening a sheet over
/// another application must not bring all the other sheets forward.
@MainActor
final class NoteWindow: NSPanel, NSWindowDelegate {
    static let topMargin: CGFloat = 14
    private static let toolbarHeight: CGFloat = 46
    private var note: Note
    private let actions: NoteActions
    private let paperView: PaperView
    private let header = NoteHeader()
    private let closeButton = PaperButton()
    private let foldButton = PaperButton()
    private let pinButton = PaperButton()
    private let moreButton = PaperButton()
    private let ball = PaperBall()
    private let editor: NoteEditor
    private let scroll = NoteScrollView()
    private let status = NSTextField(labelWithString: "")
    private let stamp = NSImageView()
    private let checklist = PaperButton()
    private var taskCount = 0
    private var doneCount = 0
    private let grip = NoteGrip()
    private let retry = PaperButton()
    private let copyAll = PaperButton()
    private let saveAs = PaperButton()
    private var failed = false
    private var minuteTimer: Timer?
    private var dragOrigin: NSRect?
    private var previousOffset: NSPoint?
    private var previousSelection: NSRange?
    private var dark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
    private var colors: MinoColors { MinoColors(dark: dark) }
    private var accent: NSColor { note.paper.accent(dark: dark) }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var isComposing: Bool { editor.hasMarkedText() }

    init(note: Note, typography: NoteTypography = NoteTypography(), actions: NoteActions) {
        self.note = note
        paperView = PaperView(id: note.id)
        self.actions = actions
        self.editor = NoteEditor(content: note.content, typography: typography, changed: actions.changed)
        super.init(contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
                   styleMask: [.borderless, .nonactivatingPanel, .resizable],
                   backing: .buffered, defer: false)
        identifier = .init("note-" + note.id.uuidString)
        isReleasedWhenClosed = false
        isRestorable = false
        isFloatingPanel = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        animationBehavior = .none
        tabbingMode = .disallowed
        collectionBehavior = [.managed, .fullScreenAuxiliary, .canJoinAllApplications]
        acceptsMouseMovedEvents = true
        isMovableByWindowBackground = false
        delegate = self

        paperView.wantsLayer = true
        paperView.layerContentsRedrawPolicy = .duringViewResize
        contentView = paperView
        paperView.onLayout = { [weak self] in self?.arrange() }
        paperView.appearanceChanged = { [weak self] in self?.paint() }
        header.doubleClick = actions.toggleFold
        header.dragStart = { [weak self] event in self?.startDrag(event) }
        header.onReveal = { [weak self] in self?.layoutWritingArea() }
        grip.resized = actions.moved
        ball.open = actions.toggleFold
        ball.moved = actions.moved
        status.font = .systemFont(ofSize: 11.5)
        status.lineBreakMode = .byTruncatingTail
        status.maximumNumberOfLines = 1
        stamp.setAccessibilityElement(false)

        scroll.wantsLayer = true
        scroll.verticalScroller = NoteScroller()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.automaticallyAdjustsContentInsets = false
        scroll.frame = Self.editorFrame(in: paperView.bounds, top: Self.topMargin, failed: false)
        scroll.documentView = editor
        editor.minSize = NSSize(width: 0, height: scroll.contentSize.height)
        initialFirstResponder = note.isFolded ? ball : editor

        for view in [scroll, status, stamp, checklist, retry, copyAll, saveAs, grip, header, ball] as [NSView] {
            paperView.addSubview(view)
        }
        for button in [closeButton, foldButton, pinButton, moreButton] {
            header.tools.addSubview(button)
        }
        closeButton.onClick = { _ in actions.close() }
        foldButton.onClick = { _ in actions.toggleFold() }
        pinButton.onClick = { _ in actions.togglePin() }
        moreButton.onClick = { [weak self] button in
            self?.header.trackMenu { actions.more(button) }
        }
        checklist.identifier = .init("Mino.Checklist")
        checklist.onClick = { [weak self] _ in
            guard let self, !self.isComposing else { return }
            self.makeFirstResponder(self.editor)
            self.editor.toggleChecklist()
        }
        editor.onChecklistChange = { [weak self] done, total in self?.updateChecklist(done, total) }
        let progress = note.checklistProgress
        updateChecklist(progress?.completed ?? 0, progress?.total ?? 0)
        retry.onClick = { _ in actions.retry() }
        saveAs.onClick = { _ in actions.saveAs() }
        copyAll.onClick = { [weak self] _ in
            guard let self, NotePasteboard.write(self.editor.attributedString(), to: .general) else { return }
            self.copyAll.caption = "已复制"
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in
                self?.copyAll.caption = "复制"
            }
        }
        retry.caption = "重试"
        copyAll.caption = "复制"
        saveAs.caption = "另存为"
        apply(note, failed: false)
        paint()
        arrange()
        minuteTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                if self.isVisible { self.updateDate() }
            }
        }
        minuteTimer?.tolerance = 5
    }

    deinit { minuteTimer?.invalidate() }

    func setTypography(_ typography: NoteTypography) {
        editor.setTypography(typography)
        paperView.needsLayout = true
    }

    func apply(_ note: Note, failed: Bool) {
        let wasFolded = self.note.isFolded
        let repaint = self.note.paper != note.paper || self.note.isPinned != note.isPinned ||
            wasFolded != note.isFolded || self.failed != failed
        if !wasFolded && note.isFolded {
            previousOffset = scroll.contentView.bounds.origin
            previousSelection = editor.selectedRange()
            makeFirstResponder(nil)
        }
        self.note = note
        self.failed = failed
        let nextLevel: NSWindow.Level = note.isPinned ? .floating : .normal
        if level != nextLevel { level = nextLevel }
        let nextMin = note.isFolded ? Note.ballSize : NSSize(width: 240, height: 160)
        let nextMax = note.isFolded ? Note.ballSize : NSSize(width: 100_000, height: 100_000)
        if minSize != nextMin || maxSize != nextMax {
            if note.isFolded { minSize = nextMin; maxSize = nextMax }
            else { maxSize = nextMax; minSize = nextMin }
        }
        title = String(note.title.prefix(128))
        ball.setAccessibilityLabel((failed ? "未保存，" : "") + "展开便签，" + title)
        ball.isHidden = !note.isFolded
        header.isHidden = note.isFolded
        if note.isFolded && !wasFolded {
            header.reset()
            makeFirstResponder(ball)
        }
        scroll.isHidden = note.isFolded
        status.isHidden = note.isFolded
        stamp.isHidden = note.isFolded || failed
        grip.isHidden = note.isFolded
        checklist.isHidden = note.isFolded || failed
        for button in [retry, copyAll, saveAs] { button.isHidden = !failed || note.isFolded }
        updateDate()
        if repaint {
            paint()
            paperView.needsLayout = true
            if wasFolded != note.isFolded { invalidateShadow() }
        }
        if wasFolded && !note.isFolded {
            DispatchQueue.main.async { [weak self] in self?.restoreInsertionPoint() }
        }
    }

    func prepareToLeave() -> Bool {
        guard !isComposing else { return false }
        editor.commitText()
        editor.finishChecklistInput()
        return true
    }

    func focusEditor() {
        guard !note.isFolded else { return }
        makeFirstResponder(editor)
        restoreInsertionPoint()
        editor.skipMarker()
    }

    private func restoreInsertionPoint() {
        guard !note.isFolded, let selection = previousSelection, let offset = previousOffset else { return }
        previousSelection = nil
        previousOffset = nil
        paperView.layoutSubtreeIfNeeded()
        if NSMaxRange(selection) <= editor.string.utf16.count { editor.setSelectedRange(selection) }
        scroll.contentView.scroll(to: offset)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private static func editorFrame(in bounds: NSRect, top: CGFloat, failed: Bool) -> NSRect {
        // The overlay scroller needs to stay inside the torn paper edge.
        NSRect(x: 3, y: top, width: bounds.width - 6,
               height: max(1, bounds.height - top - (failed ? 34 : 39)))
    }

    private func layoutWritingArea() {
        guard !note.isFolded else { return }
        let width = paperView.bounds.width
        // The hover toolbar must not change the size of the prints underneath.
        editor.photoHeightLimit = max(100, Self.editorFrame(in: paperView.bounds, top: Self.topMargin, failed: false).height - 5)
        // Grow the tracking area immediately so the pointer can travel to
        // the buttons. At rest the whole first line belongs to the editor.
        let hitHeight = header.showingTools ? Self.toolbarHeight : Self.topMargin
        header.frame = NSRect(x: 0, y: 0, width: width, height: hitHeight)
        let top = Self.topMargin + header.reveal * (Self.toolbarHeight - Self.topMargin)
        let frame = Self.editorFrame(in: paperView.bounds, top: top.rounded(), failed: failed)
        guard scroll.frame != frame || editor.frame.width != scroll.contentSize.width ||
              editor.frame.height < frame.height else { return }
        let wasShort = editor.frame.height <= editor.minSize.height
        scroll.frame = frame
        editor.minSize = NSSize(width: 0, height: scroll.contentSize.height)
        if editor.frame.width != scroll.contentSize.width || editor.frame.height < editor.minSize.height {
            editor.setFrameSize(NSSize(width: scroll.contentSize.width, height: max(editor.frame.height, editor.minSize.height)))
        } else if wasShort && editor.frame.height > editor.minSize.height {
            // Discard the previous minimum height without clipping wrapped lines.
            editor.sizeToFit()
        }
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func arrange() {
        if note.isFolded {
            ball.frame = paperView.bounds
            return
        }
        let w = paperView.bounds.width
        let h = paperView.bounds.height
        layoutWritingArea()
        let top = Self.toolbarHeight
        let y = (top - 28) / 2
        header.tools.frame = NSRect(x: 0, y: 0, width: w, height: top)
        closeButton.frame = NSRect(x: 12, y: y, width: 28, height: 28)
        foldButton.frame = NSRect(x: 42, y: y, width: 28, height: 28)
        pinButton.frame = NSRect(x: w - 70, y: y, width: 28, height: 28)
        moreButton.frame = NSRect(x: w - 40, y: y, width: 28, height: 28)
        stamp.frame = NSRect(x: 21, y: h - 28, width: 13, height: 13)
        let buttonWidth = min(w - 130, checklist.captionWidth + 37)
        checklist.frame = NSRect(x: w - 33 - buttonWidth, y: h - 36, width: buttonWidth, height: 29)
        status.frame = NSRect(x: failed ? 12 : 37, y: h - (failed ? 25 : 30),
                              width: failed ? 48 : max(1, checklist.frame.minX - 42), height: 18)
        retry.frame = NSRect(x: w - 172, y: h - 31, width: 38, height: 28)
        copyAll.frame = NSRect(x: w - 134, y: h - 31, width: 49, height: 28)
        saveAs.frame = NSRect(x: w - 85, y: h - 31, width: 52, height: 28)
        grip.frame = NSRect(x: w - 32, y: h - 32, width: 32, height: 32)
    }

    private func updateChecklist(_ done: Int, _ total: Int) {
        taskCount = total
        doneCount = done
        checklist.caption = total == 0 ? "待办" : "待办  \(done)/\(total)"
        checklist.configure(total > 0 && total == done ? "checkmark.circle.fill" : "checklist",
                            points: 13, label: "切换待办列表", ink: colors.secondary, hoverInk: accent)
        checklist.toolTip = "当前行或选中行切换待办列表  ⌘⇧L\n完成或取消完成  ⌘回车"
        checklist.setAccessibilityValue(total == 0 ? "无待办" : "已完成 \(done) 项，共 \(total) 项")
        paperView.needsLayout = true
    }

    private func paint() {
        let ink = colors.title
        let toolInk = ink.withAlphaComponent(dark ? 0.70 : 0.76)
        let warning = colors.warning
        paperView.configure(paper: note.paper, dark: dark, folded: note.isFolded)
        if note.isFolded { ball.configure(note.paper.color(dark: dark)) }
        header.tools.handle = ink.withAlphaComponent(0.21)
        editor.tint(colors: colors, accent: accent)
        status.textColor = failed ? warning : colors.secondary
        stamp.contentTintColor = colors.secondary
        updateChecklist(doneCount, taskCount)
        grip.color = ink.withAlphaComponent(0.45)
        closeButton.configure("xmark", points: 12, label: "关闭便签  ⌘W", ink: toolInk, hoverInk: warning)
        foldButton.configure("minus", points: 13, label: "揉成纸团", ink: toolInk, hoverInk: accent)
        pinButton.configure(note.isPinned ? "pin.fill" : "pin", points: 14,
                            label: note.isPinned ? "取消置顶" : "置顶", ink: note.isPinned ? colors.pin : toolInk,
                            hoverInk: colors.pin, pin: note.isPinned)
        pinButton.setAccessibilityValue(note.isPinned ? "已置顶" : "未置顶")
        moreButton.configure("ellipsis", points: 14, label: "更多选项", ink: toolInk, hoverInk: accent)
        for button in [retry, copyAll, saveAs] {
            button.configure(nil, points: 12, label: button.caption, ink: ink)
        }
    }

    private static let dateFormat: DateFormatter = {
        let value = DateFormatter()
        value.locale = Locale(identifier: "zh_CN")
        value.dateFormat = "M月d日  EEEE"
        return value
    }()

    private func updateDate() {
        if failed {
            status.stringValue = "未保存"
            return
        }
        let symbol = note.isDraft ? "calendar" : "clock"
        if stamp.identifier?.rawValue != symbol {
            stamp.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 11, weight: .regular))
            stamp.identifier = .init(symbol)
        }
        let minutes = Int(-note.modified.timeIntervalSinceNow / 60)
        if note.isDraft { status.stringValue = Self.dateFormat.string(from: Date()) }
        else if minutes < 1 { status.stringValue = "刚刚编辑" }
        else if minutes < 60 { status.stringValue = "\(minutes) 分钟前编辑" }
        else if minutes < 1440 { status.stringValue = "\(minutes / 60) 小时前编辑" }
        else { status.stringValue = Self.dateFormat.string(from: note.modified) + "编辑" }
    }

    private func startDrag(_ event: NSEvent) {
        dragOrigin = frame
        performDrag(with: event)
        finishDragAfterRelease()
    }

    // performDrag returns before the window server has finished moving the
    // window. Only record a placement when the user has actually released it.
    private func finishDragAfterRelease() {
        guard let origin = dragOrigin else { return }
        if NSEvent.pressedMouseButtons & 1 != 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in self?.finishDragAfterRelease() }
        } else {
            dragOrigin = nil
            header.syncPointer()
            if frame != origin { actions.moved() }
        }
    }

    @discardableResult
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let accepted = super.makeFirstResponder(responder)
        header.hasKeyboardFocus = (firstResponder as? NSView)?.isDescendant(of: header.tools) == true
        return accepted
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        if !note.isFolded { header.syncPointer() }
    }
    func windowDidEndLiveResize(_ notification: Notification) {
        invalidateShadow()
        actions.moved()
    }
    func windowDidBecomeKey(_ notification: Notification) { actions.focused() }
    func windowDidResignKey(_ notification: Notification) { editor.finishChecklistInput() }
    func windowShouldClose(_ sender: NSWindow) -> Bool { actions.close(); return false }
    override func performClose(_ sender: Any?) { actions.close() }
    override func cancelOperation(_ sender: Any?) {}

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
        let key = event.charactersIgnoringModifiers?.lowercased()
        if flags == [.command, .shift] && key == "p" { actions.togglePin(); return true }
        if flags == .command && key == "w" { actions.close(); return true }
        if !note.isFolded && !editor.hasMarkedText() {
            if flags == [.command, .shift] && key == "l" {
                makeFirstResponder(editor)
                editor.toggleChecklist()
                return true
            }
            if flags == .command && (event.keyCode == 36 || event.keyCode == 76) {
                editor.toggleCompletion()
                return true
            }
        }
        if firstResponder === editor {
            if flags == [.command, .shift] && key == "z" { editor.undoManager?.redo(); return true }
            if flags == .command {
                switch key {
                case "a": editor.selectAll(nil)
                case "x": editor.cut(nil)
                case "c": editor.copy(nil)
                case "v": editor.paste(nil)
                case "z": editor.undoManager?.undo()
                default: return super.performKeyEquivalent(with: event)
                }
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Keep AppKit's hit target, dragging, hover expansion and overlay fade.
/// Only the ink is narrower, including when macOS always shows scroll bars.
@MainActor
private final class NoteScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}

    override func drawKnob() {
        let knob = rect(for: .knob)
        guard !knob.isEmpty else { return }
        let width = min(4, knob.width / 2)
        let bar = knob.insetBy(dx: (knob.width - width) / 2, dy: 0)
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        NSColor.labelColor.withAlphaComponent(contrast ? 0.68 : 0.34).setFill()
        NSBezierPath(roundedRect: bar, xRadius: width / 2, yRadius: width / 2).fill()
    }
}

/// Feather a clipped line only when there is more content beyond that edge.
/// The first and last lines remain fully opaque at the ends of the document.
@MainActor
private final class NoteScrollView: NSScrollView {
    private let edgeMask = CAGradientLayer()
    private var previousEdges: (Bool, Bool)?

    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        guard let layer, let documentView, layer.bounds.height > 0 else { return }
        let visible = documentView.visibleRect
        let before = visible.minY > 9
        let after = visible.maxY < documentView.bounds.maxY - 9
        guard (before || after) && !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast else {
            if layer.mask != nil { layer.mask = nil; previousEdges = nil }
            return
        }
        if let previousEdges, previousEdges == (before, after), edgeMask.frame == layer.bounds { return }
        previousEdges = (before, after)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        edgeMask.frame = layer.bounds
        let solid = NSColor.black.cgColor
        let clear = NSColor.clear.cgColor
        let depth = min(0.15, 9 / layer.bounds.height)
        edgeMask.startPoint = CGPoint(x: 0.5, y: isFlipped ? 0 : 1)
        edgeMask.endPoint = CGPoint(x: 0.5, y: isFlipped ? 1 : 0)
        edgeMask.colors = [before ? clear : solid, solid, solid, after ? clear : solid]
        edgeMask.locations = [0, NSNumber(value: depth), NSNumber(value: 1 - depth), 1]
        layer.mask = edgeMask
    }
}

@MainActor
private final class PaperView: NSView {
    var onLayout: (() -> Void)?
    var appearanceChanged: (() -> Void)?
    private var style: Paper = .malt
    private var paper: NSColor { style.color(dark: dark) }
    private var dark = false
    private var folded = false
    private let outline: PaperOutline

    init(id: UUID) {
        outline = PaperOutline(id: id)
        super.init(frame: .zero)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func layout() { super.layout(); onLayout?() }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        appearanceChanged?()
    }

    func configure(paper: Paper, dark: Bool, folded: Bool) {
        guard style != paper || self.dark != dark || self.folded != folded else { return }
        style = paper
        self.dark = dark
        self.folded = folded
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let cg = NSGraphicsContext.current?.cgContext, bounds.width > 32, bounds.height > 32 else { return }
        // Draw into the actual window alpha. Both WindowServer's shadow and
        // the texture captured for the unfolding animation follow this edge.
        cg.clear(dirtyRect)
        guard !folded else { return }
        let face = outline.face(in: bounds)
        let path = outline.path(in: face)
        cg.saveGState()
        defer { cg.restoreGState() }

        // A sliver of the compressed edge shows on the unlit sides.
        cg.saveGState()
        cg.translateBy(x: 0.5, y: 1.45)
        let side = paper.blended(withFraction: dark ? 0.35 : 0.13, of: .black) ?? paper
        cg.setFillColor(side.cgColor)
        cg.addPath(path)
        cg.fillPath()
        cg.restoreGState()

        cg.addPath(path)
        cg.clip()
        cg.setFillColor(paper.cgColor)
        cg.fill(bounds)
        PaperTexture.draw(in: cg, bounds: bounds, dark: dark, sheetOrigin: outline.origin)
        if dirtyRect.maxY >= face.maxY - 5 {
            let rim = outline.rim(in: face)
            cg.setFillColor(gray: 1, alpha: dark ? 0.045 : 0.33)
            cg.setStrokeColor(gray: 0, alpha: dark ? 0.22 : 0.09)
            cg.setLineWidth(0.65)
            cg.addPath(rim)
            cg.drawPath(using: .fillStroke)
        }
        cg.setLineJoin(.round)
        cg.setLineWidth(1.35)
        cg.setStrokeColor(gray: 1, alpha: dark ? 0.065 : 0.40)
        cg.addPath(path)
        cg.strokePath()
        drawCorner(in: cg, at: CGPoint(x: face.maxX, y: face.maxY))
    }

    private func drawCorner(in cg: CGContext, at corner: CGPoint) {
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.translateBy(x: corner.x, y: corner.y)
        let flap = CGMutablePath()
        flap.move(to: CGPoint(x: -27, y: 0))
        flap.addQuadCurve(to: CGPoint(x: -22, y: -5), control: CGPoint(x: -22, y: 0))
        flap.addLine(to: CGPoint(x: -21.5, y: -19))
        flap.addQuadCurve(to: CGPoint(x: -18.5, y: -22), control: CGPoint(x: -21.5, y: -22.5))
        flap.addLine(to: CGPoint(x: -5, y: -21.5))
        flap.addQuadCurve(to: CGPoint(x: 0, y: -27), control: CGPoint(x: 0, y: -21.5))
        flap.addLine(to: .zero)
        flap.closeSubpath()
        cg.saveGState()
        cg.setShadow(offset: CGSize(width: -1.15, height: 0.8), blur: 4,
                     color: NSColor.black.withAlphaComponent(dark ? 0.44 : 0.22).cgColor)
        cg.addPath(flap)
        cg.setFillColor(paper.cgColor)
        cg.fillPath()
        cg.restoreGState()
        cg.addPath(flap)
        cg.clip()
        let highlight = paper.blended(withFraction: dark ? 0.17 : 0.72, of: .white) ?? paper
        let shade = paper.blended(withFraction: dark ? 0.03 : 0.19, of: .black) ?? paper
        NSGradient(colors: [highlight, paper, shade])?
            .draw(from: CGPoint(x: -21, y: -21), to: CGPoint(x: -11, y: -11),
                  options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation])
        PaperTexture.draw(in: cg, bounds: CGRect(x: -27, y: -27, width: 27, height: 27), dark: dark)
    }
}

@MainActor
private final class NoteTools: NSView {
    var handle: NSColor? { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        guard let handle else { return }
        let rect = NSRect(x: bounds.midX - 15, y: bounds.midY - 1.5, width: 30, height: 3)
        handle.setFill()
        NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5).fill()
    }
}

/// Keep the drag surface independent of the fading tools.
@MainActor
private final class NoteHeader: NSView {
    let tools = NoteTools()
    var doubleClick: (() -> Void)?
    var dragStart: ((NSEvent) -> Void)?
    var onReveal: (() -> Void)?
    private(set) var reveal: CGFloat = 0
    private(set) var showingTools = false
    private var pendingHover: DispatchWorkItem?
    private var displayLink: CADisplayLink?
    private var progress: CGFloat = 0
    private var lastTick: CFTimeInterval = 0
    var hasKeyboardFocus = false { didSet { if oldValue != hasKeyboardFocus { refresh() } } }
    private var hovered = false
    private var menuOpen = false

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame: NSRect) {
        super.init(frame: frame)
        identifier = .init("Mino.NoteHeader")
        clipsToBounds = false
        tools.wantsLayer = true
        tools.layerContentsRedrawPolicy = .duringViewResize
        tools.alphaValue = 0
        addSubview(tools)
        addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited], owner: self))
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func mouseEntered(with event: NSEvent) {
        guard !isHidden else { return }
        pendingHover?.cancel()
        // Crossing the top edge on the way to the first line should never
        // push that line away from the pointer.
        let job = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.hovered = true
            self.refresh()
        }
        pendingHover = job
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09, execute: job)
    }

    override func mouseExited(with event: NSEvent) {
        pendingHover?.cancel()
        hovered = false
        refresh()
    }

    // A menu tracks the pointer in its own event loop. The mouse can leave
    // while it is open, or be stationary as the window appears underneath it.
    func trackMenu(_ show: () -> Void) {
        menuOpen = true
        refresh()
        show()
        menuOpen = false
        syncPointer()
    }

    func syncPointer() {
        pendingHover?.cancel()
        guard !isHidden else { return }
        if let window, window.isVisible {
            hovered = bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
        } else {
            hovered = false
        }
        refresh()
    }

    func reset() {
        pendingHover?.cancel()
        hovered = false
        showingTools = false
        updateProgress(0)
    }

    private func refresh() {
        let visible = hovered || hasKeyboardFocus || menuOpen
        guard visible != showingTools else { return }
        showingTools = visible
        guard let window, window.isVisible, let screen = window.screen,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            updateProgress(visible ? 1 : 0)
            return
        }
        onReveal?()
        guard displayLink == nil else { return }
        lastTick = CACurrentMediaTime()
        let link = screen.displayLink(target: self, selector: #selector(advance(_:)))
        displayLink = link
        link.add(to: .main, forMode: .common)
    }

    @objc private func advance(_ link: CADisplayLink) {
        let delta = max(0, link.targetTimestamp - lastTick)
        lastTick = link.targetTimestamp
        updateProgress(progress + delta / (showingTools ? 0.15 : -0.17))
    }

    private func updateProgress(_ value: CGFloat) {
        progress = min(1, max(0, value))
        if progress == (showingTools ? 1 : 0) {
            displayLink?.invalidate()
            displayLink = nil
        }
        reveal = progress * progress * (3 - 2 * progress)
        // Let the first line move clear before the icons become legible.
        tools.alphaValue = reveal * reveal
        onReveal?()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point), let hit = super.hitTest(point) else { return nil }
        return hit is PaperButton && showingTools ? hit : self
    }
    override func mouseDown(with event: NSEvent) {
        pendingHover?.cancel()
        if event.clickCount == 2 { doubleClick?() }
        else { dragStart?(event) }
    }
}

@MainActor
private final class PaperButton: NSButton {
    var onClick: ((NSView) -> Void)?
    var caption = "" { didSet { needsDisplay = true } }
    private var symbol: NSImage?
    private var ink: NSColor = .labelColor
    private var hoverInk: NSColor = .labelColor
    private var pin: Bool?
    private var captionFont: NSFont { .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium) }
    var captionWidth: CGFloat { ceil((caption as NSString).size(withAttributes: [.font: captionFont]).width) }
    private var allowsMotion: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private var hover = false {
        didSet {
            guard oldValue != hover else { return }
            if allowsMotion && window?.isVisible == true {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.11
                layer?.add(fade, forKey: "hover")
            }
            needsDisplay = true
        }
    }
    private var tracking: NSTrackingArea?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        isBordered = false
        title = ""
        // The native cell has no title. Expose the named control itself even
        // when the header is resting at zero opacity.
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        focusRingType = .exterior
        target = self
        action = #selector(forwardClick)
        (cell as? NSButtonCell)?.highlightsBy = .changeBackgroundCellMask
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, !isHiddenOrHasHiddenAncestor else { return false }
        performClick(nil)
        return true
    }

    func configure(_ icon: String?, points: CGFloat, label: String, ink: NSColor,
                   hoverInk: NSColor? = nil, pin: Bool? = nil) {
        let changedPin = self.pin != nil && self.pin != pin
        self.ink = ink
        self.hoverInk = hoverInk ?? ink
        self.pin = pin
        self.toolTip = label
        setAccessibilityLabel(label)
        symbol = icon.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }?
            .withSymbolConfiguration(.init(pointSize: points, weight: .medium))
        if changedPin && allowsMotion && window?.isVisible == true { animatePin() }
        needsDisplay = true
    }

    private func animatePin() {
        guard let layer else { return }
        let x = bounds.width * (0.5 - layer.anchorPoint.x)
        let y = bounds.height * (0.5 - layer.anchorPoint.y)
        let pulse = CAKeyframeAnimation(keyPath: "transform")
        pulse.values = [0.86, 1.06, 1.0].map { (scale: CGFloat) in
            let origin = CATransform3DMakeTranslation(x, y, 0)
            let scaled = CATransform3DScale(origin, scale, scale, 1)
            return NSValue(caTransform3D: CATransform3DTranslate(scaled, -x, -y, 0))
        }
        pulse.timingFunctions = [.init(name: .easeOut), .init(name: .easeInEaseOut)]
        pulse.duration = 0.21
        layer.add(pulse, forKey: "pin")
    }

    @objc private func forwardClick() {
        onClick?(self)
        if let window {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            hover = bounds.contains(point)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    private var tile: NSBezierPath {
        if symbol != nil && !caption.isEmpty {
            return NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 2), xRadius: 12.5, yRadius: 12.5)
        }
        return NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 7, yRadius: 7)
    }
    override func resetCursorRects() {
        super.resetCursorRects()
        if isEnabled { addCursorRect(bounds, cursor: .pointingHand) }
    }

    override func drawFocusRingMask() { tile.fill() }

    override func draw(_ dirtyRect: NSRect) {
        let color = hover || isHighlighted ? hoverInk : ink
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if isHighlighted && allowsMotion, let cg = NSGraphicsContext.current?.cgContext {
            cg.translateBy(x: bounds.midX, y: bounds.midY)
            cg.scaleBy(x: 0.94, y: 0.94)
            cg.translateBy(x: -bounds.midX, y: -bounds.midY)
        }
        let tile = self.tile
        if hover || isHighlighted {
            color.withAlphaComponent(isHighlighted ? 0.16 : 0.09).setFill()
            tile.fill()
        }
        if let symbol {
            if let pin, let cg = NSGraphicsContext.current?.cgContext {
                cg.translateBy(x: bounds.midX, y: bounds.midY)
                cg.rotate(by: (pin ? 26 : 34) * .pi / 180 * (isFlipped ? 1 : -1))
                cg.translateBy(x: -bounds.midX, y: -bounds.midY)
            }
            let config = NSImage.SymbolConfiguration(paletteColors: [color])
            let glyph = symbol.withSymbolConfiguration(config) ?? symbol
            let left = caption.isEmpty ? bounds.midX - glyph.size.width / 2 : 9
            let rect = NSRect(x: left, y: bounds.midY - glyph.size.height / 2,
                              width: glyph.size.width, height: glyph.size.height)
            if !caption.isEmpty {
                let label = NSAttributedString(string: caption, attributes: [.font: captionFont, .foregroundColor: color])
                let x = rect.maxX + 4.5
                label.draw(in: NSRect(x: x, y: bounds.midY - label.size().height / 2,
                                      width: max(1, bounds.width - x - 4), height: label.size().height))
            }
            glyph.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        } else {
            let text = NSAttributedString(string: caption, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: color])
            text.draw(at: NSPoint(x: bounds.midX - text.size().width / 2, y: bounds.midY - text.size().height / 2))
        }
    }
}

@MainActor
private final class NoteGrip: NSView {
    var color: NSColor = .secondaryLabelColor { didSet { needsDisplay = true } }
    var resized: (() -> Void)?
    private var hovered = false { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        toolTip = "调整大小"
        addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited], owner: self))
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func resetCursorRects() {
        if #available(macOS 15, *) {
            addCursorRect(bounds, cursor: .frameResize(position: .bottomRight, directions: .all))
        } else { addCursorRect(bounds, cursor: .crosshair) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard hovered else { return }
        color.setStroke()
        let lines = NSBezierPath()
        lines.lineWidth = 1.1
        lines.lineCapStyle = .round
        for inset: CGFloat in [10, 14] {
            lines.move(to: NSPoint(x: bounds.maxX - 19, y: bounds.maxY - inset))
            lines.line(to: NSPoint(x: bounds.maxX - inset, y: bounds.maxY - 19))
        }
        lines.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let initial = window.frame
        let start = window.convertPoint(toScreen: event.locationInWindow)
        while let drag = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if drag.type == .leftMouseUp { break }
            let here = window.convertPoint(toScreen: drag.locationInWindow)
            let width = max(window.minSize.width, initial.width + here.x - start.x)
            let height = max(window.minSize.height, initial.height - here.y + start.y)
            window.setFrame(NSRect(x: initial.minX, y: initial.maxY - height, width: width, height: height), display: true)
        }
        if window.frame != initial { resized?() }
    }
}

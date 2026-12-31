import AppKit

@MainActor
final class Workspace {
    let database: Database
    private(set) var book: Notebook
    private(set) var windows: [UUID: NoteWindow] = [:]
    private var applying = false
    private var lastFailure: String?
    private var idleSave: Timer?
    private var checkpoint: Timer?
    private var compositionCheck: Timer?
    private var delayedCommand: (() -> Void)?
    private var drawerUpdate: DispatchWorkItem?
    private var screenUpdate: DispatchWorkItem?
    private var pendingTermination = false
    var drawer: DrawerController?
    var settings: (() -> Void)?
    let notice = Notice()

    init(database: Database) {
        self.database = database
        book = database.notebook
    }

    func start() {
        synchronize()
        if database.isNew { create(); drawer?.showTip() }
    }

    var drawerPlacement = DrawerPlacement.edge(left: false)
    var onDrawerMoved: ((DrawerPlacement) -> Void)?
    var typography = NoteTypography() {
        didSet {
            guard typography != oldValue else { return }
            for window in windows.values { window.setTypography(typography) }
        }
    }
    var hover = true
    var catStyle = IslandCatStyle.ginger
    func refreshList() {
        drawerUpdate?.cancel()
        drawerUpdate = nil
        drawer?.update(notes: book.ordered, placement: drawerPlacement, hover: hover,
                       typography: typography, catStyle: catStyle)
    }

    func attachDrawer() {
        drawer = DrawerController(actions: DrawerActions(
            create: { [weak self] in self?.create() },
            open: { [weak self] in self?.open($0) },
            more: { [weak self] in self?.options($0, button: $1) },
            hideAll: { [weak self] in self?.hide() },
            restoreAll: { [weak self] in self?.restoreAll() },
            restoreTrash: { [weak self] in self?.restoreDeleted($0) },
            erase: { [weak self] in self?.confirmErasure($0) },
            emptyTrash: { [weak self] in self?.confirmErasure(nil) },
            settings: { [weak self] in self?.settings?() },
            drop: { [weak self] id, point in self?.open(id, droppedAt: point) }
        ), placement: drawerPlacement, catStyle: catStyle, onMove: { [weak self] position in
            self?.drawerPlacement = position
            self?.onDrawerMoved?(position)
        })
        refreshList()
    }

    private func actions(for id: UUID) -> NoteActions {
        NoteActions(
            changed: { [weak self] in self?.edit(id, content: $0) },
            togglePin: { [weak self] in self?.pin(id) },
            toggleFold: { [weak self] in self?.fold(id) },
            close: { [weak self] in self?.close(id) },
            more: { [weak self] in self?.options(id, button: $0) },
            moved: { [weak self] in self?.moved(id) },
            retry: { [weak self] in _ = self?.save() },
            saveAs: { [weak self] in self?.saveAs(id) },
            focused: { [weak self] in self?.focused(id) }
        )
    }

    private func edit(_ id: UUID, content: NoteContent) {
        guard book.notes[id] != nil else { return }
        book.notes[id]?.edit(content)
        scheduleSave()
        if drawerUpdate == nil {
            let work = DispatchWorkItem { [weak self] in self?.refreshList() }
            drawerUpdate = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
        }
    }

    private func focused(_ id: UUID) {
        guard !applying, book.notes[id]?.status == .open else { return }
        book.raise(id)
        scheduleSave()
    }

    private func moved(_ id: UUID) {
        guard !applying, let win = windows[id], let note = book.notes[id], note.status == .open,
              let screen = Monitor.best(for: win.frame) else { return }
        book.notes[id]?.placement = note.isFolded
            ? screen.placement(ofBall: win.frame, restoring: note.placement) : screen.placement(win.frame)
        scheduleSave()
    }

    func screensChanged() {
        // A display switch can produce a burst of incomplete arrangements.
        screenUpdate?.cancel()
        let task = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.drawer?.reposition()
            self.synchronize(forceLayout: true)
        }
        screenUpdate = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: task)
    }

    func gather() {
        guard let target = Monitor.underPointer() else { return }
        var next = book
        var taken = [(frame: CGRect, pinned: Bool)]()
        for note in book.visible.reversed() {
            var frame = target.frame(for: note.placement, folded: note.isFolded)
            if taken.contains(where: { abs($0.frame.minX - frame.minX) < 16 && abs($0.frame.maxY - frame.maxY) < 16 }) {
                let proposed = target.newFrame(avoiding: taken)
                frame.origin = CGPoint(x: proposed.minX, y: proposed.maxY - frame.height)
                if !note.isFolded { frame = target.frame(for: target.placement(frame), folded: false) }
            }
            taken.append((frame, note.isPinned))
            next.notes[note.id]?.placement = note.isFolded
                ? target.placement(ofBall: frame, restoring: note.placement) : target.placement(frame)
        }
        if commit(next) {
            synchronize(forceLayout: true)
            for note in book.visible {
                if let win = windows[note.id] { bringToSpace(win, focus: false) }
            }
        }
    }

    func create() {
        guard let screen = Monitor.underPointer() else { return }
        drawer?.collapse()
        // Every explicit New gets a distinct window. Empty drafts are transient.
        let nearby = book.visible.filter { n in
            guard let win = windows[n.id] else { return false }
            return win.isOnActiveSpace && screen.area.intersects(win.frame)
        }
        let occupied = nearby.compactMap { n in windows[n.id].map { ($0.frame, n.isPinned) } }
        let frame = screen.newFrame(avoiding: occupied)
        let colors = Paper.allCases
        let used = Set(nearby.map(\.paper))
        var note = Note(paper: colors.first { !used.contains($0) } ?? colors[nearby.count % colors.count])
        note.placement = screen.placement(frame)
        book.notes[note.id] = note
        book.raise(note.id)

        let win = NoteWindow(note: note, typography: typography, actions: actions(for: note.id))
        windows[note.id] = win
        win.setFrame(frame, display: false)
        win.contentView?.layoutSubtreeIfNeeded()
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer = win.contentView?.layer {
            let arrival = CABasicAnimation(keyPath: "transform.scale")
            arrival.fromValue = 0.972
            arrival.toValue = 1
            arrival.duration = 0.21
            arrival.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.22, 1)
            layer.add(arrival, forKey: "Mino.newSheet")
        }
        bringToSpace(win, focus: true)
        refreshList()
        let caretArea = CGRect(x: frame.minX + 15, y: frame.maxY - NoteWindow.topMargin - typography.titleHeight,
                               width: 96, height: typography.titleHeight)
        if occupied.contains(where: { $0.1 && $0.0.intersects(caretArea) }) {
            let id = note.id
            notice.show("新便签被置顶窗口遮挡", icon: "square.on.square", button: "只留这张") { [weak self] in
                guard let self, self.book.notes[id]?.status == .open else { return }
                self.hide(keeping: id)
            }
        }
    }

    func open(_ id: UUID, droppedAt point: NSPoint? = nil) {
        guard let n = book.notes[id], n.status != .trash else { return }
        let ball = windows[id].flatMap { win in
            n.isFolded && win.isVisible ? CGPoint(x: win.frame.midX, y: win.frame.midY) : nil
        }
        var next = book
        next.open(id)
        if let point {
            guard let screen = Monitor.at(point) else { return }
            next.notes[id]?.placement = screen.dropped(at: point, restoring: n.placement)
        }
        // Persist reopening and placement together. If that fails, leave the
        // original window and list in place so the user can retry.
        if n.status == .open && !n.isFolded && point == nil {
            book = next
            scheduleSave()
        } else if !commit(next, failureMessage: "无法打开便签") { return }
        guard let win = windows[id] else { return }
        drawer?.collapse()
        bringToSpace(win, focus: true)
        if point != nil { win.unfoldAtDrop() }
        else if let ball { win.unfoldAtDrop(from: ball) }
    }

    func pin(_ id: UUID) {
        var next = book
        next.notes[id]?.isPinned.toggle()
        next.raise(id)
        if commit(next), let win = windows[id], book.notes[id]?.status == .open {
            win.orderFrontRegardless()
        }
    }

    func recolor(_ id: UUID, paper: Paper) {
        var next = book
        next.notes[id]?.paper = paper
        _ = commit(next)
    }

    func fold(_ id: UUID) {
        whenReady { [weak self] in
            guard let self, let n = self.book.notes[id], n.status == .open, let win = self.windows[id] else { return }
            win.cancelPaperAnimation()
            let center = CGPoint(x: win.frame.midX, y: win.frame.midY)
            let animate = n.isFolded ? nil : win.prepareCrumple()
            var next = self.book
            if !n.isFolded, let screen = Monitor.best(for: win.frame) {
                next.notes[id]?.placement = screen.placement(win.frame)
            }
            next.notes[id]?.isFolded.toggle()
            guard self.commit(next) else { return }
            if n.isFolded {
                self.bringToSpace(win, focus: true)
                win.unfoldAtDrop(from: center)
            } else {
                animate?()
            }
        }
    }

    func close(_ id: UUID) {
        whenReady { [weak self] in
            guard let self else { return }
            var next = self.book
            next.dismiss(id, to: .closed)
            _ = self.commit(next)
        }
    }

    func trash(_ id: UUID) {
        whenReady { [weak self] in
            guard let self, let note = self.book.notes[id], note.status != .trash else { return }
            var next = self.book
            next.dismiss(id, to: .trash)
            guard self.commit(next), !note.isDraft else { return }
            self.notice.show("已移入废纸篓", icon: "trash", button: "撤销", seconds: 5) { [weak self] in
                self?.restoreDeleted(id, undoOpen: note.status == .open)
            }
        }
    }

    func restoreDeleted(_ id: UUID, undoOpen: Bool = false) {
        guard book.notes[id]?.status == .trash else { return }
        var next = book
        next.restoreDeleted(id, undoOpen: undoOpen)
        if commit(next) {
            notice.show(next.notes[id]?.status == .open ? "已恢复便签" : "已恢复到便签列表")
        }
    }

    func erase(_ id: UUID?) {
        var next = book
        next.erase(id)
        if commit(next) { notice.dismiss() }
    }

    func hide(keeping id: UUID? = nil) {
        whenReady { [weak self] in
            guard let self else { return }
            var next = self.book
            next.hide(keeping: id)
            guard self.commit(next, failureMessage: "暂藏未完成") else { return }
            self.drawer?.hide()
            let count = self.book.hiddenCount
            self.notice.dismiss()
            if count > 0 {
                self.notice.show("已暂藏 \(count) 张便签", icon: "eye.slash", button: "恢复") { [weak self] in
                    self?.restoreAll()
                }
            }
        }
    }

    func restoreAll() {
        var next = book
        next.restoreHidden()
        guard commit(next) else { return }
        drawer?.hide()
        notice.dismiss()
    }

    // Never discard a Chinese candidate or let an uncommitted candidate turn a
    // draft into a saved note. Wait for AppKit to finish marked text first.
    private func prepare() -> Bool {
        windows.values.allSatisfy { $0.prepareToLeave() }
    }

    func whenReady(_ command: @escaping () -> Void) {
        guard !pendingTermination else { return }
        if prepare() { command(); return }
        delayedCommand = command
        awaitComposition()
    }

    private func awaitComposition() {
        guard compositionCheck == nil else { return }
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                guard self.prepare() else { return }
                timer.invalidate()
                self.compositionCheck = nil
                let command = self.delayedCommand
                self.delayedCommand = nil
                if self.pendingTermination {
                    self.pendingTermination = false
                    NSApp.reply(toApplicationShouldTerminate: self.save())
                } else { command?() }
            }
        }
        compositionCheck = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func shouldTerminate() -> NSApplication.TerminateReply {
        guard prepare() else {
            pendingTermination = true
            awaitComposition()
            return .terminateLater
        }
        return save() ? .terminateNow : .terminateCancel
    }

    private func scheduleSave() {
        func timer(_ delay: Double) -> Timer {
            let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { _ = self?.save() }
            }
            RunLoop.main.add(timer, forMode: .common)
            return timer
        }
        idleSave?.invalidate()
        idleSave = timer(0.3)
        if checkpoint == nil { checkpoint = timer(2) }
    }

    @discardableResult
    func save() -> Bool { commit(book) }

    @discardableResult
    private func commit(_ candidate: Notebook, failureMessage: String = "便签未保存") -> Bool {
        idleSave?.invalidate()
        checkpoint?.invalidate()
        checkpoint = nil
        let previous = book
        do {
            try database.save(candidate)
            book = candidate
            let recovered = lastFailure != nil
            lastFailure = nil
            if recovered { notice.dismiss() }
            synchronize(previous: previous)
            return true
        } catch {
            let firstFailure = lastFailure == nil
            lastFailure = error.localizedDescription
            for (id, win) in windows where book.notes[id]?.status == .open {
                if let n = book.notes[id] { win.apply(n, failed: true) }
            }
            if firstFailure || failureMessage != "便签未保存" {
                notice.show(failureMessage, icon: "exclamationmark.triangle", button: "重试", seconds: 6) { [weak self] in
                    _ = self?.save()
                }
            }
            return false
        }
    }

    private func synchronize(previous: Notebook? = nil, forceLayout: Bool = false) {
        applying = true
        defer { applying = false }
        let monitors = Monitor.all
        for (id, window) in windows where book.notes[id]?.status != .open {
            window.cancelPaperAnimation()
            if window.isVisible { window.orderOut(nil) }
            // A temporarily hidden window keeps its selection, undo stack and Space.
            if book.notes[id]?.status != .hidden { windows[id] = nil }
        }
        for n in book.visible {
            let win = windows[n.id] ?? NoteWindow(note: n, typography: typography, actions: actions(for: n.id))
            let old = previous?.notes[n.id]
            let needsLayout = !win.isVisible || forceLayout || old?.isFolded != n.isFolded || old?.placement != n.placement
            windows[n.id] = win
            win.apply(n, failed: lastFailure != nil)
            if needsLayout, let screen = monitors.first(where: { $0.name == n.placement?.display }) ?? monitors.first {
                let rect = screen.frame(for: n.placement, folded: n.isFolded)
                if win.frame != rect { win.setFrame(rect, display: true) }
            }
            if !win.isVisible { win.orderFrontRegardless() }
        }
        refreshList()
    }

    private func bringToSpace(_ win: NoteWindow, focus: Bool) {
        let previous = win.collectionBehavior
        if !win.isOnActiveSpace {
            win.collectionBehavior = previous.subtracting(.canJoinAllSpaces).union(.moveToActiveSpace)
        }
        if focus {
            win.makeKeyAndOrderFront(nil)
            win.focusEditor()
        }
        // A nonactivating panel can already have keyboard focus yet still be
        // behind the active app. A subsequent makeKeyAndOrderFront would undo
        // this cross-application ordering, so always raise this one panel last.
        win.orderFrontRegardless()
        if win.collectionBehavior != previous { win.collectionBehavior = previous }
    }
}

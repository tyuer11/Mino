import AppKit
import SwiftUI

extension DrawerPlacement.Kind {
    // The transition occupies sheetLevel + 1. The live island alone sits above both.
    var sheetLevel: NSWindow.Level {
        .init(rawValue: self == .island ? NSWindow.Level.statusBar.rawValue + 2 : NSWindow.Level.floating.rawValue + 3)
    }
}

/// The tab never takes keyboard focus. The sheet only becomes key after an explicit
/// action, so a person looking up a note can keep typing in another application.
@MainActor
final class DrawerController {
    private enum Stage { case closed, preview, engaged, withdrawing, dismissing }
    private var stage: Stage = .closed
    private let tab = DrawerTab()
    private var islandCounter = IslandCounter()
    private let tabWindow = EdgePanel()
    private let panel = DrawerPanel()
    private let genie = DrawerGenie()
    private weak var contentHost: NSView?
    private var tip: EdgePanel?
    private let model: DrawerModel
    private var latest: [Note] = []
    private(set) var placement: DrawerPlacement
    private let onMove: (DrawerPlacement) -> Void
    private var trackingPlacement = false
    private var hover = true
    private var waitingForExit = false
    private var sheetFrame: NSRect = .zero

    private var pendingEntry: DispatchWorkItem?
    private var pendingExit: DispatchWorkItem?
    private var hoverTimer: Timer?
    private var clickMonitors: [Any] = []
    private var motion = DrawerMotion()
    private var startOnFirstTick = false
    private var displayLink: CADisplayLink?
    private var settleJob: DispatchWorkItem?
    private var warmup: DispatchWorkItem?
    private var prepared = false
    private var travel = CGPoint.zero
    private var menuShowing = false

    private let pointer: () -> NSPoint
    private let buttonHeld: () -> Bool

    init(actions: DrawerActions, placement: DrawerPlacement = .edge(left: false),
         catStyle: IslandCatStyle = .ginger,
         onMove: @escaping (DrawerPlacement) -> Void = { _ in },
         pointer: @escaping () -> NSPoint = { NSEvent.mouseLocation },
         buttonHeld: @escaping () -> Bool = { NSEvent.pressedMouseButtons != 0 }) {
        self.placement = placement
        self.onMove = onMove
        self.pointer = pointer
        self.buttonHeld = buttonHeld
        model = DrawerModel(actions: actions)
        model.controller = self
        tab.catStyle = catStyle
        tabWindow.identifier = .init("Mino.DrawerHandle")
        tabWindow.contentView = tab
        tab.onEnter = { [weak self] in self?.enteredTab() }
        tab.onExit = { [weak self] in self?.exitedTab() }
        tab.onClick = { [weak self] in self?.showSearch() }
        tab.onPress = { [weak self] in self?.trackPlacement(from: $0, title: false) }

        let host = DrawerHost(rootView: DrawerBody(model: model))
        contentHost = host
        host.sizingOptions = []
        panel.contentView = host
        panel.press = { [weak self] in self?.engage() }
        panel.interact = { [weak self] in
            guard let self, self.displayLink != nil, self.motion.target == 1 else { return }
            self.settle()
        }
        panel.dismiss = { [weak self] in self?.collapse() }
        panel.escape = { [weak self] in self?.model.escape() }
        reposition()
    }

    func setUpdateAvailable(_ available: Bool) {
        model.updateAvailable = available
    }

    func update(notes: [Note], placement: DrawerPlacement, hover: Bool,
                typography: NoteTypography = NoteTypography(), catStyle: IslandCatStyle = .ginger) {
        if model.typography != typography { model.typography = typography }
        tab.catStyle = catStyle
        latest = notes
        if placement.kind == .island {
            tab.progress = islandCounter.count(notes)
        }
        prepared = false
        let hoverChanged = self.hover != hover
        self.hover = hover
        if placement != self.placement {
            self.placement = placement
            hide()
            reposition()
            waitingForExit = isOverHandle(pointer())
        }
        if !hover {
            cancelEntry()
            if stage == .preview || stage == .withdrawing { collapse() }
        }
        if hoverChanged && stage == .closed { watchHover() }
        if stage == .engaged || stage == .preview {
            model.reload(notes, guarded: stage == .preview || model.guarded)
        }
    }

    func reposition() {
        guard let layout = placement.layout(in: Monitor.all) else { return }
        if displayLink != nil { hide() }
        positionHandle(layout)
        tabWindow.orderFrontRegardless()
        model.kind = layout.kind
        model.topInset = layout.topInset
        model.islandInsets = layout.islandInsets
        let island = layout.kind == .island
        panel.island = island ? DrawerIsland(insets: layout.islandInsets) : nil
        panel.level = layout.kind.sheetLevel
        panel.appearance = island ? NSAppearance(named: .darkAqua) : nil
        panel.hasShadow = !island
        positionSheet(layout)
        if stage == .closed { watchHover() }
        positionTip()
    }

    private func positionHandle(_ layout: DrawerPlacement.Layout) {
        if layout.kind == .island, tab.kind != .island {
            tab.progress = islandCounter.count(latest)
        }
        tab.kind = layout.kind
        tab.islandInsets = layout.handleInsets
        tab.configureIsland(wing: layout.islandWingWidth, hasCamera: layout.hasCamera)
        let offset = layout.kind == .island ? 2 : -1
        tabWindow.level = .init(rawValue: layout.kind.sheetLevel.rawValue + offset)
        let target = layout.handleWindow
        if tabWindow.frame != target { tabWindow.setFrame(target, display: true) }
    }

    private func positionSheet(_ layout: DrawerPlacement.Layout) {
        let target = layout.sheetWindow(fitting: model.rows.count)
        if panel.frame != target { panel.setFrame(target, display: true) }
        sheetFrame = panel.frame
    }

    private func prepareRows(preview: Bool, fit: Bool) {
        model.reload(latest, guarded: preview)
        if fit, placement.kind == .island, let layout = placement.layout(in: Monitor.all) {
            positionSheet(layout)
        }
        contentHost?.layoutSubtreeIfNeeded()
    }

    // Handle clicks and title drags share one capture. Only mouse-up commits
    // the new monitor and coordinates, so a cancelled move has no side effects.
    func trackPlacement(from event: NSEvent, title: Bool) {
        guard !trackingPlacement, let source = event.window else { return }
        trackingPlacement = true
        cancelEntry()
        removeTip()
        let monitors = Monitor.all
        let displays = Monitor.displayBounds
        let start = event.screenPoint
        let offset = title ? CGPoint.zero :
            CGPoint(x: tabWindow.frame.midX - start.x, y: tabWindow.frame.midY - start.y)
        var moving = false
        var final: DrawerPlacement?
        var restoreSheet = false
        defer {
            trackingPlacement = false
            if moving {
                NSCursor.pop()
                tab.dragging = false
                if let final { placement = final }
                reposition()
                waitingForExit = isOverHandle(pointer())
                if let final { onMove(final) }
                if restoreSheet && stage == .engaged {
                    motion = DrawerMotion()
                    prepareGenie()
                    drawFrame()
                    animate(showing: true)
                }
            }
        }
        let mask: NSEvent.EventTypeMask = [.leftMouseDragged, .leftMouseUp, .keyDown,
                                           .leftMouseDown, .rightMouseDown, .otherMouseDown]
        while source.isVisible {
            guard let next = NSApp.nextEvent(matching: mask, until: Date(timeIntervalSinceNow: 0.08),
                                             inMode: .eventTracking, dequeue: true) else {
                if !buttonHeld() { return }
                continue
            }
            if next.type == .keyDown && next.keyCode == 53 { return }
            guard next.type == .leftMouseDragged || next.type == .leftMouseUp else {
                NSApp.postEvent(next, atStart: true)
                return
            }
            let point = next.screenPoint
            if !moving {
                if hypot(point.x - start.x, point.y - start.y) < 4 {
                    if next.type != .leftMouseUp { continue }
                    if title && placement.kind == .island && isOverHandle(point) {
                        showSearch()
                    } else if !title && isOverHandle(point) {
                        if stage == .engaged && !model.guarded { collapse() }
                        else { showSearch() }
                    }
                    return
                }
                moving = true
                NSCursor.closedHand.push()
                if stage == .engaged {
                    if displayLink != nil { settle() }
                    restoreSheet = true
                    panel.alphaValue = 0
                    tab.reveal = 0
                } else {
                    hide()
                }
                tab.dragging = true
            }
            guard let index = Monitor.displayIndex(at: point, in: displays), monitors.indices.contains(index) else { return }
            let center = CGPoint(x: point.x + offset.x, y: point.y + offset.y)
            let target = DrawerPlacement.dropped(at: center, on: monitors[index], pointer: point)
            if next.type == .leftMouseUp {
                final = target
                return
            }
            if let layout = target.layout(in: monitors) { positionHandle(layout) }
        }
    }

    func showTip() {
        guard tip == nil, stage == .closed else { return }
        let popup = EdgePanel()
        popup.hasShadow = true
        let host = DrawerHost(rootView: DrawerTip { [weak self] in self?.removeTip() })
        host.sizingOptions = []
        popup.contentView = host
        popup.setContentSize(NSSize(width: 239, height: 44))
        tip = popup
        positionTip()
        popup.orderFrontRegardless()
        tab.bright = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in self?.removeTip() }
    }

    private func positionTip() {
        guard let tip, let layout = placement.layout(in: Monitor.all) else { return }
        let f = tabWindow.frame, area = layout.area
        let size = tip.frame.size
        let middle = f.midY - size.height / 2
        let proposed = layout.opensRight ? f.maxX + 6 : f.minX - size.width - 6
        let x = min(area.maxX - size.width, max(area.minX, proposed))
        let y = min(area.maxY - size.height, max(area.minY, middle))
        tip.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func removeTip() {
        tip?.orderOut(nil)
        tip = nil
        tab.bright = false
    }

    private func enteredTab() {
        guard !trackingPlacement else { return }
        if stage == .withdrawing { checkPreview(); return }
        guard hover, !waitingForExit, stage == .closed, pendingEntry == nil else { return }
        guard !buttonHeld() else {
            waitingForExit = true
            return
        }
        let island = placement.kind == .island
        // Build rows during the dwell interval, off the first animation frame.
        let prepare = DispatchWorkItem { [weak self] in
            guard let self, self.stage == .closed, self.isOverHandle(self.pointer()) else { return }
            self.prepareRows(preview: true, fit: true)
            self.prepared = true
        }
        warmup = prepare
        DispatchQueue.main.asyncAfter(deadline: .now() + (island ? 0.035 : 0.065), execute: prepare)
        let job = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingEntry = nil
            guard self.hover, !self.waitingForExit, self.stage == .closed,
                  self.isOverHandle(self.pointer()),
                  !self.buttonHeld(), NSApp.modalWindow == nil else { return }
            self.present(preview: true)
        }
        pendingEntry = job
        DispatchQueue.main.asyncAfter(deadline: .now() + (island ? 0.10 : 0.18), execute: job)
    }

    private func exitedTab() {
        waitingForExit = false
        cancelEntry()
        if stage == .preview { checkPreview() }
    }

    private func cancelEntry() {
        warmup?.cancel()
        warmup = nil
        pendingEntry?.cancel()
        pendingEntry = nil
    }

    private func isOverHandle(_ point: NSPoint) -> Bool {
        if let island = tab.island { return island.contains(point, in: tabWindow.frame) }
        return tabWindow.frame.contains(point)
    }

    private var isInside: Bool {
        if let island = panel.island { return island.contains(pointer(), in: sheetFrame) }
        return sheetFrame.union(tabWindow.frame).contains(pointer())
    }

    // Menu tracking can swallow mouseEntered/Exited at the physical camera.
    // Sample the cursor there without installing a system input event tap.
    // Ordinary handles only need a timer while their preview is visible.
    private func watchHover() {
        hoverTimer?.invalidate()
        hoverTimer = nil
        let idle = stage == .closed
        guard hover, idle ? placement.kind == .island : stage == .preview else { return }
        let timer = Timer(timeInterval: idle ? 0.05 : 1 / 30, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                guard !self.trackingPlacement else { return }
                if self.stage == .closed {
                    if self.isOverHandle(self.pointer()) { self.enteredTab() }
                    else if self.waitingForExit || self.pendingEntry != nil { self.exitedTab() }
                } else {
                    self.checkPreview()
                }
            }
        }
        timer.tolerance = 0.005
        hoverTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    // Include the gap so moving slowly from a tab to the sheet is continuous.
    private func checkPreview() {
        if isInside {
            pendingExit?.cancel()
            pendingExit = nil
            if stage == .withdrawing, !buttonHeld() {
                present(preview: true)
            }
        } else if stage == .preview, pendingExit == nil {
            let job = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.pendingExit = nil
                if self.stage == .preview, !self.isInside { self.collapse(automatic: true) }
            }
            pendingExit = job
            let delay = placement.kind == .island ? 0.16 : 0.35
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: job)
        }
    }

    private func stopPreview() {
        cancelEntry()
        pendingExit?.cancel()
        pendingExit = nil
        hoverTimer?.invalidate()
        hoverTimer = nil
    }

    func showSearch() {
        if stage == .engaged || stage == .preview {
            engage()
            model.revealList()
        } else {
            present(preview: false)
        }
        focusSearch()
    }

    func focusSearch() {
        guard stage == .engaged else { return }
        panel.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.stage == .engaged else { return }
            // Revealing a guarded list creates the field in this layout pass.
            self.panel.contentView?.layoutSubtreeIfNeeded()
            guard let field = self.model.search else { return }
            self.panel.makeFirstResponder(field)
            if (field.currentEditor() as? NSTextView)?.hasMarkedText() != true { field.selectText(nil) }
            self.model.searchFocused = true
        }
    }

    private func present(preview: Bool) {
        removeTip()
        stopPreview()
        let wasClosed = stage == .closed
        let reversing = stage == .withdrawing
        if stage == .dismissing {
            genie?.clear()
            model.reset()
        }
        stage = preview ? .preview : .engaged
        if !(wasClosed && prepared && preview) {
            prepareRows(preview: preview, fit: wasClosed)
        }
        prepared = false
        panel.ignoresMouseEvents = false
        prepareGenie()
        if wasClosed {
            // A low-cost fallback for machines without Metal. Move towards
            // the actual handle and stay on its display, even for a side Dock.
            travel = .zero
            if placement.kind != .island, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
               let area = placement.monitor(in: Monitor.all)?.area {
                let dx = tabWindow.frame.midX - sheetFrame.midX
                let dy = tabWindow.frame.midY - sheetFrame.midY
                let fraction = min(1, 32 / max(1, hypot(dx, dy)))
                travel.x = min(area.maxX - sheetFrame.maxX, max(area.minX - sheetFrame.minX, dx * fraction))
                travel.y = min(area.maxY - sheetFrame.maxY, max(area.minY - sheetFrame.minY, dy * fraction))
            }
            drawFrame()
            panel.orderFrontRegardless()
        } else if !reversing {
            panel.orderFrontRegardless()
        }
        animate(showing: true)
        observeOutsideClicks()
        if preview { watchHover() }
    }

    func engage() {
        guard stage == .preview || stage == .engaged else { return }
        // A click or keystroke always acts on the live, full-size controls.
        if displayLink != nil { settle() }
        stopPreview()
        stage = .engaged
        if !panel.isKeyWindow { panel.makeKeyAndOrderFront(nil) }
    }

    func showMenu(_ id: UUID, at anchor: NSView) {
        engage()
        menuShowing = true
        model.actions.more(id, anchor)
        menuShowing = false
    }

    /// Immediate dismissal for privacy actions: never animate a snapshot of hidden notes.
    func hide() {
        removeTip()
        pendingEntry?.cancel()
        waitingForExit = isOverHandle(pointer())
        finishDismissal()
    }

    func collapse(automatic: Bool = false) {
        guard stage != .closed, stage != .dismissing else { return }
        if automatic {
            stage = .withdrawing
        } else {
            stopPreview()
            stage = .dismissing
            waitingForExit = isOverHandle(pointer())
        }
        panel.ignoresMouseEvents = true
        prepareGenie()
        animate(showing: false)
    }

    private func prepareGenie() {
        guard let contentHost else { return }
        if genie?.ready != true { contentHost.alphaValue = 1 }
        let handle = tabWindow.convertToScreen(tab.convert(tab.capsule, to: nil))
        genie?.prepare(host: contentHost, sheet: sheetFrame, handle: handle, kind: placement.kind, progress: CGFloat(motion.progress),
                       islandInsets: model.islandInsets, handleInsets: tab.islandInsets)
    }

    private func animate(showing: Bool) {
        settleJob?.cancel()
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        motion.begin(show: showing, at: CACurrentMediaTime(), reduced: reduced)
        startOnFirstTick = displayLink == nil && placement.kind == .island && !reduced
        guard motion.duration > 0, let screen = tabWindow.screen ?? panel.screen else { settle(); return }
        if displayLink == nil {
            let link = screen.displayLink(target: self, selector: #selector(displayFrame(_:)))
            let fps = Float(max(30, screen.maximumFramesPerSecond))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, fps), maximum: fps, preferred: fps)
            displayLink = link
            link.add(to: .main, forMode: .common)
        }
        // A sleeping/reconfigured display may stop producing ticks.
        let deadline = DispatchWorkItem { [weak self] in self?.settle() }
        settleJob = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + motion.duration + 0.07, execute: deadline)
    }

    @objc private func displayFrame(_ link: CADisplayLink) {
        guard displayLink === link else { return }
        if stage == .withdrawing && isInside && !buttonHeld() {
            present(preview: true)
            return
        }
        // Starting a display link can take several refreshes. Anchor a new
        // island transition to its first tick, but never delay a reversal.
        if startOnFirstTick {
            motion.begin(show: motion.target == 1, at: link.targetTimestamp, reduced: false)
            startOnFirstTick = false
        }
        if motion.advance(to: link.targetTimestamp) { settle() }
        else { drawFrame() }
    }

    private func drawFrame() {
        let p = CGFloat(motion.progress)
        if placement.kind != .island { tab.reveal = p }
        // The island starts on its solid notch silhouette. Other handles
        // remain visible on their own until the sheet starts moving.
        let handleOnly = p == 0 && placement.kind != .island
        if let genie, genie.ready, p < 1, (handleOnly || genie.draw(p)) {
            // Keep hit targets fixed while the GPU bends the contents above
            // them. Restore the live window before the last part of the fade.
            if panel.frame != sheetFrame { panel.setFrame(sheetFrame, display: false) }
            // WindowServer passes clicks through a nearly transparent window.
            // Fade the host separately so the combined opacity starts below
            // one 8-bit step while the panel can still catch the first press.
            let visible: CGFloat = placement.kind == .island
                ? (p < 0.99 ? 0.001 : 1)
                : max(0.001, min(1, (p - 0.925) / 0.038))
            let panelOpacity = max(0.0625, visible)
            let contentOpacity = visible / panelOpacity
            if panel.alphaValue != panelOpacity { panel.alphaValue = panelOpacity }
            if contentHost?.alphaValue != contentOpacity { contentHost?.alphaValue = contentOpacity }
            return
        }
        contentHost?.alphaValue = 1
        let scale = panel.backingScaleFactor
        let point = NSPoint(x: sheetFrame.minX + (travel.x * (1 - p) * scale).rounded() / scale,
                            y: sheetFrame.minY + (travel.y * (1 - p) * scale).rounded() / scale)
        // The editor and list keep their size. Only the window origin and
        // its opacity change, without synchronous redraws or layout per frame.
        if panel.frame.origin != point { panel.setFrameOrigin(point) }
        panel.alphaValue = p * (1.48 - 0.48 * p)
    }

    private func stopMotion() {
        displayLink?.invalidate()
        displayLink = nil
        settleJob?.cancel()
        settleJob = nil
    }

    private func settle() {
        stopMotion()
        motion.advance(to: .greatestFiniteMagnitude)
        drawFrame()
        if motion.target == 0 { finishDismissal() }
        else { genie?.clear() }
    }

    private func finishDismissal() {
        stopMotion()
        genie?.clear()
        motion = DrawerMotion()
        stage = .closed
        prepared = false
        stopPreview()
        tab.reveal = 0
        panel.orderOut(nil)
        contentHost?.alphaValue = 1
        panel.makeFirstResponder(nil)
        model.reset()
        for token in clickMonitors { NSEvent.removeMonitor(token) }
        clickMonitors.removeAll()
        watchHover()
    }

    private func observeOutsideClicks() {
        guard clickMonitors.isEmpty else { return }
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let local = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
            if let self, event.window !== self.panel, event.window !== self.tabWindow,
               !self.menuShowing, NSApp.modalWindow == nil {
                self.collapse()
            }
            return event
        }
        let global = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
            if let self, !self.menuShowing { self.collapse() }
        }
        clickMonitors = [local, global].compactMap { $0 }
    }
}

/// Only the island is allowed above the menu bar. Its global frame already
/// accounts for the camera, including for the transient Metal surface.
class DrawerOverlayPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        if level > .statusBar { return frameRect }
        return super.constrainFrameRect(frameRect, to: screen)
    }
}

private class EdgePanel: DrawerOverlayPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .init(rawValue: NSWindow.Level.floating.rawValue + 2)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isMovable = false
        acceptsMouseMovedEvents = true
        animationBehavior = .none
        isRestorable = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class DrawerPanel: EdgePanel {
    var island: DrawerIsland?
    var press: (() -> Void)?
    var interact: (() -> Void)?
    var escape: (() -> Void)?

    override init() {
        super.init()
        title = "Mino · 便签"
        hasShadow = true
        becomesKeyOnlyIfNeeded = true
    }

    override var canBecomeKey: Bool { true }
    override func performClose(_ sender: Any?) { dismiss?() }
    var dismiss: (() -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            if let island, !island.contains(event.locationInWindow, in: CGRect(origin: .zero, size: frame.size)) { return }
            press?()
        }
        if event.type == .scrollWheel || (event.type == .keyDown && event.keyCode != 53) { interact?() }
        if event.type == .keyDown, event.keyCode == 53,
           (firstResponder as? NSTextView)?.hasMarkedText() != true {
            escape?()
            return
        }
        super.sendEvent(event)
    }
}

private final class DrawerHost<Content: View>: NSHostingView<Content> {
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        if let island = (window as? DrawerPanel)?.island, !island.contains(point, in: frame) { return nil }
        return super.hitTest(point)
    }
}

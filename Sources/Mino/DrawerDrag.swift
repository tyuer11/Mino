import AppKit
import SwiftUI

/// One native hit target covers the row. The independent ellipsis button sits
/// above it and continues to handle its own mouse, keyboard and menu events.
struct DrawerDrag: NSViewRepresentable {
    let note: Note
    let status: String
    let model: DrawerModel
    @Binding var over: Bool
    @Binding var pressed: Bool

    func makeNSView(context: Context) -> DrawerRowButton {
        DrawerRowButton(frame: .zero)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: DrawerRowButton, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 302, height: 64))
    }

    func updateNSView(_ button: DrawerRowButton, context: Context) {
        button.model = model
        button.setNote(note, status: status)
        button.track = { over = $0 }
        button.press = { pressed = $0 }
    }
}

final class DrawerRowButton: NSButton {
    weak var model: DrawerModel?
    var track: ((Bool) -> Void)?
    var press: ((Bool) -> Void)?
    private var area: NSTrackingArea?
    private var note: Note?

    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        title = ""
        target = self
        action = #selector(openNote)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityHelp("点按打开，或拖到侧栏外放置便签")
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func setNote(_ next: Note, status: String) {
        if note?.id != next.id {
            identifier = NSUserInterfaceItemIdentifier("Mino.DrawerRow." + next.id.uuidString)
        }
        if note?.id != next.id || note?.modified != next.modified || note?.isDraft != next.isDraft {
            setAccessibilityLabel(next.isDraft ? "空白便签" : String(next.title.prefix(100)))
        }
        setAccessibilityValue(next.isPinned ? "已置顶，" + status : status)
        note = next
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { true }

    override func resetCursorRects() {
        super.resetCursorRects()
        // Leave the trailing menu's normal pointer intact.
        let body = CGRect(x: 0, y: 0, width: max(0, bounds.width - 39), height: bounds.height)
        let region = body.intersection(visibleRect)
        if !region.isEmpty { addCursorRect(region, cursor: .openHand) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let tracking = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, .activeAlways], owner: self)
        addTrackingArea(tracking)
        area = tracking
    }

    override func mouseEntered(with event: NSEvent) { track?(true) }
    override func mouseExited(with event: NSEvent) { track?(false) }

    override func scrollWheel(with event: NSEvent) {
        if let list = enclosingScrollView { list.scrollWheel(with: event) }
        else { super.scrollWheel(with: event) }
    }

    @objc private func openNote() {
        guard isEnabled, let note, let model, !model.inTrash, !model.guarded else { return }
        model.open(note.id)
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        openNote()
        return true
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 { openNote() }
        else { super.keyDown(with: event) }
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled, let note, let source = window, let model, !model.inTrash, !model.guarded else { return }
        model.controller?.engage()
        press?(true)
        let result = followMouse(from: event, in: source, note: note)
        press?(false)
        guard source.isVisible, !source.ignoresMouseEvents, window === source, self.note?.id == note.id,
              !model.inTrash, !model.guarded,
              model.rows.contains(where: { $0.id == note.id }) else { return }
        switch result {
        case .click: model.open(note.id)
        case .drop(let point): model.actions.drop(note.id, point)
        case .cancel: break
        }
    }

    private enum Result { case click, drop(NSPoint), cancel }

    /// AppKit routes drags and releases back to the original mouse-down window
    /// even outside its bounds. Never start an external drag or write a pasteboard.
    private func followMouse(from event: NSEvent, in source: NSWindow, note: Note) -> Result {
        let origin = event.screenPoint
        let island = model.flatMap { $0.kind == .island ? DrawerIsland(insets: $0.islandInsets) : nil }
        let mask: NSEvent.EventTypeMask = [.leftMouseDragged, .leftMouseUp, .keyDown,
                                           .leftMouseDown, .rightMouseDown, .otherMouseDown]
        var preview: DrawerDragPreview?
        defer {
            if let preview {
                preview.orderOut(nil)
                NSCursor.pop()
            }
        }
        while source.isVisible, !source.ignoresMouseEvents, window === source, self.note?.id == note.id {
            // Wake periodically to handle lost capture, sleep and window removal.
            guard let next = NSApp.nextEvent(matching: mask, until: Date(timeIntervalSinceNow: 0.08),
                                             inMode: .eventTracking, dequeue: true) else {
                if NSEvent.pressedMouseButtons & 1 == 0 { return .cancel }
                continue
            }
            if next.type == .keyDown && next.keyCode == 53 { return .cancel }
            guard next.type == .leftMouseDragged || next.type == .leftMouseUp else {
                NSApp.postEvent(next, atStart: true)
                return .cancel
            }
            let point = next.screenPoint
            let moved = preview != nil || hypot(point.x - origin.x, point.y - origin.y) >= 5
            let inside = island?.contains(point, in: source.frame) ?? source.frame.contains(point)
            if next.type == .leftMouseUp {
                if moved { return inside ? .cancel : .drop(point) }
                let local = convert(source.convertPoint(fromScreen: point), from: nil)
                return inside && visibleRect.contains(local) ? .click : .cancel
            }
            if moved {
                if preview == nil {
                    NSCursor.closedHand.push()
                    preview = DrawerDragPreview(note: note, appearance: effectiveAppearance, above: source.level)
                }
                preview?.follow(point, sidebar: island?.body(in: source.frame) ?? source.frame)
            }
        }
        return .cancel
    }
}

/// Render the same compact paper mesh used at the start of the drop.
/// Only the paper tint travels over other applications, never the note text.
private final class DrawerDragPreview: NSPanel {
    // Snapshot geometry once per gesture. Persistent screen identifiers are
    // resolved only when the note is actually dropped.
    private let displays = Monitor.displayBounds
    private let placement: Placement?
    override var canBecomeMain: Bool { false }
    override var canBecomeKey: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    init(note: Note, appearance: NSAppearance, above sourceLevel: NSWindow.Level) {
        placement = note.placement
        super.init(contentRect: NSRect(x: 0, y: 0, width: 68, height: 68),
                   styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        self.appearance = appearance
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        isRestorable = false
        isMovable = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        animationBehavior = .none
        level = .init(rawValue: sourceLevel.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let image = PaperCrumple.thumbnail(paper: note.paper.color(dark: dark))
        let view = NSImageView(image: image)
        view.imageScaling = .scaleProportionallyUpOrDown
        view.setAccessibilityElement(false)
        contentView = view
    }

    func follow(_ point: NSPoint, sidebar: NSRect) {
        let center = Monitor.displayIndex(at: point, in: displays).map {
            Monitor.previewCenter(at: point, restoring: placement, in: displays[$0].area, sidebar: sidebar)
        } ?? point
        setFrameOrigin(Monitor.dropFrame(at: center, size: frame.size).origin)
        let opacity: CGFloat = sidebar.contains(point) ? 0.70 : 1
        if alphaValue != opacity { alphaValue = opacity }
        if !isVisible { orderFrontRegardless() }
    }
}

extension NSEvent {
    // The original global point survives AppKit rewrapping a captured event,
    // including when the handle moves between displays during the drag.
    var screenPoint: NSPoint {
        cgEvent?.unflippedLocation ?? window?.convertPoint(toScreen: locationInWindow) ?? locationInWindow
    }
}

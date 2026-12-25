#if MINO_TEST
import AppKit
import SwiftUI

private struct DragFailure: Error, CustomStringConvertible {
    var description: String
    init(_ message: String) { description = message }
}

/// Exercise the actual hosted row and AppKit event queue, without moving the
/// user's mouse, changing applications or posting events to the system.
@MainActor
func testDrawerDrag() throws {
    func check(_ value: Bool, _ message: String) throws {
        if !value { throw DragFailure(message) }
    }
    var opens: [UUID] = []
    var drops: [(UUID, NSPoint)] = []
    let actions = DrawerActions(create: {}, open: { opens.append($0) }, more: { _, _ in },
                                hideAll: {}, restoreAll: {}, restoreTrash: { _ in }, erase: { _ in },
                                emptyTrash: {}, settings: {}, drop: { drops.append(($0, $1)) })
    let model = DrawerModel(actions: actions)
    let note = Note(text: "周四选题会\n会议室", paper: .mint, isPinned: true, isDraft: false, status: .closed)
    model.reload([note, Note(), Note(text: "移除", isDraft: false, status: .trash)], guarded: false)
    let offscreen = (NSScreen.screens.map(\.frame.minX).min() ?? 0) - 3000
    let rect = NSRect(x: offscreen, y: -300, width: 320, height: 560)
    let panel = NSPanel(contentRect: rect, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
    let root = NSHostingView(rootView: DrawerBody(model: model))
    root.sizingOptions = []
    panel.contentView = root
    panel.setFrame(rect, display: false)
    panel.alphaValue = 0
    panel.orderFrontRegardless()
    defer { panel.orderOut(nil) }

    func layout() {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.04))
        root.layoutSubtreeIfNeeded()
    }
    func rows(_ view: NSView) -> [DrawerRowButton] {
        if let button = view as? DrawerRowButton { return [button] }
        return view.subviews.flatMap { rows($0) }
    }
    layout()
    guard let button = rows(root).first(where: { $0.accessibilityLabel() == note.title }) else {
        throw DragFailure("Missing native row button")
    }
    try check(!panel.isKeyWindow && button.acceptsFirstMouse(for: nil), "Row cannot accept a preview click")
    try check(button.bounds.width >= 300 && button.bounds.height >= 63, "Incomplete row hit area")
    func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint { button.convert(NSPoint(x: x, y: y), to: nil) }
    func event(_ type: NSEvent.EventType, _ location: NSPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
    }
    func send(from start: NSPoint, events: [NSEvent]) {
        for item in events.reversed() { NSApp.postEvent(item, atStart: true) }
        panel.sendEvent(event(.leftMouseDown, start))
    }
    // Paper, title, subtitle, whitespace and the trailing padding.
    for p in [point(26, 28), point(85, 18), point(87, 45), point(215, 26), point(296, 4)] {
        let before = opens.count
        send(from: p, events: [event(.leftMouseUp, p)])
        try check(opens.count == before + 1 && opens.last == note.id && drops.isEmpty,
                  "Click at \(p) did not open exactly the requested note")
    }
    let menu = point(button.bounds.width - 23, button.bounds.midY)
    let parentPoint = root.superview?.convert(menu, from: nil) ?? menu
    try check(root.hitTest(parentPoint)?.accessibilityLabel() == "便签选项", "The row intercepted the ellipsis button")
    opens.removeAll()
    let start = point(76, 26)
    let inside = point(125, 31)
    let outside = NSPoint(x: -150, y: start.y + 20)
    send(from: start, events: [event(.leftMouseDragged, inside), event(.leftMouseUp, inside)])
    send(from: start, events: [event(.leftMouseDragged, outside), event(.leftMouseUp, start)])
    let escape = NSEvent.keyEvent(with: .keyDown, location: start, modifierFlags: [],
                                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                  context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                  isARepeat: false, keyCode: 53)!
    send(from: start, events: [event(.leftMouseDragged, outside), escape, event(.leftMouseUp, outside)])
    layout()
    try check(opens.isEmpty && drops.isEmpty, "A cancelled drag opened a note")
    for end in [outside, NSPoint(x: 500, y: -80)] {
        let before = drops.count
        send(from: start, events: [event(.leftMouseDragged, inside), event(.leftMouseDragged, end), event(.leftMouseUp, end)])
        try check(drops.count == before + 1 && drops.last?.0 == note.id &&
                  drops.last?.1 == panel.convertPoint(toScreen: end) && opens.isEmpty, "Drop did not use global coordinates")
    }
    try check(!NSApp.windows.contains { $0.isVisible && $0.ignoresMouseEvents && $0.frame.minX < offscreen + 800 },
              "Drag preview remained on screen")
    try check(button.accessibilityPerformPress() && opens == [note.id], "Accessible row action failed")
    model.showTrash(true)
    layout()
    try check(rows(root).isEmpty, "Trash exposes a draggable note")
    print("PASS native row click targets, ellipsis, drag, cancel, Escape, both sides, AX and trash")
}
#endif

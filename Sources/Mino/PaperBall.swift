import AppKit

/// A folded window uses the first frame of the paper mesh with no ink.
@MainActor
final class PaperBall: NSView {
    var open: (() -> Void)?
    var moved: (() -> Void)?
    private var tint: NSColor?
    private var image: NSImage?
    private var press: (position: CGPoint, frame: CGRect)?
    private var dragging = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        identifier = .init("Mino.PaperBall")
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityHelp("单击摊开便签，拖动可移动纸团")
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func configure(_ color: NSColor) {
        guard color != tint else { return }
        tint = color
        image = PaperCrumple.thumbnail(paper: color, size: Note.ballSize.width)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: CGRect) {
        image?.draw(in: bounds)
    }

    override var acceptsFirstResponder: Bool { !isHidden }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func accessibilityPerformPress() -> Bool {
        guard !isHidden else { return false }
        open?()
        return true
    }

    override func keyDown(with event: NSEvent) {
        if [36, 49, 76].contains(event.keyCode) && !event.isARepeat { open?() }
        else { super.keyDown(with: event) }
    }

    override func mouseDown(with event: NSEvent) {
        guard let window, !isHidden else { return }
        press = (event.screenPoint, window.frame)
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let press, let window, !isHidden else { return }
        let point = event.screenPoint
        let dx = point.x - press.position.x, dy = point.y - press.position.y
        guard dragging || hypot(dx, dy) >= 4 else { return }
        dragging = true
        window.setFrameOrigin(press.frame.offsetBy(dx: dx, dy: dy).origin)
    }

    override func mouseUp(with event: NSEvent) {
        defer { press = nil; dragging = false }
        guard press != nil, !isHidden else { return }
        if dragging {
            if let window, let screen = Monitor.best(for: window.frame) {
                let center = CGPoint(x: window.frame.midX, y: window.frame.midY)
                window.setFrameOrigin(screen.ballFrame(centeredAt: center).origin)
            }
            moved?()
        } else if bounds.contains(convert(event.locationInWindow, from: nil)) {
            open?()
        }
    }
}

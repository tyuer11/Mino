import AppKit

/// The edit is already committed. Move slices of the real TextKit layout so
/// wrapping, strike-through, selection and the hand-drawn checks travel together.
@MainActor
final class ChecklistMotion {
    struct Slice {
        let frame: CGRect
        let offset: CGFloat
        let foreground: Bool

        // A long list may put one endpoint hundreds of rows away. Travel
        // only to the edge of the viewport at the same pace as a short list.
        func position(at progress: CGFloat, in viewport: CGRect) -> CGRect {
            func limit(_ y: CGFloat) -> CGFloat { min(viewport.maxY, max(viewport.minY - frame.height, y)) }
            let from = limit(frame.minY + offset), to = limit(frame.minY)
            return frame.offsetBy(dx: 0, dy: from + (to - from) * progress - frame.minY)
        }
    }

    let slices: [Slice]
    private weak var editor: NoteEditor?
    private var link: CADisplayLink?
    private var start: CFTimeInterval?
    private let duration: CFTimeInterval
    private(set) var progress: CGFloat = 0

    init?(editor: NoteEditor, moves: [[Checklist.Block]], completing: Bool) {
        guard let manager = editor.layoutManager, let storage = editor.textStorage else { return nil }
        let origin = editor.textContainerOrigin.y
        func top(_ index: Int) -> CGFloat {
            let glyph = manager.glyphIndexForCharacter(at: index)
            return origin + manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
        }
        // A strip cut between overlapping prints would carry a torn-off
        // corner of its neighbour. Only animate moves with intact boundaries.
        func splitsPrints(at index: Int) -> Bool {
            guard index > 0, index < storage.length else { return false }
            let image = index + (Checklist.state(in: storage.string as NSString, at: index) == nil ? 0 : 2)
            guard image < storage.length,
                  let attachment = storage.attribute(.attachment, at: image, effectiveRange: nil) as? NoteImageAttachment
            else { return false }
            return (attachment.groupIndex ?? 0) > 0
        }

        var slices: [Slice] = []
        for blocks in moves {
            guard let first = blocks.first, let last = blocks.last,
                  NSMaxRange(last.destination) <= storage.length else { return nil }
            // Recover the old stack from the measured heights in the new one.
            // This also covers a fresh input row inserted by the same Return.
            var oldY = top(first.destination.location)
            for block in blocks.sorted(by: { $0.source < $1.source }) {
                let y = top(block.destination.location)
                let end = NSMaxRange(block.destination)
                guard !splitsPrints(at: block.destination.location), !splitsPrints(at: end) else { return nil }
                let bottom: CGFloat
                if end < storage.length {
                    bottom = top(end)
                } else {
                    let glyph = manager.glyphIndexForCharacter(at: end - 1)
                    // TextKit omits the final paragraph gap. This block had
                    // that gap when another task followed it before the move.
                    let style = storage.attribute(.paragraphStyle, at: end - 1, effectiveRange: nil) as? NSParagraphStyle
                    bottom = origin + manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).maxY
                        + (style?.paragraphSpacing ?? 0)
                }
                let frame = CGRect(x: 0, y: y, width: editor.bounds.width, height: bottom - y)
                slices.append(Slice(frame: frame, offset: oldY - y, foreground: block.completed == completing))
                oldY += frame.height
            }
        }
        guard let distance = slices.map({ abs($0.offset) }).max(), distance > 0 else { return nil }
        self.slices = slices
        self.editor = editor
        duration = min(0.34, 0.24 + Double(distance) * 0.00055)
    }

    func play(on screen: NSScreen) {
        let link = screen.displayLink(target: self, selector: #selector(advance(_:)))
        self.link = link
        link.add(to: .main, forMode: .common)
    }

    @objc private func advance(_ sender: CADisplayLink) {
        guard let editor, editor.window?.isVisible == true, !editor.isHiddenOrHasHiddenAncestor,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { finish(); return }
        guard let start else { self.start = sender.targetTimestamp; return }
        let t = max(0, (sender.targetTimestamp - start) / duration)
        guard t < 1 else { finish(); return }
        progress = t * t * (3 - 2 * t)
        editor.setNeedsDisplay(editor.visibleRect)
    }

    func finish() {
        link?.invalidate()
        link = nil
        guard let editor, editor.checklistMotion === self else { return }
        editor.checklistMotion = nil
        editor.setNeedsDisplay(editor.visibleRect)
    }

    func draw(_ dirty: CGRect, accent: NSColor, paint: (CGRect) -> Void) {
        guard let context = NSGraphicsContext.current?.cgContext, let viewport = editor?.visibleRect
        else { paint(dirty); return }
        func exclude(_ rects: [CGRect]) {
            context.addRect(dirty)
            context.addRects(rects)
            context.clip(using: .evenOdd)
        }

        // The paper stays stationary. Mask out the destination rows, then
        // slide their neighbours behind the lifted task without double ink.
        context.saveGState()
        exclude(slices.map(\.frame))
        paint(dirty)
        context.restoreGState()

        let lift = sin(progress * .pi)
        let foreground = slices.filter(\.foreground).map { $0.position(at: progress, in: viewport) }
        for slice in slices {
            let dx = slice.foreground ? 4 * lift : 0
            let rect = slice.position(at: progress, in: viewport)
            let dy = rect.minY - slice.frame.minY
            let visible = rect.intersection(dirty)
            guard !visible.isEmpty else { continue }
            context.saveGState()
            context.clip(to: visible)
            if slice.foreground {
                accent.withAlphaComponent(0.09 * lift).setFill()
                NSBezierPath(roundedRect: rect.insetBy(dx: 10, dy: 0.5), xRadius: 6, yRadius: 6).fill()
            } else {
                exclude(foreground)
            }
            context.translateBy(x: dx, y: dy)
            paint(visible.offsetBy(dx: -dx, dy: -dy))
            context.restoreGState()
        }
    }
}

extension NoteEditor {
    func animateChecklist(_ moves: [[Checklist.Block]], completing: Bool) {
        guard let window, window.isVisible, let screen = window.screen,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        checklistMotion = ChecklistMotion(editor: self, moves: moves, completing: completing)
        checklistMotion?.play(on: screen)
    }
}

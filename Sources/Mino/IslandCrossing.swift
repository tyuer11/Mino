import AppKit

/// Only the cat needs to leave the handle's bounds. Keep the original
/// window, tracking area and counter in place for the entire crossing.
@MainActor
final class IslandCrossing {
    // Transparent room for the paws and their shadow below the black cap.
    static let depth: CGFloat = 21
    private var panel: Panel?

    func show(over host: NSView, scene: IslandPlay, style: IslandCatStyle) {
        guard scene.crossing, let parent = host.window, parent.isVisible,
              !host.isHiddenOrHasHiddenAncestor, !host.bounds.isEmpty else {
            hide()
            return
        }
        let panel = self.panel ?? Panel()
        self.panel = panel
        if panel.parent !== parent { panel.parent?.removeChildWindow(panel) }
        if panel.level != parent.level { panel.level = parent.level }

        // Fix the window at the maximum depth. Only the drawing changes
        // between frames. Preserve half-point origins on Retina screens.
        let body = parent.convertToScreen(host.convert(host.bounds, to: nil))
        let frame = CGRect(x: body.minX, y: body.minY - Self.depth,
                           width: body.width, height: body.height + Self.depth).integral
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        let canvas = panel.canvas
        canvas.offset = CGPoint(x: body.minX - panel.frame.minX - scene.bounds.minX,
                                y: panel.frame.maxY - body.maxY - scene.bounds.minY)
        canvas.scene = scene
        canvas.style = style
        canvas.needsDisplay = true
        if panel.parent !== parent { parent.addChildWindow(panel, ordered: .above) }
    }

    func hide() {
        guard let panel, panel.canvas.scene != nil else { return }
        panel.canvas.scene = nil
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    static func draw(_ scene: IslandPlay, style: IslandCatStyle, in c: CGContext) {
        guard scene.crossing else { return }
        // Shadow the whole silhouette once so white fur also reads over
        // white windows. All other pixels, including the corners, stay clear.
        c.saveGState()
        c.setShadow(offset: .zero, blur: 2, color: CGColor(gray: 0.02, alpha: 1))
        c.beginTransparencyLayer(in: scene.cat.insetBy(dx: -2, dy: -2), auxiliaryInfo: nil)
        IslandReadout.drawCat(scene, style: style, in: c)
        c.endTransparencyLayer()
        c.restoreGState()
    }

    private final class Panel: DrawerOverlayPanel {
        let canvas = Canvas()
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }

        init() {
            super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                       backing: .buffered, defer: false)
            identifier = .init("Mino.IslandCrossing")
            isOpaque = false
            backgroundColor = .clear
            hasShadow = false
            ignoresMouseEvents = true
            isMovable = false
            isReleasedWhenClosed = false
            isRestorable = false
            hidesOnDeactivate = false
            collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            animationBehavior = .none
            canvas.wantsLayer = true
            canvas.setAccessibilityElement(false)
            contentView = canvas
        }
    }

    private final class Canvas: NSView {
        var offset = CGPoint.zero
        var scene: IslandPlay?
        var style = IslandCatStyle.ginger
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func draw(_ dirtyRect: NSRect) {
            guard let c = NSGraphicsContext.current?.cgContext else { return }
            c.clear(dirtyRect)
            guard let scene else { return }
            c.saveGState()
            c.translateBy(x: offset.x, y: offset.y)
            IslandCrossing.draw(scene, style: style, in: c)
            c.restoreGState()
        }
    }
}

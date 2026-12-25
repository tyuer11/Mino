import AppKit
import QuartzCore
import Metal

@MainActor
extension NoteWindow {
    /// Capture the expanded note before the model changes. A failed commit
    /// drops this closure without ever creating a window or hiding the note.
    func prepareCrumple() -> (() -> Void)? {
        guard let image = paperSnapshot() else { return nil }
        let expanded = frame
        return { [weak self] in
            guard let self, self.isVisible, self.frame.size == Note.ballSize,
                  !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
            self.cancelPaperAnimation()
            // The real note is already a small, draggable ball. Only the
            // snapshot needs the space occupied by the original sheet.
            let panel = CrumplePanel(frame: expanded, owner: self)
            let effect = UnfoldingSheet(frame: CGRect(origin: .zero, size: expanded.size))
            panel.contentView = effect
            let center = CGPoint(x: self.frame.midX, y: self.frame.midY)
            effect.start(image: image, owner: self, ballCenter: center, overlay: panel)
        }
    }

    /// The drop has already positioned and focused the real editor. Only its
    /// presentation is animated. No input, layout or document state is staged.
    func unfoldAtDrop(from ballCenter: CGPoint? = nil) {
        guard let image = paperSnapshot(), let paper = contentView, let host = paper.superview else { return }
        let effect = UnfoldingSheet(frame: paper.frame)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        host.addSubview(effect, positioned: .above, relativeTo: paper)
        effect.start(image: image, owner: self, ballCenter: ballCenter)
    }

    func cancelPaperAnimation() {
        contentView?.superview?.subviews.compactMap { $0 as? UnfoldingSheet }.forEach { $0.finish() }
        childWindows?.compactMap { ($0 as? CrumplePanel)?.contentView as? UnfoldingSheet }.forEach { $0.finish() }
    }

    private func paperSnapshot() -> CGImage? {
        cancelPaperAnimation()
        contentView?.layer?.removeAnimation(forKey: "Mino.newSheet")
        guard isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let paper = contentView, paper.bounds.height >= 160, paper.bounds.width >= 240 else { return nil }
        paper.layoutSubtreeIfNeeded()
        return UnfoldingSheet.image(of: paper)
    }
}

/// A child panel stays in the same Space and stacking position as its note.
/// The editor remains the only window eligible for input and focus.
private final class CrumplePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    init(frame: NSRect, owner: NoteWindow) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        alphaValue = owner.alphaValue
        isReleasedWhenClosed = false
        isRestorable = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        hasShadow = false
        level = owner.level
        collectionBehavior = owner.collectionBehavior.union(.ignoresCycle)
        animationBehavior = .none
    }
}

/// One reversible presentation of the sheet, independent of editor state.
@MainActor
private final class UnfoldingSheet: NSView {
    private static let liveKey = "Mino.unfold.live"
    private var link: CADisplayLink?
    private var renderer: PaperReleaseRenderer?
    private var started: CFTimeInterval = 0
    override func makeBackingLayer() -> CALayer { CAMetalLayer() }
    private weak var live: CALayer?
    private weak var owner: NoteWindow?
    private weak var overlay: CrumplePanel?
    private var ownerFrame = CGRect.zero
    private var monitor: Any?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var acceptsFirstResponder: Bool { false }

    /// Capture only our own AppKit view. Bound the bitmap cost for very large
    /// notes, maintaining native backing resolution for typical paper sizes.
    static func image(of view: NSView) -> CGImage? {
        let size = view.bounds.size
        let scale = min(view.window?.backingScaleFactor ?? 2, sqrt(2_400_000 / (size.width * size.height)))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int((size.width * scale).rounded()),
            pixelsHigh: Int((size.height * scale).rounded()), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        rep.size = size
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.cgImage
    }

    func start(image: CGImage, owner: NoteWindow, ballCenter: CGPoint?, overlay: CrumplePanel? = nil) {
        self.owner = owner
        self.overlay = overlay
        ownerFrame = owner.frame
        // The mesh uses top-left coordinates. A ball near the Dock can be
        // considerably closer to the edge than the final expanded center.
        let sheet = overlay?.frame ?? ownerFrame
        let offset = ballCenter.map { CGPoint(x: $0.x - sheet.midX, y: sheet.midY - $0.y) } ?? .zero
        wantsLayer = true
        setAccessibilityElement(false)
        guard let live = owner.contentView?.layer, let surface = layer as? CAMetalLayer,
              let screen = owner.screen ?? NSScreen.screens.first,
              let renderer = PaperReleaseRenderer(image: image, size: bounds.size, ballOffset: offset) else {
            finish()
            return
        }
        self.renderer = renderer
        surface.device = renderer.device
        surface.pixelFormat = .bgra8Unorm
        surface.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        surface.isOpaque = false
        surface.presentsWithTransaction = true
        surface.contentsScale = owner.backingScaleFactor
        surface.drawableSize = CGSize(width: image.width, height: image.height)
        // Don't conceal the real sheet until Metal has prepared its first frame.
        guard display(overlay == nil ? 0 : 1) else { finish(); return }
        if let overlay { owner.addChildWindow(overlay, ordered: .above) }
        self.live = live
        started = CACurrentMediaTime()
        // An animation, not a model-layer opacity change. It self-expires if
        // rendering pauses or the window leaves the display during a drop.
        let hold = CABasicAnimation(keyPath: "opacity")
        // Keep the folded window's own hit target alive beneath the overlay.
        let opacity: Float = overlay == nil ? 0 : 1 / 255
        hold.fromValue = opacity
        hold.toValue = opacity
        hold.duration = PaperCrumple.duration + 0.06
        live.add(hold, forKey: Self.liveKey)
        let link = screen.displayLink(target: self, selector: #selector(advance(_:)))
        self.link = link
        link.add(to: .main, forMode: .common)

        for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification, NSWindow.willCloseNotification,
                     NSWindow.willMiniaturizeNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(interrupted(_:)), name: name, object: owner)
        }
        if let editor = owner.firstResponder as? NSTextView {
            NotificationCenter.default.addObserver(self, selector: #selector(interrupted(_:)), name: NSText.didChangeNotification, object: editor)
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel]) { [weak self] event in
            if event.window === self?.owner { self?.finish() }
            return event
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + hold.duration) { [weak self] in self?.finish() }
    }

    @objc private func advance(_ sender: CADisplayLink) {
        guard link === sender else { return }
        let t = Float((sender.targetTimestamp - started) / PaperCrumple.duration)
        guard let owner, owner.isVisible, owner.frame == ownerFrame, t < 1,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              display(overlay == nil ? t : 1 - t) else { finish(); return }
    }

    private func display(_ progress: Float) -> Bool {
        guard let surface = layer as? CAMetalLayer, let drawable = surface.nextDrawable(),
              let command = renderer?.frame(progress, target: drawable.texture) else { return false }
        command.commit()
        command.waitUntilScheduled()
        drawable.present()
        return true
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { cleanUp() }
        super.viewWillMove(toWindow: newWindow)
    }

    @objc private func interrupted(_ notification: Notification) {
        if (notification.name == NSWindow.didResizeNotification || notification.name == NSWindow.didMoveNotification),
           owner?.frame == ownerFrame { return }
        finish()
    }

    func finish() {
        let panel = overlay
        cleanUp()
        if let panel {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
            panel.contentView = nil
        } else {
            removeFromSuperview()
        }
    }

    private func cleanUp() {
        link?.invalidate()
        link = nil
        renderer = nil
        NotificationCenter.default.removeObserver(self)
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        live?.removeAnimation(forKey: Self.liveKey)
        live = nil
        owner?.invalidateShadow()
        owner = nil
        overlay = nil
    }

}

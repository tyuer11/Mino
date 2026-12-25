import AppKit
import SwiftUI

extension DrawerPlacement.Kind {
    var label: String {
        switch self {
        case .left: return "左边缘"
        case .right: return "右边缘"
        case .top: return "上边缘"
        case .bottom: return "下边缘"
        case .island: return "顶部灵动岛"
        case .floating: return "自由悬浮"
        }
    }

    var collapseSymbol: String {
        switch self {
        case .left: return "sidebar.left"
        case .right: return "sidebar.right"
        case .top, .island: return "chevron.up"
        case .bottom: return "chevron.down"
        case .floating: return "arrow.down.right.and.arrow.up.left"
        }
    }
}

/// The hit area stays in place while the visible paper handle changes shape.
/// A pointer still on the tab can grab it even after hover opened the list.
@MainActor
final class DrawerTab: NSView {
    var onEnter: (() -> Void)?
    var onExit: (() -> Void)?
    var onClick: (() -> Void)?
    var onPress: ((NSEvent) -> Void)?
    var bright = false { didSet { updateFace() } }
    var dragging = false { didSet { updateFace() } }
    var islandInsets = EdgeInsets() { didSet { updateFace() } }
    func configureIsland(wing: CGFloat, hasCamera: Bool) {
        readout.wing = wing
        readout.hasCamera = hasCamera
    }
    var catStyle: IslandCatStyle {
        get { readout.style }
        set { readout.style = newValue }
    }
    var progress = IslandProgress() {
        didSet {
            readout.progress = progress
            if kind == .island { setAccessibilityValue(progress.description) }
        }
    }
    var kind = DrawerPlacement.Kind.right {
        didSet {
            if kind != oldValue {
                setAccessibilityValue(kind == .island ? progress.description : kind.label)
                layer?.backgroundColor = kind == .island ? nil : NSColor.white.withAlphaComponent(0.008).cgColor
                updateFace()
            }
        }
    }
    var reveal: CGFloat = 0 { didSet { updateOpacity() } }
    private var hot = false { didSet { updateFace() } }
    private var tracking: NSTrackingArea?
    private let face = TabFace()
    private let readout = IslandReadout()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.008).cgColor
        face.wantsLayer = true
        addSubview(face)
        readout.wantsLayer = true
        readout.isHidden = true
        readout.setAccessibilityElement(false)
        addSubview(readout)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("打开便签侧栏")
        setAccessibilityValue(kind.label)
        setAccessibilityHelp("拖动可移动把手，拖至屏幕顶部中央可吸附为灵动岛")
    }
    required init?(coder: NSCoder) { fatalError() }

    var island: DrawerIsland? {
        kind == .island ? DrawerIsland(insets: islandInsets, collapsed: true) : nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if let island, !island.contains(point, in: frame) { return nil }
        return super.hitTest(point) == nil ? nil : self
    }
    override func resetCursorRects() { addCursorRect(island?.body(in: bounds) ?? bounds, cursor: .openHand) }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect,
                                  .activeAlways, .enabledDuringMouseDrag], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hot = true; onEnter?() }
    override func mouseExited(with event: NSEvent) { hot = false; onExit?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onPress?(event) }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }

    override func layout() {
        super.layout()
        face.frame = bounds
        updateFace()
    }

    /// Pass the visible capsule to Metal, not its larger mouse target.
    var capsule: CGRect {
        let extended = (hot || bright || dragging) && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let width: CGFloat = extended ? 7 : 6, length: CGFloat = extended ? 76 : 64
        let size: CGSize
        switch kind {
        case .left, .right: size = CGSize(width: width, height: length)
        case .top, .bottom: size = CGSize(width: length, height: width)
        case .floating: size = CGSize(width: 48, height: 26)
        case .island: return bounds
        }
        return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    private func updateOpacity() {
        // This is the same live cap throughout the transition.
        if kind == .island { face.alphaValue = 1; return }
        let collapsed = max(0, 1 - reveal * 8)
        let hovered = hot ? max(0, (reveal - 0.9) * 10) : 0
        face.alphaValue = max(collapsed, hovered)
    }

    private func updateFace() {
        readout.active = kind == .island
        readout.isHidden = kind != .island
        if let island {
            readout.frame = island.body(in: bounds)
            readout.attentive = hot || dragging
        }
        face.capsule = capsule
        face.kind = kind
        face.islandInsets = islandInsets
        face.active = hot || bright || dragging
        face.needsDisplay = true
        updateOpacity()
    }
}

private final class TabFace: NSView {
    var capsule: CGRect = .zero
    var islandInsets = EdgeInsets()
    var kind = DrawerPlacement.Kind.right
    var active = false

    override func draw(_ dirtyRect: NSRect) {
        if kind == .island {
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            context.saveGState()
            context.translateBy(x: 0, y: bounds.height)
            context.scaleBy(x: 1, y: -1)
            context.setFillColor(NSColor.black.cgColor)
            context.addPath(DrawerIsland(insets: islandInsets, collapsed: true).path(in: bounds).cgPath)
            context.fillPath()
            context.restoreGState()
            return
        }
        let pill = kind == .floating
        let radius = min(capsule.height, capsule.width) / 2
        let path = NSBezierPath(roundedRect: capsule, xRadius: radius, yRadius: radius)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.30)
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.set()
        let edgeColor = active ? Paper.malt.swatchColor : MinoColors(dark: false).panel
        (pill ? NSColor(minoHex: 0x121212) : edgeColor).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
        (pill ? NSColor.white : NSColor.black).withAlphaComponent(active ? 0.38 : 0.22).setStroke()
        path.lineWidth = 0.6
        path.stroke()
        guard pill else { return }

        let tint = active ? Paper.malt.swatchColor : Paper.malt.color(dark: false)
        let image = NSImage(systemSymbolName: "note.text", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))?
            .withSymbolConfiguration(.init(paletteColors: [tint]))
        if let image {
            image.draw(at: CGPoint(x: capsule.minX + 9, y: (bounds.midY - image.size.height / 2).rounded()),
                       from: .zero, operation: .sourceOver, fraction: 1)
        }
        NSColor.white.withAlphaComponent(active ? 0.8 : 0.46).setFill()
        for x in [capsule.maxX - 15, capsule.maxX - 11] {
            for y in [bounds.midY - 4, bounds.midY, bounds.midY + 4] {
                NSBezierPath(ovalIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)).fill()
            }
        }
    }
}

/// The native title target stops short of the Add and Collapse buttons.
struct DrawerTitleDrag: NSViewRepresentable {
    weak var controller: DrawerController?

    func makeNSView(context: Context) -> TitleArea {
        let view = TitleArea()
        view.identifier = .init("Mino.DrawerTitle")
        view.toolTip = "拖动以移动侧栏把手，拖至顶部中央可吸附为灵动岛"
        return view
    }
    func updateNSView(_ view: TitleArea, context: Context) { view.controller = controller }
    final class TitleArea: NSView {
        weak var controller: DrawerController?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseDown(with event: NSEvent) { controller?.trackPlacement(from: event, title: true) }
    }
}

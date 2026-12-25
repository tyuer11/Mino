import AppKit

struct Monitor {
    var name: String
    var area: CGRect
    // A side Dock shifts the usable center away from the physical camera.
    var screenFrame: CGRect? = nil
    var notch: CGRect? = nil

    /// AppKit reports both unobstructed strips in global screen coordinates.
    /// The gap between them can be offset half a point from the screen center.
    static func notchFrame(in frame: CGRect, safeTop: CGFloat, left: CGRect?, right: CGRect?) -> CGRect? {
        guard safeTop > 0, let left, let right, !left.isEmpty, !right.isEmpty,
              left.maxX < right.minX else { return nil }
        let housing = CGRect(x: left.maxX, y: frame.maxY - safeTop,
                             width: right.minX - left.maxX, height: safeTop)
        return frame.contains(housing) ? housing : nil
    }

    private static func usableArea(of screen: NSScreen) -> CGRect {
        // Auto-hiding the menu bar must not put controls behind the notch.
        var area = screen.visibleFrame
        let top = min(area.maxY, screen.frame.maxY - screen.safeAreaInsets.top)
        area.size.height = max(0, top - area.minY)
        return area
    }

    static var all: [Monitor] {
        NSScreen.screens.map { screen in
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            let id = number?.uint32Value ?? 0
            let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue()
            let stableID = uuid.map { CFUUIDCreateString(nil, $0) as String } ?? String(id)
            let notch = notchFrame(in: screen.frame, safeTop: screen.safeAreaInsets.top,
                                   left: screen.auxiliaryTopLeftArea, right: screen.auxiliaryTopRightArea)
            return Monitor(name: stableID, area: usableArea(of: screen), screenFrame: screen.frame, notch: notch)
        }
    }

    static func underPointer() -> Monitor? {
        at(NSEvent.mouseLocation)
    }

    static func at(_ point: NSPoint) -> Monitor? {
        let screens = all
        guard let index = displayIndex(at: point, in: displayBounds), screens.indices.contains(index) else { return nil }
        return screens[index]
    }

    static var displayBounds: [(frame: CGRect, area: CGRect)] {
        NSScreen.screens.map { (frame: $0.frame, area: usableArea(of: $0)) }
    }

    static func displayIndex(at point: NSPoint, in displays: [(frame: CGRect, area: CGRect)]) -> Int? {
        // Use the physical display even when the drop hits its menu bar or Dock.
        if let i = displays.firstIndex(where: { $0.frame.contains(point) }) { return i }
        func distance(_ area: CGRect) -> CGFloat {
            let x = min(area.maxX, max(area.minX, point.x))
            let y = min(area.maxY, max(area.minY, point.y))
            return hypot(point.x - x, point.y - y)
        }
        return displays.indices.min { distance(displays[$0].area) < distance(displays[$1].area) }
    }

    func dropped(at point: NSPoint, restoring previous: Placement?) -> Placement {
        placement(Self.landing(at: point, restoring: previous, in: area))
    }

    private static func landing(at point: NSPoint, restoring previous: Placement?, in area: CGRect) -> CGRect {
        let size = expandedSize(for: previous, in: area)
        return constrained(dropFrame(at: point, size: size), in: area)
    }

    /// The ball is much smaller than the final sheet. Once outside the sidebar,
    /// show its actual landing center even when the pointer is over the Dock.
    /// Ease any necessary correction in *before* crossing the sidebar boundary.
    static func previewCenter(at point: NSPoint, restoring previous: Placement?,
                              in area: CGRect, sidebar: CGRect) -> NSPoint {
        let target = landing(at: point, restoring: previous, in: area)
        let depth = min(point.x - sidebar.minX, sidebar.maxX - point.x,
                        point.y - sidebar.minY, sidebar.maxY - point.y)
        let t = min(1, max(0, depth / 72))
        let follow = t * t * (3 - 2 * t)
        return NSPoint(x: target.midX + (point.x - target.midX) * follow,
                       y: target.midY + (point.y - target.midY) * follow)
    }

    static func dropFrame(at point: NSPoint, size: NSSize) -> CGRect {
        CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
               width: size.width, height: size.height)
    }

    static func best(for frame: CGRect) -> Monitor? {
        func overlap(_ display: Monitor) -> CGFloat {
            let common = display.area.intersection(frame)
            return common.width * common.height
        }
        return all.max { overlap($0) < overlap($1) }
    }

    func placement(_ frame: CGRect) -> Placement {
        Placement(display: name, x: frame.minX - area.minX, y: area.maxY - frame.maxY,
                  width: frame.width, height: frame.height)
    }

    // A ball can sit closer to the edge than a full sheet. Store its center
    // via a virtual expanded frame and constrain only what is being shown.
    func placement(ofBall frame: CGRect, restoring previous: Placement?) -> Placement {
        let size = CGSize(width: previous?.width ?? 320, height: previous?.height ?? 240)
        return placement(Self.dropFrame(at: CGPoint(x: frame.midX, y: frame.midY), size: size))
    }

    func ballFrame(centeredAt center: CGPoint) -> CGRect {
        Self.constrained(Self.dropFrame(at: center, size: Note.ballSize), in: area)
    }

    private static func expandedSize(for p: Placement?, in area: CGRect) -> CGSize {
        CGSize(width: min(max(p?.width ?? 320, 240), area.width),
               height: min(max(p?.height ?? 240, 160), area.height))
    }

    private static func constrained(_ rect: CGRect, in area: CGRect) -> CGRect {
        CGRect(x: min(max(area.minX, rect.minX), area.maxX - rect.width).rounded(),
               y: min(max(area.minY, rect.minY), area.maxY - rect.height).rounded(),
               width: rect.width, height: rect.height)
    }

    func frame(for p: Placement?, folded: Bool) -> CGRect {
        let size = Self.expandedSize(for: p, in: area)
        let w = folded ? (p?.width ?? size.width) : size.width
        let h = folded ? (p?.height ?? size.height) : size.height
        let x = area.minX + (p?.x ?? (area.width - w) / 2)
        let y = area.maxY - (p?.y ?? (area.height - h) / 2) - h
        if folded {
            let center = CGPoint(x: x + w / 2, y: y + h / 2)
            return ballFrame(centeredAt: center)
        }
        return Self.constrained(CGRect(x: x, y: y, width: w, height: h), in: area)
    }

    /// Prefer a nearby clear sheet. If a small desktop is full, keep the
    /// insertion point and controls clear of floating notes first.
    func newFrame(avoiding windows: [(frame: CGRect, pinned: Bool)]) -> CGRect {
        let center = frame(for: nil, folded: false)
        guard !windows.isEmpty else { return center }
        var best = center
        var score: CGFloat = .greatestFiniteMagnitude
        let dx: [CGFloat] = [0, 1, -1, 2, -2, 3, -3, 4, -4]
        func inspect(_ x: CGFloat, _ y: CGFloat) {
            let r = frame(for: placement(center.offsetBy(dx: x, dy: y)), folded: false)
            let header = CGRect(x: r.minX, y: r.maxY - 75, width: r.width, height: 75)
            // Prefer an adjacent sheet within the same reading line.
            var cost = hypot(x, y * 1.45)
            for window in windows {
                let overlap = r.insetBy(dx: -7, dy: -7).intersection(window.frame)
                cost += overlap.width * overlap.height * (window.pinned ? 1 : 0.03)
                if window.pinned && header.intersects(window.frame) { cost += 1_000_000 }
                if abs(r.minX - window.frame.minX) < 20 && abs(r.maxY - window.frame.maxY) < 20 { cost += 50_000 }
            }
            if cost < score { score = cost; best = r }
        }
        for i in dx {
            for j in dx { inspect(i * 338, j * 258) }
            inspect(i * 30, -i * 32)
        }
        // Once the grid fills up, cascade across the remaining positions
        // rather than repeatedly reusing exactly the same rectangle.
        if score > 2_000 {
            for i in 1...min(32, windows.count + 3) {
                let distance = CGFloat(i)
                inspect((distance * 32).truncatingRemainder(dividingBy: max(1, area.width - 320)) - center.minX + area.minX,
                        center.minY - area.minY - (distance * 36).truncatingRemainder(dividingBy: max(1, area.height - 240)))
            }
        }
        for window in windows where window.pinned {
            inspect(window.frame.maxX - center.minX + 18, 0)
            inspect(window.frame.minX - center.maxX - 18, 0)
            // If only a narrow horizontal gap is free, align the title
            // and first line with its edges, without a decorative margin.
            inspect(0, window.frame.minY - center.maxY)
            inspect(0, window.frame.maxY + 75 - center.maxY)
            inspect(0, window.frame.maxY - center.minY + 18)
            inspect(0, window.frame.minY - center.maxY - 18)
        }
        return best
    }
}

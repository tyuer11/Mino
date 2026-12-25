import Foundation

/// Keep the handle's center relative to its display, independent of the sheet
/// size and the current arrangement of desktops in global AppKit coordinates.
struct DrawerPlacement: Codable, Equatable {
    // The cat's home and the counter keep their size on either side of the
    // camera, or of the open space on a display without a camera housing.
    static let islandWingWidth: CGFloat = 66

    enum Kind: String, Codable {
        case left, right, top, bottom, island, floating

        var size: CGSize {
            switch self {
            case .left, .right: return CGSize(width: 16, height: 96)
            case .top, .bottom: return CGSize(width: 96, height: 16)
            case .island: return CGSize(width: 260, height: 26)
            case .floating: return CGSize(width: 56, height: 32)
            }
        }
    }

    struct Layout: Equatable {
        let kind: Kind
        let handle: CGRect
        let sheet: CGRect
        let display: String
        let area: CGRect
        let topInset: CGFloat
        // Width of each end of the island, excluding the shoulders.
        var islandWingWidth: CGFloat = 0
        var hasCamera = false
        var opensRight: Bool { handle.midX <= area.midX }

        // Decide once per opening. Filtering a list must not move the footer
        // or pull the sheet out from under the pointer.
        func sheet(fitting rows: Int) -> CGRect {
            guard kind == .island else { return sheet }
            // Header, search, footer and margins, plus 64pt rows and 2pt gaps.
            // Reserve space for the illustration when the list is empty.
            let content = rows == 0 ? 324 : max(256, 164 + 66 * CGFloat(min(rows, 6)))
            let height = min(sheet.height, content + topInset)
            return CGRect(x: sheet.minX, y: sheet.maxY - height, width: sheet.width, height: height)
        }
    }

    let kind: Kind
    let display: String?
    private let x: CGFloat
    private let y: CGFloat

    // Edge presets follow the primary display. The island prefers a camera.
    static func edge(left: Bool) -> Self {
        Self(kind: left ? .left : .right, display: nil, x: left ? 0 : 1, y: 0.5)
    }
    static let island = Self(kind: .island, display: nil, x: 0.5, y: 1)

    static func dropped(at center: CGPoint, on monitor: Monitor, pointer: CGPoint? = nil) -> Self {
        let area = monitor.area
        // The user can grab either end of a long handle. Snap under the pointer,
        // but preserve the grab offset along the edge and while floating.
        let point = pointer ?? center
        let left = max(0, point.x - area.minX), right = max(0, area.maxX - point.x)
        let bottom = max(0, point.y - area.minY), top = max(0, area.maxY - point.y)
        if top <= 40 {
            let handle = islandLayout(on: monitor).handle
            if abs(point.x - handle.midX) <= max(80, handle.width / 2) {
                return Self(kind: .island, display: monitor.name, x: 0.5, y: 1)
            }
        }
        let kind: Kind
        if min(left, right, top, bottom) > 18 {
            kind = .floating
        } else if min(left, right) <= min(top, bottom) {
            kind = left < right ? .left : .right
        } else {
            kind = top < bottom ? .top : .bottom
        }
        // Rotating or shortening the handle should never strand the mouse
        // outside the new shape, even if it started on the very end of a bar.
        let dx = kind.size.width / 2 - 6, dy = kind.size.height / 2 - 6
        let cx = min(point.x + dx, max(point.x - dx, center.x))
        let cy = min(point.y + dy, max(point.y - dy, center.y))
        let x = min(1, max(0, (cx - area.minX) / max(area.width, 1)))
        let y = min(1, max(0, (cy - area.minY) / max(area.height, 1)))
        return Self(kind: kind, display: monitor.name, x: x, y: y)
    }

    func monitor(in monitors: [Monitor]) -> Monitor? {
        // A disconnected display may return. Resolve a usable fallback without
        // overwriting its saved identifier or its display-relative position.
        if kind == .island, display == nil,
           let camera = monitors.first(where: { $0.notch != nil && !$0.area.isEmpty }) {
            return camera
        }
        return monitors.first { $0.name == display && !$0.area.isEmpty } ?? monitors.first { !$0.area.isEmpty }
    }

    func layout(in monitors: [Monitor]) -> Layout? {
        guard let monitor = monitor(in: monitors) else { return nil }
        let area = monitor.area
        var center = CGPoint(x: area.minX + area.width * x, y: area.minY + area.height * y)
        switch kind {
        case .left: center.x = area.minX
        case .right: center.x = area.maxX
        case .top: center.y = area.maxY
        case .bottom: center.y = area.minY
        case .island: return Self.islandLayout(on: monitor)
        case .floating: break
        }
        let handle = Self.fit(kind.size, centeredAt: center, in: area)
        let sheet = sheetFrame(beside: handle, in: area)
        return Layout(kind: kind, handle: handle, sheet: sheet, display: monitor.name, area: area, topInset: 0)
    }

    private static func islandLayout(on monitor: Monitor) -> Layout {
        let area = monitor.area
        let screen = monitor.screenFrame ?? area
        let notch = monitor.notch
        let top = monitor.screenFrame?.maxY ?? notch?.maxY ?? area.maxY
        let midX = notch?.midX ?? screen.midX
        // Use this display's menu bar, even if it isn't the primary screen.
        // An auto-hidden bar may leave just a hairline along the top.
        let menuHeight = top - area.maxY
        let bar = menuHeight >= 20 ? menuHeight : Kind.island.size.height
        let h = min(screen.height, notch.map { $0.height + 3 } ?? bar)
        // Leave clearance above the title for the cat passing below the camera.
        let inset = max(notch == nil ? h : h + 10, menuHeight)
        let width = min(320, area.width)
        let height = min(560 + inset, max(1, top - area.minY - 14))
        let origin = min(area.maxX - width, max(area.minX, midX - width / 2))
        let sheet = CGRect(x: origin, y: top - height, width: width, height: height)

        // On a small external screen, leave more of the menu bar available.
        // The entire handle must fit behind the opened sheet on either side.
        let room = max(0, min(midX - sheet.minX, sheet.maxX - midX))
        let w: CGFloat
        if let notch {
            w = max(notch.width, min(notch.width + 2 * islandWingWidth, 2 * room))
        } else {
            w = min(Kind.island.size.width, max(192, 2 * floor(screen.width / 10)), 2 * room)
        }
        let wing = min(islandWingWidth, (w - (notch?.width ?? 0)) / 2)
        let handle = CGRect(x: midX - w / 2, y: top - h, width: w, height: h)
        return Layout(kind: .island, handle: handle, sheet: sheet,
                      display: monitor.name, area: area, topInset: inset,
                      islandWingWidth: wing, hasCamera: notch != nil)
    }

    private func sheetFrame(beside handle: CGRect, in area: CGRect) -> CGRect {
        let gap: CGFloat = kind == .floating ? 6 : 2
        let left = handle.minX - area.minX, right = area.maxX - handle.maxX
        let below = handle.minY - area.minY, above = area.maxY - handle.maxY
        // Prefer the roomier side when floating. On narrow displays the list
        // can scroll vertically above/below the handle without hiding it.
        let vertical = kind == .top || kind == .bottom ||
            (kind == .floating && max(left, right) < 320 + gap && max(above, below) >= 280 + gap)
        var center = CGPoint(x: handle.midX, y: handle.midY)
        var size = CGSize(width: 320, height: 560)
        if vertical {
            let room = max(above, below) - gap
            size.height = min(size.height, max(1, room - 12))
            center.y = below >= above ? handle.minY - gap - size.height / 2
                                      : handle.maxY + gap + size.height / 2
            let inset = min(10, max(0, (area.width - size.width) / 2))
            return Self.fit(size, centeredAt: center, in: area.insetBy(dx: inset, dy: 0))
        }
        center.x = right >= left ? handle.maxX + gap + size.width / 2
                                 : handle.minX - gap - size.width / 2
        let inset = min(16, area.height / 8)
        return Self.fit(size, centeredAt: center, in: area.insetBy(dx: 0, dy: inset))
    }

    private static func fit(_ size: CGSize, centeredAt point: CGPoint, in area: CGRect) -> CGRect {
        let width = min(size.width, area.width), height = min(size.height, area.height)
        let x = min(area.maxX - width, max(area.minX, (point.x - width / 2).rounded()))
        let y = min(area.maxY - height, max(area.minY, (point.y - height / 2).rounded()))
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

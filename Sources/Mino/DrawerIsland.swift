import SwiftUI

extension DrawerPlacement.Layout {
    // Expand only the window, leaving the list and the camera precisely
    // centered. AppKit rounds window origins to points, even on Retina.
    private func insets(for body: CGRect, shoulder: CGFloat) -> EdgeInsets {
        guard kind == .island else { return EdgeInsets() }
        let r = max(0, min(shoulder, body.minX - area.minX, area.maxX - body.maxX))
        let left = floor(body.minX - r), right = ceil(body.maxX + r)
        return EdgeInsets(top: 0, leading: body.minX - left, bottom: 0, trailing: right - body.maxX)
    }

    private func window(_ body: CGRect, padding: EdgeInsets) -> CGRect {
        CGRect(x: body.minX - padding.leading, y: body.minY,
               width: body.width + padding.leading + padding.trailing, height: body.height)
    }

    var handleInsets: EdgeInsets { insets(for: handle, shoulder: 5) }
    var islandInsets: EdgeInsets { insets(for: sheet, shoulder: 16) }

    var handleWindow: CGRect { window(handle, padding: handleInsets) }
    func sheetWindow(fitting rows: Int) -> CGRect { window(sheet(fitting: rows), padding: islandInsets) }
}

/// The notch and the open sheet meet the bezel tangentially. Both native
/// views and the Metal transition use the same two pairs of circular arcs.
struct DrawerIsland: Shape {
    let insets: EdgeInsets
    var collapsed = false

    func body(in rect: CGRect) -> CGRect {
        CGRect(x: rect.minX + insets.leading, y: rect.minY,
               width: max(0, rect.width - insets.leading - insets.trailing), height: rect.height)
    }

    func shoulder(in rect: CGRect) -> CGFloat {
        min(insets.leading, insets.trailing, rect.height / 2)
    }

    func bottomRadius(in rect: CGRect) -> CGFloat {
        min(collapsed ? 9 : 20, rect.height - shoulder(in: rect), body(in: rect).width / 2)
    }

    func path(in rect: CGRect) -> Path {
        let bounds = body(in: rect)
        let left = bounds.minX, right = bounds.maxX, top = bounds.minY, bottom = bounds.maxY
        let a = shoulder(in: rect), b = bottomRadius(in: rect)
        var path = Path()
        path.move(to: CGPoint(x: left - a, y: top))
        path.addArc(tangent1End: CGPoint(x: left, y: top), tangent2End: CGPoint(x: left, y: top + a), radius: a)
        path.addArc(tangent1End: CGPoint(x: left, y: bottom), tangent2End: CGPoint(x: left + b, y: bottom), radius: b)
        path.addArc(tangent1End: CGPoint(x: right, y: bottom), tangent2End: CGPoint(x: right, y: bottom - b), radius: b)
        path.addArc(tangent1End: CGPoint(x: right, y: top), tangent2End: CGPoint(x: right + a, y: top), radius: a)
        path.closeSubpath()
        return path
    }

    // Convert from AppKit's bottom-left coordinates. In particular the
    // topmost mouse position is valid, unlike CGRect.contains at maxY.
    func contains(_ point: CGPoint, in frame: CGRect) -> Bool {
        let local = CGPoint(x: point.x - frame.minX, y: frame.maxY - point.y)
        let rect = CGRect(origin: .zero, size: frame.size)
        guard rect.contains(local) else { return false }
        if local.y == 0 {
            let body = body(in: rect)
            let radius = shoulder(in: rect)
            return local.x >= body.minX - radius && local.x < body.maxX + radius
        }
        if local.y >= shoulder(in: rect), local.y <= rect.height - bottomRadius(in: rect) {
            return body(in: rect).contains(local)
        }
        return path(in: rect).contains(local)
    }
}

#if MINO_TEST
import Foundation

func testDrawerPlacement() throws {
    // A left Dock shifts the usable midpoint away from the screen center.
    let main = Monitor(name: "main", area: CGRect(x: 80, y: 0, width: 1360, height: 866),
                       screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900))
    let other = Monitor(name: "other", area: CGRect(x: -1600, y: -500, width: 1600, height: 900))
    let screens = [main, other]
    precondition(DrawerPlacement.edge(left: true).layout(in: []) == nil)
    for left in [false, true] {
        let layout = DrawerPlacement.edge(left: left).layout(in: screens)!
        precondition(layout.opensRight == left && layout.display == main.name)
        precondition(layout.handle.size == CGSize(width: 16, height: 96))
        precondition(layout.sheet.size == CGSize(width: 320, height: 560))
        precondition(layout.sheet(fitting: 1) == layout.sheet)
        precondition(layout.sheetWindow(fitting: 1) == layout.sheet && layout.handleWindow == layout.handle)
        precondition(layout.handle.midY == main.area.midY && layout.sheet.midY == main.area.midY)
        if left {
            precondition(layout.handle.minX == main.area.minX && layout.sheet.minX == layout.handle.maxX + 2)
        } else {
            precondition(layout.handle.maxX == main.area.maxX && layout.sheet.maxX == layout.handle.minX - 2)
        }
    }

    func release(_ x: CGFloat, _ y: CGFloat) -> DrawerPlacement.Layout {
        DrawerPlacement.dropped(at: CGPoint(x: x, y: y), on: main).layout(in: screens)!
    }
    let top = release(430, 864), bottom = release(884, 2)
    precondition(top.kind == .top && top.handle.midX == 430 && top.handle.maxY == main.area.maxY)
    precondition(top.sheet.maxY + 2 == top.handle.minY && top.sheet.midX == 430)
    precondition(bottom.kind == .bottom && bottom.handle.midX == 884 && bottom.handle.minY == main.area.minY)
    precondition(bottom.sheet.minY == bottom.handle.maxY + 2 && bottom.sheet.midX == 884)
    let island = release(757, 899)
    precondition(island == DrawerPlacement.island.layout(in: screens))
    precondition(island.kind == .island && island.handle.size == CGSize(width: 260, height: 34))
    precondition(!island.hasCamera && island.islandWingWidth == 66)
    precondition(island.handle.midX == 720 && island.handle.maxY == 900)
    precondition(island.sheet.maxY == island.handle.maxY && island.sheet.midX == 720)
    precondition(island.topInset == 34 && island.sheet.height == 560 + island.topInset)
    precondition(island.handleWindow == island.handle.insetBy(dx: -5, dy: 0))
    precondition(island.sheetWindow(fitting: 1) == island.sheet(fitting: 1).insetBy(dx: -16, dy: 0))

    // The external display's menu and Dock can differ from the built-in ones.
    let external = Monitor(name: "external", area: CGRect(x: 0, y: 78, width: 2560, height: 1332),
                           screenFrame: CGRect(x: 0, y: 0, width: 2560, height: 1440))
    let desk = DrawerPlacement.island.layout(in: [external])!
    precondition(!desk.hasCamera && desk.handle == CGRect(x: 1150, y: 1410, width: 260, height: 30))
    precondition(desk.islandWingWidth == 66 && desk.topInset == 30)
    for x in [desk.handle.minX + 1, desk.handle.maxX - 1] {
        let snapped = DrawerPlacement.dropped(at: CGPoint(x: x, y: 1425), on: external)
        precondition(snapped.layout(in: [main, external]) == desk)
    }
    for menu: CGFloat in [0, 1, 22, 23, 24, 30, 33] {
        let screen = Monitor(name: "compact", area: CGRect(x: -1024, y: 20, width: 1024, height: 768 - menu),
                             screenFrame: CGRect(x: -1024, y: 20, width: 1024, height: 768))
        let compact = DrawerPlacement.island.layout(in: [screen])!
        precondition(compact.handle.width == 204 && compact.islandWingWidth == 66)
        precondition(compact.handle.maxY == 788 && compact.handle.height == (menu < 20 ? 26 : menu))
        precondition(compact.topInset == compact.handle.height && !compact.hasCamera)
    }

    // A built-in display to the left of the primary monitor. The 179pt
    // camera is slightly off-center and extends beyond the normal snap zone.
    let frame = CGRect(x: -1470, y: 264, width: 1470, height: 956)
    let lhs = CGRect(x: -1470, y: 1188, width: 646, height: 32)
    let rhs = CGRect(x: -645, y: 1188, width: 645, height: 32)
    let camera = Monitor.notchFrame(in: frame, safeTop: 32, left: lhs, right: rhs)
    precondition(camera == CGRect(x: -824, y: 1188, width: 179, height: 32))
    precondition(Monitor.notchFrame(in: frame, safeTop: 0, left: lhs, right: rhs) == nil)
    precondition(Monitor.notchFrame(in: frame, safeTop: 32, left: nil, right: rhs) == nil)
    let laptop = Monitor(name: "built-in", area: CGRect(x: -1470, y: 264, width: 1470, height: 924),
                         screenFrame: frame, notch: camera)
    let both = [main, laptop]
    let cap = DrawerPlacement.island.layout(in: both)!
    precondition(cap.hasCamera && cap.display == laptop.name && cap.topInset == 45)
    precondition(cap.handle == CGRect(x: -890, y: 1185, width: 311, height: 35))
    precondition(cap.islandWingWidth == 66 && cap.handle.minX + cap.islandWingWidth == lhs.maxX)
    precondition(cap.handle.maxX - cap.islandWingWidth == rhs.minX)
    precondition(cap.sheet == CGRect(x: -894.5, y: 615, width: 320, height: 605))
    precondition(cap.handleWindow == cap.handle.insetBy(dx: -5, dy: 0))
    precondition(cap.sheetWindow(fitting: 6) == CGRect(x: -911, y: 615, width: 353, height: 605))
    let tab = DrawerIsland(insets: cap.handleInsets, collapsed: true)
    let page = DrawerIsland(insets: cap.islandInsets)
    precondition(tab.body(in: cap.handleWindow) == cap.handle)
    for (shape, window) in [(tab, cap.handleWindow), (page, cap.sheetWindow(fitting: 6))] {
        let body = shape.body(in: window)
        for x in [body.minX - 1, body.maxX + 1] {
            precondition(shape.contains(CGPoint(x: x, y: window.maxY), in: window))
            precondition(shape.contains(CGPoint(x: x, y: window.maxY - 1), in: window))
            precondition(!shape.contains(CGPoint(x: x, y: window.midY), in: window))
        }
    }
    precondition(cap.sheet.midX == cap.handle.midX && cap.sheet.maxY == frame.maxY)
    precondition(cap.sheet(fitting: 1).height < cap.sheet(fitting: 2).height)
    precondition(cap.sheet(fitting: 6) == cap.sheet && cap.sheet(fitting: 100) == cap.sheet)
    for count in 0...6 {
        let fitted = cap.sheet(fitting: count)
        precondition(page.body(in: cap.sheetWindow(fitting: count)) == fitted)
        precondition(fitted.maxY == frame.maxY && fitted.midX == cap.handle.midX)
        let titleTop = fitted.maxY - cap.topInset - 14
        precondition(cap.handle.minY - 21 - titleTop >= 3)
        precondition(fitted.height - cap.topInset >= 152 + 66 * CGFloat(count))
    }
    for x in [cap.handle.minX + 1, lhs.maxX, rhs.minX - 1, cap.handle.maxX - 1] {
        precondition(tab.contains(CGPoint(x: x, y: cap.handle.midY), in: cap.handleWindow))
        let snapped = DrawerPlacement.dropped(at: CGPoint(x: x, y: 1198), on: laptop)
        precondition(snapped.layout(in: both) == cap)
        precondition(snapped.layout(in: [main]) == island)
        precondition(snapped.layout(in: both) == cap)
    }
    let manual = DrawerPlacement.dropped(at: CGPoint(x: 720, y: 895), on: main)
    precondition(manual.layout(in: [laptop, main]) == island)
    precondition(DrawerPlacement.island.layout(in: [other])?.topInset == 26)
    var tallMenu = laptop
    tallMenu.area.size.height -= 12
    precondition(DrawerPlacement.island.layout(in: [tallMenu])?.topInset == 45)
    tallMenu.area.size.height -= 4
    precondition(DrawerPlacement.island.layout(in: [tallMenu])?.topInset == 48)
    let free = release(720, 780)
    precondition(free.kind == .floating && free.handle.midY == 780 && free.handle.midX == 720)
    precondition(free.sheet.minX > free.handle.maxX)
    let low = release(1214, 96)
    precondition(!low.opensRight && low.handle.midY == 96 && low.sheet.maxX < low.handle.minX)
    precondition(low.sheet.minY < low.handle.midY && low.sheet.maxY > low.handle.midY)

    // Grabbing the far end of the horizontal pill should still let it dock.
    let grabbed = DrawerPlacement.dropped(at: CGPoint(x: 1410, y: 212), on: main,
                                          pointer: CGPoint(x: 1438, y: 221)).layout(in: screens)!
    precondition(grabbed.kind == .right && grabbed.handle.midY == 212)
    let grip = CGPoint(x: 618, y: 355)
    let shorter = DrawerPlacement.dropped(at: CGPoint(x: 618, y: 401), on: main, pointer: grip)
    precondition(shorter.layout(in: screens)!.handle.contains(grip))
    // A press in either wing can be more than 100pt from the camera center.
    for direction: CGFloat in [-1, 1] {
        let offset = direction * (cap.handle.width - cap.islandWingWidth) / 2
        let dragged = DrawerPlacement.dropped(at: CGPoint(x: grip.x + offset, y: grip.y), on: main, pointer: grip)
        precondition(dragged.kind == .floating && dragged.layout(in: screens)!.handle.contains(grip))
    }
    let saved = DrawerPlacement.dropped(at: CGPoint(x: -1200, y: -275), on: other)
    let data = try JSONEncoder().encode(saved)
    let restored = try JSONDecoder().decode(DrawerPlacement.self, from: data)
    precondition(restored == saved && restored.display == other.name)
    precondition(restored.layout(in: [main])?.display == main.name)
    let reconnected = restored.layout(in: screens)!
    precondition(reconnected.handle.midX == -1200 && reconnected.handle.midY == -275)
    let changed = Monitor(name: "other", area: CGRect(x: 1440, y: 80, width: 1200, height: 800))
    let shifted = restored.layout(in: [changed, main])!
    precondition(shifted.handle.midX == 1740 && shifted.handle.midY == 280)

    // Sweep corners, edges, narrow displays and points inside system-reserved areas.
    let narrow = Monitor(name: "narrow", area: CGRect(x: -600, y: 600, width: 600, height: 800))
    let small = Monitor(name: "small", area: CGRect(x: 0, y: 0, width: 340, height: 400))
    let tiny = Monitor(name: "tiny", area: CGRect(x: -250, y: 0, width: 250, height: 368),
                       screenFrame: CGRect(x: -250, y: 0, width: 250, height: 400),
                       notch: CGRect(x: -215, y: 368, width: 180, height: 32))
    let limited = DrawerPlacement.island.layout(in: [tiny])!
    precondition(limited.islandWingWidth == 35 && limited.handle.width == 250)
    precondition(limited.handle.minX + limited.islandWingWidth == tiny.notch?.minX)
    precondition(limited.handle.maxX - limited.islandWingWidth == tiny.notch?.maxX)
    precondition(limited.sheetWindow(fitting: 1).contains(limited.handleWindow))
    // A wide housing can also limit the wings when the sheet is a full 320pt.
    var wideCamera = laptop
    wideCamera.notch = CGRect(x: -835, y: 1188, width: 200, height: 32)
    let full = DrawerPlacement.island.layout(in: [wideCamera])!
    precondition(full.islandWingWidth == 60 && full.handle.width == full.sheet.width)
    precondition(full.sheetWindow(fitting: 1).contains(full.handleWindow))
    for monitor in [main, other, narrow, small, laptop] {
        let area = monitor.area
        for x in [area.minX - 20, area.minX + 4, area.midX, area.maxX - 4, area.maxX + 20] {
            for y in [area.minY - 30, area.minY + 12, area.midY, area.maxY - 12, area.maxY + 30] {
                let placement = DrawerPlacement.dropped(at: CGPoint(x: x, y: y), on: monitor)
                let layout = placement.layout(in: [monitor])!
                if layout.kind == .island {
                    let physical = monitor.screenFrame ?? area
                    precondition(physical.contains(layout.handle) && physical.contains(layout.sheet))
                    precondition(physical.contains(layout.handleWindow) && physical.contains(layout.sheetWindow(fitting: 6)))
                    precondition(layout.handle.maxY == physical.maxY && layout.sheet.maxY == physical.maxY)
                    precondition(layout.sheet.maxY - layout.topInset <= layout.handle.minY)
                    precondition(layout.sheetWindow(fitting: 1).contains(layout.handleWindow))
                    precondition(layout.sheet.maxY - layout.topInset <= area.maxY)
                    precondition(layout.sheet.minY >= area.minY && layout.sheet.height > layout.topInset)
                    continue
                }
                precondition(layout.topInset == 0 && area.contains(layout.handle) && area.contains(layout.sheet))
                if monitor.name != small.name || layout.kind != .floating {
                    precondition(!layout.handle.intersects(layout.sheet))
                }
            }
        }
    }
    print("PASS drawer edges, floating, island wings, camera clearance, grab offset, reconnect and screen bounds")
}
#endif

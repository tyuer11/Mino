#if MINO_TEST
import AppKit

private struct HandleError: Error, CustomStringConvertible {
    let description: String
    init(_ reason: String) { description = "Drawer handle: " + reason }
}

@MainActor
func testDrawerHandle() throws {
    try testIslandPlay()
    guard let screen = Monitor.all.first else { throw HandleError("No display") }
    let actions = DrawerActions(create: {}, open: { _ in }, more: { _, _ in }, hideAll: {},
                                restoreAll: {}, restoreTrash: { _ in }, erase: { _ in }, emptyTrash: {}, settings: {})
    let existing = Set(NSApp.windows.map(ObjectIdentifier.init))
    var committed = [DrawerPlacement]()
    var pointer = CGPoint.zero
    var held = false
    let drawer = DrawerController(actions: actions, onMove: { committed.append($0) },
                                  pointer: { pointer }, buttonHeld: { held })
    let windows = NSApp.windows.filter { !existing.contains(ObjectIdentifier($0)) }
    guard let panel = windows.first(where: { $0.title == "Mino · 便签" }),
          let host = panel.contentView,
          let handle = windows.first(where: { $0.identifier?.rawValue == "Mino.DrawerHandle" }),
          let tab = handle.contentView as? DrawerTab else { throw HandleError("Missing window") }
    defer { drawer.hide(); handle.orderOut(nil) }
    let notes = [Note(text: "约稿", isDraft: false)]
    drawer.update(notes: notes, placement: .edge(left: false), hover: true)
    func settle(_ duration: Double = 0.47) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: duration))
    }
    // Route events only within the test process, including while the window
    // physically moves under the pointer between drag and release.
    func gesture(in window: NSWindow, start: CGPoint, end: CGPoint, cancel: Bool = false) {
        func mouse(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: window.convertPoint(fromScreen: p),
                               modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                               clickCount: 1, pressure: 1)!
        }
        pointer = end
        if cancel {
            let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                          windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                                          charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
            NSApp.postEvent(escape, atStart: true)
        } else {
            NSApp.postEvent(mouse(.leftMouseUp, end), atStart: true)
        }
        if start != end { NSApp.postEvent(mouse(.leftMouseDragged, end), atStart: true) }
        window.sendEvent(mouse(.leftMouseDown, start))
    }
    func move(to target: CGPoint, cancel: Bool = false) {
        gesture(in: handle, start: CGPoint(x: handle.frame.midX, y: handle.frame.midY), end: target, cancel: cancel)
    }
    let free = CGPoint(x: screen.area.midX.rounded(), y: screen.area.midY.rounded())
    let island = CGPoint(x: (screen.screenFrame ?? screen.area).midX, y: screen.area.maxY - 4)
    move(to: free)
    let first = handle.frame
    settle(0.24)
    guard committed.count == 1, drawer.placement.kind == .floating, tab.kind == .floating,
          first.contains(free), !panel.isVisible else { throw HandleError("Drag opened or misplaced the list") }
    move(to: island, cancel: true)
    guard handle.frame == first, committed.count == 1 else { throw HandleError("Cancel moved the tab") }
    move(to: island)
    let docked = drawer.placement.layout(in: Monitor.all)!
    guard committed.count == 2, drawer.placement.kind == .island,
          handle.frame == docked.handleWindow, handle.frame.maxY == screen.screenFrame?.maxY,
          handle.level > .statusBar, !panel.isVisible else { throw HandleError("Island did not snap") }
    if screen.notch == nil {
        let bar = handle.frame.maxY - screen.area.maxY
        guard !docked.hasCamera, bar < 20 || handle.frame.height == bar,
              tab.subviews.compactMap({ $0 as? IslandReadout }).first?.hasCamera == false
        else { throw HandleError("External display did not use its own menu bar") }
    }
    let right = CGPoint(x: docked.handle.maxX - docked.islandWingWidth / 2, y: docked.handle.midY)
    gesture(in: handle, start: right, end: right)
    settle()
    guard panel.isVisible, panel.frame.maxY == handle.frame.maxY, panel.firstResponder is NSTextView,
          committed.count == 2 else { throw HandleError("Click did not focus island search") }

    let header = CGPoint(x: panel.frame.midX, y: panel.frame.maxY - docked.topInset - 30)
    gesture(in: panel, start: header, end: free)
    settle()
    guard committed.count == 3, tab.kind == .floating, panel.alphaValue == 1, panel.isVisible,
          panel.level < .mainMenu, handle.level < .mainMenu, panel.appearance == nil, panel.hasShadow,
          panel.frame == drawer.placement.layout(in: Monitor.all)?.sheet else { throw HandleError("Title drag") }

    // Capture the entire real window host without an extra rounded mask. An
    // opaque square backdrop must not survive in any of the four corners.
    guard !panel.isOpaque, panel.backgroundColor.alphaComponent == 0, !(host is NSVisualEffectView) else {
        throw HandleError("Opaque or blurred rectangle behind the paper")
    }
    for name in [NSAppearance.Name.darkAqua, .aqua] {
        panel.appearance = NSAppearance(named: name)
        settle(0.08)
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw HandleError("Bitmap") }
        host.cacheDisplay(in: host.bounds, to: rep)
        for x in [1, rep.pixelsWide - 2] {
            for y in [1, rep.pixelsHigh - 2] {
                guard rep.colorAt(x: x, y: y)?.alphaComponent == 0 else { throw HandleError("Visible corner") }
            }
        }
        guard rep.colorAt(x: rep.pixelsWide/2, y: rep.pixelsHigh/2)?.alphaComponent == 1 else {
            throw HandleError("Translucent center")
        }
    }
    drawer.hide()
    drawer.update(notes: notes, placement: .island, hover: true)
    let layout = DrawerPlacement.island.layout(in: Monitor.all)!
    guard handle.frame == layout.handleWindow, handle.level > panel.level, !panel.hasShadow,
          panel.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua else {
        throw HandleError("Incorrect camera overlay")
    }
    let grip = CGPoint(x: layout.handle.minX + layout.islandWingWidth / 2, y: layout.handle.midY)
    let progress = CGPoint(x: layout.handle.maxX - layout.islandWingWidth / 2, y: layout.handle.midY)
    let top = CGPoint(x: handle.frame.midX, y: handle.frame.maxY)
    // The transparent area below each shoulder belongs to the desktop.
    let outside = CGPoint(x: layout.sheet.minX - 4, y: layout.sheet(fitting: 1).midY)
    guard tab.hitTest(CGPoint(x: 0.5, y: tab.frame.midY)) == nil,
          tab.hitTest(handle.convertPoint(fromScreen: grip)) === tab,
          tab.hitTest(handle.convertPoint(fromScreen: progress)) === tab,
          tab.hitTest(CGPoint(x: tab.frame.midX, y: tab.frame.midY)) === tab else {
        throw HandleError("Notch hit region includes transparent margins")
    }
    tab.layoutSubtreeIfNeeded()
    guard let cap = tab.bitmapImageRepForCachingDisplay(in: tab.bounds) else { throw HandleError("Notch bitmap") }
    tab.cacheDisplay(in: tab.bounds, to: cap)
    let edge = Int(layout.handleInsets.leading * CGFloat(cap.pixelsWide) / tab.frame.width)
    let wingPixels = Int(layout.islandWingWidth * CGFloat(cap.pixelsWide) / tab.frame.width)
    var leftInk = 0, rightInk = 0
    for y in 1..<(cap.pixelsHigh - 1) {
        for x in edge..<(cap.pixelsWide - edge) {
            guard let color = cap.colorAt(x: x, y: y), color.redComponent > 0.45 else { continue }
            if x < edge + wingPixels { leftInk += 1 }
            else if x >= cap.pixelsWide - edge - wingPixels { rightInk += 1 }
            else if layout.hasCamera { throw HandleError("The camera masks part of the island display") }
        }
    }
    guard leftInk > 25, rightInk > 12, tab.progress == IslandProgress(notes: 1)
    else { throw HandleError("Missing cat, progress, or fallback note count") }
    let wing = CGRect(x: 0, y: 0, width: layout.islandWingWidth, height: layout.handle.height)
    let cat = IslandPlay.restingCat(in: wing)
    guard cat.height <= 21, cat.height <= wing.height - 6, wing.contains(cat),
          let readout = tab.subviews.compactMap({ $0 as? IslandReadout }).first,
          readout.active, readout.style == .ginger else { throw HandleError("Resting cat placement") }
    let restingFrame = readout.frame
    var tasks = Note(text: "☑ 完成\n☐ 余项", isFolded: true, isDraft: false)
    let other = Note(text: "☐ 关窗", isDraft: false, status: .closed)
    let excluded = [Note(text: "☐ 草稿"), Note(text: "☐ 暂藏", isDraft: false, status: .hidden),
                    Note(text: "☐ 回收", isDraft: false, status: .trash)]
    drawer.update(notes: [tasks, other] + excluded, placement: .island, hover: true)
    guard tab.progress == IslandProgress(notes: 2, completed: 1, total: 3), tab.progress.remaining == 2
    else { throw HandleError("Incorrect checklist scope") }
    tasks.edit("☑ 完成\n☑ 余项", at: tasks.modified.addingTimeInterval(1))
    drawer.update(notes: [tasks] + excluded, placement: .island, hover: true)
    guard tab.progress.finished, tab.progress.completed == 2 else { throw HandleError("Stale completion ring") }
    drawer.update(notes: notes, placement: .island, hover: true)
    for x in [edge - 1, cap.pixelsWide - edge] {
        guard let topPixel = cap.colorAt(x: x, y: 0), topPixel.alphaComponent > 0.2,
              cap.colorAt(x: x, y: cap.pixelsHigh / 2)?.alphaComponent == 0 else {
            throw HandleError("Missing shoulder on the collapsed notch")
        }
    }
    // Intentionally send no mouseEntered/Exited: the menu bar or camera may
    // intercept both. The top pixel of this screen must remain a valid target.
    pointer = grip
    settle(0.06)
    pointer = outside
    settle(0.18)
    guard !panel.isVisible else { throw HandleError("Accidental reveal") }
    held = true
    pointer = top
    settle(0.2)
    held = false
    settle(0.2)
    guard !panel.isVisible else { throw HandleError("Drag across notch opened preview") }
    pointer = outside
    settle(0.1)
    pointer = top
    settle(0.25)
    let transition = windows.first { $0.title == "Mino · 侧栏过渡" }
    if let transition, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        guard transition.isVisible, transition.frame == panel.frame, transition.frame.maxY == top.y,
              transition.level > panel.level, handle.level > transition.level, readout.active,
              readout.frame == restingFrame, !readout.isHiddenOrHasHiddenAncestor else {
            throw HandleError("Transition slipped below menu bar")
        }
    }
    settle()
    guard panel.isVisible, panel.frame.contains(grip), panel.frame.maxY == top.y,
          panel.frame == layout.sheetWindow(fitting: 1), !panel.isKeyWindow else {
        throw HandleError("Island hover preview at physical edge")
    }
    drawer.update(notes: [tasks], placement: .island, hover: true, catStyle: .pixel)
    guard readout.active, readout.style == .pixel, readout.progress.finished,
          readout.frame == restingFrame, readout.alphaValue == 1, handle.isVisible,
          !readout.isHiddenOrHasHiddenAncestor, handle.level > panel.level else {
        throw HandleError("Open island lost the live cat or count")
    }
    let playDuel = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion &&
        IslandTrack(in: readout.bounds, wing: readout.wing, hasCamera: readout.hasCamera).canDuel
    guard playDuel ? readout.challenge?.previous == .ginger : readout.challenge == nil else {
        throw HandleError("Style change ignored the incumbent or Reduce Motion")
    }
    let start = readout.challenge?.started
    drawer.update(notes: notes, placement: .island, hover: true, catStyle: .pixel)
    guard readout.challenge?.started == start, readout.progress == IslandProgress(notes: 1) else {
        throw HandleError("Refreshing the count restarted the duel")
    }
    if layout.hasCamera {
        try checkCrossing(over: readout, handle: handle, wing: layout.islandWingWidth)
    }
    drawer.update(notes: notes, placement: .island, hover: true)
    guard readout.style == .ginger, !playDuel || readout.challenge?.previous == .pixel else {
        throw HandleError("A second selection did not replace the duel")
    }
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw HandleError("Island bitmap") }
    guard host.hitTest(panel.convertPoint(fromScreen: outside)) == nil else {
        throw HandleError("Transparent margins intercept clicks")
    }
    host.cacheDisplay(in: host.bounds, to: rep)
    let scale = CGFloat(rep.pixelsWide) / panel.frame.width
    let inset = Int(layout.islandInsets.leading * scale)
    for mirror in [false, true] {
        func x(_ offset: Int) -> Int { mirror ? rep.pixelsWide - inset - offset - 1 : inset + offset }
        guard let color = rep.colorAt(x: x(-4), y: 0)?.usingColorSpace(.sRGB), color.alphaComponent == 1,
              max(color.redComponent, color.greenComponent, color.blueComponent) < 0.01,
              rep.colorAt(x: x(-4), y: Int(17 * scale))?.alphaComponent == 0,
              rep.colorAt(x: x(1), y: Int(17 * scale))?.alphaComponent == 1,
              rep.colorAt(x: x(1), y: rep.pixelsHigh - 2)?.alphaComponent == 0 else {
            throw HandleError("Missing shoulder, opaque margin or square lower corners in camera panel")
        }
    }
    pointer = CGPoint(x: grip.x, y: top.y - layout.topInset - 80)
    settle(0.52)
    guard panel.isVisible, panel.alphaValue == 1 else { throw HandleError("Closed on the way into the list") }
    pointer = outside
    settle(0.25)
    pointer = grip
    settle()
    guard panel.isVisible, panel.alphaValue == 1, !panel.isKeyWindow else { throw HandleError("Hover reversal") }
    pointer = outside
    settle(0.62)
    guard !panel.isVisible && handle.isVisible else { throw HandleError("Notch did not retract") }
    pointer = progress
    settle(0.64)
    guard panel.isVisible, !panel.isKeyWindow else {
        throw HandleError("Island did not reopen after exit")
    }
    gesture(in: handle, start: progress, end: progress)
    settle(0.08)
    guard panel.firstResponder is NSTextView else { throw HandleError("Click after island hover") }
    drawer.hide()
    drawer.update(notes: notes, placement: drawer.placement, hover: false)
    pointer = outside
    settle(0.12)
    pointer = grip
    settle(0.22)
    guard !panel.isVisible else { throw HandleError("Disabled hover") }
    gesture(in: handle, start: grip, end: CGPoint(x: screen.area.maxX - 2, y: screen.area.midY - 100))
    guard tab.kind == .right && committed.count == 4 && !panel.isVisible, readout.challenge == nil else {
        throw HandleError("Dock after island")
    }
    print("PASS tab and title drags, cancel, real host corners, physical notch hover, exit, reversal and search")
}

/// Reproducible inputs for tests only. The live pet uses system randomness.
private struct CatRandom: RandomNumberGenerator {
    var value: UInt64
    mutating func next() -> UInt64 {
        value = value &* 6364136223846793005 &+ 1442695040888963407
        return value
    }
}

@MainActor
private func checkCrossing(over view: IslandReadout, handle: NSWindow, wing: CGFloat) throws {
    let layer = IslandCrossing()
    defer { layer.hide() }
    let track = IslandTrack(in: view.bounds, wing: wing, hasCamera: view.hasCamera)
    var pet = IslandBehavior(track: track)
    var rng = CatRandom(value: 8)
    for _ in 0..<2000 {
        pet.advance(by: 0.04, hasRing: true, attentive: false, using: &rng)
        let scene = IslandPlay(track: track, pet: pet)
        if !scene.crossing || scene.cat.minY < view.bounds.maxY { continue }
        let oldFrame = handle.frame
        layer.show(over: view, scene: scene, style: .pixel)
        guard let panel = handle.childWindows?.first(where: { $0.identifier?.rawValue == "Mino.IslandCrossing" }),
              panel.isVisible, panel.ignoresMouseEvents, !panel.canBecomeKey, panel.level >= handle.level,
              !panel.isOpaque, panel.backgroundColor.alphaComponent == 0, !panel.hasShadow,
              panel.frame.maxY == oldFrame.maxY, panel.frame.minY == oldFrame.minY - IslandCrossing.depth,
              handle.frame == oldFrame else { throw HandleError("Crossing displaced the notch or blocked input") }
        layer.hide()
        guard !panel.isVisible, panel.parent == nil else { throw HandleError("Orphaned crossing") }
        return
    }
    throw HandleError("No crossing in simulation")
}

private func testPixelCatFace() throws {
    for height in [17, 21] {
        let unit = CGFloat(height) / 14
        let width = Int(ceil(22 * unit))
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        let rect = CGRect(x: 0, y: 0, width: 22 * unit, height: CGFloat(height))
        IslandCat(time: 0, attentive: true).drawPixel(in: ctx, rect: rect)
        // When glancing, the right eye sits directly over the corner of the smile.
        let pixels = ctx.data!.assumingMemoryBound(to: UInt8.self)
        func green(_ row: Int) -> UInt8 {
            let y = Int((CGFloat(row) + 0.5) * unit)
            return pixels[(y * width + Int(7.5 * unit)) * 4 + 1]
        }
        guard green(6) < 80, green(7) > 245, green(8) < 80 else {
            throw HandleError("Missing eye, white gap or smile on \(height)px cat")
        }
    }
}

@MainActor
private func testIslandDuel(track: IslandTrack, home: CGRect) throws {
    let arena = track.duelArea
    let w = Int(track.bounds.width), h = Int(track.bounds.height)
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(h))
    ctx.scaleBy(x: 1, y: -1)
    let pixels = ctx.data!.assumingMemoryBound(to: UInt8.self)
    for selected in IslandCatStyle.allCases {
        let previous: IslandCatStyle = selected == .ginger ? .pixel : .ginger
        func frame(_ t: CGFloat) -> IslandDuel {
            IslandDuel(from: previous, to: selected, elapsed: t, arena: arena, home: home)
        }
        let standoff = frame(1.72), hit = frame(IslandDuel.impact), retreat = frame(2.83)
        let end = frame(IslandDuel.duration)
        guard frame(0).resident.rect == home, frame(0).resident.style == previous,
              frame(0.5).resident.pose.roar > 0.8, frame(1.25).challenger.pose.roar > 0.8,
              standoff.resident.pose.arch == 1, standoff.challenger.pose.arch == 1,
              standoff.resident.facesRight, !standoff.challenger.facesRight,
              standoff.resident.rect.maxX < standoff.challenger.rect.minX,
              frame(1.91).resident.pose.swat == 1, hit.challenger.pose.swat == 1,
              hit.challenger.rect.minX < hit.resident.rect.maxX,
              !retreat.resident.facesRight, retreat.resident.pose.walk == 1,
              retreat.resident.rect.midX < standoff.resident.rect.midX,
              end.resident.rect.maxX < arena.minX, end.challenger.style == selected,
              end.challenger.rect == home, end.challenger.facesRight,
              frame(3.7).challenger.pose.celebration != nil, end.challenger.pose.celebration == nil else {
            throw HandleError("Incorrect duel order, contact, escape or handoff")
        }
        for scene in [frame(0.2), frame(0.5), standoff, hit, retreat, end] {
            ctx.clear(track.bounds)
            scene.draw(in: ctx)
            var resident = 0, challenger = 0
            for y in 0..<h {
                for x in 0..<w where pixels[(w * y + x) * 4 + 3] > 0 {
                    let p = CGPoint(x: x, y: y)
                    guard x >= 12, p.x < (track.hasCamera ? track.wing : track.right.minX) else {
                        throw HandleError("The duel covered the camera or count")
                    }
                    if scene.resident.rect.contains(p) { resident += 1 }
                    if scene.challenger.rect.contains(p) { challenger += 1 }
                }
            }
            guard resident + challenger > 20, scene.resident.pose.arch < 1 || min(resident, challenger) > 20 else {
                throw HandleError("Missing duel participants")
            }
        }
    }

    for start in [track.first, track.ring] {
        let origin = IslandBehavior.Sample(pose: IslandCat(time: 8, bite: start == track.ring ? 1 : 0),
                                           distance: start, facesRight: start > track.home)
        let challenge = IslandReadout.Challenge(previous: .pixel, origin: origin, home: track.home, now: 10)
        var last = start
        for t in stride(from: challenge.started, to: challenge.arrival, by: 1.0 / 60) {
            guard let returning = challenge.returning(at: t),
                  abs(returning.distance - track.home) <= abs(last - track.home),
                  abs(last - returning.distance) < 7, returning.pose.bite == 0 else {
                throw HandleError("Resident teleported while returning to the left wing")
            }
            last = returning.distance
        }
        guard abs(last - track.home) < 1, challenge.returning(at: challenge.arrival) == nil,
              challenge.facingRight == (start < track.home) else {
            throw HandleError("Resident failed to reach the duel")
        }
    }
}

@MainActor
private func testIslandPlay() throws {
    try testPixelCatFace()
    for (width, height, camera) in [(311, 35, true), (260, 30, false), (192, 22, false)] {
        let wing = DrawerPlacement.islandWingWidth
        let bounds = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        let track = IslandTrack(in: bounds, wing: wing, hasCamera: camera)
        let gap = bounds.width - 2 * wing
        let sensor = CGRect(x: wing, y: 0, width: CGFloat(gap), height: CGFloat(height - 3))
        var pet = IslandBehavior(track: track)
        var rng = CatRandom(value: 8)
        let rest = IslandPlay(track: track, pet: pet)
        try testIslandDuel(track: track, home: rest.cat)
        var previous = rest.cat
        var counts = Set<Int>()
        var poses = [rest]
        var captured = Set<IslandBehavior.Activity>()
        var middle = false, right = false, returning = false, recoil = false
        var crouch = false, below = false, rising = false, falling = false
        for index in 0..<54000 {
            let tasks = index < 50000
            pet.advance(by: 0.04, hasRing: tasks, attentive: false, using: &rng)
            let scene = IslandPlay(track: track, pet: pet)
            if captured.insert(pet.activity).inserted { poses.append(scene) }
            if scene.pose.crouch > 0.7 && !crouch { crouch = true; poses.append(scene) }
            if scene.pose.airborne > 0.8 {
                if scene.pose.pitch < -0.45 && !rising { rising = true; poses.append(scene) }
                if scene.pose.pitch > 0.45 && !falling { falling = true; poses.append(scene) }
            }
            if !below && scene.cat.minY >= bounds.maxY { below = true; poses.append(scene) }
            if !camera && (scene.crossing || scene.compact > 0 || scene.pose.airborne > 0 ||
                (scene.pose.bite == 0 && scene.pose.pull == 0 && abs(scene.cat.midY - bounds.midY) > 0.01)) {
                throw HandleError("Cat or counter dodged an imaginary camera on an external display")
            }
            if !tasks && pet.activity == .tug { throw HandleError("Tug without a checklist") }
            if pet.activity == .tug { counts.insert(pet.tugCount) }
            if pet.activity == .walk && !scene.facesRight { returning = true }
            if pet.activity != .walk && pet.activity != .tug {
                if pet.sample.distance >= track.rightStart { right = true }
                if abs(scene.cat.midX - bounds.midX) < bounds.width * 0.20 { middle = true }
            }
            let panel = CGRect(x: 0, y: 0, width: bounds.width,
                               height: bounds.height + (scene.crossing ? IslandCrossing.depth : 0))
            guard panel.contains(scene.cat), scene.cat.minX >= 12,
                  !camera || !sensor.intersects(scene.cat),
                  hypot(scene.cat.midX - previous.midX, scene.cat.midY - previous.midY) < (scene.pose.airborne > 0 || scene.pose.crouch > 0 ? 9 : 6) else {
                throw HandleError("Cat skipped a step at frame \(index) on \(width)pt island: \(previous) → \(scene.cat)")
            }
            previous = scene.cat
            if scene.stretch < -0.05 { recoil = true }
            if scene.pose.bite == 1 {
                let transform = scene.ringTransform(center: scene.ringCenter, radius: scene.radius)
                let mouth = CGPoint(x: scene.cat.midX + 0.44 * scene.cat.width,
                                    y: scene.cat.midY + scene.cat.height * 3 / 32)
                let edge = CGPoint(x: -1, y: 0).applying(transform)
                let fixed = CGPoint(x: 1, y: 0).applying(transform)
                guard scene.compact == (camera ? 1 : 0), scene.facesRight, transform.d > 3,
                      hypot(edge.x - mouth.x, edge.y - mouth.y) < 0.01,
                      abs(fixed.x - scene.ringCenter.x - scene.radius) < 0.01 else {
                    throw HandleError("Ring lost contact with the mouth or flattened into a line")
                }
            }
        }
        guard rest.cat.minX >= 18, counts == [1, 2, 3, 4], captured.contains(.nap),
              captured.contains(.scratch), right, middle, returning, recoil,
              !camera || (crouch && below && rising && falling) else {
            throw HandleError("Missing variety in visits, resting places or tug counts")
        }
        let w = Int(bounds.width), h = Int(bounds.height + IslandCrossing.depth)
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        let pixels = ctx.data!.assumingMemoryBound(to: UInt8.self)
        for style in IslandCatStyle.allCases {
            for scene in poses {
                ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
                IslandReadout.draw(scene, style: style, progress: IslandProgress(notes: 7, completed: 20, total: 107), in: ctx)
                IslandCrossing.draw(scene, style: style, in: ctx)
                var fur = 0, ink = 0
                for y in 0..<h {
                    for x in 0..<w {
                        let offset = (w * y + x) * 4
                        if y >= height && pixels[offset + 3] > 0 &&
                            (!scene.crossing || !scene.cat.insetBy(dx: -4, dy: -4).contains(CGPoint(x: x, y: y))) {
                            throw HandleError("Nontransparent background below the island")
                        }
                        if pixels[offset] <= 140 { continue }
                        guard x >= 12, x < w - 12, !camera || y >= height - 3 || x < Int(wing) || x >= w - Int(wing) else {
                            throw HandleError("Pet or count reached the bezel or sensor")
                        }
                        if scene.cat.contains(CGPoint(x: x, y: y)) { fur += 1 }
                        else if x >= w - Int(wing) { ink += 1 }
                    }
                }
                guard fur > 15, ink > 15 else { throw HandleError("Missing pet or count") }
            }
        }
    }
    print("PASS two-way cat duels, transparent hops, flat external walk, random resting spots and elastic progress ring")
}
#endif

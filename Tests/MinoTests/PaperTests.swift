#if MINO_TEST
import AppKit
import Metal

private struct PaperTestFailure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = "Paper release: " + message }
}

@MainActor
func testPaperRelease() throws {
    try checkPaperBalls()
    guard MTLCreateSystemDefaultDevice() != nil else {
        print("SKIP paper release – Metal unavailable")
        return
    }
    let w = 320, h = 240, count = w * h
    let rect = CGRect(x: 0, y: 0, width: w, height: h)
    // Match the Metal drawable's BGRA format. Asymmetric bars expose a flip
    // or misregistration when the paper finishes flattening.
    let format = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    guard let cg = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: format), let input = cg.data
    else { throw PaperTestFailure("fixture unavailable") }
    cg.setShouldAntialias(false)
    cg.setFillColor(red: 1, green: 0.94, blue: 0.75, alpha: 1)
    cg.addPath(CGPath(roundedRect: rect, cornerWidth: 18, cornerHeight: 18, transform: nil))
    cg.fillPath()
    cg.setFillColor(red: 0, green: 0.3, blue: 0.2, alpha: 1)
    cg.fill(CGRect(x: 158, y: 86, width: 3, height: 54))
    cg.fill(CGRect(x: 136, y: 121, width: 64, height: 2))
    let expected = Array(UnsafeBufferPointer(start: input.assumingMemoryBound(to: UInt32.self), count: count))
    let spec = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
    spec.storageMode = .private
    spec.usage = .renderTarget
    guard let image = cg.makeImage(), let renderer = PaperReleaseRenderer(image: image, size: rect.size),
          let target = renderer.device.makeTexture(descriptor: spec),
          let buffer = renderer.device.makeBuffer(length: count * 4, options: .storageModeShared)
    else { throw PaperTestFailure("renderer or target initialization failed") }

    func render(_ renderer: PaperReleaseRenderer, at t: Float) throws -> [UInt32] {
        guard let command = renderer.frame(t, target: target), let copy = command.makeBlitCommandEncoder()
        else { throw PaperTestFailure("frame encoding failed") }
        copy.copy(from: target, sourceSlice: 0, sourceLevel: 0, sourceOrigin: .init(),
                  sourceSize: .init(width: w, height: h, depth: 1),
                  to: buffer, destinationOffset: 0, destinationBytesPerRow: w * 4, destinationBytesPerImage: count * 4)
        copy.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { throw PaperTestFailure("GPU failure at t=\(t)") }
        return Array(UnsafeBufferPointer(start: buffer.contents().assumingMemoryBound(to: UInt32.self), count: count))
    }

    // Sample the full sheet first, then follow the same mesh in both directions.
    for t: Float in [1, 0.95, 0.80, 0.60, 0.42, 0.30, 0.15, 0] {
        let pixels = try render(renderer, at: t)
        if t == 1 {
            guard pixels.elementsEqual(expected) else { throw PaperTestFailure("final sheet or corner alpha changed") }
            continue
        }

        var left = w, right = 0, top = h, bottom = 0
        for i in pixels.indices where pixels[i] >> 24 >= 128 {
            left = min(left, i % w); right = max(right, i % w)
            top = min(top, i / w); bottom = max(bottom, i / w)
        }
        let dx = Double(left + right + 1 - w) / 2
        let dy = Double(top + bottom + 1 - h) / 2
        guard abs(dx) <= 15, abs(dy) <= 15 else {
            throw PaperTestFailure("off-center silhouette at t=\(t)")
        }
        if t == 0 {
            guard (32...84).contains(right - left + 1), (32...84).contains(bottom - top + 1) else {
                throw PaperTestFailure("expected a small ball at the center")
            }
        }
        // Ink moves with the folds. Only test coverage in the core, where
        // the connected sheet should never expose a crack or a transparent hole.
        for y in (h/2 - 6)..<(h/2 + 6) {
            for x in (w/2 - 6)..<(w/2 + 6) where pixels[y*w+x] >> 24 < 250 {
                throw PaperTestFailure("paper hole at (\(x), \(y)), t=\(t)")
            }
        }
        if t <= 0.60 {
            for y in [12, h-13] {
                for x in [12, w-13] where pixels[y*w+x] >> 24 >= 128 {
                    throw PaperTestFailure("corner unfolded too early at t=\(t)")
                }
            }
        }
    }
    // Corner placements must start on the ball and settle at the exact
    // expanded frame, with no jump when the real editor takes over.
    for (x, y) in [(34, 34), (w - 34, h - 34)] {
        let offset = CGPoint(x: x - w / 2, y: y - h / 2)
        guard let corner = PaperReleaseRenderer(image: image, size: rect.size, ballOffset: offset)
        else { throw PaperTestFailure("corner renderer unavailable") }
        let first = try render(corner, at: 0)
        guard first[y * w + x] >> 24 == 255, first[h / 2 * w + w / 2] == 0,
              try render(corner, at: 1) == expected,
              try render(corner, at: 0) == first else {
            throw PaperTestFailure("corner release or reversal moved the paper")
        }
        for t: Float in [0.04, 0.12, 0.28, 0.46, 0.62] {
            let frame = try render(corner, at: t)
            let centered = try render(renderer, at: t)
            let area = frame.filter { $0 >> 24 > 127 }.count
            let reference = centered.filter { $0 >> 24 > 127 }.count
            guard abs(area - reference) < reference / 40 else {
                throw PaperTestFailure("clipped paper at the screen edge")
            }
        }
    }
    print("PASS centered crumple, corner unfolding, continuous paper coverage and final texture")
    try checkCrumpleOverlay()
}

@MainActor
private func checkPaperBalls() throws {
    for dark in [true, false] {
        let paper = Paper.malt.color(dark: dark)
        for image in [PaperCrumple.fallbackThumbnail(paper: paper), PaperCrumple.thumbnail(paper: paper)] {
            guard image.size == Note.ballSize, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            else { throw PaperTestFailure("no folded paper") }
            let bitmap = NSBitmapImageRep(cgImage: cg)
            var tones = Set<Int>()
            for y in stride(from: 0, to: cg.height, by: 4) {
                for x in stride(from: 0, to: cg.width, by: 4) {
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                          color.alphaComponent == 1 else { continue }
                    tones.insert(Int(color.greenComponent * 255))
                }
            }
            guard bitmap.colorAt(x: 0, y: 0)?.alphaComponent == 0,
                  bitmap.colorAt(x: cg.width / 2, y: cg.height / 2)?.alphaComponent == 1,
                  let deepest = tones.min(), let lightest = tones.max(),
                  tones.count >= 24, lightest - deepest > 48, lightest > (dark ? 95 : 220) else {
                throw PaperTestFailure("flat or missing folds on \(dark ? "dark" : "light") paper")
            }
        }
    }
    print("PASS folded silhouette and light/dark creases with and without Metal")
}

@MainActor
private func checkCrumpleOverlay() throws {
    let actions = NoteActions(changed: { _ in }, togglePin: {}, toggleFold: {}, close: {},
                              more: { _ in }, moved: {}, retry: {}, saveAs: {}, focused: {})
    var note = Note(text: "书单", isDraft: false)
    let owner = NoteWindow(note: note, actions: actions)
    owner.alphaValue = 0
    let left = NSScreen.screens.map(\.frame.minX).min() ?? 0
    owner.setFrameOrigin(CGPoint(x: left - 4000, y: 0))
    owner.orderFront(nil)
    defer { owner.cancelPaperAnimation(); owner.orderOut(nil) }
    let expanded = owner.frame
    let center = CGPoint(x: expanded.midX, y: expanded.midY)
    let ball = Monitor.dropFrame(at: center, size: Note.ballSize)
    func toggle() {
        let animate = note.isFolded ? nil : owner.prepareCrumple()
        note.isFolded.toggle()
        owner.apply(note, failed: false)
        owner.setFrame(note.isFolded ? ball : expanded, display: true)
        if note.isFolded { animate?() }
        else { owner.unfoldAtDrop(from: center) }
    }
    func checkLive() throws {
        guard owner.childWindows?.isEmpty != false,
              owner.contentView?.layer?.animation(forKey: "Mino.unfold.live") == nil else {
            throw PaperTestFailure("crumple left a snapshot or hid its live note")
        }
    }
    toggle()
    if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        try checkLive()
        return
    }
    guard let overlay = owner.childWindows?.first, overlay.frame == expanded, overlay.isVisible,
          overlay.ignoresMouseEvents, !overlay.canBecomeKey, !overlay.canBecomeMain, overlay.alphaValue == 0,
          owner.contentView?.layer?.animation(forKey: "Mino.unfold.live") != nil else {
        throw PaperTestFailure("missing overlay or it intercepted input")
    }
    toggle()
    guard !overlay.isVisible, owner.childWindows?.isEmpty != false else { throw PaperTestFailure("stale fold") }
    toggle()
    owner.setFrameOrigin(CGPoint(x: ball.minX + 10, y: ball.minY))
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
    try checkLive()
    toggle()
    toggle()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: PaperCrumple.duration + 0.12))
    try checkLive()
    print("PASS input-transparent crumple, rapid changes, drag interruption and cleanup")
}
#endif

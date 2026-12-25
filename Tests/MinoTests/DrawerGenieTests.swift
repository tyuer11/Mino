#if MINO_TEST
import AppKit
import Metal

private struct GenieFailure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = "Drawer transition: " + message }
}

/// A synthetic off-screen display and an asymmetric page catch flipped texture
/// coordinates, resizing of the ink and accidental opaque window corners.
@MainActor
func testDrawerGenie() throws {
    guard MTLCreateSystemDefaultDevice() != nil else {
        print("SKIP drawer transition – Metal unavailable")
        return
    }
    let canvas = CGRect(x: -672, y: 20, width: 384, height: 384)
    let panel = CGRect(x: -592, y: 68, width: 224, height: 288)
    let cases: [(DrawerPlacement.Kind, CGRect)] = [
        (.left, CGRect(x: -602, y: 232, width: 6, height: 64)),
        (.right, CGRect(x: -364, y: 84, width: 7, height: 76)),
        (.island, CGRect(x: -635.5, y: 369, width: 311, height: 35)),
        (.island, CGRect(x: -610, y: 374, width: 260, height: 30)),
        (.island, CGRect(x: -582, y: 382, width: 204, height: 22)),
        (.top, CGRect(x: -566, y: 362, width: 76, height: 7)),
        (.bottom, CGRect(x: -444, y: 56, width: 64, height: 6)),
        (.floating, CGRect(x: -376, y: 134, width: 48, height: 26))
    ]
    guard let renderer = GenieRenderer() else { throw GenieFailure("shader unavailable") }
    for (kind, handle) in cases {
        let island = kind == .island
        let sheet = island ? CGRect(x: canvas.midX - 160, y: canvas.maxY - panel.height,
                                    width: 320, height: panel.height) : panel
        let layout = DrawerPlacement.Layout(kind: kind, handle: handle, sheet: sheet, display: "test",
                                            area: canvas, topInset: 0)
        let window = layout.sheetWindow(fitting: 6)
        let scale: CGFloat = (island && handle.height > 26) || kind == .right ? 2 : 1
        guard let cg = CGContext(data: nil, width: Int(window.width * scale), height: Int(window.height * scale),
                                 bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw GenieFailure("fixture unavailable") }
        cg.scaleBy(x: scale, y: scale)
        cg.setFillColor(gray: island ? 0 : 0.2, alpha: 1)
        cg.fill(CGRect(origin: .zero, size: window.size))
        cg.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        cg.fill(CGRect(x: 87 + layout.islandInsets.leading, y: 156, width: 29, height: 9))
        if island {
            // Even a stray color in the reserved strip must stay behind
            // opaque black. The live tab draws its own cat and count.
            cg.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
            cg.fill(CGRect(x: 0, y: window.height - handle.height, width: window.width, height: handle.height))
        }
        guard let image = cg.makeImage() else { throw GenieFailure("image unavailable") }
        let w = Int(canvas.width * scale), h = Int(canvas.height * scale)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        descriptor.storageMode = .private
        descriptor.usage = .renderTarget
        guard renderer.setSource(image, sheet: window, handle: layout.handleWindow, canvas: canvas,
                                 kind: kind, scale: scale, dark: kind != .island,
                                 islandInsets: layout.islandInsets, handleInsets: layout.handleInsets),
              let target = renderer.device.makeTexture(descriptor: descriptor),
              let output = renderer.device.makeBuffer(length: w * h * 4, options: .storageModeShared)
        else { throw GenieFailure("target unavailable for \(kind)") }
        func frame(_ t: CGFloat) throws -> [UInt32] {
            guard let command = renderer.encode(t, into: target), let copy = command.makeBlitCommandEncoder()
            else { throw GenieFailure("encoding \(kind)") }
            copy.copy(from: target, sourceSlice: 0, sourceLevel: 0, sourceOrigin: .init(),
                      sourceSize: .init(width: w, height: h, depth: 1),
                      to: output, destinationOffset: 0, destinationBytesPerRow: w * 4, destinationBytesPerImage: w * h * 4)
            copy.endEncoding()
            command.commit()
            command.waitUntilCompleted()
            guard command.status == .completed else { throw GenieFailure("GPU error for \(kind)") }
            return Array(UnsafeBufferPointer(start: output.contents().assumingMemoryBound(to: UInt32.self), count: w * h))
        }
        func index(_ x: CGFloat, _ y: CGFloat) -> Int {
            Int((canvas.maxY - y) * scale) * w + Int((x - canvas.minX) * scale)
        }
        let start = try frame(0)
        guard start[index(handle.midX, handle.midY)] >> 24 == 255,
              start[index(handle.minX + 1, island ? handle.maxY - 1 : handle.midY)] >> 24 > 240,
              start[index(handle.minX - 2, handle.midY)] == 0,
              start[index(handle.midX, handle.minY - 2)] == 0,
              start[index(handle.midX, handle.maxY - 1)] >> 24 > 240
        else { throw GenieFailure("misplaced capsule for \(kind)") }

        let centerColor = start[index(handle.midX, handle.midY)] & 0xFFFFFF
        let expected: NSColor
        switch kind {
        case .island: expected = NSColor(minoHex: 0)
        case .floating: expected = NSColor(minoHex: 0x121212)
        case .top, .right: expected = Paper.malt.swatchColor // Extended, hovered handles.
        case .bottom, .left: expected = MinoColors(dark: false).panel
        }
        let rgb = [expected.redComponent, expected.greenComponent, expected.blueComponent].reduce(UInt32(0)) {
            ($0 << 8) | UInt32(($1 * 255).rounded())
        }
        guard centerColor == rgb else { throw GenieFailure("capsule color for \(kind)") }
        let partial = try frame(0.6)
        let end = try frame(1)
        guard end[index(sheet.minX + 95, sheet.minY + 160)] == 0xFFFF0000,
              try frame(0.6) == partial else { throw GenieFailure("orientation or reversal for \(kind)") }
        for x in [sheet.minX + 1, sheet.maxX - 1] {
            guard end[index(x, sheet.minY + 1)] == 0,
                  end[index(x, sheet.maxY - 1)] == (island ? 0xFF000000 : 0)
            else { throw GenieFailure("incorrect corner at \(x) for \(kind)") }
        }
        if island {
            // The center of each 66pt wing must stay opaque black with or
            // without the 179pt camera between the cat and progress.
            let wingCenter = DrawerPlacement.islandWingWidth / 2
            var previousWidth = 0, previousHeight = 0, bodyWidth = 0
            for t: CGFloat in [0, 0.04, 0.16, 0.35, 0.6, 0.83, 0.95, 0.98, 0.99, 1] {
                let pixels = try frame(t)
                let top = pixels.prefix(w)
                let width = top.filter { $0 >> 24 > 127 }.count
                let height = stride(from: w / 2, to: w * h, by: w).prefix { pixels[$0] >> 24 > 127 }.count
                let sideRow = min(height / 2, Int(17 * scale)) * w
                bodyWidth = pixels[sideRow..<(sideRow + w)].filter { $0 >> 24 > 127 }.count
                guard pixels[index(handle.minX + wingCenter, handle.midY)] == 0xFF000000,
                      pixels[index(handle.maxX - wingCenter, handle.midY)] == 0xFF000000,
                      width >= previousWidth, height >= previousHeight,
                      width <= Int(window.width * scale), width > bodyWidth,
                      top[w / 2 - width / 2 + 5] == 0xFF000000,
                      top[w / 2 + width / 2 - 6] == 0xFF000000,
                      top[index(window.minX - 1, window.maxY)] == 0,
                      top[index(window.maxX, window.maxY)] == 0,
                      (1..<(w / 2)).allSatisfy({ top[$0 - 1] <= top[$0] && top[$0] == top[w - 1 - $0] }),
                      pixels[index(handle.midX, handle.minY + 1)] == 0xFF000000
                else { throw GenieFailure("detached notch or missing shoulders at \(t)") }
                if (0.95...0.98).contains(t) && (height <= previousHeight || height >= Int(sheet.height * scale)) {
                    throw GenieFailure("island stopped before the handoff at \(t)")
                }
                if t == 0.99 && pixels != end { throw GenieFailure("island changed during the live handoff") }
                previousWidth = width
                previousHeight = height
            }
            guard partial[index(sheet.minX + 95, sheet.minY + 160)] == 0xFFFF0000,
                  bodyWidth == Int(sheet.width * scale), previousHeight == Int(sheet.height * scale)
            else { throw GenieFailure("notch moved the content or failed to settle") }
        }
        if kind != .left && kind != .right {
            let handoff = try frame(island ? 0.99 : 0.95)
            for y in [sheet.minY + 2, sheet.maxY - 2] where handoff[index(sheet.midX, y)] >> 24 != 255 {
                throw GenieFailure("clipped handoff for \(kind)")
            }
            let red = partial.indices.filter { (partial[$0] >> 16) & 255 > 150 }
            let width = Set(red.map { $0 % w }).count
            let height = Set(red.map { $0 / w }).count
            guard abs(width - Int(29 * scale)) <= 1, abs(height - Int(9 * scale)) <= 1
            else { throw GenieFailure("distorted ink for \(kind)") }
        }
        renderer.clear()
        guard renderer.encode(0.5, into: target) == nil else { throw GenieFailure("stale snapshot") }
    }
    print("PASS Metal drawer anchors, black notch, reversal, native text scale, transparent corners and handoff")
}
#endif

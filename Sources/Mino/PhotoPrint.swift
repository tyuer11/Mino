import AppKit

/// Local coordinates are relative to the centre of the print, with y pointing up.
/// The surrounding TextKit box includes the rotated corners, pin and shadow.
struct PhotoPrint: Equatable {
    /// A slot is only used for uninterrupted pictures in one paragraph.
    /// Keep pairs together and avoid leaving a lone thumbnail on the last row.
    struct Slot: Equatable {
        let column: Int
        let columns: Int
        let row: Int

        static func rows(count: Int, width: CGFloat) -> [Slot?] {
            guard count > 1, width >= 252 else { return Array(repeating: nil, count: count) }
            let limit = width >= 552 ? 3 : 2
            var result: [Slot?] = []
            if limit == 2 && !count.isMultiple(of: 2) { result.append(nil) }
            var row = 0
            while result.count < count {
                let rest = count - result.count
                let columns = rest == 4 ? 2 : min(limit, rest)
                for column in 0..<columns {
                    result.append(Slot(column: column, columns: columns, row: row))
                }
                row += 1
            }
            return result
        }

        var raised: Bool { (row + column).isMultiple(of: 2) }
        var markSide: CGFloat { column == 0 ? 1 : -1 }
        func width(in available: CGFloat) -> CGFloat {
            let portion: CGFloat = columns == 2 ? (raised ? 0.52 : 0.48) : 1 / 3
            return max(1, floor(available * portion))
        }
    }

    let size: CGSize
    let paper: CGRect
    let photo: CGRect
    let center: CGPoint
    let angle: CGFloat
    let ordinal: Int
    let groupIndex: Int?
    let slot: Slot?
    enum Fastener { case pin, magnet, tape }
    let fastener: Fastener
    private let tapeTilt: CGFloat
    private let anchor: CGPoint
    private let scale: CGFloat

    // Insets available for tucking this sheet into its neighbours. Measured
    // in the rotated canvas, so neither the image nor the pin crosses the
    // previous picture, even when the two aspect ratios are very different.
    let topInset: CGFloat
    let bottomInset: CGFloat
    static let maximumOverhang: CGFloat = 36

    init(width: CGFloat, heightLimit: CGFloat, aspect: CGFloat, seed: UInt32, ordinal: Int,
         groupIndex: Int? = nil, widthLimit: CGFloat = .greatestFiniteMagnitude, slot: Slot? = nil) {
        self.ordinal = ordinal
        self.groupIndex = groupIndex
        self.slot = slot
        switch ordinal % 6 {
        case 0, 4: fastener = .pin
        case 1, 3: fastener = .magnet
        default: fastener = .tape
        }
        // Give a sequence a left-to-right rhythm independent of the fastener.
        // Small variations are deterministic, even after reopening a note.
        var state = seed &+ UInt32(truncatingIfNeeded: ordinal) &* 2_654_435_761
        func sample() -> CGFloat {
            state = state &* 1_664_525 &+ 1_013_904_223
            return CGFloat(state >> 8) / 16_777_216
        }
        let left = slot?.raised ?? (groupIndex ?? ordinal).isMultiple(of: 2)
        let direction: CGFloat = left ? 1 : -1
        let degrees = groupIndex == nil ? 2.2 + sample() * 2.7 : (left ? 2.1 : 4.1) + sample() * 1.5
        let tilt = min(degrees * .pi / 180, 0.11 / aspect)
        angle = direction * tilt
        // Wide screenshots need a much narrower lip than square film. Cap
        // the physical trim as well, so growing the window enlarges the image.
        let trim = min(1, 435 / min(width, widthLimit))
        let rim = (0.025 + 0.013 * min(1, aspect)) * trim
        let top = rim + 0.008 * trim
        let bottom = max(top * 1.35, (0.032 + 0.071 * min(1, aspect)) * trim)
        let ratio = (1 - 2 * rim) * aspect + top + bottom
        let footprint = cos(tilt) + ratio * sin(tilt)
        let rise = sin(tilt) + ratio * cos(tilt)
        let coverage: CGFloat
        if slot != nil {
            coverage = 0.915 + 0.025 * sample()
        } else if let groupIndex {
            let compact = min(1, max(0, (360 - width) / 180))
            coverage = (groupIndex == 0 ? 0.825 : (left ? 0.76 : 0.70)) + compact * 0.08 + 0.025 * sample()
        } else {
            coverage = (left ? 0.895 : 0.835) + 0.035 * sample()
        }
        let natural = min(width, widthLimit) * coverage / footprint
        // Fit a typical photo in a new note. Keep tall screenshots readable by
        // allowing the editor to scroll rather than squeezing them into a sliver.
        let minimum = min(natural, width * 0.49, 160)
        let side = min(2048 / rise, max(minimum, min(natural, (heightLimit - 19) / rise)))
        let height = side * ratio
        paper = CGRect(x: -side / 2, y: -height / 2, width: side, height: height)
        photo = CGRect(x: paper.minX + rim * side, y: paper.minY + bottom * side,
                       width: side * (1 - 2 * rim), height: side * (1 - 2 * rim) * aspect)
        let bias = slot.map { $0.markSide * 0.04 } ?? (groupIndex == nil ? 0 : (left ? -0.10 : -0.02))
        let x = side * (bias + (sample() - 0.5) * 0.17)
        tapeTilt = ordinal % 6 == 2 ? -0.054 : 0.045
        let overhang: CGFloat
        if fastener == .tape {
            // A 72 × 16 strip bridges the wall and the upper white rim.
            // Its torn lower corners stay outside the actual exposure.
            scale = min(1.22, side / 196, top * side / 7.3)
            anchor = CGPoint(x: x, y: paper.maxY + 3.3 * scale)
            overhang = (8.5 + 37 * abs(sin(angle + tapeTilt))) * scale
        } else {
            scale = min(1.10, top * side / 7.5, max(0.78, side / 235))
            anchor = CGPoint(x: x, y: paper.maxY - min(5.5, top * side * 0.42))
            overhang = (fastener == .pin ? 13.1 : 11) * scale
        }
        let slack = width - side * footprint
        let shift: CGFloat
        if slot != nil {
            shift = 0
        } else if groupIndex != nil {
            shift = min(side * 0.29, width * 0.19, slack * (0.37 + 0.07 * sample()))
        } else {
            shift = min(slack * 0.32, width * 0.075) * (0.70 + 0.30 * sample())
        }
        let halfHeight = side * rise / 2
        let fastenerTop = anchor.x * sin(angle) + anchor.y * cos(angle) + overhang
        let headroom = max(slot == nil ? 4 * scale : max(17, 19 * scale), fastenerTop - halfHeight + 4)
        center = CGPoint(x: width / 2 - direction * shift,
                         y: halfHeight + (slot?.raised == true ? 16 : 6) * scale)
        size = CGSize(width: width, height: ceil(center.y + halfHeight + headroom))
        topInset = max(0, size.height - center.y - max(fastenerTop, halfHeight))
        let photoBottom = center.y + photo.applying(CGAffineTransform(rotationAngle: angle)).minY
        bottomInset = min(Self.maximumOverhang, max(0, photoBottom - 1.5))
    }

    /// TextKit and the paper animations can draw in differently flipped contexts.
    /// Composite once at Retina resolution so the cast shadows always fall down.
    func render(_ original: CGImage, ink: NSColor? = nil) -> NSImage? {
        guard let cg = CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8,
                                 bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        cg.scaleBy(x: 2, y: 2)
        if let ink { drawMarks(ink, in: cg) }
        cg.translateBy(x: center.x, y: center.y)
        cg.rotate(by: angle)
        cg.setShouldAntialias(true)
        drawStock(in: cg)
        drawExposure(original, in: cg)
        cg.translateBy(x: anchor.x, y: anchor.y)
        cg.rotate(by: fastener == .tape ? tapeTilt : -angle)
        cg.scaleBy(x: scale, y: scale)
        switch fastener {
        case .pin: drawPin(in: cg)
        case .magnet: drawMagnet(in: cg)
        case .tape: drawTape(in: cg)
        }
        guard let result = cg.makeImage() else { return nil }
        return NSImage(cgImage: result, size: size)
    }

    private func drawMarks(_ ink: NSColor, in cg: CGContext) {
        guard let index = groupIndex else { return }
        let edge = paper.applying(CGAffineTransform(rotationAngle: angle)).offsetBy(dx: center.x, dy: center.y)
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.setLineCap(.round)
        cg.setLineJoin(.round)
        if let slot {
            // Use the outside corners so two marks never crowd the gutter.
            let sign = slot.markSide
            let corner = CGPoint(x: -sign * paper.width / 2, y: paper.maxY)
                .applying(CGAffineTransform(rotationAngle: angle))
            let room = size.height - center.y - corner.y
            let s = min(1.06, paper.width / 160, (room - 1) / 21)
            cg.translateBy(x: center.x + corner.x, y: center.y + corner.y + 4 * s)
            cg.scaleBy(x: sign * s, y: s)
            cg.rotate(by: angle * sign)
            drawCornerMark(index, in: cg)
        } else if index.isMultiple(of: 2) {
            let corner = center.x + paper.maxX * cos(angle) - paper.maxY * sin(angle)
            let s = min(1.52, (size.width - corner - 3) / 34, edge.height / 55)
            guard s > 0 else { return }
            cg.translateBy(x: corner + s * 6, y: edge.maxY - 18 * s)
            cg.scaleBy(x: s, y: s)
            cg.rotate(by: index.isMultiple(of: 4) ? -0.58 : -0.12)
            drawCornerMark(index, in: cg)
        } else {
            let s = min(1.06, (edge.minX - 3) / 79, (edge.height - 6) / 94)
            guard s > 0.25 else { return }
            cg.translateBy(x: edge.minX - 84 * s, y: edge.maxY - min(115, 0.54 * edge.height) + 33 * s)
            cg.scaleBy(x: s, y: -s)
            cg.setLineWidth(1.8)
            cg.move(to: CGPoint(x: 18, y: 0))
            cg.addCurve(to: CGPoint(x: 27, y: 37), control1: CGPoint(x: 3, y: 15), control2: CGPoint(x: 5, y: 39))
            cg.addCurve(to: CGPoint(x: 20, y: 30), control1: CGPoint(x: 42, y: 36), control2: CGPoint(x: 35, y: 18))
            cg.addCurve(to: CGPoint(x: 66, y: 54), control1: CGPoint(x: 2, y: 49), control2: CGPoint(x: 27, y: 78))
            cg.move(to: CGPoint(x: 52, y: 52))
            cg.addQuadCurve(to: CGPoint(x: 68, y: 52), control: CGPoint(x: 63, y: 54))
            cg.addQuadCurve(to: CGPoint(x: 62, y: 66), control: CGPoint(x: 65, y: 57))
        }
        cg.replacePathWithStrokedPath()
        cg.clip()
        let bounds = cg.boundingBoxOfClipPath
        cg.setFillColor(ink.withAlphaComponent(0.91).cgColor)
        cg.fill(bounds)
        cg.setBlendMode(.multiply)
        texture(cg, in: bounds, amount: 0.28)
    }

    private func drawCornerMark(_ index: Int, in cg: CGContext) {
        cg.setLineWidth(1.7)
        switch index % 4 {
        case 0:
            cg.move(to: CGPoint(x: 5, y: 2))
            cg.addQuadCurve(to: CGPoint(x: 0, y: 9), control: CGPoint(x: 1, y: 6))
            cg.move(to: CGPoint(x: 11, y: 4))
            cg.addQuadCurve(to: CGPoint(x: 10, y: 16), control: CGPoint(x: 10, y: 10))
            cg.move(to: CGPoint(x: 17, y: 3))
            cg.addQuadCurve(to: CGPoint(x: 23, y: 11), control: CGPoint(x: 19, y: 7))
        case 1:
            cg.setLineWidth(1.45)
            cg.move(to: CGPoint(x: 36, y: 10))
            cg.addCurve(to: CGPoint(x: 16, y: 11), control1: CGPoint(x: 29, y: 4), control2: CGPoint(x: 17, y: 3))
            cg.addCurve(to: CGPoint(x: 22, y: 10), control1: CGPoint(x: 15, y: 19), control2: CGPoint(x: 25, y: 17))
            cg.addCurve(to: CGPoint(x: 2, y: 2), control1: CGPoint(x: 19, y: 3), control2: CGPoint(x: 6, y: 12))
            cg.move(to: CGPoint(x: 3, y: 9))
            cg.addLine(to: CGPoint(x: 1, y: 1))
            cg.addLine(to: CGPoint(x: 9, y: 2))
        case 2:
            cg.setLineWidth(1.35)
            cg.addLines(between: [.init(x: 2, y: 9), .init(x: 17, y: 11), .init(x: 6, y: 0),
                                  .init(x: 9, y: 16), .init(x: 15, y: 1), .init(x: 2, y: 9)])
            cg.move(to: CGPoint(x: 22, y: 5))
            cg.addLine(to: CGPoint(x: 22, y: 10))
            cg.move(to: CGPoint(x: 20, y: 7))
            cg.addLine(to: CGPoint(x: 25, y: 8))
        default:
            cg.move(to: CGPoint(x: 0, y: 3))
            cg.addCurve(to: CGPoint(x: 29, y: 6), control1: CGPoint(x: 8, y: 18), control2: CGPoint(x: 13, y: -6))
            cg.move(to: CGPoint(x: 6, y: 10))
            cg.addCurve(to: CGPoint(x: 25, y: 11), control1: CGPoint(x: 14, y: 14), control2: CGPoint(x: 16, y: 5))
        }
    }

    private static func gradient(_ colors: [Int]) -> CGGradient {
        CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                   colors: colors.map { NSColor(minoHex: $0).cgColor } as CFArray, locations: nil)!
    }

    // Unlike the coarse paper fibres of a note, a satin print has a fine,
    // stippled coating. Light falls across the same relief on every redraw.
    private static let grain: CGImage = {
        let n = 192
        let tile = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n,
                             space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        let pixels = tile.data!.assumingMemoryBound(to: UInt8.self)
        var state: UInt32 = 8421
        let heights = (0..<(n * n)).map { _ -> Int in
            state = state &* 1_664_525 &+ 1_013_904_223
            return Int(state >> 24)
        }
        for y in 0..<n {
            for x in 0..<n {
                let i = y * n + x
                let j = ((y + 1) % n) * n + (x + 1) % n
                let relief = heights[i] - heights[j]
                pixels[i] = UInt8(clamping: 157 + relief / 2 + heights[y * n + (x + 1) % n] / 6)
            }
        }
        return tile.makeImage()!
    }()

    private func texture(_ cg: CGContext, in bounds: CGRect, amount: CGFloat) {
        cg.saveGState()
        cg.clip(to: bounds)
        cg.setAlpha(amount)
        cg.interpolationQuality = .low
        let tile = CGFloat(Self.grain.width) / 2
        cg.draw(Self.grain, in: CGRect(x: bounds.minX, y: bounds.minY, width: tile, height: tile), byTiling: true)
        cg.restoreGState()
    }

    private func drawStock(in cg: CGContext) {
        let radius = min(1, scale)
        let outline = CGPath(roundedRect: paper, cornerWidth: radius, cornerHeight: radius, transform: nil)
        // A visible cut edge below the emulsion, with a soft cast shadow
        // under the free edge and tighter contact along the top.
        cg.saveGState()
        cg.translateBy(x: 0.15, y: -0.85 * scale)
        cg.setShadow(offset: CGSize(width: 1.7 * scale, height: -3.5 * scale), blur: 7 * scale,
                     color: NSColor(minoHex: 0x201810).withAlphaComponent(0.38).cgColor)
        cg.setFillColor(NSColor(minoHex: 0xB3ADA1).cgColor)
        cg.addPath(outline)
        cg.fillPath()
        let layered = (groupIndex ?? 0) > 0
        cg.setShadow(offset: CGSize(width: 0, height: layered ? 0.6 : -0.8), blur: layered ? 5 : 2.2,
                     color: NSColor(minoHex: 0x241C15).withAlphaComponent(layered ? 0.46 : 0.34).cgColor)
        cg.addPath(outline)
        cg.fillPath()
        cg.restoreGState()

        cg.saveGState()
        cg.addPath(outline)
        cg.clip()
        cg.drawLinearGradient(Self.gradient([0xF3F0E8, 0xFFFEFA, 0xF9F7F0, 0xEFECE4, 0xFCFAF5]),
                              start: CGPoint(x: paper.minX, y: paper.maxY),
                              end: CGPoint(x: paper.maxX, y: paper.minY), options: [])
        texture(cg, in: paper, amount: 0.105)
        cg.setStrokeColor(NSColor.white.withAlphaComponent(0.72).cgColor)
        cg.setLineWidth(1.05)
        cg.addPath(outline)
        cg.strokePath()
        cg.restoreGState()
        cg.setStrokeColor(NSColor(minoHex: 0x544A3B).withAlphaComponent(0.24).cgColor)
        cg.setLineWidth(0.45)
        cg.addPath(outline)
        cg.strokePath()
    }

    private func drawExposure(_ original: CGImage, in cg: CGContext) {
        // A shallow embossed edge catches light below the image opening.
        cg.setLineWidth(0.8)
        cg.setStrokeColor(NSColor.white.withAlphaComponent(0.85).cgColor)
        cg.stroke(photo.offsetBy(dx: 0.15, dy: -0.6))
        cg.setLineWidth(0.65)
        cg.setStrokeColor(NSColor(minoHex: 0x64594D).withAlphaComponent(0.4).cgColor)
        cg.stroke(photo.insetBy(dx: -0.28, dy: -0.28))
        cg.saveGState()
        cg.clip(to: photo)
        cg.interpolationQuality = .high
        cg.draw(original, in: photo)
        // A broad reflection on the finish, deliberately faint over text.
        cg.setAlpha(0.033)
        cg.setBlendMode(.screen)
        cg.drawLinearGradient(Self.gradient([0x36312C, 0xFFFDF4, 0x161310, 0x080706]),
                              start: CGPoint(x: photo.minX, y: photo.maxY),
                              end: CGPoint(x: photo.maxX, y: photo.minY), options: [])
        cg.restoreGState()
    }

    private func drawTape(in cg: CGContext) {
        // Washi tape with irregularly torn ends and a translucent backing.
        let honey = ordinal % 6 == 2
        let outline = CGMutablePath()
        outline.move(to: CGPoint(x: -36, y: -8))
        for sign: CGFloat in [1, -1] {
            outline.addLine(to: CGPoint(x: sign * 35, y: -sign * 8))
            for n in 1...24 {
                let x = 35.1 + 1.0 * sin(CGFloat(n) * 2.7 + sign) + 0.55 * cos(CGFloat(n) * 1.3)
                outline.addLine(to: CGPoint(x: sign * x, y: sign * (CGFloat(n) * 2 / 3 - 8)))
            }
        }
        outline.closeSubpath()
        cg.setShadow(offset: CGSize(width: 0.5, height: -0.9), blur: 2,
                     color: NSColor(minoHex: 0x382716).withAlphaComponent(0.32).cgColor)
        cg.setFillColor(NSColor(minoHex: honey ? 0xF3CB82 : 0xACC5AB).withAlphaComponent(0.75).cgColor)
        cg.addPath(outline)
        cg.fillPath()
        cg.setShadow(offset: .zero, blur: 0, color: nil)
        cg.addPath(outline)
        cg.clip()
        let bounds = CGRect(x: -37, y: -8, width: 74, height: 16)
        cg.setFillColor(NSColor(minoHex: honey ? 0x9E5A1C : 0x426958).withAlphaComponent(0.15).cgColor)
        // A quiet woven check or fine diagonal stripes, printed under the fibres.
        if honey {
            for x in stride(from: -42, through: 35, by: 7) {
                cg.fill(CGRect(x: x, y: -8, width: 2, height: 16))
            }
            for y in [-7, 0, 7] { cg.fill(CGRect(x: -37, y: y, width: 74, height: 2)) }
        } else {
            cg.saveGState()
            cg.rotate(by: -0.51)
            for x in stride(from: -42, through: 42, by: 6) {
                cg.fill(CGRect(x: x, y: -28, width: 2, height: 56))
            }
            cg.restoreGState()
        }
        texture(cg, in: bounds, amount: 0.22)
        cg.setStrokeColor(NSColor.white.withAlphaComponent(0.45).cgColor)
        cg.setLineWidth(0.9)
        cg.addPath(outline)
        cg.strokePath()
    }

    private func drawPin(in cg: CGContext) {
        // A fine steel point under a shallow, brushed brass or copper head.
        cg.setFillColor(NSColor(minoHex: 0x392D23).withAlphaComponent(0.45).cgColor)
        cg.fillEllipse(in: CGRect(x: -1.1, y: -0.6, width: 2.2, height: 1.35))
        cg.setLineCap(.round)
        cg.setLineWidth(1.35)
        cg.setStrokeColor(NSColor(minoHex: 0x584F43).cgColor)
        cg.strokeLineSegments(between: [.zero, CGPoint(x: -2.8, y: 7.6)])
        cg.setStrokeColor(NSColor(minoHex: 0xD3CAAE).cgColor)
        cg.setLineWidth(0.5)
        cg.strokeLineSegments(between: [CGPoint(x: -0.46, y: 0.45), CGPoint(x: -3, y: 7.6)])

        let face = CGRect(x: -8.55, y: 2.7, width: 11.4, height: 10.4)
        let paint = ordinal % 6 == 0 ? [0xF0D7A4, 0xCCAB70, 0x987037, 0xB79458]
                                    : [0xEAC2A5, 0xC28D71, 0x895741, 0xB5795D]
        cg.setShadow(offset: CGSize(width: 4.2 * scale, height: -6.5 * scale), blur: 5 * scale,
                     color: NSColor(minoHex: 0x24170E).withAlphaComponent(0.42).cgColor)
        cg.setFillColor(NSColor(minoHex: 0x695039).cgColor)
        cg.fillEllipse(in: face.offsetBy(dx: 0.4, dy: -0.83))
        cg.setShadow(offset: .zero, blur: 0, color: nil)
        cg.addEllipse(in: face)
        cg.clip()
        let light = CGPoint(x: -5.5, y: 11.3)
        cg.drawRadialGradient(Self.gradient(paint), startCenter: light, startRadius: 0.7,
                              endCenter: light, endRadius: 10, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        texture(cg, in: face, amount: 0.17)
        cg.setStrokeColor(NSColor(minoHex: 0xFFF3D4).withAlphaComponent(0.6).cgColor)
        cg.setLineWidth(0.5)
        cg.strokeEllipse(in: face.offsetBy(dx: 0.12, dy: -0.25))
    }

    private func drawMagnet(in cg: CGContext) {
        // A turned wood cap above a thin magnetic foot. The grain curves
        // across the face and stays aligned with the piece as it rotates.
        let face = CGRect(x: -7, y: -2.65, width: 14, height: 13.5)
        let ash = ordinal % 6 == 1
        let paint = ash ? [0xE6C999, 0xD2AA74, 0xB08555] : [0xC19975, 0xA07350, 0x785239]
        cg.setShadow(offset: CGSize(width: 2.3 * scale, height: -3.4 * scale), blur: 3.5 * scale,
                     color: NSColor(minoHex: 0x241A10).withAlphaComponent(0.38).cgColor)
        cg.setFillColor(NSColor(minoHex: 0x4F4339).cgColor)
        cg.fillEllipse(in: face.offsetBy(dx: 0.2, dy: -1.32))
        cg.setShadow(offset: .zero, blur: 0, color: nil)
        cg.setFillColor(NSColor(minoHex: ash ? 0x94734A : 0x604430).cgColor)
        cg.fillEllipse(in: face.offsetBy(dx: 0.15, dy: -0.85))
        cg.addEllipse(in: face)
        cg.clip()
        cg.drawLinearGradient(Self.gradient(paint), start: CGPoint(x: -5, y: 9), end: CGPoint(x: 4.5, y: -1.2),
                              options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        texture(cg, in: face, amount: 0.13)
        cg.translateBy(x: 0, y: face.midY)
        cg.rotate(by: ash ? -0.67 : 0.47)
        for i in -9...9 {
            let y = CGFloat(i) * 0.86 + sin(CGFloat(i) * 1.7) * 0.2
            let ink = i.isMultiple(of: 3) ? 0xFFE3B9 : 0x54321D
            cg.setStrokeColor(NSColor(minoHex: ink).withAlphaComponent(0.26).cgColor)
            cg.setLineWidth(0.32 + 0.12 * cos(y))
            cg.move(to: CGPoint(x: -8, y: y))
            cg.addCurve(to: CGPoint(x: 8, y: y + 0.5 * sin(y)), control1: CGPoint(x: -2, y: y + 1.2),
                        control2: CGPoint(x: 2, y: y - 1.6 + sin(y / 3)))
            cg.strokePath()
        }
    }
}

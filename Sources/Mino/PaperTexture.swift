import Accelerate
import CoreGraphics
import Foundation

/// A single sheet of pressed fibres, shared across all windows. The relief
/// comes from grazing light on the pulp, so it stays put while text scrolls.
enum PaperTexture {
    private static let tile: CGImage = {
        let side = 768
        var seed: UInt32 = 731
        func random() -> CGFloat {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return CGFloat(seed >> 8) / 16_777_216
        }
        // Filter the same pulp at three scales. A wrapped margin lets the
        // convolution see across the tile boundaries without a visible join.
        let pad = 12, width = side + 2 * pad
        var noise = [UInt8](repeating: 0, count: width * width)
        for y in 0..<side {
            for x in 0..<side { noise[(y + pad) * width + pad + x] = UInt8(random() * 256) }
        }
        for i in noise.indices {
            let x = i % width, y = i / width
            if x < pad || x >= side + pad || y < pad || y >= side + pad {
                let wrappedX = (x - pad + side) % side + pad
                let wrappedY = (y - pad + side) % side + pad
                noise[i] = noise[wrappedY * width + wrappedX]
            }
        }

        func soften(_ rows: UInt32, _ columns: UInt32) -> [UInt8] {
            var result = [UInt8](repeating: 128, count: side * side)
            noise.withUnsafeMutableBytes { src in
                result.withUnsafeMutableBytes { dst in
                    var input = vImage_Buffer(data: src.baseAddress, height: UInt(width), width: UInt(width), rowBytes: width)
                    var output = vImage_Buffer(data: dst.baseAddress, height: UInt(side), width: UInt(side), rowBytes: side)
                    let status = vImageTentConvolve_Planar8(&input, &output, nil, UInt(pad), UInt(pad),
                                                           rows, columns, 0, vImage_Flags(kvImageEdgeExtend))
                    assert(status == kvImageNoError)
                }
            }
            return result
        }
        let fine = soften(3, 3), medium = soften(7, 9), coarse = soften(19, 23)
        let image = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                              bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let rgba = image.data!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<side {
            let above = ((y + side - 1) % side) * side
            for x in 0..<side {
                let i = y * side + x
                let j = above + (x + side - 1) % side
                let peaks = (Int(fine[i]) - Int(fine[j])) / 5
                let hollows = (Int(medium[i]) - Int(medium[j])) * 3 / 4 + (Int(coarse[i]) - Int(coarse[j])) * 2
                let value = peaks + hollows + (Int(coarse[i]) - 128) / 2 + Int(random() * 15) - 7
                let opacity = UInt8(clamping: abs(value))
                let color: UInt8 = value > 0 ? opacity : 0
                rgba[4*i] = color
                rgba[4*i+1] = color
                rgba[4*i+2] = color
                rgba[4*i+3] = opacity
            }
        }
        // Fine curved strands are embedded at varying depths, with occasional
        // darker flecks where a short fibre crosses the light.
        image.setLineCap(.round)
        for _ in 0..<8700 {
            let x = random() * CGFloat(side), y = random() * CGFloat(side)
            let angle = random() * .pi
            let length = 1.5 + random() * 9
            let dx = length * cos(angle), dy = length * sin(angle)
            let fleck = random() < 0.026
            image.setStrokeColor(gray: random() > 0.46 ? 1 : 0, alpha: fleck ? 0.19 : 0.028 + random() * 0.07)
            image.setLineWidth(0.55 + random() * 1.05)
            image.move(to: CGPoint(x: x, y: y))
            if fleck {
                image.addLine(to: CGPoint(x: x + dx * 0.23, y: y + dy * 0.23))
            } else {
                image.addQuadCurve(to: CGPoint(x: x + dx, y: y + dy),
                                   control: CGPoint(x: x + dx * 0.5 - dy * 0.18, y: y + dy * 0.5 + dx * 0.18))
            }
            image.strokePath()
        }
        return image.makeImage()!
    }()

    static func draw(in cg: CGContext, bounds: CGRect, dark: Bool, sheetOrigin: CGPoint? = nil) {
        cg.saveGState()
        cg.clip(to: bounds)
        cg.setAlpha(sheetOrigin == nil ? 0.20 : (dark ? 0.44 : 0.70))
        cg.interpolationQuality = .medium
        let size = CGSize(width: tile.width / 2, height: tile.height / 2)
        cg.draw(tile, in: CGRect(origin: sheetOrigin ?? bounds.origin, size: size), byTiling: true)
        cg.restoreGState()
    }
}

/// A fixed profile sampled in paper coordinates. Growing a window exposes
/// more of the edge instead of stretching the existing irregularities.
struct PaperOutline {
    let origin: CGPoint
    private let first: Int

    init(id: UUID) {
        let bytes = id.uuid
        origin = CGPoint(x: -Int(bytes.0), y: -Int(bytes.1))
        first = Int(bytes.2) * 16 + Int(bytes.3)
    }

    private static let profile: [CGFloat] = {
        var state: UInt32 = 926
        let count = 8192
        var values = [CGFloat](repeating: 0, count: count)
        for (pitch, amplitude): (Int, CGFloat) in [(64, 0.72), (24, 0.39), (8, 0.26), (3, 0.19), (1, 0.19)] {
            var from: CGFloat = 0
            for i in stride(from: 0, to: count, by: pitch) {
                state = state &* 1_664_525 &+ 1_013_904_223
                let to = amplitude * (CGFloat(state >> 8) / 8_388_608 - 1)
                for j in 0..<min(pitch, count - i) {
                    let t = CGFloat(j) / CGFloat(pitch)
                    values[i + j] += from + (to - from) * t * t * (3 - 2 * t)
                }
                from = to
            }
        }
        return values
    }()

    func face(in bounds: CGRect) -> CGRect {
        var face = bounds.insetBy(dx: 2, dy: 2)
        face.size.height -= 1.5
        return face
    }

    // Torn fibres on the bottom rim reveal a little of the layer beneath.
    // Give that rim a second profile so its exposed width varies along the cut.
    func rim(in face: CGRect) -> CGPath {
        let profile = Self.profile
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: face.maxY + 3))
        for i in 0...Int(face.maxX * 2 + 4) {
            let width = 1.7 + 1.55 * profile[(first + i + 765) % profile.count]
            path.addLine(to: CGPoint(x: CGFloat(i) * 0.5, y: face.maxY - width))
        }
        path.addLine(to: CGPoint(x: face.maxX + 2, y: face.maxY + 3))
        path.closeSubpath()
        return path
    }

    func path(in face: CGRect) -> CGPath {
        let radius: CGFloat = 4
        let l = face.minX, r = face.maxX, t = face.minY, b = face.maxY
        let cut: CGFloat = 27
        let path = CGMutablePath()
        let noise = Self.profile
        func edge(to end: CGPoint, side: Int) {
            let start = path.currentPoint
            let dx = end.x - start.x, dy = end.y - start.y
            let length = max(abs(dx), abs(dy))
            let index = first + side * 1933
            let sign = dx + dy > 0 ? 1 : -1
            let offset = Int((dx == 0 ? start.y : start.x) * 2)
            for i in 1..<max(1, Int(length * 2)) {
                let distance = CGFloat(i) * 0.5
                let f = distance / length
                let sample = noise[(index + offset + i * sign) % noise.count]
                let delta = sample * min(1, min(distance, length - distance) / 4)
                path.addLine(to: CGPoint(x: start.x + dx * f + (dx == 0 ? delta : 0),
                                         y: start.y + dy * f + (dy == 0 ? delta : 0)))
            }
            path.addLine(to: end)
        }
        path.move(to: CGPoint(x: l + radius, y: t))
        edge(to: CGPoint(x: r - radius, y: t), side: 0)
        path.addQuadCurve(to: CGPoint(x: r, y: t + radius), control: CGPoint(x: r, y: t))
        edge(to: CGPoint(x: r, y: b - cut), side: 1)
        path.addQuadCurve(to: CGPoint(x: r - 2.5, y: b - 20), control: CGPoint(x: r, y: b - 23))
        path.addLine(to: CGPoint(x: r - 20, y: b - 2.5))
        path.addQuadCurve(to: CGPoint(x: r - cut, y: b), control: CGPoint(x: r - 23, y: b))
        edge(to: CGPoint(x: l + radius, y: b), side: 2)
        path.addQuadCurve(to: CGPoint(x: l, y: b - radius), control: CGPoint(x: l, y: b))
        edge(to: CGPoint(x: l, y: t + radius), side: 3)
        path.addQuadCurve(to: CGPoint(x: l + radius, y: t), control: CGPoint(x: l, y: t))
        path.closeSubpath()
        return path
    }
}

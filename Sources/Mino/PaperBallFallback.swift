import AppKit
import simd

extension PaperCrumple {
    /// Without Metal we only need one pose. Reuse the folded mesh and its
    /// normals, caching the light map independently of the note's tint.
    static func fallbackThumbnail(paper: NSColor, size: CGFloat = Note.ballSize.width) -> NSImage {
        let bounds = CGSize(width: size, height: size)
        let width = FoldedPaper.width
        guard let color = paper.usingColorSpace(.sRGB),
              let cg = CGContext(data: nil, width: width, height: width, bitsPerComponent: 8,
                                 bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = cg.data?.assumingMemoryBound(to: SIMD4<UInt8>.self) else { return NSImage(size: bounds) }
        let tint = SIMD3(Float(color.redComponent), Float(color.greenComponent), Float(color.blueComponent))
        let white = SIMD3<Float>(repeating: 1)
        let dark = simd_dot(tint, SIMD3(0.21, 0.72, 0.07)) < 0.5
        let back = tint + (white - tint) * (dark ? 0.22 : 0.17)
        for (i, sample) in FoldedPaper.lighting.enumerated() where sample.incidence.isFinite {
            let base = sample.reverse ? back : tint
            let slope = sample.incidence - 0.74
            let tone = slope * 0.37 + (dark ? 0.025 + 0.26 * max(0, slope) : 0)
            let fill: Float = dark ? 0.055 + 0.12 * sample.slope * sample.slope : 0
            let lit = fill + base + ((tone < 0 ? .zero : white) - base) * min(0.63, abs(tone))
            pixels[i] = SIMD4(SIMD3<UInt8>(simd_min(lit, white) * 255), 255)
        }
        guard let image = cg.makeImage() else { return NSImage(size: bounds) }
        return NSImage(cgImage: image, size: bounds)
    }
}

private enum FoldedPaper {
    struct Light {
        var incidence: Float = -.infinity
        var reverse = false
        var slope: Float = 0
    }

    static let width = Int(Note.ballSize.width) * 4
    static let lighting: [Light] = {
        let mesh = PaperMesh.shared
        var pixels = [Light](repeating: Light(), count: width * width)
        var depth = [Float](repeating: -.infinity, count: pixels.count)
        let center = Float(width) / 2
        func project(_ v: PaperMesh.Vertex) -> SIMD2<Float> {
            SIMD2(v.position.x, v.position.y) * 4 + (center - 0.5)
        }
        func cross(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { a.x * b.y - a.y * b.x }
        for i in stride(from: 0, to: mesh.indices.count, by: 3) {
            let a = mesh.poses[Int(mesh.indices[i])]
            let b = mesh.poses[Int(mesh.indices[i + 1])]
            let c = mesh.poses[Int(mesh.indices[i + 2])]
            let p = project(a), q = project(b), r = project(c)
            let area = cross(q - p, r - p)
            guard abs(area) > 0.0001 else { continue }
            let lo = simd_max(simd_min(p, simd_min(q, r)), .zero)
            let hi = simd_min(simd_max(p, simd_max(q, r)), SIMD2(repeating: Float(width - 1)))
            guard hi.x >= lo.x, hi.y >= lo.y else { continue }
            let face = simd_normalize(simd_cross(b.position - a.position, c.position - a.position))
            for y in Int(lo.y)...Int(hi.y) {
                for x in Int(lo.x)...Int(hi.x) {
                    let d = SIMD2(Float(x), Float(y)) - p
                    let v = cross(d, r - p) / area, w = cross(q - p, d) / area
                    let u = 1 - v - w
                    guard u >= 0, v >= 0, w >= 0 else { continue }
                    let index = y * width + x
                    let z = a.position.z * u + b.position.z * v + c.position.z * w
                    guard z >= depth[index] else { continue }
                    depth[index] = z
                    let normal = a.normal * u + b.normal * v + c.normal * w
                    let softness = 0.76 * simd_smoothstep(0.45, 0.95, simd_dot(face, normal))
                    let n = simd_normalize(face + (normal - face) * softness)
                    let incidence = simd_dot(area > 0 ? n : -n, SIMD3(-0.40, -0.54, 0.74))
                    pixels[index] = Light(incidence: incidence, reverse: area < 0, slope: 1 - abs(n.z))
                }
            }
        }
        return pixels
    }()
}

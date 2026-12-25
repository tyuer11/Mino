import Foundation
import simd

/// A rectangular piece of paper. Material coordinates never change, including
/// on the back of the sheet. Every face shares its edges with its neighbors.
struct PaperMesh {
    typealias Point = SIMD3<Float>
    static let intervals = 42
    static let size = SIMD2<Float>(320, 240)
    static let shared = PaperMesh()
    let material: [SIMD2<Float>]
    let indices: [UInt16]
    struct Vertex {
        let position: Point
        var normal = Point.zero
    }
    let poses: [Vertex]

    private struct Edge {
        let a, b: Int
        let length: Float
        let stiffness: Float
    }

    private init() {
        let columns = 36, rows = 27, stride = columns + 1
        var seed: UInt32 = 14351
        func noise() -> Float {
            seed = seed &* 1664525 &+ 1013904223
            return Float(seed >> 8) / 8_388_608 - 1
        }
        var uv = [SIMD2<Float>](), ripples = [SIMD3<Float>]()
        var flat = [Point](), faces = [UInt16](), edges = [Edge]()
        for row in 0...rows {
            for col in 0...columns {
                let u = (Float(col) + (col == 0 || col == columns ? 0 : noise()*0.29)) / Float(columns)
                let v = (Float(row) + (row == 0 || row == rows ? 0 : noise()*0.29)) / Float(rows)
                let coord = SIMD2(u,v)
                uv.append(coord)
                flat.append(Point((coord - 0.5) * Self.size, 0))
                ripples.append(Point(noise(), noise(), noise()))
            }
        }
        func edge(_ i: Int, _ j: Int, _ stiffness: Float = 1) {
            edges.append(Edge(a: i, b: j, length: simd_distance(flat[i], flat[j]), stiffness: stiffness))
        }
        for row in 0...rows {
            for col in 0...columns {
                let i = row*stride + col, j = i+stride
                if col < columns { edge(i,i+1) }
                if row < rows { edge(i,j) }
                if col == columns || row == rows { continue }
                let diagonal = simd_distance(flat[i],flat[j+1]) < simd_distance(flat[i+1],flat[j])
                let a = diagonal ? i : i+1, b = diagonal ? j+1 : j
                edge(a,b)
                // A weak spring across a hinge resists bending without locking it.
                edge(diagonal ? i+1 : i, diagonal ? j : j+1, 0.13)
                let f = diagonal ? [i,i+1,j+1, i,j+1,j] : [i,i+1,j, i+1,j+1,j]
                faces.append(contentsOf: f.map { UInt16($0) })
            }
        }
        material = uv
        indices = faces

        // Crumple once, from the flat sheet towards the center. Replay those
        // positions backwards on the GPU for every drop, at the display rate.
        var samples = [Vertex](repeating: Vertex(position: .zero), count: (Self.intervals+1)*flat.count)
        var points = flat
        for step in (0...Self.intervals).reversed() {
            let t = Float(step) / Float(Self.intervals)
            let guides = flat.indices.map { Self.tuck(flat[$0], ripple: ripples[$0], time: t) }
            for i in points.indices {
                points[i] = simd_mix(points[i], guides[i], Point(repeating: 0.58))
            }
            // Position-based strain constraints keep paper from stretching
            // freely while the outer parts of the sheet gather over the middle.
            for pass in 0..<7 {
                for index in edges.indices {
                    let edge = edges[pass % 2 == 0 ? index : edges.count - 1 - index]
                    let delta = points[edge.b] - points[edge.a]
                    let distance = max(0.001, simd_length(delta))
                    let correction = delta * ((1 - edge.length / distance) * (0.5 * edge.stiffness))
                    points[edge.a] += correction
                    points[edge.b] -= correction
                }
                for i in points.indices { points[i] += 0.062 * (guides[i] - points[i]) }
            }
            var lo = points[0], hi = points[0]
            for p in points { lo = simd_min(lo,p); hi = simd_max(hi,p) }
            let center = (lo+hi)*0.5
            let scale = 1 - 0.09 * (1 - smoothstep(0,0.31,t))
            for i in points.indices {
                let p = (points[i] - center) * scale
                let point = simd_mix(p,flat[i],Point(repeating: smoothstep(0.84,1,t)))
                samples[step*flat.count+i] = Vertex(position: point)
            }
            // Area weighted normals let the light wrap around the curved parts
            // of the sheet. The fragment stage keeps tight folds sharp.
            let base = step*flat.count
            for f in Swift.stride(from: 0, to: faces.count, by: 3) {
                let a = base+Int(faces[f]), b = base+Int(faces[f+1]), c = base+Int(faces[f+2])
                let n = simd_cross(samples[b].position - samples[a].position, samples[c].position - samples[a].position)
                samples[a].normal += n
                samples[b].normal += n
                samples[c].normal += n
            }
            for i in base..<(base+flat.count) {
                let n = samples[i].normal
                samples[i].normal = n / max(0.001,simd_length(n))
            }
        }
        poses = samples
    }

    /// Roll each corner over an oblique crease. The strip entering the bend
    /// keeps its arc length. Outside the bend the free end follows the tangent.
    private static func curl(_ p: Point, along axis: Point, hinge: Float, radius: Float,
                             progress: Float) -> Point {
        let angle = 2.85 * (1 - progress)
        let start = hinge + progress*32 - radius*angle*0.5
        let length = simd_dot(p,axis) - start
        guard length > 0, angle > 0 else { return p }
        let turn = min(angle, length/radius)
        let tail = length - radius*turn
        let shift = radius*sin(turn) + tail*cos(turn) - length
        let lift = radius*(1-cos(turn)) + tail*sin(turn)
        return p + axis*shift + Point(0,0,lift)
    }

    /// A pleat consumes width on both sides of its ridge. Opening the hinge
    /// restores exactly that length, carrying the ink along with the paper.
    private static func pleat(_ p: Point, axis: Point, at offset: Float, width: Float, angle: Float) -> Point {
        let span = min(width,max(-width,simd_dot(p,axis)-offset))
        return p + axis * (span*(cos(angle)-1)) + Point(0,0,(width-abs(span))*sin(angle))
    }

    /// Separate creases on the four corners, then gather the edges around
    /// the center. All wrinkles are attached to the material, not the screen.
    private static func tuck(_ p: Point, ripple: Point, time t: Float) -> Point {
        let corners: [(Point,Float,Float,Float,Float)] = [
            (Point(-0.8,-0.6,0), 109, 10, 0.32, 0.76),
            (Point(0.54,-0.842,0), 111, 9, 0.41, 0.88),
            (Point(0.76,0.65,0), 107, 12, 0.46, 0.97),
            (Point(-0.64,0.768,0), 119, 8, 0.29, 0.81)
        ]
        var rolled = p
        for (axis,line,width,start,end) in corners {
            rolled = curl(rolled, along: axis, hinge: line, radius: width, progress: smoothstep(start,end,t))
        }
        rolled = pleat(rolled, axis: Point(0.877,-0.48,0), at: -16, width: 24,
                       angle: 1.34 * (1 - smoothstep(0.17,0.66,t)))
        rolled = pleat(rolled, axis: Point(0.38,0.925,0), at: 11, width: 19,
                       angle: -1.06 * (1 - smoothstep(0.21,0.72,t)))
        let v = Point(rolled.x,rolled.y,0)
        let r = max(0.001,simd_length(v))
        let angle = atan2(v.y,v.x)
        let direction = v / r
        let lobe = 0.64*sin(3*angle + 1.2) + 0.46*cos(7*angle) + 0.46*sin(6*angle - 0.4)
        let rest = max(0, 175*pow(t,1.38) + 4*t*(1-t)*(5*lobe + 15*cos(2*angle)))
        let radius = 29 + 5*t + 2.2*lobe
        let bend = max(0,(r-rest)/radius)
        let theta = bend <= 1.5 ? bend : 1.5 + 1.4*tanh((bend-1.5)/1.4)
        let normal = Point(0,0,cos(theta)) - direction*sin(theta)
        let height = (1-cos(theta))*radius + rolled.z*smoothstep(0.0,0.36,t)
        let folded = direction * (min(r,rest) + sin(theta)*radius) + Point(0,0,height)
        let amount = 1 - smoothstep(0.09,0.94,t)
        let crinkle = 5*sin(p.x*0.094+p.y*0.052) + 3*cos(p.y*0.18-p.x*0.06)
        let ridge = max(0, 1 - abs(p.x*0.045+p.y*0.062-0.5))
        let valley = max(0, 1 - abs(p.x*0.059-p.y*0.036+1.3))
        let relief = crinkle + 4*ripple.z + 5*ridge - 4*valley
        return folded + amount * (normal*relief + 2*ripple)
    }
}

private func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
    let t = min(1,max(0,(x-a)/(b-a)))
    return t*t*(3-2*t)
}

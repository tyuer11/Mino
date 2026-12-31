import CoreGraphics
import Foundation

/// Distances are along the route. Each hop takes the time of a few steps.
/// The two wings are content slots. Only a real camera blocks the middle.
struct IslandTrack: Equatable {
    let bounds: CGRect
    let wing: CGFloat
    let first, home, leftEnd, lowerStart, lowerEnd, rightStart, ring: CGFloat
    let landing: CGFloat
    let hasCamera: Bool
    var hasRoom: Bool { wing >= 54 && bounds.height >= 20 && rightStart > leftEnd }
    var right: CGRect { CGRect(x: bounds.maxX - wing, y: bounds.minY, width: wing, height: bounds.height) }
    var left: CGRect { right.offsetBy(dx: wing - bounds.width, dy: 0) }
    let radius, smallHeight: CGFloat
    let ringCenter: CGPoint

    var duelArea: CGRect {
        let end = hasCamera ? left.maxX : right.minX
        return CGRect(x: bounds.minX + 12, y: bounds.minY,
                      width: max(0, end - bounds.minX - 12), height: bounds.height)
    }
    var canDuel: Bool { wing >= 20 && duelArea.width >= 40 && bounds.height >= 20 }

    init(in bounds: CGRect, wing: CGFloat, hasCamera: Bool) {
        self.bounds = bounds
        self.wing = wing
        self.hasCamera = hasCamera
        let rest = IslandPlay.restingCat(in: CGRect(x: 0, y: 0, width: wing, height: bounds.height))
        home = rest.midX
        first = min(home, rest.width / 2 + 14)
        leftEnd = max(home, wing - 26)
        let rightEdge = bounds.maxX - wing
        if hasCamera {
            // Keep the entire silhouette clear of the sensor until touchdown.
            // The last few points of each hop blend into the walking stride.
            let hop: CGFloat = 52
            lowerStart = leftEnd + hop
            lowerEnd = lowerStart + max(0, bounds.width - 2 * wing) + 19
            rightStart = lowerEnd + hop
            radius = min(6.6, bounds.height * 0.21)
            smallHeight = max(0, min(17, bounds.height * 0.56, (wing - 16) * 0.34))
            ringCenter = CGPoint(x: bounds.maxX - min(23.5, wing * 0.35),
                                 y: bounds.midY + min(5.5, bounds.height * 0.18))
            let biteX = ringCenter.x - rightEdge - radius - smallHeight * 22 / 14 * 0.44
            ring = rightStart + max(0, biteX - 18)
            landing = min(rightStart + 1, ring)
        } else {
            // On a regular display there is space for one uninterrupted
            // baseline, a full-size cat and a stationary horizontal counter.
            radius = min(7, bounds.height * 0.28)
            smallHeight = rest.height
            ringCenter = CGPoint(x: rightEdge + 16, y: bounds.midY)
            ring = ringCenter.x - bounds.minX - radius - rest.width * 0.44
            lowerStart = leftEnd
            lowerEnd = max(leftEnd, ring - 13)
            rightStart = lowerEnd
            landing = rightStart + 5
        }
    }

    func location(at distance: CGFloat, facingRight: Bool, pose: inout IslandCat)
        -> (x: CGFloat, descent: CGFloat, arc: CGFloat) {
        if !hasCamera || distance <= leftEnd { return (bounds.minX + distance, 0, 0) }
        if distance >= rightStart { return (right.minX + 18 + distance - rightStart, 0, 0) }
        if distance >= lowerStart && distance <= lowerEnd {
            return (bounds.minX + wing - 9.5 + distance - lowerStart, 1, 0)
        }

        // Parameterize both jumps from the upper ledge to the lower one.
        // Reverse travel retraces the same arc, including takeoff and landing.
        let leftHop = distance < lowerStart
        let phase = leftHop ? (distance - leftEnd) / (lowerStart - leftEnd)
                            : (rightStart - distance) / (rightStart - lowerEnd)
        let descending = leftHop == facingRight
        let t = max(0, min(1, (phase - 0.16) / 0.67))
        // Round the impacts over a few frames, keeping the flight ballistic.
        let ease: CGFloat = 0.10
        let u: CGFloat
        if t < ease { u = t * t / (2 * ease * (1 - ease)) }
        else if t > 1 - ease { u = 1 - (1 - t) * (1 - t) / (2 * ease * (1 - ease)) }
        else { u = (t - ease / 2) / (1 - ease) }

        let nearTop = min(1, phase / 0.16)
        let nearBottom = min(1, (1 - phase) / 0.17)
        // Plant the feet through the spring and release only after impact.
        // Otherwise a running stride can peek through between the two poses.
        pose.walk *= max(0, 1 - 2 * min(nearTop, nearBottom))
        pose.crouch = sin(.pi * nearTop) * 0.82 + sin(.pi * nearBottom)
        pose.airborne = min(1, min(t, 1 - t) * 6)
        pose.pitch = (descending ? 1 : -1) * min(1, (u - 0.23) * 2.5)
        let launch = leftHop ? bounds.minX + leftEnd : right.minX + 18
        let touchdown = leftHop ? bounds.minX + wing - 14 : right.minX + 14
        let stride = 4.5 * (1 - nearBottom) * (1 - nearBottom)
        let x = launch + (touchdown - launch) * u + (leftHop ? stride : -stride)
        return (x, u, 46 * u * (1 - u))
    }
}

/// One frame of the strip. Both the cat and the elastic ring use its contact
/// point, including when the view moves between displays.
struct IslandPlay {
    let bounds, right, cat: CGRect
    let pose: IslandCat
    let facesRight, hasCamera, crossing: Bool
    let compact, stretch: CGFloat
    let ringCenter: CGPoint
    let radius: CGFloat
    let contact: CGPoint

    static func restingCat(in wing: CGRect) -> CGRect {
        let height = max(0, min(21, wing.height - 6, wing.width * 0.41))
        let center = wing.midX + min(4, wing.width * 0.06)
        return CGRect(x: center - height * 11 / 14, y: wing.midY - height / 2,
                      width: height * 22 / 14, height: height)
    }

    init(track: IslandTrack, pet: IslandBehavior, celebration: CGFloat? = nil, attentive: Bool = false) {
        self.init(track: track, sample: pet.sample, celebration: celebration, attentive: attentive)
    }

    init(track: IslandTrack, sample: IslandBehavior.Sample, celebration: CGFloat? = nil, attentive: Bool = false) {
        bounds = track.bounds
        right = track.right
        hasCamera = track.hasCamera
        radius = track.radius
        ringCenter = track.ringCenter
        facesRight = sample.facesRight
        var pose = sample.pose
        pose.celebration = celebration
        pose.attentive = attentive
        let distance = track.hasRoom ? sample.distance : track.home
        crossing = hasCamera && distance > track.leftEnd && distance < track.rightStart
        let location = track.location(at: distance, facingRight: facesRight, pose: &pose)
        self.pose = pose
        let rest = Self.restingCat(in: track.left)
        let beneath = location.descent
        // Only the physical sensor forces the caption above the ring.
        let u = max(0, min(1, (location.x - right.minX + 27) / 23))
        compact = hasCamera && track.hasRoom ? u * u * (3 - 2 * u) : 0
        let smaller = max(beneath, compact)
        let height = rest.height + (track.smallHeight - rest.height) * smaller
        let width = height * 22 / 14
        stretch = sample.stretch
        let reach = min(7.6, track.radius * 1.17)
        contact = CGPoint(x: ringCenter.x - radius - stretch * reach, y: ringCenter.y - stretch * 1.35)
        let chinY = ringCenter.y - height * 3 / 32
        let upper = bounds.midY + (chinY - bounds.midY) * compact
        let lower = bounds.maxY + 1 + track.smallHeight / 2
        let y = upper + (lower - upper) * beneath - location.arc
        let cy = y + (chinY - y) * pose.bite - 1.35 * pose.pull
        cat = CGRect(x: location.x - pose.pull * reach - width / 2, y: cy - height / 2,
                     width: width, height: height)
    }

    /// Keep the far rim fixed, move the near rim with the muzzle and reduce
    /// the vertical diameter under tension. Even at full pull the loop stays open.
    func ringTransform(center: CGPoint, radius r: CGFloat) -> CGAffineTransform {
        let dx = (ringCenter.x - radius - contact.x) / 2
        let dy = (ringCenter.y - contact.y) / 2
        return CGAffineTransform(a: r + dx, b: dy, c: 0, d: r * (1 - 0.43 * stretch),
                                 tx: center.x - dx, ty: center.y - dy)
    }
}

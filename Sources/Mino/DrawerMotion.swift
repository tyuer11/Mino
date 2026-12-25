import Foundation

/// A single, reversible progress value drives the panel and edge tab together.
/// Velocity is in presentation fractions per second. We resume at the last
/// displayed position instead of the old animation's intended destination.
struct DrawerMotion {
    private(set) var progress = 0.0
    private(set) var velocity = 0.0
    private(set) var duration = 0.0
    private(set) var target = 0.0
    private var initial = 0.0
    private var tangent = 0.0
    private var start = 0.0

    mutating func begin(show: Bool, at time: TimeInterval, reduced: Bool) {
        start = time
        initial = progress
        target = show ? 1 : 0
        let distance = abs(target - initial)
        let fullDuration = reduced ? 0.12 : (show ? 0.37 : 0.30)
        duration = distance < 0.0001 ? 0 : fullDuration * (0.36 + 0.64 * sqrt(distance))
        // When reversing, brake briefly instead of teleporting or overshooting.
        tangent = min(3 * (1 - initial), max(-3 * initial, velocity * duration))
    }

    @discardableResult
    mutating func advance(to time: TimeInterval) -> Bool {
        let t = duration > 0 ? min(1, max(0, (time - start) / duration)) : 1
        if t >= 1 {
            progress = target
            velocity = 0
            return true
        }
        let u = 1 - t
        // A slightly earlier peak on entry lets the list settle softly.
        let curve = target == 1 ? 1 - u * u * u * (1 + 3 * t) : t * t * (3 - 2 * t)
        let slope = target == 1 ? 12 * u * u * t : 6 * t * u
        progress = min(1, max(0, initial + (target - initial) * curve + tangent * t * u * u))
        velocity = ((target - initial) * slope + tangent * u * (1 - 3 * t)) / duration
        return false
    }
}

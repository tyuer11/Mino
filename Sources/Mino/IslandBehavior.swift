import Foundation

/// A pet has a current place and activity, not a repeating animation timeline.
/// Only make a new choice at a decision point. Drawing a second time (or
/// opening the drawer) must never change the random choices or the location.
struct IslandBehavior {
    enum Activity { case rest, watch, wash, scratch, nap, turn, walk, tug }
    struct Sample {
        var pose: IslandCat
        var distance: CGFloat
        var facesRight: Bool
        var stretch: CGFloat = 0
    }
    private struct Tug {
        let start, duration, force: CGFloat
    }

    let track: IslandTrack
    private(set) var activity = Activity.rest
    private(set) var time: CGFloat = 0
    private var elapsed: CGFloat = 0
    private var duration: CGFloat = 0
    private var distance, destination: CGFloat
    private var facingRight = true
    private var queuedWalk = false
    private var approachingRing = false
    private var tugs = [Tug]()
    private var nextPlay: CGFloat = 0
    private var blinkAt: CGFloat = 0
    private var flickAt: CGFloat = 0
    private var energy: CGFloat = 0.84
    private var curiosity: CGFloat = 0.5
    private var lastRest: Activity?
    private var decisionsHere = 0

    init(track: IslandTrack) {
        self.track = track
        distance = track.home
        destination = track.home
    }

    var tugCount: Int { activity == .tug ? tugs.count : 0 }
    var animated: Bool {
        switch activity {
        case .turn, .walk, .scratch, .wash, .tug: return true
        default: return false
        }
    }

    mutating func noticedChange() { curiosity = 1 }

    mutating func advance<R: RandomNumberGenerator>(by dt: CGFloat, hasRing: Bool, attentive: Bool,
                                                    using rng: inout R) {
        if duration == 0 {
            duration = .random(in: 1.6...3.4, using: &rng)
            blinkAt = .random(in: 0.5...3.6, using: &rng)
            flickAt = .random(in: 0.8...6, using: &rng)
        }
        time += dt
        elapsed += dt
        if time > blinkAt + 0.25 { blinkAt = time + .random(in: 1.1...5.2, using: &rng) }
        if time > flickAt + 0.44 { flickAt = time + .random(in: 2...8, using: &rng) }
        if activity == .nap {
            energy = min(1, energy + dt * 0.11)
            if attentive && duration - elapsed > 0.42 { duration = elapsed + 0.42 }
        } else {
            let cost: CGFloat = activity == .walk ? 0.036 : activity == .tug ? 0.07 : 0.008
            energy = max(0, energy - dt * cost)
        }
        curiosity = min(1, curiosity + dt * 0.022)
        if !hasRing {
            approachingRing = false
            if activity == .tug {
                // A checklist can be removed mid-action. Finish this step
                // from the current position, with no phantom progress ring.
                distance = sample.distance
                head(to: track.landing, using: &rng)
                elapsed = 0
            }
        }
        while elapsed >= duration {
            elapsed -= duration
            switch activity {
            case .turn:
                facingRight.toggle()
                if queuedWalk {
                    queuedWalk = false
                    startWalk(using: &rng)
                    continue
                }
            case .walk:
                distance = destination
                decisionsHere = 0
                if approachingRing && hasRing {
                    approachingRing = false
                    play(using: &rng)
                    continue
                }
            case .tug:
                distance = track.landing
                nextPlay = time + .random(in: 7...23, using: &rng)
                curiosity = 0
                decisionsHere += 1
            default: break
            }
            choose(hasRing: hasRing, attentive: attentive, using: &rng)
        }
    }

    private mutating func choose<R: RandomNumberGenerator>(hasRing: Bool, attentive: Bool, using rng: inout R) {
        let nearRing = track.hasRoom && distance >= track.rightStart
        let below = track.hasCamera && distance >= track.lowerStart && distance <= track.lowerEnd
        let atHome = abs(distance - track.home) < 2
        let chance = CGFloat.random(in: 0...1, using: &rng)
        // Even at the ring the cat can simply settle, look around or leave.
        // An approach is always a real walk; never move it into a bite pose.
        if nearRing && hasRing && time >= nextPlay && activity != .tug &&
            chance < (decisionsHere == 0 ? 0.12 : 0.21) + 0.27 * curiosity {
            approachingRing = true
            head(to: track.ring, using: &rng)
            return
        }
        let wander: CGFloat = below ? 0.60 : decisionsHere == 0 ? 0.12 : 0.33
        let restless = decisionsHere >= (below ? 2 : 4)
        if track.hasRoom && (restless || CGFloat.random(in: 0...1, using: &rng) < wander) {
            let go = CGFloat.random(in: 0...1, using: &rng)
            let target: CGFloat
            if !atHome && (go < 0.15 || energy < 0.22 && go < 0.55) {
                target = track.home
            } else if !nearRing && go > 0.76 - curiosity * 0.26 {
                target = .random(in: track.rightStart...track.landing, using: &rng)
            } else if go < 0.38 && distance > track.leftEnd {
                target = .random(in: track.first...track.leftEnd, using: &rng)
            } else {
                target = .random(in: track.lowerStart...track.lowerEnd, using: &rng)
            }
            if abs(target - distance) > 3 {
                head(to: target, using: &rng)
                return
            }
        }

        var choices: [Activity] = [.watch, .wash, .scratch, .rest, .rest, .turn]
        if attentive { choices += [.watch, .wash] }
        if !attentive && !below {
            choices += Array(repeating: .nap, count: energy < 0.34 ? 5 : atHome ? 2 : 1)
        }
        choices.removeAll { $0 == lastRest }
        activity = choices.randomElement(using: &rng) ?? .rest
        lastRest = activity
        decisionsHere += 1
        switch activity {
        case .nap: duration = .random(in: 3.2...8.8, using: &rng)
        case .scratch: duration = .random(in: 0.9...2.35, using: &rng)
        case .wash: duration = .random(in: 0.8...1.65, using: &rng)
        case .watch: duration = .random(in: 1.1...2.6, using: &rng)
        case .turn: duration = .random(in: 0.31...0.54, using: &rng)
        default: duration = .random(in: 1.25...4.25, using: &rng)
        }
        if below { duration = min(duration, 1.45) }
    }

    private mutating func head<R: RandomNumberGenerator>(to target: CGFloat, using rng: inout R) {
        destination = target
        if facingRight != (target >= distance) {
            queuedWalk = true
            activity = .turn
            duration = .random(in: 0.3...0.48, using: &rng)
        } else {
            startWalk(using: &rng)
        }
    }

    private mutating func startWalk<R: RandomNumberGenerator>(using rng: inout R) {
        activity = .walk
        let speed = CGFloat.random(in: 69...105, using: &rng)
        duration = 0.38 + abs(destination - distance) / speed
    }

    private mutating func play<R: RandomNumberGenerator>(using rng: inout R) {
        activity = .tug
        tugs.removeAll(keepingCapacity: true)
        let count = Int.random(in: 1...4, using: &rng)
        var cursor = CGFloat.random(in: 0.22...0.46, using: &rng)
        for _ in 0..<count {
            let length = CGFloat.random(in: 0.44...0.76, using: &rng)
            tugs.append(Tug(start: cursor, duration: length, force: .random(in: 0.55...1, using: &rng)))
            cursor += length + .random(in: 0.08...0.30, using: &rng)
        }
        duration = cursor + 0.65
    }

    var sample: Sample {
        func smooth(_ value: CGFloat) -> CGFloat {
            let x = min(1, max(0, value))
            return x * x * (3 - 2 * x)
        }
        func envelope(_ fade: CGFloat) -> CGFloat {
            smooth(elapsed / fade) * smooth((duration - elapsed) / fade)
        }
        func pulse(_ age: CGFloat, _ length: CGFloat) -> CGFloat {
            guard age > 0, age < length else { return 0 }
            return pow(sin(.pi * age / length), 2)
        }
        var pet = Sample(pose: IslandCat(time: time), distance: distance, facesRight: facingRight)
        pet.pose.blink = pulse(time - blinkAt, 0.25)
        pet.pose.flick = pulse(time - flickAt, 0.44)
        switch activity {
        case .rest: break
        case .watch: pet.pose.look = envelope(0.34)
        case .wash: pet.pose.paw = envelope(0.35)
        case .scratch: pet.pose.scratch = envelope(0.2)
        case .nap: pet.pose.nap = envelope(0.42)
        case .turn:
            pet.pose.pivot = pulse(elapsed, duration)
            if elapsed >= duration / 2 { pet.facesRight.toggle() }
        case .walk:
            // Constant cruising speed with short acceleration and braking.
            let ramp = min(0.26, duration * 0.34)
            let remaining = duration - elapsed
            let travel: CGFloat
            if elapsed < ramp { travel = elapsed * elapsed / (2 * ramp) }
            else if remaining < ramp { travel = duration - ramp - remaining * remaining / (2 * ramp) }
            else { travel = elapsed - ramp / 2 }
            let delta = (destination - distance) * travel / (duration - ramp)
            pet.distance += delta
            pet.pose.walk = envelope(ramp)
            pet.pose.stride = abs(delta) * .pi / 10
        case .tug:
            guard let last = tugs.last else { break }
            let release = last.start + last.duration
            pet.pose.bite = smooth(elapsed / 0.18) * (1 - smooth((elapsed - release) / 0.12))
            if elapsed >= release {
                let t = elapsed - release
                // Back up a little after letting go, without snapping home.
                let retreat = smooth((t - 0.18) / 0.48)
                pet.distance += (track.landing - distance) * retreat
                pet.pose.walk = pulse(t - 0.18, 0.48)
                pet.pose.stride = -retreat * .pi
                pet.stretch = last.force * exp(-7.8 * t) * cos(22 * t)
                pet.pose.pull = last.force * (1 - smooth(t / 0.23))
            } else if let tug = tugs.last(where: { elapsed >= $0.start }) {
                let t = (elapsed - tug.start) / tug.duration
                let ease = smooth(t / 0.7) * (tug.start == last.start ? 1 : 1 - smooth((t - 0.7) / 0.3))
                pet.pose.pull = tug.force * ease
                pet.stretch = pet.pose.pull
            }
        }
        return pet
    }
}

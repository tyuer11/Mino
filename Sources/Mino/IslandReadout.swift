import AppKit

struct IslandProgress: Equatable {
    var notes = 0
    var completed = 0
    var total = 0
    var remaining: Int { total - completed }
    var finished: Bool { total > 0 && remaining == 0 }
    var description: String {
        total == 0 ? "\(notes) 张便签，无待办" : "还剩 \(remaining) 项，已完成 \(completed) 项，共 \(total) 项"
    }
}

/// A refresh can also be a pin, a drag or a settings change. Only rescan
/// changed text, and never depend on the current query or drawer page.
struct IslandCounter {
    private struct Entry {
        let modified: Date
        let completed, total: Int
    }
    private var entries: [UUID: Entry] = [:]

    mutating func count(_ notes: [Note]) -> IslandProgress {
        var result = IslandProgress()
        var active = [UUID: Entry]()
        for note in notes where !note.isDraft && (note.status == .open || note.status == .closed) {
            let value: Entry
            if let cached = entries[note.id], cached.modified == note.modified {
                value = cached
            } else {
                let counts = note.checklistProgress
                value = Entry(modified: note.modified, completed: counts?.completed ?? 0, total: counts?.total ?? 0)
            }
            active[note.id] = value
            result.notes += 1
            result.total += value.total
            result.completed += value.completed
        }
        entries = active
        return result
    }
}

/// All dimensions are relative to the solid black body, excluding the shoulders.
@MainActor
final class IslandReadout: NSView {
    var style = IslandCatStyle.ginger {
        didSet {
            guard style != oldValue else { return }
            needsDisplay = true
            let track = self.track
            guard active, !isHiddenOrHasHiddenAncestor, window?.occlusionState.contains(.visible) == true,
                  !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, track.canDuel else {
                challenge = nil
                return
            }
            let now = CACurrentMediaTime()
            let reset = IslandBehavior(track: track)
            let current = pet.flatMap { $0.track == track ? $0.sample : nil }
            challenge = Challenge(previous: oldValue, origin: current ?? reset.sample, home: track.home, now: now)
            pet = reset
            tick(at: now)
        }
    }
    var wing: CGFloat = 0 { didSet { needsDisplay = true } }
    var hasCamera = false { didSet { needsDisplay = true } }
    var attentive = false { didSet { if oldValue != attentive { needsDisplay = true } } }
    var active = false { didSet { if active != oldValue { updateTimer() } } }
    var progress = IslandProgress() {
        didSet {
            guard progress != oldValue else { return }
            pet?.noticedChange()
            if progress.finished, oldValue.remaining > 0, progress.completed > oldValue.completed {
                celebration = CACurrentMediaTime()
            } else if !progress.finished {
                celebration = nil
            }
            needsDisplay = true
        }
    }
    private var celebration: CFTimeInterval?
    private(set) var challenge: Challenge?
    private var timer: Timer?
    private var link: CADisplayLink?
    private var pet: IslandBehavior?
    private var random = SystemRandomNumberGenerator()
    private var lastTick: CFTimeInterval?
    private let crossing = IslandCrossing()

    /// If the resident is across the camera, bring it back along the same
    /// route before the challenger arrives. Keep the selected style live
    /// throughout, so further clicks can replace the encounter immediately.
    struct Challenge {
        let previous: IslandCatStyle
        let started, arrival: CFTimeInterval
        let facingRight: Bool
        private let origin: IslandBehavior.Sample
        private let distance: CGFloat

        init(previous: IslandCatStyle, origin: IslandBehavior.Sample, home: CGFloat, now: CFTimeInterval) {
            self.previous = previous
            self.origin = origin
            started = now
            distance = home - origin.distance
            arrival = abs(distance) > 2 ? now + 0.16 + abs(distance) / 240 : now
            facingRight = arrival == started ? origin.facesRight : distance > 0
        }

        func returning(at now: CFTimeInterval) -> IslandBehavior.Sample? {
            guard now < arrival else { return nil }
            let age = max(0, now - started)
            let u = age / (arrival - started)
            let travel = distance * u * u * (3 - 2 * u)
            var pose = IslandCat(time: origin.pose.time + age)
            if facingRight != origin.facesRight && age < 0.16 {
                pose.pivot = pow(sin(.pi * age / 0.16), 2)
            }
            pose.walk = min(1, 8 * u, 8 * (1 - u))
            pose.stride = abs(travel) * .pi / 10
            return IslandBehavior.Sample(pose: pose, distance: origin.distance + travel,
                                         facesRight: age < 0.08 ? origin.facesRight : facingRight)
        }
    }

    override var isFlipped: Bool { true }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.removeObserver(self)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(updateTimer),
                name: NSWindow.didChangeOcclusionStateNotification, object: window)
            workspace.addObserver(self, selector: #selector(updateTimer),
                name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        }
        updateTimer()
    }

    @objc private func updateTimer() {
        timer?.invalidate()
        timer = nil
        link?.invalidate()
        link = nil
        lastTick = nil
        crossing.hide()
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            pet = nil
            celebration = nil
            challenge = nil
            needsDisplay = true
            return
        }
        guard active, window?.occlusionState.contains(.visible) == true else {
            challenge = nil
            return
        }
        tick(at: CACurrentMediaTime())
    }

    private func scheduleTick() {
        // Follow the view between displays and sample each jump at presentation
        // time. Blinks and breathing don't need a full-rate display link.
        if challenge != nil || pet?.animated == true || celebration != nil {
            guard link == nil else { return }
            timer?.invalidate()
            timer = nil
            let link = displayLink(target: self, selector: #selector(displayFrame(_:)))
            let fps = Float(max(30, min(120, window?.screen?.maximumFramesPerSecond ?? 60)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, fps), maximum: fps, preferred: fps)
            link.add(to: .main, forMode: .common)
            self.link = link
            return
        }
        guard timer == nil else { return }
        link?.invalidate()
        link = nil
        let interval = 1.0 / 14
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                self.tick(at: CACurrentMediaTime())
            }
        }
        timer.tolerance = interval / 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @objc private func displayFrame(_ sender: CADisplayLink) {
        guard sender === link else { return }
        tick(at: sender.targetTimestamp)
    }

    private var track: IslandTrack { IslandTrack(in: bounds, wing: wing, hasCamera: hasCamera) }

    private func tick(at now: CFTimeInterval) {
        guard active else { crossing.hide(); return }
        defer { scheduleTick() }
        guard wing >= 20, !bounds.isEmpty else {
            challenge = nil
            crossing.hide()
            return
        }
        let track = self.track
        if pet?.track != track {
            challenge = nil
            pet = IslandBehavior(track: track)
        }
        let delta = min(0.1, max(0, now - (lastTick ?? now)))
        lastTick = now
        if let challenge, now - challenge.arrival >= IslandDuel.duration { self.challenge = nil }
        if challenge == nil {
            pet?.advance(by: delta, hasRing: progress.total > 0, attentive: attentive, using: &random)
        }
        if let celebration, now - celebration > 1.35 { self.celebration = nil }
        let scene = frame(track, now: now)
        if scene.crossing {
            crossing.show(over: self, scene: scene, style: challenge?.previous ?? style)
        } else {
            crossing.hide()
        }
        needsDisplay = true
    }

    private func frame(_ track: IslandTrack, now: CFTimeInterval) -> IslandPlay {
        if let sample = challenge?.returning(at: now) {
            return IslandPlay(track: track, sample: sample)
        }
        let elapsed = celebration.map { CGFloat((now - $0) / 1.35) }
        if let pet, pet.track == track {
            return IslandPlay(track: track, pet: pet, celebration: elapsed, attentive: attentive)
        }
        return IslandPlay(track: track, pet: IslandBehavior(track: track))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard wing >= 20, let context = NSGraphicsContext.current?.cgContext else { return }
        let track = self.track
        let now = lastTick ?? CACurrentMediaTime()
        let scene = frame(track, now: now)
        if let challenge, track.canDuel, now >= challenge.arrival {
            IslandDuel(from: challenge.previous, to: style, elapsed: now - challenge.arrival,
                       arena: track.duelArea, home: scene.cat, facingRight: challenge.facingRight).draw(in: context)
            Self.drawCounter(progress, scene: scene, in: context)
        } else {
            Self.draw(scene, style: challenge?.previous ?? style, progress: progress, in: context)
        }
    }

    static func draw(_ scene: IslandPlay, style: IslandCatStyle, progress: IslandProgress, in c: CGContext) {
        if !scene.crossing { drawCat(scene, style: style, in: c) }
        drawCounter(progress, scene: scene, in: c)
    }

    static func drawCat(_ scene: IslandPlay, style: IslandCatStyle, in c: CGContext) {
        style.draw(in: c, rect: scene.cat, pose: scene.pose, facesRight: scene.facesRight)
    }

    private static func drawCounter(_ progress: IslandProgress, scene: IslandPlay, in c: CGContext) {
        let rect = scene.right
        let compact = scene.compact
        c.saveGState()
        defer { c.restoreGState() }
        c.clip(to: rect)
        let color = NSColor(minoHex: progress.finished ? 0x9BD8AA : 0xFFC477)
        let count = progress.total == 0 ? progress.notes : progress.remaining
        let label = progress.finished ? "完成" : count > 99 ? "99+" : progress.total == 0 ? String(count) : "余\(count)"
        let size: CGFloat = progress.finished ? 11 : label.count > 2 ? 11.5 : progress.total == 0 ? 14 : 13
        let text = label as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold),
            .foregroundColor: progress.finished ? color : NSColor(minoHex: 0xFFF3E3)
        ]
        let measure = text.size(withAttributes: attributes)
        let width = 20 + ceil(measure.width)
        let outer = min(15, rect.width * 0.23)
        let inner = min(7, rect.width * 0.11)
        let room = rect.width - outer - inner
        let fixed = !scene.hasCamera && rect.width >= 54
        let factor = fixed ? min(1, (rect.width - 40) / measure.width) : min(1, room / width)
        let x = fixed ? scene.ringCenter.x - 8 * factor : rect.minX + inner + (room - width * factor) / 2
        let origin = CGPoint(x: x + 8 * factor, y: rect.midY)

        // Give the cat space to stay on this side. The caption rises first,
        // then the intact ring slides underneath. Only the ring can stretch.
        let lift = compact * (2 - compact)
        let small = min(factor, 19.5 / measure.width, min(11.5, rect.height * 0.36) / size)
        let scale = factor + (small - factor) * lift
        let textX = (x + 20 * factor) * (1 - lift) + (scene.ringCenter.x - measure.width * small / 2) * lift
        c.saveGState()
        c.translateBy(x: textX, y: rect.midY - rect.height * 0.26 * lift)
        c.scaleBy(x: scale, y: scale)
        text.draw(at: CGPoint(x: 0, y: -measure.height / 2), withAttributes: attributes)
        c.restoreGState()

        c.setLineCap(.round)
        c.setLineJoin(.round)
        c.setStrokeColor(color.cgColor)
        let center = CGPoint(x: origin.x + (scene.ringCenter.x - origin.x) * compact * compact,
                             y: origin.y + (scene.ringCenter.y - origin.y) * lift)
        let radius = fixed ? scene.radius : 7 * factor * (1 - compact) + scene.radius * compact
        if progress.total == 0 {
            c.translateBy(x: center.x, y: center.y)
            c.scaleBy(x: radius / 7, y: radius / 7)
            c.setLineWidth(1.6)
            c.move(to: CGPoint(x: -6, y: -5))
            c.addQuadCurve(to: CGPoint(x: -4, y: -7), control: CGPoint(x: -6, y: -7))
            c.addLine(to: CGPoint(x: 4, y: -7))
            c.addQuadCurve(to: CGPoint(x: 6, y: -5), control: CGPoint(x: 6, y: -7))
            c.addLine(to: CGPoint(x: 6, y: 3))
            c.addLine(to: CGPoint(x: 2, y: 7))
            c.addLine(to: CGPoint(x: -4, y: 7))
            c.addQuadCurve(to: CGPoint(x: -6, y: 5), control: CGPoint(x: -6, y: 7))
            c.closePath()
            c.move(to: CGPoint(x: -2.5, y: -2.5)); c.addLine(to: CGPoint(x: 2.5, y: -2.5))
            c.move(to: CGPoint(x: -2.5, y: 1)); c.addLine(to: CGPoint(x: 0.5, y: 1))
            c.strokePath()
            return
        }

        let transform = scene.ringTransform(center: center, radius: radius)
        c.setLineWidth(min(2.15, radius * 0.34))
        c.setStrokeColor(NSColor(minoHex: 0x66513F).cgColor)
        let outline = CGMutablePath()
        outline.addEllipse(in: CGRect(x: -1, y: -1, width: 2, height: 2), transform: transform)
        c.addPath(outline)
        c.strokePath()
        c.setStrokeColor(color.cgColor)
        if progress.completed > 0 {
            let end = 2 * CGFloat.pi * CGFloat(progress.completed) / CGFloat(progress.total) - .pi / 2
            let arc = CGMutablePath()
            arc.addArc(center: .zero, radius: 1, startAngle: -.pi / 2, endAngle: end,
                       clockwise: false, transform: transform)
            c.addPath(arc)
            c.strokePath()
        }
        if progress.finished {
            c.setLineWidth(1.5)
            c.move(to: CGPoint(x: -0.46, y: 0).applying(transform))
            c.addLine(to: CGPoint(x: -0.14, y: 0.31).applying(transform))
            c.addLine(to: CGPoint(x: 0.49, y: -0.36).applying(transform))
            c.strokePath()
        }
    }
}

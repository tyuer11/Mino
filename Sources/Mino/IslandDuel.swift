import AppKit

/// One sampled frame of the same encounter in the settings preview and on the island.
/// The challenger always enters from the right. Time is in seconds, distances in cat heights.
struct IslandDuel {
    static let duration: CGFloat = 4
    static let impact: CGFloat = 2.32

    struct Cat {
        let style: IslandCatStyle
        let rect: CGRect
        let facesRight: Bool
        let pose: IslandCat

        func draw(in c: CGContext) {
            style.draw(in: c, rect: rect, pose: pose, facesRight: facesRight)
        }
    }

    let arena: CGRect
    let resident: Cat
    let challenger: Cat
    private let call: CGPoint
    private let voice, burst, escape: CGFloat

    init(from previous: IslandCatStyle, to selected: IslandCatStyle, elapsed t: CGFloat,
         arena: CGRect, home: CGRect, facingRight: Bool = true) {
        self.arena = arena
        func ramp(_ start: CGFloat, _ end: CGFloat) -> CGFloat {
            let u = min(1, max(0, (t - start) / (end - start)))
            return u * u * (3 - 2 * u)
        }
        func beat(_ start: CGFloat, _ peak: CGFloat, _ end: CGFloat) -> CGFloat {
            ramp(start, peak) * (1 - ramp(peak, end))
        }
        func mix(_ a: CGFloat, _ b: CGFloat, _ u: CGFloat) -> CGFloat { a + (b - a) * u }
        func rect(_ x: CGFloat, _ feet: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: x - h * 11 / 14, y: feet - h, width: h * 22 / 14, height: h)
        }

        // Keep room for both tails in a 66pt wing. Across a flat menu bar
        // the call fits between the cats instead of above them.
        let h = min(home.height, arena.width / 3.65)
        let high = arena.height - h >= 13 || arena.width < 3.2 * h + 28
        let feet = high ? arena.maxY - 2 : arena.midY + h / 2
        let center = min(arena.midX, home.midX + 1.55 * h)
        let space = min(center - arena.minX, arena.maxX - center)
        let gap = min(space - 0.8 * h, high ? h : 0.8 * h + 14)
        let guardX = min(gap, 0.96 * h)
        let enter = ramp(0, 0.46)
        let close = ramp(1.36, 1.73)
        let separation = mix(gap, guardX, close)
        call = CGPoint(x: center, y: high ? (arena.minY + feet - h) / 2 + 0.6 : arena.midY)
        var old = IslandCat(time: t)
        var new = IslandCat(time: t - Self.duration)

        // The resident calls first. A short pause between the two syllables
        // leaves the ears pinned even as the jaw closes partway.
        func yowl(_ start: CGFloat) -> CGFloat {
            ramp(start, start + 0.09) * (1 - 0.58 * beat(start + 0.11, start + 0.20, start + 0.28))
                * (1 - ramp(start + 0.39, start + 0.53))
        }
        old.roar = yowl(0.39)
        new.roar = yowl(0.92)
        voice = high && feet - h - arena.minY < 10 ? 0 : max(old.roar, new.roar)
        old.arch = ramp(1.24, 1.53) * (1 - ramp(2.4, 2.58))
        new.arch = ramp(1.39, 1.69) * (1 - ramp(2.49, 2.83))
        let hop = beat(1.45, 1.55, 1.68)
        let dodge = beat(1.79, 1.95, 2.12)
        let recoil = beat(Self.impact, 2.44, 2.65)
        old.swat = beat(1.79, 1.91, 2.09)
        new.swat = beat(2.20, Self.impact, 2.56)
        new.arch *= 1 - 0.65 * dodge
        new.crouch = dodge
        old.blink = beat(Self.impact - 0.03, 2.38, 2.51)
        burst = beat(Self.impact - 0.025, 2.37, 2.55)

        // Spin through the front view, then accelerate out of the clipped
        // left edge. Tie the paw cycle to travel, independent of frame rate.
        let flee = pow(min(1, max(0, (t - 2.61) / 0.54)), 1.65)
        let run = (center - guardX - arena.minX + h) * flee
        escape = ramp(2.55, 2.72) * (1 - ramp(3.05, 3.28))
        old.pivot = (facingRight ? 0 : beat(0, 0.11, 0.23)) + beat(2.49, 2.61, 2.73)
        old.roar += 0.85 * ramp(2.69, 2.78)
        old.walk = beat(0.08, 0.24, 0.46) + ramp(2.62, 2.74)
        old.stride = enter * 2 * .pi + run / h * 5.6
        let oldX = mix(home.midX, center - separation, enter) + h * (0.33 * old.swat - 0.15 * recoil) - run
        let oldY = mix(home.maxY, feet, enter) - h * (0.12 * hop + 0.25 * recoil + 0.09 * abs(sin(old.stride)) * escape)
        resident = Cat(style: previous, rect: rect(oldX, oldY, mix(home.height, h, enter)),
                       facesRight: (facingRight || t >= 0.11) && t < 2.61, pose: old)

        // Follow through, trot back to the original perch and celebrate.
        let settle = ramp(2.71, 3.26)
        let arrival = mix(arena.maxX + h, center + separation, enter)
        let lunge = (2 * guardX - 1.43 * h) * new.swat
        let newX = mix(arrival + h * (0.06 * dodge - 0.18 * ramp(2.32, 2.57)) - lunge, home.midX, settle)
        let newY = mix(feet - 0.12 * h * beat(1.57, 1.67, 1.79), home.maxY, settle)
        new.walk = 1 - ramp(0.31, 0.47) + beat(2.71, 2.93, 3.22)
        new.stride = (arena.maxX + h - newX) / h * 5.2
        new.pivot = beat(3.14, 3.27, 3.40)
        if t >= 3.4 && t < Self.duration { new.celebration = (t - 3.4) / (Self.duration - 3.4) }
        challenger = Cat(style: selected, rect: rect(newX, newY, mix(h, home.height, settle)),
                         facesRight: t >= 3.27, pose: new)
    }

    func draw(in c: CGContext, clip: CGRect? = nil) {
        c.saveGState()
        defer { c.restoreGState() }
        // The preview's rounded ends also serve as the entrance and exit.
        let visible = clip ?? arena
        c.clip(to: visible)
        if resident.rect.intersects(visible) { resident.draw(in: c) }
        challenger.draw(in: c)

        let h = challenger.rect.height
        let amber = NSColor(minoHex: 0xFFC477)
        if voice > 0 {
            c.saveGState()
            c.setAlpha(min(1, voice * 2.5))
            c.translateBy(x: call.x, y: call.y + (1 - voice))
            c.rotate(by: resident.pose.roar > 0 ? -0.08 : 0.08)
            let text = NSAttributedString(string: "老吴", attributes: [
                .font: NSFont.boldSystemFont(ofSize: 9 + 1.5 * voice), .foregroundColor: amber
            ])
            let line = CTLineCreateWithAttributedString(text)
            let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            c.scaleBy(x: 1, y: -1)
            c.textMatrix = .identity
            c.textPosition = CGPoint(x: -bounds.midX, y: -bounds.midY)
            CTLineDraw(line, c)
            c.restoreGState()
        }
        c.setLineCap(.round)
        if burst > 0 {
            // A brief flash where the extended paw meets the other muzzle.
            let paw = challenger.rect
            c.saveGState()
            c.translateBy(x: paw.minX, y: paw.midY)
            c.setAlpha(burst)
            for i in 0..<8 {
                c.rotate(by: .pi / 4)
                c.setStrokeColor(i.isMultiple(of: 2) ? amber.cgColor : NSColor.white.cgColor)
                c.setLineWidth(h * 0.092)
                c.move(to: CGPoint(x: 0, y: h * 0.1))
                c.addLine(to: CGPoint(x: 0, y: h * burst * (i.isMultiple(of: 2) ? 0.43 : 0.28)))
                c.strokePath()
            }
            c.restoreGState()
        }
        if escape > 0 {
            c.setAlpha(escape)
            // Beads of sweat spring off the ear as the resident bolts.
            c.setStrokeColor(NSColor(minoHex: 0x85D5FF).cgColor)
            c.setLineWidth(h * 0.09)
            let ear = CGPoint(x: resident.rect.midX + h * 0.1, y: max(arena.minY + h * 0.24, resident.rect.minY + h * 0.18))
            for offset in [CGPoint(x: 0.1, y: -0.16), CGPoint(x: 0.24, y: -0.06)] {
                c.move(to: CGPoint(x: ear.x + offset.x * h * 0.5, y: ear.y + offset.y * h * 0.5))
                c.addLine(to: CGPoint(x: ear.x + offset.x * h, y: ear.y + offset.y * h))
            }
            c.strokePath()
            c.setStrokeColor(amber.cgColor)
            c.setLineWidth(h * 0.065)
            for i in 0...2 {
                let y = resident.rect.midY + CGFloat(i - 1) * h * 0.19
                let x = resident.rect.maxX + (i == 1 ? 1 : 0) * h * 0.12
                c.move(to: CGPoint(x: x, y: y))
                let end = min(challenger.rect.minX - 1, x + (i == 1 ? 0.45 : 0.27) * h * escape)
                if end > x { c.addLine(to: CGPoint(x: end, y: y)) }
            }
            c.strokePath()
        }
    }
}

import AppKit

/// Drawn in a 50 × 32 point space with the paws on the same baseline.
/// The behavior model supplies the pose. Time only animates ongoing motion.
struct IslandCat {
    var time: CGFloat
    var celebration: CGFloat? = nil
    var attentive = false
    var walk: CGFloat = 0
    var stride: CGFloat = 0
    var airborne: CGFloat = 0
    var crouch: CGFloat = 0
    var pitch: CGFloat = 0   // -1 rising, +1 falling, independent of facing
    var scratch: CGFloat = 0
    var bite: CGFloat = 0
    var pull: CGFloat = 0
    var pivot: CGFloat = 0
    var blink: CGFloat = 0
    var nap: CGFloat = 0
    var paw: CGFloat = 0
    var look: CGFloat = 0
    var flick: CGFloat = 0
    var roar: CGFloat = 0
    var arch: CGFloat = 0
    var swat: CGFloat = 0

    private let ginger = NSColor(minoHex: 0xF4AC60)
    private let stripe = NSColor(minoHex: 0xB75C2E)
    private let cream = NSColor(minoHex: 0xFFF1D8)
    private let pink = NSColor(minoHex: 0xF48E79)
    private let ink = NSColor(minoHex: 0x3C221F)

    func draw(in c: CGContext, rect: CGRect) {
        let scale = min(rect.width / 50, rect.height / 32)
        guard scale > 0 else { return }
        c.saveGState()
        defer { c.restoreGState() }
        c.translateBy(x: rect.midX - 25 * scale, y: rect.midY - 16 * scale)
        c.scaleBy(x: scale, y: scale)
        c.setLineCap(.round)
        c.setLineJoin(.round)

        func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: NSColor) {
            c.setFillColor(color.cgColor)
            c.fillEllipse(in: CGRect(x: x, y: y, width: w, height: h))
        }
        func line(_ color: NSColor, _ width: CGFloat, _ x: CGFloat, _ y: CGFloat,
                  _ cx: CGFloat, _ cy: CGFloat, _ endX: CGFloat, _ endY: CGFloat) {
            c.setStrokeColor(color.cgColor)
            c.setLineWidth(width)
            c.move(to: CGPoint(x: x, y: y))
            c.addQuadCurve(to: CGPoint(x: endX, y: endY), control: CGPoint(x: cx, y: cy))
            c.strokePath()
        }
        func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
        // Gather the legs and tuck the haunch behind the face as the
        // silhouette turns through the front-facing pose.
        let jump = max(airborne, crouch)
        let walk = self.walk * (1 - pivot) * (1 - jump)
        let rest = 1 - max(walk, scratch, bite, pivot, jump)
        let happy = (celebration.map { sin(.pi * min(1, max(0, $0))) } ?? 0) * rest
        let sleepy = attentive ? 0 : nap * (1 - happy) * rest
        let lift = max(paw * rest * (1 - sleepy), happy)
        let breath = cos(time * .pi * 0.64)
        let turn = (attentive ? 1 : look) * rest * (1 - sleepy)
        let swish = sin(time * 2.4) * (1 - sleepy)
        let rake = sin(time * 18)
        let tension = bite * pull
        let bob = cos(2 * stride) * walk
        let hip = -3.0 * tension + 0.4 * walk * sin(stride) - 4 * pivot
        let alert = max(roar, arch, swat)
        let stand = mix(3.9 * walk + 0.65 * bob + 1.3 * bite + 4 * airborne - 1.4 * crouch, 10.8, arch)
        c.translateBy(x: 0, y: -happy * 2.3)

        // The striped tail curls up behind the haunch.
        let curl = min(46.3, 42 + swish * 2.5 + 1.2 * walk * sin(stride - 0.8) - 8.5 * tension)
        let tucked = mix(curl, 30, pivot)
        let tipX = mix(mix(tucked, 46, airborne), 45, arch)
        // The plume trails behind on takeoff and lifts as the forepaws reach down.
        let swayingY = 8.3 + cos(time * 2.4) * 1.55 + 6 * sleepy - 2.2 * walk - 4 * tension + 7 * pivot
        let tipY = mix(mix(swayingY + 3 * crouch, 11 - 6 * pitch, airborne), 6 + 0.7 * rake, arch)
        line(ginger, 5.6 + 3.4 * arch, 33 + hip, 24 - stand,
             48 - 14 * pivot - 10 * tension, 25 - stand + 7 * arch, tipX, tipY)
        let bandX = (tipX - 42) * 0.42 * (1 - rest) - 11 * pivot - 4.2 * tension
        let bandY = (tipY - 8.3) * 0.38 * (1 - rest) - stand * 0.62 + 1.5 * arch
        line(stripe, 1.8 + arch, 41.4 + bandX, 19 + bandY, 43 + bandX, 19.5 + bandY,
             45 + bandX + 2.4 * arch, 19.4 + bandY)
        line(cream, 5.4 + 3 * arch, tipX, tipY, tipX + 0.5, tipY + 1.3, tipX + 0.65, tipY + 2.4)

        // The planted paw moves back along the ground. Only the returning
        // paw lifts. The hind leg follows the opposite foreleg a little late.
        func step(_ phase: CGFloat, at x: CGFloat) -> CGPoint {
            let swing = max(0, -cos(phase))
            return CGPoint(x: x + 4.5 * sin(phase), y: 27.7 - 4.2 * swing * swing)
        }
        func forepaw(_ sign: CGFloat) -> CGPoint {
            let gait = step(stride + (sign < 0 ? .pi : 0), at: sign < 0 ? 12 : 19)
            let x = mix(sign < 0 ? 9.7 : 22.5, gait.x, walk) - tension * (sign < 0 ? 2.6 : 1.3)
            let y = mix(27, gait.y, walk) - (sign > 0 ? lift * 5.3 : 0)
            // The leading paw reaches the ground a little before the other.
            let reachX = sign < 0 ? 9 - 3.8 * pitch : 17 - 3.2 * pitch
            let reachY = (sign < 0 ? 25.4 : 24.3) + 2.5 * pitch
            let plantedX = mix(mix(x, reachX, airborne), sign < 0 ? 8 : 19, arch)
            let plantedY = mix(mix(y, reachY, airborne), 27.7, arch)
            let strike = sign < 0 ? swat : 0
            return CGPoint(x: mix(plantedX, 2, strike), y: mix(plantedY, 16.5, strike))
        }
        // The hind legs push off and then fold forward under the haunch.
        let gait = walk + airborne
        func hind(_ phase: CGFloat, _ x: CGFloat, _ tuckedX: CGFloat) -> CGPoint {
            let point = step(phase, at: x + hip)
            let t = gait > 0 ? airborne / gait : 0
            return CGPoint(x: mix(point.x, tuckedX - 3.5 * pitch, t),
                           y: mix(point.y, 25.5 - 1.6 * pitch, t))
        }
        let rear = hind(stride + 2.65, 35.5, 32)
        let far = hind(stride + 2.65 + .pi, 30.7, 37)
        // Plant the paws before the rising belly exposes the legs.
        let planted = min(1, 5 * arch)
        let brace = max(gait, planted)
        if brace > 0 {
            c.saveGState()
            c.setAlpha(brace)
            let x = mix(far.x, 30, arch), y = mix(far.y, 27, arch)
            line(stripe, 4.8, 32 + hip, 17 - 4 * arch, x + 2.4, 23, x, y)
            oval(x - 3.6, y - 1.9, 6.8, 4.2, ginger)
            c.restoreGState()
        }
        let backY = 12.7 + breath * 0.55 - stand * 0.72
        oval(13, backY, 28 + hip, 28.2 - stand - backY, ginger)
        if arch > 0 {
            // The ridge grows from inside the back while all four feet stay planted.
            for (x, height): (CGFloat, CGFloat) in [(21, 2), (27, 4), (33, 2.5)] {
                c.move(to: CGPoint(x: x - 5, y: backY + 5))
                c.addLine(to: CGPoint(x: x + 1, y: backY + mix(3, -height, arch)))
                c.addLine(to: CGPoint(x: x + 4, y: backY + 5))
                c.fillPath()
            }
        }
        line(stripe, 2.1, 31.5 + hip, backY + 1.3, 33.2 + hip, backY + 3.3, 32.8 + hip, backY + 4.5)
        line(stripe, 1.9, 35.4 + hip, backY + 2.9, 36.7 + hip, backY + 4.9, 36 + hip, backY + 6.3)
        let side = max(brace, bite)
        oval(15, 19 - stand + 3 * side, 17 + hip - 2 * side, 9.4 - 3 * side, cream)
        oval(7.5 + 8.9 * pivot, 19.5 - stand + 5 * arch, 8, 9, cream)
        let rearX = mix(mix(34.95 + hip, rear.x, gait) - scratch * 2, 39, arch)
        let rearY = mix(mix(23.6, rear.y - 2, gait), 25.7, planted)
        if side > 0 {
            c.saveGState()
            c.setAlpha(side)
            line(ginger, 5.5, 35 + hip, 19 - 6 * arch, rearX + 2 - 3 * arch, rearY - 2.5, rearX, rearY + 2)
            for sign: CGFloat in [-1, 1] {
                let foot = forepaw(sign)
                line(cream, 4.8, sign < 0 ? 11 : 22, 21, foot.x + tension * 3, foot.y - 3, foot.x, foot.y)
            }
            c.restoreGState()
        }
        oval(rearX - 4.35 + gait * 0.6, rearY, 8.7 - gait * 1.5, 5, cream)

        // When tugging, rotate around the teeth instead of the neck. Their
        // local position (-12, 3.2) must stay fixed at the rope end (3, 19).
        let profile = mix(max(gait * 0.32, 0.32 * alert), 1, bite)
        let tilt = -0.045 + 0.12 * turn + 0.075 * sleepy + scratch * (0.24 + 0.055 * rake)
        let angle = mix(tilt * (1 - pivot), -0.045 + pull * (0.18 + 0.035 * sin(time * 13)), bite)
                    - 0.13 * pitch * airborne
        let headX = mix(17.7 + turn - walk * 1.8 + 0.6 * scratch * rake, 25, pivot) - 1.25 * airborne
        let faceY = 16 + 2.4 * sleepy + 0.38 * breath - 0.65 * turn - walk * 0.85 - bob * 0.45
        let headY = mix(faceY + 3 * crouch, 15.6 + 1.1 * pitch, airborne)
        let biteX = 3 + 12 * cos(angle) + 3.2 * sin(angle)
        let biteY = 19 + 12 * sin(angle) - 3.2 * cos(angle)
        c.saveGState()
        c.translateBy(x: mix(headX, biteX, bite), y: mix(headY + 1.45 * scratch, biteY, bite))
        // Tuck the ears sideways, raise the chin to yowl, then drop the
        // head as the shoulders rise. Keep the opponent in sight.
        c.translateBy(x: -2.6 * arch, y: 1.1 * arch - 2 * roar - 1.5 * swat)
        c.rotate(by: angle + 0.12 * roar - 0.13 * arch)
        c.scaleBy(x: 1 - 0.11 * arch, y: 1 + 0.13 * roar - 0.11 * arch)
        for sign: CGFloat in [-1, 1] {
            c.saveGState()
            c.scaleBy(x: sign, y: 1)
            let twitch = flick * (sign < 0 ? 0.48 : 0.15) * (1 - pivot)
            c.translateBy(x: 8.6 - (sign < 0 ? 4.3 : 1.3) * profile, y: -6)
            let bend = sign > 0 ? scratch * (0.4 + 0.18 * rake) + 0.46 * tension : -0.2 * profile
            c.rotate(by: twitch + 0.19 * sleepy + bend + 1.38 * alert)
            c.setFillColor(ginger.cgColor)
            c.move(to: CGPoint(x: -5, y: -1))
            c.addLine(to: CGPoint(x: 1.1, y: -6.2))
            c.addQuadCurve(to: CGPoint(x: 3.1, y: -5.8), control: CGPoint(x: 2.7, y: -7.8))
            c.addQuadCurve(to: CGPoint(x: 4.1, y: 3.3), control: CGPoint(x: 4.7, y: -2.6))
            c.closePath()
            c.fillPath()
            line(pink, 2, 0.4, -1.7, 1, -2.3, 1.75, -3.6)
            c.restoreGState()
        }
        oval(-13.5, -9.6, 27, 19.5, ginger)
        for i in -1...1 {
            let x = CGFloat(i) * 3.5
            let shift = profile * 3.1
            line(stripe, 1.7, x - shift, i == 0 ? -8.75 : -8.2,
                 x * 0.87 - shift, -7.6, x * 0.83 - shift, i == 0 ? -5.2 : -6.25)
        }
        // A continuous ivory blaze connects the cheeks and chin.
        c.setFillColor(cream.cgColor)
        c.move(to: CGPoint(x: -13.35, y: 1.6))
        let blaze = -10 * profile
        c.addCurve(to: CGPoint(x: blaze, y: -3.3), control1: CGPoint(x: -3 + blaze, y: 3),
                   control2: CGPoint(x: -3.8 + blaze, y: -3.3))
        c.addCurve(to: CGPoint(x: 13.35 + blaze * 0.65, y: 1.6 + 2.2 * profile),
                   control1: CGPoint(x: 3.8 + blaze, y: -3.3), control2: CGPoint(x: 3 + blaze, y: 3))
        c.addCurve(to: CGPoint(x: -13.35, y: 1.6), control1: CGPoint(x: 11 + blaze * 0.55, y: 12.8),
                   control2: CGPoint(x: -11, y: 12.8))
        c.fillPath()
        let nose = -12 * profile
        for sign: CGFloat in [-1, 1] {
            c.saveGState()
            defer { c.restoreGState() }
            if sign < 0 { c.setAlpha(max(0, 1 - 1.9 * bite)) }
            let x = sign * 5.7 - (sign < 0 ? 5.4 : 10.6) * profile
            let cheek = sign * 9.2 - (sign < 0 ? 2.4 : 9.2) * profile
            oval(cheek - 1.7, 2.6, 3.4, 1.7, pink)
            let lid = max(blink, sleepy, happy, scratch, tension)
            if lid > 0.72 {
                let smile = happy > 0.42 || scratch > 0.42
                let arc = (lid - 0.72) / 0.28
                line(ink, 1.4, x - 1.7, 0.35, x, mix(0.35, smile ? -2 : 2, arc), x + 1.7, 0.35 - tension)
            } else {
                let eyeY = -2 + 2.25 * lid - 0.7 * alert
                oval(x - 1.55 + turn * 0.7 - alert, eyeY, 3.15 + alert, 4.1 - 3.6 * lid + 0.6 * alert, ink)
                let glint = max(0, 1.05 - 1.5 * lid)
                oval(x - 0.9 + turn * 0.7, eyeY + 0.55, glint, glint, .white)
                let glare = max(arch, swat)
                if glare > 0 {
                    line(ink, 1.6 * glare, x + 2.1 * sign, -3.2, x, -2.5, x - 2.2 * sign, -1.3)
                }
            }
            if roar < 0.2 {
                line(ink, 0.94 + bite * 0.55, nose, 3.2, nose + 1.3 * sign, 5.2,
                     nose + 2.7 * sign, 3.3 + 1.4 * alert)
            }
            let whisker = sign > 0 ? -3.6 * profile : 0
            line(cream, 0.8, 11.9 * sign + whisker, 3.2, 13.5 * sign + whisker, 2.6, 15.7 * sign + whisker, 2.65)
            line(cream, 0.8, 11.6 * sign + whisker, 4.8, 13.5 * sign + whisker, 5.25, 15 * sign + whisker, 6.2)
        }
        oval(nose - 1.35, 1.25 - bite * 0.65, 2.7, 1.95, ink)
        if roar > 0 {
            let width = 4 + 3 * roar
            oval(nose - width / 2, 2.8, width, 6.5 * roar, ink)
            oval(nose - 2, 2.8 + 3.5 * roar, 4, 2.1 * roar, pink)
        }
        c.restoreGState()

        for sign: CGFloat in [-1, 1] {
            let foot = forepaw(sign)
            let x = foot.x + 8.9 * pivot, y = foot.y
            let half = 4.5 - brace * 1.2
            if sign < 0 && swat > 0 {
                line(ginger, 5.4 * swat, 12, 25, 5, 27, x, y)
            }
            oval(x - half - 0.1, y - 2.5, 2 * half + 0.2, 5.4, stripe)
            oval(x - half, y - 2, 2 * half, 5.4, cream)
            if sign > 0 ? lift * 5.3 > 2.5 : swat > 0.4 {
                oval(x - 1.7, y - 0.8, 3.4, 2.7, pink)
            } else {
                for toe in [-1.1, 1.1] {
                    line(ginger, 0.76, x + toe, y + 1.45, x + toe, y + 2.2, x + toe, y + 2.85)
                }
            }
        }
        if scratch > 0 {
            // The rear paw reaches the near ear, rakes down against it and
            // swings out on the return stroke. Keep the hock at the hip.
            let x = mix(35, 31 - 2.2 * cos(time * 18), scratch) + 4 * sin(.pi * scratch)
            let y = mix(26, 12.7 + 3.6 * rake, scratch)
            c.saveGState()
            c.setAlpha(min(1, scratch * 4))
            for (color, width): (NSColor, CGFloat) in [(stripe, 6.8), (ginger, 5.4)] {
                c.setStrokeColor(color.cgColor)
                c.setLineWidth(width)
                c.move(to: CGPoint(x: 33, y: 23))
                c.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: 39, y: 29),
                           control2: CGPoint(x: 42, y: 20))
                c.strokePath()
            }
            c.translateBy(x: x, y: y)
            c.rotate(by: -0.62 - rake * 0.18)
            oval(-3.5, -4.3, 7, 8.8, cream)
            oval(-1.8, -0.4, 3.6, 3.1, pink)
            for toe: CGFloat in [-1.1, 1.1] {
                line(ginger, 0.85, toe, -3.9, toe, -3, toe, -2.15)
            }
            c.restoreGState()
        }
        if happy > 0 {
            c.setAlpha(happy)
            for p in [CGPoint(x: 36, y: 6), CGPoint(x: 2.5, y: 10)] {
                let r = 2.3 * happy
                line(cream, 1.3, p.x - r, p.y, p.x, p.y, p.x + r, p.y)
                line(cream, 1.3, p.x, p.y - r, p.x, p.y, p.x, p.y + r)
            }
        }
    }
}

enum IslandCatStyle: String, CaseIterable {
    case ginger, pixel

    var label: String { self == .ginger ? "小橘猫" : "白色像素猫" }

    func draw(in context: CGContext, rect: CGRect, pose: IslandCat, facesRight: Bool = false) {
        context.saveGState()
        defer { context.restoreGState() }
        if facesRight {
            context.translateBy(x: 2 * rect.midX, y: 0)
            context.scaleBy(x: -1, y: 1)
        }
        switch self {
        case .ginger: pose.draw(in: context, rect: rect)
        case .pixel: pose.drawPixel(in: context, rect: rect)
        }
    }
}

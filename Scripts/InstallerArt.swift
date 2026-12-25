import AppKit

/// The background is generated at build time. Finder draws both live icons and
/// their localized labels, so the region around each drop target stays clear.
@main
struct InstallerArt {
    static let size = CGSize(width: 700, height: 440)
    typealias Point = CGPoint

    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        for scale in [1, 2] {
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 700 * scale,
                pixelsHigh: 440 * scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            let graphics = NSGraphicsContext(bitmapImageRep: bitmap)!
            let c = graphics.cgContext
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphics
            c.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            c.translateBy(x: 0, y: size.height)
            c.scaleBy(x: 1, y: -1)
            paint(c)
            NSGraphicsContext.restoreGraphicsState()
            bitmap.size = size
            let file = folder.appendingPathComponent(scale == 1 ? "mino.png" : "mino@2x.png")
            try bitmap.representation(using: .png, properties: [:])!.write(to: file)
        }
    }

    static func paint(_ c: CGContext) {
        var seed: UInt64 = 392041
        func random() -> CGFloat {
            seed = 6364136223846793005 &* seed &+ 1442695040888963407
            return CGFloat(seed >> 40) / 16777216
        }
        func ink(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
            NSColor(minoHex: hex).withAlphaComponent(alpha).cgColor
        }
        func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: CGColor) {
            c.setFillColor(color)
            c.fillEllipse(in: CGRect(x: x-r, y: y-r, width: 2*r, height: 2*r))
        }
        func stroke(_ color: CGColor, _ width: CGFloat) {
            c.setStrokeColor(color)
            c.setLineWidth(width)
            c.strokePath()
        }
        func point(_ x: CGFloat, _ y: CGFloat) -> Point { Point(x: x, y: y) }
        func text(_ string: String, _ font: NSFont, y: CGFloat, color: Int, spacing: CGFloat) {
            let label = NSAttributedString(string: string, attributes: [
                .font: font, .foregroundColor: NSColor(minoHex: color), .kern: spacing
            ])
            c.saveGState()
            c.translateBy(x: (size.width - label.size().width)/2, y: y + label.size().height/2)
            c.scaleBy(x: 1, y: -1)
            label.draw(at: .zero)
            c.restoreGState()
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let sky = CGGradient(colorsSpace: space, colors: [
            ink(0xDDEBE1), ink(0xFAF4E4), ink(0xFFF1D7)
        ] as CFArray, locations: [0, 0.54, 1])!
        c.drawLinearGradient(sky, start: .zero, end: point(0, 337), options: .drawsAfterEndLocation)
        c.setLineCap(.round)
        c.setLineJoin(.round)
        let sun = point(603, 73)
        let glow = CGGradient(colorsSpace: space, colors: [
            ink(0xFFDD90, 0.5), ink(0xFFE39B, 0)
        ] as CFArray, locations: [0, 1])!
        c.drawRadialGradient(glow, startCenter: sun, startRadius: 20, endCenter: sun,
                             endRadius: 112, options: [])
        dot(sun.x, sun.y, 29, ink(0xF4A060))
        for (x,y,s,a) in [(98.0,79.0,1.0,0.17), (126,62,0.75,-0.23), (144,87,0.54,0.23)] {
            c.saveGState()
            c.translateBy(x: x, y: y)
            c.rotate(by: a)
            c.scaleBy(x: s, y: s)
            c.move(to: point(-12,-3))
            c.addQuadCurve(to: .zero, control: point(-4,-4))
            c.addQuadCurve(to: point(12,-3), control: point(4,-5))
            c.addQuadCurve(to: point(0,2), control: point(5,-2))
            c.addQuadCurve(to: point(-12,-3), control: point(-6,-3))
            c.setFillColor(ink(0x486858))
            c.fillPath()
            c.restoreGState()
        }

        // The far hills are low in the middle to frame the installation gesture.
        func pine(_ x: CGFloat, _ y: CGFloat, _ height: CGFloat) {
            let lean = (random()-0.5)*height/16
            for i in 0..<7 {
                let t = CGFloat(i)/7
                let w = height * (0.035 + t*0.132)
                let tip = y - height * (1-t)
                let base = tip + height * 0.28
                c.move(to: point(x-w,base))
                c.addLine(to: point(x+lean*(1-t),tip))
                c.addLine(to: point(x+w,base-height*0.02))
                c.addLine(to: point(x,base-height*0.05))
                c.fillPath()
            }
        }
        func ridge(_ hex: Int, _ base: CGFloat, slope: CGFloat, wave: CGFloat,
                   phase: CGFloat, trees: CGFloat) {
            var edge = [Point]()
            c.setFillColor(ink(hex))
            for i in -1...701 {
                let x = CGFloat(i)
                var y = base - slope * pow(abs((x-350)/350), 2.6)
                for k in 0..<6 {
                    let frequency = pow(CGFloat(2.27), CGFloat(k))
                    y += wave / frequency * sin((x+phase) * frequency / 64 + CGFloat(k))
                }
                edge.append(point(x,y+random()-0.5))
            }
            c.addLines(between: edge)
            c.addLine(to: point(701,441))
            c.addLine(to: point(-1,441))
            c.fillPath()
            if trees > 0 {
                for p in edge where random() < min(0.76, 4/trees) {
                    if trees > 40 && (240...420).contains(p.x) { continue }
                    let h = trees * (0.28 + random()*0.8) * (1+0.31*cos(p.x/26))
                    pine(p.x, p.y+1, h)
                }
            }
        }
        ridge(0xE0DDC0, 320, slope: 98, wave: 12, phase: 36, trees: 0)
        ridge(0xBDCEB5, 337, slope: 73, wave: 10, phase: 188, trees: 3)
        ridge(0x92B4A0, 355, slope: 65, wave: 13, phase: 614, trees: 6)
        ridge(0x70998A, 378, slope: 68, wave: 9, phase: 365, trees: 12)
        ridge(0x41796A, 393, slope: 33, wave: 13, phase: 86, trees: 19)

        // A light ribbon of water winds through the pines.
        c.setFillColor(ink(0xF1D9A6))
        c.move(to: point(335,376))
        c.addCurve(to: point(269,440), control1: point(459,407), control2: point(288,390))
        c.addLine(to: point(369,440))
        c.addCurve(to: point(335,376), control1: point(317,415), control2: point(479,408))
        c.fillPath()
        ridge(0x23594F, 475, slope: 90, wave: 13, phase: 104, trees: 44)
        c.setFillColor(ink(0x18473F))
        for x in [8, 23, 55, 73, 625, 657, 689] {
            pine(CGFloat(x), 461, 65 + random()*66)
        }

        // A hand-drawn guide joins the two real Finder items.
        let green = ink(0x215D50)
        c.saveGState()
        c.setLineDash(phase: 0, lengths: [5,7])
        c.move(to: point(257,220))
        c.addCurve(to: point(440,217), control1: point(313,242), control2: point(399,203))
        stroke(green, 3)
        c.restoreGState()
        c.move(to: point(429,205))
        c.addQuadCurve(to: point(445,218), control: point(437,214))
        c.addQuadCurve(to: point(425,226), control: point(435,220))
        stroke(green, 3.5)
        c.saveGState()
        c.translateBy(x: 350, y: 199)
        c.rotate(by: -0.105)
        c.scaleBy(x: -1, y: 1)
        IslandCat(time: 2.4, attentive: true, walk: 1, stride: 0.88)
            .draw(in: c, rect: CGRect(x: -34, y: -22, width: 68, height: 44))
        c.restoreGState()

        c.move(to: point(290,85))
        c.addQuadCurve(to: point(408,84), control: point(345,76))
        stroke(ink(0xF2C666, 0.65), 5)
        text("Mino", NSFont(name: "Georgia-Bold", size: 50) ?? .boldSystemFont(ofSize: 50),
             y: 57, color: 0x154D44, spacing: -2)
        text("将 Mino 拖入右侧的「应用程序」文件夹", .systemFont(ofSize: 17, weight: .medium),
             y: 116, color: 0x264F46, spacing: 0.3)

        // Deterministic paper flecks, including in the solid mountain silhouettes.
        for _ in 0..<6200 {
            let x = random()*700, y = random()*440
            c.move(to: point(x,y))
            c.addLine(to: point(x+random()*2.5, y+random()*1.5-0.75))
            stroke(random() < 0.5 ? ink(0x775F35,0.09) : ink(0xFFFFFF,0.20), 0.52)
        }
        if let bytes = c.data?.assumingMemoryBound(to: UInt8.self) {
            for y in 0..<c.height {
                for x in 0..<c.width {
                    let p = y*c.bytesPerRow + x*4
                    let noise = Int((random()+random()-1)*10)
                    for k in 0..<3 { bytes[p+k] = UInt8(clamping: Int(bytes[p+k]) + noise) }
                }
            }
        }
    }
}

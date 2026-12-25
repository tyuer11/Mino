import AppKit

func rgb(_ value: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(value >> 16) / 255, green: CGFloat(value >> 8 & 255) / 255,
            blue: CGFloat(value & 255) / 255, alpha: 1)
}

func rounded(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ radius: Double) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: radius, yRadius: radius)
}

func layer(_ shape: NSBezierPath, _ top: Int, _ bottom: Int, blur: CGFloat, distance: CGFloat, opacity: CGFloat = 0.32) {
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowOffset = NSSize(width: 0, height: -distance)
    shadow.shadowColor = rgb(0x0D2923).withAlphaComponent(opacity)
    shadow.shadowBlurRadius = blur
    shadow.set()
    rgb(bottom).setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: rgb(top), ending: rgb(bottom))!.draw(in: shape, angle: -78)
    NSColor.white.withAlphaComponent(0.37).setStroke()
    shape.lineWidth = 3
    shape.stroke()
}

func artwork() {
    let base = rounded(100, 100, 824, 824, 189)
    layer(base, 0x48A088, 0x0B5149, blur: 30, distance: 16, opacity: 0.34)
    NSGraphicsContext.saveGraphicsState()
    let turn = NSAffineTransform()
    turn.translateX(by: 510, yBy: 523)
    turn.rotate(byDegrees: 11)
    turn.concat()
    layer(rounded(-282, -232, 515, 503, 65), 0xD4FFEB, 0x80D1B6, blur: 23, distance: 20)
    NSGraphicsContext.restoreGraphicsState()
    let sheet = NSBezierPath()
    sheet.move(to: .init(x: 353, y: 243))
    sheet.line(to: .init(x: 620, y: 243))
    sheet.curve(to: .init(x: 665, y: 263), controlPoint1: .init(x: 642, y: 243), controlPoint2: .init(x: 651, y: 250))
    sheet.line(to: .init(x: 777, y: 374))
    sheet.curve(to: .init(x: 796, y: 420), controlPoint1: .init(x: 791, y: 388), controlPoint2: .init(x: 796, y: 401))
    sheet.line(to: .init(x: 796, y: 674))
    sheet.curve(to: .init(x: 724, y: 746), controlPoint1: .init(x: 796, y: 722), controlPoint2: .init(x: 771, y: 746))
    sheet.line(to: .init(x: 353, y: 746))
    sheet.curve(to: .init(x: 281, y: 674), controlPoint1: .init(x: 306, y: 746), controlPoint2: .init(x: 281, y: 722))
    sheet.line(to: .init(x: 281, y: 315))
    sheet.curve(to: .init(x: 353, y: 243), controlPoint1: .init(x: 281, y: 267), controlPoint2: .init(x: 306, y: 243))
    sheet.close()
    layer(sheet, 0xFFFADE, 0xFFE490, blur: 30, distance: 18)
    let curl = NSBezierPath()
    curl.move(to: .init(x: 617, y: 243))
    curl.curve(to: .init(x: 646, y: 285), controlPoint1: .init(x: 638, y: 245), controlPoint2: .init(x: 646, y: 260))
    curl.line(to: .init(x: 646, y: 335))
    curl.curve(to: .init(x: 696, y: 388), controlPoint1: .init(x: 646, y: 370), controlPoint2: .init(x: 664, y: 388))
    curl.line(to: .init(x: 758, y: 388))
    curl.curve(to: .init(x: 796, y: 420), controlPoint1: .init(x: 783, y: 388), controlPoint2: .init(x: 796, y: 398))
    curl.curve(to: .init(x: 617, y: 243), controlPoint1: .init(x: 796, y: 382), controlPoint2: .init(x: 664, y: 243))
    NSGraphicsContext.saveGraphicsState()
    sheet.addClip()
    layer(curl, 0xF8BD50, 0xE19832, blur: 16, distance: 2, opacity: 0.18)
    NSGraphicsContext.restoreGraphicsState()
    rgb(0x206154).setFill()
    rounded(365, 583, 337, 44, 22).fill()
    rounded(365, 477, 222, 44, 22).fill()
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let dim = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: dim, pixelsHigh: dim, bitsPerSample: 8,
                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                 bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(dim) / 1024, y: CGFloat(dim) / 1024)
        artwork()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        let url = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(name)
        try rep.representation(using: .png, properties: [:])!.write(to: url)
    }
}

import AppKit

extension IslandCat {
    /// A white kitten on a 22 × 14 grid. The eyes, paws, ears and plume
    /// move in whole cells even as the kitten crosses the screen.
    func drawPixel(in c: CGContext, rect: CGRect) {
        let unit = min(rect.width / 22, rect.height / 14)
        guard unit > 0 else { return }
        let flying = airborne > 0.3
        let bend = Int((2 * crouch).rounded())
        let happy = (celebration ?? 1) < 1 && bite == 0 && !flying && bend == 0
        let walk = self.walk * (1 - pivot) * (1 - max(airborne, crouch))
        let moving = walk > 0.12
        let biting = bite > 0.45
        let scratching = scratch > 0.2 && !biting
        let resting = !happy && !moving && !scratching && !biting && !flying && pivot < 0.3
        let doze = resting && !attentive ? nap : 0
        let asleep = doze > 0.5
        let glance = resting && !asleep && (attentive || look > 0.45)
        let lift = resting && !asleep ? Int((2 * paw).rounded()) : 0
        let kick = sin(time * 18) < 0 ? 1 : 0
        let hop = happy ? Int((2 * sin((celebration ?? 0) * .pi)).rounded()) : 0
        let bob = moving && abs(cos(stride)) > 0.78 && !flying && bend == 0 ? 1 : 0
        let rise = Int((5 * arch).rounded())
        let strike = Int((4 * swat).rounded())
        let warning = roar > 0.12 || rise > 0 || strike > 0
        let fur = NSColor.white.cgColor
        let undercoat = NSColor(minoHex: 0xDAD8D3).cgColor
        let shadow = NSColor(minoHex: 0xA9A6A4).cgColor
        let pink = NSColor(minoHex: 0xF2AAA4).cgColor
        let ink = NSColor(minoHex: 0x272323).cgColor
        c.saveGState()
        defer { c.restoreGState() }
        c.setShouldAntialias(false)
        c.translateBy(x: rect.midX - 11 * unit, y: rect.midY - (7 + CGFloat(hop)) * unit)
        c.scaleBy(x: unit, y: unit)
        func tile(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ color: CGColor) {
            // Snap shared edges together. At fractional scales an unaligned
            // fill can cover the next cell and erase a one-cell gap.
            let box = c.convertToDeviceSpace(CGRect(x: x, y: y, width: w, height: h))
            let left = box.minX.rounded(), top = box.minY.rounded()
            let pixels = CGRect(x: left, y: top, width: box.maxX.rounded() - left,
                                height: box.maxY.rounded() - top)
            c.setFillColor(color)
            c.fill(c.convertToUserSpace(pixels))
        }

        if rise > 0 {
            // Leave a gap between the bottlebrush tail and the bristling back.
            let tip = sin(time * 16) > 0 ? 2 : 3
            tile(15, 7, 5, 2, undercoat)
            tile(19, tip, 2, 7 - tip, fur)
            tile(18, tip + 1, 4, 6 - tip, fur)
            tile(18, tip + 2, 1, 1, undercoat)
            tile(19, 7, 2, 1, undercoat)
        } else if flying {
            // In the air the tail streams out behind the body before curling
            // back up. Its tip leads the change of angle by one cell.
            let tip = Int((3.5 - 2.5 * pitch).rounded())
            tile(14, 7, 6, 3, undercoat)
            tile(17, 6, 3, 3, fur)
            tile(19, tip, 3, 8 - tip, fur)
            tile(18, tip - 1, 3, 2, fur)
        } else if asleep || pivot > 0.4 {
            let tuck = Int((6 * pivot).rounded())
            tile(14 - tuck, 10, 7, 3, undercoat)
            tile(18 - tuck, 9, 4, 3, fur)
        } else {
            let wag = Int((1 - cos(time * 2.4) * (1 - walk) - cos(stride) * walk).rounded())
            let y = (biting ? 2 : 1) + wag + bend
            c.saveGState()
            c.translateBy(x: -(4 * pull).rounded(), y: -(2 * pull).rounded())
            tile(14, 8, 6, 3, undercoat)
            tile(18, y + 1, 3, 9 - y, fur)
            tile(19, y + 2, 3, 5, fur)
            tile(16 + wag, y, 4 - wag, 3, fur)
            tile(16 + wag, y + 2, 2, 2, undercoat)
            c.restoreGState()
        }

        func foot(_ x: Int, _ y: Int, far: Bool = false) {
            tile(x, y - 2, 2, 5, far ? shadow : undercoat)
            tile(x - 1, y + 1, 3, 2, far ? undercoat : fur)
        }
        if rise > 0 {
            // Raise the belly with the spine, keeping all four feet planted.
            let crest = 6 - rise
            foot(13, 11, far: true)
            foot(17, 11)
            foot(8, 11, far: true)
            if strike == 0 { foot(4, 11) }
            tile(13, 7, 2, 4, shadow)
            tile(16, 6, 2, 5, undercoat)
            tile(7, crest + 2, 10, 5, undercoat)
            tile(7, crest + 2, 10, 4, fur)
            tile(8, crest + 1, 8, 3, fur)
            tile(10, crest, 4, 2, fur)
            if rise >= 3 {
                tile(9, crest - 1, 1, 2, fur)
                tile(12, crest - 1, 1, 2, fur)
                tile(15, crest, 1, 2, fur)
            }
        } else {
            let step = Int((sin(stride) * walk * 1.7).rounded())
            let reach = Int((1.5 * (pitch + 1)).rounded())
            if flying {
                foot(9 - reach, min(11, 8 + reach), far: true)
                foot(18 - reach, 11 - reach, far: true)
            } else if moving {
                foot(6 - step, cos(stride) > 0 ? 10 : 11, far: true)
                foot(14 + step, cos(stride) < 0 ? 10 : 11, far: true)
            }
            let back = flying ? 4 : (moving ? 5 : 6) + bob + (asleep ? 1 : 0) + bend / 2
            let tuck = flying ? 2 : 0
            tile(7, back, 9, 12 - back - tuck, fur)
            tile(12, back + 1, 5, 11 - back - tuck, fur)
            tile(5, 10 - tuck, 11, 3, undercoat)
            tile(6, 9 - tuck, 10, 3, fur)
            if flying {
                // Hind feet tuck under the belly as the front pair reach for the ledge.
                foot(15 - reach, reach < 2 ? 10 : 9)
                if strike == 0 { foot(5 - reach, min(11, 9 + reach)) }
            } else {
                if !scratching { foot(15 - step - Int((2 * pivot).rounded()) + bend / 2, moving && cos(stride) > 0 ? 10 : 11) }
                if !moving { foot(8 + Int((5 * pivot).rounded()), happy || lift > 0 ? 10 : 11) }
                if strike == 0 { foot(4 + step + Int((4 * pivot).rounded()) - bend / 2, moving && cos(stride) < 0 ? 10 : 11) }
            }
        }

        // A broad cheek silhouette, one bent ear and a short forelock.
        c.saveGState()
        if warning {
            c.translateBy(x: 0, y: (1.5 * arch - roar).rounded())
        } else if !biting {
            let headX = scratching ? CGFloat(kick) : (4 * pivot).rounded()
            let headY = flying ? (pitch > 0.45 ? 1 : 0) : bob + bend
            c.translateBy(x: headX, y: CGFloat(headY) + (2 * doze).rounded())
        }
        tile(2, 3, 10, 7, fur)
        tile(1, 5, 12, 4, fur)
        tile(3, 10, 8, 1, undercoat)
        tile(3, 2, 8, 2, fur)
        tile(11, 9, 2, 1, undercoat)
        if warning {
            // Ears fold out to the sides. Keep the muzzle visible as the
            // chin lifts on the loudest syllable of the call.
            tile(4, 1, 6, 1, fur)
            tile(0, 3, 3, 1, fur)
            tile(1, 4, 2, 1, pink)
            tile(11, 3, 3, 1, fur)
            tile(11, 4, 2, 1, pink)
            tile(12, 5, 1, 4, undercoat)
            if blink > 0.42 {
                tile(2, 6, 2, 1, ink)
                tile(8, 6, 2, 1, ink)
            } else {
                tile(3, 5, 1, 2, ink)
                tile(8, 5, 1, 2, ink)
                if rise > 2 || strike > 0 {
                    tile(2, 4, 1, 1, ink)
                    tile(9, 4, 1, 1, ink)
                }
            }
            tile(2, 7, 2, 1, pink)
            tile(9, 7, 2, 1, pink)
            if roar > 0.2 {
                let jaw = roar > 0.6 ? 7 : 8
                tile(4, jaw, 4, 10 - jaw, ink)
                tile(5, 9, 2, 1, pink)
            } else {
                tile(4, 8, 3, 1, ink)
                tile(3, 9, 1, 1, ink)
                tile(7, 9, 1, 1, ink)
            }
        } else {
            tile(2, 1, 2, 3, fur)
            if flick > 0.35 || bend > 1 {
                tile(1, 1, 1, 2, fur)
                tile(2, 2, 1, 1, pink)
            } else {
                tile(2, 0, 1, 1, fur)
            }
            tile(3, 2, 1, 2, pink)
            tile(10, 1, 2, 3, fur)
            if !scratching && !asleep && flick < 0.8 { tile(11, 0, 1, 2, fur) }
            tile(10, 2, 1, 2, pink)
            if biting {
                tile(0, 7, 4, 2, fur)
                tile(0, 7, 1, 1, ink)
                tile(0, 8, 2, 1, ink)
                tile(1, 9, 2, 1, fur)
            } else {
                // Leave row 7 white between the eyes and smile, even when glancing.
                tile(5, 8, 1, 1, ink)
                tile(6, 9, 1, 1, ink)
                tile(7, 8, 1, 1, ink)
                tile(2, 8, 2, 1, pink)
                tile(9, 8, 2, 1, pink)
            }
            for x in biting ? [3] : [4, 8] {
                if blink > 0.42 || asleep || happy || scratching || pull > 0.5 || pivot > 0.6 {
                    tile(x - 1, 6, 2, 1, ink)
                    if happy || scratching { tile(x, 5, 1, 1, ink) }
                } else {
                    tile(x - (glance || flying ? 1 : 0), 5, 1, 2, ink)
                }
            }
        }
        c.restoreGState()
        if strike > 0 {
            // The paw passes in front of the jaw, pad toward the viewer.
            let x = 3 - strike, y = 11 - strike
            tile(x + 1, 11, strike + 1, 1, shadow)
            tile(x + 1, y + 1, 2, strike, undercoat)
            tile(x + 2, 10, strike, 1, undercoat)
            tile(x, y, 3, 3, fur)
            tile(x + 1, y + 1, 1, 1, pink)
        } else if lift > 0 {
            // Bring the raised paw in front of the chin so its pad is
            // visible even when the kitten is only fourteen pixels tall.
            tile(7, 12 - lift, 4, 3, shadow)
            tile(7, 11 - lift, 3, 3, fur)
            if lift == 2 { tile(8, 10, 1, 1, pink) }
        }
        if scratching {
            // The hind leg folds up across the chest, tapping the ear.
            let y = 4 + 4 * kick
            tile(13, 9, 3, 4, undercoat)
            tile(12, y, 2, 11 - y, shadow)
            tile(11, y, 3, 3, fur)
            tile(11, y + 1, 1, 1, pink)
            if kick == 0 {
                tile(14, 2, 1, 2, undercoat)
                tile(15, 4, 1, 1, fur)
            }
        }
        if happy {
            tile(14, 1, 1, 3, fur)
            tile(13, 2, 3, 1, fur)
        }
    }
}

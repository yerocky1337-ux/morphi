import AppKit

// Оригинальная мультяшная девочка для Норы: светлые длинные волосы, светлые глаза, коричневый топ в клетку.
let S: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.translateBy(x: 0, y: S); ctx.scaleBy(x: 1, y: -1)   // отсчёт сверху слева
func c(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}
func fill(_ p: CGPath, _ col: CGColor) { ctx.addPath(p); ctx.setFillColor(col); ctx.fillPath() }
func stroke(_ p: CGPath, _ col: CGColor, _ w: CGFloat) { ctx.addPath(p); ctx.setStrokeColor(col); ctx.setLineWidth(w); ctx.setLineCap(.round); ctx.strokePath() }
func path(_ build: (CGMutablePath) -> Void) -> CGPath { let p = CGMutablePath(); build(p); return p }
ctx.interpolationQuality = .high
ctx.setShouldAntialias(true)

// Фон — мягкий кремовый.
ctx.setFillColor(c(0xF4E6DD)); ctx.fill(CGRect(x: 0, y: 0, width: S, height: S))

let hair = c(0xE9C98F), hairDark = c(0xC79E62), hairLight = c(0xF7E3B4)
let skin = c(0xF8DCCB), skinShade = c(0xEBC2AE)

// Волосы сзади: длинные, волнистые, до груди.
fill(path { p in
    p.move(to: CGPoint(x: 512, y: 150))
    p.addCurve(to: CGPoint(x: 300, y: 420), control1: CGPoint(x: 360, y: 150), control2: CGPoint(x: 300, y: 270))
    p.addCurve(to: CGPoint(x: 250, y: 880), control1: CGPoint(x: 290, y: 600), control2: CGPoint(x: 220, y: 760))
    p.addCurve(to: CGPoint(x: 330, y: 930), control1: CGPoint(x: 270, y: 920), control2: CGPoint(x: 300, y: 940))
    p.addLine(to: CGPoint(x: 694, y: 930))
    p.addCurve(to: CGPoint(x: 774, y: 880), control1: CGPoint(x: 724, y: 940), control2: CGPoint(x: 754, y: 920))
    p.addCurve(to: CGPoint(x: 724, y: 420), control1: CGPoint(x: 804, y: 760), control2: CGPoint(x: 734, y: 600))
    p.addCurve(to: CGPoint(x: 512, y: 150), control1: CGPoint(x: 724, y: 270), control2: CGPoint(x: 664, y: 150))
}, hair)
for x in stride(from: 290, through: 730, by: 36) {
    stroke(path { p in
        p.move(to: CGPoint(x: CGFloat(x), y: 430))
        p.addCurve(to: CGPoint(x: CGFloat(x) + 10, y: 900), control1: CGPoint(x: CGFloat(x) - 30, y: 600), control2: CGPoint(x: CGFloat(x) + 40, y: 760))
    }, hairDark.copy(alpha: 0.45)!, 3)
}

// Шея и плечи.
fill(path { p in p.addRect(CGRect(x: 468, y: 520, width: 88, height: 150)) }, skin)
fill(path { p in
    p.move(to: CGPoint(x: 290, y: 1024))
    p.addCurve(to: CGPoint(x: 400, y: 690), control1: CGPoint(x: 290, y: 800), control2: CGPoint(x: 330, y: 700))
    p.addCurve(to: CGPoint(x: 624, y: 690), control1: CGPoint(x: 470, y: 670), control2: CGPoint(x: 554, y: 670))
    p.addCurve(to: CGPoint(x: 734, y: 1024), control1: CGPoint(x: 694, y: 700), control2: CGPoint(x: 734, y: 800))
    p.closeSubpath()
}, skin)
fill(path { p in p.addEllipse(in: CGRect(x: 468, y: 560, width: 88, height: 40)) }, skinShade.copy(alpha: 0.7)!)
// Тонкий чокер.
stroke(path { p in p.move(to: CGPoint(x: 470, y: 615)); p.addQuadCurve(to: CGPoint(x: 554, y: 615), control: CGPoint(x: 512, y: 640)) }, c(0x8C7B70), 3)

// Топ: коричневый в клетку, на тонких бретельках, с завязкой.
let top = path { p in
    p.move(to: CGPoint(x: 330, y: 1024))
    p.addLine(to: CGPoint(x: 345, y: 810))
    p.addCurve(to: CGPoint(x: 512, y: 800), control1: CGPoint(x: 400, y: 780), control2: CGPoint(x: 460, y: 815))
    p.addCurve(to: CGPoint(x: 679, y: 810), control1: CGPoint(x: 564, y: 815), control2: CGPoint(x: 624, y: 780))
    p.addLine(to: CGPoint(x: 694, y: 1024))
    p.closeSubpath()
}
fill(top, c(0x6E5645))
ctx.saveGState(); ctx.addPath(top); ctx.clip()
for i in stride(from: -400, through: 400, by: 44) {
    stroke(path { p in p.move(to: CGPoint(x: 512 + CGFloat(i), y: 780)); p.addLine(to: CGPoint(x: 512 + CGFloat(i) + 260, y: 1040)) }, c(0xB0927A, 0.75), 3)
    stroke(path { p in p.move(to: CGPoint(x: 512 + CGFloat(i), y: 780)); p.addLine(to: CGPoint(x: 512 + CGFloat(i) - 260, y: 1040)) }, c(0xB0927A, 0.75), 3)
}
ctx.restoreGState()
stroke(path { p in p.move(to: CGPoint(x: 345, y: 810)); p.addCurve(to: CGPoint(x: 679, y: 810), control1: CGPoint(x: 400, y: 775), control2: CGPoint(x: 624, y: 775)) }, c(0x5A4536), 5)
for x in [CGFloat(395), 629] { stroke(path { p in p.move(to: CGPoint(x: x, y: 795)); p.addLine(to: CGPoint(x: x + (x < 512 ? 8 : -8), y: 690)) }, c(0x5A4536), 5) }
// Бант.
fill(path { p in p.addEllipse(in: CGRect(x: 498, y: 800, width: 28, height: 22)) }, c(0x8E735F))
for (dx, cx) in [(CGFloat(-1), CGFloat(470)), (1, 554)] {
    fill(path { p in p.move(to: CGPoint(x: 512, y: 811)); p.addQuadCurve(to: CGPoint(x: cx, y: 798), control: CGPoint(x: 512 + dx * 30, y: 780)); p.addQuadCurve(to: CGPoint(x: 512, y: 811), control: CGPoint(x: 512 + dx * 30, y: 830)) }, c(0x8E735F))
    stroke(path { p in p.move(to: CGPoint(x: 512, y: 818)); p.addCurve(to: CGPoint(x: 512 + dx * 22, y: 930), control1: CGPoint(x: 512 + dx * 18, y: 850), control2: CGPoint(x: 512 + dx * 4, y: 890)) }, c(0x8E735F), 7)
}

// Лицо.
let face = path { p in
    p.move(to: CGPoint(x: 512, y: 230))
    p.addCurve(to: CGPoint(x: 362, y: 400), control1: CGPoint(x: 420, y: 230), control2: CGPoint(x: 362, y: 300))
    p.addCurve(to: CGPoint(x: 512, y: 590), control1: CGPoint(x: 362, y: 500), control2: CGPoint(x: 440, y: 575))
    p.addCurve(to: CGPoint(x: 662, y: 400), control1: CGPoint(x: 584, y: 575), control2: CGPoint(x: 662, y: 500))
    p.addCurve(to: CGPoint(x: 512, y: 230), control1: CGPoint(x: 662, y: 300), control2: CGPoint(x: 604, y: 230))
}
fill(face, skin)
// Румянец.
for x in [CGFloat(418), 606] { fill(path { p in p.addEllipse(in: CGRect(x: x - 34, y: 470, width: 68, height: 30)) }, c(0xF2A3A8, 0.35)) }

// Глаза: светло-голубые, с ресницами и бликами.
func eye(_ cx: CGFloat, _ mirror: CGFloat) {
    let cy: CGFloat = 420
    let white = path { p in p.addEllipse(in: CGRect(x: cx - 36, y: cy - 22, width: 72, height: 44)) }
    fill(white, c(0xFFFFFF))
    ctx.saveGState(); ctx.addPath(white); ctx.clip()
    fill(path { p in p.addEllipse(in: CGRect(x: cx - 21, y: cy - 24, width: 42, height: 46)) }, c(0x86B4D8))
    fill(path { p in p.addEllipse(in: CGRect(x: cx - 21, y: cy - 24, width: 42, height: 18)) }, c(0x5A86AE, 0.6))
    fill(path { p in p.addEllipse(in: CGRect(x: cx - 9, y: cy - 8, width: 18, height: 20)) }, c(0x22303E))
    fill(path { p in p.addEllipse(in: CGRect(x: cx - 12, y: cy - 14, width: 11, height: 11)) }, c(0xFFFFFF))
    fill(path { p in p.addEllipse(in: CGRect(x: cx + 6, y: cy + 5, width: 5, height: 5)) }, c(0xFFFFFF, 0.9))
    ctx.restoreGState()
    // Верхняя ресница — густая, с хвостиком наружу.
    stroke(path { p in
        p.move(to: CGPoint(x: cx - 40 * mirror, y: cy + 2))
        p.addCurve(to: CGPoint(x: cx + 42 * mirror, y: cy - 6), control1: CGPoint(x: cx - 26 * mirror, y: cy - 30), control2: CGPoint(x: cx + 26 * mirror, y: cy - 32))
    }, c(0x4A3428), 6)
    for k in 0..<3 {
        let x = cx + (24 + CGFloat(k) * 8) * mirror
        stroke(path { p in p.move(to: CGPoint(x: x, y: cy - 18 + CGFloat(k) * 5)); p.addLine(to: CGPoint(x: x + 9 * mirror, y: cy - 28 + CGFloat(k) * 6)) }, c(0x4A3428), 3)
    }
    stroke(path { p in p.move(to: CGPoint(x: cx - 26 * mirror, y: cy + 21)); p.addQuadCurve(to: CGPoint(x: cx + 30 * mirror, y: cy + 18), control: CGPoint(x: cx, y: cy + 28)) }, c(0x8A6656, 0.7), 2)
    // Бровь — тонкая, светло-русая.
    stroke(path { p in p.move(to: CGPoint(x: cx - 34 * mirror, y: cy - 50)); p.addQuadCurve(to: CGPoint(x: cx + 36 * mirror, y: cy - 52), control: CGPoint(x: cx, y: cy - 66)) }, c(0xB88E5E), 5)
}
for (x, m) in [(CGFloat(448), CGFloat(-1)), (576, 1)] {
    ctx.saveGState()
    ctx.translateBy(x: x, y: 420); ctx.scaleBy(x: 1.22, y: 1.22); ctx.translateBy(x: -x, y: -420)
    eye(x, m)
    ctx.restoreGState()
}

// Нос и губы.
stroke(path { p in p.move(to: CGPoint(x: 516, y: 462)); p.addQuadCurve(to: CGPoint(x: 508, y: 482), control: CGPoint(x: 520, y: 476)) }, c(0xD9A994), 3)
fill(path { p in
    p.move(to: CGPoint(x: 482, y: 520))
    p.addCurve(to: CGPoint(x: 512, y: 512), control1: CGPoint(x: 492, y: 510), control2: CGPoint(x: 504, y: 508))
    p.addCurve(to: CGPoint(x: 542, y: 520), control1: CGPoint(x: 520, y: 508), control2: CGPoint(x: 532, y: 510))
    p.addCurve(to: CGPoint(x: 482, y: 520), control1: CGPoint(x: 530, y: 540), control2: CGPoint(x: 494, y: 540))
}, c(0xE8949B))
stroke(path { p in p.move(to: CGPoint(x: 484, y: 521)); p.addQuadCurve(to: CGPoint(x: 540, y: 521), control: CGPoint(x: 512, y: 527)) }, c(0xC8707A), 2)

// Чёлка, убранная набок, и пряди у лица — поверх лица.
fill(path { p in
    p.move(to: CGPoint(x: 470, y: 200))
    p.addCurve(to: CGPoint(x: 350, y: 430), control1: CGPoint(x: 380, y: 220), control2: CGPoint(x: 340, y: 320))
    p.addCurve(to: CGPoint(x: 405, y: 330), control1: CGPoint(x: 370, y: 380), control2: CGPoint(x: 380, y: 350))
    p.addCurve(to: CGPoint(x: 520, y: 260), control1: CGPoint(x: 440, y: 300), control2: CGPoint(x: 480, y: 270))
    p.addCurve(to: CGPoint(x: 640, y: 390), control1: CGPoint(x: 580, y: 270), control2: CGPoint(x: 630, y: 320))
    p.addCurve(to: CGPoint(x: 676, y: 420), control1: CGPoint(x: 650, y: 400), control2: CGPoint(x: 666, y: 415))
    p.addCurve(to: CGPoint(x: 470, y: 200), control1: CGPoint(x: 690, y: 260), control2: CGPoint(x: 580, y: 180))
}, hair)
for (sx, ex, side) in [(CGFloat(372), CGFloat(330), CGFloat(-1)), (652, 700, 1)] {
    fill(path { p in
        p.move(to: CGPoint(x: sx, y: 330))
        p.addCurve(to: CGPoint(x: ex, y: 780), control1: CGPoint(x: sx - 20 * side, y: 480), control2: CGPoint(x: ex + 30 * side, y: 640))
        p.addCurve(to: CGPoint(x: ex + 50 * -side, y: 700), control1: CGPoint(x: ex + 10 * -side, y: 760), control2: CGPoint(x: ex + 40 * -side, y: 740))
        p.addCurve(to: CGPoint(x: sx + 18 * -side, y: 360), control1: CGPoint(x: ex + 50 * -side, y: 560), control2: CGPoint(x: sx + 20 * -side, y: 450))
    }, hair)
}
for (a, b, cp) in [(CGPoint(x: 470, y: 205), CGPoint(x: 380, y: 400), CGPoint(x: 390, y: 260)),
                   (CGPoint(x: 500, y: 230), CGPoint(x: 630, y: 380), CGPoint(x: 600, y: 270)),
                   (CGPoint(x: 362, y: 360), CGPoint(x: 345, y: 740), CGPoint(x: 320, y: 560)),
                   (CGPoint(x: 662, y: 360), CGPoint(x: 690, y: 740), CGPoint(x: 712, y: 560))] {
    stroke(path { p in p.move(to: a); p.addQuadCurve(to: b, control: cp) }, hairLight, 5)
    stroke(path { p in p.move(to: CGPoint(x: a.x + 10, y: a.y + 6)); p.addQuadCurve(to: CGPoint(x: b.x + 8, y: b.y), control: CGPoint(x: cp.x + 10, y: cp.y)) }, hairDark.copy(alpha: 0.5)!, 2.5)
}

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .jpeg, properties: [.compressionFactor: 0.92])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

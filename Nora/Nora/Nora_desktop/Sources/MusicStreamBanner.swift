import AppKit

/// One cached grain field for every size of the personal radio banner.
final class MusicStreamBanner: NSButton {
    private static var image: NSImage?
    nonisolated private static let pixels: CGImage? = {
        let w = 940, h = 300
        var px = [UInt8](repeating: 255, count: w*h*4)
        var seed: UInt32 = 0xC0FFEE
        let hues: [(Double,Double,Double)] = [(254,234,240),(255,169,196),(251,29,81),(143,34,88),(69,49,116),(55,83,166),(140,167,224),(255,207,219)]
        for row in 0..<h {
            let y = Double(row)/Double(h)
            let x0 = 0.53 + 0.96 * pow(y-0.77,2) + 0.12*y
            for col in 0..<w {
                seed = seed &* 1664525 &+ 1013904223
                let noise = Double(seed >> 24)/255 - 0.5
                let x = Double(col)/Double(w)
                let d = min(7.0,max(0,(x-x0+noise*0.025)*17.5))
                let i = min(6,Int(d)), mix = d-Double(i)
                let a = hues[i], b = hues[i+1]
                let grain = noise * (d > 0 ? 46 : 14) - (seed % 89 < 2 ? 40 : 0)
                let base = (row*w+col)*4
                func ink(_ lo: Double, _ hi: Double) -> UInt8 {
                    UInt8(min(255,max(0,lo+(hi-lo)*mix+grain)))
                }
                px[base] = ink(a.0, b.0)
                px[base+1] = ink(a.1,b.1)
                px[base+2] = ink(a.2,b.2)
            }
        }
        let space = CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
        guard let data = CGDataProvider(data: Data(px) as CFData),
              let cg = CGImage(width:w, height:h, bitsPerComponent:8, bitsPerPixel:32, bytesPerRow:w*4,
                               space:space, bitmapInfo:info, provider:data, decode:nil, shouldInterpolate:true,
                               intent:.defaultIntent) else { return nil }
        return cg
    }()

    private func prepare() {
        guard !MusicStyle.lite, Self.image == nil else { return }
        if Monitor.isDemo, ProcessInfo.processInfo.environment["NORA_MUSIC_SHOTS"] != nil {
            if let pixels = Self.pixels { Self.image = NSImage(cgImage:pixels,size:.zero) }
            return
        }
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            guard let rendered = Self.pixels else { return }
            DispatchQueue.main.async {
                if Self.image == nil { Self.image = NSImage(cgImage:rendered,size:.zero) }
                self?.needsDisplay = true
            }
        }
    }

    static func artwork() -> NSImage {
        let box = NSSize(width: 616, height: 616)
        return NSImage(size: box, flipped:false) { rect in
            MusicStyle.rgb(0x080404).setFill()
            rect.fill()
            let ruby = MusicStyle.rgb(0xFF280C)
            for i in 0..<88 {
                let t = CGFloat(i) / 88
                let x = 170+sin(5*t)*81
                let y = 332-cos(8*t)*82
                let curve = NSBezierPath(ovalIn:CGRect(x:x-128*t, y:y-172*t, width:166+405*t, height:103+202*t))
                ruby.withAlphaComponent(0.35+0.65*t).setStroke()
                curve.lineWidth = 2.8
                curve.stroke()
            }
            ("НОРА" as NSString).draw(at: CGPoint(x: 28,y: 34), withAttributes: [.font: NSFont.systemFont(ofSize: 45,weight: .heavy), .foregroundColor: ruby])
            return true
        }
    }

    override var intrinsicContentSize: NSSize { .init(width: NSView.noIntrinsicMetric, height: 204) }
    override var isFlipped: Bool { true }
    init(target: AnyObject, action: Selector) {
        super.init(frame: .zero)
        isBordered = false
        title = ""
        translatesAutoresizingMaskIntoConstraints = false
        setButtonType(.momentaryPushIn)
        self.target = target
        self.action = action
        prepare()
        setAccessibilityLabel("Включить «Мой поток» по вашей медиатеке")
        toolTip = "Включить музыку по вашим любимым трекам"
    }
    required init?(coder: NSCoder) { nil }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func draw(_ dirty: NSRect) {
        let w = bounds.width, h = bounds.height
        guard w > 0 && h > 10 else { return }
        NSBezierPath(roundedRect: bounds, xRadius: 16, yRadius: 16).addClip()
        if !MusicStyle.lite, let image = Self.image {
            image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        } else {
            NSGradient(colors:[MusicStyle.rgb(0xFEEAF0),MusicStyle.rgb(0xFECED9)])?.draw(in:bounds,angle:0)
        }
        let margin = min(30, max(16, 0.04*w))
        let color = MusicStyle.rgb(0xF3114C)
        let point = min(h*0.32,w*0.085)
        let font = NSFont.systemFont(ofSize: point, weight: .black)
        let type = NSFontManager.shared.convert(font, toHaveTrait: .condensedFontMask)
        ("МОЙ ПОТОК" as NSString).draw(at: CGPoint(x: margin-2, y: 12), withAttributes: [
            .font: type, .kern: -0.02*point, .foregroundColor: color])
        let cy = h-43
        let rect = CGRect(x:margin,y:cy-23,width:46,height:46)
        MusicStyle.rose.setFill()
        NSBezierPath(ovalIn: rect).fill()
        let play = NSBezierPath()
        play.move(to: NSPoint(x: rect.midX-5, y: cy-8))
        play.line(to: NSPoint(x: rect.midX+9, y: cy))
        play.line(to: NSPoint(x: rect.midX-5, y: cy+8))
        play.close()
        NSColor.white.setFill()
        play.fill()
        let main = w < 494 ? "Включить" : "Музыка под тебя"
        (main as NSString).draw(at: CGPoint(x:margin+58,y:cy-22),withAttributes:[
            .font:NSFont.systemFont(ofSize:19,weight:.bold), .foregroundColor: MusicStyle.rgb(0x23151B)])
        let detail = w < 494 ? "Из медиатеки" : "По любимым трекам"
        (detail as NSString).draw(at: CGPoint(x:margin+58,y:cy+3), withAttributes:[
            .font:NSFont.systemFont(ofSize:14), .foregroundColor: MusicStyle.rgb(0x695760)])
        if isHighlighted { NSColor.black.withAlphaComponent(0.16).setFill(); bounds.fill() }
    }
}

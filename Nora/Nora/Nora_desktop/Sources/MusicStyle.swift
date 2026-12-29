import AppKit

enum MusicStyle {
    private static let modestHardware = ProcessInfo.processInfo.activeProcessorCount <= 2
        || ProcessInfo.processInfo.physicalMemory <= 4 * 1024 * 1024 * 1024
    static var lite: Bool {
        Motion.off || modestHardware || ProcessInfo.processInfo.isLowPowerModeEnabled
            || UserDefaults.standard.bool(forKey: "nora_music_lite")
    }
    static let rose = NSColor(srgbRed: 1, green: 0.175, blue: 0.365, alpha: 1)
    static var dark: Bool { !Theme.isLight }
    static var accent: NSColor { Theme.accent }
    static var surface: NSColor { Theme.card }
    static let palettes = ["Как в Норе", "Графит", "Жемчуг", "Хвоя", "Слива"]
    static var paletteIndex: Int { UserDefaults.standard.integer(forKey:"nora_music_palette") }
    static var background: NSColor {
        switch paletteIndex {
        case 1: return rgb(0x202127)
        case 2: return rgb(0xF5F2ED)
        case 3: return rgb(dark ? 0x102921 : 0xDBECE2)
        case 4: return rgb(dark ? 0x27182D : 0xEFE2F3)
        default: return dark ? rgb(0x0F0D10) : rgb(0xEBE8EB)
        }
    }
    static var chrome: NSColor { Theme.cardStrong }
    static var dock: NSColor { dark ? rgb(0x2A2529) : rgb(0xF4EEF1) }
    static var ink: NSColor { Theme.text }
    static var secondary: NSColor { Theme.textMuted }
    static func rgb(_ hex: Int) -> NSColor {
        .init(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
              blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    /// Downsample once on track changes. The small colour field retains the
    /// arrangement of regions in the artwork without a live, full-size blur.
    static func palette(of image: NSImage?) -> [NSColor] {
        let fallback = [rgb(0xAD3153), rgb(0x643AB6), rgb(0xE96A37)]
        if lite { return fallback }
        var data = [UInt8](repeating: 0, count: 16*16*4)
        guard let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return fallback }
        data.withUnsafeMutableBytes { p in
            guard let c = CGContext(data: p.baseAddress, width: 16, height: 16, bitsPerComponent: 8,
                                    bytesPerRow: 64, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            c.interpolationQuality = .high
            c.draw(cg, in: CGRect(x: 0, y: 0, width: 16, height: 16))
        }
        var samples = [(NSColor, CGFloat)]()
        for i in stride(from: 0, to: data.count, by: 4) where data[i+3] > 170 {
            let color = NSColor(srgbRed: CGFloat(data[i])/255, green: CGFloat(data[i+1])/255,
                                blue: CGFloat(data[i+2])/255, alpha: 1)
            samples.append((color, color.saturationComponent * color.brightnessComponent))
        }
        guard !samples.isEmpty else { return fallback }
        let count = samples.count
        return [0..<count, 0..<max(1,count/2), count/2..<count].map { range in
            let region = samples[range].sorted { $0.1 > $1.1 }
            let c = region[min(region.count-1,region.count/12)].0
            let s = c.saturationComponent
            return NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1).blended(withFraction: 0.92,
                of: NSColor(calibratedHue: s < 0.09 ? 0.69 : c.hueComponent, saturation: min(1,max(0.25,s*1.14)),
                            brightness: max(0.42,c.brightnessComponent), alpha: 1)) ?? c
        }
    }

    static func backdrop(in bounds: CGRect, colors: [NSColor]) {
        rgb(0x09070B).setFill()
        bounds.fill()
        guard !lite, colors.count >= 3, bounds.width > 0 else { return }
        let glows: [(Int, CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (0, 0.36, 0.08, 0.65, 0.75), (1, 0.08, 0.88, 0.53, 0.53), (2, 0.81, 0.83, 0.46, 0.66)
        ]
        for (i,x,y,r,a) in glows {
            let color = colors[i]
            let point = CGPoint(x: bounds.width*x, y: bounds.height*y)
            let g = NSGradient(starting: color.withAlphaComponent(a), ending: color.withAlphaComponent(0))
            g?.draw(fromCenter: point, radius: 0, toCenter: point,
                    radius: max(bounds.width, bounds.height)*r, options: [])
        }
        NSColor.black.withAlphaComponent(NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.64 : 0.19).setFill()
        bounds.fill()
    }
}

/// A normal NSButton, including focus and accessibility, with a circular or pill surface.
final class MusicButton: NSButton {
    enum Style { case soft, flat, accent, glass, tile }
    var style: Style = .soft { didSet { needsDisplay = true } }
    var selected = false {
        didSet {
            if selected != oldValue { setAccessibilityValue(selected ? 1 : 0); needsDisplay = true }
        }
    }
    var iconSize: CGFloat = 15 { didSet { rebuildIcon() } }
    var color: NSColor? { didSet { needsDisplay = true } }
    var icon: String = "" { didSet { if oldValue != icon { rebuildIcon() } } }
    var caption = "" { didSet { needsDisplay = true } }
    var keyHint = "" { didSet { needsDisplay = true } }
    var run: ((MusicButton) -> Void)?
    private var glyph: NSImage?
    private var hovered = false
    private var tracker: NSTrackingArea?
    init(_ icon: String, _ tip: String, _ style: Style = .soft, caption: String = "") {
        super.init(frame: NSRect(x: 0, y: 0, width: 44, height: 44))
        title = ""
        isBordered = false
        bezelStyle = .regularSquare
        setButtonType(.momentaryPushIn)
        self.style = style
        self.caption = caption
        self.icon = icon
        self.target = self
        self.action = #selector(press)
        label(tip)
        rebuildIcon()
    }
    required init?(coder: NSCoder) { nil }
    func label(_ name: String) {
        setAccessibilityLabel(name)
        toolTip = name
    }
    @objc private func press() { run?(self) }
    private func rebuildIcon() {
        glyph = icon.isEmpty ? nil : NSImage(compatSymbol: icon, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: iconSize, weight: .semibold))
        needsDisplay = true
    }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }
    override func resetCursorRects() { if isEnabled { addCursorRect(bounds, cursor: .pointingHand) } }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracker { removeTrackingArea(tracker) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect,.activeInKeyWindow,.mouseEnteredAndExited], owner: self)
        addTrackingArea(area)
        tracker = area
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }
    override func draw(_ dirty: NSRect) {
        let solid = style == .accent
        let glass = style == .glass
        let role: DesignSystem.ButtonRole = solid ? .primary : selected ? .selected :
            (style == .flat || glass ? .ghost : .secondary)
        let paint = role.colors(light: Theme.isLight, hovered: hovered && isEnabled, down: isEnabled && isHighlighted)
        let content = solid ? paint.ink : color ?? (glass && !selected ? .white : paint.ink)
        let ink = content.withAlphaComponent(isEnabled ? 1 : 0.45)
        let box = bounds.insetBy(dx: 2, dy: 2)
        let radius = min(DesignSystem.Radius.control, box.height / 2)
        let path = NSBezierPath(roundedRect: box, xRadius: radius, yRadius: radius)
        if glass && !selected {
            NSColor.black.withAlphaComponent(Glass.prefersSolid ? 1 : isHighlighted ? 0.8 : hovered ? 0.7 : 0.6).setFill()
        } else {
            paint.fill.setFill()
        }
        path.fill()
        if selected {
            ink.setStroke()
            path.lineWidth = 2
            path.stroke()
        }
        let font = NSFont.systemFont(ofSize: 13, weight: selected ? .semibold : .medium)
        let text = caption as NSString
        let attrs: [NSAttributedString.Key:Any] = [.font: font, .foregroundColor: ink]
        let labelWidth = ceil(text.size(withAttributes: attrs).width)
        let tagWidth: CGFloat = keyHint.isEmpty ? 0 : (keyHint.count > 1 ? 36 : 24)
        let size = glyph?.size ?? .zero
        let gap: CGFloat = caption.isEmpty || glyph == nil ? 0 : 6
        var x = (bounds.width - labelWidth - size.width - gap - tagWidth) * 0.5
        if let glyph {
            let rect = NSRect(x: x.rounded(), y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height)
            NSGraphicsContext.saveGraphicsState()
            if let ctx = NSGraphicsContext.current?.cgContext {
                ctx.beginTransparencyLayer(auxiliaryInfo: nil)
                glyph.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                ink.setFill()
                rect.fill(using: .sourceIn)
                ctx.endTransparencyLayer()
            }
            NSGraphicsContext.restoreGraphicsState()
            x += size.width + gap
        }
        if !caption.isEmpty {
            text.draw(at: CGPoint(x: x.rounded(), y: (bounds.midY - text.size(withAttributes: attrs).height/2).rounded()), withAttributes: attrs)
        }
        if !keyHint.isEmpty {
            let pill = NSRect(x: x+labelWidth+5, y: bounds.midY-10, width: tagWidth-3, height: 20)
            NSColor.white.withAlphaComponent(0.12).setFill()
            NSBezierPath(roundedRect: pill, xRadius: 5, yRadius: 5).fill()
            let k = keyHint as NSString
            let attrs: [NSAttributedString.Key:Any] = [.font:NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white.withAlphaComponent(0.75)]
            let sz = k.size(withAttributes: attrs)
            k.draw(at: CGPoint(x: (pill.midX-sz.width/2).rounded(), y: (pill.midY-sz.height/2).rounded()), withAttributes: attrs)
        }
    }
}

final class MusicArtworkTile: NSView {
    var artworkRequest = UUID()
    var image: NSImage? { didSet { needsDisplay = true } }
    var tiles: [Int:NSImage] = [:]
    var radius: CGFloat = 9
    var colors = [MusicStyle.rgb(0xAF123E), MusicStyle.rgb(0x240929)] { didSet { needsDisplay = true } }
    var symbol = "music.note" { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).addClip()
        if tiles.count == 4 {
            let w = bounds.width/2, h = bounds.height/2
            for i in 0..<4 {
                let box = NSRect(x:CGFloat(i%2)*w,y:CGFloat(i/2)*h,width:w,height:h)
                tiles[i]?.draw(in:box, from:.zero, operation:.sourceOver, fraction:1, respectFlipped:true, hints:nil)
            }
        } else if let image = image ?? tiles[0], image.size.width > 0, image.size.height > 0 {
            let scale = max(bounds.width / image.size.width, bounds.height / image.size.height)
            let w = image.size.width * scale, h = image.size.height * scale
            image.draw(in: NSRect(x:(bounds.width-w)/2,y:(bounds.height-h)/2,width:w,height:h), from: .zero,
                       operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
        } else {
            NSGradient(colors: colors)?.draw(in: bounds, angle: -50)
            let name = NSImage(compatSymbol: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: min(bounds.width,bounds.height)*0.39, weight: .bold))
            if let name {
                let rect = NSRect(x: bounds.midX-name.size.width/2, y: bounds.midY-name.size.height/2, width: name.size.width, height: name.size.height)
                guard let context = NSGraphicsContext.current?.cgContext else { return }
                context.beginTransparencyLayer(auxiliaryInfo: nil)
                name.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                (symbol == "plus" ? MusicStyle.accent : .white).setFill()
                rect.fill(using: .sourceIn)
                context.endTransparencyLayer()
            }
        }
    }
}

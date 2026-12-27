import AppKit

// MARK: - Иконка приложения

/// Иконки Норы: минималистичные рисунки (экран Mac и ноутбук в солнечных очках, очки, лицо…)
/// в готовых цветах или в своих — фон, основной, второй и детали по отдельности. Рисуются кодом по сетке
/// иконок macOS: холст 1024, тело 824×824 в форме суперэллипса, мягкая тень снизу.
/// Цвета ровные, без переливов. Выбор — в «Оформлении»: пока Нора открыта, иконка меняется
/// в Доке и в переключателе программ. Файл AppIcon.icns рисуется этим же кодом («Экран» на чёрном).
enum AppIcons {

    struct Palette {
        let key: String
        let title: String
        let background: NSColor
        /// Основной знак: буква, облачко, глаза.
        let mark: NSColor
        /// Второй цвет знака: диагональ N, кольцо, точка, улыбка.
        let accent: NSColor
        /// Детали поверх знака: столбики внутри облачка.
        let inner: NSColor
        /// Светлый фон — кромка по краю тёмная, а не светлая.
        let light: Bool
    }

    struct Design {
        let key: String
        let title: String
    }

    static let designs: [Design] = [
        Design(key: "screen", title: "Экран"),
        Design(key: "laptop", title: "Ноутбук"),
        Design(key: "shades", title: "Очки"),
        Design(key: "cool", title: "Улыбка"),
        Design(key: "face", title: "Лицо"),
        Design(key: "bubble", title: "Облачко"),
        Design(key: "wave", title: "Волна"),
    ]

    private static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    static let palettes: [Palette] = {
        let orange = rgb(0xFF9F0A)
        let ink = rgb(0x1C1C1E)
        /// Цветной фон: знак белый (или тёмный), второй тон — тот же знак, наполовину растворённый в фоне.
        func solid(_ key: String, _ title: String, _ background: NSColor, mark: NSColor = .white, light: Bool = false) -> Palette {
            Palette(key: key, title: title, background: background, mark: mark,
                    accent: mark.blended(withFraction: 0.45, of: background) ?? mark, inner: background, light: light)
        }
        return [
            Palette(key: "black", title: "Чёрная", background: rgb(0x0E0E10), mark: .white,
                    accent: orange, inner: orange, light: false),
            Palette(key: "white", title: "Белая", background: .white, mark: ink,
                    accent: rgb(0xFF8A00), inner: rgb(0xFF8A00), light: true),
            Palette(key: "graphite", title: "Графит", background: rgb(0x2C2C2E), mark: .white,
                    accent: rgb(0x0A84FF), inner: rgb(0x0A84FF), light: false),
            solid("blue", "Синяя", rgb(0x007AFF)),
            solid("orange", "Оранжевая", rgb(0xFF9500)),
            solid("green", "Зелёная", rgb(0x34C759)),
            solid("red", "Красная", rgb(0xFF3B30)),
            solid("yellow", "Жёлтая", rgb(0xFFCC00), mark: ink, light: true),
            solid("cobalt", "Кобальт", rgb(0x1948D6)),
            solid("raspberry", "Малина", rgb(0xB70C50)),
            solid("jade", "Нефрит", rgb(0x00785C)),
            solid("violet", "Фиолетовая", rgb(0x5725C7)),
            Palette(key: "night", title: "Ночь", background: rgb(0x0E0E10), mark: .white,
                    accent: rgb(0x2C2C2E), inner: rgb(0xFF3B30), light: false),
            Palette(key: "cherry", title: "Вишня", background: rgb(0x5A0A10), mark: rgb(0xFFD7D9),
                    accent: rgb(0x1C1C1E), inner: rgb(0xFF453A), light: false),
        ]
    }()

    // MARK: Свои цвета

    /// Свои цвета иконки: фон, основной (оправа, экран), второй (стёкла, улыбка) и детали (блик).
    static let customKey = "custom"
    static let customParts: [(key: String, title: String)] = [
        ("background", "Фон"), ("mark", "Основной"), ("accent", "Второй"), ("inner", "Детали"),
    ]

    static func customColor(_ part: String) -> NSColor {
        let fallback = ["background": rgb(0x0E0E10), "mark": NSColor.white, "accent": rgb(0x2C2C2E),
                        "inner": rgb(0xFF3B30)][part] ?? .white
        guard let hex = UserDefaults.standard.string(forKey: "nora_icon_custom_" + part), let value = UInt32(hex, radix: 16)
        else { return fallback }
        return rgb(value)
    }

    static func setCustomColor(_ color: NSColor, for part: String) {
        guard let c = color.usingColorSpace(.sRGB) else { return }
        let hex = String(format: "%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
        UserDefaults.standard.set(hex, forKey: "nora_icon_custom_" + part)
        select(palette: customKey)
    }

    static var customPalette: Palette {
        let background = customColor("background")
        let light = (background.usingColorSpace(.sRGB).map { 0.2126 * $0.redComponent + 0.7152 * $0.greenComponent
            + 0.0722 * $0.blueComponent } ?? 0) > 0.7
        return Palette(key: customKey, title: "Свои цвета", background: background, mark: customColor("mark"),
                       accent: customColor("accent"), inner: customColor("inner"), light: light)
    }

    // MARK: Выбор

    static let defaultDesign = "screen"
    static let defaultPalette = "black"

    static var designKey: String {
        let stored = UserDefaults.standard.string(forKey: "nora_icon_design") ?? defaultDesign
        return designs.contains { $0.key == stored } ? stored : defaultDesign
    }

    static var paletteKey: String {
        let stored = UserDefaults.standard.string(forKey: "nora_icon_palette") ?? defaultPalette
        return stored == customKey || palettes.contains { $0.key == stored } ? stored : defaultPalette
    }

    static func palette(_ key: String) -> Palette {
        key == customKey ? customPalette : (palettes.first { $0.key == key } ?? palettes[0])
    }

    static var currentTitle: String {
        "\(designs.first { $0.key == designKey }?.title ?? "Экран") · \(palette(paletteKey).title)"
    }

    /// Выбрать рисунок и/или цвет: иконка меняется сразу.
    static func select(design: String? = nil, palette: String? = nil) {
        if let design { UserDefaults.standard.set(design, forKey: "nora_icon_design") }
        if let palette { UserDefaults.standard.set(palette, forKey: "nora_icon_palette") }
        applyToDock()
        NotificationCenter.default.post(name: .noraAppIconChanged, object: nil)
    }

    /// Иконка в Доке и в переключателе программ. «Экран» на чёрном — это иконка из бандла, её и оставляем.
    static func applyToDock() {
        if designKey == defaultDesign && paletteKey == defaultPalette {
            NSApp.applicationIconImage = nil
            return
        }
        let image = NSImage(size: NSSize(width: 512, height: 512))
        image.addRepresentation(bitmap(design: designKey, palette: palette(paletteKey), pixels: 1024))
        NSApp.applicationIconImage = image
    }

    // MARK: Картинки

    /// Иконка как картинка любого размера. plain — только тело, без полей и тени
    /// (для логотипа в окне и плиток выбора).
    static func image(design: String, palette: Palette, size: CGFloat, plain: Bool = false) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(design: design, palette: palette, in: context, size: rect.width, plain: plain)
            return true
        }
    }

    /// Выбранная сейчас иконка.
    static func current(size: CGFloat, plain: Bool = false) -> NSImage {
        image(design: designKey, palette: palette(paletteKey), size: size, plain: plain)
    }

    /// Точно в пикселях, в sRGB — для Дока и файлов иконки.
    static func bitmap(design: String, palette: Palette, pixels: Int, plain: Bool = false) -> NSBitmapImageRep {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(design: design, palette: palette, in: context, size: CGFloat(pixels), plain: plain)
        let rep = NSBitmapImageRep(cgImage: context.makeImage()!)
        rep.size = NSSize(width: pixels, height: pixels)
        return rep
    }

    /// Рисует иконку в квадрат size×size. Все размеры ниже — в единицах сетки 1024.
    static func draw(design: String, palette: Palette, in ctx: CGContext, size: CGFloat, plain: Bool) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        if plain {
            // Тело во весь квадрат: 824 единицы сетки — это size точек.
            ctx.scaleBy(x: size / 824, y: size / 824)
            ctx.translateBy(x: -100, y: -100)
        } else {
            ctx.scaleBy(x: size / 1024, y: size / 1024)
        }
        let body = CGRect(x: 100, y: 100, width: 824, height: 824)
        let shape = squircle(body)

        ctx.saveGState()
        if !plain {
            ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: NSColor(white: 0, alpha: 0.32).cgColor)
        }
        ctx.addPath(shape)
        ctx.setFillColor(palette.background.cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(shape)
        ctx.clip()
        drawGlyph(design, palette: palette, in: ctx)
        // Тонкая кромка: на тёмном — светлая, на светлом — тёмная. Половина линии срезана по форме.
        ctx.addPath(shape)
        ctx.setStrokeColor((palette.light ? NSColor(white: 0, alpha: 0.10) : NSColor(white: 1, alpha: 0.10)).cgColor)
        ctx.setLineWidth(5)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Форма иконок macOS — суперэллипс: углы скругляются плавно, без излома.
    private static func squircle(_ rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        let a = rect.width / 2, b = rect.height / 2
        let exponent: CGFloat = 2 / 5
        let steps = 360
        for step in 0..<steps {
            let t = CGFloat(step) / CGFloat(steps) * 2 * .pi
            let c = cos(t), s = sin(t)
            let point = CGPoint(x: rect.midX + a * copysign(pow(abs(c), exponent), c),
                                y: rect.midY + b * copysign(pow(abs(s), exponent), s))
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }

    // MARK: Рисунки

    private static func line(_ ctx: CGContext, _ points: [CGPoint], width: CGFloat, color: NSColor) {
        guard let first = points.first else { return }
        ctx.beginPath()
        ctx.move(to: first)
        for point in points.dropFirst() { ctx.addLine(to: point) }
        ctx.setLineWidth(width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setStrokeColor(color.cgColor)
        ctx.strokePath()
    }

    /// Второй цвет, который видно на фоне: тёмные стёкла на тёмном фоне хороши для очков,
    /// но улыбка или полоска того же цвета пропали бы — тогда берём цвет деталей.
    private static func visibleAccent(_ palette: Palette) -> NSColor {
        func lum(_ c: NSColor) -> CGFloat {
            guard let c = c.usingColorSpace(.sRGB) else { return 0 }
            return 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
        }
        return abs(lum(palette.accent) - lum(palette.background)) < 0.12 ? palette.inner : palette.accent
    }

    /// Солнечные очки в духе классических «вайфареров»: широкая верхняя кромка оправы, стёкла-трапеции
    /// со скруглённым низом и короткий блик. Рисуются вокруг center в масштабе scale (1 — ширина ~640 сетки).
    private static func sunglasses(_ ctx: CGContext, center: CGPoint, scale k: CGFloat, palette: Palette, lens: NSColor? = nil) {
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.scaleBy(x: k, y: k)
        func lensPath(mirrored: Bool) -> CGPath {
            let m: CGFloat = mirrored ? -1 : 1
            let path = CGMutablePath()
            path.move(to: CGPoint(x: m * -318, y: 96))
            path.addLine(to: CGPoint(x: m * -42, y: 74))
            path.addLine(to: CGPoint(x: m * -56, y: -36))
            path.addQuadCurve(to: CGPoint(x: m * -122, y: -104), control: CGPoint(x: m * -62, y: -104))
            path.addLine(to: CGPoint(x: m * -236, y: -104))
            path.addQuadCurve(to: CGPoint(x: m * -300, y: -40), control: CGPoint(x: m * -296, y: -104))
            path.closeSubpath()
            return path
        }
        for mirrored in [false, true] {
            let path = lensPath(mirrored: mirrored)
            ctx.addPath(path)
            ctx.setFillColor((lens ?? palette.accent).cgColor)
            ctx.fillPath()
            ctx.addPath(path)
            ctx.setStrokeColor(palette.mark.cgColor)
            ctx.setLineWidth(34)
            ctx.setLineJoin(.round)
            ctx.strokePath()
            // Широкая верхняя кромка — главная черта формы.
            let m: CGFloat = mirrored ? -1 : 1
            line(ctx, [CGPoint(x: m * -322, y: 92), CGPoint(x: m * -40, y: 70)], width: 64, color: palette.mark)
            // Блик — короткая косая черта в верхнем углу стекла.
            line(ctx, [CGPoint(x: m * -250, y: 34), CGPoint(x: m * -206, y: -30)], width: 22, color: palette.inner)
        }
        // Перемычка.
        ctx.beginPath()
        ctx.move(to: CGPoint(x: -44, y: 56))
        ctx.addQuadCurve(to: CGPoint(x: 44, y: 56), control: CGPoint(x: 0, y: 92))
        ctx.setLineWidth(30)
        ctx.setLineCap(.round)
        ctx.setStrokeColor(palette.mark.cgColor)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawGlyph(_ design: String, palette: Palette, in ctx: CGContext) {
        switch design {
        case "screen":
            // Монитор: экран контуром, ножка и подставка; на экране — солнечные очки.
            let screen = CGRect(x: 214, y: 352, width: 596, height: 420)
            ctx.addPath(CGPath(roundedRect: screen, cornerWidth: 54, cornerHeight: 54, transform: nil))
            ctx.setStrokeColor(palette.mark.cgColor)
            ctx.setLineWidth(36)
            ctx.strokePath()
            line(ctx, [CGPoint(x: 512, y: 334), CGPoint(x: 512, y: 266)], width: 40, color: palette.mark)
            line(ctx, [CGPoint(x: 418, y: 250), CGPoint(x: 606, y: 250)], width: 36, color: palette.mark)
            sunglasses(ctx, center: CGPoint(x: 512, y: 566), scale: 0.66, palette: palette)

        case "laptop":
            // Открытый ноутбук: экран и основание с выемкой; на экране — очки.
            let screen = CGRect(x: 246, y: 396, width: 532, height: 352)
            ctx.addPath(CGPath(roundedRect: screen, cornerWidth: 40, cornerHeight: 40, transform: nil))
            ctx.setStrokeColor(palette.mark.cgColor)
            ctx.setLineWidth(34)
            ctx.strokePath()
            let base = CGRect(x: 168, y: 300, width: 688, height: 56)
            ctx.addPath(CGPath(roundedRect: base, cornerWidth: 28, cornerHeight: 28, transform: nil))
            ctx.setFillColor(palette.mark.cgColor)
            ctx.fillPath()
            let notch = CGRect(x: 452, y: 328, width: 120, height: 28)
            ctx.addPath(CGPath(roundedRect: notch, cornerWidth: 14, cornerHeight: 14, transform: nil))
            ctx.setFillColor(palette.background.cgColor)
            ctx.fillPath()
            sunglasses(ctx, center: CGPoint(x: 512, y: 576), scale: 0.6, palette: palette)

        case "shades":
            // Только очки — крупно.
            sunglasses(ctx, center: CGPoint(x: 512, y: 530), scale: 1.12, palette: palette)

        case "cool":
            // Нора в очках: очки и улыбка вторым цветом.
            sunglasses(ctx, center: CGPoint(x: 512, y: 600), scale: 0.92, palette: palette)
            ctx.beginPath()
            ctx.addArc(center: CGPoint(x: 512, y: 470), radius: 150,
                       startAngle: 215 * .pi / 180, endAngle: 325 * .pi / 180, clockwise: false)
            ctx.setLineWidth(52)
            ctx.setLineCap(.round)
            ctx.setStrokeColor(palette.mark.cgColor)
            ctx.strokePath()

        case "wave":
            // Голос: пять столбиков, средний — вторым цветом.
            let heights: [CGFloat] = [170, 310, 430, 310, 170]
            let width: CGFloat = 72, gap: CGFloat = 40
            var x = 512 - (CGFloat(heights.count) * width + CGFloat(heights.count - 1) * gap) / 2
            for (index, height) in heights.enumerated() {
                let bar = CGRect(x: x, y: 512 - height / 2, width: width, height: height)
                ctx.addPath(CGPath(roundedRect: bar, cornerWidth: width / 2, cornerHeight: width / 2, transform: nil))
                ctx.setFillColor((index == heights.count / 2 ? visibleAccent(palette) : palette.mark).cgColor)
                ctx.fillPath()
                x += width + gap
            }

        case "bubble":
            // Облачко речи с хвостиком слева снизу, внутри — голос.
            let bubble = CGRect(x: 232, y: 320, width: 560, height: 430)
            let path = CGMutablePath()
            path.addPath(CGPath(roundedRect: bubble, cornerWidth: 150, cornerHeight: 150, transform: nil))
            path.move(to: CGPoint(x: 330, y: 350))
            path.addCurve(to: CGPoint(x: 262, y: 242), control1: CGPoint(x: 322, y: 300), control2: CGPoint(x: 300, y: 262))
            path.addCurve(to: CGPoint(x: 430, y: 332), control1: CGPoint(x: 340, y: 248), control2: CGPoint(x: 396, y: 282))
            path.closeSubpath()
            ctx.addPath(path)
            ctx.setFillColor(palette.mark.cgColor)
            ctx.fillPath()
            let heights: [CGFloat] = [96, 196, 270, 196, 96]
            let width: CGFloat = 46, gap: CGFloat = 34
            var x = bubble.midX - (CGFloat(heights.count) * width + CGFloat(heights.count - 1) * gap) / 2
            for height in heights {
                let bar = CGRect(x: x, y: bubble.midY - height / 2, width: width, height: height)
                ctx.addPath(CGPath(roundedRect: bar, cornerWidth: width / 2, cornerHeight: width / 2, transform: nil))
                x += width + gap
            }
            ctx.setFillColor(palette.inner.cgColor)
            ctx.fillPath()

        case "face":
            // Нора-компаньон: два глаза и улыбка вторым цветом.
            for eyeX: CGFloat in [382, 642] {
                let eye = CGRect(x: eyeX - 48, y: 626 - 100, width: 96, height: 200)
                ctx.addPath(CGPath(roundedRect: eye, cornerWidth: 48, cornerHeight: 48, transform: nil))
            }
            ctx.setFillColor(palette.mark.cgColor)
            ctx.fillPath()
            ctx.beginPath()
            ctx.addArc(center: CGPoint(x: 512, y: 516), radius: 185,
                       startAngle: 210 * .pi / 180, endAngle: 330 * .pi / 180, clockwise: false)
            ctx.setLineWidth(64)
            ctx.setLineCap(.round)
            ctx.setStrokeColor(visibleAccent(palette).cgColor)
            ctx.strokePath()

        default:
            drawGlyph("screen", palette: palette, in: ctx)
        }
    }

    // MARK: Файлы

    /// Служебно: набор для AppIcon.icns («Экран» на чёрном) и лист со всеми иконками для просмотра.
    static func export(to folder: URL) {
        let fm = FileManager.default
        let set = folder.appendingPathComponent("AppIcon.iconset", isDirectory: true)
        try? fm.createDirectory(at: set, withIntermediateDirectories: true)
        let main = palette(defaultPalette)
        for base in [16, 32, 128, 256, 512] {
            for (scale, suffix) in [(1, ""), (2, "@2x")] {
                let rep = bitmap(design: defaultDesign, palette: main, pixels: base * scale)
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: set.appendingPathComponent("icon_\(base)x\(base)\(suffix).png"))
            }
        }
        // Лист: строки — рисунки, столбцы — цвета, с подписями.
        let cell = 150, left = 130, top = 46
        let width = left + cell * palettes.count + 20, height = top + cell * designs.count + 16
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.setFillColor(NSColor(srgbRed: 0.91, green: 0.91, blue: 0.92, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor(white: 0.2, alpha: 1),
        ]
        for (column, palette) in palettes.enumerated() {
            let text = palette.title as NSString
            let size = text.size(withAttributes: attributes)
            text.draw(at: NSPoint(x: CGFloat(left + column * cell + cell / 2) - size.width / 2,
                                  y: CGFloat(height - top + 14)), withAttributes: attributes)
        }
        for (row, design) in designs.enumerated() {
            let y = height - top - (row + 1) * cell
            (design.title as NSString).draw(at: NSPoint(x: 16, y: CGFloat(y + cell / 2 - 9)), withAttributes: attributes)
            for (column, palette) in palettes.enumerated() {
                ctx.saveGState()
                ctx.translateBy(x: CGFloat(left + column * cell + 7), y: CGFloat(y + 7))
                draw(design: design.key, palette: palette, in: ctx, size: CGFloat(cell - 14), plain: false)
                ctx.restoreGState()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        if let image = ctx.makeImage(),
           let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
            try? data.write(to: folder.appendingPathComponent("all-icons.png"))
        }
    }
}

extension Notification.Name {
    /// Сменили иконку приложения в «Оформлении».
    static let noraAppIconChanged = Notification.Name("noraAppIconChanged")
}

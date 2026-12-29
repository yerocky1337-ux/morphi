import AppKit

// MARK: - Обрезка своих образов

/// Обрезка не портит исходник: при первой обрезке оригинал (фото, вырезанная фигура или кадры видео)
/// копируется в originals/<ключ>, и каждая новая обрезка делается заново из него. «Сбросить» — вернуть как было.
extension CustomOutfit {

    var originalsFolder: URL {
        Self.folder.appendingPathComponent("originals", isDirectory: true).appendingPathComponent(key, isDirectory: true)
    }

    private var videoFolder: URL { Self.folder.appendingPathComponent(key, isDirectory: true) }

    /// «Живой человек» собирается из папки с видео — его кадры не обрезаются.
    var canCrop: Bool { key != PersonProfile.outfitKey }

    /// Что показать в редакторе: исходник до обрезки (вырезанная фигура или первый кадр).
    var editorImage: NSImage? {
        let fm = FileManager.default
        if isVideo {
            let original = originalsFolder.appendingPathComponent("f000.png")
            return NSImage(contentsOf: fm.fileExists(atPath: original.path) ? original : videoFolder.appendingPathComponent("f000.png"))
        }
        let original = originalsFolder.appendingPathComponent("cutout.png")
        if fm.fileExists(atPath: original.path) { return NSImage(contentsOf: original) }
        return NSImage(contentsOf: displayURL)
    }

    /// Копия исходников — один раз, до первой обрезки.
    private func backupOriginals() throws {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: originalsFolder.path) else { return }
        try fm.createDirectory(at: originalsFolder, withIntermediateDirectories: true)
        if isVideo {
            for index in 0..<(frameCount ?? 0) {
                let name = String(format: "f%03d.png", index)
                try? fm.copyItem(at: videoFolder.appendingPathComponent(name), to: originalsFolder.appendingPathComponent(name))
            }
            let mouthInfo = MouthInfo(track: mouthTrack, mouth: mouth, size: mouthSize)
            try JSONEncoder().encode(mouthInfo).write(to: originalsFolder.appendingPathComponent("mouth.json"))
        } else {
            try fm.copyItem(at: url, to: originalsFolder.appendingPathComponent("source"))
            if let cutout {
                try fm.copyItem(at: Self.folder.appendingPathComponent(cutout),
                                to: originalsFolder.appendingPathComponent("cutout.png"))
            }
        }
    }

    private struct MouthInfo: Codable {
        var track: [CGPoint]?
        var mouth: CGPoint?
        var size: CGFloat?
    }

    /// Обрезает образ по рамке (nil — вернуть исходник). Блокирует — вызывать в фоне.
    static func applyCrop(_ outfit: CustomOutfit, crop: CGRect?) throws -> CustomOutfit {
        var updated = outfit
        try outfit.backupOriginals()
        let box = crop.map { $0.intersection(CGRect(x: 0, y: 0, width: 1, height: 1)) } ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        let full = box.width > 0.995 && box.height > 0.995
        updated.crop = full ? nil : box

        func cropped(_ url: URL) -> CGImage? {
            guard let data = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(data, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true
                  ] as CFDictionary) else { return nil }
            let w = CGFloat(cg.width), h = CGFloat(cg.height)
            // У CGImage начало координат сверху слева — как и у рамки.
            let pixels = CGRect(x: box.minX * w, y: box.minY * h, width: box.width * w, height: box.height * h).integral
            return full ? cg : cg.cropping(to: pixels)
        }
        func write(_ image: CGImage, to url: URL) throws {
            guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                throw AgentError(message: "Не получилось сохранить картинку")
            }
            try data.write(to: url, options: .atomic)
        }

        if outfit.isVideo {
            let fm = FileManager.default
            for index in 0..<(outfit.frameCount ?? 0) {
                let name = String(format: "f%03d.png", index)
                guard let frame = cropped(outfit.originalsFolder.appendingPathComponent(name)) else { continue }
                try write(frame, to: outfit.videoFolder.appendingPathComponent(name))
                if index == 0 {
                    updated.detail?.contours = nil
                    updated.detail = withDetectedFace(updated, source: frame).detail
                }
            }
            // Разметка кадров считалась по старым кадрам — пусть посчитается заново.
            for stale in ["meta2.json", "edges.json"] { try? fm.removeItem(at: outfit.videoFolder.appendingPathComponent(stale)) }
            if let data = try? Data(contentsOf: outfit.originalsFolder.appendingPathComponent("mouth.json")),
               let info = try? JSONDecoder().decode(MouthInfo.self, from: data) {
                func shift(_ p: CGPoint) -> CGPoint {
                    CGPoint(x: (p.x - box.minX) / box.width, y: (p.y - box.minY) / box.height)
                }
                updated.mouthTrack = info.track?.map(shift)
                updated.mouth = info.mouth.map(shift)
                updated.mouthSize = info.size.map { $0 / box.width }
            }
        } else {
            guard let source = cropped(outfit.originalsFolder.appendingPathComponent("source")) else {
                throw AgentError(message: "Не нашла исходное фото образа")
            }
            try write(source, to: outfit.url)
            if let cutout = outfit.cutout,
               let cut = cropped(outfit.originalsFolder.appendingPathComponent("cutout.png")) {
                try write(cut, to: folder.appendingPathComponent(cutout))
                updated.subjectBox = PetAssets.opaqueBox(cut)
            }
            // Глаза и рот — заново, по обрезанному фото: старые точки к нему уже не подходят.
            updated.detail?.contours = nil
            updated.leftEye = nil
            updated.rightEye = nil
            updated.mouth = nil
            updated.eyeSize = nil
            updated.mouthSize = nil
            updated = withDetectedFace(updated, source: source)
        }
        update(updated)
        return updated
    }

    /// Удаляет копии исходников вместе с образом.
    func removeOriginals() {
        try? FileManager.default.removeItem(at: originalsFolder)
    }
}

// MARK: - Рамка обрезки

/// Картинка с рамкой обрезки, как в «Фото»: уголки и края тянутся, внутри рамку можно двигать,
/// снаружи затемнено, пока тянут — сетка третей. Рамка хранится в долях картинки, сверху вниз.
final class CropCanvas: NSView {

    var image: NSImage? { didSet { needsDisplay = true } }
    /// Рамка в долях картинки (0…1), сверху вниз.
    var crop = CGRect(x: 0, y: 0, width: 1, height: 1) { didSet { needsDisplay = true; onChange?() } }
    /// Ширина к высоте в пикселях картинки; nil — свободно.
    var aspect: CGFloat? { didSet { applyAspect() } }
    var onChange: (() -> Void)?

    private enum Grip { case move, left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight }
    private var grip: Grip?
    private var startCrop = CGRect.zero
    private var startPoint = NSPoint.zero

    override var isFlipped: Bool { true }

    /// Где картинка на экране (вписана по центру).
    private var imageRect: NSRect {
        guard let size = image?.size, size.width > 0, size.height > 0 else { return bounds }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        let w = size.width * scale, h = size.height * scale
        return NSRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
    }

    private var cropOnScreen: NSRect {
        let r = imageRect
        return NSRect(x: r.minX + crop.minX * r.width, y: r.minY + crop.minY * r.height,
                      width: crop.width * r.width, height: crop.height * r.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedWhite: 0.08, alpha: 1).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 14, yRadius: 14).fill()
        guard let image else { return }
        let picture = imageRect
        // Шахматка под прозрачной фигурой — видно, где картинка, а где пусто.
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: picture).addClip()
        let cell: CGFloat = 10
        for row in 0...Int(picture.height / cell) {
            for col in 0...Int(picture.width / cell) where (row + col) % 2 == 0 {
                NSColor(calibratedWhite: 1, alpha: 0.05).setFill()
                NSRect(x: picture.minX + CGFloat(col) * cell, y: picture.minY + CGFloat(row) * cell,
                       width: cell, height: cell).fill()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        image.draw(in: picture, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)

        let box = cropOnScreen
        // Снаружи рамки — затемнение.
        let shade = NSBezierPath(rect: picture)
        shade.append(NSBezierPath(rect: box))
        shade.windingRule = .evenOdd
        NSColor(calibratedWhite: 0, alpha: 0.6).setFill()
        shade.fill()

        // Сетка третей — только пока тянут.
        if grip != nil {
            NSColor(calibratedWhite: 1, alpha: 0.35).setStroke()
            let lines = NSBezierPath()
            lines.lineWidth = 0.5
            for k in 1...2 {
                let x = box.minX + box.width * CGFloat(k) / 3
                let y = box.minY + box.height * CGFloat(k) / 3
                lines.move(to: NSPoint(x: x, y: box.minY))
                lines.line(to: NSPoint(x: x, y: box.maxY))
                lines.move(to: NSPoint(x: box.minX, y: y))
                lines.line(to: NSPoint(x: box.maxX, y: y))
            }
            lines.stroke()
        }
        NSColor(calibratedWhite: 1, alpha: 0.9).setStroke()
        let border = NSBezierPath(rect: box.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        border.stroke()

        // Уголки — толстые «Г», как в «Фото».
        let arm = min(22, box.width / 3, box.height / 3)
        let corners = NSBezierPath()
        corners.lineWidth = 4
        corners.lineCapStyle = .square
        for (x, y, dx, dy) in [(box.minX, box.minY, 1.0, 1.0), (box.maxX, box.minY, -1.0, 1.0),
                               (box.minX, box.maxY, 1.0, -1.0), (box.maxX, box.maxY, -1.0, -1.0)] {
            let ox = x + CGFloat(dx) * 1.5, oy = y + CGFloat(dy) * 1.5
            corners.move(to: NSPoint(x: ox + CGFloat(dx) * arm, y: oy))
            corners.line(to: NSPoint(x: ox, y: oy))
            corners.line(to: NSPoint(x: ox, y: oy + CGFloat(dy) * arm))
        }
        NSColor.white.setStroke()
        corners.stroke()
    }

    private func grip(at point: NSPoint) -> Grip? {
        let box = cropOnScreen
        let reach: CGFloat = 14
        let nearLeft = abs(point.x - box.minX) < reach, nearRight = abs(point.x - box.maxX) < reach
        let nearTop = abs(point.y - box.minY) < reach, nearBottom = abs(point.y - box.maxY) < reach
        let insideX = point.x > box.minX - reach && point.x < box.maxX + reach
        let insideY = point.y > box.minY - reach && point.y < box.maxY + reach
        switch (nearLeft, nearRight, nearTop, nearBottom) {
        case (true, _, true, _): return .topLeft
        case (_, true, true, _): return .topRight
        case (true, _, _, true): return .bottomLeft
        case (_, true, _, true): return .bottomRight
        default: break
        }
        if nearLeft && insideY { return .left }
        if nearRight && insideY { return .right }
        if nearTop && insideX { return .top }
        if nearBottom && insideX { return .bottom }
        return box.contains(point) ? .move : nil
    }

    override func resetCursorRects() {
        let box = cropOnScreen
        addCursorRect(box.insetBy(dx: 14, dy: 14), cursor: .openHand)
        addCursorRect(NSRect(x: box.minX - 7, y: box.minY + 14, width: 14, height: max(0, box.height - 28)), cursor: .resizeLeftRight)
        addCursorRect(NSRect(x: box.maxX - 7, y: box.minY + 14, width: 14, height: max(0, box.height - 28)), cursor: .resizeLeftRight)
        addCursorRect(NSRect(x: box.minX + 14, y: box.minY - 7, width: max(0, box.width - 28), height: 14), cursor: .resizeUpDown)
        addCursorRect(NSRect(x: box.minX + 14, y: box.maxY - 7, width: max(0, box.width - 28), height: 14), cursor: .resizeUpDown)
        for corner in [NSPoint(x: box.minX, y: box.minY), NSPoint(x: box.maxX, y: box.minY),
                       NSPoint(x: box.minX, y: box.maxY), NSPoint(x: box.maxX, y: box.maxY)] {
            addCursorRect(NSRect(x: corner.x - 14, y: corner.y - 14, width: 28, height: 28), cursor: .crosshair)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        grip = grip(at: point)
        startCrop = crop
        startPoint = point
        if grip == .move { NSCursor.closedHand.push() }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let grip else { return }
        let point = convert(event.locationInWindow, from: nil)
        let picture = imageRect
        guard picture.width > 0, picture.height > 0 else { return }
        let dx = (point.x - startPoint.x) / picture.width
        let dy = (point.y - startPoint.y) / picture.height
        let minSize: CGFloat = 0.1
        var r = startCrop
        switch grip {
        case .move:
            r.origin.x = min(max(0, startCrop.minX + dx), 1 - startCrop.width)
            r.origin.y = min(max(0, startCrop.minY + dy), 1 - startCrop.height)
            crop = r
            return
        case .left, .topLeft, .bottomLeft:
            let x = min(max(0, startCrop.minX + dx), startCrop.maxX - minSize)
            r.size.width = startCrop.maxX - x
            r.origin.x = x
        case .right, .topRight, .bottomRight:
            r.size.width = min(max(minSize, startCrop.width + dx), 1 - startCrop.minX)
        default: break
        }
        switch grip {
        case .top, .topLeft, .topRight:
            let y = min(max(0, startCrop.minY + dy), startCrop.maxY - minSize)
            r.size.height = startCrop.maxY - y
            r.origin.y = y
        case .bottom, .bottomLeft, .bottomRight:
            r.size.height = min(max(minSize, startCrop.height + dy), 1 - startCrop.minY)
        default: break
        }
        crop = constrained(r, anchor: grip)
    }

    override func mouseUp(with event: NSEvent) {
        if grip == .move { NSCursor.pop() }
        grip = nil
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    /// Держит пропорции: высоту подгоняет под ширину (а для верхних и нижних краёв — наоборот).
    private func constrained(_ rect: CGRect, anchor: Grip) -> CGRect {
        guard let aspect, let size = image?.size, size.width > 0, size.height > 0 else { return rect }
        // Пропорция в долях: (w·W)/(h·H) = aspect → h = w·W/(H·aspect).
        let ratio = size.width / (size.height * aspect)
        var r = rect
        if anchor == .top || anchor == .bottom {
            r.size.width = r.height / ratio
        } else {
            r.size.height = r.width * ratio
        }
        if anchor == .topLeft || anchor == .topRight || anchor == .top { r.origin.y = rect.maxY - r.height }
        if anchor == .topLeft || anchor == .bottomLeft || anchor == .left { r.origin.x = rect.maxX - r.width }
        // Не выходим за картинку: уменьшаем обе стороны вместе.
        let fit = min(1, (1 - max(0, r.minX)) / max(r.width, 0.001), (1 - max(0, r.minY)) / max(r.height, 0.001),
                      r.maxX / max(r.width, 0.001), r.maxY / max(r.height, 0.001))
        if fit < 1 {
            let w = r.width * fit, h = r.height * fit
            r = CGRect(x: r.minX < 0 ? 0 : (r.maxX > 1 ? 1 - w : r.minX), y: r.minY < 0 ? 0 : (r.maxY > 1 ? 1 - h : r.minY),
                       width: w, height: h)
        }
        return r.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    /// Новая пропорция — самая большая рамка такой формы по центру текущей.
    private func applyAspect() {
        guard let aspect, let size = image?.size, size.width > 0, size.height > 0 else { needsDisplay = true; return }
        let ratio = size.width / (size.height * aspect)
        var w = crop.width, h = w * ratio
        if h > crop.height { h = crop.height; w = h / ratio }
        if h > 1 { h = 1; w = h / ratio }
        if w > 1 { w = 1; h = w * ratio }
        crop = CGRect(x: min(max(0, crop.midX - w / 2), 1 - w), y: min(max(0, crop.midY - h / 2), 1 - h), width: w, height: h)
    }
}

// MARK: - Окно редактирования

/// «Редактировать образ»: название, обрезка с пропорциями, лицо, вырезать фон заново, сбросить.
final class AvatarEditorWindow: NSWindowController, NSWindowDelegate {

    private static var current: AvatarEditorWindow?

    /// Открыть редактор своего образа. completion — после сохранения.
    static func show(_ outfit: CustomOutfit, completion: @escaping () -> Void = {}) {
        current?.close()
        let controller = AvatarEditorWindow(outfit: outfit, completion: completion)
        current = controller
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Редактировать выбранный образ; встроенные не редактируются.
    static func showSelected() {
        guard let outfit = CustomOutfit.find(PetAccessory.shared.selectedKey) else {
            Monitor.shared.toast("Встроенные образы не меняются. Добавьте свой кнопкой «Новый образ…»")
            return
        }
        show(outfit)
    }

    private var outfit: CustomOutfit
    private let completion: () -> Void
    private let canvas = CropCanvas()
    private var sliders: [NSSlider] = []
    private let sample = LivingAvatarView()
    private let controls: [(String, WritableKeyPath<AvatarDetail, Double?>, Double, Double, Double)] = [
        ("Мимика", \.expression, 0, 2, 1), ("Речь", \.speech, 0, 2, 1),
        ("Наклон", \.rotation, -20, 20, 0), ("Яркость", \.brightness, -0.3, 0.3, 0),
        ("Контраст", \.contrast, 0.5, 1.5, 1), ("Мягкость края", \.feather, 0, 3, 0)]

    private func adjusted() -> CustomOutfit {
        var item = CustomOutfit.find(outfit.key) ?? outfit
        var detail = item.detail ?? AvatarDetail()
        for (i, slider) in sliders.enumerated() {
            let field = controls[i]
            detail[keyPath: field.1] = slider.doubleValue == field.4 ? nil : slider.doubleValue
        }
        item.detail = detail
        return item
    }

    @objc private func previewFace(_ sender: NSButton) {
        let item = adjusted()
        guard let image = NSImage(contentsOf: item.displayURL) else { return }
        sample.setOutfit(item.key, image: image, preview: item)
        if sender.tag == 0 { sample.blink(); return }
        for (i, amount) in [0.2,0.55,0.95,0.3,0].enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now()+0.16*Double(i)) { [weak self] in self?.sample.setMouth(amount) }
        }
    }
    private let nameField = NSTextField()
    private let sizeLabel = makeLabel("", font: Theme.digits(11.5, .medium), color: Theme.textMuted)
    private let aspects = NSSegmentedControl()
    private var saveButton: NSButton?
    private static let aspectValues: [(String, CGFloat?)] = [
        ("Свободно", nil), ("Во весь рост", 1.0 / 2.0), ("Портрет", 3.0 / 4.0), ("Квадрат", 1),
    ]

    init(outfit: CustomOutfit, completion: @escaping () -> Void) {
        self.outfit = outfit
        self.completion = completion
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 780),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Редактировать образ"
        window.minSize = NSSize(width: 520, height: 600)
        // Как сама Нора: тёмное окно, на нём её кнопки и текст читаются.
        window.appearance = NSAppearance(named: Theme.isLight ? .aqua : .darkAqua)
        window.backgroundColor = Theme.isLight ? NSColor(calibratedWhite: 0.96, alpha: 1) : NSColor(calibratedWhite: 0.11, alpha: 1)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        window.center()
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    private func build() {
        guard let window else { return }
        let column = NSStackView.vertical(spacing: 14, alignment: .leading)
        column.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
        column.translatesAutoresizingMaskIntoConstraints = false
        window.contentView = column

        // Название образа.
        let nameRow = NSStackView.horizontal(spacing: 10)
        nameRow.alignment = .centerY
        nameRow.addArrangedSubview(makeLabel("Название", font: Theme.text(13, .medium), color: Theme.textDim))
        nameField.stringValue = outfit.title
        nameField.font = Theme.text(14)
        nameField.translatesAutoresizingMaskIntoConstraints = false
        nameField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        nameRow.addArrangedSubview(nameField)
        column.addArrangedSubview(nameRow)
        nameRow.widthAnchor.constraint(equalTo: column.widthAnchor, constant: -40).isActive = true

        // Рамка обрезки.
        canvas.translatesAutoresizingMaskIntoConstraints = false
        canvas.image = outfit.editorImage
        if let crop = outfit.crop { canvas.crop = crop }
        canvas.onChange = { [weak self] in self?.updateSize() }
        column.addArrangedSubview(canvas)
        canvas.widthAnchor.constraint(equalTo: column.widthAnchor, constant: -40).isActive = true
        canvas.setContentHuggingPriority(.defaultLow, for: .vertical)
        canvas.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        canvas.heightAnchor.constraint(greaterThanOrEqualToConstant: 320).isActive = true

        // Пропорции и размер.
        aspects.segmentStyle = .rounded
        aspects.trackingMode = .selectOne
        aspects.segmentCount = Self.aspectValues.count
        for (index, value) in Self.aspectValues.enumerated() { aspects.setLabel(value.0, forSegment: index) }
        aspects.selectedSegment = 0
        aspects.target = self
        aspects.action = #selector(aspectChanged)
        let aspectRow = NSStackView.horizontal(spacing: 10)
        aspectRow.alignment = .centerY
        aspectRow.addArrangedSubview(aspects)
        aspectRow.addArrangedSubview(NSView())
        aspectRow.addArrangedSubview(sizeLabel)
        column.addArrangedSubview(aspectRow)
        aspectRow.widthAnchor.constraint(equalTo: column.widthAnchor, constant: -40).isActive = true

        let hint = makeLabel(!outfit.canCrop
            ? "«Живой человек» собирается из видео в папке «Нора — видео» — у него меняется только название."
            : outfit.isVideo
                ? "Тяните уголки и края рамки, чтобы обрезать все кадры видео одинаково. Исходник сохраняется."
                : "Тяните уголки и края рамки, внутри рамку можно двигать. Исходное фото сохраняется, и «Сбросить» вернёт его.",
            font: Theme.text(12), color: Theme.textMuted)
        hint.lineBreakMode = .byWordWrapping
        hint.maximumNumberOfLines = 0
        hint.cell?.wraps = true
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if !outfit.canCrop {
            canvas.isHidden = true
            aspectRow.isHidden = true
        }
        column.addArrangedSubview(hint)
        hint.widthAnchor.constraint(equalTo: column.widthAnchor, constant: -40).isActive = true

        if !outfit.isVideo && outfit.canCrop {
            let panel = NSStackView.horizontal(spacing: 10)
            sample.widthAnchor.constraint(equalToConstant: 94).isActive = true
            sample.heightAnchor.constraint(equalToConstant: 116).isActive = true
            panel.addArrangedSubview(sample)
            let fields = NSStackView.vertical(spacing: 4, alignment: .leading)
            for i in stride(from: 0, to: controls.count, by: 2) {
                let row = NSStackView.horizontal(spacing: 6)
                for (title,key,low,high,initial) in controls[i...i+1] {
                    let slider = NSSlider(value: outfit.detail?[keyPath: key] ?? initial, minValue: low, maxValue: high, target: nil, action: nil)
                    slider.setAccessibilityLabel(title)
                    slider.widthAnchor.constraint(equalToConstant: 92).isActive = true
                    sliders.append(slider)
                    row.addArrangedSubview(NSTextField(labelWithString: title))
                    row.addArrangedSubview(slider)
                }
                fields.addArrangedSubview(row)
            }
            let actions = NSStackView.horizontal(spacing: 6)
            for (i,title) in ["Моргнуть","Заговорить"].enumerated() {
                let button = NSButton(title: title, target: self, action: #selector(previewFace(_:)))
                button.tag = i
                actions.addArrangedSubview(button)
            }
            fields.addArrangedSubview(actions)
            panel.addArrangedSubview(fields)
            column.addArrangedSubview(panel)
            if let image = NSImage(contentsOf: outfit.displayURL) { sample.setOutfit(outfit.key, image: image, preview: outfit) }
        }
        // Действия.
        let buttons = NSStackView.horizontal(spacing: 8)
        if !outfit.isVideo && outfit.canCrop {
            buttons.addArrangedSubview(makePillButton("Лицо…", symbol: "face.smiling", height: 30,
                                                      target: self, action: #selector(editFace)))
            buttons.addArrangedSubview(makePillButton("Вырезать фон заново", symbol: "wand.and.stars", height: 30,
                                                      target: self, action: #selector(recut)))
        }
        if outfit.canCrop {
            buttons.addArrangedSubview(makePillButton("Сбросить", symbol: "arrow.counterclockwise", height: 30,
                                                      target: self, action: #selector(resetCrop)))
        }
        buttons.addArrangedSubview(NSView())
        buttons.addArrangedSubview(makePillButton("Отмена", height: 30, target: self, action: #selector(cancel)))
        let save = makePillButton("Сохранить", symbol: "checkmark", style: .accent, height: 30,
                                  target: self, action: #selector(save))
        save.keyEquivalent = "\r"
        saveButton = save
        buttons.addArrangedSubview(save)
        column.addArrangedSubview(buttons)
        buttons.widthAnchor.constraint(equalTo: column.widthAnchor, constant: -40).isActive = true
        window.initialFirstResponder = nameField
        updateSize()
    }

    private func updateSize() {
        guard let size = canvas.image?.size else { sizeLabel.stringValue = ""; return }
        // Размер в пикселях картинки.
        var rect = NSRect(origin: .zero, size: size)
        let pixels = canvas.image?.cgImage(forProposedRect: &rect, context: nil, hints: nil).map {
            CGSize(width: CGFloat($0.width), height: CGFloat($0.height))
        } ?? size
        sizeLabel.stringValue = "\(Int(canvas.crop.width * pixels.width)) × \(Int(canvas.crop.height * pixels.height))"
    }

    @objc private func aspectChanged() {
        canvas.aspect = Self.aspectValues[max(0, aspects.selectedSegment)].1
    }

    @objc private func resetCrop() {
        for (i,s) in sliders.enumerated() { s.doubleValue = controls[i].4 }
        aspects.selectedSegment = 0
        canvas.aspect = nil
        canvas.crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    }

    @objc private func editFace() {
        let current = CustomOutfit.find(outfit.key) ?? outfit
        FaceSetupWindow.show(current) { PetWindowController.reloadOutfit() }
    }

    /// Вырезать фигуру из исходного фото ещё раз (например, если в первый раз что-то срезало).
    @objc private func recut() {
        Monitor.shared.toast("Вырезаю фигуру заново…")
        let key = outfit.key
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard var base = CustomOutfit.find(key) else { return }
            // Резать — из нетронутого оригинала.
            let source = base.originalsFolder.appendingPathComponent("source")
            if FileManager.default.fileExists(atPath: source.path) {
                try? FileManager.default.removeItem(at: base.url)
                try? FileManager.default.copyItem(at: source, to: base.url)
                try? FileManager.default.removeItem(at: base.originalsFolder)
                base.crop = nil
                CustomOutfit.update(base)
            }
            let result = CustomOutfit.prepareCutout(base)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if let result { self.outfit = result }
                self.canvas.image = self.outfit.editorImage
                self.canvas.crop = CGRect(x: 0, y: 0, width: 1, height: 1)
                PetWindowController.reloadOutfit()
                Monitor.shared.toast(result == nil ? "Не получилось вырезать фигуру" : "Фигура вырезана заново")
            }
        }
    }

    @objc private func cancel() { close() }

    @objc private func save() {
        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let crop = canvas.crop
        let before = outfit.crop ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        let cropChanged = outfit.canCrop && (abs(crop.minX - before.minX) > 0.002 || abs(crop.minY - before.minY) > 0.002
            || abs(crop.width - before.width) > 0.002 || abs(crop.height - before.height) > 0.002)
        let settings = sliders.isEmpty ? nil : adjusted().detail
        saveButton?.isEnabled = false
        let key = outfit.key
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var problem: String?
            if cropChanged, let current = CustomOutfit.find(key) {
                do { _ = try CustomOutfit.applyCrop(current, crop: crop) } catch { problem = error.localizedDescription }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if problem == nil, var latest = CustomOutfit.find(key) {
                    if var settings {
                        settings.contours = latest.detail?.contours
                        latest.detail = settings
                    }
                    if !name.isEmpty { latest.title = String(name.prefix(32)) }
                    CustomOutfit.update(latest)
                }
                PetWindowController.reloadOutfit()
                Monitor.shared.toast(problem.map { "Не получилось: \($0)" } ?? "Образ сохранён")
                self.saveButton?.isEnabled = true
                if problem == nil {
                    self.completion()
                    self.close()
                }
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        if Self.current === self { Self.current = nil }
    }
}

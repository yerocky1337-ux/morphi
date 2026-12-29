import AppKit
import CoreImage
import ImageIO
import Vision

// MARK: - Свои образы

/// Образ, добавленный человеком: картинка (например, девушка в полный рост)
/// и три точки лица — глаза и рот, чтобы она моргала и говорила.
struct CustomOutfit: Codable {
    var key: String
    var title: String
    /// Имя файла в папке своих образов.
    var file: String
    /// Вырезанная фигура (PNG без фона) — имя файла рядом с оригиналом.
    var cutout: String?
    /// Где на картинке фигура (доли, сверху вниз) — окно Норы обрезается по ней.
    var subjectBox: CGRect?
    /// Размер глаза и ширина рта, найденные по фото (доли картинки). Без них — по расстоянию между глазами.
    var eyeSize: CGSize?
    var mouthSize: CGFloat?
    /// Лицо на фото уже искали — второй раз не ищем.
    var faceChecked: Bool?
    /// Образ из видео: сколько кадров, с какой частотой и где рот на каждом кадре.
    var frameCount: Int?
    /// Готовые кадры JSON-сцены или видеолупа проигрываются по порядку, без распознавания лица.
    var generatedSceneFrames: Bool?
    var preferredReferenceIndex: Int?
    var fps: Double?
    var detail: AvatarDetail?
    var mouthTrack: [CGPoint]?
    /// Живой покой: столько подряд идущих кадров спокойного куска видео (папка idle) — играют по кругу.
    var idleCount: Int?
    var isVideo: Bool { frameCount != nil }
    /// Обрезка в долях исходника, сверху вниз (редактор образа). Исходник лежит в originals/<ключ>.
    var crop: CGRect?
    var leftEye: CGPoint?
    var rightEye: CGPoint?
    var mouth: CGPoint?

    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Nora/outfits", isDirectory: true)
    }

    var url: URL { Self.folder.appendingPathComponent(file) }
    /// Что показывать: вырезанную фигуру, а пока её нет — оригинал.
    var displayURL: URL {
        if let cutout {
            let url = Self.folder.appendingPathComponent(cutout)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return url
    }

    /// Разметка лица по трём точкам (доли картинки, сверху вниз).
    func face(imageSize: CGSize) -> PetFace {
        let full = subjectBox ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        // Видео: моргает человек на видео сам, рисуем только рот — он следует за лицом по кадрам.
        if isVideo {
            return PetFace(crop: full, eyes: [], mouth: mouth ?? .zero, mouthWidth: mouthSize ?? 0, detail: detail)
        }
        guard let left = leftEye, let right = rightEye, let mouth else {
            return PetFace(crop: full, eyes: [], mouth: .zero, mouthWidth: 0, detail: detail)
        }
        // Размеры глаз и рта — от расстояния между глазами, в пикселях картинки.
        let dx = (right.x - left.x) * imageSize.width, dy = (right.y - left.y) * imageSize.height
        let distance = max(1, (dx * dx + dy * dy).squareRoot())
        // Размеры с фото точнее, чем «рисованные» доли от расстояния между глазами.
        let size = eyeSize ?? CGSize(width: distance * 0.42 / imageSize.width, height: distance * 0.32 / imageSize.height)
        let tilt = atan2(dy, dx)
        return PetFace(crop: full,
                       eyes: [PetFace.Eye(center: left, size: size, tilt: tilt),
                              PetFace.Eye(center: right, size: size, tilt: tilt)],
                       mouth: mouth, mouthWidth: mouthSize ?? distance * 0.45 / imageSize.width, detail: detail)
    }

    // MARK: Хранилище

    private static let storeKey = "nora_custom_outfits"
    private static let storeLock = NSLock()

    private static func withStore<T>(_ body: () -> T) -> T {
        storeLock.lock()
        defer { storeLock.unlock() }
        return body()
    }

    private static var stored: [CustomOutfit] {
        get {
            guard let data = UserDefaults.standard.data(forKey: storeKey),
                  let list = try? JSONDecoder().decode([CustomOutfit].self, from: data) else { return [] }
            return list
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(data, forKey: storeKey) }
        }
    }

    static var all: [CustomOutfit] { withStore { stored } }

    static func find(_ key: String) -> CustomOutfit? { all.first { $0.key == key } }

    static func update(_ outfit: CustomOutfit) {
        withStore {
            var list = stored
            if let index = list.firstIndex(where: { $0.key == outfit.key }) { list[index] = outfit } else { list.append(outfit) }
            stored = list
        }
    }

    static func remove(_ key: String) {
        let removed = withStore {
            var list = stored
            guard let index = list.firstIndex(where: { $0.key == key }) else { return Optional<CustomOutfit>.none }
            let outfit = list.remove(at: index)
            stored = list
            return outfit
        }
        if key == PersonProfile.outfitKey {
            PersonProfile.forgetMedia()
        } else if let outfit = removed {
            outfit.removeOriginals()
            if outfit.isVideo { try? FileManager.default.removeItem(at: folder.appendingPathComponent(outfit.key)) }
            try? FileManager.default.removeItem(at: outfit.url)
            if let cutout = outfit.cutout { try? FileManager.default.removeItem(at: folder.appendingPathComponent(cutout)) }
        }
    }

    // MARK: Вырезать фигуру

    /// Блокирует — вызывать в фоне. Исходная картинка остаётся, если силуэт не найден.
    static func prepareCutout(_ outfit: CustomOutfit) -> CustomOutfit? {
        let modified = (try? outfit.url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        guard let image = NSImage(contentsOf: outfit.url) else { return nil }
        var rect = NSRect(origin: .zero, size: image.size)
        guard let source = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        let cut = hasTransparency(source) ? source : PetAssets.liftSubject(source) ?? PetAssets.removeBackground(source)
        let box = cut.flatMap(PetAssets.opaqueBox)
        let png = cut.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
        let face = withDetectedFace(outfit, source: source)

        return withStore {
            var list = stored
            guard let index = list.firstIndex(where: { $0.key == outfit.key }), list[index].file == outfit.file,
                  (try? outfit.url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate == modified else { return nil }
            var updated = list[index]
            let name = outfit.key + "-cut.png"
            let written = box != nil && png.map {
                (try? $0.write(to: folder.appendingPathComponent(name), options: .atomic)) != nil
            } == true
            if written {
                updated.cutout = name
                updated.subjectBox = box
            }
            if updated.leftEye == outfit.leftEye && updated.rightEye == outfit.rightEye && updated.mouth == outfit.mouth {
                updated.leftEye = face.leftEye
                updated.rightEye = face.rightEye
                updated.mouth = face.mouth
                updated.eyeSize = face.eyeSize
                updated.mouthSize = face.mouthSize
                if let contours = face.detail?.contours, updated.detail?.contours == outfit.detail?.contours {
                    var detail = updated.detail ?? AvatarDetail()
                    detail.contours = contours
                    updated.detail = detail
                }
            }
            updated.faceChecked = true
            list[index] = updated
            stored = list
            return written ? updated : nil
        }
    }

    /// Уже прозрачное изображение не отправляем на распознавание фона повторно.
    private static func hasTransparency(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .first, .last, .premultipliedFirst, .premultipliedLast: break
        default: return false
        }
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        return pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return stride(from: 3, to: buffer.count, by: 4).contains { buffer[$0] < 250 }
        }
    }

    /// Ищет на фото глаза и рот (системное распознавание лица) и ставит их сама —
    /// точнее, чем три щелчка, и с настоящими размерами.
    static func withDetectedFace(_ outfit: CustomOutfit, source: CGImage) -> CustomOutfit {
        var updated = outfit
        updated.faceChecked = true
        let request = VNDetectFaceLandmarksRequest()
        let handler = VNImageRequestHandler(cgImage: source, options: [:])
        guard (try? handler.perform([request])) != nil,
              let face = request.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }),
              let landmarks = face.landmarks,
              let eyeA = landmarks.leftEye, let eyeB = landmarks.rightEye,
              let lips = landmarks.outerLips else { return updated }
        let size = CGSize(width: source.width, height: source.height)
        /// Точки ориентира → рамка в долях картинки, сверху вниз.
        func box(_ region: VNFaceLandmarkRegion2D) -> CGRect {
            let points = region.pointsInImage(imageSize: size).map { CGPoint(x: $0.x / size.width, y: 1 - $0.y / size.height) }
            let xs = points.map(\.x), ys = points.map(\.y)
            return CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0,
                          width: (xs.max() ?? 0) - (xs.min() ?? 0), height: (ys.max() ?? 0) - (ys.min() ?? 0))
        }
        let eyes = [box(eyeA), box(eyeB)].sorted { $0.midX < $1.midX }
        let first = box(eyeA).midX < box(eyeB).midX
        var detail = outfit.detail ?? AvatarDetail()
        let regions: [String: VNFaceLandmarkRegion2D?] = [
            "eye0": first ? eyeA : eyeB, "eye1": first ? eyeB : eyeA,
            "pupil0": first ? landmarks.leftPupil : landmarks.rightPupil,
            "pupil1": first ? landmarks.rightPupil : landmarks.leftPupil,
            "brow0": first ? landmarks.leftEyebrow : landmarks.rightEyebrow,
            "brow1": first ? landmarks.rightEyebrow : landmarks.leftEyebrow,
            "lips": lips, "inner": landmarks.innerLips, "nose": landmarks.nose, "oval": landmarks.faceContour]
        detail.contours = regions.compactMapValues { region in
            region?.pointsInImage(imageSize: size).map { CGPoint(x: $0.x / size.width, y: 1 - $0.y / size.height) }
        }
        updated.detail = detail
        let mouth = box(lips)
        updated.leftEye = CGPoint(x: eyes[0].midX, y: eyes[0].midY)
        updated.rightEye = CGPoint(x: eyes[1].midX, y: eyes[1].midY)
        updated.mouth = CGPoint(x: mouth.midX, y: mouth.midY)
        // Веко чуть больше глаза: в отрисовке оно растягивается ещё на четверть.
        updated.eyeSize = CGSize(width: max(eyes[0].width, eyes[1].width) * 0.95,
                                 height: max(eyes[0].height, eyes[1].height) * 1.1)
        updated.mouthSize = mouth.width
        return updated
    }

    /// Копирует выбранную картинку к себе и заводит образ.
    static func add(from source: URL) -> CustomOutfit? {
        guard let input = CGImageSourceCreateWithURL(source as CFURL, nil),
              CGImageSourceCreateThumbnailAtIndex(input, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 64,
              ] as CFDictionary) != nil else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let key = "custom-" + UUID().uuidString.prefix(8).lowercased()
        let file = key + "." + (source.pathExtension.isEmpty ? "png" : source.pathExtension.lowercased())
        do { try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(file)) } catch { return nil }
        let title = source.deletingPathExtension().lastPathComponent
        let outfit = CustomOutfit(key: key, title: String(title.prefix(24)), file: file)
        update(outfit)
        return outfit
    }
}

// MARK: - Разметка лица

/// Окно разметки: щёлкнуть по левому глазу, правому глазу и рту.
/// Без разметки Нора тоже живёт — дышит и покачивается, но не моргает и не говорит губами.
final class FaceSetupWindow: NSWindowController, NSWindowDelegate {

    private static var current: FaceSetupWindow?

    static func show(_ outfit: CustomOutfit, completion: @escaping () -> Void) {
        current?.close()
        let controller = FaceSetupWindow(outfit: outfit, completion: completion)
        current = controller
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private var outfit: CustomOutfit
    private let completion: () -> Void
    private let canvas: FaceCanvas
    private let hint = makeLabel("", font: Theme.text(14, .semibold))
    private var done: NSButton?
    private static let steps = ["Щёлкните по её левому глазу (слева на картинке)",
                                "Теперь по правому глазу", "И по середине рта", "Перетащите точки глаз, век и рта, затем сохраните"]

    init(outfit: CustomOutfit, completion: @escaping () -> Void) {
        self.outfit = outfit
        self.completion = completion
        canvas = FaceCanvas(image: NSImage(contentsOf: outfit.displayURL) ?? NSImage())
        if let l = outfit.leftEye, let r = outfit.rightEye, let m = outfit.mouth {
            canvas.points = [l,r,m]
            canvas.detail = outfit.detail
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 720),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Лицо образа «\(outfit.title)»"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        window.center()

        let column = NSStackView.vertical(spacing: 12, alignment: .leading)
        column.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 16, right: 18)
        column.translatesAutoresizingMaskIntoConstraints = false
        window.contentView = column
        column.addArrangedSubview(hint)
        canvas.translatesAutoresizingMaskIntoConstraints = false
        canvas.onChange = { [weak self] in self?.update() }
        column.addArrangedSubview(canvas)
        canvas.widthAnchor.constraint(equalTo: column.widthAnchor, constant: -36).isActive = true
        canvas.setContentHuggingPriority(.defaultLow, for: .vertical)
        let buttons = NSStackView.horizontal(spacing: 8)
        buttons.addArrangedSubview(makePillButton("Заново", symbol: "arrow.counterclockwise", height: 30,
                                                  target: self, action: #selector(reset)))
        buttons.addArrangedSubview(makePillButton("Без лица", height: 30, target: self, action: #selector(skip)))
        buttons.addArrangedSubview(NSView())
        let save = makePillButton("Сохранить", symbol: "checkmark", style: .accent, height: 30,
                                  target: self, action: #selector(saveFace))
        done = save
        buttons.addArrangedSubview(save)
        column.addArrangedSubview(buttons)
        buttons.widthAnchor.constraint(equalTo: column.widthAnchor, constant: -36).isActive = true
        update()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    private func update() {
        hint.stringValue = Self.steps[min(canvas.points.count, 3)]
        done?.isEnabled = canvas.points.count == 3
    }

    @objc private func reset() {
        canvas.detail?.contours = nil
        canvas.points = []
        update()
    }

    @objc private func skip() {
        finish()
    }

    @objc private func saveFace() {
        guard canvas.points.count == 3 else { return }
        outfit.detail?.contours = canvas.detail?.contours
        outfit.leftEye = canvas.points[0]
        outfit.rightEye = canvas.points[1]
        outfit.mouth = canvas.points[2]
        CustomOutfit.update(outfit)
        finish()
    }

    private func finish() {
        completion()
        close()
        Self.current = nil
    }
}

/// Картинка, по которой щёлкают: точки хранятся в долях картинки.
private final class FaceCanvas: NSView {

    var detail: AvatarDetail?
    private var drag: (String, Int)?
    let image: NSImage
    var points: [CGPoint] = [] { didSet { needsDisplay = true; onChange?() } }
    var onChange: (() -> Void)?

    init(image: NSImage) {
        self.image = image
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    override var isFlipped: Bool { true }

    /// Где картинка лежит в виде (вписана целиком).
    private var imageRect: NSRect {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return bounds }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        let width = size.width * scale, height = size.height * scale
        return NSRect(x: (bounds.width - width) / 2, y: (bounds.height - height) / 2, width: width, height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedWhite: 0.5, alpha: 0.15).setFill()
        bounds.fill()
        image.draw(in: imageRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSColor.cyan.setFill()
        for key in ["eye0","eye1"] {
            for p in detail?.points(key) ?? [] {
                NSBezierPath(ovalIn: CGRect(x: imageRect.minX + p.x * imageRect.width - 3,
                    y: imageRect.minY + p.y * imageRect.height - 3, width: 6, height: 6)).fill()
            }
        }
        let colors = [NSColor.systemPink, NSColor.systemPink, NSColor.systemYellow]
        for (index, point) in points.enumerated() {
            let rect = imageRect
            let center = NSPoint(x: rect.minX + point.x * rect.width, y: rect.minY + point.y * rect.height)
            let ring = NSBezierPath(ovalIn: NSRect(x: center.x - 9, y: center.y - 9, width: 18, height: 18))
            ring.lineWidth = 3
            colors[index].setStroke()
            ring.stroke()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let (key,i) = drag else { return }
        let m = convert(event.locationInWindow, from: nil), r = imageRect
        guard r.contains(m) else { return }
        let p = CGPoint(x: (m.x-r.minX)/r.width, y: (m.y-r.minY)/r.height)
        if key.isEmpty {
            let old = points[i]
            for k in (i == 2 ? ["inner","lips"] : ["eye"+String(i),"pupil"+String(i)]) {
                let moved = detail?.points(k).map { CGPoint(x: $0.x+p.x-old.x, y: $0.y+p.y-old.y) }
                detail?.contours?[k] = moved
            }
            points[i] = p
        } else { detail?.contours?[key]?[i] = p }
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        drag = nil
        let mouse = convert(event.locationInWindow, from: nil)
        var nearest: CGFloat = 12
        for key in ["", "eye0", "eye1"] {
            for (i,p) in (key.isEmpty ? points : detail?.points(key) ?? []).enumerated() {
                let d = hypot(mouse.x - imageRect.minX - p.x * imageRect.width, mouse.y - imageRect.minY - p.y * imageRect.height)
                if d < nearest { nearest = d; drag = (key,i) }
            }
        }
        guard drag == nil, points.count < 3 else { return }
        let location = convert(event.locationInWindow, from: nil)
        let rect = imageRect
        guard rect.contains(location) else { return }
        points.append(CGPoint(x: (location.x - rect.minX) / rect.width, y: (location.y - rect.minY) / rect.height))
    }
}

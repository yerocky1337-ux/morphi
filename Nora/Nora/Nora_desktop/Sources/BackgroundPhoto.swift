import AppKit
import ImageIO

// MARK: - Фото на фоне Норы

/// Своя фотография вместо цветного фона окна. Копия хранится у Норы
/// (Application Support/Nora/background.jpg), поверх — затемнение, чтобы текст читался.
enum BackgroundPhoto {

    static let didChange = Notification.Name("NoraBackgroundPhotoChanged")

    static var url: URL {
        let name: String
        switch InterfaceLayout.active {
        case .classic: name = "background.jpg"
        case .modern: name = "background-modern.jpg"
        case .studio: name = "background-studio.jpg"
        case .pistachio: name = "background-pistachio.jpg"
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Nora")
            .appendingPathComponent(name)
    }

    /// Насколько затемнить фото: 0 — как есть, 0.8 — почти чёрное.
    static var dim: CGFloat {
        get { (UserDefaults.standard.object(forKey: InterfaceLayout.active.appearanceKey("nora_bg_photo_dim")) as? Double).map { CGFloat($0) } ?? 0.55 }
        set { UserDefaults.standard.set(Double(newValue), forKey: InterfaceLayout.active.appearanceKey("nora_bg_photo_dim")); changed() }
    }

    private static var cached: NSImage?
    private static var loaded = false

    /// Фото фона; nil — фото не выбрано. Служебные запуски его не показывают.
    static var image: NSImage? {
        if ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("NORA_") }),
           ProcessInfo.processInfo.environment["NORA_BG_PHOTO"] == nil { return nil }
        if !loaded {
            loaded = true
            cached = NSImage(contentsOf: ProcessInfo.processInfo.environment["NORA_BG_PHOTO"].map(URL.init(fileURLWithPath:)) ?? url)
        }
        return cached
    }

    /// Поставить фото: уменьшаем до 2560 точек и сохраняем копию — исходник можно удалить.
    @discardableResult
    static func set(from source: URL) -> Bool {
        guard let image = CGImageSourceCreateWithURL(source as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(image, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2560,
              ] as CFDictionary),
              let jpeg = NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [.compressionFactor: 0.88])
        else { return false }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? jpeg.write(to: url, options: .atomic)) != nil else { return false }
        cached = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        loaded = true
        changed()
        return true
    }

    static func clear() {
        try? FileManager.default.removeItem(at: url)
        cached = nil
        loaded = true
        changed()
    }

    private static func changed() {
        Monitor.shared.onBackgroundPainted?()
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    /// Нарисовать фото «заполнить» (без искажений, лишнее обрезается) и затемнение поверх.
    static func draw(in bounds: NSRect) -> Bool {
        guard let image else { return false }
        let size = image.size
        guard size.width > 0, size.height > 0 else { return false }
        let scale = max(bounds.width / size.width, bounds.height / size.height)
        let w = size.width * scale, h = size.height * scale
        image.draw(in: NSRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h),
                   from: .zero, operation: .copy, fraction: 1)
        NSColor(calibratedWhite: 0, alpha: dim).setFill()
        bounds.fill(using: .sourceOver)
        return true
    }
}

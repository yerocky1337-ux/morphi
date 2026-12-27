import AppKit

/// Отдельный цвет каждой встроенной модели. Пустое значение сохраняет материал из GLB.
enum PetBodyColor {
    private static let keyPrefix = "nora_pet_body_color_"

    static func hex(for key: String) -> String? {
        guard Pet3D.is3D(key),
              let stored = UserDefaults.standard.string(forKey: keyPrefix + key),
              stored.utf8.count == 6, let value = UInt32(stored, radix: 16) else { return nil }
        return String(format: "#%06X", value)
    }

    static func color(for key: String) -> NSColor? {
        guard let hex = hex(for: key), let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                       green: CGFloat((value >> 8) & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    @discardableResult
    static func set(_ color: NSColor?, for key: String) -> Bool {
        guard Pet3D.is3D(key) else { return false }
        let stored: String?
        if let color {
            guard let rgb = color.usingColorSpace(.sRGB) else { return false }
            let components = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent]
            guard components.allSatisfy(\.isFinite) else { return false }
            let bytes = components.map { Int((min(max($0, 0), 1) * 255).rounded()) }
            stored = String(format: "%02X%02X%02X", bytes[0], bytes[1], bytes[2])
        } else {
            stored = nil
        }
        let setting = keyPrefix + key
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: setting) != stored else { return true }
        defaults.set(stored, forKey: setting)
        NotificationCenter.default.post(name: .noraPetBodyColorChanged, object: key)
        return true
    }
}

extension Notification.Name {
    static let noraPetBodyColorChanged = Notification.Name("noraPetBodyColorChanged")
}

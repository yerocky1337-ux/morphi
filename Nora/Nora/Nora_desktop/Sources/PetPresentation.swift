import Foundation
import CoreGraphics

enum PetDisplayMode: Int, CaseIterable {
    case desktopAndNora, allApps, selectedApps

    var title: String {
        switch self {
        case .desktopAndNora: return "Рабочий стол и Нора"
        case .allApps: return "Поверх всех приложений"
        case .selectedApps: return "Рабочий стол, Нора и выбранные приложения"
        }
    }

    static var current: Self {
        get { Self(rawValue: UserDefaults.standard.integer(forKey: "nora_pet_display_mode")) ?? .desktopAndNora }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "nora_pet_display_mode") }
    }

    static var applications: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "nora_pet_visible_apps") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "nora_pet_visible_apps") }
    }

    func allows(isNora: Bool, bundleID: String?, selected: @autoclosure () -> [String: String],
                isFinderDesktop: @autoclosure () -> Bool) -> Bool {
        if self == .allApps || isNora { return true }
        guard let id = bundleID, !id.isEmpty else { return false }
        if self == .selectedApps, selected()[id] != nil { return true }
        return id == "com.apple.finder" && isFinderDesktop()
    }
}

/// Сон дисплея и блокировка сеанса приходят независимо и в разном порядке.
struct PetVisibility {
    var displayAsleep = false
    var sessionLocked = false
    var screenOff: Bool { displayAsleep || sessionLocked }

    func allowsWindow(enabled: Bool, focused: Bool, miniChat: Bool,
                      frontAllowed: @autoclosure () -> Bool) -> Bool {
        enabled && !focused && !miniChat && !screenOff && frontAllowed()
    }
}

enum PetScale {
    /// Размер изображения не ограничивает область захвата миниатюры.
    static let range = 0.05...1.20
    static let presets = [5, 8, 10, 15, 20, 30, 35, 40, 50, 60, 80, 100, 120]
    static let minimumPercent = Int((range.lowerBound * 100).rounded())
    static let maximumPercent = Int((range.upperBound * 100).rounded())
    static let defaultValue = 0.35

    static func grabRect(in rect: CGRect) -> CGRect {
        rect.insetBy(dx: -max(0, 44 - rect.width) / 2, dy: -max(0, 44 - rect.height) / 2)
    }

    static let key = "nora_pet_scale"

    static func clamped(_ value: Double) -> Double {
        value.isFinite ? min(range.upperBound, max(range.lowerBound, value)) : defaultValue
    }

    static func read(from defaults: UserDefaults = .standard) -> Double {
        if let value = defaults.object(forKey: key) as? Double, value.isFinite {
            return clamped(value)
        }
        // Переводим только старые ступени. Явно выбранный процент не меняем.
        let old = defaults.object(forKey: "nora_pet_size") as? Int ?? 2
        let index = defaults.object(forKey: "nora_pet_size_v2") as? Int ?? (old <= 1 ? 0 : (old == 2 ? 1 : 2))
        return [0.30, defaultValue, 0.45][min(2, max(0, index))]
    }

    static func cardSize(scale: Double, model3D: Bool, room: Bool, aspect: CGFloat) -> CGSize {
        let factor = CGFloat(clamped(scale))
        let height = 400 * factor
        if model3D { return CGSize(width: height * 0.82, height: height) }
        if room { return CGSize(width: 250 * factor, height: 330 * factor) }
        let width = min(max(height * aspect, min(150, height * 0.75)), 460 * factor)
        return CGSize(width: width, height: height)
    }
}

/// Координаты AppKit и сцены растут вверх. Скорость выражена в единицах сцены/с.
struct PetDragSample {
    private var last: (point: CGPoint, time: TimeInterval)?
    mutating func begin(at point: CGPoint, time: TimeInterval) {
        last = (point, time)
    }
    mutating func sample(at point: CGPoint, time: TimeInterval, height: CGFloat) -> CGPoint? {
        guard let last, height > 0 else { return nil }
        let dt = time - last.time
        guard dt >= 1.0 / 60.0 else { return nil }
        self.last = (point, time)
        guard dt < 0.2 else { return nil }
        let scale = 2.2 / (max(44, height) * dt)
        let x = (point.x - last.point.x) * scale, y = (point.y - last.point.y) * scale
        let ratio = min(1, 6 / max(0.001, hypot(x, y)))
        return CGPoint(x: x * ratio, y: y * ratio)
    }
}

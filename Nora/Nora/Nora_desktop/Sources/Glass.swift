import AppKit

/// Стекло в духе Liquid Glass.
///
/// На macOS 26 и новее берём системный `NSGlassEffectView` — тот самый
/// материал с преломлением и бликами. На старых системах (и когда человек
/// включил «Уменьшить прозрачность») рисуем системный материал
/// `NSVisualEffectView`: он даёт ту же идею «стекла поверх фона», но без
/// новых эффектов, и приложение остаётся работоспособным на macOS 12.
enum Glass {

    /// Ступени плотности стекла. Сама настройка — ползунок `density`, ступени выводятся из него.
    enum Level: String, CaseIterable {
        case clear, regular, dense, off
        var title: String {
            switch self {
            case .clear: return "Прозрачное"
            case .regular: return "Обычное"
            case .dense: return "Плотное"
            case .off: return "Без стекла"
            }
        }
        var density: Double {
            switch self {
            case .clear: return 0.1
            case .regular: return 0.4
            case .dense: return 0.8
            case .off: return 1
            }
        }
    }

    /// Плотность стекла с ползунка «Настройки → Оформление → Liquid Glass»:
    /// 0 — самое прозрачное, 1 — без стекла (обычные матовые панели).
    static var density: Double {
        get {
            if let forced = ProcessInfo.processInfo.environment["NORA_GLASS"].flatMap(Level.init) {
                return forced.density
            }
            let defaults = UserDefaults.standard
            if let value = defaults.object(forKey: InterfaceLayout.active.appearanceKey("nora_glass_density")) as? Double { return min(1, max(0, value)) }
            // Раньше были четыре кнопки — берём выбранную.
            return defaults.string(forKey: InterfaceLayout.active.appearanceKey("nora_glass_level")).flatMap(Level.init)?.density ?? Level.regular.density
        }
        set {
            UserDefaults.standard.set(min(1, max(0, newValue)), forKey: InterfaceLayout.active.appearanceKey("nora_glass_density"))
            // Стекло перекрашивается на лету — окна не пересобираются.
            NotificationCenter.default.post(name: .noraGlassChanged, object: nil)
        }
    }

    /// Насколько видно само стекло: слева его почти нет — фон и фото просвечивают,
    /// к середине оно уже полное. Раньше левый край включал системное «прозрачное» стекло,
    /// а на тёмном фото оно выглядит молочным — казалось, что ползунок работает наоборот.
    static var glassOpacity: CGFloat { CGFloat(0.3 + 0.7 * min(1, density / 0.5)) }

    /// Заливка карточки поверх стекла: чем правее ползунок, тем плотнее.
    static func cardFill(_ fill: NSColor) -> NSColor {
        fill.withAlphaComponent(min(fill.alphaComponent, 0.18) * CGFloat(min(1.6, 0.3 + density * 1.6)))
    }

    static var level: Level {
        switch density {
        case ..<0.25: return .clear
        case ..<0.6: return .regular
        case ..<0.97: return .dense
        default: return .off
        }
    }

    /// Доступен ли настоящий Liquid Glass.
    static var isAvailable: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    /// Человек попросил меньше прозрачности — стекло не рисуем.
    /// `NORA_SOLID_GLASS=1` принудительно включает непрозрачную подложку: служебный режим
    /// для проверки раскладки и для машин, где эффект ведёт себя странно.
    static var prefersSolid: Bool {
        if ProcessInfo.processInfo.environment["NORA_SOLID_GLASS"] != nil { return true }
        let workspace = NSWorkspace.shared
        return DesignSystem.GlassMaterial.needsOpaque(disabled: level == .off,
                                                      reduceTransparency: workspace.accessibilityDisplayShouldReduceTransparency,
                                                      increaseContrast: workspace.accessibilityDisplayShouldIncreaseContrast)
    }

    /// Цвет контура стекла: тонкая светлая кромка на тёмном, тёмная на светлом.
    static var edge: NSColor {
        Theme.isLight ? NSColor(calibratedWhite: 0, alpha: 0.10)
                      : NSColor(calibratedWhite: 1, alpha: 0.14)
    }

    /// Кромка под курсором — стекло заметно «откликается».
    static var hoverEdge: NSColor {
        Theme.isLight ? NSColor(calibratedWhite: 0, alpha: 0.22)
                      : NSColor(calibratedWhite: 1, alpha: 0.26)
    }

    /// Лёгкая подкраска стекла: без неё панель сливается с фоном.
    static var tint: NSColor? {
        // Чем правее ползунок, тем гуще стекло подкрашено цветом фона Норы.
        guard density > 0.3, level != .off else { return nil }
        return (Theme.customBackground ?? Theme.auroraBottom).withAlphaComponent(CGFloat(density - 0.3))
    }
}

extension Notification.Name {
    /// Сдвинули ползунок Liquid Glass.
    static let noraGlassChanged = Notification.Name("noraGlassChanged")
}

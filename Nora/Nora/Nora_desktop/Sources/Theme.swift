import AppKit

/// Настройки оформления и совместимые имена общих токенов.
enum Theme {

    // MARK: - Режим темы

    enum Mode: String, CaseIterable {
        case dark, light, system

        var title: String {
            switch self {
            case .dark:   return "Тёмная"
            case .light:  return "Светлая"
            case .system: return "Как в системе"
            }
        }
    }

    /// Текущая тема. Цвета читаются при создании видов, поэтому после
    /// переключения окно собирается заново — см. `onThemeChanged` в Monitor.
    static var mode: Mode = {
        let saved = UserDefaults.standard.string(forKey: InterfaceLayout.active.appearanceKey("nora_theme"))
        return saved.flatMap(Mode.init(rawValue:)) ?? (InterfaceLayout.active == .pistachio ? .system : (InterfaceLayout.active.usesWorkspace ? .dark : .system))
    }()

    static func setMode(_ new: Mode) {
        mode = new
        UserDefaults.standard.set(new.rawValue, forKey: InterfaceLayout.active.appearanceKey("nora_theme"))
        applyAppearance()
    }

    /// Системное оформление приложения: в режиме «как в системе» решение
    /// остаётся за macOS, и приложение следует за ней.
    static func applyAppearance() {
        // Свой фон задаёт и вид системных кнопок и полей: под тёмный фон — тёмный, под светлый — светлый.
        if let light = customBackgroundIsLight {
            NSApp.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            return
        }
        switch mode {
        case .dark:   NSApp.appearance = NSAppearance(named: .darkAqua)
        case .light:  NSApp.appearance = NSAppearance(named: .aqua)
        case .system: NSApp.appearance = nil
        }
    }

    static var isLight: Bool {
        // Свой фон — текст по его яркости: иначе в светлой теме на тёмном фоне не видно букв (и наоборот).
        if let light = customBackgroundIsLight { return light }
        switch mode {
        case .dark:  return false
        case .light: return true
        case .system:
            let match = NSApp?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
            return match == .aqua
        }
    }

    // MARK: - Свой фон и цвет текста

    /// Светлый ли свой фон (зона «Фон» или свой цвет фона); nil — своего фона нет.
    /// Цвета спрашивают это тысячи раз, поэтому ответ хранится и считается заново при смене настроек.
    private static var lightnessReady = false
    private static var lightnessValue: Bool?
    private static var lightnessObserver: NSObjectProtocol?

    static var customBackgroundIsLight: Bool? {
        if lightnessObserver == nil {
            lightnessObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                                                       object: nil, queue: nil) { _ in
                lightnessReady = false
            }
        }
        if lightnessReady { return lightnessValue }
        let color = customBackground ?? (background == .custom ? customColor : nil)
        // 0,179 — граница, где чёрный и белый текст читаются одинаково (по контрасту WCAG).
        lightnessValue = color.map { luminance($0) > 0.179 }
        lightnessReady = true
        return lightnessValue
    }

    /// Относительная яркость цвета (как в WCAG): 0 — чёрный, 1 — белый.
    static func luminance(_ color: NSColor) -> CGFloat {
        guard let c = color.usingColorSpace(.sRGB) else { return 0 }
        func channel(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * channel(c.redComponent) + 0.7152 * channel(c.greenComponent) + 0.0722 * channel(c.blueComponent)
    }

    /// Подложка выделения: на обычном фоне — синеватая, как в macOS; на своём цветном фоне — нейтральная,
    /// потому что полупрозрачный синий на красном или розовом фоне превращается в фиолетовый.
    /// Ширина левой колонки (список разделов, плейлисты, города…) — одна на все экраны,
    /// чтобы карточка справа не «прыгала» при переключении разделов.
    static let sideColumnWidth: CGFloat = 280

    /// Выбранная строка в любом списке — одна и та же нейтральная подсветка.
    /// Раньше у каждого списка был свой цвет: янтарный, бирюзовый, серо-синий.
    static var rowSelection: NSColor { veil(0.12) }

    static func selectionTint(_ alpha: CGFloat) -> NSColor {
        customBackgroundIsLight == nil ? accent.withAlphaComponent(alpha) : veil(min(0.2, alpha * 0.8))
    }

    // MARK: - Цвет виджетов

    /// Цвет карточек-виджетов и уведомлений: ровный, без переливов; у каждого — тёмный и светлый вариант.
    struct WidgetColor {
        let key: String
        let title: String
        let dark: NSColor
        let light: NSColor
    }

    private static func hex(_ value: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    static let widgetColors: [WidgetColor] = [
        WidgetColor(key: "graphite", title: "Графит", dark: hex(0x202327), light: hex(0xFCFCFD)),
        WidgetColor(key: "black", title: "Чёрный", dark: hex(0x0E0E10), light: hex(0xF2F2F4)),
        WidgetColor(key: "navy", title: "Ночной", dark: hex(0x182335), light: hex(0xE6EEF9)),
        WidgetColor(key: "forest", title: "Лес", dark: hex(0x163029), light: hex(0xE3F2EC)),
        WidgetColor(key: "wine", title: "Вино", dark: hex(0x3A161B), light: hex(0xF8E7E9)),
        WidgetColor(key: "cocoa", title: "Какао", dark: hex(0x2F2620), light: hex(0xF4EDE6)),
        WidgetColor(key: "slate", title: "Сланец", dark: hex(0x272E37), light: hex(0xEAEEF3)),
        WidgetColor(key: "cobalt", title: "Кобальт", dark: hex(0x153E9C), light: hex(0xC9DEFF)),
        WidgetColor(key: "raspberry", title: "Малина", dark: hex(0x820D3A), light: hex(0xFFCEE2)),
        WidgetColor(key: "jade", title: "Нефрит", dark: hex(0x075D48), light: hex(0xB7F6E2)),
        WidgetColor(key: "violet", title: "Фиолетовый", dark: hex(0x5126A5), light: hex(0xDED0FC)),
    ]

    static var widgetPreferenceKey: String {
        InterfaceLayout.active == .studio ? InterfaceLayout.studio.appearanceKey("nora_widget_color") : "nora_widget_color"
    }

    static var widgetColorKey: String {
        get {
            let stored = UserDefaults.standard.string(forKey: widgetPreferenceKey) ?? "graphite"
            return widgetColors.contains { $0.key == stored } ? stored : "graphite"
        }
        set { UserDefaults.standard.set(newValue, forKey: widgetPreferenceKey) }
    }

    /// Сменить цвет виджетов: цвета берутся при сборке, поэтому окно пересобирается.
    static func applyWidgetColor(_ key: String) {
        guard key != widgetColorKey else { return }
        widgetColorKey = key
        ToastOverlay.shared.updateZoneColor()
        DispatchQueue.main.async { Monitor.shared.refreshAppearance() }
    }

    /// Поверхность виджета в текущей теме.
    static var widgetSurface: NSColor {
        if InterfaceLayout.active == .studio, !isLight,
           UserDefaults.standard.object(forKey: widgetPreferenceKey) == nil { return card }
        let color = widgetColors.first { $0.key == widgetColorKey } ?? widgetColors[0]
        return isLight ? color.light : color.dark
    }

    /// Полупрозрачная «плёнка» поверх фона: белая на тёмной теме, чёрная на светлой.
    static func veil(_ alpha: CGFloat) -> NSColor {
        isLight ? NSColor(calibratedWhite: 0, alpha: alpha)
                : NSColor(calibratedWhite: 1, alpha: alpha)
    }

    // MARK: - Цвет фона

    /// Оттенок фона: меняется цвет, структура (градиент и световые формы) та же.
    enum Background: String, CaseIterable {
        case violet, blue, teal, graphite, warm, custom

        var title: String {
            switch self {
            case .violet:   return "Пурпур"
            case .blue:     return "Синий"
            case .teal:     return "Бирюза"
            case .graphite: return "Графит"
            case .warm:     return "Тёплый"
            case .custom:   return "Свой"
            }
        }
    }

    /// Служебно: NORA_PLAIN_COLORS=1 — проверка без своих цветов (фон и зоны как у новой установки).
    /// Настройки человека не меняются.
    static let plainColors = ProcessInfo.processInfo.environment["NORA_PLAIN_COLORS"] != nil

    static var background: Background = {
        if plainColors { return .graphite }
        let raw = UserDefaults.standard.string(forKey: InterfaceLayout.active.appearanceKey("nora_background")) ?? Background.graphite.rawValue
        return Background(rawValue: raw) ?? .violet
    }()

    static func setBackground(_ new: Background) {
        background = new
        UserDefaults.standard.set(new.rawValue, forKey: InterfaceLayout.active.appearanceKey("nora_background"))
        applyAppearance()
    }

    static let backgroundMotionChanged = Notification.Name("NoraBackgroundMotionChanged")

    static var animatedBackground: Bool {
        get { UserDefaults.standard.bool(forKey: InterfaceLayout.active.appearanceKey("nora_animated_background")) }
        set {
            UserDefaults.standard.set(newValue, forKey: InterfaceLayout.active.appearanceKey("nora_animated_background"))
            NotificationCenter.default.post(name: backgroundMotionChanged, object: nil)
        }
    }

    // MARK: - Свой цвет фона

    /// Свой цвет храним как «RRGGBB»: ничто не мешает перезапуску.
    static var customColorHex: String {
        get { UserDefaults.standard.string(forKey: InterfaceLayout.active.appearanceKey("nora_custom_bg")) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: InterfaceLayout.active.appearanceKey("nora_custom_bg")) }
    }

    static var customColor: NSColor? {
        guard customColorHex.count == 6, let value = Int(customColorHex, radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                       green: CGFloat((value >> 8) & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    /// Запоминает выбранный цвет (из системной палитры).
    static func setCustomColor(_ color: NSColor) {
        let c = color.usingColorSpace(.sRGB) ?? color
        customColorHex = String(format: "%02X%02X%02X",
                                Int(round(c.redComponent * 255)),
                                Int(round(c.greenComponent * 255)),
                                Int(round(c.blueComponent * 255)))
    }

    /// Готовые наборы: тёмный и светлый вариант каждого оттенка.
    /// Все цвета заметно цветные — иначе в полноэкранном режиме края
    /// читаются как чёрная рамка вокруг экрана.
    private struct BackgroundPalette {
        let top: NSColor
        let bottom: NSColor
        let blobs: [NSColor]
        let sidebarTop: NSColor
        let sidebarBottom: NSColor
    }

    private static func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
    }

    private static func palette(for style: Background, light: Bool) -> BackgroundPalette {
        switch (style, light) {
        case (.violet, false):
            return BackgroundPalette(
                top: color(0.145, 0.075, 0.235), bottom: color(0.090, 0.045, 0.165),
                blobs: [color(0.360, 0.160, 0.620), color(0.500, 0.220, 0.780), color(0.280, 0.120, 0.520)],
                sidebarTop: color(0.062, 0.078, 0.133), sidebarBottom: color(0.027, 0.035, 0.063))
        case (.violet, true):
            return BackgroundPalette(
                top: color(0.905, 0.885, 0.975), bottom: color(0.955, 0.940, 0.990),
                blobs: [color(0.620, 0.520, 0.930), color(0.700, 0.560, 0.960), color(0.580, 0.640, 0.960)],
                sidebarTop: color(0.930, 0.925, 0.970), sidebarBottom: color(0.895, 0.890, 0.945))
        case (.blue, false):
            return BackgroundPalette(
                top: color(0.070, 0.120, 0.240), bottom: color(0.040, 0.075, 0.165),
                blobs: [color(0.140, 0.300, 0.640), color(0.200, 0.430, 0.780), color(0.100, 0.210, 0.520)],
                sidebarTop: color(0.055, 0.080, 0.150), sidebarBottom: color(0.025, 0.040, 0.080))
        case (.blue, true):
            return BackgroundPalette(
                top: color(0.890, 0.920, 0.985), bottom: color(0.940, 0.960, 0.995),
                blobs: [color(0.520, 0.620, 0.930), color(0.560, 0.700, 0.960), color(0.470, 0.640, 0.920)],
                sidebarTop: color(0.918, 0.935, 0.975), sidebarBottom: color(0.885, 0.905, 0.950))
        case (.teal, false):
            return BackgroundPalette(
                top: color(0.060, 0.150, 0.180), bottom: color(0.030, 0.090, 0.120),
                blobs: [color(0.120, 0.420, 0.480), color(0.160, 0.560, 0.560), color(0.080, 0.300, 0.380)],
                sidebarTop: color(0.050, 0.100, 0.125), sidebarBottom: color(0.025, 0.055, 0.070))
        case (.teal, true):
            return BackgroundPalette(
                top: color(0.880, 0.960, 0.960), bottom: color(0.940, 0.985, 0.980),
                blobs: [color(0.470, 0.780, 0.780), color(0.520, 0.860, 0.820), color(0.430, 0.720, 0.780)],
                sidebarTop: color(0.912, 0.958, 0.958), sidebarBottom: color(0.880, 0.935, 0.935))
        case (.graphite, false):
            return BackgroundPalette(
                top: DesignSystem.canvasHighlight.dark, bottom: DesignSystem.canvas.dark,
                blobs: [hex(0x2B333A), hex(0x262D33), hex(0x22272B)],
                sidebarTop: DesignSystem.surface.dark, sidebarBottom: DesignSystem.surface.dark)
        case (.graphite, true):
            return BackgroundPalette(
                top: DesignSystem.canvasHighlight.light, bottom: DesignSystem.canvas.light,
                blobs: [hex(0xE4EAED), hex(0xE9EDEF), hex(0xEFF1F2)],
                sidebarTop: DesignSystem.surface.light, sidebarBottom: DesignSystem.surface.light)
        case (.warm, false):
            return BackgroundPalette(
                top: color(0.200, 0.110, 0.120), bottom: color(0.140, 0.070, 0.080),
                blobs: [color(0.560, 0.280, 0.260), color(0.680, 0.400, 0.300), color(0.420, 0.200, 0.220)],
                sidebarTop: color(0.130, 0.075, 0.085), sidebarBottom: color(0.075, 0.040, 0.050))
        case (.warm, true):
            return BackgroundPalette(
                top: color(0.985, 0.930, 0.915), bottom: color(0.995, 0.955, 0.940),
                blobs: [color(0.930, 0.620, 0.560), color(0.960, 0.700, 0.600), color(0.900, 0.580, 0.520)],
                sidebarTop: color(0.975, 0.930, 0.918), sidebarBottom: color(0.945, 0.900, 0.890))
        case (.custom, _):
            // Свой цвет: основа — выбранный человеком; сверху светлее, вниз
            // к нему же. Светлая тема разбавляет его белым, чтобы текст читался.
            let base = customColor ?? color(0.100, 0.100, 0.140)
            if light {
                let bg = blend(base, white: 0.88)
                return BackgroundPalette(
                    top: blend(base, white: 0.92), bottom: bg,
                    blobs: [blend(base, white: 0.66), blend(base, white: 0.72), blend(base, white: 0.62)],
                    sidebarTop: blend(base, white: 0.90), sidebarBottom: blend(base, white: 0.82))
            } else {
                return BackgroundPalette(
                    top: blend(base, white: 0.16), bottom: base,
                    blobs: [blend(base, white: 0.30), blend(base, white: 0.20), base],
                    sidebarTop: base.shaded, sidebarBottom: base.shaded)
            }
        }
    }

    private static var currentPalette: BackgroundPalette {
        if InterfaceLayout.active == .pistachio, UserDefaults.standard.object(forKey: InterfaceLayout.pistachio.appearanceKey("nora_background")) == nil {
            let paper = isLight ? hex(0xFDFEFB) : hex(0x1A1E1A)
            let side = isLight ? hex(0xF0F3EB) : hex(0x222722)
            return BackgroundPalette(top: paper, bottom: paper, blobs: [paper, paper, paper], sidebarTop: side, sidebarBottom: side)
        }
        if InterfaceLayout.active == .studio, !isLight,
           UserDefaults.standard.object(forKey: InterfaceLayout.studio.appearanceKey("nora_background")) == nil {
            return BackgroundPalette(top: hex(0x1D2231), bottom: hex(0x171C2A),
                                     blobs: [hex(0x393367), hex(0x423975), hex(0x283A66)],
                                     sidebarTop: hex(0x151A26), sidebarBottom: hex(0x151A26))
        }
        return palette(for: background, light: isLight)
    }

    /// Цвет образца в выборе фона: насыщенная форма этого оттенка —
    /// её видно и на тёмной, и на светлой карточке.
    static func previewColor(for style: Background) -> NSColor {
        if style == .custom { return customColor ?? .gray }
        return palette(for: style, light: isLight).blobs[1]
    }

    /// Подмешивает к заданному цвету белый или чёрный.
    private static func blend(_ color: NSColor, white fraction: CGFloat) -> NSColor {
        color.blended(withFraction: fraction, of: fraction < 0 ? .black : .white) ?? color
    }

    // MARK: - Фон

    static var bg: NSColor { currentPalette.bottom }
    static var sidebarTop: NSColor { currentPalette.sidebarTop }
    static var sidebarBottom: NSColor { currentPalette.sidebarBottom }
    static var auroraTop: NSColor { currentPalette.top }
    static var auroraBottom: NSColor { currentPalette.bottom }
    static var blobIndigo: NSColor { currentPalette.blobs[0] }
    static var blobViolet: NSColor { currentPalette.blobs[1] }
    static var blobAzure: NSColor { currentPalette.blobs[2] }

    // MARK: - Свои цвета зон (кастомизация)

    /// Сохраняет собственный цвет зоны интерфейса (RRGGBB). Пустой — зона
    /// следует общему фону/палитре. Ключи для левой панели, фона и сообщений.
    static func zoneColor(_ key: String) -> NSColor? {
        guard key.count == 6, let value = Int(key, radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                       green: CGFloat((value >> 8) & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    /// Хранилище цвета зоны по UserDefaults-ключу.
    static func zoneHex(_ key: String, defaultsKey: String) -> NSColor? {
        if plainColors { return nil }
        let raw = UserDefaults.standard.string(forKey: InterfaceLayout.active.appearanceKey(defaultsKey)) ?? ""
        return zoneColor(raw)
    }

    /// Левая панель: свой цвет пишет поверх палитры, если задан.
    static var customSidebar: NSColor? { zoneHex("sidebar", defaultsKey: "nora_zone_sidebar") }
    /// Фон (аврора) — свой цвет, если задан.
    static var customBackground: NSColor? { zoneHex("bg", defaultsKey: "nora_zone_bg") }
    /// Сообщения Норы — свой цвет, если задан.
    static var customChat: NSColor? { zoneHex("chat", defaultsKey: "nora_zone_chat") }

    // MARK: - Поверхности

    static var card: NSColor       { DesignSystem.surface.resolve(isLight) }
    static var cardStrong: NSColor { DesignSystem.raised.resolve(isLight) }
    static var cardHover: NSColor  { isLight ? hex(0xEBEFF1) : hex(0x333A40) }
    static var stroke: NSColor     { veil(DesignSystem.increasedContrast ? 0.26 : 0.085) }
    static var strokeSoft: NSColor { veil(0.050) }
    static var strokeTop: NSColor  { veil(0.140) }

    /// Волосяная рамка карточек и строк: даёт контур без «коробки».
    static var hairline: NSColor { DesignSystem.separator.resolve(isLight) }

    /// Заливка под курсором для строк списков и кнопок.
    static var rowHover: NSColor { veil(0.06) }

    // MARK: - Текст

    static var text: NSColor {
        DesignSystem.ink.resolve(isLight)
    }

    static var textDim: NSColor {
        DesignSystem.secondaryInk.resolve(isLight)
    }

    static var textMuted: NSColor {
        isLight ? hex(0x676771) : hex(0xA4A4AE)
    }

    static var textFaint: NSColor {
        isLight ? hex(0x70707A) : hex(0x9696A0)
    }

    // MARK: - Акценты

    static var accent: NSColor {
        DesignSystem.accent.resolve(isLight)
    }

    static var accentAlt: NSColor { accent }
    static var accentFill: NSColor { accent }
    static var accentInk: NSColor { DesignSystem.accentInk.resolve(isLight) }

    static var good: NSColor {
        isLight ? NSColor(srgbRed: 0.130, green: 0.640, blue: 0.400, alpha: 1)
                : NSColor(srgbRed: 0.290, green: 0.870, blue: 0.600, alpha: 1)
    }

    static var warn: NSColor {
        isLight ? NSColor(srgbRed: 0.780, green: 0.520, blue: 0.060, alpha: 1)
                : NSColor(srgbRed: 0.980, green: 0.760, blue: 0.310, alpha: 1)
    }

    static var bad: NSColor {
        isLight ? NSColor(srgbRed: 0.800, green: 0.220, blue: 0.290, alpha: 1)
                : NSColor(srgbRed: 0.980, green: 0.400, blue: 0.440, alpha: 1)
    }

    // MARK: - Метрики

    /// Шаг сетки: всё, что отступает, отступает кратно этим значениям.
    static let space1 = DesignSystem.Spacing.half
    static let space2 = DesignSystem.Spacing.small
    static let space3 = DesignSystem.Spacing.medium
    static let space4 = DesignSystem.Spacing.control
    static let space5 = DesignSystem.Spacing.section
    static let space6 = DesignSystem.Spacing.page

    /// Радиусы: контролы → карточки → крупные блоки.
    static let radiusXS = DesignSystem.Radius.control
    static let radiusSmall = DesignSystem.Radius.control
    static let radius = DesignSystem.Radius.card
    static let radiusLarge = DesignSystem.Radius.panel

    // MARK: - Шрифты

    /// Скруглённый системный шрифт — «дружелюбный» вид, как в новых панелях Apple.
    static var textScale: CGFloat {
        ProcessInfo.processInfo.environment["NORA_TEXT_SCALE"].flatMap(Double.init).map { CGFloat($0) } ?? 1.2
    }

    /// Подкраска боковой панели: на стекле — лёгкая, чтобы фон просвечивал; без стекла — плотная, как раньше.
    static var sidebarTintAlpha: CGFloat {
        let glass = Glass.isAvailable && !Glass.prefersSolid
        let extra = CGFloat(Glass.density - 0.4) * 0.6
        return isLight ? (glass ? 0.35 + extra : 0.80) : (glass ? 0.28 + extra : 0.62)
    }

    static func rounded(_ size: CGFloat, _ weight: NSFont.Weight = .semibold) -> NSFont {
        text(size, weight)
    }

    static func text(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        .systemFont(ofSize: DesignSystem.scaled(size), weight: weight)
    }

    static func digits(_ size: CGFloat, _ weight: NSFont.Weight = .medium) -> NSFont {
        .monospacedDigitSystemFont(ofSize: DesignSystem.scaled(size), weight: weight)
    }

    static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .medium) -> NSFont {
        .monospacedSystemFont(ofSize: DesignSystem.scaled(size), weight: weight)
    }

    static func reading(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        text(size, weight)
    }

    /// Подпись раздела: мелкая, разрежённая, в верхнем регистре.
    static func caps(_ size: CGFloat = 10.5, _ weight: NSFont.Weight = .semibold) -> NSFont {
        Theme.text(size, weight)
    }

    // MARK: - Цвет по нагрузке

    static func load(_ ratio: Double) -> NSColor {
        if ratio >= 0.85 { return bad }
        if ratio >= 0.65 { return warn }
        return good
    }
}

// MARK: - Цветовые утилиты

extension NSColor {
    /// Тот же цвет, подсвеченный в сторону белого.
    var highlighted: NSColor {
        blended(withFraction: 0.24, of: .white) ?? self
    }

    /// Тот же цвет, приглушённый в сторону чёрного.
    var shaded: NSColor {
        blended(withFraction: 0.22, of: .black) ?? self
    }
}

// MARK: - Мелкие фабрики представлений

func makeLabel(_ string: String,
               font: NSFont,
               color: NSColor = Theme.text,
               align: NSTextAlignment = .left) -> NSTextField {
    let label = NSTextField(labelWithString: string)
    label.font = font
    label.textColor = color
    label.alignment = align
    label.lineBreakMode = .byTruncatingTail
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
}

/// Подпись раздела: «ПОВЕДЕНИЕ», «РЕСУРСЫ» — в верхнем регистре с разрядкой.
func makeCapsLabel(_ string: String, color: NSColor = Theme.textMuted,
                   size: CGFloat = 10.5) -> NSTextField {
    let label = NSTextField(labelWithString: "")
    label.translatesAutoresizingMaskIntoConstraints = false
    label.attributedStringValue = NSAttributedString(
        string: string.uppercased(),
        attributes: [.font: Theme.caps(size),
                     .foregroundColor: color,
                     .kern: 1.1])
    return label
}

func makeSymbol(_ name: String,
                size: CGFloat = 15,
                weight: NSFont.Weight = .semibold,
                color: NSColor = Theme.textDim) -> NSImageView {
    let image = NSImage(compatSymbol: name, accessibilityDescription: nil)
    let view = NSImageView()
    view.image = image
    view.contentTintColor = color
    view.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
}

/// Иконка в мягкой цветной плитке — фирменный приём заголовков карточек.
func makeIconChip(_ symbol: String,
                  box: CGFloat = 26,
                  iconSize: CGFloat = 12,
                  tint: NSColor = Theme.accent) -> NSView {
    let holder = NSView()
    holder.translatesAutoresizingMaskIntoConstraints = false
    holder.wantsLayer = true
    holder.layer?.cornerRadius = box * 0.3
    holder.layer?.cornerCurve = .continuous
    /* Плитка нейтральная, цвет — только у значка. Синяя подложка поверх красного фона
       смешивалась в фиолетовый. */
    holder.layer?.backgroundColor = Theme.veil(0.08).cgColor
    holder.layer?.borderWidth = 1
    holder.layer?.borderColor = Theme.veil(0.10).cgColor

    let icon = makeSymbol(symbol, size: iconSize, weight: .semibold, color: tint)
    holder.addSubview(icon)
    NSLayoutConstraint.activate([
        holder.widthAnchor.constraint(equalToConstant: box),
        holder.heightAnchor.constraint(equalToConstant: box),
        icon.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
        icon.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
    ])
    return holder
}

extension NSView {
    /// Растянуть на супервью с отступами.
    func pin(to other: NSView, insets: NSEdgeInsets = NSEdgeInsetsZero) {
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: other.leadingAnchor, constant: insets.left),
            trailingAnchor.constraint(equalTo: other.trailingAnchor, constant: -insets.right),
            topAnchor.constraint(equalTo: other.topAnchor, constant: insets.top),
            bottomAnchor.constraint(equalTo: other.bottomAnchor, constant: -insets.bottom),
        ])
    }

    /// Положить слой поверх окна во весь его размер.
    ///
    /// В окне с SwiftUI-хромом `contentView` — это NSHostingView: чужие подвью он
    /// не раскладывает, а их слои не попадают в его дерево слоёв — слой остаётся
    /// невидимым, хотя лежит в иерархии и виден Accessibility. Поэтому оверлей
    /// уходит в плоскую AppKit-обёртку над `contentView`, во весь его кадр.
    func placeOverlay(_ overlay: NSView) {
        let container = overlayContainer
        overlay.translatesAutoresizingMaskIntoConstraints = true
        overlay.autoresizingMask = [.width, .height]
        overlay.frame = container.bounds
        container.addSubview(overlay, positioned: .above, relativeTo: nil)
    }

    /// Куда положить оверлей: обычно сам `contentView`, а в окне со SwiftUI-хромом —
    /// обёртка во весь `contentView`, лежащая поверх него в том же супервью.
    private var overlayContainer: NSView {
        guard let window, String(describing: type(of: self)).contains("NSHostingView") else { return self }
        return OverlayContainer.install(in: window, over: self)
    }

    /// Скруглённая «карточка»: мягкая заливка, тонкий контур и скругление
    /// по общей шкале. Контур нужен, чтобы карточка читалась и на светлой
    /// теме, где полупрозрачная белая заливка почти не видна.
    func styleAsCard(radius: CGFloat = Theme.radius,
                     fill: NSColor = Theme.card,
                     border: NSColor = Theme.hairline,
                     highlight: Bool = false) {
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        // Контентные панели плоские: настоящее стекло осталось у навигации
        // (сайдбара окна), а не у каждой карточки — так читается текст.
        layer?.backgroundColor = fill.cgColor
        layer?.borderWidth = 1
        layer?.borderColor = border.cgColor
    }

    /// Подложить системное стекло (macOS 26+) под содержимое. false — стекла нет
    /// (старая система или «Уменьшить прозрачность»): тогда остаётся обычная заливка.
    @discardableResult
    func addGlassBackdrop(radius: CGFloat, interactive: Bool = false) -> Bool {
        guard Glass.isAvailable, !Glass.prefersSolid else { return false }
        if subviews.contains(where: { $0 is GlassPanel }) { return true }
        let glass = DesignSystem.glassPanel(radius: radius, interactive: interactive)
        glass.frame = bounds
        addSubview(glass, positioned: .below, relativeTo: subviews.first)
        return true
    }
}

/// Плоский AppKit-слой поверх `contentView`: то место, где оверлеи действительно рисуются.
///
/// SwiftUI-хром держит содержимое окна в `NSHostingView`; подвью, добавленное туда
/// напрямую, остаётся без слоя и не видно. Эта обёртка живёт рядом с `contentView`
/// в `NSThemeFrame`, повторяет его кадр и пропускает клики, пока оверлеев в ней нет.
final class OverlayContainer: NSView {
    static func install(in window: NSWindow, over content: NSView) -> OverlayContainer {
        if let existing = content.superview?.subviews.compactMap({ $0 as? OverlayContainer }).first {
            if existing.superview == content.superview { return existing }
        }
        let container = OverlayContainer(frame: content.frame)
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor
        container.translatesAutoresizingMaskIntoConstraints = false
        guard let parent = content.superview else { return container }
        parent.addSubview(container)
        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            container.topAnchor.constraint(equalTo: content.topAnchor),
            container.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        parent.layoutSubtreeIfNeeded()
        return container
    }

    /// Пока оверлеев нет — клики проходят насквозь, окно живёт как обычно.
    override func hitTest(_ point: NSPoint) -> NSView? {
        subviews.isEmpty ? nil : super.hitTest(point)
    }
}

extension NSStackView {
    static func vertical(spacing: CGFloat = 12, alignment: NSLayoutConstraint.Attribute = .leading) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = alignment
        stack.distribution = .fill
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    static func horizontal(spacing: CGFloat = 10) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .fill
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }
}

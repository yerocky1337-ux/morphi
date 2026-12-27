import AppKit
import QuartzCore

// MARK: - Приборная панель

/* Общий язык переделанных экранов: строгая сетка, моноширинные цифры,
   волосяные линии вместо скруглённых «карточек», один сигнальный цвет.
   Ни градиентов, ни теней, ни разноцветных плиток со значками.

   Здесь только детали, из которых собираются экраны: поверхности, линейки,
   строки таблиц, табло и движение. Никакой логики приложения. */

enum Instrument {

    // MARK: Метрики

    /// Скругление деталей. Почти прямоугольник: приборы не бывают «мягкими».
    static let radius = DesignSystem.Radius.card
    /// Отступ внутри панелей.
    static let pad: CGFloat = 14
    /// Шаг сетки.
    static let grid = DesignSystem.Spacing.small

    // MARK: Поверхности

    /// Панель: чуть светлее фона, без стекла и без тени.
    static var plate: NSColor { Theme.card }
    /// Углубление: поле ввода, дорожка, «колодец».
    static var well: NSColor { Theme.veil(Theme.isLight ? 0.070 : 0.055) }
    /// Подсветка строки под курсором.
    static var hover: NSColor { Theme.veil(Theme.isLight ? 0.085 : 0.062) }
    /// Выбранная строка.
    static var selection: NSColor { Theme.selectionTint(Theme.isLight ? 0.11 : 0.16) }

    // MARK: Линии

    /// Волосяная линейка: 1 px в логических точках, поэтому рисуем тонким слоем.
    static var rule: NSColor { Theme.veil(Theme.isLight ? 0.15 : 0.12) }
    /// Совсем тихая линейка внутри таблиц.
    static var ruleSoft: NSColor { Theme.veil(Theme.isLight ? 0.09 : 0.07) }
    /// Жёсткая линейка: под шапкой таблицы.
    static var ruleStrong: NSColor { Theme.veil(Theme.isLight ? 0.24 : 0.20) }

    // MARK: Текст

    static var ink: NSColor { Theme.text }
    static var inkDim: NSColor { Theme.textDim }
    static var inkFaint: NSColor { Theme.textMuted }

    /// Сигнальный цвет: только там, где что-то происходит или выбрано.
    static var amber: NSColor {
        Theme.accent
    }
    /// Подтверждение: «курс получен», «готово».
    static var green: NSColor {
        Theme.isLight ? NSColor(srgbRed: 0.10, green: 0.52, blue: 0.33, alpha: 1)
                      : NSColor(srgbRed: 0.42, green: 0.82, blue: 0.60, alpha: 1)
    }

    // MARK: Табло

    /// Экран прибора: тёмный всегда, как настоящее табло, независимо от темы.
    static var screen: NSColor { NSColor(srgbRed: 0.09, green: 0.055, blue: 0.065, alpha: 1) }
    /// Кромка табло.
    static var screenEdge: NSColor { NSColor(calibratedWhite: 1, alpha: 0.13) }
    /// Светящийся текст табло.
    static var screenInk: NSColor { NSColor(srgbRed: 0.84, green: 0.90, blue: 0.86, alpha: 1) }
    /// Второстепенный текст табло.
    static var screenDim: NSColor { NSColor(srgbRed: 0.84, green: 0.90, blue: 0.86, alpha: 0.76) }
    /// Сигнал на табло.
    static var screenAmber: NSColor { Theme.accent }

    // MARK: Шрифты

    /// Моноширинный шрифт: цифры не прыгают, единицы выстраиваются в колонку.
    /// SF Mono покрывает кириллицу, поэтому подписи тоже можно держать в нём.
    static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        Theme.digits(size, weight)
    }

    /// Табличные цифры без моноширинной «решётки» — для длинных подписей.
    static func digits(_ size: CGFloat, _ weight: NSFont.Weight = .medium) -> NSFont {
        Theme.digits(size, weight)
    }

    /// Мелкая надпись раздела: верхний регистр с разрядкой.
    static func capsLabel(_ text: String, color: NSColor = Instrument.inkFaint,
                          size: CGFloat = 10) -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.translatesAutoresizingMaskIntoConstraints = false
        label.attributedStringValue = NSAttributedString(string: text, attributes: [
            .font: Theme.text(max(12, size), .semibold),
            .foregroundColor: color,
            .kern: 0.1,
        ])
        return label
    }

    /// Число по-русски: разряды тонким пробелом, запятая в дробях.
    /// Одинаковое число знаков после запятой в колонке — половина аккуратности.
    static func number(_ value: Double, decimals: Int? = nil) -> String {
        let digits = decimals ?? (abs(value) >= 1 ? 2 : abs(value) >= 0.01 ? 3 : 4)
        let formatter = cachedFormatter(digits)
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    private static var formatters: [Int: NumberFormatter] = [:]
    private static func cachedFormatter(_ decimals: Int) -> NumberFormatter {
        if let ready = formatters[decimals] { return ready }
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = true
        formatter.groupingSeparator = "\u{2009}"
        formatter.groupingSize = 3
        formatter.decimalSeparator = ","
        formatter.minimumFractionDigits = decimals
        formatter.maximumFractionDigits = decimals
        formatter.minimumIntegerDigits = 1
        formatters[decimals] = formatter
        return formatter
    }

    // MARK: Детали

    /// Панель: прямоугольник с волосяным контуром. Стекла внутри нет —
    /// оно остаётся навигационному слою, а не содержимому.
    static func plateView(fill: NSColor = Instrument.plate, radius: CGFloat = Instrument.radius) -> NSView {
        let view = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.styleAsCard(radius: radius, fill: fill, border: rule)
        view.layer?.borderWidth = 0.5
        return view
    }

    /// Горизонтальная линейка толщиной в волос.
    static func ruleView(color: NSColor = Instrument.rule) -> NSView {
        let view = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.wantsLayer = true
        view.layer?.backgroundColor = color.cgColor
        view.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return view
    }

    /// Заголовок раздела: подпись, растянутая линейка и необязательная заметка справа.
    static func sectionHeader(_ title: String, note: String? = nil, color: NSColor = Instrument.inkFaint) -> NSStackView {
        let header = NSStackView.horizontal(spacing: 10)
        header.alignment = .centerY
        header.addArrangedSubview(capsLabel(title, color: color))
        let line = NSView()
        line.translatesAutoresizingMaskIntoConstraints = false
        line.wantsLayer = true
        line.layer?.backgroundColor = ruleSoft.cgColor
        line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        line.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        line.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        header.addArrangedSubview(line)
        if let note, !note.isEmpty {
            let right = makeLabel(note, font: Theme.text(11.5), color: Instrument.inkFaint, align: .right)
            header.addArrangedSubview(right)
        }
        return header
    }
}

// MARK: - Строка таблицы

/// Строка прибора: прямоугольная, с подсветкой под курсором и без скруглений.
/// Содержимое кладётся внутрь через `content`.
final class InstrumentRow: NSView {

    var onTap: (() -> Void)?
    /// Двойной щелчок: у таймеров — пауза, у списков — открыть.
    var onDoubleTap: (() -> Void)?
    /// Контекстное меню строки: «открыть», «удалить».
    var menuProvider: (() -> NSMenu?)?
    /// Курсор над строкой: на нём показываем действия, которые иначе шумят.
    var onHover: ((Bool) -> Void)?
    /// Выбранная строка красится сильнее наведённой.
    var isSelected = false { didSet { refresh() } }
    let content = NSStackView.horizontal(spacing: 10)
    private let inset: NSEdgeInsets

    private var hovering = false
    private var tracking: NSTrackingArea?

    init(inset: NSEdgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)) {
        self.inset = inset
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = Theme.radiusSmall
        content.alignment = .centerY
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        content.pin(to: self, insets: inset)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
        guard let window, window.isKeyWindow, !isHiddenOrHasHiddenAncestor else { return }
        setHover(visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)))
    }

    override func mouseEntered(with event: NSEvent) { setHover(true) }
    override func mouseExited(with event: NSEvent) { setHover(false) }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, let onDoubleTap {
            Motion.press(self)
            onDoubleTap()
            return
        }
        if onTap != nil { Motion.press(self) }
        onTap?()
    }

    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        guard let window else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(windowResignedKey),
                                               name: NSWindow.didResignKeyNotification, object: window)
    }

    @objc private func windowResignedKey() { setHover(false) }

    private func setHover(_ on: Bool) {
        guard on != hovering else { return }
        hovering = on
        refresh()
        onHover?(on)
    }

    private func refresh() {
        // Подсветка — плавно, но без «дыхания»: 90 мс хватает, чтобы не мигало.
        CATransaction.begin()
        CATransaction.setAnimationDuration(Motion.off ? 0 : 0.09)
        let color = isSelected ? Instrument.selection : (hovering ? Instrument.hover : .clear)
        layer?.backgroundColor = color.cgColor
        CATransaction.commit()
    }
}

// MARK: - Ссылка

/// Строка-ссылка: обычный текст, который под курсором становится сигнальным.
/// Нужна там, где кнопка была бы слишком тяжёлой: быстрые примеры, «ещё».
class InstrumentActionView: NSView {
    var onTap: (() -> Void)?

    override var mouseDownCanMoveWindow: Bool { false }
    override var acceptsFirstResponder: Bool { onTap != nil }

    override func becomeFirstResponder() -> Bool {
        layer?.borderColor = Theme.textDim.cgColor
        layer?.borderWidth = 2
        return true
    }

    override func resignFirstResponder() -> Bool {
        layer?.borderWidth = 0
        return true
    }

    override func mouseDown(with event: NSEvent) {
        _ = accessibilityPerformPress()
    }

    override func keyDown(with event: NSEvent) {
        if [" ", "\r"].contains(event.charactersIgnoringModifiers ?? ""), accessibilityPerformPress() { return }
        super.keyDown(with: event)
    }

    override func accessibilityPerformPress() -> Bool {
        guard let onTap else { return false }
        onTap()
        return true
    }
}

final class InstrumentLink: InstrumentActionView {
    private let label: NSTextField
    private var tint: NSColor

    init(_ title: String, font: NSFont? = nil, color: NSColor? = nil, alignment: NSTextAlignment = .left) {
        tint = color ?? Instrument.inkDim
        label = makeLabel(title, font: font ?? Theme.text(13, .medium), color: tint, align: alignment)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        addSubview(label)
        if DesignSystem.workspaceTarget > 0 {
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: leadingAnchor),
                label.trailingAnchor.constraint(equalTo: trailingAnchor),
                label.centerYAnchor.constraint(equalTo: centerYAnchor),
                label.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
                widthAnchor.constraint(greaterThanOrEqualToConstant: DesignSystem.workspaceTarget),
                heightAnchor.constraint(greaterThanOrEqualToConstant: DesignSystem.workspaceTarget),
            ])
        } else {
            label.pin(to: self)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    override func accessibilityLabel() -> String? { toolTip ?? label.stringValue }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    func setTitle(_ text: String) { label.stringValue = text }

    /// Сменить цвет покоя: выбранный срок — сигнальный, остальные тихие.
    func setColor(_ color: NSColor) {
        tint = color
        label.textColor = color
    }

    override func mouseEntered(with event: NSEvent) { label.textColor = Instrument.amber }
    override func mouseExited(with event: NSEvent) { label.textColor = tint }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

}

// MARK: - Отметка

/// Квадратная отметка вместо круглого «плюсика»: волосяной контур,
/// при выполнении — сигнальная заливка и галочка. Щелчок переключает.
final class InstrumentCheck: InstrumentActionView {
    private(set) var isOn: Bool
    private let markSize: CGFloat
    var tint: NSColor = Instrument.amber { didSet { needsDisplay = true } }

    private var hovering = false
    private var tracking: NSTrackingArea?

    init(on: Bool = false, title: String, size: CGFloat = 15) {
        isOn = on
        markSize = size
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: max(DesignSystem.minimumTarget, size)),
            heightAnchor.constraint(equalToConstant: max(DesignSystem.minimumTarget, size)),
        ])
        layer?.cornerRadius = DesignSystem.Radius.control
        setAccessibilityElement(true)
        setAccessibilityRole(.checkBox)
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    override var isFlipped: Bool { true }
    override func accessibilityValue() -> Any? { NSNumber(value: isOn) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }

    func setOn(_ value: Bool, animated: Bool = true) {
        guard isOn != value else { return }
        isOn = value
        needsDisplay = true
        if window != nil { NSAccessibility.post(element: self, notification: .valueChanged) }
        if animated { Motion.press(self) }
    }

    override func accessibilityPerformPress() -> Bool {
        guard onTap != nil else { return false }
        setOn(!isOn)
        return super.accessibilityPerformPress()
    }

    override func draw(_ dirtyRect: NSRect) {
        let mark = NSRect(x: bounds.midX - markSize / 2, y: bounds.midY - markSize / 2,
                          width: markSize, height: markSize)
        let rect = mark.insetBy(dx: 0.5, dy: 0.5)
        let box = NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2)
        if isOn {
            tint.setFill()
            box.fill()
            let check = NSBezierPath()
            check.move(to: NSPoint(x: mark.minX + mark.width * 0.24, y: mark.minY + mark.height * 0.50))
            check.line(to: NSPoint(x: mark.minX + mark.width * 0.43, y: mark.minY + mark.height * 0.69))
            check.line(to: NSPoint(x: mark.minX + mark.width * 0.77, y: mark.minY + mark.height * 0.31))
            check.lineWidth = 1.7
            check.lineCapStyle = .round
            check.lineJoinStyle = .round
            Instrument.screen.setStroke()
            check.stroke()
        } else {
            (hovering ? Instrument.hover : Instrument.plate).setFill()
            box.fill()
            Instrument.rule.setStroke()
            box.lineWidth = 1
            box.stroke()
        }
    }
}

// MARK: - Кнопка

/// Клавиша прибора: прямоугольник с контуром и подписью капсами.
/// Не «таблетка»: скругление почти нулевое, отклик — короткое сжатие.
final class InstrumentButton: NSButton {

    var onTap: (() -> Void)?
    private let controlHeight: CGFloat
    private let key: Bool
    private let fill: NSColor
    private var hovering = false
    private var tracking: NSTrackingArea?

    /// `key` — главное действие: сигнальный цвет и подсвеченная рамка.
    init(_ title: String, key: Bool = false, height: CGFloat = 30) {
        self.key = key
        fill = key ? Theme.selectionTint(0.10) : Theme.veil(0.04)
        controlHeight = max(DesignSystem.workspaceTarget, height)
        super.init(frame: .zero)
        self.title = title
        font = Theme.text(12, .semibold)
        isBordered = false
        bezelStyle = .regularSquare
        setButtonType(.momentaryPushIn)
        target = self
        action = #selector(activate)
        setAccessibilityLabel(title)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        layer?.borderColor = (key ? Instrument.amber.withAlphaComponent(0.55) : Instrument.rule).cgColor
        layer?.backgroundColor = fill.cgColor
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: Theme.text(12, .semibold),
            .foregroundColor: key ? Instrument.amber : Instrument.inkDim,
            .kern: 0,
        ])
        heightAnchor.constraint(equalToConstant: controlHeight).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { setHover(true) }
    override func mouseExited(with event: NSEvent) { setHover(false) }

    private func setHover(_ on: Bool) {
        guard on != hovering else { return }
        hovering = on
        CATransaction.begin()
        CATransaction.setAnimationDuration(Motion.off ? 0 : 0.09)
        layer?.backgroundColor = (on ? (key ? Instrument.amber.withAlphaComponent(0.18) : Instrument.hover) : fill).cgColor
        layer?.borderColor = (key ? Instrument.amber.withAlphaComponent(on ? 0.85 : 0.55)
                                 : (on ? Theme.accent.withAlphaComponent(0.5) : Instrument.rule)).cgColor
        CATransaction.commit()
    }

    override var intrinsicContentSize: NSSize {
        let size = super.intrinsicContentSize
        return NSSize(width: max(DesignSystem.workspaceTarget, size.width + 24), height: controlHeight)
    }

    @objc private func activate() {
        Motion.press(self)
        onTap?()
    }
}

// MARK: - Переключатель

/// Переключатель с круглым бегунком и скруглённой дорожкой.
/// Включён — сигнальный цвет, выключен — углубление с волосяным контуром.
final class InstrumentToggle: InstrumentActionView {

    var onToggle: ((Bool) -> Void)?
    private(set) var isOn: Bool { didSet { apply() } }
    private let track = CALayer()
    private let knob = CALayer()

    init(on: Bool = false, title: String) {
        isOn = on
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = DesignSystem.Radius.control
        track.cornerRadius = 10
        track.borderWidth = 1
        knob.cornerRadius = 6
        track.addSublayer(knob)
        layer?.addSublayer(track)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: max(DesignSystem.workspaceTarget, 36)),
            heightAnchor.constraint(equalToConstant: max(DesignSystem.workspaceTarget, 20)),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.checkBox)
        setAccessibilityLabel(title)
        onTap = { [weak self] in
            guard let self else { return }
            isOn.toggle()
            if window != nil { NSAccessibility.post(element: self, notification: .valueChanged) }
            Motion.press(self)
            onToggle?(isOn)
        }
        apply(animated: false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    override func accessibilityValue() -> Any? { NSNumber(value: isOn) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func layout() {
        super.layout()
        apply(animated: false)
    }

    private func apply(animated: Bool = true) {
        guard bounds.width > 0 else { return }
        let fill = isOn ? Instrument.amber : Instrument.well
        let edge = isOn ? Instrument.amber : Instrument.rule
        let bead = isOn ? Theme.accentInk : Instrument.inkDim
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated && !Motion.off ? 0.16 : 0)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        track.frame = CGRect(x: bounds.midX - 18, y: bounds.midY - 10, width: 36, height: 20)
        track.backgroundColor = fill.cgColor
        track.borderColor = edge.cgColor
        knob.backgroundColor = bead.cgColor
        knob.frame = CGRect(x: isOn ? 20 : 4, y: 4, width: 12, height: 12)
        CATransaction.commit()
    }
}

// MARK: - Табло

/// Тёмный экран с крупным значением: главный ответ экрана.
/// Живёт в тёмном цвете всегда — так его видно и в светлой теме.
final class Readout: NSView {

    private let caption = NSTextField(labelWithString: "")
    private let value = NSTextField(labelWithString: "")
    private let note = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")

    /// Крупное значение; меняется с коротким проявлением.
    private(set) var text = "—"

    init(size: CGFloat = 44) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = Theme.radiusSmall
        layer?.cornerCurve = .continuous
        let gradient = CAGradientLayer()
        gradient.colors = [NSColor(srgbRed: 0.09, green: 0.25, blue: 0.28, alpha: 1).cgColor,
                           Instrument.screen.cgColor]
        gradient.startPoint = CGPoint(x: 0, y: 1)
        gradient.endPoint = CGPoint(x: 1, y: 0)
        gradient.cornerRadius = Theme.radius
        gradient.cornerCurve = .continuous
        layer = gradient
        layer?.borderWidth = 0.5
        layer?.borderColor = Instrument.screenEdge.cgColor

        for label in [caption, value, note, detail] {
            label.translatesAutoresizingMaskIntoConstraints = false
            label.isBordered = false
            label.drawsBackground = false
            label.lineBreakMode = .byTruncatingTail
            addSubview(label)
        }
        caption.attributedStringValue = NSAttributedString(string: "", attributes: [:])
        value.font = Instrument.digits(size, .light)
        value.textColor = Instrument.screenInk
        value.stringValue = "—"
        value.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        note.font = Theme.text(12.5, .medium)
        note.textColor = Instrument.screenDim
        detail.font = Theme.text(12.5)
        detail.textColor = Instrument.screenDim
        detail.alignment = .left

        caption.textColor = Instrument.screenDim
        note.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        NSLayoutConstraint.activate([
            caption.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            caption.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -18),
            caption.topAnchor.constraint(equalTo: topAnchor, constant: 14),

            value.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            value.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -18),
            value.topAnchor.constraint(equalTo: caption.bottomAnchor, constant: 10),

            note.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            note.topAnchor.constraint(equalTo: value.bottomAnchor, constant: 6),
            note.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -18),

            detail.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            detail.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -18),
            detail.topAnchor.constraint(equalTo: note.bottomAnchor, constant: 4),
            detail.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -14),
        ])
        value.setContentHuggingPriority(.defaultLow, for: .horizontal)
        note.setContentHuggingPriority(.defaultHigh, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    /// Подпись над значением: «ЗАПРОС», «ОСТАЛОСЬ».
    func setCaption(_ text: String) {
        caption.attributedStringValue = NSAttributedString(string: text, attributes: [
            .font: Theme.text(12, .medium),
            .foregroundColor: Instrument.screenDim,
            .kern: 0.1,
        ])
    }

    /// Крупное значение. `animated` — короткое проявление и подъём на 5 pt.
    /// `size` — для длинных пояснений вместо числа: табло говорит тише.
    func setValue(_ new: String, animated: Bool = true, color: NSColor = Instrument.screenInk,
                  size: CGFloat? = nil) {
        if let size {
            let font = Instrument.digits(size, .light)
            if value.font != font { value.font = font }
        }
        let changed = new != text
        text = new
        value.textColor = color
        if animated && changed {
            Motion.crossfade(value, to: new)
        } else {
            value.stringValue = new
        }
    }

    func setNote(_ text: String) { note.stringValue = text }
    func setDetail(_ text: String) { detail.stringValue = text }
    func setDetailColor(_ color: NSColor) { detail.textColor = color }

    /// Мигание табло в момент пересчёта: сигнал без спиннера.
    func blink() {
        guard !Motion.off else { return }
        let flash = CABasicAnimation(keyPath: "borderColor")
        flash.fromValue = Instrument.screenAmber.cgColor
        flash.toValue = Instrument.screenEdge.cgColor
        flash.duration = 0.45
        layer?.add(flash, forKey: "blink")
    }
}

// MARK: - Движение

/// Движение в интерфейсе: короткое, по делу, с уважением к «Уменьшить движение».
enum Motion {

    /// Человек включил «Уменьшить движение» — анимаций нет, изменения мгновенные.
    static var off: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Плавное изменение свойств вида (прозрачность, ширина и т. п.).
    static func run(_ duration: TimeInterval, _ changes: @escaping () -> Void) {
        guard !off else { changes(); return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            changes()
        }
    }

    /// Появление строки: проявление и подъём на несколько точек.
    /// Задержка позволяет выстроить список «лесенкой», но не больше 6 шагов.
    static func reveal(_ view: NSView, delay: TimeInterval = 0, rise: CGFloat = 5,
                       duration: TimeInterval = 0.18, initialAlpha: CGFloat = 0) {
        guard !off else { return }
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let group = CAAnimationGroup()
        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = initialAlpha
        opacity.toValue = 1
        let move = CABasicAnimation(keyPath: "transform.translation.y")
        move.fromValue = -rise
        move.toValue = 0
        group.animations = [opacity, move]
        group.duration = duration
        group.beginTime = CACurrentMediaTime() + max(0, min(delay, 0.4))
        group.timingFunction = CAMediaTimingFunction(controlPoints: 0.20, 0.90, 0.30, 1.00)
        group.fillMode = .backwards
        layer.add(group, forKey: "reveal")
    }

    /// Смена крупного значения: старое тает, новое поднимается.
    static func crossfade(_ label: NSTextField, to text: String, rise: CGFloat = 5) {
        guard !off else { label.stringValue = text; return }
        label.wantsLayer = true
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.16
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        label.layer?.add(fade, forKey: "valueFade")
        label.stringValue = text
        let move = CABasicAnimation(keyPath: "transform.translation.y")
        move.fromValue = -rise
        move.toValue = 0
        move.duration = 0.20
        move.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 0.84, 0.24, 1.00)
        label.layer?.add(move, forKey: "valueRise")
    }

    /// Нажатие: короткое сжатие вида. Для ссылок и мелких кнопок.
    static func press(_ view: NSView) {
        guard !off else { return }
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.97
        scale.toValue = 1
        scale.duration = 0.16
        scale.timingFunction = CAMediaTimingFunction(name: .easeOut)
        view.layer?.add(scale, forKey: "press")
    }

    /// Смена содержимого панели: проявление целиком.
    static func fadeIn(_ view: NSView, duration: TimeInterval = 0.18) {
        guard !off else { return }
        view.wantsLayer = true
        let fade = CATransition()
        fade.type = .fade
        fade.duration = duration
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        view.layer?.add(fade, forKey: "panelFade")
    }
}// MARK: - Шкала

/// Полоса-шкала: волосяная дорожка, заливка и редкие деления.
/// Показывает долю без «пончика» и скруглений — как шкала прибора.
final class InstrumentMeter: NSView {

    private let track = CALayer()
    private let fill = CALayer()
    private let ticks = CAShapeLayer()
    private var shownWidth: CGFloat = 0
    private var ready = false

    /// Доля от 0 до 1.
    private(set) var ratio: Double = 0

    var tint: NSColor = Instrument.amber {
        didSet { fill.backgroundColor = tint.cgColor }
    }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        track.backgroundColor = Instrument.ruleSoft.cgColor
        fill.backgroundColor = tint.cgColor
        fill.anchorPoint = CGPoint(x: 0, y: 0.5)
        fill.cornerRadius = 0
        ticks.strokeColor = Instrument.rule.cgColor
        ticks.lineWidth = 1
        ticks.fillColor = nil
        layer?.addSublayer(track)
        layer?.addSublayer(ticks)
        layer?.addSublayer(fill)
        heightAnchor.constraint(equalToConstant: 12).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func set(_ value: Double, animated: Bool = true) {
        let clamped = min(1, max(0, value))
        let changed = ratio != clamped
        ratio = clamped
        guard bounds.width > 0 else { return }
        apply(animated: animated && ready && changed)
        ready = true
    }

    override func layout() {
        super.layout()
        apply(animated: false)
        if bounds.width > 0 { ready = true }
    }

    private func apply(animated: Bool) {
        guard bounds.width > 0 else { return }
        let mid = bounds.height / 2
        let target = bounds.width * CGFloat(ratio)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.frame = CGRect(x: 0, y: (mid - 0.5).rounded(), width: bounds.width, height: 1)
        fill.position = CGPoint(x: 0, y: mid)
        fill.bounds = CGRect(x: 0, y: 0, width: target, height: 3)
        let path = CGMutablePath()
        for step in [0.25, 0.5, 0.75] {
            let x = (bounds.width * CGFloat(step)).rounded() + 0.5
            path.move(to: CGPoint(x: x, y: mid - 5))
            path.addLine(to: CGPoint(x: x, y: mid + 5))
        }
        ticks.frame = bounds
        ticks.path = path
        CATransaction.commit()

        defer { shownWidth = target }
        guard animated, !Motion.off, shownWidth != target else { return }
        let grow = CABasicAnimation(keyPath: "bounds.size.width")
        grow.fromValue = shownWidth
        grow.toValue = target
        grow.duration = 0.45
        grow.timingFunction = CAMediaTimingFunction(controlPoints: 0.20, 0.90, 0.30, 1.00)
        fill.add(grow, forKey: "grow")
    }
}

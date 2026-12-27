import AppKit

// MARK: - Панельные экраны

/* Общие детали экранов «как в приложениях»: скруглённые панели вместо
   стопки карточек, свои прокрутки внутри панелей, строки с подсветкой под
   курсором и выделением. Экран при этом растягивается на высоту окна
   (`ScreenView.fillsWindowHeight`), поэтому боковые колонки и нижние
   полосы стоят на месте, а прокручивается только содержимое панели. */

/// Скруглённая панель — основа раскладки.
func makePanel(radius: CGFloat = DesignSystem.Radius.card, fill: NSColor = Theme.card) -> NSView {
    let panel = NSView()
    panel.translatesAutoresizingMaskIntoConstraints = false
    panel.styleAsCard(radius: radius, fill: fill)
    return panel
}

/// Прокрутка внутри панели: документ во всю ширину, высота — по содержимому.
func makePanelScroll(_ content: NSView, insets: NSEdgeInsets = NSEdgeInsetsZero,
                     backdrop: Bool = false) -> (NSScrollView, PanelDocumentView) {
    let scroll = NSScrollView()
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.scrollerStyle = .overlay
    let document = PanelDocumentView(backdrop: backdrop)
    scroll.documentView = document
    content.translatesAutoresizingMaskIntoConstraints = false
    document.addSubview(content)
    content.pin(to: document, insets: insets)
    NSLayoutConstraint.activate([
        document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
        document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
        document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
    ])
    return (scroll, document)
}

final class CenteredSearchField: NSSearchField {
    override var searchTextBounds: NSRect {
        var rect = super.searchTextBounds
        let textFont = font ?? Theme.text(13)
        let height = min(bounds.height, ceil(textFont.ascender - textFont.descender))
        rect.origin.y = bounds.midY - height / 2
        rect.size.height = height
        return rect
    }

    override var searchButtonBounds: NSRect {
        var rect = super.searchButtonBounds
        rect.origin.y = bounds.midY - rect.height / 2
        return rect
    }

    override var cancelButtonBounds: NSRect {
        var rect = super.cancelButtonBounds
        rect.origin.y = bounds.midY - rect.height / 2
        return rect
    }
}

/// Поле поиска в общем стиле панелей.
func configurePanelSearch(_ field: NSSearchField, placeholder: String,
                          target: AnyObject, action: Selector) {
    configureTextControl(field, name: placeholder, placeholder: placeholder)
    field.cell?.usesSingleLineMode = true
    field.cell?.wraps = false
    field.cell?.isScrollable = true
    field.sendsSearchStringImmediately = true
    field.target = target
    field.action = action
    // Цель нажатия — само поле: в новом виде оно не ниже 44 pt.
    sizeWorkspaceControl(field)
}

/// Круглая отметка «сделано»: пустой кружок или заполненный с галочкой.
func makeCheckCircle(done: Bool, tint: NSColor, size: CGFloat = 20,
                     target: AnyObject, action: Selector) -> NSButton {
    let check = NSButton()
    check.setButtonType(.momentaryChange)
    check.isBordered = false
    check.title = ""
    check.translatesAutoresizingMaskIntoConstraints = false
    check.image = NSImage(compatSymbol: done ? "checkmark.circle.fill" : "circle",
                          accessibilityDescription: done ? "Сделано" : "Не сделано")
    check.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: size * 0.8, weight: .regular)
    check.contentTintColor = done ? tint : Theme.textMuted
    check.target = target
    check.action = action
    check.toolTip = done ? "Вернуть" : "Отметить"
    NSLayoutConstraint.activate([
        check.widthAnchor.constraint(equalToConstant: size + 4),
        check.heightAnchor.constraint(equalToConstant: size + 4),
    ])
    return check
}

/// Пустая распорка заданной ширины (держит колонки строк и шапок ровными).
func makeFixedSpacer(_ width: CGFloat) -> NSView {
    let view = NSView()
    view.translatesAutoresizingMaskIntoConstraints = false
    view.widthAnchor.constraint(equalToConstant: width).isActive = true
    view.heightAnchor.constraint(equalToConstant: 1).isActive = true
    return view
}

/// Цветная круглая плитка со значком — как у смарт-списков в «Напоминаниях».
func makeRoundIcon(_ symbol: String, tint: NSColor, size: CGFloat = 26) -> NSView {
    let circle = NSView()
    circle.translatesAutoresizingMaskIntoConstraints = false
    circle.wantsLayer = true
    circle.layer?.cornerRadius = size / 2
    circle.layer?.backgroundColor = tint.cgColor
    let icon = makeSymbol(symbol, size: size * 0.46, weight: .bold, color: Theme.luminance(tint) > 0.179 ? .black : .white)
    circle.addSubview(icon)
    NSLayoutConstraint.activate([
        circle.widthAnchor.constraint(equalToConstant: size),
        circle.heightAnchor.constraint(equalToConstant: size),
        icon.centerXAnchor.constraint(equalTo: circle.centerXAnchor),
        icon.centerYAnchor.constraint(equalTo: circle.centerYAnchor),
    ])
    return circle
}

/// Пункт боковой колонки: значок, название и счётчик справа.
final class PanelSidebarItem: HoverRowView {

    let id: String
    private let countLabel = makeLabel("", font: Theme.digits(12, .semibold), color: Theme.textMuted,
                                       align: .right)

    init(id: String, title: String, symbol: String, tint: NSColor) {
        self.id = id
        super.init()
        let row = NSStackView.horizontal(spacing: 10)
        row.alignment = .centerY
        row.addArrangedSubview(makeRoundIcon(symbol, tint: tint, size: 24))
        let titleLabel = makeLabel(title, font: Theme.text(13, .medium))
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        row.addArrangedSubview(titleLabel)
        row.addArrangedSubview(NSView())
        row.addArrangedSubview(countLabel)
        addSubview(row)
        row.pin(to: self, insets: NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 10))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func setCount(_ value: Int) {
        countLabel.stringValue = value > 0 ? "\(value)" : ""
    }
}

/// Цветная «плашка» с текстом: срок, важность, метка.
func makeChip(_ text: String, tint: NSColor, symbol: String? = nil) -> NSView {
    let chip = NSStackView.horizontal(spacing: 4)
    chip.alignment = .centerY
    chip.wantsLayer = true
    chip.layer?.cornerRadius = 6
    chip.layer?.cornerCurve = .continuous
    chip.layer?.backgroundColor = tint.withAlphaComponent(0.16).cgColor
    chip.edgeInsets = NSEdgeInsets(top: 2, left: 7, bottom: 2, right: 7)
    if let symbol { chip.addArrangedSubview(makeSymbol(symbol, size: 9, weight: .bold, color: tint)) }
    chip.addArrangedSubview(makeLabel(text, font: Theme.text(11, .semibold), color: tint))
    return chip
}

/// Переключает вид «пилюли» между выбранной (акцентной) и обычной.
func setPillSelected(_ button: NSButton, _ on: Bool) {
    button.layer?.backgroundColor = (on ? Theme.accentFill : Theme.veil(0.075)).cgColor
    button.layer?.borderColor = (on ? Theme.accent.highlighted.withAlphaComponent(0.55) : Theme.stroke).cgColor
    button.contentTintColor = on ? Theme.accentInk : Theme.text
}

/// Понятная дата: «Сегодня, 18:00», «Завтра», «3 нояб., 9:30».
/// Время 23:59 значит «в течение дня» — его не пишем.
func friendlyDate(_ date: Date, withTime: Bool = true) -> String {
    let cal = Calendar.current
    let day: String
    if cal.isDateInToday(date) {
        day = "Сегодня"
    } else if cal.isDateInTomorrow(date) {
        day = "Завтра"
    } else if cal.isDateInYesterday(date) {
        day = "Вчера"
    } else {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = cal.isDate(date, equalTo: Date(), toGranularity: .year) ? "d MMM" : "d MMM yyyy"
        day = formatter.string(from: date)
    }
    let parts = cal.dateComponents([.hour, .minute], from: date)
    guard withTime, !(parts.hour == 23 && parts.minute == 59) else { return day }
    let time = DateFormatter()
    // Явная русская локаль: иначе системная 12-часовая настройка даёт «6:00 PM».
    time.locale = Locale(identifier: "ru_RU")
    time.dateFormat = "HH:mm"
    return day + ", " + time.string(from: date)
}

/// Конец дня (23:59) — срок «в течение дня».
func endOfDay(_ date: Date) -> Date {
    Calendar.current.date(bySettingHour: 23, minute: 59, second: 0, of: date) ?? date
}

/// Всплывающий календарь с часами: выбрать дату и время и нажать «Готово».
enum DatePopover {
    private static var current: NSPopover?

    static func show(relativeTo view: NSView, initial: Date, onPick: @escaping (Date) -> Void) {
        current?.close()
        let picker = NSDatePicker()
        picker.datePickerStyle = .clockAndCalendar
        picker.datePickerElements = [.yearMonthDay, .hourMinute]
        picker.dateValue = initial
        picker.minDate = Date()
        picker.translatesAutoresizingMaskIntoConstraints = false

        let done = PopoverButton(title: "Готово") {
            onPick(picker.dateValue)
            current?.close()
        }
        let stack = NSStackView.vertical(spacing: 10, alignment: .trailing)
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        stack.addArrangedSubview(picker)
        stack.addArrangedSubview(done)

        let controller = NSViewController()
        controller.view = stack
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = controller
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
        current = popover
    }

    /// Кнопка с замыканием — у всплывающего окна нет своего контроллера-цели.
    private final class PopoverButton: NSButton {
        private var handler: (() -> Void)?

        convenience init(title: String, handler: @escaping () -> Void) {
            self.init(frame: .zero)
            self.title = title
            self.handler = handler
            bezelStyle = .rounded
            keyEquivalent = "\r"
            target = self
            action = #selector(fire)
        }

        @objc private func fire() { handler?() }
    }
}

// MARK: - Строка с подсветкой

/// Строка списка: подсветка под курсором, выделение, одиночный и двойной
/// щелчок, контекстное меню. Основа для строк во всех панельных экранах.
extension NSView {
    /// Пересоздаёт зону наведения и говорит, под курсором ли вид на самом деле.
    /// Система пересоздаёт зоны при прокрутке, и строке, которая уехала из-под курсора,
    /// «курсор ушёл» уже не приходит — подсветка залипала. Поэтому состояние сверяем с курсором здесь.
    func resetHoverTracking(_ tracking: inout NSTrackingArea?, moved: Bool = false) -> Bool {
        if let tracking { removeTrackingArea(tracking) }
        var options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect]
        if moved { options.insert(.mouseMoved) }
        let area = NSTrackingArea(rect: bounds, options: options,
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
        guard let window, window.isKeyWindow, !isHiddenOrHasHiddenAncestor else { return false }
        return visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }
}

class HoverRowView: NSView {

    var onTap: (() -> Void)?
    var onDoubleTap: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?
    var isSelected = false { didSet { applyBackground() } }
    /// Цвет выделения: по умолчанию нейтральный, у списков — акцентный.
    var selectionColor: NSColor = Theme.veil(0.11) { didSet { applyBackground() } }
    /// Кнопки, видимые только под курсором (через прозрачность: скрытые
    /// виды выпадали бы из строки, и колонки «прыгали»).
    var revealOnHover: [NSView] = [] { didSet { applyReveal() } }
    private(set) var hovering = false
    private var tracking: NSTrackingArea?

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    // Окно таскается за фон — строки должны ловить щелчки сами.
    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        setHovering(resetHoverTracking(&tracking))
    }

    override func mouseEntered(with event: NSEvent) { setHovering(true) }
    override func mouseExited(with event: NSEvent) { setHovering(false) }

    /// Окно ушло на задний план — «курсор ушёл» тоже не придёт; гасим подсветку сами.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        guard let window else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(windowResignedKey),
                                               name: NSWindow.didResignKeyNotification, object: window)
    }

    @objc private func windowResignedKey() { setHovering(false) }

    private func setHovering(_ on: Bool) {
        guard on != hovering else { return }
        hovering = on
        applyBackground()
        applyReveal()
        hoverChanged()
    }

    private func applyReveal() {
        for view in revealOnHover { view.alphaValue = hovering ? 1 : 0 }
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 { onDoubleTap?() } else { onTap?() }
    }

    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }

    func hoverChanged() {}

    /// Свой фон в покое (плитки задают его слою сами). Запоминаем до первой подсветки: раньше после
    /// наведения фон сбрасывался в прозрачный — плитки, над которыми был курсор, становились темнее остальных.
    private var resting: CGColor?
    private var restingCaptured = false

    private func applyBackground() {
        if !restingCaptured {
            restingCaptured = true
            resting = layer?.backgroundColor
        }
        let hasResting = resting.map { NSColor(cgColor: $0)?.alphaComponent ?? 0 > 0.001 } ?? false
        if isSelected {
            layer?.backgroundColor = selectionColor.cgColor
        } else if hovering {
            layer?.backgroundColor = Theme.veil(hasResting ? 0.1 : 0.06).cgColor
        } else {
            layer?.backgroundColor = resting ?? NSColor.clear.cgColor
        }
    }
}

// MARK: - Документ прокрутки

/// Документ прокрутки, растущий сверху вниз. С `backdrop` — цветная
/// подсветка за шапкой, тающая книзу (как у плейлиста или списка дел).
final class PanelDocumentView: NSView {

    private let gradient = CAGradientLayer()
    private let hasBackdrop: Bool

    var backdropColor: NSColor? = Theme.accent {
        didSet { applyColors() }
    }

    /// Высота подсветки от верхнего края.
    var backdropHeight: CGFloat = 340 {
        didSet { needsLayout = true }
    }

    init(backdrop: Bool) {
        hasBackdrop = backdrop
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        if backdrop {
            layer?.addSublayer(gradient)
            applyColors()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        guard hasBackdrop else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = NSRect(x: 0, y: 0, width: bounds.width, height: min(bounds.height, backdropHeight))
        CATransaction.commit()
    }

    private func applyColors() {
        // Без цветного свечения за шапкой — спокойный ровный фон, как в приложениях Apple.
        gradient.colors = [NSColor.clear.cgColor, NSColor.clear.cgColor]
        gradient.startPoint = CGPoint(x: 0.5, y: 0)
        gradient.endPoint = CGPoint(x: 0.5, y: 1)
    }
}

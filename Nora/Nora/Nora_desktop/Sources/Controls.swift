import AppKit

// MARK: - Кнопки

enum PillStyle { case accent, plain, danger, ghost }

private extension PillStyle {
    var role: DesignSystem.ButtonRole {
        switch self {
        case .accent: return .primary
        case .plain: return .secondary
        case .ghost: return .ghost
        case .danger: return .danger
        }
    }
}

/// Кнопка-«пилюля» с внутренними отступами и скруглением.
final class PillButton: NSButton {
    private var hoverTracking: NSTrackingArea?
    private var hovering = false
    var role: DesignSystem.ButtonRole = .secondary
    private var unselectedTint: NSColor?
    var selected = false {
        didSet {
            if selected && !oldValue { unselectedTint = contentTintColor }
            if !selected && oldValue { contentTintColor = unselectedTint }
            setAccessibilityValue(selected ? "Выбрано" : "")
            updateFeedback()
        }
    }

    override var isEnabled: Bool {
        didSet { updateFeedback() }
    }

    private var savedEnabledState: Bool?
    private var activity: NSProgressIndicator?

    func setLoading(_ loading: Bool) {
        if loading, savedEnabledState == nil {
            savedEnabledState = isEnabled
            isEnabled = false
            let indicator = NSProgressIndicator()
            indicator.style = .spinning
            indicator.controlSize = .small
            indicator.translatesAutoresizingMaskIntoConstraints = false
            indicator.setAccessibilityElement(false)
            addSubview(indicator)
            NSLayoutConstraint.activate([
                indicator.centerXAnchor.constraint(equalTo: centerXAnchor),
                indicator.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            needsDisplay = true
            activity = indicator
            indicator.startAnimation(nil)
            updateFeedback()
            setAccessibilityValue("Выполняется")
        } else if !loading, let savedEnabledState {
            activity?.stopAnimation(nil)
            activity?.removeFromSuperview()
            activity = nil
            isEnabled = savedEnabledState
            self.savedEnabledState = nil
            needsDisplay = true
            setAccessibilityValue("")
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        hovering = resetHoverTracking(&hoverTracking)
        updateFeedback()
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        updateFeedback()
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        updateFeedback()
    }

    private func updateFeedback() {
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(DesignSystem.duration)
        CATransaction.setAnimationTimingFunction(DesignSystem.feedbackTiming)
        let current: DesignSystem.ButtonRole = selected ? .selected : role
        let colors = current.colors(light: Theme.isLight, hovered: hovering && isEnabled, down: isHighlighted)
        layer.backgroundColor = colors.fill.cgColor
        if selected || role == .secondary || role == .danger {
            layer.borderWidth = selected || DesignSystem.increasedContrast ? 2 : 1
            layer.borderColor = (selected ? Theme.accent : role == .danger ? Theme.bad : Theme.textMuted)
                .withAlphaComponent(selected ? 1 : DesignSystem.outlineOpacity).cgColor
        } else {
            layer.borderWidth = 0
        }
        if selected || current == .primary || current == .danger { contentTintColor = colors.ink }
        layer.opacity = isEnabled || activity != nil ? 1 : 0.55
        CATransaction.commit()
    }

    override func draw(_ dirtyRect: NSRect) {
        if activity == nil { super.draw(dirtyRect) }
    }

    override var alignmentRectInsets: NSEdgeInsets {
        DesignSystem.workspaceTarget > 0 ? .init() : super.alignmentRectInsets
    }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        let radius = layer?.cornerRadius ?? DesignSystem.Radius.control
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
    }

    var horizontalPadding: CGFloat = 14 {
        didSet { invalidateIntrinsicContentSize() }
    }

    /// Высота, которую просит фабрика. Возвращаем её же в собственной высоте:
    /// иначе системная высота кнопки (около 32) спорит с ограничением, и в одной
    /// строке кнопки получаются 26, 29 и 32 точки — выглядят съехавшими.
    var fixedHeight: CGFloat? {
        didSet { invalidateIntrinsicContentSize() }
    }

    override var intrinsicContentSize: NSSize {
        var size = super.intrinsicContentSize
        size.width = max(DesignSystem.workspaceTarget, size.width + horizontalPadding * 2)
        if let fixedHeight { size.height = fixedHeight }
        return size
    }

    /// Отклик сразу на нажатие: кнопка чуть сжимается и темнеет, на отпускании — плавно назад.
    override func mouseDown(with event: NSEvent) {
        guard isEnabled, let layer else { super.mouseDown(with: event); return }
        let b = bounds
        var pressed = CATransform3DMakeTranslation(b.midX, b.midY, 0)
        pressed = CATransform3DScale(pressed, 0.96, 0.96, 1)
        pressed = CATransform3DTranslate(pressed, -b.midX, -b.midY, 0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !Motion.off { layer.transform = pressed }
        layer.backgroundColor = (selected ? DesignSystem.ButtonRole.selected : role).colors(light: Theme.isLight, down: true).fill.cgColor
        CATransaction.commit()
        super.mouseDown(with: event)  // цикл нажатия — до отпускания
        CATransaction.begin()
        CATransaction.setAnimationDuration(DesignSystem.duration)
        CATransaction.setAnimationTimingFunction(DesignSystem.feedbackTiming)
        layer.transform = CATransform3DIdentity
        CATransaction.commit()
        updateFeedback()
    }
}

/// Размер кнопок. Везде обычный; крупнее — только кнопки плеера внизу «Музыки» (кроме «Играть»):
/// их собирают внутри `ButtonSize.player { … }`.
enum ButtonSize {
    /// Во сколько раз крупнее кнопки плеера.
    static let playerScale: CGFloat = 1.4
    /// Пока не nil — кнопки собираются с этим масштабом (см. полосу плеера в «Музыке»).
    static var override: CGFloat?

    /// Выбор человека: «Настройки → Оформление → Размер кнопок».
    static let options: [(title: String, scale: CGFloat)] = [("Обычные", 1.0), ("Крупные", 1.15), ("Очень крупные", 1.3)]
    static var base: CGFloat {
        get {
            // Служебно: NORA_BUTTON_SCALE — проверить раскладку с другим размером; прочие проверки — с обычным.
            if let forced = ProcessInfo.processInfo.environment["NORA_BUTTON_SCALE"].flatMap(Double.init) { return CGFloat(forced) }
            if ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("NORA_") }) { return 1 }
            return (UserDefaults.standard.object(forKey: "nora_button_scale") as? Double).map { CGFloat($0) } ?? 1
        }
        set { UserDefaults.standard.set(Double(newValue), forKey: "nora_button_scale") }
    }

    static var scale: CGFloat { base * (override ?? 1.0) }

    /// Собрать кнопки плеера крупнее.
    static func player<T>(_ build: () -> T) -> T {
        override = playerScale
        defer { override = nil }
        return build()
    }

    /// Значки растут быстрее самих кнопок: у крупных кнопок значок почти вдвое больше прежнего.
    static var iconRatio: CGFloat { 0.36 + ((override ?? 1) - 1) * 0.75 + (base - 1) * 0.36 }
}

func makePillButton(_ title: String, symbol: String? = nil,
                    style: PillStyle = .plain, height requested: CGFloat = DesignSystem.ControlSize.regular.rawValue,
                    target: AnyObject, action: Selector) -> NSButton {
    let height = max(DesignSystem.workspaceTarget, (requested * ButtonSize.scale).rounded())
    let button = PillButton(title: title, target: target, action: action)
    button.bezelStyle = .regularSquare
    button.isBordered = false
    button.wantsLayer = true
    button.translatesAutoresizingMaskIntoConstraints = false
    button.font = Theme.text((13 * (1 + (ButtonSize.scale - 1) * 0.6)).rounded(), style == .accent ? .semibold : .medium)
    button.horizontalPadding = (10 * ButtonSize.scale).rounded()
    button.focusRingType = .default
    button.imageHugsTitle = true
    button.imageScaling = .scaleProportionallyDown

    if let symbol {
        button.image = NSImage(compatSymbol: symbol, accessibilityDescription: nil)
        // Кнопке без подписи режим «значок перед текстом» не нужен — из-за него
        // она резервирует место под текст и выходит выше соседних в строке.
        button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        /* Размер значка привязан к высоте кнопки: системная ячейка требует
           места под картинку, и у низких кнопок её минимум оказывался больше
           заданной высоты — две одинаковые кнопки выходили разной высоты.
           Мелкий значок опускает этот минимум ниже заданной высоты. */
        let symbolSize = min(11 * ButtonSize.scale, max(7, height * 0.32))
        button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: symbolSize, weight: .medium)
    }

    let layer = button.layer
    button.role = style.role
    layer?.cornerRadius = DesignSystem.Radius.control
    layer?.cornerCurve = .continuous
    let colors = style.role.colors(light: Theme.isLight)
    layer?.backgroundColor = colors.fill.cgColor
    button.contentTintColor = colors.ink
    if style == .plain || style == .danger {
        layer?.borderWidth = DesignSystem.increasedContrast ? 2 : 1
        layer?.borderColor = (style == .danger ? Theme.bad : Theme.textMuted)
                .withAlphaComponent(DesignSystem.outlineOpacity).cgColor
    }

    button.fixedHeight = height
    if DesignSystem.workspaceTarget > 0 {
        let width = button.widthAnchor.constraint(greaterThanOrEqualToConstant: DesignSystem.workspaceTarget)
        width.priority = .defaultHigh
        width.isActive = true
    }
    button.heightAnchor.constraint(equalToConstant: height).isActive = true

    // Подсказка при наведении и подпись для VoiceOver: текст кнопки,
    // а если кнопка только со значком — имя значка.
    let spoken = title.isEmpty ? spokenName(forSymbol: symbol) : title
    button.toolTip = spoken
    button.setAccessibilityLabel(spoken)
    return button
}

/// Понятное название кнопки-значка для VoiceOver и подсказки: раньше читалось имя значка («play.fill»).
/// Кнопка с собственной подписью (title в makeCircleButton) это название заменяет.
func spokenName(forSymbol symbol: String?) -> String {
    guard let symbol, !symbol.isEmpty else { return "Кнопка" }
    let names: [String: String] = [
        "trash": "Удалить", "xmark": "Закрыть", "play.fill": "Играть", "pause.fill": "Пауза",
        "pencil": "Изменить", "square.and.pencil": "Изменить", "plus": "Добавить", "plus.circle": "Добавить",
        "minus": "Убрать", "arrow.clockwise": "Обновить", "arrow.counterclockwise": "Сбросить",
        "arrow.uturn.backward": "Вернуть как было", "arrow.triangle.2.circlepath": "Повторить",
        "shuffle": "Перемешать", "arrow.up": "Отправить", "mic.fill": "Говорить", "magnifyingglass": "Искать",
        "heart": "Нравится", "heart.fill": "Нравится", "forward.fill": "Дальше", "backward.fill": "Назад",
        "folder": "Открыть папку", "eye": "Показать", "ellipsis": "Ещё", "chevron.up": "Выше",
        "chevron.down": "Ниже", "chevron.left": "Назад", "chevron.right": "Вперёд", "pin": "Закрепить",
        "pin.fill": "Открепить", "photo": "Картинка", "text.bubble": "Фразы", "slider.vertical.3": "Настройки",
        "arrow.down.circle": "Скачать", "hifispeaker.2": "Колонки", "envelope.arrow.triangle.branch": "Почта",
        "checkmark": "Готово", "stop.fill": "Стоп", "gearshape": "Настройки",
    ]
    return names[symbol] ?? "Кнопка"
}

/// Круглая кнопка только с иконкой — транспорт плеера.
func makeCircleButton(_ symbol: String, diameter: CGFloat, title: String = "",
                      tint: NSColor = Theme.text, style: PillStyle = .plain,
                      target: AnyObject, action: Selector) -> NSButton {
    let button = makePillButton("", symbol: symbol, style: style,
                                height: diameter, target: target, action: action)
    let diameter = (button as? PillButton)?.fixedHeight ?? diameter
    button.imagePosition = .imageOnly
    button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: (diameter * ButtonSize.iconRatio / ButtonSize.scale * 1.0).rounded(),
                                                            weight: .semibold)
    button.contentTintColor = tint
    button.layer?.cornerRadius = diameter / 2
    if !title.isEmpty {
        button.toolTip = title
        button.setAccessibilityLabel(title)
    }
    button.widthAnchor.constraint(equalToConstant: diameter).isActive = true
    return button
}

func sizeWorkspaceControl(_ control: NSControl) {
    let target = DesignSystem.workspaceTarget
    guard target > 0 else { return }
    control.translatesAutoresizingMaskIntoConstraints = false
    control.controlSize = .large
    (control as? NSSegmentedControl)?.selectedSegmentBezelColor = Theme.accent
    NSLayoutConstraint.activate([
        control.widthAnchor.constraint(greaterThanOrEqualToConstant: target),
        control.heightAnchor.constraint(greaterThanOrEqualToConstant: target),
    ])
}

// MARK: - Поле ввода со строкой кнопки

enum FormInputFeedback {
    case normal
    case error(String)
    case disabled
}

func setFormInputFeedback(_ field: NSTextField, _ feedback: FormInputFeedback) {
    field.wantsLayer = true
    field.layer?.cornerRadius = DesignSystem.Radius.inset(from: DesignSystem.Radius.card, padding: DesignSystem.Spacing.half)
    switch feedback {
    case .normal:
        field.isEnabled = true
        field.layer?.borderWidth = 0
        field.setAccessibilityHelp(nil)
        field.toolTip = field.placeholderString
    case let .error(message):
        field.isEnabled = true
        field.layer?.borderWidth = 1
        field.layer?.borderColor = Theme.bad.cgColor
        field.setAccessibilityHelp(message)
        field.toolTip = message
    case .disabled:
        field.isEnabled = false
        field.layer?.borderWidth = 0
        field.setAccessibilityHelp(nil)
        field.toolTip = field.placeholderString
    }
}

func configureTextControl(_ field: NSTextField, name: String, placeholder: String?) {
    field.translatesAutoresizingMaskIntoConstraints = false
    field.font = DesignSystem.Text.body.font
    field.focusRingType = .default
    field.placeholderString = placeholder
    field.setAccessibilityLabel(name)
}

func configureFormInput(_ field: NSTextField, name: String, placeholder: String? = nil) {
    configureTextControl(field, name: name, placeholder: placeholder)
    field.bezelStyle = .roundedBezel
    let height = field.heightAnchor.constraint(greaterThanOrEqualToConstant: DesignSystem.ControlSize.compact.rawValue)
    height.priority = .defaultHigh
    height.isActive = true
}

/// Поле с кнопкой справа; Enter тоже отправляет. Используется в заметках,
/// покупках и напоминаниях — единый «скоростной» ввод.
private final class QuickInputCell: NSTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        var box = super.drawingRect(forBounds: rect)
        let line = ceil(cellSize(forBounds: rect).height)
        if line > 0, line < box.height {
            box.origin.y = round(box.midY - line * 0.5)
            box.size.height = line
        }
        return box
    }
}

final class InputRow: NSView {

    let field: NSTextField
    private let actionButton: NSButton?
    var onSubmit: ((String) -> Void)?

    init(placeholder: String, buttonTitle: String? = "Добавить") {
        let textField = NSTextField()
        if InterfaceLayout.active.usesWorkspace {
            let cell = QuickInputCell(textCell: "")
            cell.isEditable = true
            cell.isSelectable = true
            cell.isBezeled = true
            cell.isScrollable = true
            cell.usesSingleLineMode = true
            textField.cell = cell
        }
        configureFormInput(textField, name: placeholder, placeholder: placeholder)
        field = textField
        textField.toolTip = placeholder

        var createdButton: NSButton?
        if let buttonTitle {
            let btn = PillButton(title: buttonTitle, target: nil, action: nil)
            btn.horizontalPadding = InterfaceLayout.active.usesWorkspace ? 14 : 0
            btn.bezelStyle = .regularSquare
            btn.isBordered = false
            btn.wantsLayer = true
            btn.role = .primary
            btn.toolTip = buttonTitle
            btn.setAccessibilityLabel(buttonTitle)
            btn.layer?.cornerRadius = DesignSystem.Radius.control
            btn.layer?.cornerCurve = .continuous
            btn.layer?.backgroundColor = Theme.accentFill.cgColor
            btn.contentTintColor = Theme.accentInk
            btn.font = Theme.text(12, .medium)
            btn.translatesAutoresizingMaskIntoConstraints = false
            createdButton = btn
        }
        actionButton = createdButton

        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let h = heightAnchor.constraint(equalToConstant: max(32, DesignSystem.workspaceTarget))
        h.priority = .defaultHigh
        h.isActive = true

        let row = NSStackView.horizontal(spacing: 8)
        row.addArrangedSubview(textField)
        if let actionButton { row.addArrangedSubview(actionButton) }
        addSubview(row)
        row.pin(to: self)

        /* Высоту поля не фиксируем: системная рамка сама задаёт свою высоту,
           и жёсткие 28 спорили с ней. Кнопку привязываем прямо к полю — тогда
           их верхние и нижние края совпадают, а не «кнопка ниже поля». */
        if let actionButton {
            if InterfaceLayout.active.usesWorkspace {
                sizeWorkspaceControl(actionButton)
                actionButton.font = DesignSystem.Text.body.font
                actionButton.setAccessibilityLabel(actionButton.title)
                actionButton.setContentHuggingPriority(.required, for: .horizontal)
                textField.controlSize = .large
            }
            actionButton.heightAnchor.constraint(equalTo: textField.heightAnchor).isActive = true
            actionButton.centerYAnchor.constraint(equalTo: textField.centerYAnchor).isActive = true
        }
        textField.target = self
        textField.action = #selector(submit)
        actionButton?.target = self
        actionButton?.action = #selector(submit)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    @objc private func submit() {
        let value = field.stringValue
        field.stringValue = ""
        onSubmit?(value)
    }
}

final class GrowingTextInput: NSView, NSTextViewDelegate {
    let editor = ChatPasteTextView()
    private let scroll = NSScrollView()
    private let placeholder: NSTextField
    private var inputHeight: NSLayoutConstraint?
    private var drawsOwnHint = false
    private var measuredWidth: CGFloat = 0
    var onChange: (() -> Void)?
    var onSubmit: (() -> Void)?
    var onCancel: (() -> Bool)?

    var stringValue: String {
        get { editor.string }
        set {
            editor.string = newValue
            updateInputSize()
        }
    }

    init(placeholder title: String, heightPriority: NSLayoutConstraint.Priority = .required) {
        placeholder = makeLabel(title, font: DesignSystem.Text.body.font, color: Theme.textDim)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.focusRingType = .none

        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainerInset = NSSize(width: 4, height: 4)
        editor.drawsBackground = false
        editor.font = DesignSystem.Text.body.font
        editor.textColor = Theme.text
        editor.insertionPointColor = Theme.accent
        editor.focusRingType = .none
        editor.setAccessibilityLabel(title)
        editor.delegate = self

        scroll.documentView = editor
        addSubview(scroll)
        addSubview(placeholder)
        placeholder.setAccessibilityElement(false)
        scroll.pin(to: self)
        NSLayoutConstraint.activate([
            placeholder.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            placeholder.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            placeholder.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
        ])
        inputHeight = heightAnchor.constraint(equalToConstant: 28)
        inputHeight?.priority = heightPriority
        inputHeight?.isActive = true
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        guard measuredWidth != bounds.width else { return }
        measuredWidth = bounds.width
        updateInputSize()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        if window?.firstResponder === editor, isReturn, event.modifierFlags.contains(.command), !editor.hasMarkedText() {
            onSubmit?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    func textDidBeginEditing(_ notification: Notification) { setFocused(true) }
    func textDidEndEditing(_ notification: Notification) { setFocused(false) }

    private func setFocused(_ focused: Bool) {
        wantsLayer = true
        layer?.cornerRadius = DesignSystem.Radius.control
        // Рамку фокуса не рисуем: в ассистенте она выглядела розовой полосой
        // вокруг поля и спорила с карточкой ввода.
        layer?.borderWidth = 0
    }

    func textDidChange(_ notification: Notification) {
        updateInputSize()
        onChange?()
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) { return onCancel?() ?? false }
        guard commandSelector == #selector(NSResponder.insertNewline(_:)), !textView.hasMarkedText() else { return false }
        let modifiers = NSApp.currentEvent?.modifierFlags ?? []
        if modifiers.contains(.shift) && !modifiers.contains(.command) { return false }
        onSubmit?()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if drawsOwnHint && editor.string.isEmpty {
            let client = NSRect(x: 8, y: bounds.maxY - 26, width: bounds.width - 16, height: 22)
            Pistachio.drawText(placeholder.stringValue, in: client, font: Pistachio.font(16), ink: Pistachio.muted)
        }
    }

    private func updateInputSize() {
        placeholder.isHidden = drawsOwnHint || !editor.string.isEmpty
        if drawsOwnHint { needsDisplay = true }
        guard let layout = editor.layoutManager, let container = editor.textContainer else { return }
        layout.ensureLayout(for: container)
        let contentHeight = max(layout.usedRect(for: container).maxY, layout.extraLineFragmentRect.maxY)
        inputHeight?.constant = min(116, max(28, ceil(contentHeight + 8)))
    }
}

extension GrowingTextInput {
    func styleForPistachio() {
        editor.font = Pistachio.font(16)
        editor.textColor = Pistachio.ink
        editor.insertionPointColor = Pistachio.green
        editor.textContainerInset = NSSize(width: 8, height: 5)
        drawsOwnHint = true
        placeholder.isHidden = true
        needsDisplay = true
    }
}

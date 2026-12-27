import AppKit

// MARK: - Карточка

/// Панель-контейнер: заголовок с иконкой в плитке, содержимое и необязательный
/// элемент справа от заголовка (значение, переключатель, кнопка).
final class CardView: NSView {

    let content = NSStackView.vertical(spacing: DesignSystem.Spacing.medium, alignment: .leading)
    let headerRow = NSStackView.horizontal(spacing: DesignSystem.Spacing.small)
    /// Заголовок карточки (для поиска по ним).
    let title: String?
    private let hoverAccent = CALayer()
    /// Мягкое пятно света, которое ходит за курсором по поверхности карточки.
    private let hoverGlow = CAGradientLayer()
    private let symbolName: String?
    /// Цвет виджета (экран «Виджеты»): карточка залита им целиком, как виджет iPhone.
    private var widgetTint: NSColor?
    private var widgetLight: Bool?
    /// Основа карточки: шапка, содержимое и распорки по краям.
    private var outer: NSStackView!
    /// Элемент справа от заголовка (состояние, счётчик).
    private let accessoryView: NSView?

    init(title: String? = nil, symbol: String? = nil,
         tint: NSColor = Theme.accent, accessory: NSView? = nil) {
        self.title = title
        self.symbolName = symbol
        self.accessoryView = accessory
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        styleAsCard()
        hoverAccent.cornerRadius = Theme.radius
        hoverAccent.cornerCurve = .continuous
        hoverAccent.borderWidth = 1
        hoverAccent.borderColor = Theme.accent.withAlphaComponent(0.55).cgColor
        hoverAccent.opacity = 0

        hoverGlow.type = .radial
        hoverGlow.startPoint = CGPoint(x: 0.5, y: 0.5)
        hoverGlow.endPoint = CGPoint(x: 1, y: 1)
        hoverGlow.colors = [
            Theme.accent.withAlphaComponent(Theme.isLight ? 0.10 : 0.17).cgColor,
            Theme.accent.withAlphaComponent(Theme.isLight ? 0.035 : 0.055).cgColor,
            NSColor.clear.cgColor,
        ]
        hoverGlow.locations = [0, 0.55, 1]
        hoverGlow.opacity = 0

        outer = NSStackView.vertical(spacing: DesignSystem.Spacing.medium, alignment: .leading)
        addSubview(outer)
        let padding = DesignSystem.Spacing.control
        outer.pin(to: self, insets: .init(top: padding, left: padding, bottom: padding, right: padding))

        if let title {
            if let symbol {
                headerRow.addArrangedSubview(makeSymbol(symbol, size: 14, color: tint))
            }
            headerRow.addArrangedSubview(makeLabel(title, font: DesignSystem.Text.heading.font))
            headerRow.addArrangedSubview(NSView())
            if let accessory { headerRow.addArrangedSubview(accessory) }
            outer.addArrangedSubview(headerRow)
            headerRow.widthAnchor.constraint(equalTo: outer.widthAnchor).isActive = true
        }

        // Вертикальное центрирование содержимого: две гибкие распорки с очень
        // низким приоритетом сжатия делят лишнюю высоту поровну, и контент
        // встаёт по центру, а не липнет к верхнему краю (иначе у низких карточек
        // оставалась пустота внизу и сетка выглядела «съехавшей»).
        let topFlex = makeFlexSpacer()
        topFlex.identifier = NSUserInterfaceItemIdentifier("card-top-flex")
        let bottomFlex = makeFlexSpacer()
        bottomFlex.identifier = NSUserInterfaceItemIdentifier("card-bottom-flex")
        outer.addArrangedSubview(topFlex)
        outer.addArrangedSubview(content)
        outer.addArrangedSubview(bottomFlex)
        content.widthAnchor.constraint(equalTo: outer.widthAnchor).isActive = true
        layer?.addSublayer(hoverGlow)
        layer?.addSublayer(hoverAccent)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    /// Виджет на матовой поверхности выбранного цвета.
    func applyWidgetLook(tint: NSColor) {
        widgetTint = tint
        widgetLight = nil
        // Заголовок как у виджетов iPhone: маленький значок и название, без плитки и капса.
        if let title, headerRow.arrangedSubviews.count >= 2 {
            let old = headerRow.arrangedSubviews
            let icon = symbolName.map { makeSymbol($0, size: DesignSystem.IconSize.inline, color: tint) }
            let name = makeLabel(title, font: Theme.rounded(13.5, .semibold), color: tint)
            name.identifier = NSUserInterfaceItemIdentifier("widget-title")
            icon?.identifier = NSUserInterfaceItemIdentifier("widget-icon")
            let firstKept = symbolName == nil ? 1 : 2
            for view in old.prefix(firstKept) { view.removeFromSuperview() }
            headerRow.spacing = 6
            if let icon { headerRow.insertArrangedSubview(icon, at: 0) }
            headerRow.insertArrangedSubview(name, at: icon == nil ? 0 : 1)
        }
        refreshWidgetColors()
    }

    /// Вид приборной панели: плоская пластина, волосяная рамка, капс-заголовок
    /// и линия под ним. Ни стекла, ни теней, ни заливок — внимание держат
    /// цифры и текст, а не поверхность.
    func applyInstrumentLook() {
        widgetTint = nil
        styleAsCard()
        outer.spacing = 12
        content.spacing = 10
        // Содержимое — сверху под линией, как показания прибора.
        for view in outer.arrangedSubviews {
            let id = view.identifier?.rawValue
            if id == "card-top-flex" || id == "card-bottom-flex" { view.removeFromSuperview() }
        }
        guard let title else { return }
        headerRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        headerRow.spacing = 8
        headerRow.addArrangedSubview(makeLabel(title, font: DesignSystem.Text.heading.font))
        headerRow.addArrangedSubview(NSView())
        if let accessoryView { headerRow.addArrangedSubview(accessoryView) }

    }

    /// Цвета виджета под текущую тему (светлую или тёмную).
    private func refreshWidgetColors() {
        guard widgetTint != nil, widgetLight != Theme.isLight else { return }
        let light = Theme.isLight
        widgetLight = light
        layer?.backgroundColor = Theme.widgetSurface.cgColor
        layer?.borderColor = Theme.hairline.cgColor
        // Значок и название — приглушённым текстом, как подписи виджетов iPhone.
        for view in headerRow.arrangedSubviews {
            if view.identifier?.rawValue == "widget-title" { (view as? NSTextField)?.textColor = Theme.textDim }
            if view.identifier?.rawValue == "widget-icon" { (view as? NSImageView)?.contentTintColor = Theme.textDim }
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hoverAccent.frame = bounds
        hoverAccent.cornerRadius = layer?.cornerRadius ?? Theme.radius
        hoverGlow.frame = bounds
        CATransaction.commit()
        refreshWidgetColors()
    }

    /// Подсветка при поиске: рисует мягкую цветную рамку вокруг карточки.
    func setSearchHighlight(_ on: Bool) {
        layer?.borderWidth = on ? 2 : 1
        layer?.borderColor = (on ? Theme.accent.withAlphaComponent(0.7) : Theme.hairline).cgColor
    }

    private var tracking: NSTrackingArea?

    /// Наведение на карточку: по нему показываем уголок изменения размера.
    var onHoverChange: ((Bool) -> Void)?

    /// Плитки экрана «Виджеты» тянутся сами: у них свой редактор размера.
    var managesOwnResize = false

    /// Идентификатор для запоминания высоты (экран + название карточки).
    var resizeID: String? {
        didSet {
            installResizeHandle()
            applySavedHeight()
        }
    }

    private var heightLimit: NSLayoutConstraint?
    private var cardHandle: TileResizeHandle?
    private var resizeStartHeight: CGFloat = 0
    private var resizeDy: CGFloat = 0

    /// Уголок виден только при наведении: в спокойном виде карточка чистая.
    private func installResizeHandle() {
        guard cardHandle == nil, resizeID != nil else { return }
        let handle = TileResizeHandle()
        handle.translatesAutoresizingMaskIntoConstraints = false
        handle.isHidden = true
        handle.toolTip = "Потяните вниз или вверх, чтобы изменить высоту"
        addSubview(handle)
        NSLayoutConstraint.activate([
            handle.widthAnchor.constraint(equalToConstant: 24),
            handle.heightAnchor.constraint(equalToConstant: 24),
            handle.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3),
            handle.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
        ])
        handle.onBegin = { [weak self] in
            guard let self else { return }
            self.resizeStartHeight = self.frame.height
            self.resizeDy = 0
            if self.heightLimit == nil {
                let constraint = self.heightAnchor.constraint(equalToConstant: self.frame.height)
                constraint.isActive = true
                self.heightLimit = constraint
            }
        }
        handle.onDrag = { [weak self] _, dy in
            guard let self else { return }
            self.resizeDy += dy
            // Тянем вниз (dy отрицательный) — карточка выше.
            let target = max(90, self.resizeStartHeight - self.resizeDy)
            self.heightLimit?.constant = target
        }
        handle.onEnd = { [weak self] in
            guard let self else { return }
            let height = max(90, self.frame.height)
            self.heightLimit?.constant = height
            if let id = self.resizeID {
                UserDefaults.standard.set(Double(height), forKey: "nora_card_height_\(id)")
            }
        }
        cardHandle = handle
        onHoverChange = { [weak self] hovering in
            self?.cardHandle?.isHidden = !hovering
        }
    }

    /// Возвращает высоту, которую человек задал раньше.
    private func applySavedHeight() {
        guard let id = resizeID,
              let saved = UserDefaults.standard.object(forKey: "nora_card_height_\(id)") as? Double,
              saved >= 90 else { return }
        let constraint = heightAnchor.constraint(equalToConstant: CGFloat(saved))
        constraint.priority = .required
        constraint.isActive = true
        heightLimit = constraint
    }

    /// Карточка откликается на наведение: кромка стекла становится ярче,
    /// по поверхности ходит мягкое пятно света, а иконка заголовка слегка
    /// подпрыгивает — один раз, без циклических анимаций.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        setHovered(resetHoverTracking(&tracking, moved: true))
    }

    override func mouseEntered(with event: NSEvent) {
        moveGlow(to: convert(event.locationInWindow, from: nil))
        setHovered(true)
    }

    override func mouseExited(with event: NSEvent) { setHovered(false) }

    override func mouseMoved(with event: NSEvent) {
        guard hovered else { return }
        moveGlow(to: convert(event.locationInWindow, from: nil))
    }

    /// Пятно света следует за курсором: центр радиального градиента — точка мыши.
    private func moveGlow(to point: CGPoint) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let radius: CGFloat = 190
        hoverGlow.startPoint = CGPoint(x: point.x / bounds.width, y: point.y / bounds.height)
        hoverGlow.endPoint = CGPoint(x: (point.x + radius) / bounds.width,
                                     y: (point.y + radius) / bounds.height)
        CATransaction.commit()
    }

    /// Иконка заголовка «кивает» на наведении: короткий подскок с мягкой посадкой.
    private func popHeaderIcon() {
        guard !Motion.off,
              let icon = headerRow.arrangedSubviews.first(where: { $0 is NSImageView }) as? NSImageView else { return }
        icon.wantsLayer = true
        guard let layer = icon.layer else { return }
        let pop = CAKeyframeAnimation(keyPath: "transform.scale")
        pop.values = [1, 1.16, 0.98, 1]
        pop.keyTimes = [0, 0.38, 0.72, 1]
        pop.duration = 0.34
        pop.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.85, 0.30, 1.00)
        layer.add(pop, forKey: "hoverPop")
    }

    private var hovered = false
    private func setHovered(_ on: Bool) {
        guard on != hovered else { return }
        hovered = on
        CATransaction.begin()
        CATransaction.setAnimationDuration(Motion.off ? 0 : 0.16)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        hoverAccent.opacity = on ? 1 : 0
        // На цветных виджетах пятно мешало бы заливке — там остаются рамка и иконка.
        hoverGlow.opacity = on && widgetTint == nil ? 1 : 0
        CATransaction.commit()
        if on { popHeaderIcon() }
        onHoverChange?(on)
    }
}

// MARK: - Пустое состояние

/// Заглушка вместо пустого списка: иконка в круге, заголовок и пояснение.
final class EmptyStateView: NSView {

    private let titleLabel: NSTextField
    private let noteLabel: NSTextField

    init(symbol: String, title: String, note: String, action: NSButton? = nil) {
        titleLabel = makeLabel(title, font: DesignSystem.Text.heading.font, color: Theme.text, align: .center)
        noteLabel = FlowLabel(wrappingLabelWithString: note)
        noteLabel.font = DesignSystem.Text.body.font
        noteLabel.textColor = Theme.textDim
        noteLabel.alignment = .center
        noteLabel.translatesAutoresizingMaskIntoConstraints = false
        noteLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let circle = NSView()
        circle.translatesAutoresizingMaskIntoConstraints = false
        circle.wantsLayer = true
        circle.layer?.cornerRadius = DesignSystem.Radius.capsule(height: 48)
        circle.layer?.backgroundColor = Theme.selectionTint(0.10).cgColor


        let icon = makeSymbol(symbol, size: 20, weight: .regular, color: Theme.accent)
        circle.addSubview(icon)
        circle.setAccessibilityElement(false)
        icon.setAccessibilityElement(false)

        let stack = NSStackView.vertical(spacing: DesignSystem.Spacing.small, alignment: .centerX)
        stack.addArrangedSubview(circle)
        stack.addArrangedSubview(titleLabel)
        stack.addArrangedSubview(noteLabel)
        if let action { stack.addArrangedSubview(action) }
        addSubview(stack)

        let noteWidth = noteLabel.widthAnchor.constraint(equalToConstant: 320)
        noteWidth.priority = .defaultHigh
        noteWidth.isActive = true
        NSLayoutConstraint.activate([
            circle.widthAnchor.constraint(equalToConstant: 48),
            circle.heightAnchor.constraint(equalToConstant: 48),
            icon.centerXAnchor.constraint(equalTo: circle.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: circle.centerYAnchor),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: DesignSystem.Spacing.control),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -DesignSystem.Spacing.control),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: DesignSystem.Spacing.control),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -DesignSystem.Spacing.control),
            noteLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 320),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func setText(_ title: String, note: String) {
        titleLabel.stringValue = title
        noteLabel.stringValue = note
    }
}

// MARK: - Строка настроек

/// Строка списка настроек: иконка в плитке, название, пояснение и шеврон.
/// Кликабельна целиком — как в системных панелях.
final class SettingsRowView: NSView {

    private let titleLabel: NSTextField
    private let subtitleLabel: NSTextField
    private var hovering = false { didSet { apply() } }
    private var tracking: NSTrackingArea?
    private let handler: () -> Void

    init(symbol: String, title: String, subtitle: String = "",
         tint: NSColor = Theme.accent, action: @escaping () -> Void) {
        titleLabel = makeLabel(title, font: Theme.text(12.5, .medium))
        subtitleLabel = makeLabel(subtitle, font: Theme.text(11), color: Theme.textMuted)
        handler = action

        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous

        let icon = makeIconChip(symbol, box: 28, iconSize: 12, tint: tint)
        let chevron = makeSymbol("chevron.right", size: 10, weight: .semibold, color: Theme.textFaint)
        toolTip = subtitle.isEmpty ? title : title + " — " + subtitle
        setAccessibilityLabel(title)

        let textStack = NSStackView.vertical(spacing: 2, alignment: .leading)
        textStack.addArrangedSubview(titleLabel)
        if !subtitle.isEmpty { textStack.addArrangedSubview(subtitleLabel) }

        let row = NSStackView.horizontal(spacing: 12)
        row.addArrangedSubview(icon)
        row.addArrangedSubview(textStack)
        row.addArrangedSubview(NSView())
        row.addArrangedSubview(chevron)
        addSubview(row)
        row.pin(to: self, insets: NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12))
        heightAnchor.constraint(greaterThanOrEqualToConstant: 46).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        let inside = resetHoverTracking(&tracking)
        if inside != hovering { hovering = inside }
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseUp(with event: NSEvent) { handler() }

    func setValue(_ text: String) { subtitleLabel.stringValue = text }

    private func apply() {
        layer?.backgroundColor = hovering ? Theme.rowHover.cgColor : NSColor.clear.cgColor
    }
}

// MARK: - Компактная строка списка

/// Универсальная строка списка: ведущий элемент (флажок/иконка/точка),
/// заголовок с подписью и блок действий справа. При наведении подсвечивается.
/// Единый вид для заметок, покупок, дел, таймеров, напоминаний и новостей.
final class ListRowView: NSView {

    let titleLabel: NSTextField
    let subtitleLabel: NSTextField
    /// Сюда вызывающий складывает кнопки-действия справа.
    let trailing = NSStackView.horizontal(spacing: DesignSystem.Spacing.small)
    /// Нажатие по самой строке (не по кнопкам).
    var onTap: (() -> Void)?

    private var hovering = false { didSet { apply() } }
    private var tracking: NSTrackingArea?

    init(title: String, subtitle: String = "", leading: NSView? = nil) {
        titleLabel = makeLabel(title, font: DesignSystem.Text.body.font, color: Theme.text)
        titleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel = makeLabel(subtitle, font: DesignSystem.Text.caption.font, color: Theme.textDim)
        subtitleLabel.lineBreakMode = .byTruncatingTail

        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = DesignSystem.Radius.control
        layer?.cornerCurve = .continuous

        let text = NSStackView.vertical(spacing: 1, alignment: .leading)
        text.addArrangedSubview(titleLabel)
        text.addArrangedSubview(subtitleLabel)
        subtitleLabel.isHidden = subtitle.isEmpty

        let row = NSStackView.horizontal(spacing: DesignSystem.Spacing.small)
        row.alignment = .centerY
        if let leading { row.addArrangedSubview(leading) }
        row.addArrangedSubview(text)
        row.addArrangedSubview(NSView())
        trailing.alignment = .centerY
        row.addArrangedSubview(trailing)

        addSubview(row)
        let padding = DesignSystem.Spacing.small
        row.pin(to: self, insets: .init(top: padding, left: padding, bottom: padding, right: padding))
        heightAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func setSubtitle(_ text: String) {
        subtitleLabel.stringValue = text
        subtitleLabel.isHidden = text.isEmpty
    }

    /// Зачёркивание заголовка — для выполненных пунктов.
    func setDone(_ done: Bool) {
        let attr = NSAttributedString(string: titleLabel.stringValue, attributes: [
            .font: DesignSystem.Text.body.font,
            .foregroundColor: done ? Theme.textMuted : Theme.text,
            .strikethroughStyle: done ? NSUnderlineStyle.single.rawValue : 0,
        ])
        titleLabel.attributedStringValue = attr
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        let inside = resetHoverTracking(&tracking)
        if inside != hovering { hovering = inside }
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseUp(with event: NSEvent) { onTap?() }

    private func apply() {
        layer?.backgroundColor = hovering ? Theme.rowHover.cgColor : NSColor.clear.cgColor
    }
}

/// Маленькая цветная точка для строк списка (приоритет, статус).
func makeDot(_ color: NSColor, size: CGFloat = 8) -> NSView {
    let v = NSView()
    v.translatesAutoresizingMaskIntoConstraints = false
    v.wantsLayer = true
    v.layer?.cornerRadius = size / 2
    v.layer?.backgroundColor = color.cgColor
    NSLayoutConstraint.activate([
        v.widthAnchor.constraint(equalToConstant: size),
        v.heightAnchor.constraint(equalToConstant: size),
    ])
    return v
}

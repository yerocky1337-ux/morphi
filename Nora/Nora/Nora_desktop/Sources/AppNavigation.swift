import AppKit

// MARK: - Разделы

// MARK: - Градиентная плитка

/// Прямоугольник с акцентным градиентом — логотип, обложка, кнопка-акцент.
final class GradientTile: NSView {

    private let gradient = CAGradientLayer()
    private let highlight = CAGradientLayer()

    init(radius: CGFloat = 12,
         colors: [NSColor] = [Theme.accent, Theme.accentAlt],
         diagonal: Bool = true) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        let palette = colors.isEmpty ? [Theme.accent, Theme.accentAlt] : colors
        gradient.colors = (palette.count == 1 ? [palette[0], palette[0]] : palette).map { $0.cgColor }
        gradient.startPoint = diagonal ? CGPoint(x: 0, y: 0) : CGPoint(x: 0, y: 0.5)
        gradient.endPoint = diagonal ? CGPoint(x: 1, y: 1) : CGPoint(x: 1, y: 0.5)
        layer?.insertSublayer(gradient, at: 0)

        // Мягкий блик сверху слева — «стеклянный» объём.
        highlight.colors = [NSColor.white.withAlphaComponent(0.035).cgColor, NSColor.clear.cgColor]
        highlight.startPoint = CGPoint(x: 0, y: 0)
        highlight.endPoint = CGPoint(x: 0.7, y: 1)
        layer?.insertSublayer(highlight, at: 1)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        highlight.frame = bounds
        CATransaction.commit()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }
}

// MARK: - Сайдбар

/// Пункт навигации с иконкой, названием и маркером выбора.
final class SidebarItemView: NSView {
    let symbolName: String
    let title: String
    let index: Int

    var isSelected = false { didSet { if oldValue != isSelected { apply() } } }
    private var isHovering = false { didSet { if oldValue != isHovering { apply() } } }

    /// Сбрасывает подсветку от наведения (курсор ушёл/потеряли фокус).
    func clearHover() { isHovering = false }
    private let iconView: NSImageView
    private let titleLabel: NSTextField
    /// Маркер выбранного раздела.
    private let indicator = NSView()
    /// Пружинящие отступы: в свёрнутом режиме держат значок по центру.
    private let leadingSpace = NSView()
    private let trailingSpace = NSView()
    /// Ширина иконки: меняется при сворачивании, чтобы значки не мельчали.
    private var iconWidth: NSLayoutConstraint!
    /// Отступы строки: в свёрнутом режиме делаем их симметричными,
    /// чтобы значок стоял ровно по центру колонки.
    private var rowLeading: NSLayoutConstraint!
    private var rowTrailing: NSLayoutConstraint!
    private let row = NSStackView.horizontal(spacing: 12)
    private var tracking: NSTrackingArea?
    private var action: ((Int) -> Void)?

    /// Перетаскивание для смены порядка: колбэк получает точку в координатах окна.
    var onDrag: ((NSPoint) -> Void)?
    var onDragEnd: (() -> Void)?
    /// Долгое нажатие или «Изменить порядок» в меню — режим правки, как у виджетов iPhone.
    var onEditRequest: (() -> Void)?
    var onFavorite: (() -> Void)?
    var isFavorite = false
    /// В режиме правки щелчок раздел не открывает — только перетаскивание.
    var editing = false
    private var dragStart: NSPoint?
    private var didDrag = false
    private var holdTimer: Timer?

    init(index: Int, symbol: String, title: String, action: @escaping (Int) -> Void) {
        self.index = index
        self.symbolName = symbol
        self.title = title

        iconView = makeSymbol(symbol, size: DesignSystem.IconSize.sidebar, weight: .medium, color: Theme.textDim)
        titleLabel = makeLabel(title, font: Theme.text(13, .medium), color: Theme.textDim)
        super.init(frame: .zero)
        // Свой значок вкладки (из набора или картинка), если выбран.
        let custom = SidebarStyle.image(for: index, standard: symbol)
        iconView.image = custom.image
        iconTemplate = custom.template
        iconView.imageScaling = .scaleProportionallyUpOrDown

        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = Theme.radiusSmall
        layer?.cornerCurve = .continuous


        indicator.translatesAutoresizingMaskIntoConstraints = false
        indicator.wantsLayer = true
        indicator.layer?.cornerRadius = 2
        indicator.layer?.backgroundColor = Theme.accent.cgColor
        addSubview(indicator)

        let row = self.row
        row.addArrangedSubview(leadingSpace)
        row.addArrangedSubview(iconView)
        row.addArrangedSubview(titleLabel)
        row.addArrangedSubview(trailingSpace)
        leadingSpace.isHidden = true
        trailingSpace.isHidden = true
        addSubview(row)

        rowLeading = row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14)
        rowTrailing = row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)
        iconWidth = iconView.widthAnchor.constraint(equalToConstant: DesignSystem.IconSize.sidebarSlot)
        // В свёрнутой панели пустые края слева и справа от значка равны — значок ровно по центру.
        equalSides = leadingSpace.widthAnchor.constraint(equalTo: trailingSpace.widthAnchor)
        NSLayoutConstraint.activate([
            rowLeading,
            rowTrailing,
            // Высота строки включает значок и два равных отступа.
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconWidth,
            iconView.heightAnchor.constraint(equalToConstant: DesignSystem.IconSize.sidebarSlot),
            heightAnchor.constraint(equalToConstant: InterfaceLayout.active == .studio ? 38 : (InterfaceLayout.active.usesWorkspace ? 44 : 32)),
            indicator.widthAnchor.constraint(equalToConstant: 3),
            indicator.heightAnchor.constraint(equalToConstant: 14),
            indicator.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            indicator.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        // Значок не сжимается и не растягивается: размер задаёт только рамка 20×20.
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        iconView.setContentCompressionResistancePriority(.required, for: .horizontal)
        iconView.setContentHuggingPriority(.required, for: .vertical)
        iconView.setContentCompressionResistancePriority(.required, for: .vertical)

        self.action = action
        // Подсказка — только у свёрнутой панели: в развёрнутой название и так видно,
        // и подсказка всплывала поверх соседнего пункта.
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        apply()
    }

    override func accessibilityLabel() -> String? { titleLabel.stringValue }

    private var constraintTargets: [NSLayoutConstraint] = []
    private var equalSides: NSLayoutConstraint!
    /// Для проверки раскладки: значок и название пункта.
    var iconForCheck: NSView? { iconView }
    var titleForCheck: String { titleLabel.stringValue }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        setKeyboardFocus(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        setKeyboardFocus(false)
        return true
    }

    override func keyDown(with event: NSEvent) {
        if [" ", "\r"].contains(event.charactersIgnoringModifiers ?? ""), accessibilityPerformPress() { return }
        super.keyDown(with: event)
    }

    override func accessibilityPerformPress() -> Bool {
        guard !editing else { return false }
        action?(index)
        return true
    }

    private func setKeyboardFocus(_ focused: Bool) {
        layer?.borderWidth = focused ? 1.5 : 0
        layer?.borderColor = Theme.textDim.cgColor
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        let inside = resetHoverTracking(&tracking)
        if inside != isHovering { isHovering = inside }
    }

    override func mouseEntered(with event: NSEvent) { isHovering = true }
    override func mouseExited(with event: NSEvent) { isHovering = false }

    override func mouseDown(with event: NSEvent) {
        dragStart = event.locationInWindow
        didDrag = false
        // Подержали 0,5 с не сдвигая — режим правки (разделы покачиваются).
        holdTimer?.invalidate()
        if !editing {
            holdTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
                guard let self, !self.didDrag, self.dragStart != nil else { return }
                self.onEditRequest?()
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let dx = event.locationInWindow.x - start.x
        let dy = event.locationInWindow.y - start.y
        if !didDrag && hypot(dx, dy) > 4 {
            didDrag = true
            holdTimer?.invalidate()
        }
        if didDrag { onDrag?(event.locationInWindow) }
    }

    override func mouseUp(with event: NSEvent) {
        holdTimer?.invalidate()
        if didDrag {
            onDragEnd?()
        } else if !editing {
            action?(index)
        }
        dragStart = nil
        didDrag = false
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        if onFavorite != nil {
            let favorite = NSMenuItem(title: isFavorite ? "Убрать из избранного" : "Добавить в избранное",
                                      action: #selector(toggleFavorite), keyEquivalent: "")
            favorite.target = self
            menu.addItem(favorite)
            menu.addItem(.separator())
        }
        let icon = NSMenuItem(title: "Сменить значок…", action: #selector(changeIcon), keyEquivalent: "")
        icon.target = self
        menu.addItem(icon)
        let colors = NSMenuItem(title: "Цвет значков и подписей", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for option in SidebarStyle.colors {
            let entry = NSMenuItem(title: option.title, action: #selector(pickColor(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = option.key
            entry.state = SidebarStyle.colorKey == option.key ? .on : .off
            sub.addItem(entry)
        }
        let own = NSMenuItem(title: "Свой цвет…", action: #selector(customColor), keyEquivalent: "")
        own.target = self
        own.state = SidebarStyle.colorKey.hasPrefix("#") ? .on : .off
        sub.addItem(own)
        colors.submenu = sub
        menu.addItem(colors)
        menu.addItem(.separator())
        let item = NSMenuItem(title: "Изменить порядок разделов", action: #selector(requestEdit), keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return menu
    }

    @objc private func requestEdit() { onEditRequest?() }
    @objc private func toggleFavorite() { onFavorite?() }

    @objc private func changeIcon() { SidebarStyle.showPicker(for: index, relativeTo: self) }

    @objc private func pickColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        SidebarStyle.colorKey = key
    }

    @objc private func customColor() {
        let panel = NSColorPanel.shared
        panel.showsAlpha = false
        panel.color = SidebarStyle.tint ?? Theme.textDim
        panel.setTarget(self)
        panel.setAction(#selector(colorPanelChanged(_:)))
        panel.makeKeyAndOrderFront(nil)
    }

    @objc private func colorPanelChanged(_ sender: NSColorPanel) {
        SidebarStyle.colorKey = "#" + ChatColors.hex(sender.color)
    }

    /// Символ перекрашивается цветом меню; своя картинка остаётся как есть.
    private var iconTemplate = true

    /// Свёрнутый режим: только значок, название скрыто.
    func setCompact(_ on: Bool) {
        titleLabel.isHidden = on
        if on, let key = WorkspaceNavigation.directShortcutKeys[index] {
            let binding = ShortcutCatalog.keyString(key, modifiers: [.command, .option])
            toolTip = "\(titleLabel.stringValue) (\(binding))"
        } else {
            toolTip = on ? titleLabel.stringValue : nil
        }
        leadingSpace.isHidden = !on
        trailingSpace.isHidden = !on
        /* Свёрнутый вид убирает только текст: значок остаётся того же размера.
           Промежутки строки в колонке значков не нужны — со spacing 12 строка
           становилась шире пункта, ограничение ширины значка ломалось, и он
           сжимался (20 pt по ширине превращались в 6). Отступы делаем
           симметричными, чтобы значок стоял ровно по центру. */
        iconWidth.constant = DesignSystem.IconSize.sidebarSlot
        equalSides.isActive = on
        row.spacing = on ? 0 : 12
        rowLeading.constant = on ? 7 : 14
        rowTrailing.constant = on ? -7 : -12
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: DesignSystem.IconSize.sidebar, weight: .medium)
        iconView.needsDisplay = true
    }

    private func apply() {
        let fill: NSColor
        let tint = DesignSystem.sidebarInk(SidebarStyle.tint, tint: Theme.customSidebar ?? Theme.sidebarTop)
        let iconColor: NSColor
        let titleColor: NSColor

        if isSelected {
            fill = Theme.rowSelection
            iconColor = Theme.accent
            titleColor = Theme.text
        } else if isHovering {
            fill = Theme.rowHover
            iconColor = tint
            titleColor = tint
        } else {
            fill = NSColor.clear
            // Иконка светлее textMuted: на ярком/прозрачном фоне иначе
            // «терялась» и выглядела пустым квадратом. Цвет можно выбрать свой.
            iconColor = tint
            titleColor = tint
        }

        CATransaction.begin()
        CATransaction.setDisableActions(Motion.off)
        CATransaction.setAnimationDuration(DesignSystem.duration)
        layer?.backgroundColor = fill.cgColor
        CATransaction.commit()
        titleLabel.font = Theme.text(13, isSelected ? .semibold : .medium)
        setAccessibilityValue(isSelected ? "Выбрано" : "")
        indicator.isHidden = !isSelected
        iconView.contentTintColor = iconTemplate ? iconColor : nil
        titleLabel.textColor = titleColor
    }
}

/// Левая колонка: логотип, сгруппированная навигация и состояние системы.
final class SidebarView: NSView {

    static let expandedWidth: CGFloat = 218
    static let compactWidth: CGFloat = 76

    private var items: [SidebarItemView] = []
    private var knownSections: [NoraSection] = []
    private let interfaceLayout: InterfaceLayout?
    private let navigationState: SidebarNavigationState
    private var selectedScreen = 0

    var visibleScreens: [Int] { nav.arrangedSubviews.compactMap { ($0 as? SidebarItemView)?.index } }
    var keyboardScreens: [Int] {
        guard let interfaceLayout, interfaceLayout.usesWorkspace, !editing else { return visibleScreens }
        let order = items.map(\.index)
        let pinned = navigationState.favorites.filter { order.contains($0) }
        return pinned + WorkspaceNavigation.SidebarGroup.allCases.flatMap { group in
            order.filter { group.screens(for: interfaceLayout).contains($0) && !pinned.contains($0) }
        }
    }

    private let nav = NSStackView.vertical(spacing: 2, alignment: .leading)
    private let onSelect: (Int) -> Void
    private let statusLabel = makeLabel("система в норме", font: Theme.text(11.5, .medium), color: Theme.textDim)
    private let statusDot = NSView()
    private let footerNote = makeLabel("", font: DesignSystem.Text.caption.font, color: Theme.textDim)
    private let nameLabel = makeLabel("Nora", font: Theme.text(20, .semibold), color: Theme.text)
    private let tagLabel = makeLabel("", font: DesignSystem.Text.caption.font, color: Theme.textDim)
    private let nameStack = NSStackView.vertical(spacing: 0, alignment: .leading)
    private let collapseButton = NSButton()
    /// Логотип — выбранная в «Оформлении» иконка приложения.
    private let logo = NSImageView()
    private var isCompact = false
    private let accountChip: AccountChipView
    private let footerRow = NSStackView.horizontal(spacing: 4)
    /// Переключение свёрнутого режима ведёт окно: у него ширина панели.
    var onToggleCompact: (() -> Void)?

    /* Раньше сайдбар рисовал собственный непрозрачный градиент, нижний
       конец которого почти чёрный (RGB 7,9,16) — из-за него левый край
       в полноэкранном режиме читался чёрной полосой. Теперь панель
       прозрачна: виден общий фон окна, а лёгкое затемнение даёт слой
       sidebarScrim. */
    override var isOpaque: Bool { false }

    init(sections: [NoraSection]? = nil, navigationState: SidebarNavigationState? = nil,
         showsProfile: Bool = true, interfaceLayout: InterfaceLayout? = nil, onSelect: @escaping (Int) -> Void) {
        self.onSelect = onSelect
        self.interfaceLayout = interfaceLayout
        self.navigationState = navigationState ?? SidebarNavigationState(layout: interfaceLayout ?? .active)
        accountChip = AccountChipView(showsProfile: showsProfile)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        // ─── Логотип: та же иконка, что в Доке ───
        logo.translatesAutoresizingMaskIntoConstraints = false
        logo.imageScaling = .scaleProportionallyUpOrDown
        logo.image = showsProfile ? AppIcons.current(size: 36, plain: true)
                                  : NSImage(compatSymbol: "sparkles", accessibilityDescription: nil)
        logo.setAccessibilityLabel("Nora")
        NSLayoutConstraint.activate([
            logo.widthAnchor.constraint(equalToConstant: 36),
            logo.heightAnchor.constraint(equalToConstant: 36),
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(appIconChanged),
                                               name: .noraAppIconChanged, object: nil)

        // Версия берётся из бандла — в подписи всегда актуальная.
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        tagLabel.stringValue = "Версия \(appVersion)"
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        nameStack.addArrangedSubview(nameLabel)
        nameStack.addArrangedSubview(tagLabel)

        let head = NSStackView.horizontal(spacing: DesignSystem.Spacing.medium)
        if (interfaceLayout ?? .active) == .studio {
            nameLabel.stringValue = "Нора"
            tagLabel.isHidden = true
        } else if #available(macOS 15, *), (interfaceLayout ?? .active).usesWorkspace {
            nameLabel.stringValue = "Нора"
            head.wantsLayer = true
            head.layer?.backgroundColor = DesignSystem.surface.resolve(Theme.isLight).cgColor
            head.layer?.cornerRadius = NoraUI.Radius.panel
            head.layer?.cornerCurve = .continuous
            head.edgeInsets = NSEdgeInsets(top: DesignSystem.Spacing.small, left: DesignSystem.Spacing.half,
                                           bottom: DesignSystem.Spacing.small, right: DesignSystem.Spacing.half)
        }
        head.addArrangedSubview(logo)
        head.addArrangedSubview(nameStack)
        addSubview(head)

        // ─── Навигация (в прокрутке: разделов может быть много) ───
        let navHost = FlippedContainerView()
        navHost.translatesAutoresizingMaskIntoConstraints = false
        let navScroll = NSScrollView()
        navScroll.translatesAutoresizingMaskIntoConstraints = false
        navScroll.drawsBackground = false
        navScroll.hasVerticalScroller = true
        navScroll.autohidesScrollers = true
        navScroll.documentView = navHost
        navHost.addSubview(nav)
        addSubview(navScroll)
        rebuild(sections: sections ?? WorkspaceNavigation.displaySections(for: interfaceLayout ?? .active,
                                                                         enabled: Monitor.shared.isSectionEnabled))

        // ─── Состояние системы ───
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        statusDot.wantsLayer = true
        statusDot.layer?.backgroundColor = Theme.good.cgColor
        statusDot.layer?.cornerRadius = 3.5

        let statusRow = NSStackView.horizontal(spacing: 8)
        statusRow.addArrangedSubview(statusDot)
        statusRow.addArrangedSubview(statusLabel)

        collapseButton.title = ""
        collapseButton.bezelStyle = .regularSquare
        collapseButton.isBordered = false
        collapseButton.wantsLayer = true
        collapseButton.layer?.cornerRadius = 7
        collapseButton.image = NSImage(compatSymbol: "sidebar.left", accessibilityDescription: nil)
        collapseButton.imagePosition = .imageOnly
        collapseButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        collapseButton.contentTintColor = Theme.textDim
        collapseButton.target = self
        collapseButton.action = #selector(toggleCompactClicked)
        collapseButton.toolTip = "Свернуть панель до значков"
        collapseButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            collapseButton.widthAnchor.constraint(equalToConstant: 20),
            collapseButton.heightAnchor.constraint(equalToConstant: 20),
        ])

        // Угол панели одной строкой: аккаунт (кружок, ник, почта) и справа — кнопка «свернуть панель».
        // «Система в норме» переехала в шапку экрана (плашка справа).
        let footerStack = self.footerRow
        footerStack.alignment = .centerY
        footerStack.addArrangedSubview(accountChip)
        footerStack.addArrangedSubview(collapseButton)
        accountChip.setContentHuggingPriority(.init(1), for: .horizontal)
        collapseButton.setContentHuggingPriority(.required, for: .horizontal)
        footerStack.edgeInsets = NSEdgeInsets(top: 8, left: 4, bottom: 10, right: 6)

        let footer = NSView()
        footer.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(footerStack)
        footerStack.pin(to: footer)
        addSubview(footer)

        NSLayoutConstraint.activate([
            statusDot.widthAnchor.constraint(equalToConstant: 7),
            statusDot.heightAnchor.constraint(equalToConstant: 7),

            head.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            head.topAnchor.constraint(equalTo: topAnchor, constant: 22),
            head.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),

            navScroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            navScroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            navScroll.topAnchor.constraint(equalTo: head.bottomAnchor, constant: 11),
            navScroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),

            navHost.leadingAnchor.constraint(equalTo: navScroll.contentView.leadingAnchor),
            navHost.topAnchor.constraint(equalTo: navScroll.contentView.topAnchor),
            navHost.widthAnchor.constraint(equalTo: navScroll.contentView.widthAnchor),

            nav.leadingAnchor.constraint(equalTo: navHost.leadingAnchor, constant: 10),
            nav.trailingAnchor.constraint(equalTo: navHost.trailingAnchor, constant: -10),
            nav.topAnchor.constraint(equalTo: navHost.topAnchor),
            nav.bottomAnchor.constraint(equalTo: navHost.bottomAnchor, constant: -6),

            footer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            footer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            footer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
        ])

        select(0)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func rebuild(sections: [NoraSection]) {
        knownSections = sections
        let available = sections + WorkspaceNavigation.sections.filter { section in
            interfaceLayout != .classic && navigationState.favorites.contains(section.screen) && !sections.contains { $0.screen == section.screen }
        }
        let stored = UserDefaults.standard.array(forKey: Self.orderKey) as? [Int] ?? []
        let byID = Dictionary(uniqueKeysWithValues: available.map { ($0.screen, $0) })
        var seen = Set<Int>()
        let order = (stored + available.map(\.screen)).filter { byID[$0] != nil && seen.insert($0).inserted }
        items = order.compactMap { index in
            guard let section = byID[index] else { return nil }
            let item = SidebarItemView(index: index, symbol: section.symbol, title: section.title, action: onSelect)
            item.setCompact(isCompact)
            item.isSelected = index == selectedScreen
            item.onDrag = { [weak self, weak item] point in
                guard let item else { return }
                self?.dragMoved(item, to: point)
            }
            item.onDragEnd = { [weak self] in self?.finishDrag() }
            item.onEditRequest = { [weak self] in self?.setEditing(true) }
            if interfaceLayout != .classic { item.onFavorite = { [weak self] in self?.toggleFavorite(index) } }
            return item
        }
        layoutNavigation()
    }

    private func layoutNavigation() {
        for view in nav.arrangedSubviews { view.removeFromSuperview() }
        for item in items {
            item.editing = editing
            item.isFavorite = navigationState.favorites.contains(item.index)
        }
        if editing {
            nav.addArrangedSubview(doneButton)
            nav.setCustomSpacing(8, after: doneButton)
            for item in items { append(item) }
            updateJiggle()
            return
        }

        if let interfaceLayout {
            let pinned = interfaceLayout.usesWorkspace ? navigationState.favorites : []
            if !pinned.isEmpty, !isCompact {
                append(makeLabel("ИЗБРАННОЕ", font: DesignSystem.Text.caption.font, color: Theme.textDim))
            }
            for id in pinned {
                if let item = items.first(where: { $0.index == id }) { append(item) }
            }
            let unpinned = items.filter { !pinned.contains($0.index) }
            let hasCustomOrder = UserDefaults.standard.array(forKey: Self.orderKey)?.isEmpty == false
            if hasCustomOrder && interfaceLayout == .classic {
                for item in unpinned { append(item) }
            } else {
                for group in WorkspaceNavigation.SidebarGroup.allCases {
                    let members = unpinned.filter { group.screens(for: interfaceLayout).contains($0.index) }
                    guard !members.isEmpty else { continue }
                    if interfaceLayout.usesWorkspace, group != .workspace {
                        let collapsed = navigationState.collapsedModernGroups.contains(group)
                        let symbol = isCompact ? group.symbol : (collapsed ? "chevron.right" : "chevron.down")
                        let button = makePillButton(isCompact ? "" : group.title(for: interfaceLayout), symbol: symbol, style: .ghost,
                                                    target: self, action: #selector(toggleModernGroup(_:)))
                        button.tag = group.rawValue
                        button.alignment = isCompact ? .center : .left
                        button.toolTip = group.title(for: interfaceLayout)
                        button.setAccessibilityLabel(group.title(for: interfaceLayout))
                        button.setAccessibilityValue(collapsed ? "Свёрнуто" : "Развёрнуто")
                        if let previous = nav.arrangedSubviews.last { nav.setCustomSpacing(8, after: previous) }
                        append(button)
                        let rows = navigationState.modernRows(in: group, order: members.map(\.index),
                                                              selected: selectedScreen, layout: interfaceLayout)
                        for member in members where rows.contains(member.index) { append(member) }
                    } else {
                        if !isCompact {
                            if interfaceLayout != .studio {
                                let label = makeLabel(group.title.uppercased(), font: Theme.text(9, .semibold),
                                                      color: Theme.textDim)
                                if let previous = nav.arrangedSubviews.last { nav.setCustomSpacing(9, after: previous) }
                                append(label)
                            }
                        }
                        for member in members { append(member) }
                    }
                }
            }
            return
        }

        let favorites = makeLabel(isCompact ? "★" : "ИЗБРАННОЕ", font: DesignSystem.Text.caption.font, color: Theme.textDim)
        nav.addArrangedSubview(favorites)
        if isCompact { favorites.centerXAnchor.constraint(equalTo: nav.centerXAnchor).isActive = true }
        for index in navigationState.favorites {
            if let item = items.first(where: { $0.index == index }) { append(item) }
        }
        if navigationState.favorites.isEmpty, !isCompact {
            nav.addArrangedSubview(makeLabel("Закрепите раздел через меню", font: DesignSystem.Text.caption.font, color: Theme.textDim))
        }

        let order = items.map(\.index)
        for group in WorkspaceNavigation.allCases {
            let collapsed = navigationState.collapsed.contains(group)
            let title = isCompact ? "" : group.title
            let symbol = isCompact ? group.symbol : (collapsed ? "chevron.right" : "chevron.down")
            let button = makePillButton(title, symbol: symbol, style: .ghost, height: 28,
                                        target: self, action: #selector(toggleGroup(_:)))
            button.tag = group.rawValue
            button.alignment = isCompact ? .center : .left
            button.toolTip = group.title
            button.setAccessibilityLabel(group.title)
            button.setAccessibilityValue(collapsed ? "Свёрнуто" : "Развёрнуто")
            append(button)
            guard !collapsed else { continue }
            for index in navigationState.rows(in: group, order: order) {
                if let item = items.first(where: { $0.index == index }) { append(item) }
            }
        }
    }

    private func append(_ view: NSView) {
        nav.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: nav.widthAnchor).isActive = true
    }

    @objc private func toggleModernGroup(_ sender: NSButton) {
        guard let group = WorkspaceNavigation.SidebarGroup(rawValue: sender.tag) else { return }
        navigationState.toggleModernGroup(group)
        layoutNavigation()
        if let replacement = nav.arrangedSubviews.compactMap({ $0 as? NSButton })
            .first(where: { $0.action == #selector(toggleModernGroup(_:)) && $0.tag == group.rawValue }) {
            window?.makeFirstResponder(replacement)
        }
    }

    @objc private func toggleGroup(_ sender: NSButton) {
        guard let group = WorkspaceNavigation(rawValue: sender.tag) else { return }
        navigationState.setCollapsed(!navigationState.collapsed.contains(group), for: group)
        layoutNavigation()
        if let replacement = nav.arrangedSubviews.compactMap({ $0 as? NSButton }).first(where: { $0.tag == sender.tag }) {
            window?.makeFirstResponder(replacement)
        }
    }

    func openGroup(_ group: WorkspaceNavigation) {
        navigationState.setCollapsed(false, for: group)
        layoutNavigation()
        let groupItems = items.filter { WorkspaceNavigation.group(containing: $0.index) == group }
        if let item = groupItems.first(where: { $0.index == selectedScreen }) ?? groupItems.first {
            onSelect(item.index)
        }
    }

    func isFavorite(_ screen: Int) -> Bool { navigationState.favorites.contains(screen) }

    func toggleFavorite(_ screen: Int) {
        navigationState.toggleFavorite(screen)
        rebuild(sections: knownSections)
        if let item = items.first(where: { $0.index == screen && $0.superview === nav }) {
            window?.makeFirstResponder(item)
        }
    }

    private static var orderKey: String { InterfaceLayout.active.appearanceKey("nora_section_order") }
    private weak var draggingItem: SidebarItemView?
    private var dragPoint: NSPoint = .zero

    // MARK: Правка порядка — как у виджетов iPhone

    private(set) var editing = false
    private lazy var doneButton: NSButton = {
        let button = makePillButton("Готово", symbol: "checkmark", style: .accent, height: 28,
                                    target: self, action: #selector(finishEditing))
        button.toolTip = "Закончить смену порядка разделов"
        return button
    }()

    /// Режим правки: разделы покачиваются, щелчок не открывает раздел, сверху — «Готово».
    func setEditing(_ on: Bool) {
        guard on != editing else { return }
        editing = on
        layoutNavigation()
    }

    @objc private func finishEditing() { setEditing(false) }

    /// Служебно (снимок): включить правку и «держать» пункт номер position сдвинутым на dy точек вниз.
    func previewDrag(position: Int, dy: CGFloat) {
        setEditing(true)
        layoutSubtreeIfNeeded()
        guard items.indices.contains(position) else { return }
        let item = items[position]
        let start = nav.convert(NSPoint(x: item.frame.midX, y: item.frame.midY), to: nil)
        dragMoved(item, to: start)
        dragMoved(item, to: NSPoint(x: start.x, y: start.y - dy))
    }

    /// Покачивание пунктов — у каждого в своём ритме, около центра.
    private func updateJiggle() {
        for item in items {
            item.wantsLayer = true
            guard let layer = item.layer else { continue }
            layer.removeAnimation(forKey: "nora.jiggle")
            guard editing, item !== draggingItem, !Motion.off else { continue }
            let cx = item.bounds.midX, cy = item.bounds.midY
            func turn(_ degrees: CGFloat) -> NSValue {
                var t = CATransform3DMakeTranslation(cx, cy, 0)
                t = CATransform3DRotate(t, degrees * .pi / 180, 0, 0, 1)
                return NSValue(caTransform3D: CATransform3DTranslate(t, -cx, -cy, 0))
            }
            let jiggle = CAKeyframeAnimation(keyPath: "transform")
            jiggle.values = [turn(-1.1), turn(1.1), turn(-1.1)]
            // Добавочно: поверх сдвига, когда пункты расступаются при перетаскивании.
            jiggle.isAdditive = true
            jiggle.duration = 0.27 + Double(item.index % 5) * 0.012
            jiggle.repeatCount = .infinity
            jiggle.timeOffset = Double(item.index % 7) * 0.04
            layer.add(jiggle, forKey: "nora.jiggle")
        }
    }

    /// Где лежал перетаскиваемый пункт и остальные, когда тащить начали (координаты списка).
    private var startFrames: [ObjectIdentifier: NSRect] = [:]
    private var grabOffset: CGFloat = 0

    /// Пункт едет за курсором, остальные плавно расступаются — видно, куда он встанет.
    private func dragMoved(_ item: SidebarItemView, to point: NSPoint) {
        if !editing {
            setEditing(true)
            layoutSubtreeIfNeeded()
        }
        let local = nav.convert(point, from: nil)
        if draggingItem !== item {
            draggingItem = item
            startFrames = Dictionary(uniqueKeysWithValues: items.map { (ObjectIdentifier($0), $0.frame) })
            grabOffset = local.y - item.frame.minY
            item.layer?.removeAnimation(forKey: "nora.jiggle")
            item.layer?.zPosition = 10
            item.layer?.shadowColor = NSColor.black.cgColor
            item.layer?.shadowOpacity = 0.35
            item.layer?.shadowRadius = 10
            item.alphaValue = 0.95
        }
        dragPoint = point
        guard let start = startFrames[ObjectIdentifier(item)] else { return }
        var frame = start
        frame.origin.y = local.y - grabOffset
        // Сдвиг — смещением слоя: раскладка меню его не сбрасывает посреди перетаскивания.
        shift(item, by: frame.minY - start.minY, animated: false)
        // Куда встанет: по середине пункта среди остальных.
        let others = items.filter { $0 !== item }
        let center = frame.midY
        var slot = 0
        for other in others {
            guard let f = startFrames[ObjectIdentifier(other)] else { continue }
            if nav.isFlipped ? f.midY < center : f.midY > center { slot += 1 }
        }
        // Остальные — на свои места в новом порядке, мягко.
        var order = others
        order.insert(item, at: min(slot, order.count))
        let slots = items.compactMap { startFrames[ObjectIdentifier($0)] }
            .sorted { nav.isFlipped ? $0.minY < $1.minY : $0.minY > $1.minY }
        for (position, other) in order.enumerated() where other !== item && slots.indices.contains(position) {
            guard let own = startFrames[ObjectIdentifier(other)] else { continue }
            shift(other, by: slots[position].minY - own.minY, animated: true)
        }
    }

    /// Сдвинуть пункт по вертикали (в координатах списка) — мягко или сразу.
    private func shift(_ item: SidebarItemView, by dy: CGFloat, animated: Bool) {
        guard let layer = item.layer else { return }
        let target = CATransform3DMakeTranslation(0, dy, 0)
        if CATransform3DEqualToTransform(layer.transform, target) { return }
        let from = layer.presentation()?.transform ?? layer.transform
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = target
        CATransaction.commit()
        guard animated, !Motion.off else { return }
        let slide = CABasicAnimation(keyPath: "transform")
        slide.fromValue = NSValue(caTransform3D: from)
        slide.toValue = NSValue(caTransform3D: target)
        slide.duration = 0.2
        slide.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
        layer.add(slide, forKey: "nora.slide")
    }

    /// По отпусканию переставляем перетащенный пункт на новую позицию.
    private func finishDrag() {
        defer {
            draggingItem?.layer?.zPosition = 0
            draggingItem?.layer?.shadowOpacity = 0
            draggingItem?.alphaValue = 1
            draggingItem = nil
            startFrames = [:]
            // Сдвиги убираем: места теперь даёт сам список в новом порядке.
            for item in items { shift(item, by: 0, animated: false) }
            updateJiggle()
        }
        guard let item = draggingItem,
              let current = items.firstIndex(where: { $0 === item }) else { return }

        var others = items
        others.remove(at: current)
        let local = nav.convert(dragPoint, from: nil)
        let center = local.y - grabOffset + item.frame.height / 2
        var insertAt = 0
        for v in others {
            let mid = startFrames[ObjectIdentifier(v)]?.midY ?? v.frame.midY
            if nav.isFlipped ? mid < center : mid > center { insertAt += 1 }
        }
        var newOrder = others
        newOrder.insert(item, at: min(insertAt, newOrder.count))

        guard newOrder.map({ $0.index }) != items.map({ $0.index }) else {
            nav.needsLayout = true
            return
        }
        items = newOrder
        layoutNavigation()
        UserDefaults.standard.set(items.map { $0.index }, forKey: SidebarView.orderKey)
    }

    func sectionIcon(_ index: Int) -> NSImageView? {
        items.first(where: { $0.index == index })?.iconForCheck as? NSImageView
    }

    func select(_ index: Int) {
        if interfaceLayout == nil, index != selectedScreen, !isFavorite(index), let group = WorkspaceNavigation.group(containing: index),
           navigationState.collapsed.contains(group) {
            navigationState.setCollapsed(false, for: group)
            layoutNavigation()
        }
        let focused = window?.firstResponder as? SidebarItemView
        let changesCollapsedRows = interfaceLayout?.usesWorkspace == true && index != selectedScreen && !editing
            && navigationState.collapsedModernGroups.contains { group in
                let screens = group.screens(for: .modern)
                return screens.contains(index) || screens.contains(selectedScreen)
            }
        selectedScreen = index
        if changesCollapsedRows { layoutNavigation() }
        if let focused, focused.index != index, items.contains(where: { $0 === focused }) {
            window?.makeFirstResponder(items.first { $0.index == index && $0.superview === nav })
        }
        for item in items {
            item.isSelected = (item.index == index)
            // При переходе сбрасываем «залипшую» подсветку от наведения,
            // чтобы невыбранные пункты не оставались серыми.
            item.clearHover()
        }
    }

    /// Сбрасывает подсветку наведения у всех пунктов (напр. потеряли фокус окна).
    func clearHover() {
        for item in items { item.clearHover() }
    }

    func setStatus(_ text: String, ok: Bool) {
        statusLabel.stringValue = text
        statusDot.layer?.backgroundColor = (ok ? Theme.good : Theme.warn).cgColor
    }

    func setFooterNote(_ text: String) {
        footerNote.stringValue = text
    }

    @objc private func toggleCompactClicked() { onToggleCompact?() }

    @objc private func appIconChanged() { logo.image = AppIcons.current(size: 36, plain: true) }

    /// Свёрнутый режим панели: остаются только значки.
    func setCompact(_ on: Bool) {
        isCompact = on
        nameStack.isHidden = on
        accountChip.setCompact(on)
        // Свёрнуто: остаётся только кнопка — ровно по центру узкой панели (76 pt, кнопка 20 pt).
        footerRow.edgeInsets = on ? NSEdgeInsets(top: 8, left: 28, bottom: 10, right: 28)
                                  : NSEdgeInsets(top: 8, left: 8, bottom: 10, right: 10)
        statusLabel.isHidden = on
        footerNote.isHidden = on
        collapseButton.image = NSImage(compatSymbol: on ? "sidebar.right" : "sidebar.left",
                                       accessibilityDescription: nil)
        collapseButton.toolTip = on ? "Развернуть панель" : "Свернуть панель до значков"
        collapseButton.setAccessibilityLabel(collapseButton.toolTip)
        for item in items { item.setCompact(on) }
        layoutNavigation()
    }
}

// MARK: - Аккаунт в углу панели

/// Кружок с первой буквой, имя и @username. Щелчок — «Настройки Норы».
final class AccountChipView: NSView {

    private let circle = NSView()
    private let initial = makeLabel("", font: Theme.rounded(12, .bold), color: .white, align: .center)
    private let notifications = NotificationSubscriptions()
    private let photo = NSImageView()
    private let name = makeLabel("", font: Theme.text(13, .semibold), color: Theme.text)
    private let mail = makeLabel("", font: Theme.text(10.5), color: Theme.textMuted)
    private let texts = NSStackView.vertical(spacing: 1, alignment: .leading)

    init(showsProfile: Bool = true) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 10
        circle.translatesAutoresizingMaskIntoConstraints = false
        circle.wantsLayer = true
        circle.layer?.cornerRadius = 12
        circle.layer?.masksToBounds = true
        circle.layer?.backgroundColor = Theme.accent.cgColor
        circle.addSubview(initial)
        photo.translatesAutoresizingMaskIntoConstraints = false
        photo.imageScaling = .scaleProportionallyUpOrDown
        circle.addSubview(photo)
        photo.pin(to: circle)
        for label in [name, mail] {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            texts.addArrangedSubview(label)
        }
        let row = NSStackView.horizontal(spacing: 6)
        row.alignment = .centerY
        row.translatesAutoresizingMaskIntoConstraints = false
        row.addArrangedSubview(circle)
        row.addArrangedSubview(texts)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        row.addArrangedSubview(spacer)
        addSubview(row)
        row.pin(to: self, insets: NSEdgeInsets(top: 5, left: 4, bottom: 5, right: 6))
        NSLayoutConstraint.activate([
            circle.widthAnchor.constraint(equalToConstant: 24),
            circle.heightAnchor.constraint(equalToConstant: 24),
            initial.centerXAnchor.constraint(equalTo: circle.centerXAnchor),
            initial.centerYAnchor.constraint(equalTo: circle.centerYAnchor),
        ])
        if showsProfile {
            notifications.observe(.noraProfileChanged) { [weak self] in self?.update() }
            update()
        } else {
            name.stringValue = "Nora"
            mail.stringValue = "Профиль"
            initial.stringValue = "N"
        }
        let tracking = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                      owner: self, userInfo: nil)
        addTrackingArea(tracking)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func update() {
        // Имя и @username, как в Telegram; щелчок — «Настройки Норы».
        let name = Profile.name
        self.name.stringValue = name
        mail.stringValue = Profile.username == nil ? "выберите @имя" : Profile.handle
        mail.textColor = Profile.username == nil ? Theme.warn : Theme.textMuted
        initial.stringValue = String(name.prefix(1)).uppercased()
        // Свой аватар — фото в кружке, иначе первая буква имени.
        let avatar = Profile.avatar
        photo.image = avatar
        photo.contentTintColor = nil
        photo.isHidden = avatar == nil
        initial.isHidden = avatar != nil
        circle.layer?.backgroundColor = Theme.accent.cgColor
        toolTip = Profile.username == nil ? "\(name) — настройки" : "\(name) · \(Profile.handle)"
        setAccessibilityLabel(toolTip)
    }

    /// В свёрнутой панели строки аккаунта нет — там только значки разделов.
    func setCompact(_ on: Bool) {
        isHidden = on
    }

    override func mouseEntered(with event: NSEvent) { layer?.backgroundColor = Theme.veil(0.07).cgColor }
    override func mouseExited(with event: NSEvent) { layer?.backgroundColor = NSColor.clear.cgColor }

    /// Нажатие — «Настройки Норы»: там профиль и всё остальное.
    override func mouseDown(with event: NSEvent) {
        SettingsWindow.shared.show()
    }

}

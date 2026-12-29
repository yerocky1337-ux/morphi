import AppKit
import SwiftUI
import AVFoundation
import Speech
import WebKit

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

// MARK: - Окно

/// Контейнер содержимого прокрутки. Обязательно перевёрнутый: у обычного NSView
/// начало координат внизу, поэтому документ выше окна показывал НИЖНЮЮ часть —
/// верхние карточки (приветствие и микрофон на «Ассистенте») уезжали за край
/// и выглядели пропавшими.
final class FlippedContainerView: NSView {
    override var isFlipped: Bool { true }
}

private final class NoraWorkspaceWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) {
        let monitor = Monitor.shared
        if !monitor.cancelComposerDictation(), !monitor.interruptSpeech() {
            super.cancelOperation(sender)
        }
    }
}

final class NoraWindowController: NSWindowController, NSWindowDelegate {
    static let workspaceWindowIdentifier = NSUserInterfaceItemIdentifier("nora.workspace")


    private let notifications = NotificationSubscriptions()
    private let contentHost = FlippedContainerView()
    private let voiceDock = WorkspaceVoiceModel()
    private lazy var scroll = ScreenViewport(document: contentHost)
    private lazy var sidebar = SidebarView(interfaceLayout: .active) { [weak self] index in
        self?.show(index, sidebarClick: NSApp.currentEvent?.type == .leftMouseUp)
    }
    private var pistachio: PistachioWorkspace?
    private var titleInset: NSLayoutConstraint?
    /// Ширина панели с подписями или только значками.
    private var splitChrome: WorkspaceSplitController?
    private var nativeChromeState: AnyObject?
    private var classicSidebarWidth: NSLayoutConstraint?
    private weak var searchField: NSSearchField?
    private weak var backButton: NSButton?
    private weak var currentPageLabel: NSTextField?
    private weak var pageIcon: NSImageView?
    private let sectionFlight = SectionFlight()
    private(set) var sectionHistory: SectionHistory
    var canGoBack: Bool { sectionHistory.canGoBack }
    /// Выпадающий список результатов поиска.
    private var searchResults: SearchResultsPanel?
    private var searchContentQuery: SearchContentQuery?
    private var searchContentHits: [SearchHit] = []
    private var searchScope: PaletteSearchScope = .all
    private let folderContents = FolderContents()
    private var contentFiles: [SearchHit] = []
    private var paletteFiles: [SearchHit] = []
    private var paletteApplications: [SearchHit] = []
    private var fileSearch: BlockOperation?
    private let fileSearchQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()

    /// ⌘F — в поиск по разделам.
    func focusSearch() {
        guard !AppLock.shared.isLocked else { return }
        window?.makeKeyAndOrderFront(nil)
        pistachio?.showSearch(true)
        if let searchField {
            searchField.isHidden = false
            window?.makeFirstResponder(searchField)
            updateSearch(from: searchField, allowsEmpty: true)
        }
    }
    /// Свёрнута ли панель. Хранится между запусками.
    private var compactSidebar = UserDefaults.standard.bool(forKey: InterfaceLayout.active.appearanceKey("nora_sidebar_compact"))
    private weak var rootView: NSView?
    /// Screens are built when opened. Global search builds its remaining content index on demand.
    static let screenMakers: [() -> ScreenView] = [
        { DashboardScreen() }, { PlayerScreen() }, { NotesScreen() }, { ShoppingScreen() },
        { RemindersScreen() }, { NewsScreen() }, { WeatherScreen() }, { ConverterScreen() },
        { MemoryScreen() }, { AssistantScreen() }, { DeviceScreen() }, { WidgetsScreen() },
        { TimersScreen() }, { AlarmScreen() }, { TodosScreen() }, { CalendarScreen() },
        { ExtensionsScreen() }, { ConnectionsScreen() }, { AppearanceScreen() }, { CommandsScreen() },
        { ScenariosScreen() }, { SettingsScreen() }, { ExtensionsScreen(avatarOnly: true) }, { AIUsageScreen() },
        { ToolsScreen() }, { HomeScreen() },
    ]
    private lazy var builtScreens: [ScreenView?] = Array(repeating: nil, count: Self.screenMakers.count)
    private var restoredAssistantDraft: AssistantScreen.Draft?

    var assistantDraft: AssistantScreen.Draft? {
        (builtScreens[9] as? AssistantScreen)?.draft ?? restoredAssistantDraft
    }

    /// Раздел по номеру: построенный — сразу, нет — строим сейчас.
    private func screen(_ index: Int) -> ScreenView {
        if let built = builtScreens[index] { return built }
        let started = CACurrentMediaTime()
        let made: ScreenView
        if index == 9, let draft = restoredAssistantDraft {
            made = AssistantScreen(restoring: draft)
            restoredAssistantDraft = nil
        } else {
            made = Self.screenMakers[index]()
        }
        if let overview = made as? DashboardScreen {
            overview.onSubmit = { [weak self] text in
                guard let self, !AppLock.shared.isLocked,
                      let chat = self.screen(9) as? AssistantScreen, chat.sendFromOverview(text) else { return false }
                self.openFromShortcut(9)
                return true
            }
        }
        builtScreens[index] = made
        if ProcessInfo.processInfo.environment["NORA_REFRESH_TIMING"] != nil {
            print(String(format: "постройка: %2d %@ — %.0f мс", index, String(describing: type(of: made)),
                         (CACurrentMediaTime() - started) * 1000))
        }
        return made
    }

    private var searchScreensWarming = false

    private func buildNextSearchScreen() {
        guard let query = searchContentQuery, searchResults != nil, searchScope.includes(.sections),
              let next = builtScreens.firstIndex(where: { $0 == nil }) else {
            searchScreensWarming = false
            return
        }
        if searchScope == .all, builtScreens[9] == nil, let assistant = screen(9) as? AssistantScreen {
            searchContentHits.append(contentsOf: assistant.searchHistory(for: query))
        } else {
            _ = screen(next)
        }
        showSearchResults(query.text)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in self?.buildNextSearchScreen() }
    }
    private var current: ScreenView?
    /// Окно Норы видно на экране: не спрятано, не свёрнуто в Док и не закрыто другими окнами целиком.
    private var screenOnDisplay: Bool {
        guard let window else { return false }
        return window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
    }
    private var footTick = 0
    private static let frameName = "NoraDesktopWindow"
    private static let frameKey = "NSWindow Frame " + frameName
    /// Аврора-фон: держим ссылку, чтобы перерисовать его новым цветом без пересборки окна.
    private let aurora = AuroraBackgroundView()
    /// Открытый доступ к авроре для лёгкой перерисовки при смене своего цвета.
    var auroraHost: AuroraBackgroundView { aurora }
    private(set) weak var sidebarMaterialView: GlassPanel?
    /// Размер, который должен быть у окна на всех экранах.
    private var desiredFrame: NSRect?
    private var fullScreenTransition = false
    private var frameRestoreTask: DispatchWorkItem?

    init(sectionHistory: SectionHistory = SectionHistory(), assistantDraft: AssistantScreen.Draft? = nil) {
        self.sectionHistory = sectionHistory
        restoredAssistantDraft = assistantDraft
        let defaults = UserDefaults.standard
        let storedFrame = defaults.string(forKey: Self.frameKey)
        let savedFrame = WorkspaceLayout.savedWindowFrame(storedFrame)
        if storedFrame != nil && savedFrame == nil {
            defaults.removeObject(forKey: Self.frameKey)
        }
        let window = NoraWorkspaceWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 790),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false)
        window.identifier = Self.workspaceWindowIdentifier
        window.title = DeveloperPreview.isEnabled ? "Nora Developer Preview" : "Nora"
        window.titleVisibility = .hidden
        // Фон окна задаём сами: по умолчанию в тёмной теме он почти чёрный
        // и именно он просвечивал по краям в полноэкранном режиме.
        window.backgroundColor = Theme.auroraBottom
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.contentMinSize = NSSize(width: 1060, height: 660)
        window.isMovableByWindowBackground = true
        window.autorecalculatesKeyViewLoop = true
        window.center()
        let startupFrame = Self.fitToScreen(savedFrame ?? window.frame, window: window)

        super.init(window: window)
        window.delegate = self
        buildContent()
        window.setFrameAutosaveName(Self.frameName)
        window.setFrame(startupFrame, display: false)
        desiredFrame = startupFrame

        // Человек сам потянул за угол — этот размер и считаем правильным для всех экранов.
        notifications.observe(NSWindow.didEndLiveResizeNotification, object: window) { [weak self] in
            self?.enforceUniformWindowSize()
        }

        // Потеряли фокус — снимаем подсветку наведения со всех пунктов сайдбара,
        // иначе один пункт остаётся серым «залипшим», хотя вкладка сменилась.
        notifications.observe(NSWindow.didResignKeyNotification, object: window) { [weak self] in
            if self?.pistachio == nil { self?.sidebar.clearHover() }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func openVoiceDock(startVoice: Bool = false) {
        guard !AppLock.shared.isLocked else { return }
        window?.makeKeyAndOrderFront(nil)
        if let pistachio { pistachio.showVoice(start: startVoice); return }
        voiceDock.open()
        if startVoice { voiceDock.controlVoice() }
    }

    private func submitVoiceDockText() {
        let monitor = Monitor.shared
        guard let text = voiceDock.takeText(using: monitor) else { return }
        if monitor.handleTypedLocalCommand(text) {
            voiceDock.didSend()
            return
        }
        guard AIProviders.ready else {
            monitor.toast("Подключите модель в разделе «Устройство».")
            return
        }
        openFromShortcut(9)
        monitor.startTextChat(text)
        voiceDock.didSend()
    }

    private func makeSidebarMaterial() -> GlassPanel {
        let sidebarContent = NSView()
        sidebarContent.addSubview(sidebar)
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: sidebarContent.leadingAnchor),
            sidebar.trailingAnchor.constraint(equalTo: sidebarContent.trailingAnchor),
            sidebar.topAnchor.constraint(equalTo: sidebarContent.safeAreaLayoutGuide.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: sidebarContent.bottomAnchor),
        ])
        let sidebarMaterial = DesignSystem.glassPanel(radius: DesignSystem.Radius.sidebar, interactive: true,
                                                     content: sidebarContent, role: .sidebar)
        sidebarMaterial.setControlTint(Theme.customSidebar ?? Theme.sidebarTop)
        sidebarMaterialView = sidebarMaterial
        return sidebarMaterial
    }

    private func buildContent() {
        guard let window else { return }
        let modern = InterfaceLayout.active.usesWorkspace
        let studio = InterfaceLayout.active == .studio
        aurora.usesWorkspaceWallpaper = modern && !studio
        let detail = NSView()
        let search = makeWorkspaceSearch()
        searchField = search
        let width = compactSidebar ? SidebarView.compactWidth : SidebarView.expandedWidth
        let root: NSView
        if InterfaceLayout.active == .pistachio {
            let workspace = PistachioWorkspace(detail: detail, search: search, compact: compactSidebar)
            self.pistachio = workspace
            workspace.side.onSelect = { [weak self] index in self?.openFromShortcut(index) }
            workspace.side.goBack = { [weak self] in self?.goBack() }
            workspace.dismissSearch = { [weak self] in
                self?.searchField?.stringValue = ""
                self?.hideSearchResults()
            }
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.contentView = workspace
            root = workspace
            notifications.observe(.pistachioFind) { [weak self] in self?.focusSearch() }
            notifications.observe(.pistachioToggleSidebar) { [weak self] in self?.toggleSidebar() }
            notifications.observe(Notification.Name("noraWillLock")) { [weak self] in
                Monitor.shared.clearLocalFileResults()
                self?.searchField?.stringValue = ""
                self?.hideSearchResults()
            }
        } else if modern, !studio, #available(macOS 15, *) {
            let sidebarMaterial = makeSidebarMaterial()
            let state = WorkspaceChromeState(sidebarVisible: !compactSidebar)
            state.sidebarChanged = { [weak self] visible in self?.setSidebarPreference(compact: !visible) }
            let chrome = NSHostingController(rootView: WorkspaceNativeChrome(
                state: state, sidebar: sidebarMaterial, detail: detail, background: aurora,
                searchField: search, goBack: { [weak self] in self?.goBack() },
                toggleTheme: { [weak self] in self?.toggleThemeFromToolbar() }
            ))
            chrome.sceneBridgingOptions = [.toolbars]
            chrome.sizingOptions = []
            nativeChromeState = state
            pageIcon = state.pageIcon
            window.toolbarStyle = .unified
            window.contentViewController = chrome
            root = detail
        } else if modern {
            let sidebarMaterial = makeSidebarMaterial()
            let chrome = WorkspaceSplitController(sidebar: sidebarMaterial, detail: detail,
                                                  background: aurora, sidebarWidth: width,
                                                  sidebarInsets: NSEdgeInsets(top: 5, left: 6, bottom: 6, right: 6))
            splitChrome = chrome
            window.contentViewController = chrome
            root = chrome.view
        } else {
            let sidebarMaterial = makeSidebarMaterial()
            root = NSView(frame: window.contentView?.bounds ?? window.contentLayoutRect)
            root.autoresizingMask = [.width, .height]
            root.wantsLayer = true
            root.layer?.backgroundColor = Theme.auroraBottom.cgColor
            window.contentView = root
            aurora.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(aurora)
            aurora.pin(to: root)
            root.addSubview(sidebarMaterial)
            root.addSubview(detail)
            let divider = NSView()
            divider.translatesAutoresizingMaskIntoConstraints = false
            divider.wantsLayer = true
            divider.layer?.backgroundColor = Theme.hairline.cgColor
            root.addSubview(divider)
            let widthConstraint = sidebarMaterial.widthAnchor.constraint(equalToConstant: width)
            classicSidebarWidth = widthConstraint
            sidebarMaterial.translatesAutoresizingMaskIntoConstraints = false
            detail.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                widthConstraint,
                sidebarMaterial.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                sidebarMaterial.topAnchor.constraint(equalTo: root.topAnchor),
                sidebarMaterial.bottomAnchor.constraint(equalTo: root.bottomAnchor),
                divider.leadingAnchor.constraint(equalTo: sidebarMaterial.trailingAnchor),
                divider.topAnchor.constraint(equalTo: root.topAnchor),
                divider.bottomAnchor.constraint(equalTo: root.bottomAnchor),
                divider.widthAnchor.constraint(equalToConstant: 1),
                detail.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
                detail.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                detail.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor),
                detail.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            ])
        }

        let column = NSStackView.vertical(spacing: 0)
        detail.addSubview(column)
        if pistachio != nil {
            let top = column.topAnchor.constraint(equalTo: detail.topAnchor)
            titleInset = top
            NSLayoutConstraint.activate([top, column.bottomAnchor.constraint(equalTo: detail.bottomAnchor),
                                         column.leadingAnchor.constraint(equalTo: detail.leadingAnchor),
                                         column.trailingAnchor.constraint(equalTo: detail.trailingAnchor)])
        } else {
            column.pin(to: detail, insets: modern ? NSEdgeInsets(top: 5, left: 8, bottom: 0, right: 10) : NSEdgeInsetsZero)
        }
        if nativeChromeState == nil && pistachio == nil {
            let header = WorkspaceInlineToolbar(search: search, target: self, backAction: #selector(backPressed),
                                                toolsAction: #selector(openToolsPanel),
                                                themeAction: modern ? #selector(toggleThemeFromToolbar) : nil)
            header.back.isEnabled = canGoBack
            backButton = header.back
            currentPageLabel = header.heading
            pageIcon = header.pageIcon
            column.addArrangedSubview(header)
            header.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }
        column.addArrangedSubview(scroll)
        if pistachio == nil {
            let dock = NSHostingView(rootView: WorkspaceVoiceDock(model: voiceDock) { [weak self] in
                self?.submitVoiceDockText()
            })
            dock.translatesAutoresizingMaskIntoConstraints = false
            dock.setContentHuggingPriority(.required, for: .vertical)
            dock.setContentCompressionResistancePriority(.required, for: .vertical)
            column.addArrangedSubview(dock)
            dock.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }
        notifications.observe(.noraOpenVoiceDock, object: nil) { [weak self] in self?.openVoiceDock() }
        scroll.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setVisibilityPriority(.mustHold, for: scroll)
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)

        rootView = root

        // Короткая обратная связь на действия: плашка внизу окна.
        Monitor.shared.onToast = { [weak self] text, undo in
            guard let self, let host = self.rootView else { return }
            // В «Музыке» плашки не мешают: что играет — видно в плеере. Показываем только предупреждения.
            if Monitor.shared.isMusicScreenVisible, self.window?.isVisible == true, undo == nil, !ToastOverlay.isWarning(text) { return }
            // Центр — область контента: иначе плашка заезжает на панель.
            ToastOverlay.shared.show(text, in: host, centerOver: self.scroll, onUndo: undo)
        }

        Monitor.shared.visibleSection = { [weak self] in
            guard let self, self.screenOnDisplay else { return nil }
            return self.currentIndex
        }
        Monitor.shared.start()
        Monitor.shared.subscribe { [weak self] monitor in
            guard let self else { return }
            // Перерисовка экрана — десятки миллисекунд. Окна не видно — незачем; Нора идёт
            // по столу — подождём, пока остановится: так её шаги не дёргаются.
            if self.screenOnDisplay {
                if let pistachio = self.pistachio { pistachio.refresh(monitor) }
                else { self.voiceDock.update(from: monitor) }
                if PetWindowController.live?.isWalking != true { self.current?.refresh(monitor) }
            }
            self.footTick += 1
            if self.pistachio == nil && self.footTick % 3 == 0 {
                self.sidebar.setStatus("система в норме", ok: true)
                self.sidebar.setFooterNote("\(monitor.hostName) · \(monitor.uptimeText)")
            }
        }
        // Окно снова на виду — сразу свежие цифры, не дожидаясь следующего опроса.
        notifications.observe(NSWindow.didChangeOcclusionStateNotification, object: window) { [weak self] in
            guard let self, self.screenOnDisplay else { return }
            self.current?.refresh(Monitor.shared)
        }
        // Разделы включаются и выключаются — сайдбар строится по настройкам.
        Monitor.shared.onSectionsChanged = { [weak self] in self?.refreshSidebar() }
        notifications.observe(SidebarStyle.changed) { [weak self] in
            self?.refreshSidebar()
        }
        refreshSidebar()

        // Сворачивание панели до одних значков — кнопкой в подвале панели.
        if pistachio == nil {
            sidebar.onToggleCompact = { [weak self] in self?.toggleSidebar() }
            sidebar.setCompact(nativeChromeState == nil && compactSidebar)
        }

        // Возвращаемся на раздел, где остановились, если он ещё включён.
        let saved = UserDefaults.standard.object(forKey: "nora_section") as? Int ?? (pistachio == nil ? 9 : 0)
        let initial = sectionHistory.current
        show(initial?.screen ?? (saved == 21 || saved == 22 || visibleSections.contains(saved) ? saved : (visibleSections.first ?? 0)),
             settingsTab: initial?.settingsTab)
    }

    private func makeWorkspaceSearch() -> NSSearchField {
        let search = CenteredSearchField()
        configurePanelSearch(search, placeholder: "Поиск по Норе", target: self, action: #selector(searchFieldChanged(_:)))
        search.delegate = self
        search.toolTip = "Поиск по Норе (⌘K)"
        return search
    }

    @objc private func openToolsPanel() { ToolsPanel.show() }

    @objc private func toggleThemeFromToolbar() {
        Monitor.shared.themeMode = Theme.isLight ? .dark : .light
    }

    /// Перестраивает сайдбар по включённым разделам.
    func refreshSidebar() {
        let enabled = WorkspaceNavigation.displaySections(for: .active, enabled: Monitor.shared.isSectionEnabled)
        visibleSections = enabled.map { $0.screen }
        if let pistachio { pistachio.side.rebuild(enabled); return }
        sidebar.rebuild(sections: enabled)
        sidebar.select(currentIndex)
    }

    /// Сворачивает или разворачивает панель и запоминает выбор.
    private func setSidebarPreference(compact: Bool) {
        compactSidebar = compact
        UserDefaults.standard.set(compact, forKey: InterfaceLayout.active.appearanceKey("nora_sidebar_compact"))
    }

    func toggleSidebar() {
        if let pistachio { setSidebarPreference(compact: pistachio.toggleCompact()); return }
        if #available(macOS 15, *), let state = nativeChromeState as? WorkspaceChromeState {
            state.setSidebarVisible(!state.sidebarVisible)
            return
        }
        setSidebarPreference(compact: !compactSidebar)
        sidebar.setCompact(compactSidebar)
        let width = compactSidebar ? SidebarView.compactWidth : SidebarView.expandedWidth
        splitChrome?.setSidebarWidth(width)
        classicSidebarWidth?.constant = width
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.off ? 0 : 0.22
            context.allowsImplicitAnimation = true
            window?.contentView?.layoutSubtreeIfNeeded()
        }
    }

    /// Служебно: сколько длится обновление каждого экрана — данные, раскладка и отрисовка (медиана из пяти).
    func timeRefreshes() {
        for index in 0..<Self.screenMakers.count {
            show(index)
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            var samples: [(total: Double, data: Double, layout: Double)] = []
            for _ in 0..<5 {
                let start = CACurrentMediaTime()
                current?.refresh(Monitor.shared)
                let data = CACurrentMediaTime()
                window?.contentView?.layoutSubtreeIfNeeded()
                let laid = CACurrentMediaTime()
                window?.displayIfNeeded()
                let end = CACurrentMediaTime()
                samples.append(((end - start) * 1000, (data - start) * 1000, (laid - data) * 1000))
            }
            samples.sort { $0.total < $1.total }
            let mid = samples[2]
            print(String(format: "обновление: %2d %@ — %.1f мс (данные %.1f, раскладка %.1f, рисование %.1f)", index,
                         String(describing: type(of: screen(index))), mid.total, mid.data, mid.layout,
                         mid.total - mid.data - mid.layout))
        }
    }

    @objc private func backPressed() { goBack() }

    func goBack() {
        guard let destination = sectionHistory.goBack() else { return }
        show(destination.screen, settingsTab: destination.settingsTab)
    }

    func show(_ index: Int, settingsTab: String? = nil, sidebarClick: Bool = false) {
        guard index >= 0, index < Self.screenMakers.count else { return }
        if pistachio != nil, searchResults != nil {
            searchField?.stringValue = ""
            hideSearchResults()
        }
        if index == 21, let settingsTab { SettingsWindow.shared.selectTab(settingsTab) }
        let tab = index == 21 ? SettingsWindow.shared.selectedTab : nil
        sectionHistory.visit(.init(screen: index, settingsTab: tab))
        backButton?.isEnabled = canGoBack
        if #available(macOS 15, *), let state = nativeChromeState as? WorkspaceChromeState {
            state.update(hasBackHistory: canGoBack)
        }
        let heading = WorkspaceNavigation.sections.first { $0.screen == index }
            .map { WorkspaceNavigation.presentedSection($0, in: .active).title } ?? ""
        currentPageLabel?.stringValue = heading
        currentIndex = index
        pistachio?.side.canGoBack = canGoBack
        pistachio?.select(index)
        titleInset?.constant = [0, 2, 9, 14].contains(index) ? 0 : 26
        // Экран «Музыка» открыт — только тогда в фоне есть смысл спрашивать чужой плеер.
        Monitor.shared.isMusicScreenVisible = (index == 1)
        UserDefaults.standard.set(index, forKey: "nora_section")
        let previousIndex = current.flatMap { old in builtScreens.firstIndex { $0 === old } }
        let animate = sidebarClick && previousIndex != nil && previousIndex != index && !Motion.off
        sectionFlight.cancel()
        let icon = pistachio == nil ? sidebar.sectionIcon(index) : nil
        // Геометрия снимается до раскрытия группы, когда значок ещё на месте клика.
        let origin: NSRect?
        if animate, let root = window?.contentView, let icon, icon.window != nil,
           !icon.isHiddenOrHasHiddenAncestor, !icon.visibleRect.isEmpty {
            origin = icon.convert(icon.bounds, to: root)
        } else { origin = nil }
        if pistachio == nil { sidebar.select(index) }
        let chosen = pistachio == nil ? (sidebar.sectionIcon(index) ?? icon) : nil
        pageIcon?.image = chosen?.image
        pageIcon?.contentTintColor = chosen?.image?.isTemplate == true ? Theme.accent : nil
        if let old = current, old === builtScreens[index] {
            old.refresh(Monitor.shared)
            Localizer.shared.applyNavigation(screen: old, sidebar: pistachio?.side ?? sidebar, heading: currentPageLabel)
            return
        }
        current?.removeFromSuperview()
        let screen = self.screen(index)
        screen.layer?.removeAnimation(forKey: "reveal")
        screen.alphaValue = 1
        screen.translatesAutoresizingMaskIntoConstraints = false
        current = screen

        scroll.syncDocumentWidth()
        contentHost.addSubview(screen)
        NSLayoutConstraint.activate([
            screen.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor),
            screen.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor),
            screen.topAnchor.constraint(equalTo: contentHost.topAnchor),
            screen.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor),
        ])
        screen.refresh(Monitor.shared)

        frameRestoreTask?.cancel()
        frameRestoreTask = nil
        if let window, let saved = desiredFrame, canRestoreFrame(of: window) {
            let target = NSRect(origin: window.frame.origin, size: saved.size)
            let keep = Self.fitToScreen(target, window: window)
            if window.frame != keep { window.setFrame(keep, display: true) }
            let restore = DispatchWorkItem { [weak self, weak window] in
                guard let self, let window, self.desiredFrame == saved,
                      self.canRestoreFrame(of: window), window.frame.size != keep.size else { return }
                window.setFrame(keep, display: true)
            }
            frameRestoreTask = restore
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: restore)
        }

        if animate {
            let order = pistachio?.side.order ?? sidebar.keyboardScreens
            let down = (order.firstIndex(of: index) ?? 0) >= (previousIndex.flatMap { order.firstIndex(of: $0) } ?? 0)
            Motion.reveal(screen, rise: down ? 7 : -7, duration: 0.20, initialAlpha: 0.72)
        }
        Localizer.shared.applyNavigation(screen: screen, sidebar: pistachio?.side ?? sidebar, heading: currentPageLabel)
        if let origin, let pageIcon, let root = window?.contentView {
            sectionFlight.start(from: origin, to: pageIcon, in: root)
        }
    }

    var screenCount: Int { Self.screenMakers.count }
    var currentScreenForDebug: NSView? { current }

    func previewSidebarDrag() { if pistachio == nil { sidebar.previewDrag(position: 3, dy: 130) } }

    private(set) var currentIndex = 0

    @objc private func searchFieldChanged(_ sender: NSSearchField) {
        updateSearch(from: sender, allowsEmpty: pistachio != nil && sender.currentEditor() != nil)
    }

    private var quickResult: SearchHit?

    private func updateSearch(from sender: NSSearchField, allowsEmpty: Bool = false) {
        let query = SearchHit.queryText(sender.stringValue)
        guard !query.isEmpty || allowsEmpty else { hideSearchResults(); return }
        fileSearch?.cancel()
        fileSearch = nil
        folderContents.stop()
        contentFiles = []
        paletteFiles = []
        quickResult = AppLock.shared.isLocked ? nil : SearchHit.quickPhrase(sender.stringValue, scope: searchScope)
        paletteApplications = quickResult == nil && !query.isEmpty && searchScope.includes(.applications) && !Monitor.isDemo
            ? PaletteSearch.applications(matching: query) : []
        searchContentHits = []
        searchContentQuery = nil
        if quickResult == nil, !query.isEmpty, searchScope.includes(.sections) {
            let contentQuery = SearchContentQuery(query)
            searchContentQuery = contentQuery
            if searchScope == .all {
                let monitor = Monitor.shared
                searchContentHits = NotesScreen.searchDocuments(monitor.noteDocuments, for: contentQuery)
                for todo in monitor.todos {
                    guard let match = contentQuery.match(in: todo.text) else { continue }
                    searchContentHits.append(SearchHit(title: todo.text,
                        path: todo.done ? "Дела › Выполнено" : "Дела › Входящие",
                        symbol: "checklist", target: .todo(todo.id), rank: match.rank))
                }
                for event in monitor.events {
                    guard let match = contentQuery.match(in: event.title) else { continue }
                    let date = DateFormatter.localizedString(from: event.start, dateStyle: .medium, timeStyle: event.allDay ? .none : .short)
                    searchContentHits.append(SearchHit(title: event.title, path: "Календарь › \(date)",
                        symbol: "calendar", target: .event(event.id), rank: match.rank))
                }
                if let assistant = builtScreens[9] as? AssistantScreen {
                    searchContentHits.append(contentsOf: assistant.searchHistory(for: contentQuery))
                }
            }
            if !searchScreensWarming, builtScreens.contains(where: { $0 == nil }) {
                searchScreensWarming = true
                DispatchQueue.main.async { [weak self] in self?.buildNextSearchScreen() }
            }
        }
        if quickResult == nil, !query.isEmpty, searchScope.includes(.files), !Monitor.isDemo {
            startFileSearch(query)
            if searchScope == .files && !AppLock.shared.isLocked {
                folderContents.start(query) { [weak self] hits in
                    guard let self, !AppLock.shared.isLocked else { return }
                    self.contentFiles = hits
                    self.showSearchResults(query)
                }
            }
        }
        showSearchResults(query)
    }

    private func startFileSearch(_ query: String) {
        let operation = BlockOperation()
        fileSearch = operation
        operation.addExecutionBlock { [weak self, weak operation] in
            guard let operation, !operation.isCancelled else { return }
            let home = FileManager.default.homeDirectoryForCurrentUser
            var hits = PaletteSearch.files(matching: query, in: home) { operation.isCancelled }
            let scopedFolders = FolderSearchScopeStore.shared.existingFolders()
            if !scopedFolders.isEmpty, !operation.isCancelled {
                let spotlightHits = FolderSpotlightSearcher.search(
                    query: query,
                    folders: scopedFolders,
                    maxResults: 12,
                    cancelled: { operation.isCancelled }
                ).map { hit in
                    SearchHit(
                        title: hit.fileName,
                        path: hit.folderDisplay,
                        symbol: "doc.text.magnifyingglass",
                        target: .file(hit.url),
                        rank: hit.matchedByName ? 1 : 3
                    )
                }
                hits.append(contentsOf: spotlightHits)
            }
            DispatchQueue.main.async { [weak self, weak operation] in
                guard let self, let operation, self.fileSearch === operation, !operation.isCancelled else { return }
                self.fileSearch = nil
                self.paletteFiles = hits
                self.showSearchResults(query)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self, weak operation] in
            guard let self, let operation, self.fileSearch === operation else { return }
            self.fileSearchQueue.addOperation(operation)
        }
    }

    private func showSearchResults(_ query: String) {
        let panel = searchResults ?? makeSearchResults()
        let hits = query.isEmpty ? [] : searchHits(for: query)
        panel.show(hits, query: query, scope: searchScope, searchingFiles: fileSearch != nil || folderContents.busy)
    }

    private func changeSearchScope(to scope: PaletteSearchScope) {
        guard let field = searchField, searchScope != scope else { return }
        searchScope = scope
        window?.makeFirstResponder(field)
        updateSearch(from: field, allowsEmpty: true)
    }

    func openFromShortcut(_ screen: Int) {
        if searchResults != nil {
            searchField?.stringValue = ""
            hideSearchResults()
        }
        window?.makeKeyAndOrderFront(nil)
        show(screen)
    }

    private func makeSearchResults() -> SearchResultsPanel {
        let panel = SearchResultsPanel()
        panel.onPick = { [weak self] hit in self?.open(hit) }
        panel.onScopeChange = { [weak self] scope in self?.changeSearchScope(to: scope) }
        if let root = rootView {
            root.addSubview(panel, positioned: .above, relativeTo: nil)
            NSLayoutConstraint.activate([
                panel.topAnchor.constraint(equalTo: pistachio == nil ? scroll.topAnchor : root.topAnchor, constant: pistachio == nil ? DesignSystem.Spacing.small : 66),
                panel.widthAnchor.constraint(equalToConstant: 480),
                panel.trailingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: pistachio == nil ? -DesignSystem.Spacing.section : -24),
            ])
        }
        searchResults = panel
        return panel
    }

    /// Служебно: набрать запрос в поиске, как человек, и вернуть, что нашлось.
    func typeInSearch(_ query: String) -> [String] {
        guard let field = searchField else { return [] }
        pistachio?.showSearch(true)
        field.isHidden = false
        window?.makeFirstResponder(field)
        field.stringValue = query
        searchFieldChanged(field)
        let deadline = Date().addingTimeInterval(10)
        while searchScreensWarming && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        return searchResults?.hits.map { "\($0.title) — \($0.path)" } ?? []
    }

    private func hideSearchResults() {
        pistachio?.showSearch(false)
        searchResults?.removeFromSuperview()
        searchResults = nil
        quickResult = nil
        searchContentQuery = nil
        searchContentHits = []
        fileSearch?.cancel()
        fileSearch = nil
        folderContents.stop()
        contentFiles = []
        paletteFiles = []
        paletteApplications = []
        searchScope = .all
    }

    /// Что нашлось: разделы, строки и карточки на их экранах, вкладки и пункты настроек.
    private func searchHits(for query: String) -> [SearchHit] {
        if let quickResult { return [quickResult] }
        var hits = searchContentHits + paletteApplications + paletteFiles + contentFiles
        if searchScope.includes(.commands) {
            for shortcut in LaunchShortcutActions.entries {
                if let rank = SearchHit.rank(of: shortcut.name, query: query) {
                    hits.append(SearchHit(title: shortcut.name, path: "Ярлыки", symbol: "link",
                                          target: .shortcut(shortcut.id), rank: rank))
                }
            }
            for command in CommandsCatalog.installed {
                if let rank = SearchHit.rank(of: command.title, query: query) {
                    hits.append(SearchHit(title: command.title, path: "Команды", symbol: command.symbol,
                                          target: .command(command), rank: rank))
                }
            }
            if let rank = SearchHit.rank(of: "Текстовые шаблоны", query: query) {
                hits.append(SearchHit(title: "Текстовые шаблоны", path: "Инструменты", symbol: "doc.text",
                                      target: .textTemplatesPanel, rank: rank))
            }
            for template in TextTemplateStore.shared.search(query) {
                let rank = SearchHit.rank(of: template.name, query: query) ?? 2
                hits.append(SearchHit(title: template.name, path: "Текстовый шаблон · Enter для копирования",
                                      symbol: "doc.on.doc", target: .textTemplate(template.id), rank: rank))
            }
        }
        if searchScope.includes(.sections) { hits.append(contentsOf: sectionSearchHits(for: query)) }
        var unique = Set<String>()
        return Array(hits.sorted(by: SearchHit.precedes).filter { unique.insert($0.identity).inserted }.prefix(9))
    }

    private func sectionSearchHits(for query: String) -> [SearchHit] {
        var hits: [SearchHit] = []
        let gestures = Localizer.shared.translate("Жесты")
        if let rank = [gestures, "Жесты", "Распознавание жестов"].compactMap({ SearchHit.rank(of: $0, query: query) }).min() {
            hits.append(SearchHit(title: gestures, path: Localizer.shared.translate("Ассистент"),
                                  symbol: "hand.raised", target: .gestures, rank: rank))
        }
        for section in WorkspaceNavigation.sections {
            let index = section.screen
            let shown = Localizer.shared.translate(section.title)
            let aliases: [String]
            switch index {
            case 8: aliases = ["Мозг", "Память Норы"]
            case 18: aliases = ["Кастомизация", "Внешний вид", "Тема Норы"]
            case WorkspaceNavigation.home: aliases = ["Дом", "Home Assistant", "Освещение", "Лампы"]
            case WorkspaceNavigation.quickTools: aliases = ["Тулбар", "Панель инструментов"]
            default: aliases = []
            }
            if let rank = ([shown, section.title] + aliases).compactMap({ SearchHit.rank(of: $0, query: query) }).min() {
                hits.append(SearchHit(title: shown, path: "Раздел", symbol: section.symbol,
                                      target: .section(index), rank: rank))
            }
            guard ![2, 9, 14, 15].contains(index), let screen = builtScreens[index] else { continue }
            var seen = Set<String>()
            func walk(_ view: NSView) {
                guard !view.isHidden else { return }
                if let field = view as? NSTextField, !field.isEditable {
                    let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    if text.count >= 2, text.count <= 60, !text.contains("\n"), text != shown, !seen.contains(text),
                       text.contains(where: { $0.isLetter }), !text.hasSuffix("."),
                       let rank = SearchHit.rank(of: text, query: query) {
                        seen.insert(text)
                        hits.append(SearchHit(title: text, path: shown, symbol: section.symbol,
                                              target: .item(index, field), rank: rank + 1))
                    }
                }
                view.subviews.forEach(walk)
            }
            walk(screen)
        }
        for entry in SettingsWindow.searchEntries() {
            let tab = Localizer.shared.translate(entry.tab)
            let text = Localizer.shared.translate(entry.text)
            if let rank = [text, entry.text].compactMap({ SearchHit.rank(of: $0, query: query) }).min() {
                let path = entry.section == nil ? "Настройки" : "Настройки › \(tab)"
                hits.append(SearchHit(title: text, path: path, symbol: entry.symbol,
                                      target: .settings(entry.tab, section: entry.section), rank: rank))
            }
        }
        return hits
    }

    /// Открыть найденное: раздел, место в нём (с подсветкой) или вкладку настроек.
    private func open(_ hit: SearchHit) {
        hideSearchResults()
        searchField?.stringValue = ""
        switch hit.target {
        case .phrase(let raw):
            guard !AppLock.shared.isLocked else { return }
            switch QuickPhrase.parse(raw) {
            case .timer(let seconds):
                Monitor.shared.startQuickTimer(seconds)
            case .reminder(let schedule):
                let dialog = NSAlert()
                dialog.messageText = "Что напомнить?"
                dialog.informativeText = DateFormatter.localizedString(from: schedule.due, dateStyle: .full, timeStyle: .short)
                    + (schedule.weekly == nil ? "" : " · каждую неделю")
                let input = NSTextField(string: schedule.text)
                input.frame.size = NSSize(width: 320, height: 26)
                input.placeholderString = "Например, позвонить"
                dialog.accessoryView = input
                dialog.window.initialFirstResponder = input
                dialog.addButton(withTitle: "Сохранить")
                dialog.addButton(withTitle: "Отмена")
                guard dialog.runModal() == .alertFirstButtonReturn, !AppLock.shared.isLocked else { return }
                let text = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, schedule.due > Date() else {
                    Monitor.shared.toast("Напоминание не сохранено. Проверьте текст и время.")
                    return
                }
                Monitor.shared.addReminder(text, at: schedule.due, weekly: schedule.weekly)
                Monitor.shared.toast("Напоминание сохранено")
            case nil: Monitor.shared.toast("Проверьте время в команде")
            }
        case .section(let index):
            show(index)
        case .gestures:
            GesturesWindow.show()
        case .item(let index, let view):
            show(index)
            // Когда экран доехал — прокрутить к найденному и мягко подсветить его.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                view.scrollToVisible(view.bounds.insetBy(dx: 0, dy: -60))
                Self.flash(view)
            }
        case .settings(let tab, let section):
            show(WorkspaceNavigation.settings, settingsTab: tab)
            if let section, let view = SettingsWindow.shared.sectionView(section) {
                Self.revealSearchRow(view)
            }
        case .shortcut(let id):
            Monitor.shared.toast(LaunchShortcutActions.open(id))
        case .textTemplatesPanel:
            TextTemplatesWindowController.show()
        case .textTemplate(let id):
            guard !AppLock.shared.isLocked,
                  let template = TextTemplateStore.shared.templates.first(where: { $0.id == id }) else { return }
            Monitor.shared.toast(TextTemplateStore.shared.insert(template))
        case .application(let url), .file(let url):
            if !Monitor.shared.openJournalFile(url, title: hit.title) {
                Monitor.shared.toast("Не удалось открыть «\(hit.title)».")
            }
        case .command(let command):
            CommandsCatalog.open(command)
        case .todo(let id):
            show(14)
            if let row = (current as? TodosScreen)?.revealTodo(id) { Self.revealSearchRow(row) }
        case .event(let id):
            show(15)
            if let row = (current as? CalendarScreen)?.revealEvent(id) { Self.revealSearchRow(row) }
        case .note(let id, let query):
            revealNote(id, query: query)
        case .chat(let id, let exchange, let mine):
            show(9)
            if let bubble = (current as? AssistantScreen)?.revealHistoryResult(id: id, exchange: exchange, mine: mine) {
                Self.flash(bubble, enclosing: false)
            }
        }
    }

    private static func revealSearchRow(_ row: NSView) {
        row.window?.layoutIfNeeded()
        row.scrollToVisible(row.bounds)
        flash(row, enclosing: false)
    }

    func revealNote(_ id: UUID, query: String? = nil) {
        show(2)
        (current as? NotesScreen)?.revealNote(id: id, query: query)
    }

    /// Подсветка найденного: карточка или строка вокруг него на секунду обводится акцентом.
    private static func flash(_ view: NSView, enclosing: Bool = true) {
        var target: NSView = view
        var ancestor = enclosing ? view.superview : nil
        while let current = ancestor {
            if current is CardView || current is HoverRowView { target = current; break }
            ancestor = current.superview
        }
        if enclosing, target === view, let parent = view.superview { target = parent }
        target.wantsLayer = true
        let old = (target.layer?.borderWidth ?? 0, target.layer?.borderColor)
        target.layer?.borderWidth = 2
        target.layer?.borderColor = Theme.accent.withAlphaComponent(0.8).cgColor
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.4
                target.layer?.borderWidth = old.0
                target.layer?.borderColor = old.1
            }
        }
    }

    /// Экраны, которые сейчас видны в сайдбаре.
    private var visibleSections: [Int] = []

    func section(at position: Int) -> NoraSection? {
        let screens = pistachio?.side.order ?? sidebar.keyboardScreens
        guard screens.indices.contains(position) else { return nil }
        return WorkspaceNavigation.sections.first { $0.screen == screens[position] }
    }

    func showSection(at position: Int) {
        if let section = section(at: position) { show(section.screen) }
    }

    var currentSectionIsFavorite: Bool { pistachio?.side.isFavorite(currentIndex) ?? sidebar.isFavorite(currentIndex) }

    func toggleCurrentFavorite() {
        if let pistachio { pistachio.side.toggleFavorite(currentIndex); return }
        sidebar.toggleFavorite(currentIndex)
    }

    func step(_ delta: Int) {
        let order = pistachio?.side.order ?? sidebar.keyboardScreens
        guard let current = order.firstIndex(of: currentIndex), !order.isEmpty else {
            if let next = delta >= 0 ? order.first : order.last { show(next) }
            return
        }
        show(order[(current + delta + order.count) % order.count])
    }

    private func canRestoreFrame(of window: NSWindow) -> Bool {
        !fullScreenTransition && !window.styleMask.contains(.fullScreen) && !window.inLiveResize
    }

    /// Remember the current window size after a live resize.
    func enforceUniformWindowSize() {
        guard let window, canRestoreFrame(of: window) else { return }
        frameRestoreTask?.cancel()
        frameRestoreTask = nil
        let frame = window.frame.isEmpty ? (desiredFrame ?? window.frame) : window.frame
        guard !frame.isEmpty else { return }
        let fitted = Self.fitToScreen(frame, window: window)
        if fitted != window.frame { window.setFrame(fitted, display: true) }
        desiredFrame = fitted
    }

    /// Окно целиком на экране: не шире и не выше видимой области и не за её краями.
    /// Раздел с широким содержимым растягивал окно, и оно уезжало за правый край экрана.
    static func fitToScreen(_ frame: NSRect, window: NSWindow) -> NSRect {
        guard let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return frame }
        return WorkspaceLayout.fitWindowFrame(frame, in: visible)
    }

    /// Отрисовывает окно в PNG — служебная проверка интерфейса без снятия экрана.
    func dumpSnapshot(to path: String) {
        if ProcessInfo.processInfo.environment["NORA_DUMP_LAYOUT"] != nil {
            layoutReport()
        }

        guard let window, let view = window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: URL(fileURLWithPath: path))
    }

    /// Служебный отчёт о раскладке: наложения соседей и подозрительные рамки.
    ///
    /// Прежний дамп печатал `frame` в системе координат родителя, обходил только
    /// текущий экран и до третьего уровня — сравнивать элементы из разных
    /// контейнеров по нему нельзя, отсюда «дамп врёт». Здесь всё приводится
    /// к координатам окна, а раскладка доводится до конца перед замером.
    func layoutReport() {
        guard let window, let root = window.contentView else { return }

        root.layoutSubtreeIfNeeded()
        window.layoutIfNeeded()

        func fmt(_ r: NSRect) -> String {
            "x=\(Int(r.origin.x.rounded())) y=\(Int(r.origin.y.rounded())) "
                + "w=\(Int(r.width.rounded())) h=\(Int(r.height.rounded()))"
        }

        var out: [String] = []
        let clip = scroll.contentView
        out.append("-- прокрутка: contentHost=\(fmt(contentHost.frame)) "
                   + "перевёрнут=\(contentHost.isFlipped) окно=\(fmt(clip.bounds)) "
                   + "видно=\(fmt(scroll.documentVisibleRect))")
        if let screen = current {
            out.append("-- экран: \(fmt(screen.frame)) в окне \(fmt(screen.convert(screen.bounds, to: root)))")
            if let firstStack = screen.subviews.compactMap({ $0 as? NSStackView }).first {
                let visible = scroll.documentVisibleRect
                var rows: [String] = []
                for (index, sub) in firstStack.arrangedSubviews.enumerated() {
                    let rect = sub.convert(sub.bounds, to: clip)
                    let off = visible.intersects(rect) ? "" : "  ← ВНЕ ВИДИМОГО"
                    rows.append("\(index): \(type(of: sub)) [\(fmt(rect))]\(off)")
                }
                out.append("-- блоки экрана: " + rows.joined(separator: " | "))
            }
        }

        struct Item {
            let view: NSView
            let rect: NSRect
            let path: String
            let parent: ObjectIdentifier?
        }
        var items: [Item] = []

        // Внутренности системных элементов управления (NSSwitch, NSButton, сегменты
        // и прочие) пересекаются сами с собой всегда — в отчёт о наложениях они не нужны.
        let controlClasses: Set<String> = ["NSSwitch", "NSSegmentedControl",
                                           "NSPopUpButton", "NSSlider", "NSComboBox",
                                           "NSSearchField", "NSProgressIndicator"]

        func walk(_ view: NSView, _ path: String, _ parent: ObjectIdentifier?, _ inControl: Bool) {
            if view.isHidden || view.alphaValue < 0.01 { return }
            let name = String(describing: type(of: view))
            let isControl = inControl || controlClasses.contains(name)
            if !isControl && !name.hasPrefix("_") {
                items.append(Item(view: view,
                                  rect: view.convert(view.bounds, to: root),
                                  path: path,
                                  parent: parent))
            }
            for (index, sub) in view.subviews.enumerated() {
                walk(sub, "\(path)/\(type(of: sub))[\(index)]", ObjectIdentifier(view), isControl)
            }
        }
        walk(root, String(describing: type(of: root)), nil, false)

        // Наложения ищем только между соседями по родителю: вложенные виды
        // пересекаются всегда, и это нормально.
        let layered: Set<String> = ["AuroraBackgroundView", "ToastOverlay"]
        var overlaps = 0
        for i in 0..<items.count {
            for j in (i + 1)..<items.count {
                let a = items[i]
                let b = items[j]
                guard let pa = a.parent, let pb = b.parent, pa == pb else { continue }
                if layered.contains(String(describing: type(of: a.view))) { continue }
                if layered.contains(String(describing: type(of: b.view))) { continue }
                // Внутренности обычных кнопок и чекбоксов — не наша вёрстка.
                if String(describing: type(of: a.view)) == "NSButton" { continue }
                if String(describing: type(of: b.view)) == "NSButton" { continue }
                // Затемнение под сайдбаром лежит поверх него намеренно.
                let inter = a.rect.intersection(b.rect)
                guard !inter.isNull, inter.width > 4, inter.height > 4 else { continue }
                overlaps += 1
                out.append("НАЛОЖЕНИЕ \(Int(inter.width))x\(Int(inter.height)) в \(fmt(inter)): "
                           + "\(a.path) [\(fmt(a.rect))] × \(b.path) [\(fmt(b.rect))]")
            }
        }

        // Видимый вид нулевого размера — обычно следствие нерешённых ограничений.
        for item in items where item.rect.width < 0.5 || item.rect.height < 0.5 {
            out.append("ПУСТОЙ РАЗМЕР: \(item.path) [\(fmt(item.rect))]")
        }

        out.append("-- видов: \(items.count), наложений: \(overlaps)")

        // Кнопки с подписями и рамками: по этому списку видно, что «съехало».
        var buttons: [String] = []
        for item in items {
            guard let button = item.view as? NSButton else { continue }
            let title = button.title.isEmpty ? "(значок)" : button.title
            let asked = (button as? PillButton)?.fixedHeight.map { String(format: "%.0f", $0) } ?? "—"
            // Какие ограничения высоты реально висят на самой кнопке.
            let heights = button.constraints
                .filter { ($0.firstItem as? NSView) === button && $0.firstAttribute == .height }
                .map { String(format: "%.0f", $0.constant) }
                .joined(separator: ",")
            buttons.append("\(title) [\(fmt(item.rect))] задано=\(asked) "
                           + "кадр=\(Int(button.frame.height)) ограничений=[\(heights)]")
        }
        if !buttons.isEmpty {
            out.append("-- кнопки: " + buttons.joined(separator: " | "))
        }

        // Поля ввода: по их рамкам видно, совпадает ли высота с соседней кнопкой.
        var fields: [String] = []
        for item in items {
            guard let field = item.view as? NSTextField, field.isEditable else { continue }
            fields.append("«\(field.placeholderString ?? "")» [\(fmt(item.rect))]")
        }
        if !fields.isEmpty {
            out.append("-- поля ввода: " + fields.joined(separator: " | "))
        }
        for line in out {
            FileHandle.standardError.write((line + "\n").data(using: .utf8)!)
        }
    }
}

// MARK: - Делегат приложения

/// Служебная проверка панели быстрых дел — печатает результат и выходит.
private func runToolsCheck() {
    ClipboardHistory.start()
    let board = NSPasteboard.general
    board.clearContents()
    board.setString("проверка буфера", forType: .string)
    RunLoop.current.run(until: Date().addingTimeInterval(2))
    print("буфер: записей \(ClipboardHistory.entries.count), "
          + "первая: \(ClipboardHistory.entries.first?.text ?? "—")")

    let before = MicMute.isMuted
    _ = MicMute.toggle()
    let muted = MicMute.isMuted
    print("микрофон: было \(before), стало \(muted)")
    _ = MicMute.toggle()
    print("микрофон: вернули \(MicMute.isMuted)")

    KeepAwake.start(minutes: 1)
    print("сон: включено \(KeepAwake.isOn) — \(KeepAwake.statusText)")
    KeepAwake.stop()
    print("сон: выключено \(KeepAwake.isOn)")
    fflush(stdout)
    NSApp.terminate(nil)
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    @MainActor @objc private func tryPistachio(_ sender: NSMenuItem) { Pistachio.offerSwitch() }

    @MainActor @objc private func changeOverview(_ sender: NSMenuItem) {
        guard PistachioStyle.allCases.indices.contains(sender.tag) else { return }
        Pistachio.selectStyle(PistachioStyle.allCases[sender.tag])
    }

    /// Вернулись в Нору — курсор точно виден. Страницы в Норе (плеер, клип) могут прятать
    /// курсор над видео; если это зацепило всю программу, он пропадал до перезапуска.
    func applicationDidBecomeActive(_ notification: Notification) {
        NSCursor.setHiddenUntilMouseMoves(false)
        NSCursor.unhide()
        NSCursor.arrow.set()
    }

    /// Состояние команд текущего окна отражается в меню «Вид».
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(changeOverview(_:)) {
            menuItem.state = menuItem.tag == PistachioStyle.allCases.firstIndex(of: .preferred()) ? .on : .off
            return !AppLock.shared.isLocked
        }
        switch menuItem.action {
        case #selector(openPetChatFromMenu(_:)):
            return PetWindowController.live?.canOpenMiniChat == true
        case #selector(showSectionByIDFromMenu(_:)), #selector(newChatFromMenu(_:)),
             #selector(newNoteFromMenu(_:)), #selector(dailyNoteFromMenu(_:)),
             #selector(openJournalFromMenu(_:)), #selector(focusSearch(_:)):
            return shortcutController != nil
        default:
            break
        }
        if menuItem.action == #selector(goBackFromMenu(_:)) {
            return controller?.canGoBack == true && controller?.window?.isKeyWindow == true
        }
        if menuItem.action == #selector(showSectionFromMenu(_:)) {
            let section = controller?.section(at: menuItem.tag)
            menuItem.isHidden = section == nil
            if let section { menuItem.title = section.title }
            return section != nil
        }
        if menuItem.action == #selector(toggleCurrentFavoriteFromMenu(_:)) {
            guard let controller else { return false }
            if InterfaceLayout.active == .pistachio, controller.currentIndex == 21 { return false }
            menuItem.title = controller.currentSectionIsFavorite ? "Убрать из избранного" : "Добавить в избранное"
        }
        return true
    }

    /// Все вложенные виды — для служебных проверок.
    static func allViews(in view: NSView?) -> [NSView] {
        guard let view else { return [] }
        return [view] + view.subviews.flatMap { allViews(in: $0) }
    }

    private var controller: NoraWindowController?
    /// Питомец на рабочем столе (плавающее окно).
    private var petController: PetWindowController?

    /// Ссылки nora://… — из виджета на рабочем столе.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            // Файл темы, открытый двойным щелчком.
            if url.isFileURL, url.pathExtension.lowercased() == "noratheme" { ThemeShare.openFile(url) }
            else { WidgetFeed.handle(url) }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Автообновление поднимаем до всех проверок — его тоже проверяем.
        Updater.shared.start()
        // Иконка, выбранная в «Оформлении», — в Доке с первой секунды.
        AppIcons.applyToDock()
        // Язык интерфейса: русский, английский или свой.
        Localizer.shared.start()
        // Вход в аккаунт убран — имя и @username переезжают в профиль.
        // Служебные запуски (NORA_…) настройки человека не трогают.
        if !ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("NORA_") }) {
            Profile.migrateFromAccount()
            // Музыка Норы — в Пункте управления и на медиаклавишах.
            NowPlayingBridge.shared.start()
            // Жесты наушников: двойное нажатие на AirPods — следующий трек, тройное — предыдущий.
            // Музыка из сервисов звучит внутри страницы, и система отдаёт команду ей, а не Норе.
            MediaKeys.shared.canHandle = {
                let monitor = Monitor.shared
                return monitor.externalSource == nil && monitor.currentTrackPath != nil
            }
            MediaKeys.shared.perform = { action in
                let monitor = Monitor.shared
                switch action {
                case .playPause: monitor.togglePlay()
                case .next: monitor.nextTrack()
                case .previous: monitor.previousTrack()
                }
            }
            MediaKeys.shared.start()
            // Нора из любой программы по сочетанию клавиш (⌥ Пробел по умолчанию).
            NSApp.servicesProvider = CapturePanel.shared
            QuickNora.register()
            // Плавающая панель быстрых дел: буфер обмена, «Mac не спит», тишина микрофона.
            ToolsPanel.register()
            // Задачи по расписанию: «каждое утро в 9:00 — сводка в Telegram».
            Schedule.start()
            // Значок в строке меню, свои сочетания клавиш, реакции аватара и отчёт о сбое прошлого запуска.
            MenuBarItem.shared.start()
            Hotkeys.register()
            PetReaction.startWatching()
            CrashReport.checkOnLaunch()
            // Виджет на рабочем столе: что играет и что дальше.
            WidgetFeed.start()
            // Закончился месяц — плейлист из его топа песен; проверяем при запуске и раз в 6 часов.
            Monitor.shared.makeMonthlyTopPlaylists()
            YearWrap.showIfYearEnds()
            Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { _ in
                Monitor.shared.makeMonthlyTopPlaylists()
                YearWrap.showIfYearEnds()
            }
            // Сайты, которые Нора уже открывала раньше, — в «Мои команды» (один раз, по журналу).
            CommandsStore.backfill(from: Monitor.shared.commands.map(\.text))
            // Бот Telegram, если подключён: слушаем сообщения от вас.
            TelegramBridge.shared.start()
            // Первый запуск после обновления — плашка «Что нового» по центру экрана.
            let hadSavedSection = UserDefaults.standard.object(forKey: "nora_section") != nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                Changelog.showIfUpdated(hadSavedSection: hadSavedSection)
            }
        }

        // Служебно: NORA_EXPORT_ICONS=<папка> — набор для AppIcon.icns и лист со всеми иконками.
        if let dir = ProcessInfo.processInfo.environment["NORA_EXPORT_ICONS"] {
            AppIcons.export(to: URL(fileURLWithPath: dir))
            print("иконки: выгружены в \(dir)")
            NSApp.terminate(nil)
            return
        }

        /* Служебная проверка обновления: NORA_UPDATE_TEST=<адрес appcast.xml> —
           тихо, без окон, спросить список обновлений и напечатать итог. */
        // Служебно: NORA_UPDATE_INSTALL_TEST=1 (+ NORA_UPDATE_FOLDER/TARGET) — найти и поставить обновление.
        if ProcessInfo.processInfo.environment["NORA_UPDATE_INSTALL_TEST"] != nil {
            Updater.shared.checkNow()
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
                print("обновление: состояние — " + Updater.shared.statusText)
                NSApp.terminate(nil)
            }
            return
        }
        if let feed = ProcessInfo.processInfo.environment["NORA_UPDATE_TEST"] {
            Monitor.shared.updatesFeedURL = feed
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            Updater.shared.checkQuietly()
            RunLoop.current.run(until: Date().addingTimeInterval(20))
            let found = Updater.shared.foundUpdate
            print("обновление: итог = " + (found.map { "нашлось новее — \($0)" } ?? "новее нет"))
            print("обновление: проверка завершилась = \(Updater.shared.checkFinished)")
            NSApp.terminate(nil)
            return
        }

        /* Служебная проверка связи: NORA_MQTT_TEST=хост:порт — подключиться к брокеру,
           отправить команду и дождаться ответа Норы. Темы задаются через
           NORA_MQTT_TEST_TOPICS=тема-команд,тема-ответов. Настройки человека
           не портим: что было — вернём на место. */
        if let target = ProcessInfo.processInfo.environment["NORA_MQTT_TEST"] {
            let savedOn = Monitor.shared.mqttEnabled
            let savedHost = Monitor.shared.mqttHost
            let savedPort = Monitor.shared.mqttPort
            let savedCmd = Monitor.shared.mqttTopicCommand
            let savedResp = Monitor.shared.mqttTopicResponse

            let parts = target.split(separator: ":")
            if let host = parts.first { Monitor.shared.mqttHost = String(host) }
            if parts.count > 1, let port = Int(parts[1]) { Monitor.shared.mqttPort = port }
            if let topics = ProcessInfo.processInfo.environment["NORA_MQTT_TEST_TOPICS"] {
                let split = topics.split(separator: ",")
                if split.count == 2 {
                    Monitor.shared.mqttTopicCommand = split[0].trimmingCharacters(in: .whitespaces)
                    Monitor.shared.mqttTopicResponse = split[1].trimmingCharacters(in: .whitespaces)
                }
            }
            Monitor.shared.mqttEnabled = true
            print("связь: брокер \(Monitor.shared.mqttHost):\(Monitor.shared.mqttPort), "
                  + "темы \(Monitor.shared.mqttTopicCommand) → \(Monitor.shared.mqttTopicResponse)")

            Monitor.shared.mqttConnect()
            RunLoop.current.run(until: Date().addingTimeInterval(4))
            print("связь: состояние = \(Monitor.shared.mqttStatus)")
            print("связь: отправка = \(Monitor.shared.mqttSend("проверка связи"))")

            for _ in 0..<25 {
                if !Monitor.shared.mqttReply.isEmpty { break }
                RunLoop.current.run(until: Date().addingTimeInterval(1))
            }
            let reply = Monitor.shared.mqttReply
            print("связь: ответ Норы = " + (reply.isEmpty ? "не пришёл" : reply))

            Monitor.shared.mqttDisconnect()
            Monitor.shared.mqttEnabled = savedOn
            Monitor.shared.mqttHost = savedHost
            Monitor.shared.mqttPort = savedPort
            Monitor.shared.mqttTopicCommand = savedCmd
            Monitor.shared.mqttTopicResponse = savedResp
            NSApp.terminate(nil)
            return
        }

        /* Служебно: NORA_TOOLS_CHECK=1 — проверить быстрые дела без окон:
           история буфера, тишина микрофона и запрет сна. */
        if ProcessInfo.processInfo.environment["NORA_TOOLS_CHECK"] != nil {
            runToolsCheck()
            return
        }

        /* Служебная само-проверка: NORA_SELF_TEST=1 — прогнать операции со
           списками и убедиться, что отмена возвращает удалённое, печатает
           результат и выходит, не открывая окна. */
        if ProcessInfo.processInfo.environment["NORA_SELF_TEST"] != nil {
            // Самотест работает с теми же настройками, что и настоящая Нора: сохраняем их до проверок
            // и возвращаем после — иначе в журнале команд оставались «проверка таймера» и прочее.
            let domain = Bundle.main.bundleIdentifier ?? "ru.nora.desktop"
            let saved = UserDefaults.standard.persistentDomain(forName: domain) ?? [:]
            buildMenu()
            runSelfTest()
            // Отложенные записи проверок (таймеры, журнал) успевают уйти — и только потом возвращаем настройки.
            // Выходим сразу, без applicationWillTerminate: он сохранил бы проверочные данные ещё раз.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                UserDefaults.standard.setPersistentDomain(saved, forName: domain)
                UserDefaults.standard.synchronize()
                fflush(stdout)
                exit(0)
            }
            return
        }

        /* Служебно: NORA_SHORTCUTS_CHECK=1 — собрать главное меню и напечатать
           шпаргалку горячих клавиш — то же, что показывает окно «Горячие клавиши». */
        if ProcessInfo.processInfo.environment["NORA_SHORTCUTS_CHECK"] != nil {
            buildMenu()
            let entries = ShortcutCatalog.entries(from: NSApp.mainMenu)
            let sections = Set(entries.map(\.section))
            print("шпаргалка: разделов — \(sections.count), сочетаний — \(entries.count)")
            for entry in entries {
                print("\(entry.section) · \(entry.title) = \(entry.keys)")
            }
            fflush(stdout)
            exit(0)
        }

        /* Служебный режим: NORA_SPEECH_CHECK=<файл> — распознать готовый звук
           тем же движком, что и микрофон. Нужен, чтобы понять, молчит движок
           или запись с микрофона. */
        if let path = ProcessInfo.processInfo.environment["NORA_SPEECH_CHECK"] {
            runSpeechCheck(path: path)
            return
        }

        /* Служебно: NORA_NEWS_CHECK=<ссылка> — найти у издания ленту, напечатать
           заголовки за день и текст первой статьи. Проверка на живых сайтах. */
        if let site = ProcessInfo.processInfo.environment["NORA_NEWS_CHECK"] {
            DispatchQueue.global().async {
                let value = site.hasPrefix("http") ? site : "https://" + site
                let load = NewsReader.loadOutlet(site: value, feed: nil)
                print("издание: \(load.name ?? "—") · лента: \(load.feed ?? "нет") · ошибка: \(load.error ?? "нет")")
                let today = NewsReader.today(load.items)
                print("заголовков всего \(load.items.count), за день \(today.items.count), свежие: \(today.fresh)")
                for item in today.items.prefix(5) {
                    print("  • \(item.date.map { "\($0)" } ?? "без даты") — \(item.title)")
                }
                if let first = today.items.first {
                    let article = NewsReader.loadArticle(first)
                    print("статья: \(article.failed ? "НЕ ДОСТАЛАСЬ" : "ок"), абзацев \(article.paragraphs.count), картинка: \(article.image ?? "нет")")
                    for paragraph in article.paragraphs.prefix(3) { print("  ¶ " + String(paragraph.prefix(160))) }
                }
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
            return
        }

        /* Служебно: NORA_PET_SNAPSHOT=<папка> — снимки живого аватара: каждый образ
           с открытыми и закрытыми глазами, с открытым ртом, днём и ночью. */
        if let dir = ProcessInfo.processInfo.environment["NORA_PET_SNAPSHOT"] {
            // Свои образы — сначала вырезаем фигуру, как это сделает окно Норы.
            for outfit in CustomOutfit.all where outfit.cutout == nil || outfit.faceChecked != true {
                print("вырезка \(outfit.key): " + (CustomOutfit.prepareCutout(outfit) != nil ? "готово" : "не вышло"))
            }
            for option in PetAccessory.shared.options {
                let states: [(String, LivingAvatarView.Expression, CGFloat, Bool, Int)] = [
                    ("open", .normal, 0, false, 13), ("closed", .normal, 0, true, 13),
                    ("talk", .normal, 0.8, false, 19), ("sleepy", .sleepy, 0, false, 23),
                    ("noroom", .normal, 0, false, 13),
                ]
                let talks: [(String, Monitor.Conversation)] = [("listen", .listening), ("think", .thinking)]
                for (name, state) in talks {
                    if let rep = PetWindowController.renderSnapshot(outfit: option.key, expression: .normal, mouth: 0,
                                                                    blink: false, hour: 13, conversation: state) {
                        try? rep.representation(using: .png, properties: [:])?
                            .write(to: URL(fileURLWithPath: "\(dir)/\(option.key)-\(name).png"))
                    }
                }
                for (name, expression, mouth, blink, hour) in states {
                    if let rep = PetWindowController.renderSnapshot(outfit: option.key, expression: expression,
                                                                    mouth: mouth, blink: blink, hour: hour) {
                        try? rep.representation(using: .png, properties: [:])?
                            .write(to: URL(fileURLWithPath: "\(dir)/\(option.key)-\(name).png"))
                    }
                }
            }
            NSApp.terminate(nil)
            return
        }

        /* Служебно: NORA_PERSON_CHECK=<видео> и NORA_PERSON_OUT=<папка> — разобрать видео как из папки
           «Нора — видео»: напечатать кусочки и секунды речи, сложить кадры и запись голоса в папку
           и удалить всё за собой (список образов не трогается). */
        if let video = ProcessInfo.processInfo.environment["NORA_PERSON_CHECK"] {
            DispatchQueue.global().async {
                let started = Date()
                let out = ProcessInfo.processInfo.environment["NORA_PERSON_OUT"]
                // Фото — поза: печатаем качество и рисуем найденные глаза и рот поверх.
                if PersonVideoProcessor.isPhoto(URL(fileURLWithPath: video)) {
                    do {
                        let clip = try PersonVideoProcessor.processPhoto(URL(fileURLWithPath: video), id: "check")
                        let quality = String(format: "%.2f", clip.quality)
                        print("человек: поза — качество " + quality + ", лицо найдено: \(clip.face.eyes.count == 2)")
                        if let out, let still = PersonProfile.frames(of: clip).first {
                            let size = PersonProfile.canvas
                            let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                                    bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                            context.setFillColor(NSColor(white: 0.85, alpha: 1).cgColor)
                            context.fill(CGRect(origin: .zero, size: size))
                            context.draw(still, in: CGRect(origin: .zero, size: size))
                            context.setStrokeColor(NSColor.systemPink.cgColor)
                            context.setLineWidth(2)
                            let face = clip.face
                            for eye in face.eyes {
                                let w = eye.size.width * size.width, h = eye.size.height * size.height
                                context.strokeEllipse(in: CGRect(x: eye.center.x * size.width - w / 2,
                                                                 y: (1 - eye.center.y) * size.height - h / 2, width: w, height: h))
                            }
                            let mw = face.mouthWidth * size.width
                            context.stroke(CGRect(x: face.mouth.x * size.width - mw / 2, y: (1 - face.mouth.y) * size.height - 3,
                                                  width: mw, height: 6))
                            try? NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])?
                                .write(to: URL(fileURLWithPath: out + "/pose.png"))
                        }
                    } catch {
                        print("человек: ошибка — " + error.localizedDescription)
                    }
                    try? FileManager.default.removeItem(at: PersonProfile.root)
                    DispatchQueue.main.async { NSApp.terminate(nil) }
                    return
                }
                do {
                    let result = try PersonVideoProcessor.process(URL(fileURLWithPath: video), id: "check") { step in
                        print("человек: " + step)
                    }
                    for clip in result.clips {
                        print(String(format: "человек: кусочек %@ — кадров %d, качество %.2f", clip.kind.rawValue,
                                     clip.frameCount, clip.quality))
                        let frames = PersonProfile.frames(of: clip)
                        if let out, let middle = frames.dropFirst(frames.count / 2).first {
                            try? NSBitmapImageRep(cgImage: middle).representation(using: .png, properties: [:])?
                                .write(to: URL(fileURLWithPath: out + "/person-\(clip.kind.rawValue).png"))
                        }
                    }
                    print(String(format: "человек: речи %.1f с, всего %.1f с", result.speech, Date().timeIntervalSince(started)))
                    if let out {
                        try? FileManager.default.copyItem(at: PersonProfile.voiceFolder.appendingPathComponent("check.wav"),
                                                          to: URL(fileURLWithPath: out + "/voice/check.wav"))
                    }
                } catch {
                    print("человек: ошибка — " + error.localizedDescription)
                }
                try? FileManager.default.removeItem(at: PersonProfile.root)
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
            return
        }

        // Служебно: NORA_SERVICE_PLAY_CHECK=<ссылка на трек> — включить трек сервиса в Норе, дождаться,
        // пока пойдёт время, сразу поставить на паузу и напечатать, что было.
        // NORA_SERVICE_PLAY_CHECK=monitor — то же через плеер Норы: первый импортированный плейлист с начала.
        if ProcessInfo.processInfo.environment["NORA_SERVICE_PLAY_CHECK"] == "monitor" {
            let monitor = Monitor.shared
            guard let index = monitor.playlists.firstIndex(where: { $0.isImported }) else { print("нет плейлиста"); NSApp.terminate(nil); return }
            print(monitor.playPlaylist(at: index))
            let limit = Double(ProcessInfo.processInfo.environment["NORA_SERVICE_SECONDS"] ?? "") ?? 0
            if limit > 0 {
                // Долгая проверка: дослушать и посмотреть, переключится ли на следующий трек.
                for second in stride(from: 5.0, through: limit, by: 5.0) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + second) {
                        print("\(Int(second)) с: «\(monitor.trackTitle)», играет \(monitor.isPlaying), \(Int(monitor.trackPosition)) из \(Int(monitor.trackDuration))")
                        fflush(stdout)
                    }
                }
                // Перемотка: на 8-й секунде — к 60-й.
                // NORA_SERVICE_TAIL=<секунды> — перемотать к концу трека, чтобы проверить переход к следующему.
                let tail = Double(ProcessInfo.processInfo.environment["NORA_SERVICE_TAIL"] ?? "")
                DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                    let target = tail.map { monitor.trackDuration - $0 } ?? 60
                    monitor.seek(to: target)
                    print("перемотка к \(Int(target))")
                }
                for second in [6.0, 9.0, 12.0, 16.0] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + second) {
                        ServicePlayer.shared.debugState { print("\(Int(second)) с, элемент: \($0)"); fflush(stdout) }
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + limit + 1) { NSApp.terminate(nil) }
                return
            }
            for second in stride(from: 2.0, through: 10.0, by: 2.0) {
                DispatchQueue.main.asyncAfter(deadline: .now() + second) {
                    print("\(Int(second)) с: «\(monitor.trackTitle)» — \(monitor.trackArtist), играет \(monitor.isPlaying), "
                          + "\(Int(monitor.trackPosition)) из \(Int(monitor.trackDuration)) с, строка \(monitor.currentTrackPath != nil)")
                    fflush(stdout)
                    if second >= 6, monitor.isPlaying { monitor.togglePlay(); print("пауза: играет \(monitor.isPlaying)") }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { NSApp.terminate(nil) }
            return
        }
        if let link = ProcessInfo.processInfo.environment["NORA_SERVICE_PLAY_CHECK"] {
            let started = Date()
            var paused = false
            ServicePlayer.shared.onState = { playing, position, _ in
                print(String(format: "%.1f с: играет %@, позиция %@", Date().timeIntervalSince(started),
                             playing ? "да" : "нет", position.map { String(format: "%.0f", $0) } ?? "—"))
                fflush(stdout)
                if !paused, playing, (position ?? 0) >= 2 || Date().timeIntervalSince(started) > 12 {
                    paused = true
                    ServicePlayer.shared.pause()
                    print("пауза нажата")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { NSApp.terminate(nil) }
                }
            }
            print("встроенный плеер: \(ServicePlayer.shared.play(link))")
            for delay in [4.0, 9.0, 15.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    ServicePlayer.shared.debugState { print("страница: \($0)"); fflush(stdout) }
                }
            }
            let limit = Double(ProcessInfo.processInfo.environment["NORA_SERVICE_SECONDS"] ?? "") ?? 25
            if limit > 25 { paused = true }  // долгая проверка — не ставим на паузу, смотрим, где остановится
            ServicePlayer.shared.onEnded = { print(String(format: "%.1f с: трек кончился", Date().timeIntervalSince(started))); fflush(stdout) }
            DispatchQueue.main.asyncAfter(deadline: .now() + limit) { NSApp.terminate(nil) }
            return
        }

        // Служебно: NORA_WHATSNEW_SNAPSHOT=<файл.png> — показать плашку «Что нового» этой версии и снять её.
        if let file = ProcessInfo.processInfo.environment["NORA_WHATSNEW_SNAPSHOT"] {
            if let entry = Changelog.entry(for: Changelog.currentVersion) ?? Changelog.entries().first { Changelog.show(entry) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                if let view = NSApp.windows.first(where: { $0.isVisible && $0.level == .floating })?.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                }
                NSApp.terminate(nil)
            }
            return
        }

        // Служебно: NORA_EXPANDED_SNAPSHOT=<файл.png> — открыть большой плеер поверх окна и снять его.
        // Служебно: NORA_WEATHER_CHECK=1 — загрузить погоду по-настоящему и напечатать, что пришло.
        if ProcessInfo.processInfo.environment["NORA_WEATHER_CHECK"] != nil {
            let monitor = Monitor.shared
            monitor.refreshWeather()
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
                let report = monitor.weatherReport
                print("погода: «\(monitor.weatherText)», прогноз \(report.map { "\($0.temp)° \($0.description), дней \($0.days.count), часов \($0.upcomingHours.count)" } ?? "нет")")
                exit(0)
            }
        }

        // Служебно: NORA_SEARCH_CHECK=<запрос> — набрать в поиске и напечатать результаты.
        if let query = ProcessInfo.processInfo.environment["NORA_SEARCH_CHECK"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                for line in self?.controller?.typeInSearch(query) ?? [] { print("поиск: \(line)") }
                fflush(stdout)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 14) { exit(0) }
        }

        // Служебно: NORA_CLIP_CHECK=<ссылка YouTube> — открыть клип внутри Норы и подержать 20 секунд.
        if let link = ProcessInfo.processInfo.environment["NORA_CLIP_CHECK"], let url = URL(string: link) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                guard let window = NSApp.windows.first(where: { $0.identifier == NoraWindowController.workspaceWindowIdentifier }), let host = window.contentView else { exit(1) }
                ClipViewer.show(video: url, title: "Проверка клипа", artist: "Нора", over: host)
                print("клип: id \(ClipViewer.videoID(url) ?? "нет")")
                fflush(stdout)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 23) { exit(0) }
        }

        if let file = ProcessInfo.processInfo.environment["NORA_EXPANDED_SNAPSHOT"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                guard let window = NSApp.windows.first(where: { $0.identifier == NoraWindowController.workspaceWindowIdentifier }), let host = window.contentView else { exit(1) }
                NowPlayingExpanded.show(over: host)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplay(in: host.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                    }
                    exit(0)
                }
            }
        }

        // Служебно: NORA_QUICK_SNAPSHOT=<файл.png> — открыть строку быстрого вызова и снять её.
        if let file = ProcessInfo.processInfo.environment["NORA_QUICK_SNAPSHOT"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                QuickNora.show()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    guard let panel = NSApp.windows.first(where: { $0 is QuickPanel }), let view = panel.contentView,
                          let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(1) }
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                    print("быстрый вызов: окно \(Int(panel.frame.width))×\(Int(panel.frame.height))")
                    exit(0)
                }
            }
        }

        // Служебно: NORA_MONTH_TOP_CHECK=2026-10 — какие треки попадут в плейлист месяца (ничего не сохраняет).
        if let month = ProcessInfo.processInfo.environment["NORA_MONTH_TOP_CHECK"] {
            let monitor = Monitor.shared
            let top = Monitor.monthTop(monitor.trackListeningLog, month: month)
            let found = top.filter { monitor.libraryTrack(forTop: $0.artist) != nil }
            print("\(Monitor.monthTitle(month)): песен в топе \(top.count), есть в плейлистах \(found.count)")
            for entry in top.prefix(8) {
                print("  \(monitor.libraryTrack(forTop: entry.artist) == nil ? "нет" : "ок ") \(Int(entry.seconds / 60)) мин — \(entry.artist)")
            }
            exit(0)
        }

        // Служебно: NORA_AVATAR_SET_CHECK=<картинка> — поставить аватар, проверить файл и сразу убрать.
        if let file = ProcessInfo.processInfo.environment["NORA_AVATAR_SET_CHECK"] {
            let ok = Profile.setAvatar(from: URL(fileURLWithPath: file))
            print("аватар: поставлен \(ok), файл \(FileManager.default.fileExists(atPath: Profile.avatarURL.path)), "
                  + "картинка \(Profile.avatar?.size ?? .zero)")
            Profile.removeAvatar()
            exit(0)
        }

        // Служебно: NORA_AVATAR_PICK_CHECK=1 — нажать «Аватар…» в настройках и напечатать, что за окно открылось.
        if let mode = ProcessInfo.processInfo.environment["NORA_AVATAR_PICK_CHECK"] {
            // «full» — как в настоящей Норе: сначала всё окно и службы, потом настройки.
            let delay: Double = mode == "full" ? 6 : 1
            DispatchQueue.main.asyncAfter(deadline: .now() + delay - 1) { SettingsWindow.shared.show(tab: "Профиль") }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                let button = NSApp.windows.flatMap { Self.allViews(in: $0.contentView) }
                    .compactMap { $0 as? NSButton }.first { $0.title.contains("Аватар") }
                print("кнопка: \(button != nil), включена: \(button?.isEnabled ?? false)")
                DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) {
                    for window in NSApp.windows where window.isVisible || window.isSheet {
                        print("окно: \(type(of: window)) «\(window.title)» видно=\(window.isVisible) лист=\(window.isSheet) "
                              + "рамка=\(window.frame) уровень=\(window.level.rawValue) альфа=\(window.alphaValue)")
                    }
                    print("модальное: \(NSApp.modalWindow.map { String(describing: type(of: $0)) } ?? "нет")")
                    fflush(stdout)
                    exit(0)
                }
                button?.performClick(nil)
            }
            if mode != "full" { return }
        }

        // Служебно: NORA_AVATAR_PICKER_SNAPSHOT=<файл.png> — открыть окно выбора аватара и снять его.
        if let file = ProcessInfo.processInfo.environment["NORA_AVATAR_PICKER_SNAPSHOT"] {
            AvatarPicker.show()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                if let view = NSApp.windows.first(where: { $0.title == "Аватар" })?.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                    (Theme.customBackground ?? Theme.auroraBottom).setFill()
                    NSRect(origin: .zero, size: rep.size).fill()
                    NSGraphicsContext.restoreGraphicsState()
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                }
                exit(0)
            }
            return
        }

        // Служебно: NORA_SETTINGS_SNAPSHOT=<файл.png> — открыть «Настройки Норы» и снять окно.
        if let file = ProcessInfo.processInfo.environment["NORA_SETTINGS_SNAPSHOT"] {
            SettingsWindow.shared.show()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                // Всё окно целиком, с прокручиваемой частью.
                let content = NSApp.windows.first(where: { $0.title == "Настройки Норы" || $0.title == "Nora Settings" })?.contentView
                if let view = content,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    // Фон окна под содержимым: у прокручиваемой части своего фона нет.
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                    (Theme.customBackground ?? Theme.auroraBottom).setFill()
                    NSRect(origin: .zero, size: rep.size).fill()
                    NSGraphicsContext.restoreGraphicsState()
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                }
                NSApp.terminate(nil)
            }
            return
        }

        // Служебно: NORA_LYRICS_CHECK=<файл.png> — найти страницу текста для двух песен, открыть окно и снять его.
        if let file = ProcessInfo.processInfo.environment["NORA_LYRICS_CHECK"] {
            Lyrics.find(title: "Песня, которой точно нет 12345", artist: "Никто") { print("нет текста: \($0 == nil)") }
            Lyrics.find(title: "101 причина (prod. by OSA)", artist: "VILLIAN, OG Buda") { page in
                print("страница: \(page?.absoluteString ?? "нет")")
                fflush(stdout)
                guard let page else { NSApp.terminate(nil); return }
                let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 1040, height: 660), styleMask: [.titled],
                                      backing: .buffered, defer: false)
                window.title = "Текст песни"
                window.contentView = NSView()
                window.orderFront(nil)
                Lyrics.show(title: "101 причина (prod. by OSA)", artist: "VILLIAN, OG Buda", cover: nil, page: page,
                            over: window.contentView!)
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                    if let view = NSApp.windows.first(where: { $0.title == "Текст песни" })?.contentView,
                       let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                        view.cacheDisplay(in: view.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                    }
                    NSApp.terminate(nil)
                }
            }
            return
        }

        // Служебно: NORA_IMPORT_CHECK=<ссылки через пробел> — скачать плейлисты из сервисов и напечатать, ничего не сохраняя.
        if let links = ProcessInfo.processInfo.environment["NORA_IMPORT_CHECK"] {
            DispatchQueue.global().async {
                for link in links.split(separator: " ").map(String.init) {
                    do {
                        // Тот же путь, что и в импорте: профиль раскрывается в список плейлистов.
                        let expanded = try MusicImport.links(for: link)
                        if expanded.count > 1 {
                            print("профиль: \(expanded.count) плейлистов")
                            continue
                        }
                        let list = try MusicImport.fetch(expanded[0])
                        let first = list.tracks.first.map { "\($0.artists) — \($0.title), \(Int($0.duration)) с, \($0.webURL)" } ?? ""
                        print("\(MusicImport.service(for: link)?.title ?? "?"): «\(list.title)», треков \(list.tracks.count), "
                              + "обложка \(list.coverURL != nil), \(list.note ?? "всё"); первый: \(first)")
                    } catch {
                        print("ошибка \(link): \(error.localizedDescription)")
                    }
                }
                fflush(stdout)
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
            return
        }

        // Служебно: NORA_LIBRARY_CHECK=<ключ образа> — собрать живой аватар из готовых кадров и напечатать, что вышло.
        if let key = ProcessInfo.processInfo.environment["NORA_LIBRARY_CHECK"], let outfit = CustomOutfit.find(key) {
            DispatchQueue.global().async {
                let frames = VideoAvatarMaker.frames(of: outfit)
                let folder = CustomOutfit.folder.appendingPathComponent(outfit.key, isDirectory: true)
                let library = FrameLibrary.make(frames: frames, metrics: FrameMetrics.load(folder: folder, frames: frames))
                print("образ: кадров \(frames.count), поз покоя \(library.rest.count), речи \(library.talk.count)")
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
            return
        }

        /* Служебно: NORA_VIDEO_AVATAR_CHECK=<видео> и NORA_VIDEO_AVATAR_OUT=<папка> — сделать
           аватар из видео, напечатать итог, снять первый и средний кадр и удалить пробный образ. */
        if let video = ProcessInfo.processInfo.environment["NORA_VIDEO_AVATAR_CHECK"] {
            DispatchQueue.global().async {
                let started = Date()
                do {
                    let outfit = try VideoAvatarMaker.make(from: URL(fileURLWithPath: video), title: "Проверка",
                                                           progress: { _ in }, cancelled: { false })
                    let frames = VideoAvatarMaker.frames(of: outfit)
                    print(String(format: "видео-аватар: кадров %d, рот найден на %d, %.1f с",
                                 frames.count, outfit.mouthTrack?.count ?? 0, Date().timeIntervalSince(started)))
                    let folder = CustomOutfit.folder.appendingPathComponent(outfit.key, isDirectory: true)
                    let idle = VideoAvatarMaker.idleFrames(of: outfit)
                    let library = FrameLibrary.make(frames: frames, metrics: FrameMetrics.load(folder: folder, frames: frames),
                                                    idle: idle)
                    print("видео-аватар: живой покой — кадров \(idle.count), после выравнивания \(library.idle.count)")
                    if let dir = ProcessInfo.processInfo.environment["NORA_VIDEO_AVATAR_OUT"] {
                        for index in [0, library.idle.count / 2, max(0, library.idle.count - 1)] where library.idle.indices.contains(index) {
                            try? NSBitmapImageRep(cgImage: library.idle[index]).representation(using: .png, properties: [:])?
                                .write(to: URL(fileURLWithPath: dir + "/idle-\(index).png"))
                        }
                    }
                    let opens = library.talk.map(\.open)
                    print(String(format: "видео-аватар: поз покоя %d, кадров речи %d, рот от %.3f до %.3f, моргание %@",
                                 library.rest.count, library.talk.count, opens.first ?? 0, opens.last ?? 0,
                                 library.blink == nil ? "нет" : "есть"))
                    if let dir = ProcessInfo.processInfo.environment["NORA_VIDEO_AVATAR_OUT"], !library.talk.isEmpty {
                        let picks: [(String, CGImage?)] = [
                            ("rest", library.rest.first), ("talk-low", library.talk.first?.image),
                            ("talk-mid", library.talk[library.talk.count / 2].image), ("talk-high", library.talk.last?.image),
                            ("blink", library.blink),
                        ]
                        for (name, level) in [("view-rest", CGFloat(0)), ("view-talk", CGFloat(0.8))] {
                            DispatchQueue.main.sync {
                                try? PetWindowController.renderFrames(library, mouth: level)?
                                    .representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/\(name).png"))
                            }
                        }
                        for (name, image) in picks {
                            guard let image else { continue }
                            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                                .write(to: URL(fileURLWithPath: dir + "/lib-\(name).png"))
                        }
                    }
                    if let dir = ProcessInfo.processInfo.environment["NORA_VIDEO_AVATAR_OUT"] {
                        for index in [0, frames.count / 2] where frames.indices.contains(index) {
                            let rep = NSBitmapImageRep(cgImage: frames[index])
                            try? rep.representation(using: .png, properties: [:])?
                                .write(to: URL(fileURLWithPath: dir + "/video-frame-\(index).png"))
                        }
                    }
                    CustomOutfit.remove(outfit.key)
                    print("видео-аватар: пробный образ удалён")
                } catch {
                    print("видео-аватар: ошибка — " + error.localizedDescription)
                }
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
            return
        }

        // Служебно: NORA_FOLDER_CHECK=<фраза> — посчитать папку, как на вопрос, и напечатать время.
        if let phrase = ProcessInfo.processInfo.environment["NORA_FOLDER_CHECK"] {
            let started = Date()
            if let folder = Monitor.shared.folderSizeQuery(phrase) {
                print("папка: " + Monitor.folderReport(folder.url, title: folder.title))
            } else {
                print("папка: вопрос не про папку")
            }
            print(String(format: "папка: %.1f с", Date().timeIntervalSince(started)))
            NSApp.terminate(nil)
            return
        }

        // Служебно: NORA_PHRASES_SIM=1 (вместе с NORA_DEMO) — день болтовни: фраза каждые 2 минуты.
        if ProcessInfo.processInfo.environment["NORA_PHRASES_SIM"] != nil {
            var context = Monitor.shared.phraseContext()
            context.idleMinutes = 30  // «отошёл» — ИИ в прогоне не зовём
            PhraseBank.inventWithAI = false
            var lines: [String] = []
            var silent = 0
            // Целый день: реплика раз в 4 минуты, с 9 до 23.
            for step in 0..<210 {
                context.hour = 9 + step * 4 / 60
                if let line = PhraseBank.shared.nextFresh(context, now: Date().addingTimeInterval(Double(step) * 240)) {
                    lines.append(line)
                } else { silent += 1 }
            }
            print("фразы-день: промолчала \(silent) раз")
            let unique = Set(lines).count
            let water = lines.filter { $0.lowercased().contains("вод") }.count
            print("фразы-день: всего \(lines.count), разных \(unique), про воду \(water)")
            print("фразы-день: первые 12 — " + lines.prefix(12).joined(separator: " / "))
            PhraseBank.inventWithAI = true
            NSApp.terminate(nil)
            return
        }

        // Служебно: NORA_RECORDS_CHECK=1 (+ NORA_DATA_DIR) — поправить и удалить запись Норы в пробных файлах.
        if ProcessInfo.processInfo.environment["NORA_RECORDS_CHECK"] != nil {
            let monitor = Monitor.shared
            monitor.refreshNoraData()
            let before = monitor.noraRecords
            print("записи: было \(before.count): " + before.map(\.text).joined(separator: " | "))
            if let first = before.first { print("записи: правка — \(monitor.updateNoraRecord(first, text: "Купить хлеб и молоко"))") }
            if let reminder = monitor.noraRecords.first(where: \.isReminder) {
                print("записи: удаление — \(monitor.updateNoraRecord(reminder, text: nil))")
            }
            print("записи: стало: " + monitor.noraRecords.map(\.text).joined(separator: " | "))
            NSApp.terminate(nil)
            return
        }

        // Служебно: NORA_CROP_CHECK=<файл> — проверка обрезки на временном образе:
        // обрезать, проверить размер, сбросить, удалить. Чужие образы не трогает.
        if let cropFile = ProcessInfo.processInfo.environment["NORA_CROP_CHECK"] {
            DispatchQueue.global().async {
                func size(_ url: URL) -> String {
                    guard let image = NSImage(contentsOf: url) else { return "нет" }
                    var rect = NSRect(origin: .zero, size: image.size)
                    let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
                    return "\(cg?.width ?? 0)x\(cg?.height ?? 0)"
                }
                guard let added = CustomOutfit.add(from: URL(fileURLWithPath: cropFile)) else {
                    print("обрезка: не удалось открыть изображение"); exit(1)
                }
                let outfit = CustomOutfit.prepareCutout(added) ?? added
                print("обрезка: исходник \(size(outfit.url)), фигура \(size(outfit.displayURL)), лицо \(outfit.leftEye != nil)")
                do {
                    let cut = try CustomOutfit.applyCrop(outfit, crop: CGRect(x: 0.1, y: 0, width: 0.8, height: 0.5))
                    print("обрезка: после \(size(cut.url)), фигура \(size(cut.displayURL)), рамка \(cut.crop.map { "\($0)" } ?? "нет"), лицо \(cut.leftEye != nil)")
                    let back = try CustomOutfit.applyCrop(cut, crop: nil)
                    print("обрезка: сброс \(size(back.url)), фигура \(size(back.displayURL)), рамка \(back.crop == nil ? "нет" : "есть")")
                } catch { print("обрезка: ошибка \(error)") }
                CustomOutfit.remove(outfit.key)
                print("обрезка: временный образ удалён, исходники \(FileManager.default.fileExists(atPath: outfit.originalsFolder.path) ? "остались" : "удалены")")
                exit(0)
            }
            return
        }

        // Служебно: NORA_AVATAR_EDITOR_SNAPSHOT=<файл.png> — редактор первого своего образа
        // с рамкой обрезки посередине (только показ, ничего не сохраняется).
        if let file = ProcessInfo.processInfo.environment["NORA_AVATAR_EDITOR_SNAPSHOT"] {
            if let outfit = CustomOutfit.all.first(where: { !$0.isVideo }) ?? CustomOutfit.all.first {
                AvatarEditorWindow.show(outfit)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    if let window = NSApp.windows.first(where: { $0.title == "Редактировать образ" }),
                       let canvas = window.contentView?.subviews.compactMap({ $0 as? CropCanvas }).first {
                        canvas.crop = CGRect(x: 0.12, y: 0.06, width: 0.7, height: 0.62)
                        window.contentView?.layoutSubtreeIfNeeded()
                        if let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                            view.cacheDisplay(in: view.bounds, to: rep)
                            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                        }
                    }
                    NSApp.terminate(nil)
                }
            } else {
                print("своих образов нет")
                NSApp.terminate(nil)
            }
            return
        }

        // Служебно: NORA_TIMER_ISLAND_SNAPSHOT=<файл.png> — капсула идущего таймера.
        if let file = ProcessInfo.processInfo.environment["NORA_TIMER_ISLAND_SNAPSHOT"] {
            Monitor.shared.addTimer(title: "Паста", seconds: 754)
            TimerIsland.shared.start()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if let view = NSApp.windows.first(where: { $0 is NSPanel && $0.level == .statusBar })?.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                }
                NSApp.terminate(nil)
            }
            return
        }

        // Служебно: NORA_TIMER_ALERT_SNAPSHOT=<файл.png> — снимок плашки сработавшего таймера.
        if let file = ProcessInfo.processInfo.environment["NORA_TIMER_ALERT_SNAPSHOT"] {
            TimerAlert.show(title: "Паста — 10 минут", timerID: "test")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                if let view = NSApp.windows.first(where: { $0 is NSPanel && $0.level == .statusBar })?.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                }
                NSApp.terminate(nil)
            }
            return
        }

        // Служебно: NORA_PHRASES_SNAPSHOT=<файл.png> — снимок окна «Фразы Норы».
        if let file = ProcessInfo.processInfo.environment["NORA_PHRASES_SNAPSHOT"] {
            PhrasesWindow.show()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                if let view = NSApp.windows.first(where: { $0.title == "Фразы Норы" })?.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                }
                NSApp.terminate(nil)
            }
            return
        }

        if let file = ProcessInfo.processInfo.environment["NORA_MINIAPP_SNAPSHOT"],
           let folder = Bundle.main.resourceURL?.appendingPathComponent("TelegramGateway/miniapp") {
            let web = WKWebView()
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 390, height: 844),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Nora Mini App · демонстрация"
            window.contentView = web
            window.center()
            window.makeKeyAndOrderFront(nil)
            var url = URLComponents(url: folder.appendingPathComponent("index.html"), resolvingAgainstBaseURL: false)!
            url.queryItems = [URLQueryItem(name: "demo", value: "1")]
            web.loadFileURL(url.url!, allowingReadAccessTo: folder)
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                web.takeSnapshot(with: nil) { picture, _ in
                    if let picture, let tiff = picture.tiffRepresentation,
                       let bitmap = NSBitmapImageRep(data: tiff), let png = bitmap.representation(using: .png, properties: [:]) {
                        try? png.write(to: URL(fileURLWithPath: file))
                    }
                    _ = window
                    NSApp.terminate(nil)
                }
            }
            return
        }

        // Служебно: NORA_GESTURES_SNAPSHOT=<файл.png> — снимок окна «Жесты» без камеры.
        if let file = ProcessInfo.processInfo.environment["NORA_GESTURES_SNAPSHOT"] {
            let controller = GesturesWindow()
            controller.showWindow(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                if let view = controller.window?.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                }
                NSApp.terminate(nil)
            }
            return
        }

        // Служебно: NORA_VOICE_PICKER_SNAPSHOT=<файл.png> — снимок окна выбора голоса.
        if let file = ProcessInfo.processInfo.environment["NORA_VOICE_PICKER_SNAPSHOT"] {
            VoicePickerWindow.show()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if let view = NSApp.keyWindow?.contentView ?? NSApp.windows.first(where: { $0.title == "Голос Норы" })?.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                }
                NSApp.terminate(nil)
            }
            return
        }

        /* Служебно: NORA_VOICE_CHECK=<папка> — синтезировать фразы голосами Silero
           в файлы, без звука, и напечатать время. Проверка движка из приложения. */
        if let dir = ProcessInfo.processInfo.environment["NORA_VOICE_CHECK"] {
            DispatchQueue.global().async {
                print("silero установлен: \(SileroSpeaker.available)")
                for (index, voice) in Monitor.sileroVoices.enumerated() {
                    let started = Date()
                    let done = DispatchSemaphore(value: 0)
                    var ok = false
                    let path = dir + "/silero-\(voice.id).wav"
                    SileroSpeaker.shared.synthesize(
                        "Привет! Я Нора. Сейчас пятнадцать часов, на улице плюс три и лёгкий снег.",
                        speaker: voice.id, rate: "medium", to: path) { result in
                        ok = result
                        done.signal()
                    }
                    done.wait()
                    let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0
                    print("\(voice.title): \(ok ? "ок" : "ошибка"), \(size / 1024) КБ, "
                          + String(format: "%.1f с%@", Date().timeIntervalSince(started), index == 0 ? " (с загрузкой модели)" : ""))
                }
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
            return
        }

        /* Служебно: NORA_VOLUME_CHECK=1 — прочитать громкость системы и записать
           её же обратно (звук не меняется). Проверка ползунка на этом устройстве. */
        if ProcessInfo.processInfo.environment["NORA_VOLUME_CHECK"] != nil {
            let level = nora_audio_volume()
            print("громкость: \(level)")
            if level >= 0 { print("запись той же громкости: \(nora_audio_set_volume(level) == 0 ? "ок" : "ошибка")") }
            NSApp.terminate(nil)
            return
        }

        // NORA_LOCAL_PLAYER_CHECK=<файл> — проверить свой плеер с эквалайзером.
        if let path = ProcessInfo.processInfo.environment["NORA_LOCAL_PLAYER_CHECK"] {
            let url = URL(fileURLWithPath: path)
            let probe = LocalPlayer()
            do {
                try probe.load(url)
                print(String(format: "локальный плеер: длительность %.2f с", probe.duration))
                probe.applyEqualizer(enabled: true, gains: [6, 3, 0, -2, 0])
                probe.volume = 0
                var finished = false
                probe.onFinished = { finished = true }
                probe.play()
                let started = Date()
                while Date().timeIntervalSince(started) < 1.2 {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
                }
                print("локальный плеер: сигнал окончания " + (finished ? "пришёл" : "не пришёл"))
                print(String(format: "локальный плеер: позиция %.2f, играет %@",
                             probe.currentTime, probe.isPlaying ? "да" : "нет"))
                probe.pause()
                let pausedAt = probe.currentTime
                print(String(format: "локальный плеер: пауза на %.2f, играет %@",
                             pausedAt, probe.isPlaying ? "да" : "нет"))
                // Пауза не должна считаться концом трека (раньше трек начинался заново).
                finished = false
                let waitStart = Date()
                while Date().timeIntervalSince(waitStart) < 0.6 {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
                }
                print("локальный плеер: после паузы сигнал окончания " + (finished ? "ПРИШЁЛ — ошибка" : "не пришёл — верно"))
                probe.play()
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                print(String(format: "локальный плеер: продолжил с %.2f (пауза была на %.2f)", probe.currentTime, pausedAt))
                probe.seek(to: 0.5)
                print(String(format: "локальный плеер: после перемотки %.2f", probe.currentTime))
                probe.stop()
            } catch {
                print("локальный плеер: ошибка " + error.localizedDescription)
            }
            NSApp.terminate(nil)
            return
        }

        // NORA_MIC_CHECK=1 — послушать микрофон и напечатать, что слышно.
        if ProcessInfo.processInfo.environment["NORA_MIC_CHECK"] != nil {
            print(micCaptureCheck())
            NSApp.terminate(nil)
            return
        }


        // Служебная проверка темы: NORA_THEME=light или NORA_THEME=dark — только на этот запуск,
        // в настройки человека не записываем.
        if let raw = ProcessInfo.processInfo.environment["NORA_THEME"],
           let mode = Theme.Mode(rawValue: raw) {
            Theme.mode = mode
            Theme.applyAppearance()
        }


        buildMenu()
        let controller = NoraWindowController()
        self.controller = controller
        // Вход по Touch ID или паролю Mac, если включён. Служебные запуски не запираем.
        Monitor.shared.loadMemorySummarySettings()
        if !ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("NORA_") }), let window = controller.window {
            AppLock.shared.attach(to: window)
            ClipboardHistoryWatcher.shared.start()
        }

        // Настройки: сказать, что вернули их из копии, и предложить свежие с другого Mac.
        if !ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("NORA_") }) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if SettingsSync.restoredOnLaunch > 0 {
                    Monitor.shared.toast("Настройки восстановлены из копии: \(SettingsSync.restoredOnLaunch)")
                }
                guard let cloud = SettingsSync.newerCloudBackup else { return }
                let alert = NSAlert()
                alert.messageText = "Настройки с другого Mac"
                alert.informativeText = "В iCloud Drive есть настройки Норы с «\(cloud.host)» от "
                    + "\(friendlyDate(cloud.savedAt).lowercased()). Взять их? Нора перезапустится."
                alert.addButton(withTitle: "Взять")
                alert.addButton(withTitle: "Оставить свои")
                if alert.runModal() == .alertFirstButtonReturn {
                    SettingsSync.apply(cloud)
                    SettingsSync.relaunch()
                } else {
                    SettingsSync.save()
                }
            }
        }

        NotificationCenter.default.addObserver(forName: .noraShowChangelog, object: nil, queue: .main) { [weak self] _ in
            UserDefaults.standard.set("changelog", forKey: "nora_device_section")
            NotificationCenter.default.post(name: .noraDeviceSection, object: "changelog")
            self?.controller?.show(10)
            self?.controller?.window?.makeKeyAndOrderFront(nil)
        }
        NotificationCenter.default.addObserver(forName: .noraOpenScreen, object: nil, queue: .main) { [weak self] note in
            guard let index = note.object as? Int else { return }
            if index == 2, let id = note.userInfo?["noteID"] as? UUID {
                self?.controller?.revealNote(id)
            } else {
                self?.controller?.show(index, settingsTab: note.userInfo?["settingsTab"] as? String)
            }
            if index == 10, let section = note.userInfo?["deviceSection"] as? String {
                NotificationCenter.default.post(name: .noraDeviceSection, object: section)
            }
            self?.controller?.showWindow(nil)
            self?.controller?.window?.makeKeyAndOrderFront(nil)
        }
        // Пункт меню питомца открывает полный экран «Ассистент».
        NotificationCenter.default.addObserver(forName: .noraOpenAssistant, object: nil, queue: .main) { [weak self] _ in
            NSApp.activate(ignoringOtherApps: true)
            self?.controller?.showWindow(nil)
            self?.controller?.window?.makeKeyAndOrderFront(nil)
            self?.controller?.show(9)
        }
        // Смена темы требует пересборки окна: цвета читаются при создании видов.
        // Пересобираем следующим шагом цикла: действие приходит из контрола,
        // который живёт в старом окне, и не должен исчезнуть прямо во время клика.
        Monitor.shared.onThemeChanged = { [weak self] in
            DispatchQueue.main.async { self?.rebuildInterface() }
        }
        // Живая смена своего цвета: перерисовываем аврору и подкраску сайдбара
        // в текущем окне, не пересоздавая его (пересборка на каждый тик
        // палитры ломала выбор). Раньше сайдбар оставался старого цвета.
        Monitor.shared.onBackgroundPainted = { [weak self] in
            DispatchQueue.main.async {
                guard let c = self?.controller else { return }
                c.auroraHost.needsDisplay = true
                c.sidebarMaterialView?.setControlTint(Theme.customSidebar ?? Theme.sidebarTop)
            }
        }
        // Ползунок Liquid Glass: боковая панель перекрашивается сразу.
        NotificationCenter.default.addObserver(forName: .noraGlassChanged, object: nil, queue: .main) { [weak self] _ in
            Monitor.shared.onBackgroundPainted?()
            self?.controller?.sidebarMaterialView?.refreshAppearance()
        }
        controller.showWindow(nil)
        if let content = controller.window?.contentView {
            Motion.reveal(content, rise: 8, duration: 0.28)
        }
        NSApp.activate(ignoringOtherApps: true)
        // Служебно: NORA_LAUNCH_TIMING=1 — сколько от старта до окна и до первого кадра.
        if ProcessInfo.processInfo.environment["NORA_LAUNCH_TIMING"] != nil {
            print(String(format: "запуск: окно через %.0f мс", (CACurrentMediaTime() - launchClock) * 1000))
            DispatchQueue.main.async {
                controller.window?.displayIfNeeded()
                print(String(format: "запуск: первый кадр через %.0f мс", (CACurrentMediaTime() - launchClock) * 1000))
                NSApp.terminate(nil)
            }
        }

        /* Служебно: NORA_PET3D_SNAPSHOT=<папка> — снимки живых 3D-питомцев
           (покой, взгляд, речь, жесты), чтобы глазами проверить модели. */
        if let dir = ProcessInfo.processInfo.environment["NORA_PET3D_SNAPSHOT"] {
            Pet3DSnapshot.captureSet(into: dir) {
                print(Pet3DLog.recent.joined(separator: "\n"))
                NSApp.terminate(nil)
            }
            return
        }

        // Видимость зависит от выбранного образа и переключателя в настройках.
        // Проверке прогулки аватар нужен всегда — даже если он выключен в настройках (их она не меняет).
        let roamCheck = ProcessInfo.processInfo.environment["NORA_PET_ROAM_CHECK"] != nil
        if !PetAccessory.shared.selectedKey.isEmpty,
           roamCheck || (Monitor.shared.petEnabled && PetWindowController.hasVisibleOutfit
                         && ProcessInfo.processInfo.environment["NORA_HIDE_PET"] == nil) {
            // Аватар мог уже появиться из первого опроса (ласка изменилась) — второго не заводим.
            let pet = PetWindowController.live ?? PetWindowController()
            PetWindowController.live = pet
            self.petController = pet
            pet.showPet()
            pet.animate()
            // Служебно: NORA_PET_ROAM_CHECK=1 — невидимая прогулка: кадры экрана, плавность, дошла ли.
            if roamCheck {
                pet.window?.alphaValue = 0.01
                pet.window?.ignoresMouseEvents = true
                pet.runRoamCheck(seconds: 20)
            }
            // Служебно: NORA_PET_REPLY_SNAPSHOT=<файл.png> — реплика Норы с ответами под ней.
            if let file = ProcessInfo.processInfo.environment["NORA_PET_REPLY_SNAPSHOT"] {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    pet.say("Может, сделаем перерыв на чай?", seconds: 20, replyable: true)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        if let view = pet.window?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                            view.cacheDisplay(in: view.bounds, to: rep)
                            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                        }
                        NSApp.terminate(nil)
                    }
                }
            }
        }

        // Плавное появление окна при запуске. Прозрачность возвращаем принудительно:
        // если окно в этот момент ещё не на экране, анимация не срабатывает и Нора
        // остаётся невидимой, хотя живёт.
        if let window = controller.window {
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                window.alphaValue = 1
            } else {
                window.alphaValue = 0
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.20
                    window.animator().alphaValue = 1
                }, completionHandler: {
                    window.alphaValue = 1
                })
            }
        }

        /* Служебная проверка размера окна: NORA_WINDOW_TRACE=1 — пройти по всем экранам
           и напечатать ширину окна на каждом. Нужна, чтобы убедиться, что при переключении
           разделов размер окна не меняется. Работает в обычном запуске, без снимков. */
        if ProcessInfo.processInfo.environment["NORA_WINDOW_TRACE"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self, let controller = self.controller else { return }
                var widths: [Int] = []
                for index in 0..<controller.screenCount {
                    controller.show(index)
                    RunLoop.current.run(until: Date().addingTimeInterval(0.7))
                    let frame = controller.window?.frame ?? .zero
                    widths.append(Int(frame.width))
                    print("окно на экране \(index): \(Int(frame.width))x\(Int(frame.height))")
                }
                let unique = Set(widths)
                print(unique.count == 1
                      ? "ИТОГ: размер окна одинаковый на всех экранах — \(widths.first ?? 0)"
                      : "ИТОГ: размер окна разный — \(unique.sorted())")
                NSApp.terminate(nil)
            }
        }

        /* Служебный режим: NORA_SNAPSHOT_DIR=<папка> — снять все экраны в PNG
           и выйти. Нужен, чтобы проверять вид без снятия экрана системой. */
        // Служебно: NORA_REFRESH_TIMING=1 — сколько миллисекунд обновляется каждый экран.
        if ProcessInfo.processInfo.environment["NORA_REFRESH_TIMING"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                controller.timeRefreshes()
                NSApp.terminate(nil)
            }
        }
        if let dir = ProcessInfo.processInfo.environment["NORA_SNAPSHOT_DIR"] {
            print("launch window=\(Int(controller.window?.frame.width ?? 0))x\(Int(controller.window?.frame.height ?? 0))")
            // Служебно: NORA_SNAPSHOT_PLAY=1 — включить первый плейлист из сервиса, чтобы снять плеер во время игры.
            if ProcessInfo.processInfo.environment["NORA_SNAPSHOT_PLAY"] != nil,
               let index = Monitor.shared.playlists.firstIndex(where: { $0.isImported }) {
                print(Monitor.shared.playPlaylist(at: index))
            }
            // Служебно: NORA_SNAPSHOT_WAIT=<секунды> — подождать загрузку из сети перед снимками.
            let wait = Double(ProcessInfo.processInfo.environment["NORA_SNAPSHOT_WAIT"] ?? "") ?? 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2 + wait) {
                guard let window = controller.window else { return }
                // Фиксируем кадр: иначе система ужимает окно под экран и снимки «плывут».
                let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
                var width = min(1200, visible.width - 20)
                var height = min(800, visible.height - 20)
                // Служебно: NORA_SNAPSHOT_SIZE=760x700 — снять окно узкого размера.
                if let raw = ProcessInfo.processInfo.environment["NORA_SNAPSHOT_SIZE"] {
                    let parts = raw.lowercased().split(separator: "x").compactMap { Double($0) }
                    if parts.count == 2 { width = parts[0]; height = parts[1] }
                }
                // Снимок должен быть ровно заданного размера: снятое ранее окно
                // запоминается минимальным, и окно не давало себя сузить.
                window.contentMinSize = NSSize(width: 600, height: 400)
                window.setFrame(NSRect(x: visible.minX + 10, y: visible.minY + 10,
                                       width: width, height: height), display: true)
                print("snapshot frame: \(Int(width))x\(Int(height)), экран \(Int(visible.width))x\(Int(visible.height))")

                // Служебно: NORA_SIDEBAR_DRAG=1 — меню в режиме правки с пунктом посреди перетаскивания.
                if ProcessInfo.processInfo.environment["NORA_SIDEBAR_DRAG"] != nil {
                    controller.previewSidebarDrag()
                }
                // Служебно: NORA_SNAPSHOT_VOICE=1 — показать на «Ассистенте»
                // услышанную фразу и ответ Норы (фраза без побочных действий).
                if ProcessInfo.processInfo.environment["NORA_SNAPSHOT_VOICE"] != nil {
                    Monitor.shared.handleTranscript("который час")
                }

                // Служебно: NORA_SNAPSHOT_ONLY=1,9 — снять только эти экраны.
                let only = Set((ProcessInfo.processInfo.environment["NORA_SNAPSHOT_ONLY"] ?? "")
                    .split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) })
                for index in 0..<controller.screenCount where only.isEmpty || only.contains(index) {
                    let target = NSRect(x: visible.minX + 10, y: visible.minY + 10,
                                        width: width, height: height)
                    controller.show(index)
                    RunLoop.current.run(until: Date().addingTimeInterval(0.35))
                    window.setFrame(target, display: true)
                    RunLoop.current.run(until: Date().addingTimeInterval(0.35))
                    window.setFrame(target, display: true)
                    RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                    window.contentView?.layoutSubtreeIfNeeded()
                    let size = window.contentView?.bounds.size ?? .zero
                    controller.dumpSnapshot(to: dir + "/screen-\(index).png")
                    if ProcessInfo.processInfo.environment["NORA_DEBUG_GROW"] != nil, abs(window.frame.height - target.height) > 2
                        || abs(window.frame.width - target.width) > 2 {
                        let axis: NSLayoutConstraint.Orientation = abs(window.frame.height - target.height) > 2 ? .vertical : .horizontal
                        for c in window.contentView?.constraintsAffectingLayout(for: axis) ?? [] { print("  РОСТ: \(c)") }
                        if let screen = controller.currentScreenForDebug {
                            func walk(_ v: NSView, _ depth: Int) {
                                guard depth < 6 else { return }
                                let w = v.fittingSize.width
                                if w > 300 { print("  ШИРЕ: \(String(repeating: " ", count: depth))\(type(of: v)) \(Int(w)) \((v as? NSTextField)?.stringValue.prefix(30) ?? "")") }
                                v.subviews.forEach { walk($0, depth + 1) }
                            }
                            walk(screen, 0)
                        }
                    }
                    print("screen-\(index): content=\(Int(size.width))x\(Int(size.height)) window=\(Int(window.frame.width))x\(Int(window.frame.height))")
                }

                // Проверка полноэкранного режима: раньше именно здесь
                // по краям проступали чёрные полосы.
                if ProcessInfo.processInfo.environment["NORA_SNAPSHOT_FULLSCREEN"] != nil {
                    window.toggleFullScreen(nil)
                    RunLoop.current.run(until: Date().addingTimeInterval(1.8))
                    controller.show(0)
                    RunLoop.current.run(until: Date().addingTimeInterval(0.4))
                    window.contentView?.layoutSubtreeIfNeeded()
                    let size = window.contentView?.bounds.size ?? .zero
                    controller.dumpSnapshot(to: dir + "/fullscreen-0.png")
                    let isFull = window.styleMask.contains(.fullScreen)
                    print("fullscreen: content=\(Int(size.width))x\(Int(size.height)) режим=\(isFull ? "полный экран" : "окно")")
                }

                NSApp.terminate(nil)
            }
        }

        /* Служебный прогон: NORA_STRESS=<секунды> — держит приложение открытым
           заданное время, считает опросы ядра и следит за памятью. Нужен, чтобы
           говорить о расходе и утечках числами, а не на словах. */
        if let raw = ProcessInfo.processInfo.environment["NORA_STRESS"],
           let seconds = Double(raw) {
            runStressTest(seconds: seconds)
        }
    }

    /// Сколько памяти занимает процесс, в мегабайтах.
    private func residentMemoryMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size
                                           / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return -1 }
        return Double(info.resident_size) / 1_048_576
    }

    private func runStressTest(seconds: Double) {
        let monitor = Monitor.shared
        let inBackground = !NSApp.isActive

        print("прогон \(Int(seconds)) с, окно \(inBackground ? "в фоне" : "активно")")
        let started = Date()
        let samplesStart = monitor.sampleCount
        let queriesStart = monitor.nowPlayingQueries

        /* Память снимаем отрезками: за первую минуту процесс прогревается
           (кэши, шрифты, буферы сети), и рост тут — не утечка. Смотрим,
           что происходит во второй половине прогона. */
        var memory: [(time: Double, mb: Double)] = [(0, residentMemoryMB())]
        var elapsed: Double = 0
        while elapsed < seconds {
            RunLoop.current.run(until: Date().addingTimeInterval(min(10, seconds - elapsed)))
            elapsed = Date().timeIntervalSince(started)
            memory.append((elapsed, residentMemoryMB()))
        }

        let samples = monitor.sampleCount - samplesStart
        let queries = monitor.nowPlayingQueries - queriesStart
        let first = memory.first?.mb ?? 0
        let middle = memory[memory.count / 2].mb
        let last = memory.last?.mb ?? 0

        print("память по отрезкам: " + memory
            .map { String(format: "%.0fс=%.1fМБ", $0.time, $0.mb) }
            .joined(separator: "  "))
        print(String(format: "опросов ядра: %d за %.0f с — %.2f в секунду", samples, elapsed, Double(samples) / elapsed))
        print("обращений к чужому плееру: \(queries)")
        print(String(format: "память: старт %.1f МБ, середина %.1f МБ, конец %.1f МБ", first, middle, last))
        print(String(format: "рост во второй половине: %+.2f МБ", last - middle))
        print(last - middle < 3
              ? "ИТОГ: во второй половине память не росла — утечек не видно"
              : "ИТОГ: во второй половине память росла — стоит присмотреться")
        NSApp.terminate(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    // Недосохранённые секунды прослушивания не теряем при выходе.
    func applicationWillTerminate(_ notification: Notification) {
        Monitor.shared.playlistWrites.flush()
        controller?.assistantDraft?.flush()
        if !DeveloperPreview.isEnabled { CrashReport.markCleanExit() }
        Monitor.shared.saveListening()
        if !ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("NORA_") }) {
            SettingsSync.save()
        }
    }
    @objc private func showNextSection(_ sender: Any?) { controller?.step(1) }

    @objc private func showSectionFromMenu(_ sender: NSMenuItem) { controller?.showSection(at: sender.tag) }

    private var shortcutController: NoraWindowController? {
        guard let controller, !AppLock.shared.isLocked, NSApp.modalWindow == nil,
              controller.window?.attachedSheet == nil else { return nil }
        return controller
    }

    @objc private func showSectionByIDFromMenu(_ sender: NSMenuItem) {
        shortcutController?.openFromShortcut(sender.tag)
    }

    @objc private func createInCurrentSection(_ sender: Any?) {
        guard let controller = shortcutController else { return }
        if (controller.currentScreenForDebug as? ScreenView)?.performScaffoldAction() != true {
            newChatFromMenu(sender)
        }
    }

    @objc private func openVoiceFromMenu(_ sender: Any?) {
        shortcutController?.openVoiceDock(startVoice: true)
    }

    @objc private func newChatFromMenu(_ sender: Any?) {
        guard let controller = shortcutController else { return }
        controller.openFromShortcut(9)
        (controller.currentScreenForDebug as? AssistantScreen)?.startChatFromShortcut()
    }

    @objc private func newNoteFromMenu(_ sender: Any?) {
        guard let controller = shortcutController else { return }
        controller.openFromShortcut(2)
        (controller.currentScreenForDebug as? NotesScreen)?.newNote()
    }

    @objc private func dailyNoteFromMenu(_ sender: Any?) {
        guard let controller = shortcutController else { return }
        controller.openFromShortcut(2)
        (controller.currentScreenForDebug as? NotesScreen)?.dailyNote()
    }

    @objc private func openJournalFromMenu(_ sender: Any?) {
        guard let controller = shortcutController else { return }
        controller.openFromShortcut(19)
        (controller.currentScreenForDebug as? CommandsScreen)?.showActionJournal()
    }

    @objc private func toggleCurrentFavoriteFromMenu(_ sender: NSMenuItem) { controller?.toggleCurrentFavorite() }

    @objc private func openAvatarCode(_ sender: Any?) { AvatarCodeWindow.show() }
    @objc private func openStudio(_ sender: Any?) { NoraStudioWindow.show() }

    @objc private func goBackFromMenu(_ sender: Any?) { controller?.goBack() }

    @MainActor @objc private func openSettingsFromMenu(_ sender: Any?) { SettingsWindow.shared.show() }

    @objc private func openQuickStartFromMenu(_ sender: Any?) {
        controller?.show(0)
        (controller?.currentScreenForDebug as? DashboardScreen)?.showQuickStart()
        controller?.window?.makeKeyAndOrderFront(nil)
    }

    @objc private func openHelpFromMenu(_ sender: Any?) { DeviceScreen.open(.guide) }

    @objc private func openShortcutsFromMenu(_ sender: Any?) { ShortcutSheetWindow.show() }

    @objc private func showPreviousSection(_ sender: Any?) { controller?.step(-1) }

    @objc private func toggleSidebarFromMenu(_ sender: Any?) { controller?.toggleSidebar() }

    /// «О программе»: системная панель с настоящим значком, версией и списком изменений.
    @objc private func showAbout() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let credits = """
        Домашний ассистент Нора — настольная часть для Mac.

        Что нового в \(version):
        • настоящий плеер: открывает файл, видит Music и Spotify
        • таймеры, будильник с плавным подъёмом громкости, список дел
        • поиск по заметкам и покупкам, отмена удаления по ⌘Z
        • светлая и тёмная темы, свой значок приложения
        • уведомления macOS о напоминаниях и таймерах
        • чтение данных проекта Норы и копия данных в JSON
        """
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Nora",
            .applicationVersion: version,
            .version: "",
            .credits: NSAttributedString(string: credits,
                                         attributes: [.font: Theme.text(11)]),
        ])
        NSApp.activate(ignoringOtherApps: true)
    }

    /// ⌘Z — вернуть последнее удалённое (заметка, покупка, дело, таймер).
    @objc private func focusSearch(_ sender: Any?) { shortcutController?.focusSearch() }

    @objc private func undoLast(_ sender: Any?) {
        // В поле ввода ⌘Z отменяет набранное, как везде в macOS.
        if let text = NSApp.keyWindow?.firstResponder as? NSTextView,
           let manager = text.undoManager, manager.canUndo {
            manager.undo()
            return
        }
        let result = Monitor.shared.undo()
        Monitor.shared.toast(result ?? "Отменять нечего")
    }

    /// Смена темы: цвета читаются при создании видов, поэтому окно собирается
    /// заново, а раздел, на котором стоял пользователь, сохраняется.
    private func rebuildInterface() {
        guard let old = controller else { return }
        let index = old.currentIndex
        Monitor.shared.resetObservers()
        old.close()
        let fresh = NoraWindowController(sectionHistory: old.sectionHistory, assistantDraft: old.assistantDraft)
        controller = fresh
        fresh.showWindow(nil)
        fresh.show(index)
    }

    /// Прогон операций со списками и отмены. Печатает «ок»/«ПРОВАЛ» по шагам,
    /// чтобы проверка была видимой, а не на словах.
    /// Служебная проверка распознавания по готовому файлу.
    /// Печатает итог и выходит — окно не открывается.
    private func runSpeechCheck(path: String) {
        guard #available(macOS 26, *) else {
            print("распознавание: нужна macOS 26 или новее")
            NSApp.terminate(nil)
            return
        }
        final class Box { var done = false; var modern = ""; var server = ""; var onDevice = "" }
        let box = Box()
        let url = URL(fileURLWithPath: path)

        // Разрешение спрашиваем и ждём, не блокируя главный поток.
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            SFSpeechRecognizer.requestAuthorization { _ in }
            let limit = Date().addingTimeInterval(20)
            while SFSpeechRecognizer.authorizationStatus() == .notDetermined && Date() < limit {
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
        }
        print("разрешение на распознавание: \(SFSpeechRecognizer.authorizationStatus().rawValue)"
              + " (3 — разрешено)")

        Task {
            let modern = await SpeechTranscriber.supportedLocales
            print("движок SpeechAnalyzer: локалей \(modern.count), русский = "
                  + (modern.contains { $0.identifier.hasPrefix("ru") } ? "есть" : "нет"))
            let legacy = SFSpeechRecognizer.supportedLocales()
            print("SFSpeechRecognizer: локалей \(legacy.count), русский = "
                  + (legacy.contains { $0.identifier.hasPrefix("ru") } ? "есть" : "нет"))

            do {
                box.modern = try await transcribeAudioFile(url)
            } catch {
                box.modern = "ошибка: " + error.localizedDescription
            }
            box.server = await legacyTranscribeFile(url, onDevice: false)
            box.onDevice = await legacyTranscribeFile(url, onDevice: true)
            box.done = true
        }

        let deadline = Date().addingTimeInterval(240)
        while !box.done && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        print("новый движок по файлу: " + (box.modern.isEmpty ? "(пусто)" : box.modern))
        print("старый движок через сервер: " + (box.server.isEmpty ? "(пусто)" : box.server))
        print("старый движок на устройстве: " + (box.onDevice.isEmpty ? "(пусто)" : box.onDevice))
        NSApp.terminate(nil)
    }

    private func runSelfTest() {
        let monitor = Monitor.shared
        var failures = 0

        func check(_ name: String, _ ok: Bool) {
            if !ok { failures += 1 }
            print((ok ? "ок      " : "ПРОВАЛ  ") + name)
        }

        check("история чатов: копия восстанавливает повреждённый файл",
              chatArchiveBackupRecoveryCheck())
        check("голос: локальный движок Whisper собран",
              WhisperSpeech.executableURL.map { FileManager.default.isExecutableFile(atPath: $0.path) } ?? false)

        if InterfaceLayout.active == .pistachio {
            check("оформление: шесть видов обзора и четыре состояния Норы",
                  PistachioStyle.allCases.count == 6 && NoraFlowState.allCases.count == 4)
            let bundled = MainActor.assumeIsolated {
                Pistachio.landscape != nil && ["CalendarDays", "MessageCircle", "Mic", "FileText", "LayoutGrid"]
                    .allSatisfy { Pistachio.icon($0) != nil }
            }
            check("оформление: фон и значки внутри приложения", bundled)
        }

        // Заметки
        let notesBefore = monitor.notes.count
        monitor.addNote("проверка отмены")
        check("заметка добавилась", monitor.notes.count == notesBefore + 1)
        monitor.removeNote(at: 0)
        check("заметка удалилась", monitor.notes.count == notesBefore)
        monitor.undo()
        check("⌘Z вернул заметку",
              monitor.notes.count == notesBefore + 1 && monitor.notes.first == "проверка отмены")
        monitor.removeNote(at: 0)

        // Покупки
        let shopBefore = monitor.shopping.count
        monitor.addShopItem("проверка покупки")
        check("покупка добавилась", monitor.shopping.count == shopBefore + 1)
        monitor.removeShopItem(shopBefore)
        check("покупка вычеркнута", monitor.shopping.count == shopBefore)
        monitor.undo()
        check("⌘Z вернул покупку",
              monitor.shopping.count == shopBefore + 1
                  && monitor.shopping.last?.name == "проверка покупки")
        monitor.removeShopItem(shopBefore)

        // Дела
        monitor.addTodo("проверка дела", due: Date().addingTimeInterval(3600), priority: 2)
        let todosWithTest = monitor.todos.count
        if let index = monitor.todos.firstIndex(where: { $0.text == "проверка дела" }) {
            monitor.removeTodo(index)
        }
        check("дело удалилось", monitor.todos.count == todosWithTest - 1)
        monitor.undo()
        check("⌘Z вернул дело", monitor.todos.contains { $0.text == "проверка дела" })
        if let index = monitor.todos.firstIndex(where: { $0.text == "проверка дела" }) {
            monitor.removeTodo(index)
        }

        // Таймеры
        let timersBefore = monitor.timers.count
        monitor.addTimer(title: "проверка таймера", seconds: 60)
        check("таймер добавился", monitor.timers.count == timersBefore + 1)
        monitor.removeTimer(timersBefore)
        check("таймер удалился", monitor.timers.count == timersBefore)
        monitor.undo()
        check("⌘Z вернул таймер", monitor.timers.contains { $0.title == "проверка таймера" })
        if let index = monitor.timers.firstIndex(where: { $0.title == "проверка таймера" }) {
            monitor.removeTimer(index)
        }

        // Отмена на пустом месте не должна ломаться.
        // Стек чистим через clearUndo, а не через undo: undo возвращает удалённое
        // и обратно уже не убирает — из-за этого заметки само-проверки оставались.
        monitor.clearUndo()
        check("отмена на пустом стеке безопасна", monitor.undo() == nil)

        // Парсер конвертера
        check("конвертер: 5 км в мили", monitor.convert("5 км в мили").contains("3.10"))
        check("конвертер: понятная подсказка на мусор",
              monitor.convert("привет").contains("Формат"))

        // Поиск по спискам
        let sample = ["купить хлеб", "позвонить маме", "хлеб на завтра"]
        check("поиск находит совпадения",
              Monitor.filterIndices(sample, query: "хлеб") { $0 }.count == 2)
        check("поиск без запроса отдаёт всё",
              Monitor.filterIndices(sample, query: "   ") { $0 }.count == 3)
        check("поиск не зависит от регистра",
              Monitor.filterIndices(sample, query: "ХЛЕБ") { $0 }.count == 2)
        check("поиск сохраняет исходный номер",
              Monitor.filterIndices(sample, query: "маме") { $0 }.first?.0 == 1)
        check("поиск ничего не находит на мусор",
              Monitor.filterIndices(sample, query: "нет-такого") { $0 }.isEmpty)
        check("поиск по пустому списку безопасен",
              Monitor.filterIndices([String](), query: "хлеб") { $0 }.isEmpty)

        // Будильник: подъём громкости не должен трогать систему без нужды
        let volumeBefore = monitor.volume
        check("громкость читается", volumeBefore >= 0 && volumeBefore <= 1)

        // Подсказки при наведении и подписи для VoiceOver
        let probeButton = makePillButton("Проверка", symbol: "checkmark",
                                         target: NSApp, action: #selector(NSApplication.terminate(_:)))
        check("у кнопки есть подсказка", probeButton.toolTip == "Проверка")
        check("у кнопки есть подпись доступности", probeButton.accessibilityLabel() == "Проверка")

        let probeField = InputRow(placeholder: "Проверка поля")
        check("у поля ввода есть подпись", probeField.field.accessibilityLabel() == "Проверка поля")

        let probeCircle = makeCircleButton("play.fill", diameter: 38, title: "Воспроизведение",
                                           target: NSApp, action: #selector(NSApplication.terminate(_:)))
        check("у круглой кнопки есть подсказка", probeCircle.toolTip == "Воспроизведение")

        let probeToggle = ToggleRow(title: "Проверка переключателя", symbol: "checkmark",
                                    isOn: false) { _ in }
        check("у переключателя есть подпись",
              probeToggle.toggle.accessibilityLabel() == "Проверка переключателя")

        let probeSkeleton = SkeletonView(rows: 4, height: 12)
        check("заглушка загрузки собралась", probeSkeleton.subviews.count == 1)

        let probeRow = SettingsRowView(symbol: "gear", title: "Строка", subtitle: "пояснение") {}
        check("у строки настроек есть подсказка",
              probeRow.toolTip == "Строка — пояснение")

        // Светлая и тёмная темы. Выбор человека запоминаем и в конце возвращаем.
        let themeKey = InterfaceLayout.active.appearanceKey("nora_theme")
        let savedTheme = UserDefaults.standard.string(forKey: themeKey)
        let originalMode = Theme.mode
        Theme.setMode(.dark)
        let darkText = Theme.text
        let darkBg = Theme.bg
        Theme.setMode(.light)
        // Задан свой цвет фона — текст и плёнка по его яркости, тема их не меняет (иначе буквы терялись).
        let ownBackground = Theme.customBackgroundIsLight != nil
        check("светлая тема меняет цвет текста", Theme.text != darkText || ownBackground)
        check("светлая тема меняет фон", Theme.bg != darkBg || ownBackground)
        check("свой фон: текст одинаково читается в обеих темах", !ownBackground || Theme.text == darkText)
        check("выбор темы сохраняется",
              UserDefaults.standard.string(forKey: themeKey) == "light")
        // Со своим цветом фона обе темы берут его — сравнивать яркость тогда незачем.
        check("светлая тема светлее тёмной",
              Theme.bg.brightnessComponent > darkBg.brightnessComponent
                  || Theme.background == .custom)
        Theme.setMode(.dark)
        check("тёмная тема возвращает прежний цвет", Theme.text == darkText)
        check("тёмная тема запомнилась",
              UserDefaults.standard.string(forKey: themeKey) == "dark")
        Theme.mode = originalMode
        if let savedTheme { UserDefaults.standard.set(savedTheme, forKey: themeKey) }
        else { UserDefaults.standard.removeObject(forKey: themeKey) }
        Theme.applyAppearance()

        // Уведомления: выключенный переключатель должен молчать
        let savedNotifications = monitor.notificationsEnabled
        monitor.notificationsEnabled = false
        check("уведомления выключаются", monitor.notificationsEnabled == false)
        monitor.notificationsEnabled = true
        check("уведомления включаются", monitor.notificationsEnabled == true)
        monitor.notificationsEnabled = savedNotifications

        // Значок приложения лежит в бандле и объявлен в Info.plist
        let iconPath = Bundle.main.path(forResource: "AppIcon", ofType: "icns")
        check("значок приложения на месте", iconPath != nil)
        check("значок объявлен в Info.plist",
              Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") as? String == "AppIcon")

        // Данные проекта Норы: факты, заметки и напоминания из папки data
        monitor.reloadProjectData()
        check("папка data проекта найдена", monitor.noraDataPath != nil)
        check("заметки Норы прочитались", !monitor.noraNotes.isEmpty)
        check("факты Норы прочитались", !monitor.memoryFacts.isEmpty)

        // Копия данных: выгружаем в файл и читаем обратно
        let backupURL = URL(fileURLWithPath: NSTemporaryDirectory() + "nora-backup-check.json")
        monitor.addNote("проверка копии")
        let notesWithProbe = monitor.notes.count
        do {
            try monitor.writeBackup(to: backupURL)
            check("копия записалась в файл", FileManager.default.fileExists(atPath: backupURL.path))
            if let index = monitor.notes.firstIndex(of: "проверка копии") {
                monitor.removeNote(at: index)
            }
            check("до импорта заметка удалена", monitor.notes.count == notesWithProbe - 1)
            let restored = try monitor.readBackup(from: backupURL)
            check("импорт прочитал копию", restored.notes.count == notesWithProbe)
            check("заметка вернулась из копии", monitor.notes.contains("проверка копии"))
        } catch {
            check("копия данных: \(error.localizedDescription)", false)
        }
        if let index = monitor.notes.firstIndex(of: "проверка копии") {
            monitor.removeNote(at: index)
        }
        try? FileManager.default.removeItem(at: backupURL)

        // Разбор RSS-ленты
        let feed = """
        <rss><channel>
        <item><title>Первая новость</title><link>https://example.com/1</link></item>
        <item><title><![CDATA[Вторая &amp; важная]]></title><link>https://example.com/2</link></item>
        <item><link>https://example.com/3</link></item>
        </channel></rss>
        """
        let parsed = Monitor.parseFeed(feed)
        check("RSS: заголовки разобраны", parsed.count == 2)
        check("RSS: первый заголовок верный", parsed.first?.title == "Первая новость")
        check("RSS: ссылка верная", parsed.first?.link == "https://example.com/1")
        check("RSS: CDATA и амперсанд раскрыты", parsed.last?.title == "Вторая & важная")
        check("RSS: запись без заголовка пропущена", !parsed.contains { $0.title.isEmpty })
        check("RSS: пустой текст безопасен", Monitor.parseFeed("").isEmpty)
        check("RSS: обычный текст безопасен", Monitor.parseFeed("это не лента").isEmpty)
        check("RSS: ограничение количества работает", Monitor.parseFeed(feed, limit: 1).count == 1)

        // Адрес погоды
        check("погода: русский город даёт адрес", Monitor.weatherURL(city: "Москва") != nil)
        check("погода: город с пробелом даёт адрес",
              Monitor.weatherURL(city: "Нижний Новгород") != nil)
        let weatherAddress = Monitor.weatherURL(city: "Москва")?.absoluteString ?? ""
        check("погода: адрес ведёт на wttr.in", weatherAddress.contains("wttr.in"))
        let meteo = #"{"timezone":"Europe/Moscow","current":{"temperature_2m":0.4,"apparent_temperature":-2.4,"relative_humidity_2m":100,"weather_code":45,"wind_speed_10m":1.35,"wind_direction_10m":42,"pressure_msl":1029.2,"visibility":100.0,"uv_index":0.0},"hourly":{"time":["2026-11-02T00:00","2026-11-02T01:00","2026-11-02T02:00","2026-11-02T03:00"],"temperature_2m":[1,1,0,0],"weather_code":[3,3,45,45],"precipitation_probability":[0,0,5,5]},"daily":{"time":["2026-11-02"],"temperature_2m_min":[-1.2],"temperature_2m_max":[2.6],"weather_code":[45],"sunrise":["2026-11-02T07:37"],"sunset":["2026-11-02T16:31"]}}"#
        let meteoReport = WeatherReport.parseOpenMeteo(Data(meteo.utf8), city: "Москва")
        check("погода: запасной Open-Meteo разбирается",
              meteoReport?.temp == 0 && meteoReport?.description == "Туман" && meteoReport?.windDirection == "СВ"
                  && meteoReport?.pressure == 772 && meteoReport?.days.first?.hours.count == 2
                  && meteoReport?.days.first?.sunrise == "07:37")
        check("погода: в адресе есть формат ответа", weatherAddress.contains("format"))

        // Сведения о программе
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        check("версия приложения известна", !(version ?? "").isEmpty)
        check("имя приложения задано",
              Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String == "Nora")

        // Голос: разбор просьбы (без побочных действий — только ответы)
        check("голос: на приветствие отвечает",
              monitor.answer(for: "привет").lowercased().contains("слушаю"))
        check("голос: на вопрос о времени отвечает",
              monitor.answer(for: "который час").contains("Сейчас"))
        check("Умный дом — плитки и состояние", HomeScreen.check())
        check("Умный дом — адрес сервера",
              HomeConnection.validate("http://127.0.0.1:8100") != nil &&
              HomeConnection.validate("http://nora.local") == nil &&
              !HomeLight.valid("lock.door"))
        check("⌘K — таймер без предлога", QuickPhrase.parse("таймер 10 минут") == .timer(600))
        check("⌘K — напоминание с запросом текста", QuickPhrase.parse("напомни завтра в 9") != nil)
        check("⌘K — нет действий из цитат", QuickPhrase.parse("что значит таймер 10 минут") == nil)
        check("голос: число цифрами понимает",
              LocalRequest.parse("таймер на 15 минут") == .timer(900))
        check("голос: число словом понимает",
              LocalRequest.parse("таймер на десять минут") == .timer(600))
        check("голос: уточняет длительность таймера",
              LocalRequest.parse("поставь таймер") == .clarify(.timer))
        check("голос: непонятную просьбу называет честно",
              monitor.answer(for: "абракадабра").contains("Не поняла"))
        check("голос: русский голос установлен",
              AVSpeechSynthesisVoice(language: "ru-RU") != nil)

        // Копия настроек: пишется в файл и читается обратно без потерь.
        do {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("nora-settings-test.plist")
            let saved = SettingsSync.save(to: file)
            let backup = SettingsSync.read(file)
            check("настройки: копия записывается", saved > 0)
            check("настройки: копия читается со всеми параметрами", backup?.settings.count == saved)
            check("настройки: служебные отметки в копию не попадают",
                  backup?.settings.keys.contains("nora_settings_saved_at") == false)
            check("настройки: чужой файл не принимается за копию",
                  SettingsSync.read(URL(fileURLWithPath: "/etc/hosts")) == nil)
            try? FileManager.default.removeItem(at: file)
            print("настройки: параметров \(saved), iCloud Drive " + (SettingsSync.iCloudFolder == nil ? "не включён" : "есть"))
        }

        // Жесты: искусственные руки — встроенные жесты, обучение и устойчивость.
        do {
            /// Рука: какие пальцы выпрямлены и куда смотрит большой.
            func hand(_ open: [Bool], thumb: CGFloat = 0, jitter: CGFloat = 0) -> Hand {
                let wrist = CGPoint(x: 0.5, y: 0.3)
                func j() -> CGFloat { CGFloat.random(in: -jitter...jitter) }
                var points = [wrist]
                // Большой: thumb > 0 — вверх, < 0 — вниз, 0 — прижат.
                if thumb != 0 {
                    let dir: CGFloat = thumb > 0 ? 1 : -1
                    points += [CGPoint(x: 0.47, y: 0.32 + 0.02 * dir), CGPoint(x: 0.45, y: 0.3 + 0.06 * dir),
                               CGPoint(x: 0.45, y: 0.3 + 0.1 * dir), CGPoint(x: 0.45 + j(), y: 0.3 + 0.15 * dir + j())]
                } else {
                    points += [CGPoint(x: 0.48, y: 0.32), CGPoint(x: 0.49, y: 0.34), CGPoint(x: 0.5, y: 0.35),
                               CGPoint(x: 0.51, y: 0.36)]
                }
                for (index, isOpen) in open.enumerated() {
                    let x = 0.47 + CGFloat(index) * 0.025
                    let lengths: [CGFloat] = isOpen ? [0.1, 0.15, 0.19, 0.23] : [0.1, 0.13, 0.11, 0.09]
                    for length in lengths { points.append(CGPoint(x: x + j(), y: wrist.y + length + j())) }
                }
                return Hand(points: points, isLeft: false)
            }
            check("жесты: 👍 узнаётся", BuiltInGesture.detect(hand([false, false, false, false], thumb: 1)) == .thumbsUp)
            check("жесты: 👎 узнаётся", BuiltInGesture.detect(hand([false, false, false, false], thumb: -1)) == .thumbsDown)
            check("жесты: ладонь — не служебный жест", BuiltInGesture.detect(hand([true, true, true, true])) == nil)

            let palm = (0..<12).map { _ in GestureFeatures.vector([hand([true, true, true, true], jitter: 0.004)]) }
            let fist = (0..<12).map { _ in GestureFeatures.vector([hand([false, false, false, false], jitter: 0.004)]) }
            let book = GestureBook(signs: [])
            book.teach("привет", samples: palm)
            book.teach("а", samples: fist)
            check("жесты: выученная ладонь узнаётся",
                  book.classify(GestureFeatures.vector([hand([true, true, true, true], jitter: 0.004)]))?.sign.phrase == "привет")
            check("жесты: буква дактиля помечена как буква", book.signs.first { $0.phrase == "а" }?.isLetter == true)
            check("жесты: незнакомый жест не угадывается",
                  book.classify(GestureFeatures.vector([hand([true, true, false, false]), hand([true, false, false, false])])) == nil)

            let recognizer = GestureRecognizer(book: book)
            var events: [GestureRecognizer.Event] = []
            var time: TimeInterval = 0
            func show(_ hands: [Hand], frames: Int) {
                for _ in 0..<frames {
                    time += 1.0 / 15
                    if let event = recognizer.feed(hands, time: time).event { events.append(event) }
                }
            }
            show([hand([true, true, true, true])], frames: 20)
            check("жесты: удержанный жест засчитан один раз", events == [.word("привет", letter: false)])
            show([], frames: 6)
            show([hand([true, true, true, true])], frames: 10)
            check("жесты: после паузы тот же жест засчитан снова", events.count == 2)
            show([hand([false, false, false, false], thumb: 1)], frames: 12)
            check("жесты: удержанный 👍 — команда «отправить»", events.last == .control(.thumbsUp))
        }

        // Умная память: разбор фраз — без записи в настоящую память.
        check("память: «запомни, что…»", MemoryParser.intent("Запомни, что я люблю кофе") == .remember("я люблю кофе"))
        check("память: «меня зовут» запоминается само", MemoryParser.intent("меня зовут Аня") == .remember("меня зовут аня"))
        check("память: «что ты обо мне знаешь»", MemoryParser.intent("Что ты обо мне знаешь?") == .recall(nil))
        check("память: «забудь про кофе»", MemoryParser.intent("забудь про кофе") == .forget("кофе"))
        check("память: просьба не считается фактом", MemoryParser.intent("мне нужно купить хлеб") == nil
                  && MemoryParser.intent("открой ютуб") == nil)
        check("память: от первого лица — в запись", MemoryParser.phrase("я люблю кофе") == "Любит кофе"
                  && MemoryParser.phrase("мой день рождения 12 мая") == "День рождения 12 мая")
        check("память: разделы по смыслу", MemoryCategory.guess("я люблю горы") == .likes
                  && MemoryCategory.guess("маму зовут Лена") == .people
                  && MemoryCategory.guess("день рождения 12 мая") == .dates)
        check("память: имя из записи", MemoryParser.name(in: [MemoryItem(id: "1", text: "Зовут аня", category: "person",
                                                                          created: Date(), source: "голос")]) == "Аня")

        // Яндекс Музыка: ссылки и разбор ответа — без сети.
        check("яндекс: ссылка на плейлист пользователя",
              YandexMusic.source(from: "https://music.yandex.ru/users/yamusic-top/playlists/1076")
                  == .userPlaylist(owner: "yamusic-top", kind: "1076"))
        check("яндекс: новая ссылка на плейлист",
              YandexMusic.source(from: "music.yandex.ru/playlists/lk.abc-123?utm_source=x") == .playlist(uuid: "lk.abc-123"))
        check("яндекс: альбом и чужие ссылки", YandexMusic.source(from: "https://music.yandex.ru/album/42") == .album(id: "42")
                  && YandexMusic.source(from: "https://youtube.com/playlist?list=1") == nil)
        let yandexSample = Data(#"{"result":{"title":"Тест","cover":{"uri":"avatars.yandex.net/x/%%"},"tracks":[{"id":"1","track":{"id":"7","title":"Песня","durationMs":150000,"coverUri":"avatars.yandex.net/c/%%","artists":[{"name":"А"},{"name":"Б"}],"albums":[{"id":9}]}}]}}"#.utf8)
        let parsedPlaylist = YandexMusic.parse(yandexSample, album: false)
        check("яндекс: плейлист разобран", parsedPlaylist?.title == "Тест" && parsedPlaylist?.tracks.count == 1
                  && parsedPlaylist?.tracks.first?.artists == "А, Б" && parsedPlaylist?.tracks.first?.duration == 150
                  && parsedPlaylist?.tracks.first?.webURL == "https://music.yandex.ru/album/9/track/7"
                  && parsedPlaylist?.coverURL == "https://avatars.yandex.net/x/1000x1000")

        let incompleteYandex = Data(#"{"result":{"title":"Мне нравится","trackCount":2,"tracks":[{"track":{"id":7,"title":"Песня"}}]}}"#.utf8)
        let yandexError = Data(#"{"result":{"error":"not-found","id":42}}"#.utf8)
        let emptyYandex = Data(#"{"result":{"title":"Мне нравится","trackCount":0,"tracks":[]}}"#.utf8)
        let directYandex = Data(#"{"result":{"title":"Мне нравится","trackCount":1,"tracks":[{"id":7,"title":"Песня"}]}}"#.utf8)
        check("яндекс: ошибка и неполный ответ не считаются плейлистом",
              YandexMusic.parse(incompleteYandex, album: false) == nil
                  && YandexMusic.parse(yandexError, album: true) == nil)
        check("яндекс: настоящий пустой плейлист отличим от ошибки, допустимы прямые треки",
              YandexMusic.parse(emptyYandex, album: false)?.tracks.count == 0
                  && YandexMusic.parse(directYandex, album: false)?.tracks.first?.webURL
                    == "https://music.yandex.ru/track/7")

        // Импорт из трёх сервисов: ссылки узнаются, страницы Spotify и SoundCloud разбираются без сети.
        check("импорт: сервис по ссылке",
              MusicImport.service(for: "https://open.spotify.com/intl-ru/playlist/37i9dQ?si=1") == .spotify
                  && MusicImport.spotifySource("spotify:album:4aaw")?.kind == "album"
                  && MusicImport.service(for: "https://soundcloud.com/forss/sets/soulhack") == .soundcloud
                  && MusicImport.service(for: "on.soundcloud.com/abc") == .soundcloud
                  && MusicImport.service(for: "music.yandex.ru/users/yamusic-top/playlists/1076") == .yandex
                  && MusicImport.yandexProfile("https://music.yandex.ru/users/someone/playlists") == "someone"
                  && MusicImport.yandexProfile("https://music.yandex.ru/users/someone/playlists/3") == nil
                  && MusicImport.service(for: "https://youtube.com/playlist?list=1") == nil)
        let spotifySample = Data(#"<html><script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"state":{"data":{"entity":{"type":"playlist","name":"Хиты","coverArt":{"sources":[{"url":"https://i.scdn.co/image/x"}]},"trackList":[{"uri":"spotify:track:7bx","title":"Loser","subtitle":"Tame\u00a0Impala, Kid","duration":223069,"isPlayable":true}]}}}}}}</script></html>"#.utf8)
        let spotify = MusicImport.parseSpotify(spotifySample)
        check("импорт: Spotify разобран", spotify?.title == "Хиты" && spotify?.tracks.count == 1
                  && spotify?.tracks.first?.webURL == "https://open.spotify.com/track/7bx"
                  && spotify?.tracks.first?.artists == "Tame Impala, Kid" && spotify?.coverURL == "https://i.scdn.co/image/x")
        let cloudSample = Data(#"<script>window.__sc_hydration = [{"hydratable":"playlist","data":{"title":"Soulhack","track_count":3,"artwork_url":"https://i1.sndcdn.com/a-large.jpg","tracks":[{"title":"City Ports","permalink_url":"https://soundcloud.com/forss/city-ports","duration":142000,"user":{"username":"Forss"},"artwork_url":"https://i1.sndcdn.com/t-large.jpg"},{"id":2},{"id":3}]}}];</script>"#.utf8)
        let cloud = MusicImport.parseSoundCloudPage(cloudSample)
        check("импорт: SoundCloud разобран и честно говорит, что не всё", cloud?.title == "Soulhack"
                  && cloud?.tracks.first?.artists == "Forss" && cloud?.tracks.first?.duration == 142
                  && cloud?.coverURL == "https://i1.sndcdn.com/a-t500x500.jpg" && cloud?.note?.contains("1 из 3") == true)
        check("импорт: одна ссылка на один плейлист, как её ни скопировали",
              MusicImport.canonical("https://open.spotify.com/intl-ru/playlist/37i9?si=abc")
                  == MusicImport.canonical("spotify:playlist:37i9")
                  && MusicImport.canonical("m.soundcloud.com/forss/sets/soulhack?utm_source=x")
                      == MusicImport.canonical("https://soundcloud.com/forss/sets/soulhack")
                  && MusicImport.canonical("music.yandex.ru/users/a/playlists/3?utm=1")
                      == "https://music.yandex.ru/users/a/playlists/3")
        check("импорт: трек Яндекса узнаётся, «/» в поиске не ломает адрес",
              MusicImport.service(for: "https://music.yandex.ru/album/9/track/7") == .yandex
                  && MusicService.spotify.searchURL("AC/DC Back")?.absoluteString == "https://open.spotify.com/search/AC%2FDC%20Back")
        check("ключ SoundCloud — отдельно от ключей API",
              KeyPaste.candidates(for: String(repeating: "a", count: 32) + ":" + String(repeating: "b", count: 32))
                  .map(\.title) == ["SoundCloud"]
                  && !ApiKeyStore.templates.contains { $0.title == "SoundCloud" })
        check("плеер сервиса: трек Яндекса играет в Норе через её официальный плеер",
              ServicePlayer.embedURL(for: "https://music.yandex.ru/album/9/track/7")?.absoluteString
                  == "https://music.yandex.ru/iframe/album/9/track/7"
                  && ServicePlayer.embedURL(for: "https://music.yandex.ru/users/a/playlists/3") == nil
                  && ServicePlayer.embedURL(for: "https://open.spotify.com/track/7bx") == nil)
        let geniusSample = Data(#"{"response":{"sections":[{"hits":[{"result":{"title":"101 причина (Romanized)","primary_artist":{"name":"Genius Romanizations"},"url":"https://genius.com/x","lyrics_state":"complete"}},{"result":{"title":"101 причина","primary_artist":{"name":"VILLIAN"},"url":"https://genius.com/Villian-101-lyrics","lyrics_state":"complete","instrumental":false}}]}]}}"#.utf8)
        check("текст песни: страница Genius того же исполнителя, без переводов",
              Lyrics.pick(from: geniusSample, title: "101 причина (prod. by OSA)", artist: "VILLIAN, OG Buda")?.absoluteString
                  == "https://genius.com/Villian-101-lyrics"
                  && Lyrics.pick(from: geniusSample, title: "Другая песня", artist: "Кто-то") == nil)
        check("имя пользователя: правила как в Telegram",
              Profile.usernameProblem("ye_rocky") == nil && Profile.usernameProblem("@Ye_Rocky") == nil
                  && Profile.usernameProblem("abc") != nil && Profile.usernameProblem("1rocky") != nil
                  && Profile.usernameProblem("rocky_") != nil && Profile.usernameProblem("ро_кки_ок") != nil
                  && Profile.usernameProblem("support") != nil
                  && Profile.usernameProblem("r7") != nil && Profile.usernameProblem("abc") != nil)
        check("быстрые ответы: по смыслу вопроса Норы",
              PetReplyBar.quickReplies(for: "Как дела?") == ["Отлично", "Так себе"]
                  && PetReplyBar.quickReplies(for: "Тебе чай или кофе?") == ["Чай", "Кофе"]
                  && PetReplyBar.quickReplies(for: "Включить музыку?") == ["Включи", "Не надо"]
                  && PetReplyBar.quickReplies(for: "Что ты сегодня делал?") == ["Расскажи", "Не знаю"]
                  && PetReplyBar.quickReplies(for: "Ты устал?") == ["Да", "Нет"]
                  && PetReplyBar.quickReplies(for: "Мне скучно…") == ["Поболтаем", "Включи музыку"]
                  && PetReplyBar.quickReplies(for: "Знаешь, у осьминога три сердца") == ["Интересно", "Расскажи ещё"]
                  && !PetReplyBar.quickReplies(for: "Ура, получилось!").contains("♥"))
        check("автоблокировка: по времени без дела, «никогда» не запирает",
              AppLock.idle(since: Date(timeIntervalSinceNow: -21), now: Date(), timeout: 20)
                  && !AppLock.idle(since: Date(timeIntervalSinceNow: -4), now: Date(), timeout: 5)
                  && !AppLock.idle(since: .distantPast, now: Date(), timeout: 0)
                  && AppLock.timeouts.map(\.seconds) == [5, 20, 60, 300, 600, 1200, 3600, 0])
        let notes = Changelog.parse("# Nora\n\nДата: 1 ноября 2026. Предыдущая версия: 0.1.\n\n## Музыка\n\n- Раз\n  и два\n- Три\n\n## Исправления\n\n- Четыре\n", version: "9.9")
        check("что нового: разделы и пункты из заметки",
              notes.date == "1 ноября 2026" && notes.sections.count == 2 && notes.sections[0].items == ["Раз и два", "Три"]
                  && notes.sections[1].title == "Исправления")
        check("что нового: заметки вшиты в сборку", Changelog.entry(for: Changelog.currentVersion) != nil)
        check("фразы: другой день недели не называется",
              !PhraseBank.fitsWeekday("Как твоя суббота проходит?", weekday: 1)
                  && PhraseBank.fitsWeekday("Как твоя суббота проходит?", weekday: 7)
                  && PhraseBank.fitsWeekday("Средний темп — самое то", weekday: 2)
                  && !PhraseBank.fitsWeekday("Уже среда!", weekday: 2))
        check("telegram: «напиши @user привет» и «отправь в телеграм …»",
              TelegramBridge.command("напиши @ye_rocky привет")?.username == "ye_rocky"
                  && TelegramBridge.command("напиши @ye_rocky привет")?.text == "привет"
                  && TelegramBridge.command("отправь в телеграм купить хлеб")?.text == "купить хлеб"
                  && TelegramBridge.command("отправь в телеграм купить хлеб")?.username == nil
                  && TelegramBridge.command("открой ютуб") == nil
                  && TelegramBridge.looksLikeToken("123456789:AAHdqTcvCH1vGWJxfSeofSAs0K5PALDsaw")
                  && !TelegramBridge.looksLikeToken("привет"))
        check("мои команды: сайт из адреса, поиск не считается",
              CommandsStore.siteHost("https://www.habr.com/ru/articles/1") == "habr.com"
                  && CommandsStore.siteHost("youtube.com") == "youtube.com"
                  && CommandsStore.siteHost("https://www.youtube.com/results?search_query=lofi") == nil
                  && CommandsStore.siteHost("https://www.google.com/search?q=блины") == nil
                  && CommandsStore.siteHost("file:///Users") == nil
                  && CommandsCatalog.item("site:example.org")?.url == "https://example.org")
        Monitor.shared.setSleepTimer(minutes: 30)
        let sleepOn = Monitor.shared.sleepTimerLeft
        Monitor.shared.setSleepTimer(minutes: nil)
        check("таймер сна: 30 минут включается и выключается", sleepOn == "30 мин" && !Monitor.shared.sleepTimerActive)
        check("быстрый вызов: сочетания разные, по умолчанию ⌥ Пробел",
              Set(QuickNora.shortcuts.map(\.id)).count == QuickNora.shortcuts.count
                  && QuickNora.shortcuts.first?.title == "⌥ Пробел")
        let widgetJSON = (try? JSONEncoder().encode(WidgetFeed.snapshot(Monitor.shared)))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        check("виджет: в файле все поля, которые читает расширение",
              Set(widgetJSON.keys).isSuperset(of: ["title", "artist", "playing", "position", "duration", "upNext",
                                                   "hasCover", "updated"]))
        let clipPage = #"{"videoRenderer":{"videoId":"abcDEF12345","thumbnail":{},"title":{"runs":[{"text":"Artist - Don't Stop (Official Music Video)"}]}}"#
            + #"{"videoRenderer":{"videoId":"zzzzzzzzzzz","thumbnail":{},"title":{"runs":[{"text":"Other Song (Official Video)"}]}}"#
        check("клип: находится официальное видео, чужое не берётся",
              MusicVideoFinder.pick(from: clipPage, title: "Don’t Stop (feat. Someone)")?.absoluteString == "https://www.youtube.com/watch?v=abcDEF12345"
                  && MusicVideoFinder.pick(from: clipPage, title: "Неизвестная песня") == nil)
        check("обложка: большая версия 1000×1000 для плеера",
              YandexMusic.bigCover("https://avatars.yandex.net/get-music-content/1/ab.c/200x200") == "https://avatars.yandex.net/get-music-content/1/ab.c/1000x1000"
                  && YandexMusic.bigCover("https://i1.sndcdn.com/a-t200x200.jpg") == "https://i1.sndcdn.com/a-t500x500.jpg"
                  && YandexMusic.bigCover("https://example.com/a.jpg") == nil)
        check("значки: новый символ на старой macOS заменяется похожим",
              SymbolCompat.resolve("play.fill") == "play.fill" && SymbolCompat.resolve("нет-такого-значка") == "circle.dashed")
        let themeDefaults = UserDefaults(suiteName: "nora.selftest.theme")!
        themeDefaults.removePersistentDomain(forName: "nora.selftest.theme")
        themeDefaults.set("dark", forKey: InterfaceLayout.active.appearanceKey("nora_theme"))
        themeDefaults.set(["1": "sf:star", "2": "file:/x.png"], forKey: InterfaceLayout.active.appearanceKey("nora_sidebar_icons"))
        themeDefaults.set("секрет", forKey: "nora_api_key")
        var requests = 0
        for action in ["click_in_window", "type_in_window"] {
            let allowed = NoraAgent.approval(mode: .risky, remote: false, risky: NoraAgent.requiresWindowApproval(action)) {
                requests += 1
                return false
            }
            check("отказ в управлении окном " + action, !allowed)
        }
        let remoteAllowed = NoraAgent.approval(mode: .never, remote: true, risky: NoraAgent.isRiskyShell("rm file")) {
            requests += 1
            return true
        }
        check("два запроса и запрет удалённого удаления", requests == 2 && !remoteAllowed)
        check("лимит темы до разбора", ThemeShare.decode(String(repeating: " ", count: ImportLimits.theme)
              + ThemeShare.encode(ThemeShare.current(name: "Т", defaults: themeDefaults))) == nil)
        let sharedTheme = ThemeShare.decode("Лови тему: " + ThemeShare.encode(ThemeShare.current(name: "Т", defaults: themeDefaults)))
        let hostile = ThemeShare.decode(#"{"format":"nora-theme","version":1,"name":"x","settings":{"nora_theme":"light","nora_telegram_token":"1"}}"#)
        themeDefaults.removePersistentDomain(forName: "nora.selftest.theme")
        check("темы: в файл идёт только оформление, свои картинки и чужие ключи отбрасываются",
              sharedTheme?.settings["nora_theme"] == "dark" && sharedTheme?.settings["nora_api_key"] == nil
                  && sharedTheme?.settings["nora_sidebar_icons"]?.contains("file:") == false
                  && hostile?.settings.keys.sorted() == ["nora_theme"])
        let storyDay = Date()
        let story = DayStory.make(day: storyDay, artists: ["Автор": 3700], songs: ["Песня — Автор": 1800, "Короткая — Б": 10],
                                  commands: [CommandEntry(date: storyDay, text: "Открыла Safari"),
                                             CommandEntry(date: storyDay, text: "Плеер: пауза")], talks: 2)
        check("история дня: музыка и дела без служебных записей",
              story.sections[0].lines.first == "Музыка играла 1 ч 1 мин" && story.sections[0].lines.count == 3
                  && story.sections[1].lines.first == "Разговоров с Норой: 2, дел через Нору: 1"
                  && !story.plain.contains("Плеер: пауза"))
        let lastEvening = DateComponents(calendar: .current, year: 2026, month: 11, day: 30, hour: 22).date!
        let midMonth = DateComponents(calendar: .current, year: 2026, month: 11, day: 15, hour: 22).date!
        let newYearEve = DateComponents(calendar: .current, year: 2026, month: 12, day: 31, hour: 21, minute: 30).date!
        // Рука из точек: запястье внизу, у каждого пальца 4 точки вдоль направления (dx, dy), длина len.
        func fakeHand(_ out: [Bool], point: CGVector = CGVector(dx: 0, dy: 1)) -> Hand {
            var pts = [CGPoint(x: 0.5, y: 0.3)]
            let bases: [CGPoint] = [CGPoint(x: 0.44, y: 0.33), CGPoint(x: 0.46, y: 0.4), CGPoint(x: 0.5, y: 0.41),
                                    CGPoint(x: 0.54, y: 0.4), CGPoint(x: 0.57, y: 0.38)]
            for finger in 0..<5 {
                let base = bases[finger]
                let dir = finger == 1 ? point : (finger == 0 ? CGVector(dx: -0.7, dy: 0.7) : CGVector(dx: 0, dy: 1))
                for joint in 0..<4 {
                    let t = CGFloat(joint) * 0.03
                    if out[finger] {
                        pts.append(CGPoint(x: base.x + dir.dx * t, y: base.y + dir.dy * t))
                    } else {
                        // Согнут: кончик возвращается к ладони.
                        let bend = joint < 2 ? t : 0.06 - (t - 0.06) * 1.6
                        pts.append(CGPoint(x: base.x + (finger == 0 ? 0.03 : 0), y: base.y + bend * 0.6))
                    }
                }
            }
            return Hand(points: pts, isLeft: false)
        }
        let waveTracks = [Monitor.PlaylistTrack(path: "a", displayName: "Затравка", artist: "Автор"),
                          Monitor.PlaylistTrack(path: "b", displayName: "Ещё", artist: "Автор"),
                          Monitor.PlaylistTrack(path: "c", displayName: "Друг", artist: "Сосед"),
                          Monitor.PlaylistTrack(path: "d", displayName: "Чужой", artist: "Никто"),
                          Monitor.PlaylistTrack(path: "e", displayName: "Плохой", disliked: true, artist: "Автор")]
        let waveOrder = Monitor.waveOrder(seedArtist: "Автор", seedPath: "a", tracks: waveTracks,
                                          artistLog: ["2026-10-01": ["Автор": 600, "Сосед": 500]], songLog: [:], random: false)
        let myWave = Monitor.waveOrder(seedArtist: nil, seedPath: nil, tracks: waveTracks,
                                       artistLog: ["2026-10-01": ["Сосед": 900, "Автор": 100]], songLog: [:], random: false)
        check("моя волна: без затравки — сначала самые слушаемые исполнители", myWave.first == "c")
        check("волна: тот же исполнитель, потом кого слушают вместе, без затравки и «не нравится»",
              waveOrder == ["b", "c", "d"])
        let searchLists = [Monitor.Playlist(id: "1", name: "Один", tracks: [Monitor.PlaylistTrack(path: "x", displayName: "Летний дождь", artist: "Б"),
                                                                             Monitor.PlaylistTrack(path: "y", displayName: "Дождь", artist: "А")]),
                           Monitor.Playlist(id: "2", name: "Два", tracks: [Monitor.PlaylistTrack(path: "y", displayName: "Дождь", artist: "А")])]
        let searchHits = PlayerScreen.searchLibrary("дождь", in: searchLists)
        check("поиск по медиатеке: все плейлисты, без повторов, с начала слова выше",
              searchHits.count == 2 && searchHits[0].track == 1)
        let wrap = YearWrap.make(year: "2026", artistLog: ["2026-03-14": ["А": 7200], "2026-05-01": ["Б": 600], "2025-12-31": ["В": 9999]],
                                 songLog: ["2026-03-14": ["Песня — А": 7200]])
        check("итоги года: часы, лучший месяц и день только за этот год",
              YearWrap.hours(wrap.totalSeconds) == "2 ч" && wrap.artists.first?.name == "А" && wrap.artistCount == 2
                  && wrap.bestDay?.day == "2026-03-14" && wrap.bestMonth == "Март 2026" && YearWrap.dayTitle("2026-03-14") == "14 марта")
        let cal = Calendar.current
        let nine = cal.date(bySettingHour: 9, minute: 5, second: 0, of: Date())!
        let eight = cal.date(bySettingHour: 8, minute: 59, second: 0, of: Date())!
        var task = ScheduledTask(hour: 9, minute: 0, request: "утренняя сводка")
        let dueAtNine = task.isDue(now: nine), dueAtEight = task.isDue(now: eight)
        task.lastRun = nine
        check("расписание: в 9:00 один раз в день, не раньше",
              dueAtNine && !dueAtEight && !task.isDue(now: nine.addingTimeInterval(60))
                  && ScheduledTask(hour: 9, minute: 0, weekdays: [2, 3, 4, 5, 6], request: "x").daysTitle == "по будням")
        let incognitoReply = Incognito.command("не записывай этот разговор")
        let blocked = Monitor.shared.remember("я люблю тест-инкогнито", source: "голос")
        _ = Incognito.command("можешь записывать")
        check("не записывай: память и журнал молчат, потом снова записывает",
              incognitoReply != nil && blocked.contains("не запомню") && !Incognito.isOn
                  && !Monitor.shared.memoryItems.contains { $0.text.contains("тест-инкогнито") })
        check("язык жестов: формы кисти без обучения",
              Handshape.detect(fakeHand([false, true, false, false, true])) == .rock
                  && Handshape.detect(fakeHand([false, true, true, false, false]).spreading()) == .victory
                  && Handshape.detect(fakeHand([false, true, false, false, false])) == .pointUp
                  && Handshape.detect(fakeHand([false, true, false, false, false], point: CGVector(dx: -1, dy: 0))) == .pointRight
                  && Handshape.detect(fakeHand([false, false, false, false, false])) == .fist
                  && WaveDetector.isWave([(0.4, 0.1), (0.5, 0.1), (0.6, 0.1), (0.5, 0.1), (0.4, 0.1), (0.5, 0.1), (0.6, 0.1)])
                  && !WaveDetector.isWave([(0.4, 0.1), (0.41, 0.1), (0.42, 0.1), (0.41, 0.1), (0.4, 0.1), (0.41, 0.1)]))
        check("жесты-команды: подборка по умолчанию у каждого жеста",
              GestureCommands.defaults.count == Handshape.allCases.count
                  && GestureCommands.defaults[.pointRight] == .next && GestureCommands.defaults[.love] == .heart)
        check("топ месяца и года: в конце периода вечером, уточняется после",
              Monitor.topIsDue("2026-11", now: lastEvening) == (true, false)
                  && Monitor.topIsDue("2026-11", now: midMonth) == (false, false)
                  && Monitor.topIsDue("2026-10", now: midMonth) == (true, true)
                  && Monitor.topIsDue("2026", now: newYearEve) == (true, false)
                  && Monitor.topIsDue("2026", now: lastEvening) == (false, false)
                  && Monitor.topIsDue("2025", now: midMonth) == (true, true)
                  && Monitor.yearTitle("2026") == "Топ · 2026")
        check("топ месяца: песни только этого месяца, название по-русски",
              Monitor.monthTop(["2026-10-03": ["А — Б": 100, "В — Г": 20], "2026-11-01": ["А — Б": 500]], month: "2026-10")
                  .map(\.artist) == ["А — Б"]
                  && Monitor.monthTitle("2026-10") == "Топ · Октябрь 2026")
        check("английский: разделы и подписи разделов в верхнем регистре",
              Localizer.englishPack["Музыка"] == "Music" && Localizer.englishPack["Настройки"] == "Settings"
                  && Localizer.table(for: Localizer.russian).isEmpty)
        check("мой топ: время песни пишется отдельно от исполнителя",
              ListeningStats.top(["2026-10-30": ["Песня — Автор": 90]], period: .all).first?.artist == "Песня — Автор")
        check("дата выхода: «2026-07-24T…» → «24 июля 2026»",
              MusicImport.readableDate("2026-07-24T00:00:00+03:00") == "24 июля 2026" && MusicImport.readableDate("2026") == nil)
        check("импорт: перенос списком «Исполнитель — Название»",
              MusicImport.textList([Monitor.PlaylistTrack(path: "x", displayName: "Loser", artist: "Tame Impala"),
                                    Monitor.PlaylistTrack(path: "y", displayName: "Без автора")]) == "Tame Impala — Loser\nБез автора")

        // Свой образ: лицо по трём точкам и белый фон.
        let customFace = CustomOutfit(key: "t", title: "t", file: "t.png", leftEye: CGPoint(x: 0.4, y: 0.2),
                                      rightEye: CGPoint(x: 0.6, y: 0.2), mouth: CGPoint(x: 0.5, y: 0.28))
            .face(imageSize: CGSize(width: 1000, height: 2000))
        check("свой образ: два глаза и рот по точкам", customFace.eyes.count == 2 && customFace.mouthWidth > 0.05
                  && abs(customFace.eyes[0].tilt) < 0.001)
        if let context = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 160,
                                   space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
            context.setFillColor(CGColor(red: 0.6, green: 0.2, blue: 0.3, alpha: 1))
            context.fill(CGRect(x: 10, y: 10, width: 20, height: 20))
            if let image = context.makeImage(), let clean = PetAssets.removeBackground(image),
               let data = clean.dataProvider?.data, let bytes = CFDataGetBytePtr(data) {
                let corner = bytes[3], center = bytes[(20 * 40 + 20) * 4 + 3]
                check("свой образ: белый фон убирается, сама картинка остаётся", corner == 0 && center == 255)
            }
        }

        // Слово «Нора»: фоновое слушание выполняет только обращённые к ней фразы.
        check("«Нора»: просьба после имени", WakeWord.command(in: "Нора, открой ютуб") == "открой ютуб")
        check("«Нора»: имя в конце фразы", WakeWord.command(in: "включи музыку, Нора") == "включи музыку")
        check("«Нора»: позвали без просьбы", WakeWord.command(in: "Нора!") == "")
        check("«Нора»: чужой разговор не трогаем", WakeWord.command(in: "пойдём в кино вечером") == nil)
        check("«Нора»: слово внутри другого не считается", WakeWord.command(in: "это просто нормально") == nil)
        check("«Нора»: «Норочка» тоже зовёт", WakeWord.command(in: "Норочка, который час") == "который час")

        // ИИ-помощник: выбор пути, оценка опасности, запуск команд — без сети.
        check("помощник: простые команды Нора делает сама",
              monitor.handlesLocally("открой ютуб") && monitor.handlesLocally("таймер на 5 минут"))
        check("помощник: незнакомая просьба уходит помощнику",
              !monitor.handlesLocally("разбери почту и ответь Ивану, что я опоздаю"))
        check("помощник: удаление и sudo считаются опасными",
              NoraAgent.isRiskyShell("rm -rf ~/tmp") && NoraAgent.isRiskyShell("sudo pmset sleepnow")
                  && NoraAgent.isRiskyShell("echo hi > file.txt"))
        check("помощник: чтение не считается опасным",
              !NoraAgent.isRiskyShell("du -sh ~/Downloads") && !NoraAgent.isRiskyShell("ls -la | head -5")
                  && !NoraAgent.isRiskyShell("sw_vers 2>&1"))
        check("помощник: опасный AppleScript замечается",
              NoraAgent.isRiskyAppleScript("tell application \"Finder\" to delete file \"a\"")
                  && !NoraAgent.isRiskyAppleScript("tell application \"Safari\" to activate"))
        check("помощник: команда выполняется и возвращает вывод",
              NoraAgent.runProcess("/bin/echo", ["нора"], timeout: 5) == (0, "нора"))
        check("помощник: зависшая команда останавливается по времени",
              NoraAgent.runProcess("/bin/sleep", ["5"], timeout: 0.5).0 == 124)
        let agentBody = NoraAgent(apiKey: "test", confirmMode: .risky)
            .requestBody([["role": "user", "content": "привет"]])
        check("помощник: тело запроса — корректный JSON с моделью и инструментами",
              JSONSerialization.isValidJSONObject(agentBody)
                  && agentBody["model"] as? String == "claude-opus-5-5"
                  && (agentBody["tools"] as? [[String: Any]])?.count == 7)

        // Статистика прослушивания: чистые подсчёты, без звука и диска.
        do {
            let now = Date()
            let day = { (back: Int) in
                ListeningStats.dayKey(Calendar.current.date(byAdding: .day, value: -back, to: now)!)
            }
            let log: [String: [String: Double]] = [
                day(0): ["Огни": 3600, "Маяк": 600],
                day(3): ["Маяк": 1800],
                day(20): ["Маяк": 7200],
                day(200): ["Высота": 36000],
                day(500): ["Высота": 3600],
            ]
            let week = ListeningStats.top(log, period: .week, now: now)
            check("топ: за неделю первый тот, кого слушали дольше",
                  week.first?.artist == "Огни" && week.first?.seconds == 3600)
            check("топ: за неделю старые дни не считаются",
                  week.count == 2 && week.last?.seconds == 2400)
            check("топ: за месяц лидер меняется",
                  ListeningStats.top(log, period: .month, now: now).first?.artist == "Маяк")
            check("топ: за год и за всё время",
                  ListeningStats.top(log, period: .year, now: now).first?.seconds == 36000
                      && ListeningStats.top(log, period: .all, now: now).first?.seconds == 39600)
            let bars = ListeningStats.series(log, period: .week, now: now)
            check("топ: график недели — 7 дней, сегодня последний",
                  bars.count == 7 && bars.last?.isCurrent == true && bars.last?.seconds == 4200)
            // Новости: лента издания, заголовки со страницы и текст статьи.
            let rss = """
            <rss><channel><title>Пример</title>
            <item><title><![CDATA[Свежая &laquo;новость&raquo;]]></title><link>https://ex.ru/news/2026/1</link>
            <pubDate>\(DateFormatter.rfc822Sample(now.addingTimeInterval(-3600)))</pubDate>
            <description><![CDATA[<p>Анонс &#8212; коротко</p>]]></description>
            <enclosure url="https://ex.ru/a.jpg" type="image/jpeg"/></item>
            <item><title>Старая новость</title><link>https://ex.ru/news/2020/2</link>
            <pubDate>Mon, 06 Jan 2020 10:00:00 +0300</pubDate></item>
            </channel></rss>
            """
            let parsed = NewsReader.parseHeadlines(xml: rss)
            check("новости: лента разобрана с датой, анонсом и картинкой",
                  parsed.count == 2 && parsed[0].title == "Свежая «новость»" && parsed[0].date != nil
                      && parsed[0].summary == "Анонс — коротко" && parsed[0].image == "https://ex.ru/a.jpg")
            let todayNews = NewsReader.today(parsed, now: now)
            check("новости: за день только свежие",
                  todayNews.fresh && todayNews.items.map { $0.title } == ["Свежая «новость»"])
            check("новости: название ленты", NewsReader.channelTitle(rss) == "Пример")
            let page = """
            <html><head><link rel="alternate" type="application/rss+xml" href="/rss/all"></head><body>
            <a href="/news/2026/10/28/metro-12345">В Москве открыли ещё три станции метро сегодня</a>
            <a href="/about">О нас и наша команда редакции сайта</a>
            <a href="https://other.ru/news/12345">Чужая ссылка на другой сайт с новостью дня</a>
            </body></html>
            """
            let base = URL(string: "https://ex.ru/")!
            check("новости: лента, объявленная сайтом, находится",
                  NewsReader.discoverFeeds(html: page, base: base) == ["https://ex.ru/rss/all"])
            let fromPage = NewsReader.headlinesFromPage(html: page, base: base)
            check("новости: со страницы берутся только статьи этого сайта",
                  fromPage.count == 1 && fromPage[0].link == "https://ex.ru/news/2026/10/28/metro-12345")
            let article = NewsReader.extractArticle(html: """
            <html><head><meta property="og:title" content="Заголовок статьи"></head><body>
            <nav><p>Меню сайта со ссылками на все разделы и рубрики</p></nav>
            <article><h1>Заголовок</h1><p>Первый абзац статьи, в котором рассказывается главное.</p>
            <p>Второй абзац с подробностями: что произошло и почему это важно.</p>
            <p>Подпишитесь на наш канал, чтобы не пропустить новости дня!</p></article>
            </body></html>
            """, link: "https://ex.ru/news/1", fallbackTitle: "")
            check("новости: из статьи берутся абзацы без меню и рекламы",
                  article.title == "Заголовок статьи" && article.paragraphs.count == 2)

            check("топ: часы пишутся по-русски",
                  ListeningStats.duration(3600 * 12 + 300) == "12 ч 5 мин"
                      && ListeningStats.duration(2700) == "45 мин"
                      && ListeningStats.artistCount(3) == "3 исполнителя")
        }

        // Голос для ответов выбран. Беззвучно: озвучку-проверку убрали по просьбе —
        // Нора не должна говорить сама по себе, только отвечая.
        check("голос: голос для ответов выбран", monitor.answerVoice != nil)
        check("голос: выбран русский голос",
              monitor.answerVoice?.language.hasPrefix("ru") == true)
        check("голос: речь режется на фразы",
              Monitor.sentences(of: "Привет. Как дела? Хорошо!").count == 3)
        check("голос: одна фраза остаётся целой",
              Monitor.sentences(of: "Просто фраза").count == 1)
        check("голос: хвост без точки не теряется",
              Monitor.sentences(of: "Первое. Второе без точки").count == 2)
        if let voice = monitor.answerVoice {
            print("голос: выбран \(voice.name) (\(voice.identifier))")
        }
        print("голос: русские голоса в системе = "
              + Monitor.russianVoiceChoices.map(\.name).joined(separator: ", "))
        let voiceNames = Monitor.russianVoiceChoices.map { $0.name.lowercased() }
        check("голос: список голосов без повторов", Set(voiceNames).count == voiceNames.count)

        // Нейроголос: синтез проверяем молча — сравниваем размер записи, а не слушаем.
        print("голос: нейродвижок " + (Monitor.neuralVoiceAvailable ? "есть" : "не установлен"))
        if Monitor.neuralVoiceAvailable {
            let record = NSTemporaryDirectory() + "nora-voice-check.wav"
            let size = monitor.synthesizeNeural("Проверка голоса.", to: record)
            print("голос: размер записи нейроголоса = \(size) байт")
            check("голос: нейродвижок синтезирует речь", size > 20000)
            try? FileManager.default.removeItem(atPath: record)
        } else {
            check("голос: без движка отвечает системным голосом",
                  monitor.answerVoice != nil)
        }

        // Запасные пути проверяем беззвучно: смотрим, куда ведёт выбор голоса.
        // Облако на время проверки выключаем — иначе оно перекроет остальные пути.
        let savedNeural = monitor.neuralVoice
        let savedCloud = monitor.cloudVoice
        monitor.cloudVoice = false

        monitor.neuralVoice = false
        check("голос: выбранный голос один на всё — старый флажок его не перебивает",
              monitor.route(for: "silero:xenia") == .silero || !SileroSpeaker.available)
        monitor.neuralVoice = true
        check("голос: при включённом нейроголосе путь ведёт к нейро",
              monitor.route(for: "piper:irina") == .neural || !Monitor.neuralVoiceAvailable)
        check("голос: Ксения звучит через Silero, если он установлен",
              monitor.route(for: "silero:xenia") == .silero || !SileroSpeaker.available)
        check("голос: системный голос выбирается напрямую",
              monitor.route(for: "system:x") == .system)
        check("голос: разбор выбора «движок:голос»",
              Monitor.voiceEngine("cloud:alena") == "cloud" && Monitor.voiceValue("cloud:alena") == "alena")

        // Облачный голос: разбор ответа SpeechKit проверяем на выдуманном ответе —
        // без ключа. Сам синтез в облаке проверяется отдельно, вживую.
        let chunkA = Data(repeating: 7, count: 2000).base64EncodedString()
        let chunkB = Data(repeating: 9, count: 500).base64EncodedString()
        let fakeResponse = Data(("{\"result\":{\"audioChunk\":{\"data\":\"\(chunkA)\"}}}\n"
                                 + "{\"result\":{\"audioChunk\":{\"data\":\"\(chunkB)\"}}}").utf8)
        check("облако: звук склеивается из нескольких сообщений",
              Monitor.audioChunks(from: fakeResponse).count == 2500)
        check("облако: пустой ответ не ломает разбор",
              Monitor.audioChunks(from: Data("{}".utf8)).isEmpty)
        check("облако: готовность считается верно",
              monitor.cloudVoiceReady == (!monitor.speechkitKey.isEmpty
                                          && !monitor.speechkitFolder.isEmpty))
        print("облако: ключ SpeechKit " + (monitor.cloudVoiceReady ? "задан" : "не задан"))

        // Выбор голоса и темпа речи
        check("облако: голоса в списке без повторов",
              Set(Monitor.cloudVoices.map(\.name)).count == Monitor.cloudVoices.count)
        check("облако: имя голоса задано строчными буквами",
              !monitor.cloudVoiceName.isEmpty
                  && monitor.cloudVoiceName == monitor.cloudVoiceName.lowercased())
        check("облако: темп в разумных пределах",
              monitor.cloudVoiceSpeed >= 0.7 && monitor.cloudVoiceSpeed <= 1.3)
        print("облако: голос «\(monitor.cloudVoiceName)», темп \(monitor.cloudVoiceSpeed)")

        // Прослушивание: без ключа должно честно отказать, а не молчать.
        // С ключом проверку не запускаем — иначе само-проверка заговорит вслух.
        if !monitor.cloudVoiceReady {
            let audition = monitor.auditionCloudVoice()
            check("облако: без ключа прослушивание честно отказывает",
                  audition.contains("впишите ключ"))
            print("облако: прослушивание без ключа → «\(audition)»")
        } else {
            print("облако: ключ есть, прослушивание доступно")
        }

        monitor.cloudVoice = true
        check("облако: без ключа путь к облаку не ведёт",
              monitor.cloudVoiceReady || monitor.voiceRoute != .cloud)
        check("облако: с ключом путь ведёт к облаку",
              !monitor.cloudVoiceReady || monitor.route(for: "cloud:alena") == .cloud)

        monitor.cloudVoice = savedCloud
        monitor.neuralVoice = savedNeural

        // Распознанное разбирается тем же путём, что и сказанное в микрофон.
        let replyTime = monitor.handleTranscript("который час")
        check("голос: на сказанное отвечает", replyTime.contains("Сейчас"))
        check("голос: услышанное запомнено для экрана", monitor.heardText == "который час")
        check("голос: ответ записан для экрана", monitor.spokenAnswer == replyTime)
        check("голос: пустую фразу честно пропускает",
              monitor.handleTranscript("   ").contains("Ничего не расслышала"))

        print("голос: распознавание речи доступно = \(monitor.isSpeechAvailable)")
        let micAccess = AVCaptureDevice.authorizationStatus(for: .audio)
        let micWord = micAccess == .authorized ? "разрешён"
            : micAccess == .denied ? "запрещён" : "спросит при первом нажатии"
        print("голос: доступ к микрофону = \(micWord)")
        monitor.stopSpeaking()

        let updateKey = Bundle.main.object(forInfoDictionaryKey: "NoraUpdateKey") as? String ?? ""
        check("обновление: открытый ключ записан", Data(base64Encoded: updateKey)?.count == 32)
        check("обновление: распорядитель обновлений поднят", Updater.shared.isReady)
        check("обновление: 0.1.10 новее 0.1.9", Updater.isNewer("0.1.10", than: "0.1.9"))

        // Вставить ключ: сервис угадывается по виду ключа.
        let guess = { (key: String) in KeyPaste.candidates(for: key).map(\.title) }
        check("ключи: sk-ant- → Claude, sk-or- → OpenRouter, sk- → OpenAI/DeepSeek",
              guess("sk-ant-api03-abc") == ["Claude"] && guess("sk-or-v1-abc") == ["OpenRouter"]
                && guess("sk-proj-abc") == ["OpenAI", "DeepSeek"])
        check("ключи: Gemini, Groq, GitHub, Telegram-бот, Hugging Face узнаются",
              guess("AIzaSyD-abc") == ["Google Gemini"] && guess("AQ.Ab8RN-test") == ["Google Gemini"] && guess("gsk_abc") == ["Groq"] && guess("ghp_abc") == ["GitHub"]
                && guess("1234567890:AAH9xYzAbCdEfGhIjKlMnOpQrStUvWxYz12") == ["Telegram-бот"] && guess("hf_abc") == ["Hugging Face"])
        check("ключи: обычный текст ключом не считается", guess("привет как дела").isEmpty && !KeyPaste.looksLikeKey("просто текст"))

        // База фраз: подстановки, темы по обстановке.
        var phraseScene = PhraseContext(hour: 9, weekday: 2, idleMinutes: 0, name: "Аня", temp: 3, weather: "снег",
                                        track: nil, artist: nil, app: nil, todo: nil, todoCount: 0, event: nil,
                                        like: nil, topArtist: nil, headline: nil, busy: false)
        check("фразы: {имя} и {погода} подставляются", phraseScene.fill("{имя}, на улице {темп}°, {погода}") == "Аня, на улице 3°, снег")
        check("фразы: без музыки шаблон про трек не берётся", phraseScene.fill("Мне нравится «{трек}»") == nil)
        phraseScene.track = "Звезда"
        check("фразы: играет музыка — тема «музыка» в приоритете, утро — «утро»",
              phraseScene.topics.contains { $0.0 == "музыка" } && phraseScene.topics.contains { $0.0 == "утро" })
        check("фразы: «Попей воды, пожалуйста» и «Попей воды, ладно?» — одна мысль, повторяться не будут",
              PhraseBank.similar(PhraseBank.stems("Попей воды, пожалуйста."), PhraseBank.stems("Попей воды, ладно?"))
                && !PhraseBank.similar(PhraseBank.stems("Попей воды"), PhraseBank.stems("Как прошёл день?")))
        check("фразы: во встроенной базе больше 100 фраз по 18 темам",
              PhraseBank.base.count > 100 && Set(PhraseBank.base.map(\.topic)).count >= 18)

        // Другие ИИ: разговор в формате OpenAI и ответ обратно в формате Claude.
        let converted = AIProviders.openAIMessages(system: "S", messages: [
            ["role": "user", "content": "открой сафари"],
            ["role": "assistant", "content": [["type": "text", "text": "Открываю"],
                                              ["type": "tool_use", "id": "c1", "name": "open_item", "input": ["target": "Safari"]]]],
            ["role": "user", "content": [["type": "tool_result", "tool_use_id": "c1", "content": "Открыто"]]],
        ])
        let callArgs = ((converted[2]["tool_calls"] as? [[String: Any]])?.first?["function"] as? [String: Any])?["arguments"] as? String
        check("ИИ: разговор переводится в формат OpenAI (система, вызов функции, ответ инструмента)",
              converted.count == 4 && converted[0]["role"] as? String == "system"
                && callArgs?.contains("Safari") == true
                && converted[3]["role"] as? String == "tool" && converted[3]["tool_call_id"] as? String == "c1")
        let shaped = AIProviders.claudeShaped(["choices": [["finish_reason": "tool_calls", "message": [
            "content": "", "tool_calls": [["id": "x", "type": "function",
                                           "function": ["name": "screenshot", "arguments": "{}"]]]]]]])
        check("ИИ: вызов функции из ответа OpenAI становится tool_use",
              shaped["stop_reason"] as? String == "tool_use"
                && (shaped["content"] as? [[String: Any]])?.first?["name"] as? String == "screenshot")
        let geminiBody = NoraAgent(apiKey: "", confirmMode: .risky,
                                   provider: AIProvider(id: "gemini", baseURL: "https://x", model: "gemini-flash-latest"))
            .openAIBody([["role": "user", "content": "привет"]])
        check("ИИ: Gemini отвечает быстро — без «размышлений»",
              (geminiBody["reasoning_effort"] as? String == "none"
               || AIProviders.rejectsEffort.contains("gemini-flash-latest"))
                && geminiBody["model"] as? String == "gemini-flash-latest")

        check("память: «Нора, запомни, что меня зовут Аня» → «Зовут Аня»",
              MemoryParser.phrase("Нора, запомни, что меня зовут Аня") == "Зовут Аня"
                && MemoryParser.phrase("запомни что я люблю горы") == "Любит горы")

        // Быстрые ответы: папки — сами, разговор — без инструментов.
        check("быстро: «Сколько места занимают Загрузки?» — считает сама",
              monitor.folderSizeQuery("Сколько места занимают Загрузки?")?.title == "Загрузки"
                && monitor.folderSizeQuery("как дела") == nil)
        check("быстро: «как дела?» и «расскажи шутку» — без инструментов, «открой ютуб» — с ними",
              !monitor.needsTools("как дела?") && !monitor.needsTools("расскажи шутку") && monitor.needsTools("открой ютуб"))
        check("быстро: 12,3 гигабайта и 512 мегабайт",
              Monitor.spokenBytes(12_300_000_000) == "12,3 гигабайта" && Monitor.spokenBytes(512_000_000) == "512 мегабайт")

        // Настроение и «не беспокоить».
        check("настроение: «[радость] Ура!» → радость и текст без тега",
              Mood.split("[радость] Ура, получилось!").0 == .joy && Mood.split("[радость] Ура, получилось!").1 == "Ура, получилось!")
        check("настроение: без тега — текст как есть", Mood.split("Привет").0 == nil && Mood.split("Привет").1 == "Привет")
        check("настроение: грусть — ниже и медленнее, радость — выше", Mood.sad.prosody.pitch == "low" && Mood.joy.prosody.pitch == "high")

        // Навыки: похожая фраза узнаётся, опасные шаги не запоминаются.
        check("навыки: «Нора, включи режим не беспокоить!» → «включи режим не беспокоить»",
              SkillBook.normalize("Нора, включи режим не беспокоить!") == "включи режим не беспокоить")
        check("навыки: «включи режим не беспокоить» ≈ «включить режим не беспокоить»",
              SkillBook.similarity("включи режим не беспокоить", "включить режим не беспокоить") >= 0.8
                && SkillBook.similarity("включи режим не беспокоить", "открой ютуб") < 0.3)
        check("навыки: безопасные шаги повторяются, опасные — нет",
              SkillBook.repeatable([SkillStep(tool: "open_item", input: ["target": "https://youtube.com"])])
                && !SkillBook.repeatable([SkillStep(tool: "run_shell", input: ["command": "rm -rf ~/Downloads/x"])])
                && !SkillBook.repeatable([]))
        check("ИИ: DeepSeek без лишнего параметра",
              AIProviders.quickEffort(AIProvider(id: "deepseek", baseURL: "", model: "")) == nil)
        check("ИИ: на выбор Claude, OpenAI, Gemini, DeepSeek, локальная модель и своё API",
              ["claude", "openai", "gemini", "deepseek", "ollama", "custom"].allSatisfy { id in AIProviders.presets.contains { $0.id == id } })
        let editActions = NSApp.mainMenu?.items.flatMap { $0.submenu?.items ?? [] }.compactMap(\.action) ?? []
        check("меню «Правка»: копировать, вставить, вырезать, выбрать все",
              [#selector(NSText.copy(_:)), #selector(NSText.paste(_:)), #selector(NSText.cut(_:)),
               #selector(NSText.selectAll(_:))].allSatisfy(editActions.contains))

        // Свои API: ключ подставляется по способу подключения и только на адрес API.
        func apiSample(_ auth: ApiConnection.Auth, _ url: String, field: String = "") -> ApiConnection {
            ApiConnection(id: "t", name: "Тест", baseURL: url, auth: auth, field: field, note: "", added: Date())
        }
        let bearer = try? ApiKeyStore.makeRequest(apiSample(.bearer, "https://api.example.com/v1"), key: "K1",
                                                  method: "get", path: "/items", query: ["q": "кот"])
        check("API: Bearer — ключ в заголовке, путь и параметры на месте",
              bearer?.value(forHTTPHeaderField: "Authorization") == "Bearer K1"
                && bearer?.url?.absoluteString.hasPrefix("https://api.example.com/v1/items?q=") == true)
        let byQuery = try? ApiKeyStore.makeRequest(apiSample(.query, "https://api.openweathermap.org/data/2.5", field: "appid"),
                                                   key: "K2", method: "GET", path: "weather")
        check("API: ключ параметром ?appid=", byQuery?.url?.query?.contains("appid=K2") == true)
        let byPath = try? ApiKeyStore.makeRequest(apiSample(.path, "https://api.telegram.org/bot{key}"), key: "12:AB",
                                                  method: "POST", path: "/sendMessage", body: "{\"text\":\"hi\"}")
        check("API: ключ внутри адреса (Telegram-бот), тело — JSON",
              byPath?.url?.absoluteString == "https://api.telegram.org/bot12:AB/sendMessage"
                && byPath?.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let byHeader = try? ApiKeyStore.makeRequest(apiSample(.header, "https://x.io", field: "X-Token"), key: "K4",
                                                    method: "GET", path: "")
        check("API: свой заголовок", byHeader?.value(forHTTPHeaderField: "X-Token") == "K4")
        check("API: ключ не уходит на чужой сайт",
              (try? ApiKeyStore.makeRequest(apiSample(.bearer, "https://api.example.com"), key: "K", method: "GET",
                                            path: "https://evil.example/steal")) == nil
                && (try? ApiKeyStore.makeRequest(apiSample(.bearer, "https://api.example.com"), key: "K", method: "GET",
                                                 path: "//evil.example/steal")) == nil)

        // Сценарии: запуск голосом по названию.
        let scenarioSample = [Scenario(id: "a", name: "Рабочее место", steps: [
                          .init(kind: .app, title: "Safari", target: "/Applications/Safari.app"),
                          .init(kind: .site, title: "youtube.com", target: "youtube.com")], voice: true),
                      Scenario(id: "b", name: "Стрим", steps: [], voice: false)]
        check("сценарии: «Нора, запусти рабочее место» находит сценарий",
              ScenarioStore.match("Запусти рабочее место!", in: scenarioSample)?.id == "a")
        check("сценарии: без голоса по фразе не запускается", ScenarioStore.match("стрим", in: scenarioSample) == nil)
        check("сценарии: шаги стрелками", scenarioSample[0].summary == "Safari → youtube.com" && scenarioSample[1].summary == "Пустой сценарий")

        check("обновление: 0.1.5 не новее 0.1.5", !Updater.isNewer("0.1.5", than: "0.1.5"))
        if let valid = Updater.shared.verifyPublished() {
            check("обновление: подпись образа в iCloud сходится", valid)
        }

        // Связь с сервером Норы по MQTT
        check("связь: тема команд задана", !monitor.mqttTopicCommand.isEmpty)
        check("связь: тема ответов задана", !monitor.mqttTopicResponse.isEmpty)
        check("связь: порт брокера разумный", monitor.mqttPort > 0 && monitor.mqttPort <= 65535)
        check("связь: пустую команду не отправляет", monitor.mqttSend("   ") == "Пустая команда")
        let refused = monitor.mqttSend("проверка без подключения")
        check("связь: без подключения честно отказывает",
              refused.contains("выключена") || refused.contains("Нет связи"))

        // Что Нора поняла про внешний плеер — печатаем как есть, это не проверка.
        let before = monitor.nowPlayingNote
        monitor.refreshNowPlaying()
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        print("плеер: источник=\(monitor.externalSource ?? "нет"), "
              + "трек=«\(monitor.trackTitle)», исполнитель=«\(monitor.trackArtist)»")
        print("плеер: пояснение до опроса=«\(before)», после=«\(monitor.nowPlayingNote)»")

        // Разбор ответа плеера (без запуска самого плеера)
        let feedTrack = Monitor.parseNowPlaying("Песня\nИсполнитель\n214.5\n42.1", durationFactor: 1)
        check("плеер: разобраны название и исполнитель",
              feedTrack?.title == "Песня" && feedTrack?.artist == "Исполнитель")
        check("плеер: длительность и позиция верные",
              feedTrack?.duration == 214.5 && feedTrack?.position == 42.1)
        let spotifyTrack = Monitor.parseNowPlaying("Трек\nАртист\n214500\n42.1", durationFactor: 0.001)
        check("плеер: Spotify считает длительность в миллисекундах",
              spotifyTrack.map { abs($0.duration - 214.5) < 0.01 } == true)
        check("плеер: пустой ответ не ломает", Monitor.parseNowPlaying("", durationFactor: 1) == nil)
        check("плеер: ответ без названия пропускается",
              Monitor.parseNowPlaying("\nАртист\n100\n1", durationFactor: 1) == nil)
        check("плеер: обрезанный ответ пропускается",
              Monitor.parseNowPlaying("Только название", durationFactor: 1) == nil)

        // Новости: сводка со страницы и распознавание ленты.
        let sampleHTML = """
        <html><head><title>Заголовок издания</title><style>.a{color:red}</style></head>
        <body><script>var x = 1;</script>
        <p>Первый абзац новости достаточно длинный, чтобы попасть в сводку текста.</p>
        <p>Второй абзац тоже длинный и содержит продолжение истории об этом событии.</p>
        </body></html>
        """
        let digest = NewsDigestLoader.extract(html: sampleHTML, fallbackTitle: "сайт")
        check("новости: заголовок со страницы", digest.title == "Заголовок издания")
        check("новости: сводка берёт абзацы", digest.summary.contains("Первый абзац"))
        check("новости: сводка разбита на пункты", digest.items.count >= 2)
        let feedHTML = """
        <html><head><title>Лента</title></head><body>
        <li><a href="1">Атака на Омск продолжается: удар по складу Ozon</a></li>
        <li><a href="2">Режим прекращения огня распространится на территории</a></li>
        <li><a href="3">Северный промышленный узел Омска атакован</a></li>
        </body></html>
        """
        let feedDigest = NewsDigestLoader.extract(html: feedHTML, fallbackTitle: "лента")
        check("новости: лента собирается пунктами из li",
              feedDigest.items.contains { $0.contains("складу Ozon") })
        check("новости: скрипты в сводку не попадают", !digest.summary.contains("var x"))
        check("новости: лента распознаётся",
              NewsDigestLoader.looksLikeFeed("<rss><channel><item>1</item></channel></rss>"))
        check("новости: страница лентой не считается",
              !NewsDigestLoader.looksLikeFeed("<html><body><p>текст</p></body></html>"))

        // Повтор трека: режимы идут по кругу и запоминаются.
        let savedRepeat = monitor.repeatMode
        monitor.repeatMode = .off
        _ = monitor.cycleRepeat()
        check("повтор: после выкл включается один трек", monitor.repeatMode == .one)
        _ = monitor.cycleRepeat()
        check("повтор: затем повторяются все", monitor.repeatMode == .all)
        _ = monitor.cycleRepeat()
        check("повтор: и снова выключается", monitor.repeatMode == .off)
        monitor.repeatMode = savedRepeat

        // Календарь: событие попадает в свой день и убирается.
        let eventsBefore = monitor.events.count
        monitor.addEvent("проверка календаря", on: Date())
        check("календарь: событие добавилось",
              monitor.events.count == eventsBefore + 1
                  && monitor.events(on: Date()).contains { $0.title == "проверка календаря" })
        if let index = monitor.events.firstIndex(where: { $0.title == "проверка календаря" }) {
            monitor.removeEvent(at: index)
        }
        check("календарь: событие убралось", monitor.events.count == eventsBefore)

        // Ласка: уходит до нуля, и на нуле аватар прячется.
        check("ласка: без ласки падает до нуля",
              Monitor.decay(affection: 40, minutesSinceTouch: 180 + 60 * 60) == 0)
        check("ласка: первые три часа не меняется",
              Monitor.decay(affection: 40, minutesSinceTouch: 120) == 40)
        check("ласка: не уходит в минус",
              Monitor.decay(affection: 5, minutesSinceTouch: 180 + 60 * 40) == 0)

        // Микрофон: важно знать, какой вход выбран и есть ли встроенный.
        print("микрофон: вход по умолчанию = \(AudioInput.name(of: AudioInput.defaultDevice) ?? "нет")")
        check("микрофон: выбранный вход известен", !AudioInput.currentName.isEmpty)
        if Bundle.main.bundleIdentifier == "ru.nora.desktop.test-runner",
           AudioInput.defaultDevice == 0, AudioInput.builtInDevice == nil {
            print("SKIP hardware: Core Audio не видит входов. Встроенный микрофон требует проверки на Mac.")
            check("микрофон: без устройства отображается запасная подпись",
                  AudioInput.name(of: 0) == nil && AudioInput.currentName == "микрофон по умолчанию")
        } else {
            check("микрофон: встроенный найден", AudioInput.builtInDevice != nil)
        }

        // Будильник: время вводится как угодно — «7:30», «0730», «7.30», «7».
        check("будильник: ручной ввод времени понимается",
              AlarmScreen.parseTime("7:30")! == (7, 30) && AlarmScreen.parseTime("0730")! == (7, 30)
                  && AlarmScreen.parseTime("23.05")! == (23, 5) && AlarmScreen.parseTime("7")! == (7, 0)
                  && AlarmScreen.parseTime("25:00") == nil && AlarmScreen.parseTime("абв") == nil)
        // Ключ Resend узнаётся по виду и ведёт к шаблону для писем с кодами.
        check("почта: ключ Resend узнаётся",
              KeyPaste.candidates(for: "re_123abc").map(\.title) == ["Resend"]
                  && ApiKeyStore.templates.contains { $0.title == "Resend" })

        // Кнопки-значки: VoiceOver называет их по-русски, а не именем значка.
        check("кнопка-значок называется по-русски",
              makeCircleButton("trash", diameter: 26, target: NSObject(), action: #selector(NSObject.description))
                  .accessibilityLabel() == "Удалить"
                  && makeCircleButton("play.fill", diameter: 26, title: "Свой", target: NSObject(),
                                      action: #selector(NSObject.description)).accessibilityLabel() == "Свой")

        // Свой фон: текст по его яркости — на тёмно-красном светлый, на розовом и белом тёмный.
        check("тема: текст по яркости своего фона",
              Theme.luminance(NSColor(srgbRed: 0.345, green: 0, blue: 0.012, alpha: 1)) < 0.179
                  && Theme.luminance(NSColor(srgbRed: 1, green: 0.45, blue: 0.53, alpha: 1)) > 0.179
                  && Theme.luminance(.white) > 0.179 && Theme.luminance(.black) < 0.179)

        // Иконки приложения: каждый рисунок в каждом цвете рисуется, знак читается на фоне.
        let iconTotal = AppIcons.designs.count * AppIcons.palettes.count
        var iconsDrawn = 0
        for design in AppIcons.designs {
            for palette in AppIcons.palettes {
                let rep = AppIcons.bitmap(design: design.key, palette: palette, pixels: 64)
                let corner = rep.colorAt(x: 1, y: 1)?.alphaComponent ?? 1
                let middle = rep.colorAt(x: 32, y: 32)?.alphaComponent ?? 0
                if corner < 0.05 && middle > 0.95 { iconsDrawn += 1 }
            }
        }
        check("иконки: все \(iconTotal) рисуются", iconsDrawn == iconTotal)
        func luminance(_ color: NSColor) -> CGFloat {
            guard let c = color.usingColorSpace(.sRGB) else { return 0 }
            func channel(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * channel(c.redComponent) + 0.7152 * channel(c.greenComponent) + 0.0722 * channel(c.blueComponent)
        }
        check("иконки: знак контрастный во всех цветах", AppIcons.palettes.allSatisfy { palette in
            let a = luminance(palette.mark), b = luminance(palette.background)
            return (max(a, b) + 0.05) / (min(a, b) + 0.05) >= 2
        })
        check("иконки: чёрная и белая — с оранжевым",
              ["black", "white"].allSatisfy { key in
                  let accent = AppIcons.palette(key).accent.usingColorSpace(.sRGB)
                  return (accent?.redComponent ?? 0) > 0.95 && (accent?.blueComponent ?? 1) < 0.1
              })

        // Плавность: пружина без перелёта доходит до цели и на частых, и на редких кадрах.
        var spring = SmoothSpring(0, response: 0.4)
        spring.target = 1
        var springOvershoot = false
        for _ in 0..<240 {
            spring.step(1.0 / 120)
            if spring.value > 1.0001 { springOvershoot = true }
        }
        check("плавность: пружина доходит до цели без перелёта", abs(spring.value - 1) < 0.001 && !springOvershoot)
        var coarse = SmoothSpring(0, response: 0.4)
        coarse.target = 1
        for _ in 0..<40 { coarse.step(1.0 / 20) }
        check("плавность: пружина устойчива на редких кадрах", abs(coarse.value - 1) < 0.001)

        // Прогулка: разгон и торможение плавные, встаёт точно в цель и не проскакивает её.
        let walker = PetRoamer()
        let goal = CGPoint(x: 600, y: 200)
        walker.begin(from: .zero, to: goal, plan: .stroll, speed: 110)
        var walkFrames = 0, walkAccel: CGFloat = 0, walkStep: CGFloat = 0, walkPassed = false
        var walkVelocity = CGVector.zero, walkLast = CGPoint.zero
        while walker.isMoving && walkFrames < 120 * 30 {
            _ = walker.step(1.0 / 120)
            walkFrames += 1
            if walker.isMoving {
                let v = walker.velocity
                walkAccel = max(walkAccel, hypot(v.dx - walkVelocity.dx, v.dy - walkVelocity.dy) * 120)
                walkVelocity = v
            }
            walkStep = max(walkStep, hypot(walker.position.x - walkLast.x, walker.position.y - walkLast.y))
            walkLast = walker.position
            let beyond = ((walker.position.x - goal.x) * goal.x + (walker.position.y - goal.y) * goal.y) / hypot(goal.x, goal.y)
            if beyond > 1 { walkPassed = true }
        }
        print("прогулка: \(walkFrames) кадров, ускорение до \(Int(walkAccel)), шаг за кадр до \(String(format: "%.2f", walkStep))")
        check("прогулка: доходит точно до цели", !walker.isMoving && walker.position == goal && walkFrames < 120 * 20)
        check("прогулка: без рывков — ускорение в пределах", walkAccel <= walker.acceleration + 1)
        check("прогулка: не проскакивает цель", !walkPassed)
        check("прогулка: за кадр — не больше пары точек", walkStep < 2)
        let screenArea = CGRect(x: 0, y: 40, width: 1440, height: 820), petSize = CGSize(width: 300, height: 540)
        var walkInside = true
        for plan in [PetRoamer.Plan.stroll, .explore, .edge, .visit] {
            for _ in 0..<50 {
                let p = PetRoamer.destination(plan: plan, visible: screenArea, size: petSize,
                                              current: CGPoint(x: 600, y: 40), mouse: CGPoint(x: 700, y: 500))
                if p.x < screenArea.minX || p.x + petSize.width > screenArea.maxX
                    || p.y < screenArea.minY || p.y + petSize.height > screenArea.maxY { walkInside = false }
            }
        }
        check("прогулка: всегда целиком на экране", walkInside)
        // Середину экрана Нора не занимает: цель всегда у края (бок или низ).
        var walkEdges = true
        for plan in [PetRoamer.Plan.stroll, .explore, .edge, .visit] {
            for _ in 0..<50 {
                let p = PetRoamer.destination(plan: plan, visible: screenArea, size: petSize,
                                              current: CGPoint(x: 600, y: 40), mouse: CGPoint(x: 700, y: 500))
                let center = p.x + petSize.width / 2
                if center - screenArea.minX > screenArea.width * 0.22 + 1, screenArea.maxX - center > screenArea.width * 0.22 + 1,
                   p.y - screenArea.minY > screenArea.height * 0.2 + 1 { walkEdges = false }
            }
        }
        check("прогулка: не ходит посреди экрана", walkEdges
              && PetRoamer.edge(CGPoint(x: 570, y: 300), visible: screenArea, size: petSize) != CGPoint(x: 570, y: 300))

        // Виджеты: размер за правый нижний угол — одним движением.
        check("виджет: тянем вправо — ширина 2",
              WidgetsScreen.proposedSize(cols: 1, rows: 1, dx: 60, dy: 0).cols == 2)
        check("виджет: тянем вниз — высота 2",
              WidgetsScreen.proposedSize(cols: 1, rows: 1, dx: 0, dy: -60).rows == 2)
        check("виджет: тянем влево и вверх — обратно 1×1",
              WidgetsScreen.proposedSize(cols: 2, rows: 2, dx: -60, dy: 60)
                  == (cols: 1, rows: 1))
        check("виджет: мелкое дрожание размер не меняет",
              WidgetsScreen.proposedSize(cols: 1, rows: 1, dx: 12, dy: -9)
                  == (cols: 1, rows: 1))

        // Голосовые команды: только разбор фразы, ничего не открываем.
        let phrases: [(String, VoiceIntent?)] = [
            ("Нора, открой браузер", .openBrowser),
            ("открой, пожалуйста, ютуб", .openURL("https://www.youtube.com")),
            ("Зайди на habr.com", .openURL("https://habr.com")),
            ("открой сайт ютуб точка ком", .openURL("https://www.youtube.com")),
            ("зайди на github точка ком", .openURL("https://github.com")),
            ("открой example точка ком", .openURL("https://example.com")),
            ("найди в интернете рецепт блинов", .webSearch("рецепт блинов")),
            ("загугли курс доллара", .webSearch("курс доллара")),
            ("найди на ютубе лофи", .youtubeSearch("лофи")),
            ("найди в Finder отчёт", .finderSearch("отчет")),
            ("найди отчет в файндере", .finderSearch("отчет")),
            ("найди файл презентация", .finderSearch("презентация")),
            ("открой загрузки", .openFolder("~/Downloads")),
            ("открой папку документы", .openFolder("~/Documents")),
            ("открой телеграм", .openApp("телеграм")),
            ("запусти калькулятор", .openApp("калькулятор")),
            ("включи телеграм", .openApp("телеграм")),
            ("закрой калькулятор", .quitApp("калькулятор")),
            ("пауза", .musicPause),
            ("громкость 30", .setVolume(30)),
            ("сделай скриншот", .screenshot),
            ("напомни открыть браузер", nil),
            ("запиши купить хлеб", nil),
            ("включи таймер на 5 минут", nil),
        ]
        for (phrase, expected) in phrases {
            let got = VoiceCommands.parse(phrase)
            check("голос: «\(phrase)»" + (got == expected ? "" : " → \(String(describing: got))"),
                  got == expected)
        }
        check("голос: калькулятор находится на этом Mac",
              Monitor.findApplication("калькулятор") != nil)
        check("голос: «телеграмму» тоже узнаётся как Telegram",
              VoiceCommands.appAliases["телеграм"] == "Telegram")

        // Живой человек из папки с видео: речь, качество кусочков, видеофайлы.
        do {
            // Тишина 1 с, «речь» 1 с (тон 220 Гц), тишина 1 с — речь найдена посередине.
            var audio = [Float](repeating: 0.001, count: 48000)
            for index in 16000..<32000 { audio[index] = 0.3 * sin(Float(index) * 2 * .pi * 220 / 16000) }
            let mask = PersonVideoProcessor.speechMask(audio)
            let speech = mask.indices.filter { mask[$0] }
            check("человек: речь найдена там, где говорят",
                  !speech.isEmpty && speech.first! >= 45 && speech.first! <= 55 && speech.last! <= 115)
            check("человек: в тишине речи нет", PersonVideoProcessor.speechMask([Float](repeating: 0.001, count: 32000))
                .allSatisfy { !$0 })
            let steady = (0..<16).map { PersonVideoProcessor.Look(time: Double($0) / 4, face: CGRect(x: 0.4, y: 0.5, width: 0.2, height: 0.2)) }
            let shaky = (0..<16).map { PersonVideoProcessor.Look(time: Double($0) / 4,
                                                                  face: $0 % 2 == 0 ? CGRect(x: 0.1, y: 0.2, width: 0.2, height: 0.2) : nil) }
            check("человек: неподвижный кусочек лучше дрожащего",
                  PersonVideoProcessor.quality(steady) > PersonVideoProcessor.quality(shaky) + 0.3)
            check("человек: .MOV с iPhone — видео", VideoAvatarProgress.isVideo(URL(fileURLWithPath: "/tmp/IMG_3451.MOV")))
            check("человек: фото — не видео", !VideoAvatarProgress.isVideo(URL(fileURLWithPath: "/tmp/photo.jpg")))
            let pose = PersonClip(id: "t", video: "a.jpg", kind: .photo, frameCount: 1, fps: 1, quality: 0.8,
                                  leftEye: CGPoint(x: 0.4, y: 0.2), rightEye: CGPoint(x: 0.6, y: 0.2),
                                  mouth: CGPoint(x: 0.5, y: 0.3), eyeSize: CGSize(width: 0.05, height: 0.03), mouthSize: 0.08)
            check("человек: поза с фото моргает и говорит губами", pose.face.eyes.count == 2 && pose.face.mouthWidth > 0)
            check("человек: .HEIC — фото", PersonVideoProcessor.isPhoto(URL(fileURLWithPath: "/tmp/IMG_1.HEIC")))
            check("человек: голос из видео есть в списке голосов",
                  monitor.voiceOptions.contains { $0.id == PersonVoice.choice })
        }

        // Музыка: только на примерных плейлистах (NORA_MUSIC_DEMO=1) — они
        // живут в памяти, и настоящие плейлисты проверка не трогает.
        if ProcessInfo.processInfo.environment["NORA_MUSIC_DEMO"] != nil {
            monitor.loadPlaylists()
            let likes = Monitor.likesPlaylistName
            let likesCount = { monitor.playlists.first { $0.name == likes }?.tracks.count ?? -1 }
            let before = likesCount()
            guard let run = monitor.playlists.firstIndex(where: { $0.name == "Тренировка" }) else {
                check("музыка: примерный плейлист найден", false)
                print(failures == 0 ? "ИТОГ: все проверки пройдены" : "ИТОГ: провалов \(failures)")
                return
            }
            let path = monitor.playlists[run].tracks[0].path
            monitor.setTrackLiked(path: path, true)
            check("музыка: сердечко добавляет трек в «\(likes)»", likesCount() == before + 1)
            check("музыка: сердечко видно и в исходном плейлисте",
                  monitor.playlists[run].tracks[0].liked && monitor.isTrackLiked(path: path))
            monitor.setTrackLiked(path: path, false)
            check("музыка: снятое сердечко убирает трек из «\(likes)»", likesCount() == before)
            check("музыка: и в исходном плейлисте тоже", !monitor.isTrackLiked(path: path))
        }

        // Без видимого окна системные метрики редеют, а таймер продолжает отсчёт.
        MainActor.assumeIsolated { monitor.start() }
        monitor.addTimer(title: "проверка фонового таймера", seconds: 10)
        let initialSamples = monitor.sampleCount
        RunLoop.current.run(until: Date().addingTimeInterval(2.3))
        if let index = monitor.timers.firstIndex(where: { $0.title == "проверка фонового таймера" }) {
            check("таймер: отсчёт без видимого окна", monitor.timers[index].remaining <= 8)
            monitor.removeTimer(index)
        } else {
            check("таймер: отсчёт без видимого окна", false)
        }
        check("мониторинг: фоновый отсчёт без лишних замеров", monitor.sampleCount == initialSamples)
        print(failures == 0 ? "ИТОГ: все проверки пройдены" : "ИТОГ: провалов \(failures)")
    }

    @objc private func checkForUpdates() {
        Updater.shared.checkNow()
    }

    @discardableResult
    private func addShortcut(to menu: NSMenu, title: String, key: String, modifiers: NSEvent.ModifierFlags = .command,
                             action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key.lowercased())
        item.keyEquivalentModifierMask = key == key.lowercased() ? modifiers : modifiers.union(.shift)
        item.target = self
        menu.addItem(item)
        return item
    }

    static func directShortcutCheck() -> Bool {
        let delegate = AppDelegate()
        delegate.buildMenu()
        let entries = ShortcutCatalog.entries(from: NSApp.mainMenu)
        let directScreens = WorkspaceNavigation.allScreenIDs.subtracting([WorkspaceNavigation.settings])
        // Цепочка разбита на шаги с явными типами: на CI-раннере компилятор
        // не успевал проверить тип свёрнутого выражения за отведённое время.
        let topItems: [NSMenuItem] = NSApp.mainMenu?.items ?? []
        let sectionItems: [NSMenuItem] = topItems.flatMap { $0.submenu?.items ?? [] }
        let allItems: [NSMenuItem] = sectionItems.flatMap { $0.submenu?.items ?? [] }
        let routes: [NSMenuItem] = allItems.filter { $0.action == #selector(showSectionByIDFromMenu(_:)) }
        let routeTags = Set(routes.map(\.tag))
        let keyCount = Set(entries.map(\.keys)).count

        // Каждая причина называется отдельно: без этого на выходе был только «статус 1».
        if routeTags != directScreens {
            print("FAIL шаг: разделы меню не совпадают с экранами missing=\(directScreens.subtracting(routeTags).sorted()) extra=\(routeTags.subtracting(directScreens).sorted())")
        }
        if routes.count != directScreens.count {
            print("FAIL шаг: маршрутов \(routes.count), экранов \(directScreens.count) — есть дубли")
        }
        if keyCount != entries.count {
            let duplicates = Dictionary(grouping: entries, by: \.keys).filter { $0.value.count > 1 }
            print("FAIL шаг: сочетания расходятся уникальных \(keyCount) из \(entries.count) дубли=\(duplicates.keys.sorted())")
        }
        if !routes.contains(where: { $0.tag == 10 && ShortcutCatalog.keyText($0) == "⌥⌘I" }) {
            print("FAIL шаг: у «Устройства» нет ⌥⌘I")
        }
        if entries.contains(where: { $0.title == "Новый чат" && $0.keys.hasSuffix("⌘N") && $0.keys.contains("⌥") }) {
            print("FAIL шаг: «Новый чат» сидит на ⌥⌘N — это место «Мониторинга ИИ»")
        }
        if !entries.contains(where: { $0.title == "Создать" && $0.keys == "⌃⌘N" })
            || !entries.contains(where: { $0.title == "Новый чат" && $0.keys == "⌘N" }) {
            print("FAIL шаг: контекстное создание или отдельный новый чат не привязаны к меню")
        }
        if !entries.contains(where: { $0.title == "Новая заметка" && $0.keys == "⇧⌘N" }) {
            let menus = NSApp.mainMenu?.items.compactMap { item -> String? in
                guard let sub = item.submenu else { return nil }
                let items = sub.items.map { $0.title + "|" + $0.keyEquivalent + "|" + ShortcutCatalog.keyText($0) }
                return sub.title + ": " + items.joined(separator: ", ")
            } ?? []
            print("FAIL шаг: у «Новой заметки» нет ⇧⌘N; \(menus.joined(separator: " // "))")
        }
        if !entries.contains(where: { $0.title == "Журнал действий" && $0.keys == "⌥⌘J" }) {
            print("FAIL шаг: у «Журнала действий» нет ⌥⌘J")
        }
        guard routeTags == directScreens, routes.count == directScreens.count,
              keyCount == entries.count,
              routes.contains(where: { $0.tag == 10 && ShortcutCatalog.keyText($0) == "⌥⌘I" }),
              entries.contains(where: { $0.title == "Создать" && $0.keys == "⌃⌘N" }),
              entries.contains(where: { $0.title == "Новый чат" && $0.keys == "⌘N" }),
              entries.contains(where: { $0.title == "Журнал действий" && $0.keys == "⌥⌘J" }),
              entries.contains(where: { $0.title == "Новая заметка" && $0.keys == "⇧⌘N" }),
              !entries.contains(where: { $0.title == "Новый чат" && $0.keys.contains("⌥") && $0.keys.hasSuffix("⌘N") }) else {
            return false
        }
        guard ShortcutCatalog.matching("Устройство", in: entries).contains(where: { $0.keys == "⌥⌘I" }) else {
            return false
        }

        let tools = NoraWindowController.screenMakers[WorkspaceNavigation.quickTools]()
        let toolsViews = allViews(in: tools)
        let menu = NSMenu()
        MenuBarItem.shared.menuNeedsUpdate(menu)
        guard tools is ToolsScreen,
              let tabs = toolsViews.compactMap({ $0 as? NSSegmentedControl }).first(where: {
                  $0.accessibilityLabel() == "Раздел инструментов"
              }),
              let pages = toolsViews.compactMap({ $0 as? NSTabView }).first,
              let action = tabs.action,
              let toolsEntry = menu.item(withTitle: "Инструменты Норы…"),
              toolsEntry.target != nil, toolsEntry.action != nil else {
            print("FAIL: tools tab or macOS menu entry is missing")
            return false
        }
        let labels = ["Приложения", "Буфер", "Система"]
        guard tabs.segmentCount == labels.count else { return false }
        for (index, label) in labels.enumerated() {
            tabs.selectedSegment = index
            guard NSApp.sendAction(action, to: tabs.target, from: tabs),
                  pages.selectedTabViewItem?.label == label else { return false }
        }
        print("PASS: tools sidebar destination, three working tabs and macOS menu item")
        return true
    }

    @objc private func openToolsFromMenu() { ToolsPanel.show() }

    @objc private func openPetChatFromMenu(_ sender: Any?) {
        PetWindowController.live?.openChat()
    }

    private func buildMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        appItem.submenu = NSMenu(title: "Нора")
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        let aboutItem = NSMenuItem(title: "О Nora Desktop",
                                   action: #selector(showAbout), keyEquivalent: "")
        aboutItem.target = self
        appMenu.addItem(aboutItem)
        let updatesItem = NSMenuItem(title: "Проверить обновления…",
                                     action: #selector(checkForUpdates), keyEquivalent: "u")
        updatesItem.target = self
        appMenu.addItem(updatesItem)
        appMenu.addItem(NSMenuItem.separator())
        // Настройки — там, где их ищут во всех программах Mac: меню программы и ⌘,
        let settingsItem = NSMenuItem(title: "Настройки…", action: #selector(openSettingsFromMenu(_:)), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        let studioItem = NSMenuItem(title: "Студия изображений и видео…", action: #selector(openStudio(_:)), keyEquivalent: "")
        studioItem.target = self
        appMenu.addItem(studioItem)
        let avatarCodeItem = NSMenuItem(title: "Аватар из кода…", action: #selector(openAvatarCode(_:)), keyEquivalent: "")
        avatarCodeItem.target = self
        appMenu.addItem(avatarCodeItem)
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Скрыть Nora", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Завершить Nora", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        // Меню «Правка»: стандартные команды текста — без них ⌘C / ⌘V / ⌘X / ⌘A
        // не работали ни в полях Норы, ни в окнах с вводом ключей. ⌘Z в поле отменяет
        // ввод, а вне поля — последнее удаление в Норе.
        let editItem = NSMenuItem()
        editItem.submenu = NSMenu(title: "Правка")
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "Правка")
        let undoItem = NSMenuItem(title: "Отменить", action: #selector(undoLast(_:)), keyEquivalent: "z")
        undoItem.target = self
        editMenu.addItem(undoItem)
        let redoItem = NSMenuItem(title: "Повторить", action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Вырезать", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Копировать", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Вставить", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        let plainPaste = NSMenuItem(title: "Вставить без форматирования",
                                    action: #selector(NSTextView.pasteAsPlainText(_:)), keyEquivalent: "v")
        plainPaste.keyEquivalentModifierMask = [.command, .option, .shift]
        editMenu.addItem(plainPaste)
        editMenu.addItem(withTitle: "Удалить", action: #selector(NSText.delete(_:)), keyEquivalent: "")
        editMenu.addItem(withTitle: "Выбрать все", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())
        let findItem = NSMenuItem(title: "Найти в Норе", action: #selector(focusSearch(_:)), keyEquivalent: "f")
        findItem.target = self
        editMenu.addItem(findItem)
        editItem.submenu = editMenu

        // Меню короткое: список разделов живёт в сайдбаре, а не в строке меню.
        let viewItem = NSMenuItem()
        viewItem.submenu = NSMenu(title: "Вид")
        mainMenu.addItem(viewItem)
        let viewMenu = NSMenu(title: "Вид")
        let back = NSMenuItem(title: "Назад", action: #selector(goBackFromMenu(_:)),
                              keyEquivalent: String(UnicodeScalar(NSLeftArrowFunctionKey)!))
        back.keyEquivalentModifierMask = [.command, .option]
        back.target = self
        viewMenu.addItem(back)
        let next = NSMenuItem(title: "Следующий раздел",
                              action: #selector(showNextSection(_:)), keyEquivalent: "]")
        next.target = self
        let previous = NSMenuItem(title: "Предыдущий раздел",
                                  action: #selector(showPreviousSection(_:)), keyEquivalent: "[")
        previous.target = self
        viewMenu.addItem(next)
        viewMenu.addItem(previous)
        viewMenu.addItem(NSMenuItem.separator())
        // Как в системных приложениях: панель сворачивается и из меню.
        let sidebarItem = NSMenuItem(title: "Показать/скрыть панель",
                                     action: #selector(toggleSidebarFromMenu(_:)),
                                     keyEquivalent: "s")
        sidebarItem.keyEquivalentModifierMask = [.command, .option]
        sidebarItem.target = self
        viewMenu.addItem(sidebarItem)
        if InterfaceLayout.active == .pistachio {
            let choice = viewMenu.addItem(withTitle: "Вид обзора", action: nil, keyEquivalent: "")
            let styles = NSMenu(title: choice.title)
            for (index, option) in PistachioStyle.allCases.enumerated() {
                let item = styles.addItem(withTitle: option.name, action: #selector(changeOverview(_:)), keyEquivalent: "")
                item.target = self
                item.tag = index
            }
            choice.submenu = styles
        } else if !Monitor.isDemo {
            let item = viewMenu.addItem(withTitle: "Включить «Фисташку»…", action: #selector(tryPistachio(_:)), keyEquivalent: "")
            item.target = self
        }
        viewMenu.addItem(NSMenuItem.separator())
        if InterfaceLayout.active.usesWorkspace {
            let favorite = NSMenuItem(title: "Добавить в избранное", action: #selector(toggleCurrentFavoriteFromMenu(_:)),
                                      keyEquivalent: "")
            favorite.target = self
            viewMenu.addItem(favorite)
        }
        for position in 0..<9 {
            let item = NSMenuItem(title: "Раздел \(position + 1)", action: #selector(showSectionFromMenu(_:)),
                                  keyEquivalent: "\(position + 1)")
            item.tag = position
            item.target = self
            viewMenu.addItem(item)
        }
        viewMenu.addItem(NSMenuItem.separator())
        let fullScreen = NSMenuItem(title: "Во весь экран", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.command, .control]
        viewMenu.addItem(fullScreen)
        viewItem.submenu = viewMenu
        viewMenu.addItem(.separator())
        addShortcut(to: viewMenu, title: "Открыть палитру", key: "k", action: #selector(focusSearch(_:)))
        addShortcut(to: viewMenu, title: "Панель инструментов", key: "", action: #selector(openToolsFromMenu))
        addShortcut(to: viewMenu, title: "Голосовой ввод", key: "M", modifiers: [.command, .option],
                    action: #selector(openVoiceFromMenu(_:)))

        let sectionsItem = NSMenuItem()
        let sectionsMenu = NSMenu(title: "Разделы")
        sectionsItem.submenu = sectionsMenu
        mainMenu.addItem(sectionsItem)
        for group in WorkspaceNavigation.allCases {
            let item = NSMenuItem(title: group.title, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: group.title)
            for section in group.sections {
                guard let key = WorkspaceNavigation.directShortcutKeys[section.screen] else { continue }
                let binding = addShortcut(to: submenu, title: section.title, key: key, modifiers: [.command, .option],
                                          action: #selector(showSectionByIDFromMenu(_:)))
                binding.tag = section.screen
            }
            item.submenu = submenu
            sectionsMenu.addItem(item)
        }
        sectionsMenu.addItem(.separator())
        addShortcut(to: sectionsMenu, title: "Создать", key: "n", modifiers: [.control, .command], action: #selector(createInCurrentSection(_:)))
        addShortcut(to: sectionsMenu, title: "Новый чат", key: "n",
                    action: #selector(newChatFromMenu(_:)))
        addShortcut(to: sectionsMenu, title: "Новая заметка", key: "N", action: #selector(newNoteFromMenu(_:)))
        addShortcut(to: sectionsMenu, title: "Заметка дня", key: "J", modifiers: [.command, .option],
                    action: #selector(dailyNoteFromMenu(_:)))
        addShortcut(to: sectionsMenu, title: "Журнал действий", key: "j", modifiers: [.command, .option],
                    action: #selector(openJournalFromMenu(_:)))

        let windowItem = NSMenuItem()
        windowItem.submenu = NSMenu(title: "Окно")
        mainMenu.addItem(windowItem)
        let windowMenu = NSMenu(title: "Окно")
        windowMenu.addItem(withTitle: "Свернуть", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Закрыть", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(.separator())
        addShortcut(to: windowMenu, title: "Мини-чат с Норой", key: "",
                    action: #selector(openPetChatFromMenu(_:)))
        windowItem.submenu = windowMenu
        NSApp.windowsMenu = windowMenu

        let helpItem = NSMenuItem()
        helpItem.submenu = NSMenu(title: "Справка")
        mainMenu.addItem(helpItem)
        let helpMenu = NSMenu(title: "Справка")
        let quickStart = NSMenuItem(title: "Быстрый старт", action: #selector(openQuickStartFromMenu(_:)), keyEquivalent: "")
        quickStart.target = self
        helpMenu.addItem(quickStart)
        let guide = NSMenuItem(title: "Как устроена Нора", action: #selector(openHelpFromMenu(_:)), keyEquivalent: "?")
        guide.target = self
        helpMenu.addItem(guide)
        let shortcuts = NSMenuItem(title: "Горячие клавиши", action: #selector(openShortcutsFromMenu(_:)), keyEquivalent: "/")
        shortcuts.target = self
        helpMenu.addItem(shortcuts)
        helpItem.submenu = helpMenu
        NSApp.helpMenu = helpMenu

        NSApp.mainMenu = mainMenu
    }
}

// MARK: - Точка входа

if CommandLine.arguments.count == 2, CommandLine.arguments[1] == "--claude-usage-statusline" {
    do {
        let limit = 256 * 1024
        if let input = try FileHandle.standardInput.read(upToCount: limit + 1), input.count <= limit {
            try AIUsageReader.recordClaudeStatusLine(input)
        }
        exit(0)
    } catch {
        fputs("Nora could not save Claude usage limits.\n", stderr)
        exit(1)
    }
}


// Run the same self-test and menu code in a dedicated, background-only test bundle.
// The regular app still uses AppKit's launch sequence and the physical device check.
if CommandLine.arguments.contains("--isolated-self-test") {
    let environment = ProcessInfo.processInfo.environment
    guard environment["NORA_SELF_TEST"] == "1", environment["NORA_DEMO"] == "1",
          environment["NORA_DATA_DIR"] != nil, environment["CFFIXED_USER_HOME"] != nil,
          Bundle.main.bundleIdentifier == "ru.nora.desktop.test-runner",
          Bundle.main.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "BNDL" else { exit(2) }
    _ = NSApplication.shared
    MainActor.assumeIsolated {
        let delegate = AppDelegate()
        NSApp.delegate = delegate
        Theme.applyAppearance()
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        withExtendedLifetime(delegate) { RunLoop.current.run(until: Date().addingTimeInterval(3)) }
    }
    exit(3)
}

if CommandLine.arguments.contains("--preview-pistachio-smoke") {
    guard ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil else { exit(2) }
    setenv("NORA_DEMO", "1", 1)
    _ = NSApplication.shared
    let passed = MainActor.assumeIsolated { DeveloperPreview.pistachioCheck() }
    exit(passed ? 0 : 1)
}

if CommandLine.arguments.contains("--preview-scenario-smoke") {
    _ = NSApplication.shared
    setenv("NORA_DEMO", "1", 1)
    let passed = MainActor.assumeIsolated { ScenarioStore.previewCheck() && Localizer.previewCheck() && DeveloperPreview.avatarNightGazeCheck() }
    if passed { print("PASS: scenario actions and restoring original language labels after a custom translation") }
    exit(passed ? 0 : 1)
}

if CommandLine.arguments.contains("--preview-lyrics-smoke") {
    _ = NSApplication.shared
    setenv("NORA_DEMO", "1", 1)
    let passed = MainActor.assumeIsolated { Lyrics.layoutCheck() && PlayerScreen.playbackLayoutCheck() && CapturePanel.layoutCheck() && ReadingImport.fixtureCheck()
        && PhoneCard.image(String(repeating: "я", count: 601)) == nil
        && PhoneCard.image("Молоко и хлеб")?.representations.count == 1 }
    if passed { print("PASS: lyrics mode and close controls fit, current timestamp renders in the overlay") }
    exit(passed ? 0 : 1)
}

if CommandLine.arguments.contains("--preview-icon-audit-smoke") {
    _ = NSApplication.shared
    let passed = MainActor.assumeIsolated { DeveloperPreview.iconAuditTest() }
    if passed { print("PASS: navigation and picker symbols, replacement for a missing icon and saturated palette contrast") }
    exit(passed ? 0 : 1)
}

if CommandLine.arguments.contains("--preview-direct-shortcut-smoke") {
    _ = NSApplication.shared
    setenv("NORA_DEMO", "1", 1)
    let passed = MainActor.assumeIsolated { AppDelegate.directShortcutCheck() }
    if passed { print("PASS: all direct section bindings, quick actions, searchable names and no collisions") }
    exit(passed ? 0 : 1)
}

if CommandLine.arguments.contains("--preview-action-journal-smoke") {
    _ = NSApplication.shared
    setenv("NORA_DEMO", "1", 1)
    let passed = MainActor.assumeIsolated { Monitor.shared.actionJournalCheck() }
    if passed { print("PASS: legacy journal, replay routing, pin persistence, search, history cap and incognito") }
    exit(passed ? 0 : 1)
}

if CommandLine.arguments.contains("--preview-launch-shortcut-smoke") {
    _ = NSApplication.shared
    setenv("NORA_DEMO", "1", 1)
    let passed = MainActor.assumeIsolated { CommandsScreen.shortcutCheck() }
    if passed { print("PASS: shortcut section and voice aliases") }
    exit(passed ? 0 : 1)
}

if CommandLine.arguments.contains("--preview-daily-note-smoke") {
    _ = NSApplication.shared
    setenv("NORA_DEMO", "1", 1)
    let passed = MainActor.assumeIsolated { NotesScreen.dailyNoteCheck() }
    if passed { print("PASS: the Notes button, voice and typed commands open one daily note") }
    exit(passed ? 0 : 1)
}

if CommandLine.arguments.contains("--preview-legacy-stop-smoke") {
    _ = NSApplication.shared
    setenv("NORA_DEMO", "1", 1)
    let passed = Monitor.shared.legacyStopCheck()
    if passed { print("PASS: legacy stop waits for the final words and ignores a cancelled timeout") }
    exit(passed ? 0 : 1)
}

if CommandLine.arguments.contains("--preview-dictation-smoke") {
    _ = NSApplication.shared
    setenv("NORA_DEMO", "1", 1)
    let passed = AssistantScreen.composerDictationCheck()
    if passed { print("PASS: transcript becomes an editable draft, re-record replaces speech, Escape and chat changes cancel") }
    exit(passed ? 0 : 1)
}

if CommandLine.arguments.contains("--preview-chat-draft-smoke") {
    _ = NSApplication.shared
    setenv("NORA_DEMO", "1", 1)
    let passed = AssistantScreen.draftIsolationCheck()
    if passed { print("PASS: AppKit composer isolates drafts, routes late attachments and restores after restart") }
    exit(passed ? 0 : 1)
}

if CommandLine.arguments.contains("--preview-reminder-smoke") {
    _ = NSApplication.shared
    setenv("NORA_DEMO", "1", 1)
    exit(Monitor.shared.reminderScheduleTest() && AssistantScreen.localCommandCheck() ? 0 : 1)
}

if CommandLine.arguments.contains("--preview-search-smoke") {
    setenv("NORA_DEMO", "1", 1)
    exit(MainActor.assumeIsolated { DeveloperPreview.contentSearchTest() } ? 0 : 1)
}

if CommandLine.arguments.contains("--preview-speech-smoke") {
    setenv("NORA_DEMO", "1", 1)
    exit(MainActor.assumeIsolated { DeveloperPreview.speechInterruptionTest() } ? 0 : 1)
}

if CommandLine.arguments.contains("--preview-glass-smoke") {
    exit(MainActor.assumeIsolated { DeveloperPreview.glassLayoutTest() && DeveloperPreview.instrumentAccessibilityTest() } ? 0 : 1)
}

if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--preview-smoke" {
    guard let bundle = Bundle(path: CommandLine.arguments[2]) else { exit(1) }
    exit(MainActor.assumeIsolated { DeveloperPreview.smokeTest(bundle: bundle, sectionIDs: WorkspaceNavigation.sections.map(\.screen)) } ? 0 : 1)
}

if DeveloperPreview.isEnabled {
    let container = "/Library/Containers/ru.nora.desktop.developer-preview/Data"
    guard NSHomeDirectory().hasSuffix(container) else {
        fputs("Developer Preview requires its App Sandbox container.\n", stderr)
        exit(1)
    }
    setenv("NORA_DEMO", "1", 1)
    setenv("NORA_DEVELOPER_PREVIEW", "1", 1)
}

/* Служебная проверка раскладки: работает без оконного сервера, поэтому
   применима и там, где приложение не может открыть окно. */
if ProcessInfo.processInfo.environment["NORA_LAYOUT_CHECK"] != nil {
    MainActor.assumeIsolated { LayoutCheck.run() }
    exit(0)
}

// Настройки возвращаем из копии до того, как Нора их прочитает. Служебные
// проверки работают на настоящих настройках и копию не трогают.

if !ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("NORA_") }) {
    SettingsSync.startAtLaunch()
}

/// Время старта процесса — для служебного замера скорости запуска.
let launchClock = CACurrentMediaTime()
let application = NSApplication.shared
// Точка входа уже выполняется в главном потоке — говорим об этом компилятору.
MainActor.assumeIsolated {
    let delegate = AppDelegate()
    application.delegate = delegate
    application.setActivationPolicy(.regular)
    Theme.applyAppearance()
    withExtendedLifetime(delegate) { application.run() }
}

extension NoraWindowController {
    /// Полный экран: строка заголовка прячется и выезжает только у верхнего края.
    /// Без этого macOS держала под ней пустую чёрную полосу через всё окно.
    func window(_ window: NSWindow, willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions = []) -> NSApplication.PresentationOptions {
        proposedOptions.union([.fullScreen, .autoHideMenuBar]).subtracting(.autoHideToolbar)
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        fullScreenTransition = true
        frameRestoreTask?.cancel()
        frameRestoreTask = nil
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        fullScreenTransition = false
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        fullScreenTransition = false
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        fullScreenTransition = true
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        fullScreenTransition = false
        enforceUniformWindowSize()
    }

    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        fullScreenTransition = false
    }
}

// Стрелки, Enter и Esc в строке поиска управляют списком результатов.
extension NoraWindowController: NSSearchFieldDelegate {
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard control === searchField, let panel = searchResults else { return false }
        switch selector {
        case #selector(NSResponder.insertTab(_:)):
            changeSearchScope(to: searchScope.advanced(by: 1))
            return true
        case #selector(NSResponder.insertBacktab(_:)):
            changeSearchScope(to: searchScope.advanced(by: -1))
            return true
        case #selector(NSResponder.moveDown(_:)): panel.move(1); return true
        case #selector(NSResponder.moveUp(_:)): panel.move(-1); return true
        case #selector(NSResponder.insertNewline(_:)): panel.pickSelected(); return true
        case #selector(NSResponder.cancelOperation(_:)):
            searchField?.stringValue = ""
            hideSearchResults()
            return true
        default: return false
        }
    }
}

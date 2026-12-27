import AppKit

// MARK: - Оформление

/// Настройки внешнего вида с предпросмотром окна или значка выбранного раздела.
final class AppearanceScreen: ScreenView {

    private static let zones: [(key: String, defaultsKey: String, title: String, note: String)] = [
        ("bg", "nora_zone_bg", "Фон", "Основная область окна"),
        ("sidebar", "nora_zone_sidebar", "Левая панель", "Меню разделов"),
        ("chat", "nora_zone_chat", "Сообщения Норы", "Всплывающие ответы внизу окна"),
    ]

    private enum Category: Int, CaseIterable {
        case interface, colors, icon, avatar

        var title: String {
            switch self {
            case .interface: return "Интерфейс"
            case .colors: return "Цвет и фон"
            case .icon: return "Иконка"
            case .avatar: return "Аватар"
            }
        }
    }

    private static let categoryKey = "nora_appearance_category"
    private let categoryPicker = NSSegmentedControl(labels: Category.allCases.map(\.title),
                                                     trackingMode: .selectOne, target: nil, action: nil)
    private let detail = NSStackView.vertical(spacing: 0, alignment: .leading)
    private var detailScroll: NSScrollView?
    private var pendingGlassRebuild = false
    private let layoutNote = makeFlowLabel("", font: DesignSystem.Text.caption.font, color: Theme.textDim)
    private var category: Category { Category(rawValue: categoryPicker.selectedSegment) ?? .interface }
    private let preview = AppearancePreview()
    private let windowPreviewContent = NSStackView.vertical(spacing: 10, alignment: .leading)
    private let iconPreviewContent = NSStackView.vertical(spacing: 10, alignment: .leading)
    private let zoneRows = NSStackView.vertical(spacing: 0, alignment: .leading)
    private var pickingDefaultsKey = ""
    private var pickingCustomBackground = false
    /// Иконка приложения: рисунки, цвета, крупный предпросмотр.
    private let iconDesigns = NSStackView.vertical(spacing: 8, alignment: .leading)
    private let iconPalettes = NSStackView.vertical(spacing: 8, alignment: .leading)
    private let iconPreview = NSImageView()
    private let iconCaption = makeLabel("", font: Theme.text(13, .medium), color: Instrument.ink)

    init(embedded: Bool = false) {
        super.init(title: "Оформление", subtitle: "Интерфейс, цвета, значок и аватар",
                   symbol: "paintpalette")
        if embedded { useEmbeddedLayout() } else { useInstrumentHeader() }
        let side = buildSide()
        let main = buildMain(embedded: embedded)
        if !embedded {
            main.heightAnchor.constraint(greaterThanOrEqualToConstant: 460).isActive = true
            fillsWindowHeight = true
        }
        addColumns(left: side, leftWidth: 260, right: main, rightFirstWhenNarrow: true)
        renderZones()
        renderIcons()
        NotificationCenter.default.addObserver(self, selector: #selector(appIconChanged),
                                               name: .noraAppIconChanged, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    // MARK: Сборка

    private func buildSide() -> NSView {
        let panel = Instrument.plateView()
        let column = NSStackView.vertical(spacing: 10, alignment: .leading)
        panel.addSubview(column)
        column.pin(to: panel, insets: NSEdgeInsets(top: 20, left: 16, bottom: 20, right: 16))

        let windowHead = Instrument.sectionHeader("Предпросмотр окна")
        windowPreviewContent.addArrangedSubview(windowHead)
        windowHead.widthAnchor.constraint(equalTo: windowPreviewContent.widthAnchor).isActive = true
        windowPreviewContent.addArrangedSubview(preview)
        preview.widthAnchor.constraint(equalTo: windowPreviewContent.widthAnchor).isActive = true
        let previewHeight = preview.heightAnchor.constraint(equalToConstant: 188)
        previewHeight.priority = .defaultLow
        previewHeight.isActive = true
        preview.heightAnchor.constraint(greaterThanOrEqualToConstant: 140).isActive = true

        let iconHead = Instrument.sectionHeader("Значок в Доке")
        iconPreviewContent.addArrangedSubview(iconHead)
        iconHead.widthAnchor.constraint(equalTo: iconPreviewContent.widthAnchor).isActive = true

        iconPreview.translatesAutoresizingMaskIntoConstraints = false
        iconPreview.imageScaling = .scaleProportionallyUpOrDown
        iconPreview.setAccessibilityLabel("Иконка приложения")
        NSLayoutConstraint.activate([
            iconPreview.widthAnchor.constraint(equalToConstant: 72),
            iconPreview.heightAnchor.constraint(equalToConstant: 72),
        ])
        let iconBox = NSStackView.horizontal(spacing: 12)
        iconBox.alignment = .centerY
        iconCaption.lineBreakMode = .byTruncatingTail
        iconCaption.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        iconBox.addArrangedSubview(iconPreview)
        iconBox.addArrangedSubview(iconCaption)
        iconPreviewContent.addArrangedSubview(iconBox)
        iconBox.widthAnchor.constraint(equalTo: iconPreviewContent.widthAnchor).isActive = true

        for content in [windowPreviewContent, iconPreviewContent] {
            column.addArrangedSubview(content)
            content.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }

        let flex = NSView()
        flex.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        column.addArrangedSubview(flex)
        return panel
    }

    private func buildMain(embedded: Bool) -> NSView {
        let panel = Instrument.plateView()
        let column = NSStackView.vertical(spacing: 16, alignment: .leading)
        panel.addSubview(column)
        column.pin(to: panel, insets: NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20))
        let savedCategory = UserDefaults.standard.integer(forKey: Self.categoryKey)
        categoryPicker.selectedSegment = min(Category.allCases.count - 1, max(0, savedCategory))
        categoryPicker.segmentDistribution = .fillEqually
        categoryPicker.target = self
        categoryPicker.action = #selector(categoryChanged)
        categoryPicker.translatesAutoresizingMaskIntoConstraints = false
        sizeWorkspaceControl(categoryPicker)
        categoryPicker.setAccessibilityLabel("Раздел оформления")
        column.addArrangedSubview(categoryPicker)
        categoryPicker.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        if embedded {
            column.addArrangedSubview(detail)
            detail.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
            column.addArrangedSubview(NSView())
        } else {
            let (scroll, _) = makePanelScroll(detail, insets: NSEdgeInsets(top: 8, left: 0, bottom: 16, right: 8))
            detailScroll = scroll
            column.addArrangedSubview(scroll)
            scroll.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 260).isActive = true
        }
        renderDetail()
        return panel
    }

    @objc private func categoryChanged() {
        UserDefaults.standard.set(category.rawValue, forKey: Self.categoryKey)
        renderDetail()
        detailScroll?.contentView.scroll(to: .zero)
        if let detailScroll { detailScroll.reflectScrolledClipView(detailScroll.contentView) }
    }

    @objc private func interfaceLayoutChanged(_ sender: NSSegmentedControl) {
        let choices = InterfaceLayout.allCases
        guard choices.indices.contains(sender.selectedSegment) else { return }
        choices[sender.selectedSegment].save()
        updateInterfaceLayoutNote()
    }

    @objc private func chooseOverviewStyle(_ sender: NSPopUpButton) {
        let options = PistachioStyle.allCases
        guard options.indices.contains(sender.indexOfSelectedItem) else { return }
        options[sender.indexOfSelectedItem].choose()
    }

    @objc private func restartForInterfaceLayout() {
        guard InterfaceLayout.preferred() != .active else { return }
        SettingsSync.relaunch()
    }

    private lazy var restartForLayout = makePillButton(
        "Перезапустить Нору", symbol: "arrow.clockwise", height: 44,
        target: self, action: #selector(restartForInterfaceLayout))

    private func updateInterfaceLayoutNote() {
        let waiting = InterfaceLayout.preferred() != .active
        restartForLayout.isHidden = !waiting
        layoutNote.isHidden = !waiting
        layoutNote.stringValue = waiting ? "Выбранный интерфейс откроется после перезапуска." : ""
    }

    private func renderDetail() {
        windowPreviewContent.isHidden = category == .icon
        iconPreviewContent.isHidden = category != .icon
        detail.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let content = detail
        func section(_ title: String, spacingBefore: CGFloat) {
            if let last = content.arrangedSubviews.last { content.setCustomSpacing(spacingBefore, after: last) }
            let header = makeLabel(title.prefix(1).uppercased() + title.dropFirst(), font: Theme.text(15, .semibold))
            content.addArrangedSubview(header)
            header.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
            content.setCustomSpacing(12, after: header)
        }
        switch category {
        case .interface:
        section("Вид интерфейса", spacingBefore: 0)
        let currentLayout = Localizer.shared.translate(InterfaceLayout.active.title)
        let active = makeFlowLabel("\(Localizer.shared.translate("Активный интерфейс")) · \(currentLayout)",
                                   font: DesignSystem.Text.caption.font, color: Theme.textDim)
        content.addArrangedSubview(active)
        active.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(8, after: active)

        let layout = NSSegmentedControl(labels: InterfaceLayout.allCases.map(\.title), trackingMode: .selectOne,
                                        target: self, action: #selector(interfaceLayoutChanged(_:)))
        layout.selectedSegment = InterfaceLayout.allCases.firstIndex(of: .preferred()) ?? 0
        sizeWorkspaceControl(layout)
        layout.setAccessibilityLabel("Вид интерфейса")
        content.addArrangedSubview(layout)
        content.setCustomSpacing(8, after: layout)
        content.addArrangedSubview(layoutNote)
        layoutNote.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.addArrangedSubview(restartForLayout)
        updateInterfaceLayoutNote()

        if InterfaceLayout.active == .pistachio {
            section("Вид обзора", spacingBefore: 20)
            let styles = NSPopUpButton()
            styles.addItems(withTitles: PistachioStyle.allCases.map(\.name))
            styles.selectItem(at: PistachioStyle.allCases.firstIndex(of: .preferred()) ?? 0)
            styles.target = self
            styles.action = #selector(chooseOverviewStyle(_:))
            styles.setAccessibilityLabel("Вид обзора")
            sizeWorkspaceControl(styles)
            content.addArrangedSubview(styles)
        }

        // Тема — три плитки с миниатюрами.
        section("тема", spacingBefore: 24)
        let themes = NSStackView.horizontal(spacing: 10)
        themes.distribution = .fillEqually
        for mode in Theme.Mode.allCases {
            let button = AppearanceChoiceButton(image: themeThumbnail(mode), title: mode.title, chosen: mode == Theme.mode) {
                DispatchQueue.main.async { Monitor.shared.themeMode = mode }
            }
            button.heightAnchor.constraint(equalToConstant: 88).isActive = true
            themes.addArrangedSubview(button)
        }
        content.addArrangedSubview(themes)
        themes.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        if let light = Theme.customBackgroundIsLight {
            content.setCustomSpacing(8, after: themes)
            let note = makeFlowLabel("Свой фон определяет цвет текста. Сейчас текст "
                                     + (light ? "тёмный на светлом фоне." : "светлый на тёмном фоне."),
                                     font: Theme.text(11.5), color: Instrument.inkFaint)
            content.addArrangedSubview(note)
            note.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        }

        section("Движение", spacingBefore: 24)
        let ambient = ToggleRow(title: "Переливание фона",
                                subtitle: "Мягкое свечение. Замирает, когда окно не видно или включено уменьшение движения.",
                                symbol: "sparkles", isOn: Theme.animatedBackground) { enabled in
            Theme.animatedBackground = enabled
        }
        content.addArrangedSubview(ambient)
        ambient.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(24, after: ambient)

        section("Прозрачность панелей", spacingBefore: 24)
        let glass = NSSlider(value: Glass.density, minValue: 0, maxValue: 1,
                             target: self, action: #selector(glassChanged(_:)))
        glass.isContinuous = true
        glass.setAccessibilityLabel("Плотность панелей")
        content.addArrangedSubview(glass)
        glass.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        let note = makeFlowLabel("Слева панели прозрачнее, справа — плотнее. Крайнее правое положение делает их матовыми.",
                                 font: Theme.text(11.5), color: Instrument.inkFaint)
        content.setCustomSpacing(8, after: glass)
        content.addArrangedSubview(note)
        note.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        case .colors:
        // Цвет виджетов — образцами; меняет карточки «Виджетов» и плашки уведомлений.
        section("цвет виджетов", spacingBefore: 30)
        let widgetGrid = NSStackView.vertical(spacing: 8, alignment: .leading)
        for start in stride(from: 0, to: Theme.widgetColors.count, by: 3) {
            let row = NSStackView.horizontal(spacing: 8)
            row.distribution = .fillEqually
            for color in Theme.widgetColors[start..<min(start + 3, Theme.widgetColors.count)] {
                let button = AppearanceChoiceButton(image: colorImage(Theme.isLight ? color.light : color.dark),
                    title: color.title, chosen: color.key == Theme.widgetColorKey) {
                    Theme.applyWidgetColor(color.key)
                }
                row.addArrangedSubview(button)
            }
            for _ in row.arrangedSubviews.count..<3 { row.addArrangedSubview(NSView()) }
            widgetGrid.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: widgetGrid.widthAnchor).isActive = true
        }
        content.addArrangedSubview(widgetGrid)
        widgetGrid.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true

        section("Фон окна", spacingBefore: 24)
        let backgrounds = NSStackView.vertical(spacing: 8, alignment: .leading)
        let styles = Theme.Background.allCases
        for start in stride(from: 0, to: styles.count, by: 3) {
            let row = NSStackView.horizontal(spacing: 8)
            row.distribution = .fillEqually
            for index in start..<min(start + 3, styles.count) {
                let style = styles[index]
                let color = style == .custom ? (Theme.customColor ?? Theme.accent) : Theme.previewColor(for: style)
                let button = AppearanceChoiceButton(image: colorImage(color), title: style.title,
                    chosen: style == Theme.background) { [weak self] in self?.pickBackground(index) }
                row.addArrangedSubview(button)
            }
            backgrounds.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: backgrounds.widthAnchor).isActive = true
        }
        content.addArrangedSubview(backgrounds)
        backgrounds.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true

        // Цвета по зонам.
        section("цвета по зонам", spacingBefore: 30)
        let zoneWell = Instrument.plateView(fill: Instrument.well)
        zoneRows.removeFromSuperview()
        zoneWell.addSubview(zoneRows)
        zoneRows.pin(to: zoneWell, insets: NSEdgeInsets(top: 2, left: 0, bottom: 2, right: 0))
        content.addArrangedSubview(zoneWell)
        zoneWell.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(8, after: zoneWell)
        let hint = makeLabel("Цветной квадрат открывает палитру, «сброс» возвращает цвет по умолчанию.",
                             font: Theme.text(11.5), color: Instrument.inkFaint)
        hint.lineBreakMode = .byWordWrapping
        hint.maximumNumberOfLines = 2
        content.addArrangedSubview(hint)
        hint.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        case .icon:
        // Иконка приложения: сверху рисунок, ниже — цвет.
        section("иконка приложения", spacingBefore: 30)
        content.addArrangedSubview(iconDesigns)
        iconDesigns.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(10, after: iconDesigns)
        content.addArrangedSubview(iconPalettes)
        iconPalettes.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true

        case .avatar:
        // Нора на экране: ходит сама и за окнами — или стоит, где поставили.
        section("нора на экране", spacingBefore: 30)
        let moving = ToggleRow(title: "Нора ходит по экрану",
                               subtitle: "Гуляет у краёв экрана и переходит к активному окну.",
                               symbol: "figure.walk", isOn: PetWindowController.moves) { on in
            PetWindowController.setMoving(on)
        }
        content.addArrangedSubview(moving)
        moving.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true

        content.setCustomSpacing(10, after: moving)
        let avatar = makePillButton("Открыть вкладку «Аватар»", symbol: "person.crop.circle",
                                     target: self, action: #selector(openAvatars))
        content.addArrangedSubview(avatar)
        }
    }

    @objc private func glassChanged(_ sender: NSSlider) {
        let wasOff = Glass.level == .off
        Glass.density = sender.doubleValue
        if wasOff != (Glass.level == .off) { pendingGlassRebuild = true }
        let released = NSApp.currentEvent?.type == .leftMouseUp || NSApp.currentEvent?.type == .keyDown
        if released && pendingGlassRebuild {
            pendingGlassRebuild = false
            DispatchQueue.main.async { Monitor.shared.refreshAppearance() }
        }
    }
    @objc private func openAvatars() { NotificationCenter.default.post(name: .noraOpenScreen, object: InterfaceLayout.active.avatarScreen) }

    private func colorImage(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 40, height: 28), flipped: false) { rect in
            color.setFill()
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
            path.fill()
            NSColor.separatorColor.setStroke()
            path.stroke()
            return true
        }
    }

    private func renderZones() {
        zoneRows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, zone) in Self.zones.enumerated() {
            let color = Theme.zoneHex("z", defaultsKey: zone.defaultsKey)
            let row = InstrumentRow(inset: NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10))
            let title = makeLabel(zone.title, font: Theme.text(13), color: Instrument.inkDim)
            let note = makeLabel(color == nil ? zone.note + " · по умолчанию" : zone.note,
                                 font: Theme.text(11), color: Instrument.inkFaint)
            note.lineBreakMode = .byTruncatingTail
            let text = NSStackView.vertical(spacing: 2, alignment: .leading)
            text.addArrangedSubview(title)
            text.addArrangedSubview(note)
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            let swatch = NSButton(title: "", target: self, action: #selector(pickZone(_:)))
            swatch.tag = index
            swatch.isBordered = false
            swatch.wantsLayer = true
            swatch.translatesAutoresizingMaskIntoConstraints = false
            swatch.layer?.cornerRadius = Instrument.radius
            swatch.layer?.backgroundColor = (color ?? Theme.veil(0.10)).cgColor
            swatch.layer?.borderWidth = 1
            swatch.layer?.borderColor = Instrument.rule.cgColor
            swatch.toolTip = "Выбрать цвет: " + zone.title
            swatch.setAccessibilityLabel(swatch.toolTip)
            NSLayoutConstraint.activate([
                swatch.widthAnchor.constraint(equalToConstant: 24),
                swatch.heightAnchor.constraint(equalToConstant: 24),
            ])

            let reset = InstrumentLink("СБРОС", font: Theme.text(11, .medium),
                                       color: Instrument.inkFaint, alignment: .right)
            reset.toolTip = "Цвет по умолчанию"
            reset.alphaValue = color == nil ? 0.35 : 1
            reset.widthAnchor.constraint(equalToConstant: 52).isActive = true
            reset.onTap = { [weak self] in
                guard color != nil else { return }
                self?.resetZone(index)
            }

            for view in [text, swatch, reset] as [NSView] { row.content.addArrangedSubview(view) }
            zoneRows.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: zoneRows.widthAnchor).isActive = true
            if index < Self.zones.count - 1 {
                let holder = NSStackView.vertical(spacing: 0, alignment: .leading)
                holder.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
                holder.addArrangedSubview(Instrument.ruleView(color: Instrument.ruleSoft))
                zoneRows.addArrangedSubview(holder)
                holder.widthAnchor.constraint(equalTo: zoneRows.widthAnchor).isActive = true
            }
        }
        preview.needsDisplay = true
    }

    // MARK: Иконка

    private func renderIcons() {
        let palette = AppIcons.palette(AppIcons.paletteKey)
        iconDesigns.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let designs = AppIcons.designs
        for start in stride(from: 0, to: designs.count, by: 4) {
            let row = NSStackView.horizontal(spacing: 8)
            row.distribution = .fillEqually
            for design in designs[start..<min(start + 4, designs.count)] {
                let image = AppIcons.image(design: design.key, palette: palette, size: 54, plain: true)
                row.addArrangedSubview(iconTile(image, size: 54, title: design.title,
                                                chosen: design.key == AppIcons.designKey) {
                    AppIcons.select(design: design.key)
                })
            }
            for _ in row.arrangedSubviews.count..<4 { row.addArrangedSubview(NSView()) }
            iconDesigns.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: iconDesigns.widthAnchor).isActive = true
        }
        // Цвета — по четыре в ряд: подписи не обрезаются и на узком окне.
        iconPalettes.arrangedSubviews.forEach { $0.removeFromSuperview() }
        // Готовые цвета и последней плиткой — свои.
        let all = AppIcons.palettes + [AppIcons.customPalette]
        for start in stride(from: 0, to: all.count, by: 4) {
            let row = NSStackView.horizontal(spacing: 8)
            row.distribution = .fillEqually
            for palette in all[start..<min(start + 4, all.count)] {
                let image = AppIcons.image(design: AppIcons.designKey, palette: palette, size: 40, plain: true)
                row.addArrangedSubview(iconTile(image, size: 40, title: palette.title,
                                                chosen: palette.key == AppIcons.paletteKey) {
                    AppIcons.select(palette: palette.key)
                })
            }
            for _ in row.arrangedSubviews.count..<4 { row.addArrangedSubview(NSView()) }
            iconPalettes.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: iconPalettes.widthAnchor).isActive = true
        }
        // Свои цвета: по палитре на каждую часть иконки — можно сочетать сколько угодно цветов.
        if AppIcons.paletteKey == AppIcons.customKey {
            let wells = NSStackView.horizontal(spacing: 14)
            for part in AppIcons.customParts {
                let well = NSColorWell(frame: NSRect(x: 0, y: 0, width: 44, height: 28))
                well.translatesAutoresizingMaskIntoConstraints = false
                well.color = AppIcons.customColor(part.key)
                well.identifier = NSUserInterfaceItemIdentifier(part.key)
                well.target = self
                well.action = #selector(customIconColor(_:))
                if #available(macOS 13.0, *) { well.colorWellStyle = .minimal }
                NSLayoutConstraint.activate([well.widthAnchor.constraint(equalToConstant: 44),
                                             well.heightAnchor.constraint(equalToConstant: 28)])
                let column = NSStackView.vertical(spacing: 4, alignment: .centerX)
                column.addArrangedSubview(well)
                column.addArrangedSubview(makeLabel(part.title, font: Theme.text(11),
                                                    color: Instrument.inkFaint, align: .center))
                wells.addArrangedSubview(column)
            }
            wells.addArrangedSubview(NSView())
            iconPalettes.addArrangedSubview(wells)
            wells.widthAnchor.constraint(equalTo: iconPalettes.widthAnchor).isActive = true
            let note = makeLabel("У каждой части значка свой цвет: фон, основной (оправа, экран), "
                                 + "второй (стёкла, улыбка) и детали (блик).",
                                 font: Theme.text(11.5), color: Instrument.inkFaint)
            note.lineBreakMode = .byWordWrapping
            note.maximumNumberOfLines = 3
            iconPalettes.addArrangedSubview(note)
            note.widthAnchor.constraint(equalTo: iconPalettes.widthAnchor).isActive = true
        }
        iconPreview.image = AppIcons.current(size: 72)
        iconCaption.stringValue = AppIcons.currentTitle
    }

    /// Плитка выбора: картинка и подпись, выбранная — в сигнальной рамке.
    private func iconTile(_ image: NSImage, size: CGFloat, title: String, chosen: Bool,
                          onTap: @escaping () -> Void) -> NSView {
        let button = AppearanceChoiceButton(image: image, title: title, chosen: chosen, onChoose: onTap)
        return button
    }

    /// Цвет подбирают в палитре — иконка меняется на лету, а палитры и плитки не пересобираются
    /// (иначе окно выбора цвета теряло связь с полем и закрывалось).
    private var pickingCustomColor = false

    @objc private func customIconColor(_ sender: NSColorWell) {
        guard let part = sender.identifier?.rawValue else { return }
        pickingCustomColor = true
        AppIcons.setCustomColor(sender.color, for: part)
        pickingCustomColor = false
    }

    @objc private func appIconChanged() {
        if pickingCustomColor {
            iconPreview.image = AppIcons.current(size: 72)
            iconCaption.stringValue = AppIcons.currentTitle
            return
        }
        renderIcons()
        Monitor.shared.toast("Иконка: " + AppIcons.currentTitle)
    }

    // MARK: Действия

    private func pickBackground(_ index: Int) {
        let styles = Theme.Background.allCases
        guard styles.indices.contains(index) else { return }
        if styles[index] == .custom {
            pickingCustomBackground = true
            openPalette(color: Theme.customColor ?? Theme.accent)
            return
        }
        DispatchQueue.main.async { Monitor.shared.backgroundStyle = styles[index] }
    }

    @objc private func pickZone(_ sender: NSButton) {
        guard Self.zones.indices.contains(sender.tag) else { return }
        let zone = Self.zones[sender.tag]
        pickingCustomBackground = false
        pickingDefaultsKey = zone.defaultsKey
        openPalette(color: Theme.zoneHex("z", defaultsKey: zone.defaultsKey) ?? Theme.textMuted)
    }

    private func openPalette(color: NSColor) {
        let panel = NSColorPanel.shared
        // Цвет ставим до цели: иначе сама установка «выбрала» бы его.
        panel.setTarget(nil)
        panel.setAction(nil)
        panel.color = color
        panel.setTarget(self)
        panel.setAction(#selector(colorPicked(_:)))
        panel.showsAlpha = false
        panel.makeKeyAndOrderFront(nil)
    }

    /// Свой фон стал из тёмного светлым (или наоборот) — меняется цвет текста, а цвета берутся при сборке видов:
    /// пересобираем окно. Иначе — только тихо перекрашиваем фон, без пересборки.
    private func repaint(wasLight: Bool) {
        if Theme.isLight != wasLight {
            Theme.applyAppearance()
            Monitor.shared.refreshAppearance()
        } else {
            Monitor.shared.repaintBackground()
        }
    }

    @objc private func colorPicked(_ sender: NSColorPanel) {
        let wasLight = Theme.isLight
        if pickingCustomBackground {
            Theme.setCustomColor(sender.color)
            if Theme.background == .custom {
                // Меняется только цвет: перерисовываем фон тихо, без пересборки окна.
                repaint(wasLight: wasLight)
                preview.needsDisplay = true
            } else {
                Monitor.shared.backgroundStyle = .custom
            }
            return
        }
        let c = sender.color.usingColorSpace(.sRGB) ?? sender.color
        let hex = String(format: "%02X%02X%02X", Int(round(c.redComponent * 255)),
                         Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
        UserDefaults.standard.set(hex, forKey: InterfaceLayout.active.appearanceKey(pickingDefaultsKey))
        if pickingDefaultsKey == "nora_zone_chat" { ToastOverlay.shared.updateZoneColor() }
        // Зоны перекрашиваем живо: полная пересборка окна на каждый тик палитры тормозила.
        repaint(wasLight: wasLight)
        renderZones()
    }

    private func resetZone(_ index: Int) {
        guard Self.zones.indices.contains(index) else { return }
        let key = Self.zones[index].defaultsKey
        let wasLight = Theme.isLight
        UserDefaults.standard.removeObject(forKey: InterfaceLayout.active.appearanceKey(key))
        if key == "nora_zone_chat" { ToastOverlay.shared.updateZoneColor() }
        repaint(wasLight: wasLight)
        renderZones()
    }

    /// Тёмный ли цвет: от этого зависит цвет текста на плашке.
    static func isDark(_ color: NSColor) -> Bool {
        guard let srgb = color.usingColorSpace(.sRGB) else { return true }
        let luminance = 0.2126 * srgb.redComponent + 0.7152 * srgb.greenComponent + 0.0722 * srgb.blueComponent
        return luminance < 0.6
    }
}

/// Мини-окно Норы в текущих цветах: панель слева, карточки и сообщение Норы.
private final class AppearancePreview: NSView {

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = Theme.hairline.cgColor
        NotificationCenter.default.addObserver(self, selector: #selector(backgroundPhotoChanged),
                                               name: BackgroundPhoto.didChange, object: nil)
    }

    @objc private func backgroundPhotoChanged() { needsDisplay = true }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    override func draw(_ dirtyRect: NSRect) {
        if !BackgroundPhoto.draw(in: bounds) {
            if let custom = Theme.customBackground {
                custom.setFill()
                bounds.fill()
            } else {
                NSGradient(starting: Theme.auroraTop, ending: Theme.auroraBottom)?.draw(in: bounds, angle: -35)
            }
        }

        // Левая панель.
        let sideWidth = bounds.width * 0.30
        (Theme.customSidebar ?? Theme.sidebarTop).withAlphaComponent(0.85).setFill()
        NSRect(x: 0, y: 0, width: sideWidth, height: bounds.height).fill()
        for index in 0..<6 {
            let y = bounds.height - 34 - CGFloat(index) * min(24, (bounds.height - 46) / 6)
            (index == 1 ? Theme.accent.withAlphaComponent(0.6) : Theme.veil(0.12)).setFill()
            NSBezierPath(roundedRect: NSRect(x: 10, y: y, width: sideWidth - 20, height: 14), xRadius: 5, yRadius: 5).fill()
        }

        // Карточки.
        Theme.widgetSurface.setFill()
        let left = sideWidth + 12
        let width = bounds.width - left - 12
        NSBezierPath(roundedRect: NSRect(x: left, y: bounds.height * 0.66, width: width, height: bounds.height * 0.25),
                     xRadius: 8, yRadius: 8).fill()
        NSBezierPath(roundedRect: NSRect(x: left, y: bounds.height * 0.37, width: width * 0.48, height: bounds.height * 0.24),
                     xRadius: 8, yRadius: 8).fill()
        NSBezierPath(roundedRect: NSRect(x: left + width * 0.52, y: bounds.height * 0.37, width: width * 0.48, height: bounds.height * 0.24),
                     xRadius: 8, yRadius: 8).fill()

        // Сообщение Норы внизу.
        let chat = Theme.customChat ?? NSColor(srgbRed: 0.055, green: 0.085, blue: 0.170, alpha: 0.94)
        let bubble = NSRect(x: left + 8, y: 14, width: width - 16, height: 30)
        chat.setFill()
        NSBezierPath(roundedRect: bubble, xRadius: 10, yRadius: 10).fill()
        let text = "Нора: всё готово!" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: Theme.text(11, .semibold),
            .foregroundColor: AppearanceScreen.isDark(chat) ? NSColor.white : NSColor.black,
        ]
        let size = text.size(withAttributes: attributes)
        text.draw(at: NSPoint(x: bubble.midX - size.width / 2, y: bubble.midY - size.height / 2), withAttributes: attributes)
    }
}

private func themeThumbnail(_ mode: Theme.Mode) -> NSImage {
    NSImage(size: NSSize(width: 72, height: 38), flipped: false) { bounds in
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).addClip()
        func paint(_ rect: NSRect, dark: Bool) {
            (dark ? NSColor(srgbRed: 0.063, green: 0.098, blue: 0.122, alpha: 1)
                  : NSColor(srgbRed: 0.965, green: 0.961, blue: 0.941, alpha: 1)).setFill()
            rect.fill()
            let glow = dark ? NSColor(srgbRed: 0.337, green: 0.847, blue: 0.769, alpha: 0.20)
                            : NSColor(srgbRed: 0.12, green: 0.52, blue: 0.48, alpha: 0.12)
            NSGradient(starting: glow, ending: glow.withAlphaComponent(0))?.draw(in: rect, angle: -35)
            let ink = dark ? NSColor(calibratedWhite: 1, alpha: 0.18) : NSColor(calibratedWhite: 0, alpha: 0.12)
            ink.setFill()
            NSBezierPath(roundedRect: NSRect(x: rect.minX + 8, y: rect.maxY - 20, width: rect.width * 0.5, height: 8),
                         xRadius: 3, yRadius: 3).fill()
            NSBezierPath(roundedRect: NSRect(x: rect.minX + 8, y: rect.minY + 7, width: rect.width - 16, height: 10),
                         xRadius: 5, yRadius: 5).fill()
        }
        switch mode {
        case .dark: paint(bounds, dark: true)
        case .light: paint(bounds, dark: false)
        case .system:
            let half = bounds.width / 2
            paint(NSRect(x: 0, y: 0, width: half, height: bounds.height), dark: false)
            paint(NSRect(x: half, y: 0, width: half, height: bounds.height), dark: true)
        }
        return true
    }
}

private final class AppearanceChoiceCell: NSButtonCell {
    override func drawBezel(withFrame frame: NSRect, in view: NSView) {
        guard InterfaceLayout.active.usesWorkspace, state == .on else {
            super.drawBezel(withFrame: frame, in: view)
            return
        }
        Theme.accentFill.setFill()
        let radius = DesignSystem.Radius.control
        NSBezierPath(roundedRect: frame.insetBy(dx: 1, dy: 1), xRadius: radius, yRadius: radius).fill()
    }

    override func drawInterior(withFrame frame: NSRect, in view: NSView) {
        let width = max(0, frame.width - 12)
        let caption = NSMutableAttributedString(attributedString: attributedTitle)
        let range = NSRange(location: 0, length: caption.length)
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        let selectedInk = InterfaceLayout.active.usesWorkspace ? Theme.accentInk : NSColor.alternateSelectedControlTextColor
        caption.addAttributes([.paragraphStyle: style, .font: font ?? Theme.text(12),
                               .foregroundColor: state == .on ? selectedInk : Theme.text], range: range)
        let titleHeight = ceil(caption.size().height)
        let imageSize = image?.size ?? .zero
        let scale = imageSize.width > 0 && imageSize.height > 0
            ? min(1, width / imageSize.width, 42 / imageSize.height) : 0
        let size = NSSize(width: imageSize.width * scale, height: imageSize.height * scale)
        let gap: CGFloat = size.height > 0 ? 6 : 0
        let top = frame.midY - (size.height + gap + titleHeight) / 2
        let imageY = view.isFlipped ? top : top + gap + titleHeight
        image?.draw(in: NSRect(x: frame.midX - size.width / 2, y: imageY, width: size.width, height: size.height),
                    from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        let titleY = view.isFlipped ? top + size.height + gap : top
        caption.draw(with: NSRect(x: frame.midX - width / 2, y: titleY, width: width, height: titleHeight),
                     options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

private final class AppearanceChoiceButton: NSButton {
    private let onChoose: () -> Void
    init(image: NSImage, title: String, chosen: Bool, onChoose: @escaping () -> Void) {
        self.onChoose = onChoose
        super.init(frame: .zero)
        cell = AppearanceChoiceCell(textCell: "")
        translatesAutoresizingMaskIntoConstraints = false
        setButtonType(.pushOnPushOff)
        bezelStyle = .regularSquare
        self.image = image
        imagePosition = .imageAbove
        imageScaling = .scaleProportionallyDown
        self.title = (chosen ? "✓ " : "") + title
        font = Theme.text(12, chosen ? .semibold : .regular)
        state = chosen ? .on : .off
        contentTintColor = chosen ? Theme.accent : Theme.textDim
        heightAnchor.constraint(greaterThanOrEqualToConstant: 76).isActive = true
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        toolTip = title
        setAccessibilityLabel(title)
        target = self
        action = #selector(choose)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }
    @objc private func choose() { onChoose() }
}

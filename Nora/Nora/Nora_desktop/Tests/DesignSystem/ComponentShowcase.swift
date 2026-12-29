import AppKit

@MainActor
enum ComponentShowcase {
    final class Target: NSObject {
        @objc func activate() {}
    }

    static func run(output: URL) throws {
        _ = NSApplication.shared
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let target = Target()
        for light in [true, false] {
            Theme.mode = light ? .light : .dark
            Theme.applyAppearance()
            let name = light ? "light" : "dark"
            precondition(Theme.isLight == light)
            try capture(name, target: target, to: output)
        }
        let resolve = DesignSystem.GlassMaterial.resolve
        precondition(resolve(true, false, true) == .liquid)
        precondition(resolve(true, false, false) == .visualEffect)
        precondition(resolve(true, true, true) == .solid)
        precondition(resolve(false, false, true) == .solid)
        precondition(DesignSystem.Radius.inset(from: 12, padding: 4) == 8)
        print("PASS: component geometry, button/input states, contrast and material selection")
    }

    static func contrast(_ foreground: NSColor, on background: NSColor) -> CGFloat {
        let flattened = background.blended(withFraction: foreground.alphaComponent,
                                           of: foreground.withAlphaComponent(1)) ?? foreground
        let a = Theme.luminance(flattened)
        let b = Theme.luminance(background)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    private static func capture(_ appearance: String, target: Target, to directory: URL) throws {
        let light = Theme.isLight
        let panels = [DesignSystem.canvas.resolve(light), Theme.card, Theme.cardStrong, Theme.rowSelection]
        let labels = [Theme.text, Theme.textDim, Theme.textMuted, Theme.accent,
                      Theme.good, Theme.warn, Theme.bad, DesignSystem.info.resolve(light)]
        func check(_ ink: NSColor, _ fill: NSColor, minimum: CGFloat = 4.5) {
            let ratio = contrast(ink, on: fill)
            precondition(ratio >= minimum, "Contrast \(ratio) in \(InterfaceLayout.active) \(appearance): \(ink) on \(fill)")
        }
        for panel in panels {
            for label in labels { check(label, panel) }
            check(Theme.text, panel, minimum: 7)
            check(DesignSystem.focus.resolve(light), panel, minimum: 3)
        }
        for role in [DesignSystem.ButtonRole.primary, .secondary, .danger, .selected, .ghost] {
            for state in 0...2 {
                let colors = role.colors(light: light, hovered: state == 1, down: state == 2)
                for panel in panels {
                    let fill = panel.blended(withFraction: colors.fill.alphaComponent,
                                             of: colors.fill.withAlphaComponent(1)) ?? panel
                    check(colors.ink, fill)
                    if role == .primary { check(fill, panel, minimum: 3) }
                }
            }
        }
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 840, height: 660))
        root.appearance = NSApp.appearance
        root.wantsLayer = true
        root.layer?.backgroundColor = DesignSystem.canvas.resolve(Theme.isLight).cgColor
        let stack = NSStackView.vertical(spacing: DesignSystem.Spacing.control, alignment: .leading)
        root.addSubview(stack)
        stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: DesignSystem.Spacing.page).isActive = true
        stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -DesignSystem.Spacing.page).isActive = true
        stack.topAnchor.constraint(equalTo: root.topAnchor, constant: DesignSystem.Spacing.page).isActive = true
        // Let this offscreen catalog use its natural height before sizing the bitmap canvas.

        stack.addArrangedSubview(makeLabel("Общие компоненты", font: DesignSystem.Text.title.font))
        stack.addArrangedSubview(makeLabel("Nora Desktop 0.6.1", font: DesignSystem.Text.body.font, color: Theme.textDim))
        let controls = CardView(title: "Кнопки", symbol: "rectangle.on.rectangle")
        stack.addArrangedSubview(controls)
        controls.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        let buttons = NSStackView.horizontal(spacing: DesignSystem.Spacing.small)
        let primary = makePillButton("Сохранить", style: .accent, target: target, action: #selector(Target.activate))
        buttons.addArrangedSubview(primary)
        buttons.addArrangedSubview(makePillButton("Пример", style: .plain, target: target, action: #selector(Target.activate)))
        buttons.addArrangedSubview(makePillButton("Отмена", style: .ghost, target: target, action: #selector(Target.activate)))
        buttons.addArrangedSubview(makePillButton("Удалить", style: .danger, target: target, action: #selector(Target.activate)))
        let disabled = makePillButton("Недоступно", target: target, action: #selector(Target.activate))
        disabled.isEnabled = false
        buttons.addArrangedSubview(disabled)
        controls.content.addArrangedSubview(buttons)
        let height = max(DesignSystem.workspaceTarget, DesignSystem.ControlSize.regular.rawValue)
        precondition(primary.intrinsicContentSize.height == height)
        precondition(primary.layer?.cornerRadius == DesignSystem.Radius.control)
        precondition(primary.accessibilityLabel() == "Сохранить" && !disabled.isEnabled)
        guard let button = primary as? PillButton else { preconditionFailure("Expected shared button") }
        let idleSize = button.intrinsicContentSize
        button.setLoading(true)
        precondition(button.intrinsicContentSize == idleSize)
        precondition(!button.isEnabled)
        button.setLoading(false)
        precondition(button.isEnabled)

        let fields = CardView(title: "Поля", symbol: "text.cursor")
        stack.addArrangedSubview(fields)
        fields.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        let fieldRow = NSStackView.horizontal(spacing: DesignSystem.Spacing.control)
        let search = NSSearchField()
        configurePanelSearch(search, placeholder: "Поиск по Норе", target: target, action: #selector(Target.activate))
        search.widthAnchor.constraint(equalToConstant: 226).isActive = true
        fieldRow.addArrangedSubview(search)
        let name = NSTextField()
        configureFormInput(name, name: "Название", placeholder: "Введите название")
        name.widthAnchor.constraint(equalToConstant: 206).isActive = true
        fieldRow.addArrangedSubview(name)
        let error = NSTextField()
        configureFormInput(error, name: "Адрес", placeholder: "HTTPS-адрес")
        setFormInputFeedback(error, .error("Укажите HTTPS-адрес."))
        precondition(error.accessibilityHelp() == "Укажите HTTPS-адрес." && error.layer?.borderWidth == 1)
        setFormInputFeedback(error, .disabled)
        precondition(!error.isEnabled && error.layer?.borderWidth == 0)
        setFormInputFeedback(error, .normal)
        precondition(error.isEnabled && error.accessibilityHelp() != "Укажите HTTPS-адрес.")
        setFormInputFeedback(error, .error("Укажите HTTPS-адрес."))
        error.widthAnchor.constraint(equalToConstant: 206).isActive = true
        fieldRow.addArrangedSubview(error)
        fields.content.addArrangedSubview(fieldRow)
        let hint = makeLabel("Укажите HTTPS-адрес.", font: DesignSystem.Text.caption.font, color: Theme.textDim)
        fields.content.addArrangedSubview(hint)

        let content = CardView(title: "Списки", symbol: "list.bullet")
        stack.addArrangedSubview(content)
        content.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        let row = ListRowView(title: "Недавний разговор", leading: makeSymbol("bubble.left", size: 14, color: Theme.textDim))
        row.setSubtitle("Сегодня")
        precondition(!row.subtitleLabel.isHidden && row.subtitleLabel.superview != nil)
        row.trailing.addArrangedSubview(makeCircleButton("ellipsis", diameter: 28, title: "Действия", style: .ghost,
                                                         target: target, action: #selector(Target.activate)))
        content.content.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: content.content.widthAnchor).isActive = true

        let empty = EmptyStateView(symbol: "note.text", title: "Пока нет заметок",
                                   note: "Создайте заметку, чтобы записать первую идею.",
                                   action: makePillButton("Создать заметку", style: .plain,
                                                          target: target, action: #selector(Target.activate)))
        stack.addArrangedSubview(empty)
        empty.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        root.layoutSubtreeIfNeeded()
        root.setFrameSize(NSSize(width: root.bounds.width,
                                height: ceil(stack.frame.height) + 2 * DesignSystem.Spacing.page))
        root.layoutSubtreeIfNeeded()
        precondition(root.bounds.contains(stack.frame) && stack.frame.height > 0,
                     "Invalid component frames: \(stack.frame) in \(root.bounds)")
        precondition(root.bounds.contains(root.convert(row.bounds, from: row)))

        guard let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds) else {
            throw CocoaError(.fileWriteUnknown)
        }
        root.cacheDisplay(in: root.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try data.write(to: directory.appendingPathComponent(appearance + ".png"), options: .atomic)
    }
}

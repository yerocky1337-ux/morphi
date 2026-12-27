import AppKit

final class ShortcutSheetWindow: NSWindowController, NSWindowDelegate {
    enum Mode {
        case shortcuts, voice

        var title: String { self == .shortcuts ? "Горячие клавиши" : "Голосовые команды" }
        var search: String { self == .shortcuts ? "Поиск горячих клавиш" : "Поиск голосовых команд" }
    }

    private static var openWindows: [Mode: ShortcutSheetWindow] = [:]
    private let mode: Mode
    private let search = CenteredSearchField()
    private let list = NSStackView.vertical(spacing: DesignSystem.Spacing.small, alignment: .leading)

    static func show(_ mode: Mode = .shortcuts) {
        let controller = openWindows[mode] ?? ShortcutSheetWindow(mode: mode)
        openWindows[mode] = controller
        controller.refresh()
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private init(mode: Mode) {
        self.mode = mode
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 620),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = Localizer.shared.translate(mode.title)
        window.contentMinSize = NSSize(width: 420, height: 320)
        window.center()
        super.init(window: window)
        window.delegate = self
        guard let host = window.contentView else { return }

        let root = NSStackView.vertical(spacing: DesignSystem.Spacing.control, alignment: .leading)
        let pad = DesignSystem.Spacing.section
        root.edgeInsets = NSEdgeInsets(top: pad, left: pad, bottom: pad, right: pad)
        root.addArrangedSubview(makeLabel(window.title, font: DesignSystem.Text.title.font))
        configurePanelSearch(search, placeholder: Localizer.shared.translate(mode.search),
                             target: self, action: #selector(searchChanged))
        root.addArrangedSubview(search)
        let (scroll, _) = makePanelScroll(list)
        root.addArrangedSubview(scroll)
        host.addSubview(root)
        root.pin(to: host)

        NSLayoutConstraint.activate([
            search.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -2 * pad),
            scroll.widthAnchor.constraint(equalTo: search.widthAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 180),
        ])
        window.initialFirstResponder = search
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    @objc private func searchChanged() {
        refresh()
        list.enclosingScrollView?.contentView.scroll(to: .zero)
    }

    func refresh() {
        for view in list.arrangedSubviews { list.removeArrangedSubview(view); view.removeFromSuperview() }
        let entries: [ShortcutEntry]
        switch mode {
        case .shortcuts:
            entries = ShortcutCatalog.entries(from: NSApp.mainMenu)
        case .voice:
            entries = VoiceCommands.guideExamples.map {
                ShortcutEntry(section: Localizer.shared.translate($0.group.rawValue), title: $0.phrase, keys: "")
            }
        }
        let matches = ShortcutCatalog.matching(search.stringValue, in: entries)
        guard !matches.isEmpty else {
            let message = mode == .voice ? "Голосовые команды не найдены"
                : (entries.isEmpty ? "В меню пока нет сочетаний клавиш." : "Сочетания не найдены")
            list.addArrangedSubview(makeLabel(Localizer.shared.translate(message),
                                             font: DesignSystem.Text.body.font, color: Theme.textMuted))
            return
        }
        var section = ""
        for entry in matches {
            if entry.section != section {
                section = entry.section
                let header = makeLabel(entry.section, font: DesignSystem.Text.caption.font, color: Theme.textMuted)
                header.translatesAutoresizingMaskIntoConstraints = false
                list.addArrangedSubview(header)
            }
            list.addArrangedSubview(row(entry))
        }
    }

    private func row(_ entry: ShortcutEntry) -> NSView {
        let row = NSStackView.horizontal(spacing: DesignSystem.Spacing.medium)
        row.translatesAutoresizingMaskIntoConstraints = false
        if mode == .shortcuts {
            let keys = makeLabel(entry.keys, font: DesignSystem.Text.code.font, color: Theme.accent, align: .right)
            keys.translatesAutoresizingMaskIntoConstraints = false
            keys.widthAnchor.constraint(equalToConstant: 96).isActive = true
            row.addArrangedSubview(keys)
        }
        let title = makeLabel(entry.title, font: DesignSystem.Text.body.font, color: Theme.text)
        title.translatesAutoresizingMaskIntoConstraints = false
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        row.addArrangedSubview(title)
        row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        return row
    }

    func windowWillClose(_ notification: Notification) {
        ShortcutSheetWindow.openWindows.removeValue(forKey: mode)
    }
}

import AppKit

// MARK: - Устройство

/// «Устройство» в духе системных настроек: слева разделы, справа выбранный
/// раздел крупно — сведения о Mac, ресурсы, программы, недавние файлы,
/// обновления, разделы бокового меню и питание.
final class DeviceScreen: ScreenView {

    enum Section: String, CaseIterable {
        case guide, keys, about, resources, apps, recents, updates, changelog, sync, sidebar, power

        var title: String {
            switch self {
            case .guide: return "Справка и настройка"
            case .keys: return "ИИ и API-ключи"
            case .about: return "Об этом Mac"
            case .resources: return "Ресурсы"
            case .apps: return "Программы"
            case .recents: return "Недавние файлы"
            case .updates: return "Обновления"
            case .changelog: return "Что нового"
            case .sync: return "Синхронизация"
            case .sidebar: return "Разделы меню"
            case .power: return "Питание"
            }
        }

        var symbol: String {
            switch self {
            case .guide: return "questionmark.circle"
            case .keys: return "key.horizontal.fill"
            case .about: return "laptopcomputer"
            case .resources: return "chart.bar.fill"
            case .apps: return "square.grid.2x2.fill"
            case .recents: return "clock.fill"
            case .updates: return "arrow.triangle.2.circlepath"
            case .changelog: return "sparkles"
            case .sync: return "icloud.fill"
            case .sidebar: return "sidebar.left"
            case .power: return "power"
            }
        }

        var tint: NSColor {
            switch self {
            case .guide, .keys: return Theme.accent
            case .about: return Theme.accentAlt
            case .resources: return Theme.good
            case .apps: return Theme.accent
            case .recents: return Theme.warn
            case .updates: return Theme.accent
            case .changelog: return Theme.accentAlt
            case .sync: return Theme.accentAlt
            case .sidebar: return Theme.isLight ? NSColor(srgbRed: 0.40, green: 0.42, blue: 0.47, alpha: 1)
                                                : NSColor(srgbRed: 0.60, green: 0.62, blue: 0.68, alpha: 1)
            case .power: return Theme.bad
            }
        }
    }

    static func open(_ section: Section) {
        NotificationCenter.default.post(name: .noraOpenScreen, object: 10,
                                        userInfo: ["deviceSection": section.rawValue])
    }

    // Служебно: NORA_DEVICE_SECTION=<раздел> — открыть раздел для снимка, не трогая выбор человека.
    private var section = Section(rawValue: ProcessInfo.processInfo.environment["NORA_DEVICE_SECTION"]
        ?? UserDefaults.standard.string(forKey: "nora_device_section") ?? "") ?? .guide
    private var items: [Section: NSButton] = [:]
    private var document: PanelDocumentView?
    private let body = NSStackView.vertical(spacing: 0, alignment: .leading)
    private weak var guideResults: NSStackView?
    private var signature = ""

    // Живые значения: обновляются каждый тик без пересборки раздела.
    private var live: [(label: NSTextField, value: (Monitor) -> String)] = []
    private var bars: [(bar: BarView, ratio: (Monitor) -> Double)] = []
    private var powerButtons: [NSButton] = []
    private let powerNote = makeNote()
    /// Имя Mac в шапке колонки — живёт вне раздела, поэтому отдельно.
    private var sideHost: NSTextField?

    init() {
        super.init(title: "Устройство", subtitle: "Справка, подключения и сведения о Mac",
                   symbol: "desktopcomputer")
        let split = NSStackView.horizontal(spacing: DesignSystem.Spacing.control)
        split.alignment = .top
        let side = buildSide()
        let main = buildMain()
        split.addArrangedSubview(side)
        split.addArrangedSubview(main)
        main.setContentHuggingPriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            side.widthAnchor.constraint(equalToConstant: 210),
            side.heightAnchor.constraint(equalTo: split.heightAnchor),
            main.heightAnchor.constraint(equalTo: split.heightAnchor),
            split.heightAnchor.constraint(greaterThanOrEqualToConstant: 460),
        ])
        fillsWindowHeight = true
        // Щелчок по аккаунту в углу панели — сразу раздел «Аккаунт».
        NotificationCenter.default.addObserver(forName: .noraDeviceSection, object: nil, queue: .main) { [weak self] note in
            if let raw = note.object as? String, let target = Section(rawValue: raw) { self?.select(target) }
        }
        addRow(split)
        render(Monitor.shared)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    // MARK: Сборка

    private func buildSide() -> NSView {
        let panel = makePanel()
        let column = NSStackView.vertical(spacing: 2, alignment: .leading)
        let (scroll, _) = makePanelScroll(column, insets: NSEdgeInsets(top: 12, left: 10, bottom: 10, right: 10))
        panel.addSubview(scroll)
        scroll.pin(to: panel)

        // Шапка колонки: имя Mac и система — как карточка учётной записи в настройках.
        let card = NSStackView.horizontal(spacing: 10)
        card.alignment = .centerY
        card.edgeInsets = NSEdgeInsets(top: 10, left: 6, bottom: 20, right: 6)
        card.addArrangedSubview(makeRoundIcon("laptopcomputer", tint: Theme.accentAlt, size: 30))
        let names = NSStackView.vertical(spacing: 1, alignment: .leading)
        let host = makeLabel(Monitor.shared.hostName, font: Theme.text(13.5, .bold))
        host.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        host.toolTip = Monitor.shared.hostName
        names.addArrangedSubview(host)
        names.addArrangedSubview(makeLabel("macOS " + Monitor.shared.osVersion, font: Theme.text(11.5),
                                           color: Theme.textMuted))
        names.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        card.addArrangedSubview(names)
        column.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        sideHost = host

        for item in Section.allCases {
            if item == .about || item == .updates || item == .power {
                let gap = NSView()
                gap.translatesAutoresizingMaskIntoConstraints = false
                gap.heightAnchor.constraint(equalToConstant: 10).isActive = true
                column.addArrangedSubview(gap)
            }
            let row = makePillButton(item.title, symbol: item.symbol, style: .ghost, height: 30,
                                     target: self, action: #selector(selectFromSidebar(_:)))
            row.identifier = NSUserInterfaceItemIdentifier(item.rawValue)
            row.alignment = .left
            column.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
            items[item] = row
        }
        return panel
    }

    private func buildMain() -> NSView {
        let panel = makePanel()
        let inset = DesignSystem.Spacing.section
        let (scroll, document) = makePanelScroll(body, insets: NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset))
        self.document = document
        panel.addSubview(scroll)
        scroll.pin(to: panel)
        return panel
    }

    // MARK: Отрисовка

    override func refresh(_ monitor: Monitor) {
        super.refresh(monitor)
        let fresh = sectionSignature(monitor)
        if fresh != signature {
            render(monitor)
        } else {
            updateLive(monitor)
        }
    }

    /// Пересобираем раздел, только когда меняется его состав (а не цифры).
    private func sectionSignature(_ monitor: Monitor) -> String {
        switch section {
        case .apps: return section.rawValue + monitor.runningApplications().map { $0.bundleId }.joined()
        case .recents: return section.rawValue + monitor.recentDocuments().prefix(12).map { $0.name }.joined()
        default: return section.rawValue
        }
    }

    private func updateLive(_ monitor: Monitor) {
        sideHost?.stringValue = monitor.hostName
        sideHost?.toolTip = monitor.hostName
        for item in live { item.label.stringValue = item.value(monitor) }
        for item in bars {
            let ratio = item.ratio(monitor)
            item.bar.ratio = ratio
            item.bar.tint = Theme.load(ratio)
        }
    }

    private func render(_ monitor: Monitor) {
        signature = sectionSignature(monitor)
        for (item, row) in items {
            let selected = item == section
            row.state = selected ? .on : .off
            row.layer?.backgroundColor = (selected ? Theme.rowSelection : .clear).cgColor
            row.contentTintColor = selected ? Theme.text : Theme.textDim
        }
        body.arrangedSubviews.forEach { $0.removeFromSuperview() }
        live.removeAll()
        bars.removeAll()
        powerButtons.removeAll()

        // Шапка раздела: значок, название.
        let header = NSStackView.horizontal(spacing: 8)
        header.alignment = .centerY
        let icon = makeSymbol(section.symbol, size: 16, weight: .medium, color: Theme.textDim)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        header.addArrangedSubview(icon)
        header.addArrangedSubview(makeFlowLabel(section.title, font: DesignSystem.Text.title.font, lines: 2))
        add(header, spacing: 14)

        switch section {
        case .guide: renderGuide()
        case .keys: renderKeys()
        case .about: renderAbout(monitor)
        case .resources: renderResources(monitor)
        case .apps: renderApps(monitor)
        case .recents: renderRecents(monitor)
        case .updates: renderUpdates(monitor)
        case .changelog: renderChangelog()
        case .sync: renderSync()
        case .sidebar: renderSidebarSections()
        case .power: renderPower()
        }
        updateLive(monitor)
    }

    private func renderAbout(_ monitor: Monitor) {
        let hero = NSStackView.horizontal(spacing: 22)
        hero.alignment = .centerY
        let icon = makeSymbol("laptopcomputer", size: 88, weight: .thin, color: Theme.text)
        hero.addArrangedSubview(icon)
        let text = NSStackView.vertical(spacing: 4, alignment: .leading)
        let host = makeLabel("", font: Theme.text(25, .semibold))
        live.append((host, { $0.hostName }))
        text.addArrangedSubview(host)
        text.addArrangedSubview(makeLabel("macOS " + monitor.osVersion, font: Theme.text(15, .medium), color: Theme.textDim))
        text.addArrangedSubview(makeLabel(monitor.model, font: Theme.text(13), color: Theme.textMuted))
        hero.addArrangedSubview(text)
        add(hero, spacing: 24)

        addGroup([
            ("Модель", { $0.model }),
            ("Версия системы", { $0.osVersion }),
            ("Имя компьютера", { $0.hostName }),
            ("Локальный IP", { $0.localIP }),
            ("Время работы", { $0.uptimeText }),
        ])
    }

    private func renderResources(_ monitor: Monitor) {
        let rows: [(String, String, (Monitor) -> Double, (Monitor) -> String, (Monitor) -> String)] = [
            ("Память", "memorychip", { $0.snap.ram_used_ratio },
             { String(format: "%.0f%%", $0.snap.ram_used_ratio * 100) },
             { String(format: "%@ занято из %@", Monitor.gb($0.snap.ram_used_gb), Monitor.gb($0.snap.ram_total_gb)) }),
            ("Хранилище", "internaldrive", { $0.snap.disk_used_ratio },
             { String(format: "%.0f%%", $0.snap.disk_used_ratio * 100) },
             { String(format: "%@ свободно из %@", Monitor.gb($0.snap.disk_free_gb), Monitor.gb($0.snap.disk_total_gb)) }),
            ("Процессор", "cpu", { $0.snap.cpu_load },
             { String(format: "%.0f%%", $0.snap.cpu_load * 100) },
             { _ in "средняя загрузка между опросами" }),
        ]
        for (index, row) in rows.enumerated() {
            let card = NSStackView.vertical(spacing: 10, alignment: .leading)
            card.wantsLayer = true
            card.layer?.cornerRadius = 16
            card.layer?.backgroundColor = Theme.selectionTint(0.055).cgColor
            card.layer?.borderColor = Theme.hairline.cgColor
            card.layer?.borderWidth = 1
            card.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 16, right: 18)
            let head = NSStackView.horizontal(spacing: 10)
            head.alignment = .centerY
            head.addArrangedSubview(makeIconChip(row.1, box: 30, iconSize: 13, tint: Theme.good))
            head.addArrangedSubview(makeLabel(row.0, font: Theme.text(15, .semibold)))
            head.addArrangedSubview(NSView())
            let value = makeLabel("", font: Instrument.digits(26, .medium))
            head.addArrangedSubview(value)
            card.addArrangedSubview(head)
            head.widthAnchor.constraint(equalTo: card.widthAnchor, constant: -36).isActive = true
            let bar = BarView(height: 8)
            card.addArrangedSubview(bar)
            bar.widthAnchor.constraint(equalTo: card.widthAnchor, constant: -36).isActive = true
            let sub = makeLabel("", font: Theme.text(12), color: Theme.textMuted)
            card.addArrangedSubview(sub)
            live.append((value, row.3))
            live.append((sub, row.4))
            bars.append((bar, row.2))
            add(card, spacing: index == rows.count - 1 ? 0 : 16)
            card.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        }
    }

    private func renderApps(_ monitor: Monitor) {
        let apps = monitor.runningApplications()
        add(makeLabel(apps.isEmpty ? "Запущенных программ нет" : "Запущено \(apps.count). Нажмите, чтобы перейти",
                      font: Theme.text(12.5, .medium), color: Theme.textDim), spacing: 14)
        let perRow = 4
        for start in stride(from: 0, to: apps.count, by: perRow) {
            let row = NSStackView.horizontal(spacing: 8)
            row.distribution = .fillEqually
            for app in apps[start..<min(start + perRow, apps.count)] {
                let tile = HoverRowView()
                tile.layer?.cornerRadius = 12
                tile.layer?.backgroundColor = Theme.veil(0.05).cgColor
                let stack = NSStackView.vertical(spacing: 6, alignment: .centerX)
                let icon = NSImageView()
                icon.translatesAutoresizingMaskIntoConstraints = false
                icon.image = app.icon ?? NSImage(compatSymbol: "app", accessibilityDescription: nil)
                icon.imageScaling = .scaleProportionallyUpOrDown
                NSLayoutConstraint.activate([
                    icon.widthAnchor.constraint(equalToConstant: 40),
                    icon.heightAnchor.constraint(equalToConstant: 40),
                ])
                let name = makeLabel(app.name, font: Theme.text(12, .medium), align: .center)
                name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                stack.addArrangedSubview(icon)
                stack.addArrangedSubview(name)
                tile.addSubview(stack)
                stack.pin(to: tile, insets: NSEdgeInsets(top: 12, left: 8, bottom: 10, right: 8))
                name.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true
                let bundle = app.bundleId
                tile.onTap = { Self.activate(bundle: bundle, name: app.name) }
                tile.toolTip = app.name
                row.addArrangedSubview(tile)
            }
            // Неполный ряд добиваем пустыми ячейками, чтобы плитки были одной ширины.
            for _ in 0..<(perRow - row.arrangedSubviews.count) { row.addArrangedSubview(NSView()) }
            add(row, spacing: 8)
            row.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        }
    }

    private func renderRecents(_ monitor: Monitor) {
        let docs = Array(monitor.recentDocuments().prefix(12))
        add(makeLabel(docs.isEmpty ? "Недавних документов пока нет" : "Документы, которые недавно открывали на этом Mac",
                      font: Theme.text(12.5, .medium), color: Theme.textDim), spacing: 14)
        for doc in docs {
            let row = HoverRowView()
            let icon = NSImageView()
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.image = NSWorkspace.shared.icon(forFile: doc.path)
            NSLayoutConstraint.activate([
                icon.widthAnchor.constraint(equalToConstant: 30),
                icon.heightAnchor.constraint(equalToConstant: 30),
            ])
            let name = makeLabel(doc.name, font: Theme.text(13.5, .medium))
            name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let folder = makeLabel((doc.path as NSString).deletingLastPathComponent
                                    .replacingOccurrences(of: NSHomeDirectory(), with: "~"),
                                   font: Theme.text(11.5), color: Theme.textMuted)
            folder.lineBreakMode = .byTruncatingMiddle
            folder.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let text = NSStackView.vertical(spacing: 1, alignment: .leading)
            text.addArrangedSubview(name)
            text.addArrangedSubview(folder)
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let reveal = makeCircleButton("magnifyingglass", diameter: 28, title: "Показать в Finder",
                                          tint: Theme.textDim, style: .ghost,
                                          target: self, action: #selector(revealRecent(_:)))
            reveal.identifier = NSUserInterfaceItemIdentifier(doc.path)
            row.revealOnHover = [reveal]
            let line = NSStackView.horizontal(spacing: 12)
            line.alignment = .centerY
            for view in [icon, text, NSView(), reveal] as [NSView] { line.addArrangedSubview(view) }
            row.addSubview(line)
            line.pin(to: row, insets: NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8))
            let path = doc.path
            row.onDoubleTap = { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
            row.toolTip = "Двойной щелчок открывает"
            add(row, spacing: 0)
            row.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        }
    }

    /// История версий: что добавилось и что исправлено в каждом выпуске, новые сверху.
    private func renderChangelog() {
        let entries = Changelog.entries()
        guard !entries.isEmpty else {
            add(makeFlowLabel("Заметки к выпускам не найдены в этой сборке.", font: Theme.text(13), color: Theme.textMuted), spacing: 0)
            return
        }
        for (index, entry) in entries.enumerated() {
            let card = NSStackView.vertical(spacing: 8, alignment: .leading)
            card.wantsLayer = true
            card.layer?.cornerRadius = 16
            card.layer?.backgroundColor = Theme.veil(index == 0 ? 0.08 : 0.05).cgColor
            card.edgeInsets = NSEdgeInsets(top: 14, left: 18, bottom: 14, right: 18)
            let head = NSStackView.horizontal(spacing: 10)
            head.alignment = .firstBaseline
            head.addArrangedSubview(makeLabel("Версия \(entry.version)", font: Theme.rounded(17, .bold)))
            if entry.version == Changelog.currentVersion {
                head.addArrangedSubview(makeChip("установлена", tint: Theme.good, symbol: "checkmark"))
            }
            head.addArrangedSubview(NSView())
            head.addArrangedSubview(makeLabel(entry.date, font: Theme.text(12), color: Theme.textMuted))
            card.addArrangedSubview(head)
            head.widthAnchor.constraint(equalTo: card.widthAnchor, constant: -36).isActive = true
            let text = makeFlowLabel("", font: Theme.text(13))
            text.attributedStringValue = Changelog.attributed(entry)
            card.addArrangedSubview(text)
            text.widthAnchor.constraint(equalTo: card.widthAnchor, constant: -36).isActive = true
            addFull(card, spacing: 12)
        }
    }

    private func renderUpdates(_ monitor: Monitor) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let hero = NSStackView.horizontal(spacing: 16)
        hero.alignment = .centerY
        let text = NSStackView.vertical(spacing: 4, alignment: .leading)
        text.addArrangedSubview(makeLabel("Nora Desktop \(version)", font: Theme.rounded(22, .bold)))
        let status = makeLabel("", font: Theme.text(13), color: Theme.textDim)
        live.append((status, { _ in Updater.shared.statusText }))
        text.addArrangedSubview(status)
        hero.addArrangedSubview(text)
        hero.addArrangedSubview(NSView())
        hero.addArrangedSubview(makePillButton("Проверить обновления", symbol: "arrow.clockwise", style: .accent,
                                               height: 32, target: self, action: #selector(checkUpdates)))
        add(hero, spacing: 18)
        hero.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true

        let toggle = ToggleRow(title: "Проверять автоматически",
                               subtitle: "Раз в час смотрит iCloud Drive → Nora → Обновления",
                               symbol: "sparkles", isOn: monitor.autoUpdateChecks) { on in
            Monitor.shared.autoUpdateChecks = on
            Updater.shared.setAutomaticallyChecks(on)
            Monitor.shared.toast(on ? "Автообновление включено" : "Автообновление выключено")
        }
        let install = ToggleRow(title: "Ставить обновления сама",
                                subtitle: "Нора ставит новую версию и перезапускается. Настройки сохраняются",
                                symbol: "arrow.down.app", isOn: monitor.autoUpdateInstall) { on in
            Monitor.shared.autoUpdateInstall = on
            Monitor.shared.toast(on ? "Нора будет обновляться сама" : "Нора только сообщит о новой версии")
        }
        addFull(groupBox([toggle, install]), spacing: 0)
        defer {
            // Авторы — под сведениями о версии.
            let authors = CardView(title: "Авторы", symbol: "person.2")
            authors.content.addArrangedSubview(makeLabel("© 2026 P1dorastka, ye_rocky", font: Theme.text(15, .medium)))
            authors.content.addArrangedSubview(makeLabel("P1dorastka — код, ye_rocky — дизайн",
                                                         font: Theme.text(12.5), color: Theme.textDim))
            body.setCustomSpacing(18, after: body.arrangedSubviews.last ?? body)
            addFull(authors, spacing: 0)
        }
        add(makeFlowLabel("Каждая сборка сама выкладывается в iCloud Drive → Nora → Обновления. "
                          + "Нора проверяет подпись образа и ставит только подлинные версии.",
                          font: Theme.text(11.5), color: Theme.textMuted), spacing: 10)
        body.arrangedSubviews.last?.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
    }

    /// Копия настроек: когда сохранялась, синхронизация через iCloud, экспорт и импорт.
    // MARK: API-ключи

    private static let guideTopics: [(title: String, detail: String, action: String, destination: String)] = [
            ("Подключить ИИ", "Где получить ключ Claude, OpenAI или Gemini, куда его вставить и что проверить при ошибке.",
             "ИИ и API-ключи", "device:keys"),
            ("Быстрый старт без ключа", "Откройте «Ассистент», выберите пример и нажмите Enter. Попробуйте «Который час», «Таймер на 5 минут» или «Запиши заметку купить молоко».",
             "Открыть ассистент", "screen:9"),
            ("Голос и разрешения macOS", "При первом голосовом вводе Нора попросит доступ к микрофону и распознаванию речи. Их можно включить в «Системные настройки» → «Конфиденциальность и безопасность» → «Микрофон» или «Распознавание речи».",
             "Настройки голоса", "settings:Голос"),
            ("Микрофон не слышит или Нора молчит", "В настройках ассистента нажмите «Доступ…» и проверьте разрешения. Если индикатор сигнала не движется, проверьте выбранный вход в настройках звука macOS. Если текст ответа есть, проверьте «Отвечать голосом» и громкость Норы.",
             "Открыть ассистент", "screen:9"),
            ("Telegram и управление с телефона", "Создайте бота через @BotFather командой /newbot. В настройках Telegram в Норе вставьте токен, затем отправьте своему боту команду /start с кодом из Норы. Там же находятся настройки шлюза и бота пробуждения.",
             "Настройки Telegram", "settings:Telegram"),
            ("Бот Telegram не отвечает", "Проверьте, подключён ли личный чат, и нажмите «Отправить проверку» в настройках Telegram. Для прямого бота Нора должна быть запущена на Mac. Для шлюза проверьте его адрес и доступность.",
             "Проверить настройки Telegram", "settings:Telegram"),
            ("Действия ИИ на Mac", "В режиме «Действия» Нора может выполнять поручения на Mac. В настройках ИИ можно выбрать, когда она спросит подтверждение. Если macOS попросит доступ к файлам или управление приложением, проверьте, нужен ли он для поручения.",
             "Настройки ИИ", "settings:ИИ"),
            ("История чатов и память", "Старые разговоры находятся в «Ассистент» → «История». Для удаления разговора щёлкните по нему правой кнопкой и выберите «Удалить». Факты, которые запомнила Нора, можно посмотреть в разделе «Память».",
             "Открыть память", "screen:8"),
            ("Команды, сценарии и расписание", "Команда открывает сайт или приложение одной фразой. В «Сценариях» можно собрать несколько шагов. Для действий по времени и ежедневных сводок откройте настройки расписания.",
             "Настройки расписания", "settings:Расписание"),
            ("Google AI Studio и аватар", "Студия находится в «Расширениях». Вход в Google AI Studio и API-ключ Gemini настраиваются отдельно. Там же можно выбрать аватар рабочего стола.",
             "Открыть расширения", "screen:16"),
            ("Музыка и импорт плейлистов", "Импорт находится в разделе «Музыка». Если Нора не видит трек в Apple Music или Spotify, проверьте, запущен ли плеер и разрешено ли Норе управлять им в настройках macOS.",
             "Открыть музыку", "screen:1"),
            ("Копия настроек и iCloud", "В «Синхронизации» можно сохранить настройки, перенести их на другой Mac или восстановить из копии. Ключи сервисов нужно подключить на новом Mac отдельно.",
             "Синхронизация", "device:sync"),
            ("Раздел пропал из меню", "Включите его в «Устройство» → «Разделы меню». Если слева видны только значки, разверните панель кнопкой в её нижнем углу.",
             "Разделы меню", "device:sidebar"),
            ("Обновления и версия Норы", "В «Обновлениях» можно проверить версию Норы и запустить ручную проверку. В «Что нового» перечислены изменения в каждом выпуске.",
             "Обновления", "device:updates"),
    ]

    private func renderGuide() {
        let search = CenteredSearchField()
        configurePanelSearch(search, placeholder: "Поиск по справке", target: self,
                             action: #selector(filterGuide(_:)))
        search.focusRingType = .default
        search.setAccessibilityLabel("Поиск по справке")
        addFull(search, spacing: 18)

        let results = NSStackView.vertical(spacing: 0, alignment: .leading)
        guideResults = results
        addFull(results, spacing: 0)
        filterGuide(search)
    }

    @objc private func filterGuide(_ sender: NSSearchField) {
        guard let guideResults else { return }
        let terms = sender.stringValue.split(whereSeparator: \.isWhitespace)
        guideResults.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for topic in Self.guideTopics {
            let text = "\(topic.title) \(topic.detail) \(topic.action)"
            guard terms.allSatisfy({
                text.range(of: String($0), options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }) else { continue }
            addHelpBlock(topic.title, detail: topic.detail, action: topic.action,
                         destination: topic.destination, in: guideResults)
        }
        if guideResults.arrangedSubviews.isEmpty {
            let empty = makeFlowLabel("Ничего не найдено. Попробуйте «микрофон», «Telegram» или «ключ».",
                                      font: Theme.text(13), color: Theme.textDim)
            guideResults.addArrangedSubview(empty)
            empty.widthAnchor.constraint(equalTo: guideResults.widthAnchor).isActive = true
        }
    }

    private func addHelpBlock(_ title: String, detail: String, action: String? = nil, destination: String? = nil,
                              in container: NSStackView? = nil) {
        let stack = container ?? body
        let heading = makeFlowLabel(title, font: Theme.text(15, .semibold))
        let description = makeFlowLabel(detail, font: Theme.text(13), color: Theme.textDim)
        for (view, spacing) in [(heading, CGFloat(5)), (description, action == nil ? 18 : 8)] {
            stack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            stack.setCustomSpacing(spacing, after: view)
        }
        if let action, let destination {
            let button = makePillButton(action, height: 28, target: self, action: #selector(openHelpDestination(_:)))
            button.identifier = NSUserInterfaceItemIdentifier(destination)
            stack.addArrangedSubview(button)
            stack.setCustomSpacing(20, after: button)
        }
    }

    @objc private func openHelpDestination(_ sender: NSButton) {
        guard let parts = sender.identifier?.rawValue.split(separator: ":", maxSplits: 1), parts.count == 2 else { return }
        let destination = String(parts[1])
        switch parts[0] {
        case "device":
            if let section = Section(rawValue: destination) { select(section) }
        case "settings": SettingsWindow.shared.show(tab: destination)
        case "screen":
            if let index = Int(destination) { NotificationCenter.default.post(name: .noraOpenScreen, object: index) }
        case "https":
            if let url = URL(string: "https:" + destination) { NSWorkspace.shared.open(url) }
        default: break
        }
    }

    /// Все ключи Норы в одном месте: встроенные (Claude, Яндекс SpeechKit, вход) и любые свои API.
    private func renderKeys() {
        addFull(makeFlowLabel("Ключ нужен для диалога через облачную модель. Таймеры, заметки и другие локальные команды работают сразу.", font: Theme.text(13), color: Theme.textDim), spacing: 16)
        let claude = AIProviders.ready
        let speech = Monitor.shared.cloudVoiceReady
        let builtIn: [(String, String, String, Bool, Selector)] = [
            ("ИИ-помощник", "sparkles", claude ? AIProviders.current.title : "Claude, OpenAI, Gemini, DeepSeek, локальная модель…",
             claude, #selector(editAIModel)),
            ("Яндекс SpeechKit", "waveform", "облачные голоса Яндекса", speech, #selector(editSpeechKey)),
        ]
        var rows: [NSView] = []
        for (title, symbol, note, ready, action) in builtIn {
            rows.append(keyRow(title: title, symbol: symbol, detail: ready ? "подключено · " + note : note,
                               ok: ready, buttons: [makePillButton(ready ? "Настроить…" : "Подключить…", height: 28,
                                                                   target: self, action: action)]))
        }
        addFull(groupBox(rows), spacing: 18)

        add(makeLabel("Где взять ключ", font: Theme.text(18, .semibold)), spacing: 10)
        addHelpBlock("Claude", detail: "В Claude Console откройте API Keys, нажмите Create key и скопируйте ключ.",
                     action: "Открыть Claude Console", destination: "https://platform.claude.com/settings/keys")
        addHelpBlock("OpenAI", detail: "На OpenAI Platform выберите проект, откройте API Keys и нажмите Create new secret key.",
                     action: "Открыть OpenAI Platform", destination: "https://platform.openai.com/api-keys")
        addHelpBlock("Google Gemini", detail: "В Google AI Studio откройте API keys, выберите проект и скопируйте ключ или создайте новый.",
                     action: "Открыть Google AI Studio", destination: "https://aistudio.google.com/apikey")
        addHelpBlock("Другие модели и локальный Ollama", detail: "Нажмите «Подключить…», выберите сервис и нажмите «Где взять ключ». Для Ollama запустите модель на Mac и выберите её в Норе. Для локального Ollama ключ обычно не нужен.")
        addHelpBlock("Куда вставить ключ", detail: "В строке «ИИ-помощник» нажмите «Подключить…», выберите своего провайдера, вставьте ключ в поле и сохраните. Потом отправьте короткое сообщение в «Ассистенте», чтобы проверить подключение.")
        addHelpBlock("Если модель не отвечает", detail: "Проверьте, совпадает ли сервис с вашим ключом, доступна ли выбранная модель и есть ли лимит или баланс API. У Claude и OpenAI оплата API управляется отдельно от подписки на веб-чат. Вставляйте ключ только в поле настроек.")
        addHelpBlock("Яндекс SpeechKit", detail: "Для облачного голоса нужны API-ключ сервисного аккаунта с правом синтеза речи и ID каталога Yandex Cloud. Вставьте оба значения в строке «Яндекс SpeechKit».",
                     action: "Инструкция Yandex Cloud", destination: "https://yandex.cloud/en/docs/tutorials/serverless/speechkit-integrarion-via-agi-gw")

        let head = NSStackView.horizontal(spacing: 8)
        head.alignment = .centerY
        head.addArrangedSubview(makeCapsLabel("Свои API", size: 10.5))
        head.addArrangedSubview(NSView())
        head.addArrangedSubview(makePillButton("Подключить API", symbol: "plus", style: .accent, height: 30,
                                               target: self, action: #selector(addApi)))
        addFull(head, spacing: 8)
        let list = ApiKeyStore.all
        if list.isEmpty {
            add(makeFlowLabel("Здесь можно подключить сторонний сервис для вызова из Норы, например OpenWeather, GitHub или Notion.",
                              font: Theme.text(12), color: Theme.textMuted), spacing: 0)
            body.arrangedSubviews.last?.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
            return
        }
        rows = list.map { connection in
            let test = makePillButton("Проверить", symbol: "bolt.horizontal", height: 28, target: self, action: #selector(testApi(_:)))
            let edit = makeCircleButton("pencil", diameter: 28, title: "Изменить", target: self, action: #selector(editApi(_:)))
            let remove = makeCircleButton("trash", diameter: 28, title: "Удалить", tint: Theme.bad, style: .danger,
                                          target: self, action: #selector(removeApi(_:)))
            for button in [test, edit, remove] { button.identifier = NSUserInterfaceItemIdentifier(connection.id) }
            let host = URL(string: connection.baseURL.replacingOccurrences(of: "{key}", with: "x"))?.host ?? connection.baseURL
            return keyRow(title: connection.name, symbol: "network", detail: "\(host) · \(ApiKeyStore.masked(connection.id))",
                          ok: ApiKeyStore.secret(connection.id) != nil, buttons: [test, edit, remove])
        }
        addFull(groupBox(rows), spacing: 0)
    }

    private func keyRow(title: String, symbol: String, detail: String, ok: Bool, buttons: [NSView]) -> NSView {
        let row = NSStackView.horizontal(spacing: 12)
        row.alignment = .centerY
        row.edgeInsets = NSEdgeInsets(top: 10, left: 0, bottom: 10, right: 0)
        row.addArrangedSubview(makeSymbol(symbol, size: 15, weight: .semibold, color: ok ? Theme.good : Theme.textMuted))
        let text = NSStackView.vertical(spacing: 2, alignment: .leading)
        text.addArrangedSubview(makeLabel(title, font: Theme.text(14, .semibold)))
        let line = makeLabel(detail, font: Theme.mono(11.5), color: Theme.textMuted)
        line.lineBreakMode = .byTruncatingTail
        line.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        text.addArrangedSubview(line)
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        row.addArrangedSubview(text)
        row.addArrangedSubview(NSView())
        for button in buttons { row.addArrangedSubview(button) }
        return row
    }

    @objc private func editAIModel() {
        AIProviders.showSettings { [weak self] in self?.render(Monitor.shared) }
    }

    @objc private func editSpeechKey() {
        let alert = NSAlert()
        alert.messageText = "Яндекс SpeechKit"
        alert.informativeText = "API-ключ и ID каталога Yandex Cloud с доступом к SpeechKit."
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 56))
        let key = NSSecureTextField(frame: NSRect(x: 0, y: 32, width: 320, height: 24))
        key.placeholderString = "API-ключ"
        let folder = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        folder.placeholderString = "ID каталога (folder id)"
        box.addSubview(key)
        box.addSubview(folder)
        alert.accessoryView = box
        alert.addButton(withTitle: "Сохранить")
        alert.addButton(withTitle: "Отмена")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Monitor.shared.toast(Monitor.shared.saveSpeechkitCredentials(apiKey: key.stringValue, folder: folder.stringValue))
        render(Monitor.shared)
    }


    /// «Подключить API»: просто вставить ключ — Нора сама поймёт сервис и проверит.
    @objc private func addApi() {
        KeyPaste.show(manual: { [weak self] key in self?.apiEditor(nil, key: key) },
                      done: { [weak self] in self?.render(Monitor.shared) })
    }

    @objc private func editApi(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, let connection = ApiKeyStore.all.first(where: { $0.id == id }) else { return }
        apiEditor(connection)
    }

    @objc private func testApi(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, let connection = ApiKeyStore.all.first(where: { $0.id == id }) else { return }
        Monitor.shared.toast("Проверяю «\(connection.name)»…")
        ApiKeyStore.test(connection) { Monitor.shared.toast($0) }
    }

    @objc private func removeApi(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, let connection = ApiKeyStore.all.first(where: { $0.id == id }) else { return }
        let alert = NSAlert()
        alert.messageText = "Отключить «\(connection.name)»?"
        alert.informativeText = "Ключ удалится из связки ключей, помощник перестанет обращаться к этому API."
        alert.addButton(withTitle: "Отключить")
        alert.addButton(withTitle: "Отмена")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        ApiKeyStore.remove(id)
        render(Monitor.shared)
    }

    /// Окно подключения API: шаблон, название, адрес, способ передачи ключа, ключ и заметка для Норы.
    private func apiEditor(_ existing: ApiConnection?, key prefill: String = "") {
        let alert = NSAlert()
        alert.messageText = existing == nil ? "Подключить API" : "API «\(existing!.name)»"
        alert.informativeText = "Ключ хранится в защищённом файле ~/.nora/secrets.json. В адресе можно указать {key}, если ключ входит в адрес "
            + "(как у Telegram-бота). Заметка подскажет Норе, что умеет API."
        let width: CGFloat = 380
        // Поля сверху вниз; высота окна считается по ним, чтобы ничего не наезжало.
        let heights: [CGFloat] = [26, 24, 24, 26, 24, 24, 44]
        let total = heights.reduce(0, +) + CGFloat(heights.count - 1) * 8
        let box = NSView(frame: NSRect(x: 0, y: 0, width: width, height: total))
        var y = total
        func next(_ height: CGFloat = 24) -> NSRect {
            y -= height
            defer { y -= 8 }
            return NSRect(x: 0, y: y, width: width, height: height)
        }
        let template = NSPopUpButton(frame: next(26))
        template.addItems(withTitles: ApiKeyStore.templates.map { "Шаблон: \($0.title)" })
        let name = NSTextField(frame: next()); name.placeholderString = "Название, например «Погода»"
        let url = NSTextField(frame: next()); url.placeholderString = "Адрес API: https://api.example.com/v1"
        let auth = NSPopUpButton(frame: next(26))
        auth.addItems(withTitles: ApiConnection.Auth.allCases.map(\.title))
        let field = NSTextField(frame: next()); field.placeholderString = "Имя заголовка или параметра (X-API-Key, appid)"
        let key = NSSecureTextField(frame: next())
        key.placeholderString = existing == nil ? "Ключ" : "Новый ключ (пустое поле оставит \(ApiKeyStore.masked(existing!.id)))"
        let note = NSTextField(frame: next(44)); note.placeholderString = "Что умеет API, подсказка для Норы (необязательно)"
        key.stringValue = prefill
        for view in [template, name, url, auth, field, key, note] as [NSView] { box.addSubview(view) }
        if let existing {
            template.isHidden = true
            name.stringValue = existing.name
            url.stringValue = existing.baseURL
            auth.selectItem(at: ApiConnection.Auth.allCases.firstIndex(of: existing.auth) ?? 0)
            field.stringValue = existing.field
            note.stringValue = existing.note
        }
        let filler = TemplateFiller { index in
            let item = ApiKeyStore.templates[index]
            if index > 0 { name.stringValue = item.title }
            url.stringValue = item.url
            auth.selectItem(at: ApiConnection.Auth.allCases.firstIndex(of: item.auth) ?? 0)
            field.stringValue = item.field
            note.stringValue = item.note
        }
        template.target = filler
        template.action = #selector(TemplateFiller.changed(_:))
        alert.accessoryView = box
        alert.addButton(withTitle: existing == nil ? "Подключить" : "Сохранить")
        alert.addButton(withTitle: "Отмена")
        alert.window.initialFirstResponder = name
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        withExtendedLifetime(filler) {}

        let title = name.stringValue.trimmingCharacters(in: .whitespaces)
        let address = url.stringValue.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty, URL(string: address.replacingOccurrences(of: "{key}", with: "x"))?.host != nil else {
            Monitor.shared.toast("Нужны название и адрес вида https://api.example.com")
            return
        }
        guard existing != nil || !key.stringValue.isEmpty else {
            Monitor.shared.toast("Вставьте ключ API")
            return
        }
        let connection = ApiConnection(id: existing?.id ?? UUID().uuidString, name: title, baseURL: address,
                                       auth: ApiConnection.Auth.allCases[max(0, auth.indexOfSelectedItem)],
                                       field: field.stringValue.trimmingCharacters(in: .whitespaces),
                                       note: note.stringValue.trimmingCharacters(in: .whitespaces),
                                       added: existing?.added ?? Date())
        ApiKeyStore.save(connection, key: key.stringValue)
        Monitor.shared.toast("«\(title)» подключено, проверяю…")
        ApiKeyStore.test(connection) { Monitor.shared.toast($0) }
        render(Monitor.shared)
    }

    private func renderSync() {
        add(makeFlowLabel("Нора сама сохраняет копию всех настроек: заметок, дел, плейлистов, оформления и голоса. "
                          + "После обновления или переустановки они вернутся сами.",
                          font: Theme.text(12.5, .medium), color: Theme.textDim), spacing: 16)
        body.arrangedSubviews.last?.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true

        let rows: [(String, (Monitor) -> String)] = [
            ("Последняя копия", { _ in SettingsSync.lastSaved.map { friendlyDate($0) } ?? "ещё не сохранялась" }),
            ("Параметров в копии", { _ in "\(SettingsSync.currentSettings().count)" }),
            ("Где лежит", { _ in SettingsSync.syncEnabled && SettingsSync.iCloudFolder != nil
                ? "на этом Mac и в iCloud Drive" : "на этом Mac" }),
        ]
        addGroup(rows)
        body.setCustomSpacing(14, after: body.arrangedSubviews.last ?? body)

        let cloud = SettingsSync.iCloudFolder != nil
        let toggle = ToggleRow(title: "Синхронизировать через iCloud Drive",
                               subtitle: cloud ? "Настройки появятся у Норы на другом вашем Mac"
                                               : "iCloud Drive на этом Mac не включён",
                               symbol: "icloud", isOn: SettingsSync.syncEnabled) { on in
            SettingsSync.syncEnabled = on
            Monitor.shared.toast(on ? "Синхронизация включена" : "Синхронизация выключена")
        }
        toggle.toggle.isEnabled = cloud
        addFull(groupBox([toggle]), spacing: 16)

        let buttons = NSStackView.horizontal(spacing: 8)
        buttons.addArrangedSubview(makePillButton("Сохранить сейчас", symbol: "square.and.arrow.down", style: .accent,
                                                  height: 32, target: self, action: #selector(saveSettings)))
        buttons.addArrangedSubview(makePillButton("Восстановить…", symbol: "clock.arrow.circlepath", height: 32,
                                                  target: self, action: #selector(restoreSettings)))
        buttons.addArrangedSubview(makePillButton("Экспорт…", symbol: "square.and.arrow.up", height: 32,
                                                  target: self, action: #selector(exportSettings)))
        buttons.addArrangedSubview(makePillButton("Импорт…", symbol: "tray.and.arrow.down", height: 32,
                                                  target: self, action: #selector(importSettings)))
        add(buttons, spacing: 16)
        add(makeFlowLabel("Ключ Claude хранится отдельно, в защищённом файле ~/.nora/secrets.json, и в копию не попадает. "
                          + "Голоса Silero и Piper лежат в папке ~/.nora.",
                          font: Theme.text(11.5), color: Theme.textMuted), spacing: 0)
        body.arrangedSubviews.last?.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
    }

    @objc private func saveSettings() {
        let count = SettingsSync.save()
        Monitor.shared.toast(count > 0 ? "Сохранено параметров: \(count)" : "Не получилось сохранить копию")
        render(Monitor.shared)
    }

    @objc private func restoreSettings() {
        let local = SettingsSync.read(SettingsSync.localURL)
        let cloud = SettingsSync.iCloudURL.flatMap(SettingsSync.read)
        guard let backup = [local, cloud].compactMap({ $0 }).max(by: { $0.savedAt < $1.savedAt }) else {
            Monitor.shared.toast("Копии настроек пока нет")
            return
        }
        confirmAndApply(backup, source: "копию от \(friendlyDate(backup.savedAt).lowercased())")
    }

    @objc private func exportSettings() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Настройки Норы.plist"
        panel.allowedContentTypes = [.propertyList]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let count = SettingsSync.save(to: url)
        Monitor.shared.toast(count > 0 ? "Настройки сохранены в файл" : "Не получилось сохранить файл")
    }

    @objc private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.propertyList]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let backup = SettingsSync.read(url) else {
            Monitor.shared.toast("Это не файл настроек Норы")
            return
        }
        confirmAndApply(backup, source: "файл «\(url.lastPathComponent)»")
    }

    /// Восстановление заменяет текущие настройки — спрашиваем и перезапускаем Нору.
    private func confirmAndApply(_ backup: SettingsSync.Backup, source: String) {
        let alert = NSAlert()
        alert.messageText = "Восстановить настройки?"
        alert.informativeText = "Нора возьмёт \(source) (\(backup.host), версия \(backup.version)) — "
            + "\(backup.settings.count) параметров. Текущие настройки заменятся, Нора перезапустится."
        alert.addButton(withTitle: "Восстановить")
        alert.addButton(withTitle: "Отмена")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        SettingsSync.save(to: SettingsSync.localURL.deletingLastPathComponent()
            .appendingPathComponent("settings-before-restore.plist"))
        SettingsSync.apply(backup)
        SettingsSync.relaunch()
    }

    private func renderSidebarSections() {
        let hint = makeLabel("Какие разделы показывать в боковом меню. Скрытые остаются на месте и возвращаются переключателем.",
                             font: Theme.text(12.5, .medium), color: Theme.textDim)
        hint.lineBreakMode = .byWordWrapping
        hint.maximumNumberOfLines = 0
        hint.cell?.wraps = true
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        add(hint, spacing: 14)
        var toggles: [NSView] = []
        for item in kAllSections {
            toggles.append(ToggleRow(title: item.title, symbol: item.symbol,
                                     isOn: Monitor.shared.isSectionEnabled(item.screen)) { on in
                Monitor.shared.setSectionEnabled(item.screen, on)
            })
        }
        addFull(groupBox(toggles), spacing: 0)
    }

    private func renderPower() {
        let allow = ToggleRow(title: "Разрешить опасные действия",
                              subtitle: "Без этого кнопки ниже только предупреждают",
                              symbol: "exclamationmark.shield", isOn: Monitor.shared.allowDangerous,
                              tint: Theme.warn) { [weak self] on in
            Monitor.shared.allowDangerous = on
            self?.refreshPowerButtons(on)
        }
        addFull(groupBox([allow]), spacing: 18)

        let buttons = NSStackView.horizontal(spacing: 10)
        buttons.distribution = .fillEqually
        for (title, symbol, style, action) in [
            ("Выйти из системы", "person.crop.circle.badge.xmark", PillStyle.plain, #selector(logOut)),
            ("Перезагрузить", "arrow.clockwise", PillStyle.danger, #selector(restart)),
            ("Выключить", "power", PillStyle.danger, #selector(shutDown)),
        ] {
            let button = makePillButton(title, symbol: symbol, style: style, height: 40, target: self, action: action)
            buttons.addArrangedSubview(button)
            powerButtons.append(button)
        }
        add(buttons, spacing: 12)
        buttons.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        add(powerNote, spacing: 0)
        powerNote.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        refreshPowerButtons(Monitor.shared.allowDangerous)
    }

    // MARK: Детали

    private func add(_ view: NSView, spacing: CGFloat) {
        body.addArrangedSubview(view)
        body.setCustomSpacing(spacing, after: view)
    }

    /// Блок во всю ширину панели.
    private func addFull(_ view: NSView, spacing: CGFloat) {
        add(view, spacing: spacing)
        view.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
    }

    /// Группа строк «подпись — значение» на общей подложке, как в настройках.
    private func addGroup(_ rows: [(String, (Monitor) -> String)]) {
        var views: [NSView] = []
        for (title, value) in rows {
            let line = NSStackView.horizontal(spacing: 10)
            line.edgeInsets = NSEdgeInsets(top: 10, left: 0, bottom: 10, right: 0)
            line.addArrangedSubview(makeLabel(title, font: Theme.text(13.5), color: Theme.textDim))
            line.addArrangedSubview(NSView())
            let label = makeLabel("", font: Theme.mono(13.5, .medium))
            live.append((label, value))
            line.addArrangedSubview(label)
            views.append(line)
        }
        addFull(groupBox(views), spacing: 0)
    }

    private func groupBox(_ rows: [NSView]) -> NSView {
        let box = NSStackView.vertical(spacing: 0, alignment: .leading)
        box.wantsLayer = true
        box.layer?.cornerRadius = 12
        box.layer?.backgroundColor = Theme.veil(0.05).cgColor
        box.edgeInsets = NSEdgeInsets(top: 4, left: 16, bottom: 4, right: 16)
        for (index, row) in rows.enumerated() {
            box.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: box.widthAnchor, constant: -32).isActive = true
            if index < rows.count - 1 {
                let divider = makeDivider()
                box.addArrangedSubview(divider)
                divider.widthAnchor.constraint(equalTo: box.widthAnchor, constant: -32).isActive = true
            }
        }
        return box
    }

    // MARK: Действия

    @objc private func selectFromSidebar(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let section = Section(rawValue: raw) else { return }
        select(section)
    }

    private func select(_ item: Section) {
        guard section != item else { return }
        section = item
        UserDefaults.standard.set(item.rawValue, forKey: "nora_device_section")
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.render(Monitor.shared)
            self.document?.enclosingScrollView?.contentView.scroll(to: .zero)
        }
    }

    private static func activate(bundle: String, name: String) {
        guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundle })
            ?? NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == name }) else {
            Monitor.shared.toast("Не смогла открыть «\(name)»")
            return
        }
        _ = app.activate(options: [.activateAllWindows])
    }

    @objc private func revealRecent(_ sender: NSButton) {
        guard let path = sender.identifier?.rawValue else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    @objc private func checkUpdates() {
        Updater.shared.checkNow()
    }

    private func refreshPowerButtons(_ enabled: Bool) {
        for button in powerButtons {
            button.isEnabled = enabled
            button.alphaValue = enabled ? 1.0 : 0.45
        }
        powerNote.stringValue = enabled
            ? "Действия выполняются по-настоящему, но Нора всё равно спросит подтверждение."
            : "Сейчас кнопки только показывают предупреждение. Включите переключатель выше, чтобы они работали."
    }

    private func confirm(_ title: String, _ text: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.alertStyle = .critical
        alert.addButton(withTitle: "Отмена")
        alert.addButton(withTitle: "Продолжить")
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func dangerous(_ title: String, _ message: String, script: String) {
        guard Monitor.shared.allowDangerous else {
            powerNote.stringValue = "Включите «Разрешить опасные действия», чтобы выполнить."
            return
        }
        guard confirm(title, message) else { return }
        Monitor.shared.logCommand(title)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", "tell application \"System Events\" to \(script)"]
        try? process.run()
    }

    @objc private func logOut() {
        dangerous("Выйти из системы?", "Текущая сессия пользователя будет завершена.", script: "log out")
    }

    @objc private func restart() {
        dangerous("Перезагрузить компьютер?", "macOS перезагрузится. Несохранённые данные будут потеряны.",
                  script: "restart")
    }

    @objc private func shutDown() {
        dangerous("Выключить компьютер?", "macOS завершит работу. Включить обратно придётся кнопкой.",
                  script: "shut down")
    }
}


/// Выбор шаблона в окне подключения API заполняет поля.
private final class TemplateFiller: NSObject {
    let fill: (Int) -> Void
    init(_ fill: @escaping (Int) -> Void) { self.fill = fill }
    @objc func changed(_ sender: NSPopUpButton) { fill(sender.indexOfSelectedItem) }
}


extension Notification.Name {
    /// Открыть раздел «Устройства» по имени (object — rawValue раздела).
    static let noraDeviceSection = Notification.Name("noraDeviceSection")
}

import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Настройки Норы

/// Settings content shared by the main window and search navigation.
/// Открывается нажатием на имя внизу боковой панели.
@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {

    static let shared = SettingsWindow()
    private weak var embeddedHost: NSView?
    private var window: NSWindow? { embeddedHost?.window }
    private weak var quietModeRow: ToggleRow?

    func show() {
        reloadEmbeddedContent()
        NotificationCenter.default.post(name: .noraOpenScreen, object: 21)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        Localizer.shared.applyEverywhere()
    }

    private let notifications = NotificationSubscriptions()
    private var observing = false

    func makeEmbeddedContent() -> NSView {
        if !observing {
            observing = true
            notifications.observe(.noraLanguageChanged) { [weak self] in
                if self?.window?.isVisible == true { self?.show() }
            }
            notifications.observe(.noraQuietChanged) { [weak self] in
                self?.refreshQuietMode()
            }
            // Сменили аватар или имя (в окне выбора аватара) — профиль в настройках обновляется сам.
            notifications.observe(.noraProfileChanged) { [weak self] in
                guard let self, self.window?.isVisible == true else { return }
                self.reloadEmbeddedContent()
            }
        }
        let host = NSView()
        host.translatesAutoresizingMaskIntoConstraints = false
        embeddedHost = host
        reloadEmbeddedContent()
        return host
    }

    private func reloadEmbeddedContent() {
        guard let host = embeddedHost else { return }
        host.subviews.forEach { $0.removeFromSuperview() }
        let content = build()
        host.addSubview(content)
        content.pin(to: host)
        Localizer.shared.applyEverywhere()
    }

    // MARK: Содержимое

    /// Вкладки настроек: название, значок и разделы, которые в неё входят.
    static let tabs: [(title: String, symbol: String, sections: [String])] = [
        ("Профиль", "person.crop.circle", ["Профиль"]),
        ("Защита", "lock", ["Защита"]),
        ("Язык", "globe", ["Язык"]),
        ("Нора", "sparkles", ["Характер", "Нора на экране", "Сочетания клавиш"]),
        ("Голос", "speaker.wave.2", ["Голос", "Распознавание"]),
        ("ИИ", "brain.head.profile", ["ИИ-помощник"]),
        ("Музыка", "music.note", ["Музыка", "Переходы между треками", "Команды музыки"]),
        ("Оформление", "paintpalette", ["Оформление"]),
        ("Обновления", "arrow.down.app", ["Обновления"]),
        ("Telegram", "paperplane", ["Telegram"]),
        ("Сервер", "server.rack", ["Сервер Норы"]),
        ("Расписание", "calendar.badge.clock", ["Задачи по расписанию", "Фокус"]),
        ("Помощь", "questionmark.circle", ["Как устроена Нора", "Поддержка"]),
    ]

    /// Открытая вкладка — запоминается.
    /// Вкладка, которую собирают для поиска, — выбор человека при этом не трогаем.
    private var indexingTab: String?
    private weak var whisperStatusLabel: NSTextField?
    private weak var whisperProgressBar: NSProgressIndicator?
    private weak var whisperDownloadButton: NSButton?
    /// Поля GigaAM: адрес движка и ключ. Движок необязательный — без него
    /// Нора уточняет фразу через Whisper или остаётся на распознавании Apple.
    private let gigaamURLField = NSTextField()
    private let gigaamKeyField = NSSecureTextField()
    private weak var gigaamStatusLabel: NSTextField?
    private weak var actionConfirmationPopup: NSPopUpButton?

    func refreshActionConfirmation(_ monitor: Monitor) {
        if let popup = actionConfirmationPopup, popup.indexOfSelectedItem != monitor.agentConfirmMode.rawValue {
            popup.selectItem(at: monitor.agentConfirmMode.rawValue)
        }
    }

    struct SearchEntry {
        let tab: String
        let section: String?
        let symbol: String
        let text: String
    }

    /// Храним исходные строки и ID раздела. Перевод применяется в момент поиска.
    static func searchEntries() -> [SearchEntry] {
        if let cached = searchCache { return cached }
        let indexer = SettingsWindow()
        var entries: [SearchEntry] = []
        for item in tabs {
            entries.append(SearchEntry(tab: item.title, section: nil, symbol: item.symbol, text: item.title))
            for section in item.sections where section != item.title {
                entries.append(SearchEntry(tab: item.title, section: section, symbol: item.symbol, text: section))
            }
            // Профиль содержит личные данные. Для поиска достаточно названий его действий.
            if item.title == "Профиль" {
                for text in ["Имя", "Имя пользователя", "Фото профиля"] {
                    entries.append(SearchEntry(tab: item.title, section: nil, symbol: item.symbol, text: text))
                }
                continue
            }
            indexer.indexingTab = item.title
            let page = indexer.build()
            for group in page.subviews {
                guard let id = group.identifier?.rawValue, item.sections.contains(id) else { continue }
                var seen = Set([id, item.title])
                func walk(_ view: NSView) {
                    var texts: [String] = []
                    if let row = view as? ToggleRow, let label = row.toggle.accessibilityLabel() { texts.append(label) }
                    if let field = view as? NSTextField, !field.isEditable, !field.isSelectable { texts.append(field.stringValue) }
                    if let button = view as? NSButton, !(view is NSPopUpButton) { texts.append(button.title) }
                    for raw in texts {
                        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard text.count >= 2, text.count <= 60, !text.hasSuffix("."),
                              text.contains(where: \.isLetter), seen.insert(text).inserted else { continue }
                        entries.append(SearchEntry(tab: item.title, section: id, symbol: item.symbol, text: text))
                    }
                    view.subviews.forEach(walk)
                }
                walk(group)
            }
        }
        let explicit = [
            SearchEntry(tab: "Музыка", section: "Команды музыки", symbol: "music.note", text: "Голосом или текстом"),
            SearchEntry(tab: "Музыка", section: "Команды музыки", symbol: "music.note", text: "Куда открывать Яндекс Музыку"),
            SearchEntry(tab: "Голос", section: "Распознавание", symbol: "mic", text: "Whisper и GigaAM"),
        ]
        entries.append(contentsOf: explicit)
        searchCache = entries
        return entries
    }

    private static var searchCache: [SearchEntry]?

    static func searchRouteCheck() -> Bool {
        let index = searchEntries()
        let settings = SettingsWindow()
        let host = NSView()
        settings.embeddedHost = host
        for (tab, section) in [("Оформление", "Оформление"), ("Музыка", "Команды музыки"), ("Голос", "Распознавание")] {
            settings.indexingTab = tab
            settings.reloadEmbeddedContent()
            guard settings.sectionView(section) != nil,
                  index.contains(where: { $0.tab == tab && ($0.section == section || $0.text == section) }) else {
                return false
            }
        }
        return true
    }

    func sectionView(_ id: String) -> NSView? {
        embeddedHost?.subviews.first?.subviews.first { $0.identifier?.rawValue == id }
    }

    private func revealSection(_ id: String) {
        guard let section = sectionView(id) else { return }
        section.window?.layoutIfNeeded()
        section.scrollToVisible(section.bounds)
    }

    private var tab: String {
        get {
            if let indexingTab { return indexingTab }
            // Служебно: NORA_SETTINGS_TAB=<вкладка> — снимок нужной вкладки, не трогая выбор человека.
            if let forced = ProcessInfo.processInfo.environment["NORA_SETTINGS_TAB"] { return forced }
            return UserDefaults.standard.string(forKey: "nora_settings_tab").flatMap { t in Self.tabs.contains { $0.title == t } ? t : nil } ?? "Профиль"
        }
        set { UserDefaults.standard.set(newValue, forKey: "nora_settings_tab") }
    }

    /// Открыть сразу нужную вкладку.
    func show(tab: String) {
        NotificationCenter.default.post(name: .noraOpenScreen, object: 21, userInfo: ["settingsTab": tab])
        NSApp.activate(ignoringOtherApps: true)
    }

    var selectedTab: String { tab }

    func selectTab(_ title: String) {
        guard Self.tabs.contains(where: { $0.title == title }), title != tab else { return }
        tab = title
        reloadEmbeddedContent()
    }

    @objc private func jumpToSection(_ sender: NSButton) {
        if let section = sender.identifier?.rawValue { revealSection(section) }
    }

    private func build() -> NSView {
        let page = NSStackView.vertical(spacing: NoraUI.Space.section, alignment: .leading)
        let shown = Self.tabs.first { $0.title == tab } ?? Self.tabs[0]
        let translations = Localizer.shared
        let live = indexingTab == nil

        func attach(_ view: NSView) {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.setContentHuggingPriority(.defaultLow, for: .horizontal)
            view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            page.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: page.widthAnchor).isActive = true
        }

        if live {
            let categories = Self.tabs.map {
                SettingsWorkspaceToolbar.Category(id: $0.title, title: translations.translate($0.title), symbol: $0.symbol)
            }
            attach(SettingsToolbarHost(categories: categories, selected: shown.title) { [weak self] title in
                self?.show(tab: title)
            })

            if shown.title == "Профиль" {
                let profile = SettingsProfileCard(
                    name: Profile.name, handle: Profile.username == nil ? nil : Profile.handle, avatar: Profile.avatar,
                    editName: { [weak self] in self?.editName() },
                    editHandle: { [weak self] in self?.editUsername() },
                    editAvatar: { [weak self] in self?.pickAvatar() },
                    removeAvatar: { [weak self] in self?.removeAvatar() }
                )
                attach(NSHostingView(rootView: profile))
                return page
            }

            attach(NSHostingView(rootView: SettingsCategoryHeading(title: translations.translate(shown.title),
                                                                  symbol: shown.symbol)))
            if shown.sections.count > 1 {
                let jumps = FlowLayoutView()
                jumps.spacing = NoraUI.Space.small
                jumps.lineSpacing = NoraUI.Space.small
                jumps.setAccessibilityLabel("Быстрый переход к настройкам")
                jumps.setViews(shown.sections.map { section in
                    let button = makePillButton(translations.translate(section), style: .ghost, target: self,
                                                action: #selector(jumpToSection(_:)))
                    button.identifier = NSUserInterfaceItemIdentifier(section)
                    return button
                })
                attach(jumps)
            }
        }

        var including = false
        var sectionBody: NSStackView?

        func add(_ makeView: @autoclosure () -> NSView, after spacing: CGFloat = DesignSystem.Spacing.small) {
            guard including, let sectionBody else { return }
            let view = makeView()
            view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            sectionBody.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: sectionBody.widthAnchor).isActive = true
            sectionBody.setCustomSpacing(spacing, after: view)
        }

        func section(_ title: String) {
            including = shown.sections.contains(title)
            sectionBody = nil
            guard including else { return }

            let panel = makePanel(radius: NoraUI.Radius.card,
                                  fill: DesignSystem.surface.resolve(Theme.isLight))
            panel.identifier = NSUserInterfaceItemIdentifier(title)
            panel.layer?.borderWidth = DesignSystem.increasedContrast ? NoraUI.contrastFrameWidth : NoraUI.frameWidth
            panel.layer?.borderColor = (DesignSystem.increasedContrast ? Theme.text : Theme.hairline).cgColor
            let content = NSStackView.vertical(spacing: NoraUI.Space.small, alignment: .leading)
            panel.addSubview(content)
            let inset = NoraUI.Space.control
            content.pin(to: panel, insets: .init(top: inset, left: inset, bottom: inset, right: inset))
            attach(panel)
            sectionBody = content
            if !live || shown.sections.count > 1 {
                add(makeLabel(title, font: DesignSystem.Text.heading.font), after: NoraUI.Space.medium)
            }
        }

        // Профиль: имя и @username, как в Telegram. Входа в аккаунт нет — всё хранится на этом Mac.
        section("Профиль")
        // Аватар слева, имя и @username справа; щелчок по аватару — выбрать картинку.
        let picture = NSButton(title: "", target: self, action: #selector(pickAvatar))
        picture.isBordered = false
        picture.translatesAutoresizingMaskIntoConstraints = false
        picture.wantsLayer = true
        picture.layer?.cornerRadius = 28
        picture.layer?.masksToBounds = true
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.toolTip = "Сменить аватар"
        if let avatar = Profile.avatar {
            picture.image = avatar
        } else {
            picture.layer?.backgroundColor = Theme.accent.cgColor
            picture.attributedTitle = NSAttributedString(string: String(Profile.name.prefix(1)).uppercased(), attributes: [
                .font: Theme.rounded(22, .bold), .foregroundColor: NSColor.white])
        }
        NSLayoutConstraint.activate([picture.widthAnchor.constraint(equalToConstant: 56),
                                     picture.heightAnchor.constraint(equalToConstant: 56)])
        let names = NSStackView.vertical(spacing: 2, alignment: .leading)
        names.addArrangedSubview(makeLabel(Profile.name, font: Theme.text(15, .semibold)))
        names.addArrangedSubview(makeLabel(Profile.username == nil ? "Имя пользователя не выбрано" : Profile.handle,
                                           font: Theme.text(12.5), color: Profile.username == nil ? Theme.warn : Theme.textMuted))
        let card = NSStackView.horizontal(spacing: 14)
        card.alignment = .centerY
        card.addArrangedSubview(picture)
        card.addArrangedSubview(names)
        card.addArrangedSubview(NSView())
        add(card, after: 12)
        add(row([makePillButton(Profile.username == nil ? "Выбрать @имя…" : "Сменить @имя…", symbol: "at", height: 30,
                                target: self, action: #selector(editUsername)),
                 makePillButton("Имя…", symbol: "person.crop.circle", height: 30,
                                target: self, action: #selector(editName)),
                 makePillButton("Аватар…", symbol: "photo", height: 30,
                                target: self, action: #selector(pickAvatar))]
                + (Profile.avatar == nil ? [] : [makePillButton("Убрать аватар", symbol: "trash", height: 30,
                                                               target: self, action: #selector(removeAvatar))])))

        // Защита: открыть Нору можно только после Touch ID или пароля от Mac.
        section("Защита")
        add(ToggleRow(title: "Вход по паролю Apple", subtitle: "Нора открывается после проверки: \(AppLock.methodTitle). "
                      + "Пароль проверяет macOS, Нора его не видит",
                      symbol: "lock.fill", isOn: AppLock.enabled) { [weak self] on in
            AppLock.setEnabled(on) { _ in self?.show() }
        })
        let lockAfter = NSPopUpButton(frame: .zero, pullsDown: false)
        lockAfter.addItems(withTitles: AppLock.timeouts.map(\.title))
        lockAfter.selectItem(at: AppLock.timeouts.firstIndex { $0.seconds == AppLock.timeout } ?? AppLock.timeouts.count - 1)
        lockAfter.target = self
        lockAfter.action = #selector(lockTimeoutChanged(_:))
        lockAfter.isEnabled = AppLock.enabled
        let lockRow = NSStackView.horizontal(spacing: 10)
        lockRow.alignment = .centerY
        lockRow.addArrangedSubview(makeSymbol("timer", size: 13, color: Theme.textDim))
        lockRow.addArrangedSubview(makeLabel("Блокировать без дела через", font: Theme.text(13, .medium)))
        lockRow.addArrangedSubview(lockAfter)
        add(lockRow, after: 6)
        let lockNote = makeNote(AppLock.enabled
            ? "Нора закроется сама, если столько времени её не трогать или она в фоне. С «Никогда» Нора закрывается только при запуске и сне Mac."
            : "Сначала включите вход по паролю Apple.")
        lockNote.font = Theme.text(11.5)
        add(lockNote)
        add(row([makePillButton("Заблокировать сейчас", symbol: "lock", height: 30,
                                target: self, action: #selector(lockNow))]))
        add(ToggleRow(title: "История буфера обмена",
                      subtitle: "Локально хранит до \(ClipboardHistoryStore.shared.settings.maxItems) текстовых записей (\(ClipboardHistoryStore.shared.settings.retentionDays) дн.). Пароли и скрытые поля не сохраняются",
                      symbol: "doc.on.clipboard",
                      isOn: ClipboardHistoryStore.shared.settings.enabled) { [weak self] on in
            var s = ClipboardHistoryStore.shared.settings
            s.enabled = on
            ClipboardHistoryStore.shared.settings = s
            ClipboardHistoryWatcher.shared.refreshPolling()
            self?.show()
        })
        add(row([makePillButton("Открыть историю буфера…", symbol: "doc.on.clipboard", height: 30,
                                target: self, action: #selector(openClipboardHistory))]))

        // Язык интерфейса: русский, английский или свой.
        section("Язык")
        let languages = NSPopUpButton(frame: .zero, pullsDown: false)
        languages.translatesAutoresizingMaskIntoConstraints = false
        languages.addItems(withTitles: Localizer.shared.languages)
        languages.selectItem(withTitle: Localizer.shared.language)
        languages.target = self
        languages.action = #selector(pickLanguage(_:))
        // Названия языков не переводим — «English» остаётся «English».
        languages.menu?.items.forEach { $0.representedObject = $0.title }
        var languageButtons: [NSView] = [languages,
            makePillButton("Перевести под себя…", symbol: "character.cursor.ibeam", height: 30,
                           target: self, action: #selector(translateYourself))]
        if Localizer.shared.customLanguages.contains(Localizer.shared.language) {
            languageButtons.append(makePillButton("Удалить язык", symbol: "trash", height: 30,
                                                  target: self, action: #selector(deleteLanguage)))
        }
        add(row(languageButtons), after: 6)
        let languageNote = makeNote("В режиме «Перевести под себя» щёлкните по любому тексту в Норе и впишите свой вариант. "
                                    + "Потом сохраните перевод как язык со своим названием.")
        languageNote.font = Theme.text(11.5)
        add(languageNote, after: 8)

        section("Характер")
        add(ToggleRow(title: "Учитывать манеру общения", subtitle: "Локально запоминает только признаки общения и явные пожелания к стилю",
                      symbol: "sparkles", isOn: NoraCharacter.shared.enabled) { [weak self] on in
            NoraCharacter.shared.enabled = on
            self?.show()
        })
        let characterNote = makeNote(NoraCharacter.shared.enabled ? NoraCharacter.shared.summary : "Обучение и применение выключены.")
        characterNote.maximumNumberOfLines = 0
        add(characterNote, after: 8)
        add(makePillButton("Сбросить предпочтения…", symbol: "arrow.counterclockwise", height: 30,
                           target: self, action: #selector(resetCharacter)))

        // Нора на рабочем столе.
        section("Нора на экране")
        add(ToggleRow(title: "Ходит по экрану", subtitle: "Гуляет у краёв экрана",
                      symbol: "figure.walk", isOn: PetWindowController.wanders) { on in
            PetWindowController.wanders = on
            if !on, !PetWindowController.followsWindows { PetWindowController.setMoving(false) }
        })
        add(ToggleRow(title: "Ходит за окнами", subtitle: "Переходит к окну, на которое вы переключились",
                      symbol: "macwindow.on.rectangle", isOn: PetWindowController.followsWindows) { on in
            PetWindowController.followsWindows = on
        })
        add(ToggleRow(title: "Болтает вслух", subtitle: "Говорит реплики голосом, а не только в облачке",
                      symbol: "speaker.wave.2", isOn: PetWindowController.chatterAloud) { on in
            PetWindowController.chatterAloud = on
        })
        add(ToggleRow(title: "Комната за Норой", subtitle: "Нора стоит в своей комнате, а не прямо на столе",
                      symbol: "house", isOn: PetWindowController.showsRoom) { on in
            PetWindowController.setShowsRoom(on)
        })
        let quiet = ToggleRow(title: "Не беспокоить", subtitle: "Отвечает, только если спросить",
                              symbol: "moon", isOn: false) { on in
            Monitor.shared.setQuietMode(on)
        }
        quietModeRow = quiet
        refreshQuietMode()
        add(quiet)
        let quietDuration = NSPopUpButton(frame: .zero, pullsDown: true)
        quietDuration.addItem(withTitle: "Не беспокоить на время…")
        quietDuration.setAccessibilityLabel("Не беспокоить на время")
        for (title, minutes) in [("15 минут", 15), ("30 минут", 30), ("1 час", 60), ("2 часа", 120)] {
            let item = NSMenuItem(title: title, action: #selector(quietDurationChosen(_:)), keyEquivalent: "")
            item.target = self
            item.tag = minutes
            quietDuration.menu?.addItem(item)
        }
        sizeWorkspaceControl(quietDuration)
        add(row([quietDuration]))

        // Быстрый вызов: строка Норы поверх любой программы.
        let quick = NSPopUpButton(frame: .zero, pullsDown: false)
        quick.addItems(withTitles: QuickNora.shortcuts.map(\.title) + ["Выключен"])
        quick.selectItem(at: QuickNora.shortcuts.firstIndex { $0.id == QuickNora.shortcutID } ?? QuickNora.shortcuts.count)
        quick.target = self
        quick.action = #selector(quickShortcutChanged(_:))
        let quickRow = NSStackView.horizontal(spacing: 10)
        quickRow.alignment = .centerY
        quickRow.addArrangedSubview(makeSymbol("command", size: 13, color: Theme.textDim))
        quickRow.addArrangedSubview(makeLabel("Быстрый вызов из любой программы", font: Theme.text(13, .medium)))
        quickRow.addArrangedSubview(quick)
        add(quickRow, after: 6)
        let quickNote = makeNote("Нажмите сочетание в любой программе, и посередине экрана появится строка, как у Spotlight. "
                                 + "Скажите или напишите «Покажи, где кнопка Поиск». Нора подсветит её в активном окне без кликов.")
        quickNote.font = Theme.text(11.5)
        add(quickNote)
        let photos = NSButton(checkboxWithTitle: "Включать картинки в последние пять копирований",
                              target: self, action: #selector(clipboardPictures(_:)))
        photos.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        photos.state = ClipboardHistory.includeImages ? .on : .off
        add(row([photos]))
        add(makeNote("Картинки остаются в памяти до выхода. Откройте «Инструменты» → «Буфер» → «Норе», чтобы распознать текст."))

        add(ToggleRow(title: "Капризничает в плохом настроении", subtitle: "Грустная или сонная Нора может отказаться спеть или пошутить",
                      symbol: "face.dashed", isOn: Monitor.shared.moodAffectsRequests) { on in
            Monitor.shared.moodAffectsRequests = on
        })

        // Размер Норы на рабочем столе.
        add(PetSizeControl(compact: false), after: 10)

        add(ToggleRow(title: "Значок в строке меню", subtitle: "Плеер, быстрый вопрос, Волна, таймер сна и Фокус наверху экрана",
                      symbol: "menubar.rectangle", isOn: MenuBarItem.enabled) { on in
            MenuBarItem.enabled = on
        })

        // Свои сочетания клавиш — действия из любой программы.
        section("Сочетания клавиш")
        for (index, action) in Hotkeys.Action.allCases.enumerated() {
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            popup.addItems(withTitles: ["Нет"] + Hotkeys.combos.map(\.title))
            popup.selectItem(at: (Hotkeys.combo(for: action) ?? -1) + 1)
            popup.tag = index
            popup.target = self
            popup.action = #selector(hotkeyPicked(_:))
            let line = NSStackView.horizontal(spacing: 10)
            line.alignment = .centerY
            line.addArrangedSubview(makeLabel(action.title, font: Theme.text(13)))
            line.addArrangedSubview(NSView())
            line.addArrangedSubview(popup)
            popup.widthAnchor.constraint(equalToConstant: 130).isActive = true
            add(line, after: 4)
        }
        add(row([makePillButton("Включить подборку ⌃⌥", symbol: "keyboard", height: 28,
                                target: self, action: #selector(applyHotkeyDefaults))]), after: 8)
        add(row([makePillButton("Текстовые шаблоны…", symbol: "doc.text", height: 30,
                                target: self, action: #selector(openTextTemplates))]), after: 8)
        add(row([makePillButton("Папки полнотекстового поиска…", symbol: "folder.badge.magnifyingglass", height: 30,
                                target: self, action: #selector(configureSearchFolders))]), after: 8)
        let hotkeyNote = makeNote("Сочетания работают в любой программе. Если сочетание уже занято другой программой, оно не сработает. Тогда выберите другое.")
        hotkeyNote.font = Theme.text(11.5)
        add(hotkeyNote)

        // Голос: громкость ответов Норы (системную громкость не трогает).
        section("Голос")
        if including {
            add(makeFlowLabel("Запись по кнопке, фоновое слушание и голосовые ответы настраиваются в «Ассистент» → «Настройки». Если голосовой ввод не работает, найдите «микрофон» в справке.",
                              font: Theme.text(12), color: Theme.textDim), after: 6)
            add(row([makePillButton("Справка по настройке", symbol: "questionmark.circle", height: 28,
                                    target: self, action: #selector(openDeviceGuide))]), after: 12)
            add(row([makePillButton("Голосовые команды", symbol: "list.bullet", height: 28,
                                    target: self, action: #selector(openVoiceGuideFromSettings))]), after: 12)
            add(row([makePillButton("Словарь распознавания", symbol: "text.book.closed", height: 28,
                                    target: self, action: #selector(openSpeechDictionary))]), after: 12)
        }
        var dictation = DictationSettingsStore.current
        add(ToggleRow(title: "Диктовка в активное приложение",
                      subtitle: "Вставка надиктованного текста в курсор любого приложения после предпросмотра (требует «Универсальный доступ»)",
                      symbol: "mic.badge.plus",
                      isOn: dictation.enabled) { on in
            dictation.enabled = on
            DictationSettingsStore.save(dictation)
        })
        add(row([makePillButton("Открыть окно диктовки…", symbol: "text.cursor", height: 30,
                                target: self, action: #selector(openActiveDictation))]), after: 8)
        let speechLangLabel = makeLabel("Язык распознавания речи", font: Theme.text(13, .medium))
        let speechLangPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        speechLangPopup.addItems(withTitles: SpeechLanguageMode.allCases.map(\.title))
        speechLangPopup.selectItem(at: SpeechLanguageMode.allCases.firstIndex(of: SpeechLanguageStore.shared.mode) ?? 0)
        speechLangPopup.target = self
        speechLangPopup.action = #selector(speechLanguageChanged(_:))
        speechLangPopup.setAccessibilityLabel("Язык распознавания речи")
        let speechLangLine = NSStackView.horizontal(spacing: 10)
        speechLangLine.alignment = .centerY
        speechLangLine.addArrangedSubview(speechLangLabel)
        speechLangLine.addArrangedSubview(NSView())
        speechLangLine.addArrangedSubview(speechLangPopup)
        speechLangPopup.widthAnchor.constraint(equalToConstant: 170).isActive = true
        add(speechLangLine, after: 8)
        if WhisperSpeech.isDownloading {
            add(row([makePillButton("Отменить загрузку модели Whisper", symbol: "xmark.circle", height: 30,
                                    target: self, action: #selector(cancelWhisperDownload))]), after: 8)
        }
        let volume = NSSlider(value: Monitor.shared.responseVolume, minValue: 0.05, maxValue: 1,
                              target: self, action: #selector(volumeChanged(_:)))
        volume.translatesAutoresizingMaskIntoConstraints = false
        volume.isContinuous = true
        let volumeRow = NSStackView.horizontal(spacing: 10)
        volumeRow.addArrangedSubview(makeSymbol("speaker.fill", size: 12, color: Theme.textMuted))
        volumeRow.addArrangedSubview(volume)
        volumeRow.addArrangedSubview(makeSymbol("speaker.wave.3.fill", size: 12, color: Theme.textMuted))
        add(makeLabel("Громкость голоса Норы", font: Theme.text(13, .medium)), after: 6)
        add(volumeRow, after: 4)
        let volumeNote = makeNote("Меняется только голос Норы, системная громкость и музыка остаются прежними. Когда отпустите ползунок, Нора скажет фразу для пробы.")
        volumeNote.font = Theme.text(11.5)
        add(volumeNote)

        let toneLabel = makeLabel("Манера ответов", font: Theme.text(13, .medium))
        add(toneLabel, after: 6)
        let tone = NSPopUpButton()
        tone.addItems(withTitles: NoraReplyTone.allCases.map(\.title))
        tone.selectItem(at: NoraReplyTone.allCases.firstIndex(of: NoraReplyTone.current) ?? 0)
        tone.target = self
        tone.action = #selector(replyToneChanged(_:))
        add(tone, after: 6)
        let toneNote = makeNote("Игривость доступна в лёгкой беседе. Для серьёзных тем Нора отвечает спокойно и бережно.")
        toneNote.maximumNumberOfLines = 0
        add(toneNote, after: 10)
        add(makePillButton("Выбрать голос и послушать…", symbol: "waveform", height: 30,
                           target: self, action: #selector(openVoicePickerFromSettings)))

        let whisperReady = WhisperSpeech.isReady
        let whisperTitle = makeLabel("Whisper Large‑v3 Turbo", font: Theme.text(12, .medium))
        add(whisperTitle, after: 14)
        let whisperStatus = makeNote(whisperReady
            ? "Модель установлена · локальная расшифровка включена"
            : (WhisperSpeech.isDownloading ? "Загрузка модели…" : "Модель не установлена"))
        whisperStatus.font = Theme.text(11.5)
        whisperStatusLabel = whisperStatus
        add(whisperStatus, after: 5)
        let progress = NSProgressIndicator()
        progress.translatesAutoresizingMaskIntoConstraints = false
        progress.minValue = 0
        progress.maxValue = 1
        progress.doubleValue = WhisperSpeech.downloadProgress
        progress.isIndeterminate = false
        progress.style = .bar
        progress.isHidden = whisperReady
        whisperProgressBar = progress
        add(progress, after: 5)
        let download = makePillButton(whisperReady ? "Модель установлена" : "Скачать модель · 1,5 ГиБ",
                                      symbol: whisperReady ? "checkmark" : "arrow.down.circle",
                                      height: 30, target: self, action: #selector(downloadWhisperModel))
        download.isEnabled = !whisperReady && !WhisperSpeech.isDownloading
        whisperDownloadButton = download
        add(row([download]), after: 5)
        let speechNote = makeFlowLabel("Whisper уточняет русскую речь на этом Mac. Если Whisper недоступен, Нора использует результат распознавания macOS.",
                                       font: Theme.text(11.5), color: Theme.textMuted)
        speechNote.font = Theme.text(11.5)
        add(speechNote)

        /* GigaAM: второй проход по записи фразы. Движок необязательный:
           не запущен — Нора уточняет через Whisper или остаётся на Apple. */
        section("Распознавание")
        add(ToggleRow(title: "Уточнять фразы через GigaAM",
                      subtitle: "Локальный движок русской речи. Если он не запущен, Нора слушает Apple или Whisper.",
                      symbol: "waveform.badge.magnifyingglass",
                      isOn: NoraSTT.enabled) { on in NoraSTT.enabled = on }, after: 8)
        gigaamURLField.placeholderString = NoraSTT.defaultBaseURL
        gigaamURLField.stringValue = NoraSTT.baseURL
        gigaamURLField.translatesAutoresizingMaskIntoConstraints = false
        add(makeLabel("Адрес движка", font: Theme.text(13, .medium)), after: 12)
        add(gigaamURLField, after: 4)
        gigaamKeyField.placeholderString = "Ключ из консоли GigaAMGUI (gam_…)"
        gigaamKeyField.stringValue = NoraSTT.apiKey
        gigaamKeyField.translatesAutoresizingMaskIntoConstraints = false
        add(makeLabel("Ключ GigaAM", font: Theme.text(13, .medium)), after: 12)
        add(gigaamKeyField, after: 4)
        let gigaamStatus = makeNote("Ключ печатается один раз при первом запуске GigaAMGUI. Без движка Нора слышит через Apple.")
        gigaamStatus.font = Theme.text(11.5)
        gigaamStatusLabel = gigaamStatus
        add(row([makePillButton("Сохранить", symbol: "checkmark", style: .accent, height: 30,
                                target: self, action: #selector(saveGigaAM)),
                 makePillButton("Проверить движок", symbol: "antenna.radiowaves.left.and.right", height: 30,
                                target: self, action: #selector(testGigaAM))]), after: 8)
        add(gigaamStatus, after: 6)
        let gigaamHow = makeNote("Установка: Tools/install-gigaam.sh, запуск: ~/GigaAMGUI/nora-start.sh. Движок работает только на этом Mac и звук никуда не отправляет.")
        gigaamHow.font = Theme.text(11)
        add(gigaamHow)

        // Переход между треками, как в Spotify.
        section("Переходы между треками")
        let crossfade = NSSlider(value: ServicePlayer.crossfade, minValue: 0, maxValue: 12,
                                 target: self, action: #selector(crossfadeChanged(_:)))
        crossfade.translatesAutoresizingMaskIntoConstraints = false
        crossfade.numberOfTickMarks = 13
        crossfade.allowsTickMarkValuesOnly = true
        crossfadeLabel.stringValue = Self.crossfadeTitle(ServicePlayer.crossfade)
        let crossfadeRow = NSStackView.horizontal(spacing: 10)
        crossfadeRow.addArrangedSubview(crossfade)
        crossfadeRow.addArrangedSubview(crossfadeLabel)
        add(crossfadeRow, after: 4)
        let crossfadeNote = makeNote("Конец трека и начало следующего звучат вместе: один плавно затихает, другой нарастает. "
                                     + "Работает для треков Яндекс Музыки в Норе.")
        crossfadeNote.font = Theme.text(11.5)
        add(crossfadeNote)

        // ИИ: несколько моделей и ключей, между ними — переключение.
        section("ИИ-помощник")
        if including {
            add(row([makePillButton("Где взять и куда вставить ключ", symbol: "key", height: 28,
                                    target: self, action: #selector(openDeviceKeys))]), after: 12)
        }
        let models = NSPopUpButton(frame: .zero, pullsDown: false)
        models.translatesAutoresizingMaskIntoConstraints = false
        let saved = AIProviders.saved
        for (index, provider) in saved.enumerated() {
            models.addItem(withTitle: AIProviders.listTitle(provider))
            models.lastItem?.tag = index
            models.lastItem?.representedObject = models.lastItem?.title
        }
        if let index = saved.firstIndex(of: AIProviders.current) { models.selectItem(at: index) }
        models.target = self
        models.action = #selector(pickModel(_:))
        add(models, after: 8)
        var modelButtons: [NSView] = [
            makePillButton("Добавить модель…", symbol: "plus", height: 30, target: self, action: #selector(addModel)),
            makePillButton("Изменить…", symbol: "pencil", height: 30, target: self, action: #selector(editModel)),
        ]
        if saved.count > 1 {
            modelButtons.append(makePillButton("Убрать", symbol: "trash", height: 30, target: self, action: #selector(removeModel)))
        }
        add(row(modelButtons), after: 6)
        add(row([makePillButton("Проверить подключение", symbol: "network", style: .accent, height: 30,
                                target: self, action: #selector(checkAIConnection(_:)))]), after: 8)
        let modelsNote = makeNote("Можно добавить несколько моделей и ключей, даже два ключа одного сервиса, и переключаться между ними.")
        modelsNote.font = Theme.text(11.5)
        add(modelsNote)
        if including {
            let label = makeLabel("Подтверждение действий на Mac", font: Theme.text(13, .medium))
            let popup = NSPopUpButton()
            popup.addItems(withTitles: AgentConfirm.allCases.map(\.title))
            popup.target = self
            popup.action = #selector(changeActionConfirmation(_:))
            popup.setAccessibilityLabel("Подтверждение действий на Mac")
            actionConfirmationPopup = popup
            refreshActionConfirmation(Monitor.shared)
            add(label, after: 5)
            add(popup, after: 5)
            add(makeFlowLabel("«Только опасные» оставляет подтверждение для действий, которые Нора считает рискованными. «Всегда спрашивать» запрашивает подтверждение перед действиями, для которых предусмотрена проверка.",
                              font: Theme.text(11.5), color: Theme.textMuted))
        }
        add(ToggleRow(title: "Автосводка длинного диалога в память",
                      subtitle: "Локально предлагает сохранить ключевые факты и договорённости в память после длинной беседы",
                      symbol: "brain.head.profile",
                      isOn: Monitor.shared.memorySummarySettings.enabled) { on in
            var s = Monitor.shared.memorySummarySettings
            s.enabled = on
            Monitor.shared.memorySummarySettings = s
        })
        let thresholdChoices = [10, 20, 30, 50]
        let thresholdPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        thresholdPopup.addItems(withTitles: thresholdChoices.map { "\($0) реплик" })
        let currentThreshold = Monitor.shared.memorySummarySettings.messageThreshold
        thresholdPopup.selectItem(at: thresholdChoices.firstIndex(of: currentThreshold) ?? 1)
        thresholdPopup.target = self
        thresholdPopup.action = #selector(memorySummaryThresholdChanged(_:))
        thresholdPopup.setAccessibilityLabel("Порог реплик для автосводки")
        let thresholdLine = NSStackView.horizontal(spacing: 10)
        thresholdLine.alignment = .centerY
        thresholdLine.addArrangedSubview(makeLabel("Порог автосводки", font: Theme.text(13)))
        thresholdLine.addArrangedSubview(NSView())
        thresholdLine.addArrangedSubview(thresholdPopup)
        thresholdPopup.widthAnchor.constraint(equalToConstant: 130).isActive = true
        add(thresholdLine, after: 4)

        // Музыка.
        section("Музыка")
        add(makeLabel("Войдите в Яндекс Музыку, и треки будут играть в Норе целиком, а не отрывком.",
                      font: Theme.text(12), color: Theme.textMuted), after: 8)
        add(row([makePillButton("Войти в Яндекс Музыку", symbol: "music.note", height: 30,
                                target: self, action: #selector(loginYandex))]))
        // Эквалайзер и источники — здесь, а не в плеере: там остались только самые нужные кнопки.
        add(makeLabel("Звук и источники", font: Theme.text(13, .medium)), after: 14)
        add(row([makePillButton("Эквалайзер…", symbol: "slider.vertical.3", height: 30,
                                target: self, action: #selector(openEqualizer)),
                 makePillButton("Открыть файл…", symbol: "folder", height: 30,
                                target: self, action: #selector(openAudioFile))]), after: 6)
        add(row([makePillButton("Music", symbol: "music.note", height: 30, target: self, action: #selector(openAppleMusic)),
                 makePillButton("Spotify", symbol: "dot.radiowaves.left.and.right", height: 30,
                                target: self, action: #selector(openSpotifyApp)),
                 makePillButton("Яндекс Музыка", symbol: "music.note.list", height: 30,
                                target: self, action: #selector(openYandexApp))]), after: 6)
        let otherLogins = MusicService.allCases.filter { $0 != .yandex }
        if !otherLogins.isEmpty {
            add(row(otherLogins.map { service in
                let button = makePillButton("Войти в \(service.title)", symbol: "person.crop.circle", height: 30,
                                            target: self, action: #selector(loginService(_:)))
                button.identifier = NSUserInterfaceItemIdentifier(service.rawValue)
                return button
            }), after: 6)
        }

        let onlineLyrics = NSButton(checkboxWithTitle: "Искать текст песни в интернете",
                                    target: self, action: #selector(toggleOnlineLyrics(_:)))
        onlineLyrics.state = Lyrics.online ? .on : .off
        onlineLyrics.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        add(row([onlineLyrics]), after: 12)
        add(makeNote("Для поиска передаются только название, исполнитель, альбом и длительность. Если выключить, доступны только ваши файлы .lrc и .txt."), after: 4)

        section("Команды музыки")
        if including { add(CommandRoutingSettingsView()) }

        // Обновления.
        section("Обновления")
        add(ToggleRow(title: "Проверять автоматически", subtitle: "Раз в час смотрит iCloud Drive → Nora → Обновления",
                      symbol: "sparkles", isOn: Monitor.shared.autoUpdateChecks) { on in
            Monitor.shared.autoUpdateChecks = on
            Updater.shared.setAutomaticallyChecks(on)
        })
        add(ToggleRow(title: "Ставить обновления сама", subtitle: "Новая версия ставится, и Нора перезапускается",
                      symbol: "arrow.down.app", isOn: Monitor.shared.autoUpdateInstall) { on in
            Monitor.shared.autoUpdateInstall = on
        })

        // Внешний вид — в своём разделе: там предпросмотр.
        section("Оформление")
        if indexingTab == nil { add(AppearanceScreen(embedded: true), after: 24) }
        add(makeLabel("Цвет значков и подписей меню", font: Theme.text(13, .medium)), after: 6)
        let menuColor = NSPopUpButton(frame: .zero, pullsDown: false)
        menuColor.translatesAutoresizingMaskIntoConstraints = false
        for option in SidebarStyle.colors {
            menuColor.addItem(withTitle: option.title)
            menuColor.lastItem?.representedObject = option.key
        }
        menuColor.addItem(withTitle: "Свой цвет…")
        menuColor.lastItem?.representedObject = "custom"
        if let index = SidebarStyle.colors.firstIndex(where: { $0.key == SidebarStyle.colorKey }) {
            menuColor.selectItem(at: index)
        } else {
            menuColor.selectItem(at: SidebarStyle.colors.count)
        }
        menuColor.target = self
        menuColor.action = #selector(pickMenuColor(_:))
        sizeWorkspaceControl(menuColor)
        add(row([menuColor]), after: 6)
        let iconsNote = makeNote("Значок любой вкладки меняется правым щелчком по ней → «Сменить значок…»: "
                                 + "из набора или своя картинка.")
        iconsNote.font = Theme.text(11.5)
        add(iconsNote)

        // Фото на фоне окна Норы.
        add(makeLabel("Фото на фоне", font: Theme.text(13, .medium)), after: 14)
        var photoButtons = [makePillButton(BackgroundPhoto.image == nil ? "Выбрать фото…" : "Другое фото…", symbol: "photo",
                                           height: 30, target: self, action: #selector(pickBackgroundPhoto))]
        if BackgroundPhoto.image != nil {
            photoButtons.append(makePillButton("Убрать фото", symbol: "trash", height: 30,
                                               target: self, action: #selector(clearBackgroundPhoto)))
        }
        add(row(photoButtons), after: 6)
        if BackgroundPhoto.image != nil {
            let dim = NSSlider(value: Double(BackgroundPhoto.dim), minValue: 0, maxValue: 0.8,
                               target: self, action: #selector(backgroundDimChanged(_:)))
            dim.translatesAutoresizingMaskIntoConstraints = false
            dim.widthAnchor.constraint(equalToConstant: 220).isActive = true
            let dimRow = NSStackView.horizontal(spacing: 10)
            dimRow.alignment = .centerY
            dimRow.addArrangedSubview(makeLabel("Ярче", font: Theme.text(11.5), color: Theme.textMuted))
            dimRow.addArrangedSubview(dim)
            dimRow.addArrangedSubview(makeLabel("Темнее", font: Theme.text(11.5), color: Theme.textMuted))
            add(dimRow, after: 6)
        }

        let buttonSizes = NSPopUpButton(frame: .zero, pullsDown: false)
        buttonSizes.addItems(withTitles: ButtonSize.options.map(\.title))
        buttonSizes.selectItem(at: ButtonSize.options.firstIndex { abs($0.scale - ButtonSize.base) < 0.01 } ?? 0)
        buttonSizes.target = self
        buttonSizes.action = #selector(buttonSizeChanged(_:))
        sizeWorkspaceControl(buttonSizes)
        let sizeRow = NSStackView.horizontal(spacing: 10)
        sizeRow.alignment = .centerY
        sizeRow.addArrangedSubview(buttonSizes)
        add(makeLabel("Размер кнопок", font: Theme.text(13, .medium)), after: 14)
        add(sizeRow, after: 6)

        // Поделиться оформлением: файл .noratheme или текст для мессенджера.
        add(makeLabel("Поделиться темой", font: Theme.text(13, .medium)), after: 14)
        add(row([makePillButton("Сохранить файл…", symbol: "square.and.arrow.up", height: 30,
                                target: self, action: #selector(exportTheme)),
                 makePillButton("Скопировать текстом", symbol: "doc.on.doc", height: 30,
                                target: self, action: #selector(copyTheme))]), after: 6)
        add(row([makePillButton("Открыть файл темы…", symbol: "square.and.arrow.down", height: 30,
                                target: self, action: #selector(importTheme)),
                 makePillButton("Вставить из буфера", symbol: "doc.on.clipboard", height: 30,
                                target: self, action: #selector(pasteTheme))]), after: 6)
        let themeNote = makeNote("В тему входят цвета, фон, значки меню, цвета сообщений и иконка приложения. "
                                 + "Друг открывает файл или вставляет текст, и его Нора выглядит как ваша.")
        themeNote.font = Theme.text(11.5)
        add(themeNote)

        // Расписание: просьбы Норе в нужное время — ответ в Telegram или вслух.
        section("Задачи по расписанию")
        let tasks = Schedule.tasks
        if tasks.isEmpty {
            add(makeNote("Задач пока нет. Добавьте готовую или свою, например «каждое утро в 9:00 присылай сводку в Telegram»."))
        }
        for (index, task) in tasks.enumerated() {
            let line = NSStackView.horizontal(spacing: 10)
            line.alignment = .centerY
            let toggle = NSSwitch()
            toggle.state = task.enabled ? .on : .off
            toggle.tag = index
            toggle.target = self
            toggle.action = #selector(taskToggled(_:))
            let text = NSStackView.vertical(spacing: 1, alignment: .leading)
            text.addArrangedSubview(makeLabel("\(task.timeTitle) · \(task.daysTitle)", font: Theme.text(13, .semibold)))
            let where_ = [task.toTelegram ? "в Telegram" : nil, task.aloud ? "вслух" : nil].compactMap { $0 }.joined(separator: " и ")
            let detail = makeLabel("«\(task.request)» → " + (where_.isEmpty ? "уведомлением" : where_),
                                   font: Theme.text(11.5), color: Theme.textMuted)
            detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            text.addArrangedSubview(detail)
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let run = makeCircleButton("play.fill", diameter: 26, title: "Выполнить сейчас", tint: Theme.textDim,
                                       style: .ghost, target: self, action: #selector(runTask(_:)))
            run.tag = index
            let remove = makeCircleButton("trash", diameter: 26, title: "Удалить задачу", tint: Theme.textDim,
                                          style: .ghost, target: self, action: #selector(removeTask(_:)))
            remove.tag = index
            line.addArrangedSubview(toggle)
            line.addArrangedSubview(text)
            line.addArrangedSubview(NSView())
            line.addArrangedSubview(run)
            line.addArrangedSubview(remove)
            add(line, after: 6)
        }
        let presetButtons = Schedule.presets.enumerated().map { index, preset -> NSView in
            let button = makePillButton(preset.title, symbol: "plus", height: 28, target: self, action: #selector(addPresetTask(_:)))
            button.tag = index
            return button
        }
        add(row(Array(presetButtons.prefix(2))), after: 10)
        add(row(Array(presetButtons.dropFirst(2)) + [makePillButton("Своя задача…", symbol: "square.and.pencil", height: 28,
                                                                     target: self, action: #selector(addCustomTask))]), after: 6)
        let scheduleNote = makeNote("Нора выполняет задачи, пока она запущена. В утренней сводке погода, события, дела "
                                    + "и напоминания на сегодня. Своя задача может быть любой просьбой, как Норе голосом.")
        scheduleNote.font = Theme.text(11.5)
        add(scheduleNote)

        // Фокус: Нора молчит и прячется, в конце зовёт отдохнуть.
        section("Фокус")
        add(makeNote(FocusMode.isOn ? "Фокус идёт, осталось \(FocusMode.left ?? "")." :
                        "Нора помолчит и спрячется, а в конце скажет, что пора отдохнуть. Можно сказать: «фокус на 50 минут»."))
        add(row(FocusMode.isOn
                ? [makePillButton("Остановить фокус", symbol: "stop.fill", height: 30, target: self, action: #selector(stopFocus))]
                : [makePillButton("25 минут", symbol: "timer", height: 30, target: self, action: #selector(focus25)),
                   makePillButton("50 минут", symbol: "timer", height: 30, target: self, action: #selector(focus50)),
                   makePillButton("25 минут с музыкой", symbol: "water.waves", height: 30, target: self, action: #selector(focusMusic))]),
            after: 8)

        let summary = DailyRoutine.summary(Date())
        add(makeNote(summary))
        for (key, title) in [("nora_focus_pause_music","Ставить музыку Норы на паузу в начале фокуса"),
                             ("nora_daily_nudges","Напоминать о воде, разминке, привычках и дожде")] {
            let option = NSButton(checkboxWithTitle: title, target: self, action: #selector(dailyOption(_:)))
            option.identifier = NSUserInterfaceItemIdentifier(key)
            option.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            option.state = UserDefaults.standard.bool(forKey: key) ? .on : .off
            add(row([option]))
        }
        add(makeNote("Подсказки появляются с 9 до 20 часов, до трёх раз в день с интервалом от двух часов. В тихом режиме они отключены."))
        add(row([makePillButton("Привычки за неделю", symbol: "checkmark.circle", target: self, action: #selector(habitList))]))

        // Telegram: свой бот — писать Норе из Telegram, получать ответы и напоминания.
        section("Telegram")
        let bridge = TelegramBridge.shared
        bridge.onChange = { [weak self] in if self?.window?.isVisible == true { self?.show() } }
        add(makeLabel(bridge.status, font: Theme.text(14, .semibold),
                      color: TelegramBridge.chatID != nil ? Theme.good : Theme.text), after: 8)
        if TelegramBridge.token == nil && TelegramRelaySettings.enabled {
            let note = makeNote("Единый шлюз настроен, но бот пока не подключён. Проверьте адрес, ключ приложения и отпечаток, затем подключите шлюз снова или вернитесь к прямому боту. Токен BotFather вводится только на шлюзе.")
            note.maximumNumberOfLines = 0
            add(note, after: 10)
        } else if TelegramBridge.token == nil {
            let how = makeNote("1. В Telegram откройте @BotFather, отправьте /newbot и придумайте имя. Он пришлёт ключ вида 123456:ABC…\n"
                               + "2. Вставьте ключ сюда и нажмите «Подключить».\n"
                               + "3. Откройте своего бота и отправьте ему: /start \(TelegramBridge.pairingCode)\n"
                               + "Код нужен, чтобы чужой человек не смог привязать вашего бота к себе. Нора будет слушать только ваш чат.")
            how.font = Theme.text(12)
            how.maximumNumberOfLines = 0
            add(how, after: 10)
            telegramField.placeholderString = "Ключ бота от @BotFather"
            telegramField.translatesAutoresizingMaskIntoConstraints = false
            add(telegramField, after: 8)
            add(row([makePillButton("Подключить", symbol: "link", style: .accent, height: 30,
                                    target: self, action: #selector(connectTelegram)),
                     makePillButton("Открыть @BotFather", symbol: "paperplane", height: 30,
                                    target: self, action: #selector(openBotFather))]))
        } else {
            if TelegramBridge.chatID == nil {
                add(makeNote("Откройте бота и отправьте ему: /start \(TelegramBridge.pairingCode)"), after: 10)
            }
            add(ToggleRow(title: "Присылать уведомления", subtitle: "Напоминания, таймеры и уведомления Норы приходят в ваш чат",
                          symbol: "bell", isOn: TelegramBridge.forwardNotifications) { on in
                TelegramBridge.forwardNotifications = on
            })
            var buttons: [NSView] = []
            if TelegramBridge.chatID != nil {
                buttons.append(makePillButton("Отправить проверку", symbol: "paperplane.fill", height: 30,
                                              target: self, action: #selector(testTelegram)))
            }
            if let bot = TelegramBridge.botName {
                let open = makePillButton("Открыть @\(bot)", symbol: "arrow.up.right.square", height: 30,
                                          target: self, action: #selector(openTelegram(_:)))
                open.identifier = NSUserInterfaceItemIdentifier(bot)
                buttons.append(open)
            }
            buttons.append(makePillButton("Отключить", symbol: "xmark", height: 30, target: self, action: #selector(disconnectTelegram)))
            add(row(buttons), after: 10)
        }
        if including {
            add(makeLabel("Единый шлюз Telegram", font: Theme.text(14, .semibold)), after: 4)
            let expanded = gatewayExpanded ?? TelegramRelaySettings.enabled
            let disclosure = makePillButton(expanded ? "Свернуть настройки шлюза" : "Настроить шлюз",
                                             symbol: "slider.horizontal.3", height: 28,
                                             target: self, action: #selector(toggleGatewayForm(_:)))
            add(row([disclosure]), after: 6)

            let form = NSStackView.vertical(spacing: 6, alignment: .leading)
            gatewayForm = form
            let note = makeNote("Для пробуждения Mac тем же ботом запустите шлюз на устройстве в той же сети. Токен BotFather вводится на шлюзе. После подключения привяжите чат кодом выше.")
            note.maximumNumberOfLines = 0
            form.addArrangedSubview(note)
            note.widthAnchor.constraint(equalTo: form.widthAnchor).isActive = true

            gatewayURLField.stringValue = TelegramRelaySettings.baseURL?.absoluteString ?? ""
            gatewayURLField.placeholderString = "https://192.168.1.10:8765"
            gatewayURLField.setAccessibilityLabel("HTTPS-адрес шлюза")
            gatewaySecretField.placeholderString = "Ключ приложения шлюза"
            gatewaySecretField.setAccessibilityLabel("Ключ приложения шлюза")
            gatewayPinField.stringValue = TelegramRelaySettings.certificatePin ?? ""
            gatewayPinField.placeholderString = "SHA-256 сертификата"
            gatewayPinField.setAccessibilityLabel("SHA-256 сертификата")
            for field in [gatewayURLField, gatewaySecretField, gatewayPinField] {
                field.translatesAutoresizingMaskIntoConstraints = false
                form.addArrangedSubview(field)
                field.widthAnchor.constraint(equalTo: form.widthAnchor).isActive = true
            }

            let connect = makePillButton("Подключить шлюз", style: .accent, height: 28,
                                         target: self, action: #selector(connectGateway))
            let export = makePillButton("Сохранить комплект…", height: 28,
                                        target: self, action: #selector(exportGateway))
            let actions = row([connect, export])
            form.addArrangedSubview(actions)
            actions.widthAnchor.constraint(equalTo: form.widthAnchor).isActive = true
            if TelegramRelaySettings.enabled {
                form.addArrangedSubview(makePillButton("Вернуться к прямому боту", style: .ghost, height: 28,
                                                       target: self, action: #selector(disconnectGateway)))
            }
            add(form, after: 12)
            form.isHidden = !expanded
        }

        let digest = Schedule.telegramDailyTask
        add(ToggleRow(title: "Ежедневные итоги в Telegram",
                      subtitle: digest?.enabled == true ? (Schedule.telegramDailyDestinationMatches ? (Schedule.telegramDailyWaiting ? "Сводка ожидает отправки" : "Каждый день в \(digest?.timeTitle ?? "22:00")") : "Чат изменился или не подключён") : "Выключено",
                      symbol: "calendar.badge.clock", isOn: digest?.enabled == true) { [weak self] on in
            if on && (TelegramBridge.token == nil || TelegramBridge.chatID == nil) {
                Monitor.shared.toast("Сначала подключите личный чат Telegram")
                self?.show()
                return
            }
            let task = Schedule.telegramDailyTask
            Schedule.setTelegramDaily(enabled: on, hour: task?.hour ?? 22, minute: task?.minute ?? 0)
            self?.show()
        })
        if digest?.enabled == true {
            var digestButtons: [NSView] = [makePillButton("Изменить время…", symbol: "clock", height: 30,
                                                          target: self, action: #selector(changeTelegramDigestTime))]
            if !Schedule.telegramDailyDestinationMatches, TelegramBridge.chatID != nil, TelegramBridge.token != nil {
                digestButtons.append(makePillButton("Использовать этот чат", symbol: "paperplane", height: 30,
                                                    target: self, action: #selector(rebindTelegramDigest)))
            }
            add(row(digestButtons), after: 8)
            let note = makeNote("Нора отправляет итоги, пока Mac включён и приложение запущено. Если связь пропала, она повторит отправку в течение трёх часов после выбранного времени. После смены бота или чата старая сводка не попадёт новому получателю. Повтор может привести к дубликату, если Telegram принял сообщение, но не прислал ответ.")
            note.maximumNumberOfLines = 0
            add(note, after: 10)
        }
        add(makeLabel("Бот пробуждения", font: Theme.text(14, .semibold)), after: 6)
        let wakeNote = makeNote("Укажите имя отдельного бота relay, например @my_wake_bot. Relay должен постоянно работать в локальной сети Mac. "
                                + "После изменения отправьте /menu боту Nora заново: появится ссылка на бота пробуждения.")
        wakeNote.font = Theme.text(12)
        wakeNote.maximumNumberOfLines = 0
        add(wakeNote, after: 8)
        wakeBotField.stringValue = TelegramWakeSettings.botName.map { "@" + $0 } ?? ""
        wakeBotField.placeholderString = "@my_wake_bot"
        wakeBotField.translatesAutoresizingMaskIntoConstraints = false
        add(wakeBotField, after: 8)
        var wakeButtons: [NSView] = [makePillButton("Сохранить имя", symbol: "checkmark", style: .accent, height: 30,
                                                    target: self, action: #selector(saveWakeBot))]
        if TelegramWakeSettings.link != nil {
            wakeButtons.append(makePillButton("Открыть бота пробуждения", symbol: "arrow.up.right.square", height: 30,
                                              target: self, action: #selector(openWakeBot)))
        }
        add(row(wakeButtons), after: 8)
        add(makePillButton("Сохранить комплект relay…", symbol: "square.and.arrow.down", height: 30,
                           target: self, action: #selector(exportWakeRelay)), after: 12)

        add(makeLabel("Управление из Telegram", font: Theme.text(14, .semibold)), after: 6)
        for text in [
            "/menu — открыть пульт с кнопками. /status — состояние и ресурсы Mac.",
            "/battery — батарея. /network — сеть. /apps — открытые приложения. /keepawake 30 — отложить автосон на 30 минут; /keepawake off — отключить.",
            "/music — пульт; /playlists и /tracks — медиатека, /seek — перемотка. /volume 0–100, /mute и /unmute — звук.",
            "/lock — заблокировать экран. /sleep, /restart и /shutdown требуют подтверждения.",
            "/tasks — меню; /todos, /reminders, /timers, /notes, /shopping, /alarms и /calendar — списки. Кнопки помогают добавить запись; /cancel отменяет ввод.",
            "/scenarios — выбрать сценарий. Разрешены приложения, сайты и папки; сценарий с командой блокируется целиком.",
            "/brief, /day и /yesterday — сводка и итоги дня.",
            "/wake здесь показывает инструкцию. Для пробуждения нужен отдельный постоянно работающий relay и другой бот.",
        ] {
            let note = makeNote(text)
            note.font = Theme.text(12)
            note.maximumNumberOfLines = 0
            add(note, after: 6)
        }
        let availability = makeNote("Для команд и автоматических сводок Mac должен быть включён, а Nora — запущена. "
                                    + "Бот принимает команды только из привязанного чата. Ключ хранится в защищённом локальном хранилище.")
        availability.font = Theme.text(12)
        availability.maximumNumberOfLines = 0
        add(availability)

        // Сервер Норы (многопользовательский server10 в Google Colab или локально).
        section("Сервер Норы")
        if including {
            let client = NoraServer10Client.shared
            let statusText: String
            if client.isAuthenticated {
                let user = client.username ?? "пользователь"
                let role = client.role ?? "user"
                if let last = client.lastSyncDate {
                    let fmt = DateFormatter()
                    fmt.dateFormat = "dd.MM HH:mm"
                    statusText = "Подключено: \(user) (\(role)). Последняя синхронизация: \(fmt.string(from: last))."
                } else {
                    statusText = "Подключено: \(user) (\(role)). Синхронизация ещё не выполнялась."
                }
            } else {
                statusText = "Не подключено. Нора работает локально."
            }
            add(makeLabel(statusText, font: Theme.text(13, .semibold),
                          color: client.isAuthenticated ? Theme.accent : Theme.textMuted), after: 8)

            server10URLField.stringValue = client.baseURLString
            server10URLField.placeholderString = "https://xxxx.trycloudflare.com"
            server10URLField.setAccessibilityLabel("HTTPS-адрес сервера Норы")
            server10URLField.translatesAutoresizingMaskIntoConstraints = false
            add(makeLabel("Адрес сервера (HTTPS)", font: Theme.text(12, .semibold)), after: 4)
            add(server10URLField, after: 8)
            add(row([makePillButton("Проверить связь", symbol: "bolt.horizontal", height: 30,
                                    target: self, action: #selector(testServer10))]), after: 10)

            if client.isAuthenticated {
                add(ToggleRow(title: "Автосинхронизация заметок и памяти",
                              subtitle: "Новые заметки и факты отправляются на сервер в фоне; при недоступности остаются локально",
                              symbol: "arrow.triangle.2.circlepath", isOn: client.isAutoSyncEnabled) { on in
                    NoraServer10Client.shared.isAutoSyncEnabled = on
                }, after: 8)
                var actions: [NSView] = [
                    makePillButton("Синхронизировать сейчас", symbol: "arrow.triangle.2.circlepath", style: .accent, height: 30,
                                   target: self, action: #selector(syncServer10)),
                ]
                if client.isAdmin {
                    actions.append(makePillButton("Создать инвайт-код", symbol: "person.badge.plus", height: 30,
                                                  target: self, action: #selector(createServer10Invite)))
                }
                actions.append(makePillButton("Выйти", symbol: "rectangle.portrait.and.arrow.right", height: 30,
                                              target: self, action: #selector(logoutServer10)))
                add(row(actions), after: 10)
            } else {
                server10UserField.placeholderString = "Логин (например, owner или alice)"
                server10UserField.setAccessibilityLabel("Логин на сервере")
                server10PassField.placeholderString = "Пароль (12+ символов)"
                server10PassField.setAccessibilityLabel("Пароль на сервере")
                server10InviteField.placeholderString = "Инвайт-код (только для регистрации)"
                server10InviteField.setAccessibilityLabel("Инвайт-код")
                for field in [server10UserField, server10PassField, server10InviteField] {
                    field.translatesAutoresizingMaskIntoConstraints = false
                    add(field, after: 6)
                }
                add(row([makePillButton("Войти", symbol: "person.crop.circle.badge.checkmark", style: .accent, height: 30,
                                        target: self, action: #selector(loginServer10)),
                         makePillButton("Регистрация по инвайту", symbol: "person.badge.plus", height: 30,
                                        target: self, action: #selector(registerServer10))]), after: 10)
            }

            let colabNote = makeNote("Сервер Google Colab работает временно (idle 30–90 мин, до ~12 ч). После перезапуска ноутбука вставьте новый URL из MyDrive/NoraServer/data/CURRENT_URL.txt. Токены хранятся в связке ключей macOS.")
            colabNote.font = Theme.text(12)
            colabNote.maximumNumberOfLines = 0
            add(colabNote)
        }

        // Помощь: что где находится и как работает.
        section("Как устроена Нора")
        if including {
            add(row([makePillButton("Открыть справку с поиском", symbol: "questionmark.circle", style: .accent, height: 30,
                                    target: self, action: #selector(openDeviceGuide)),
                     makePillButton("ИИ и API-ключи", symbol: "key", height: 30,
                                    target: self, action: #selector(openDeviceKeys))]), after: 14)
        }
        for (title, text) in Self.guide {
            add(makeLabel(title, font: Theme.text(13.5, .semibold)), after: 3)
            let note = makeNote(text)
            note.font = Theme.text(12)
            note.maximumNumberOfLines = 0
            add(note, after: 12)
        }

        section("Поддержка")
        add(row([makePillButton("Собрать отчёт…", symbol: "doc.text.magnifyingglass",
                                target: self, action: #selector(saveDiagnostic))]), after: 8)
        add(makeNote("Можно проверить версии и коды ошибок перед сохранением. Текст команд, пути и журнал системы не включаются."))
        let supportNote = makeNote("Нашли ошибку или есть идея? Напишите в Telegram:")
        supportNote.font = Theme.text(12.5)
        add(supportNote, after: 8)
        add(row([makePillButton("Оставить отзыв…", symbol: "text.bubble", style: .accent, height: 30,
                                target: self, action: #selector(writeFeedback(_:)))]), after: 8)
        for contact in ["ye_rocky", "NekitCeny"] {
            let button = makePillButton("@\(contact) — Telegram", symbol: "paperplane.fill", height: 30,
                                        target: self, action: #selector(openTelegram(_:)))
            button.identifier = NSUserInterfaceItemIdentifier(contact)
            add(row([button]), after: 6)
        }

        return page
    }

    @objc private func saveDiagnostic() { CrashReport.saveAnonymous() }

    @objc private func pickMenuColor(_ sender: NSPopUpButton) {
        guard let key = sender.selectedItem?.representedObject as? String else { return }
        if key == "custom" {
            let panel = NSColorPanel.shared
            panel.showsAlpha = false
            panel.setTarget(self)
            panel.setAction(#selector(menuColorPanel(_:)))
            panel.makeKeyAndOrderFront(nil)
        } else {
            SidebarStyle.colorKey = key
        }
    }

    @objc private func menuColorPanel(_ sender: NSColorPanel) {
        SidebarStyle.colorKey = "#" + ChatColors.hex(sender.color)
    }

    private let telegramField = NSSecureTextField()
    private var gatewayExpanded: Bool?
    private weak var gatewayForm: NSStackView?
    private let gatewayURLField = NSTextField()
    private let gatewaySecretField = NSSecureTextField()
    private let gatewayPinField = NSTextField()
    private let wakeBotField = NSTextField()
    private let server10URLField = NSTextField()
    private let server10UserField = NSTextField()
    private let server10PassField = NSSecureTextField()
    private let server10InviteField = NSTextField()

    @objc private func testServer10() {
        let raw = server10URLField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        NoraServer10Client.shared.checkHealth(baseURL: raw) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let health):
                    // Only save the tested URL as default when not logged into another server.
                    if !NoraServer10Client.shared.isAuthenticated {
                        NoraServer10Client.shared.baseURLString = raw
                    }
                    Monitor.shared.toast("Сервер доступен (\(health.status), db: \(health.db))")
                case .failure(let error):
                    Monitor.shared.toast(error.localizedDescription)
                }
            }
        }
    }

    @objc private func loginServer10() {
        let url = server10URLField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = server10UserField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let pass = server10PassField.stringValue
        guard !url.isEmpty, !user.isEmpty, !pass.isEmpty else {
            Monitor.shared.toast("Укажите адрес сервера, логин и пароль")
            return
        }
        NoraServer10Client.shared.login(baseURL: url, username: user, password: pass) { [weak self] result in
            DispatchQueue.main.async {
                self?.server10PassField.stringValue = ""
                switch result {
                case .success(let account):
                    Monitor.shared.toast("Вход выполнен: \(account.username) (\(account.role))")
                    self?.show()
                case .failure(let error):
                    Monitor.shared.toast(error.localizedDescription)
                }
            }
        }
    }

    @objc private func registerServer10() {
        let url = server10URLField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = server10UserField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let pass = server10PassField.stringValue
        let invite = server10InviteField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty, !user.isEmpty, !pass.isEmpty, !invite.isEmpty else {
            Monitor.shared.toast("Укажите адрес сервера, логин, пароль (12+) и инвайт-код")
            return
        }
        NoraServer10Client.shared.register(baseURL: url, inviteCode: invite, username: user, password: pass) { [weak self] result in
            DispatchQueue.main.async {
                self?.server10PassField.stringValue = ""
                self?.server10InviteField.stringValue = ""
                switch result {
                case .success(let account):
                    Monitor.shared.toast("Аккаунт создан: \(account.username)")
                    self?.show()
                case .failure(let error):
                    Monitor.shared.toast(error.localizedDescription)
                }
            }
        }
    }

    @objc private func syncServer10() {
        Monitor.shared.syncWithServer10 { [weak self] result in
            DispatchQueue.main.async {
                switch result {
                case .success(let report):
                    Monitor.shared.toast("Синхронизировано: заметок ↑\(report.pushedNotes) ↓\(report.pulledNotes), памяти ↑\(report.pushedMemory) ↓\(report.pulledMemory)")
                    self?.show()
                case .failure(let error):
                    Monitor.shared.toast(error.localizedDescription)
                }
            }
        }
    }

    @objc private func createServer10Invite() {
        NoraServer10Client.shared.createInvite(role: "user", maxUses: 1, expiresInHours: 24) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let invite):
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(invite.inviteCode, forType: .string)
                    Monitor.shared.toast("Инвайт-код скопирован в буфер (24 ч)")
                case .failure(let error):
                    Monitor.shared.toast(error.localizedDescription)
                }
            }
        }
    }

    @objc private func logoutServer10() {
        NoraServer10Client.shared.logout { [weak self] in
            DispatchQueue.main.async {
                Monitor.shared.toast("Отключено от сервера")
                self?.show()
            }
        }
    }

    @objc private func toggleGatewayForm(_ sender: NSButton) {
        guard let form = gatewayForm else { return }
        let expanded = form.isHidden
        gatewayExpanded = expanded
        form.isHidden = !expanded
        let title = Localizer.shared.translate(expanded ? "Свернуть настройки шлюза" : "Настроить шлюз")
        sender.title = title
        sender.setAccessibilityLabel(title)
        sender.toolTip = title
    }

    @objc private func connectGateway() {
        let url = gatewayURLField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = gatewaySecretField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let pin = gatewayPinField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TelegramRelaySettings.validatedOrigin(url) != nil,
              TelegramRelaySettings.validSecret(secret), TelegramRelaySettings.validPin(pin) else {
            Monitor.shared.toast("Проверьте HTTPS-адрес локальной сети, ключ приложения и SHA-256 отпечаток")
            return
        }
        TelegramBridge.shared.prepareGatewayConnection()
        guard TelegramRelaySettings.configure(url: url, secret: secret, pin: pin) else {
            TelegramBridge.shared.restoreDirectConnection()
            gatewaySecretField.stringValue = ""
            Monitor.shared.toast("Не удалось сохранить настройки шлюза")
            show()
            return
        }
        gatewaySecretField.stringValue = ""
        TelegramBridge.shared.connect(token: secret) { [weak self] message in
            let result = TelegramBridge.token == nil
                ? "Шлюз сохранён, но бот не подключён. Проверьте параметры и повторите подключение."
                : message
            Monitor.shared.toast(result)
            self?.show()
        }
    }

    @objc private func disconnectGateway() {
        TelegramBridge.shared.restoreDirectConnection()
        TelegramRelaySettings.disable()
        gatewaySecretField.stringValue = ""
        show()
    }

    @objc private func exportGateway() {
        guard let source = Bundle.main.resourceURL?.appendingPathComponent("TelegramGateway"),
              FileManager.default.fileExists(atPath: source.path) else {
            Monitor.shared.toast("Комплект шлюза не найден в приложении")
            return
        }
        let panel = NSOpenPanel()
        panel.title = "Сохранить комплект шлюза"
        panel.prompt = "Сохранить сюда"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        let target = folder.appendingPathComponent("Nora Telegram Gateway " + String(UUID().uuidString.prefix(8)))
        do {
            try FileManager.default.copyItem(at: source, to: target)
            NSWorkspace.shared.activateFileViewerSelecting([target])
            Monitor.shared.toast("Комплект сохранён. Начните с README.md")
        } catch { Monitor.shared.toast("Не удалось сохранить комплект: " + error.localizedDescription) }
    }

    @objc private func saveWakeBot() {
        guard TelegramWakeSettings.saveBotName(wakeBotField.stringValue) else {
            Monitor.shared.toast("Введите имя бота: 5–32 латинских символа, цифры или _, с окончанием bot")
            return
        }
        Monitor.shared.toast("Имя бота сохранено. Отправьте /menu боту Nora заново")
        show()
    }

    @objc private func openWakeBot() {
        guard let link = TelegramWakeSettings.link else { return }
        NSWorkspace.shared.open(link)
    }

    @objc private func exportWakeRelay() {
        guard let source = Bundle.main.resourceURL?.appendingPathComponent("WakeRelay"),
              FileManager.default.fileExists(atPath: source.path) else {
            Monitor.shared.toast("Комплект relay не найден в приложении")
            return
        }
        let panel = NSOpenPanel()
        panel.title = "Сохранить комплект relay"
        panel.prompt = "Сохранить сюда"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        let target = folder.appendingPathComponent("Nora Wake Relay " + String(UUID().uuidString.prefix(8)))
        do {
            try FileManager.default.copyItem(at: source, to: target)
            NSWorkspace.shared.activateFileViewerSelecting([target])
            Monitor.shared.toast("Комплект сохранён. Начните с README.md")
        } catch { Monitor.shared.toast("Не удалось сохранить комплект: " + error.localizedDescription) }
    }

    @objc private func rebindTelegramDigest() {
        guard let task = Schedule.telegramDailyTask else { return }
        Schedule.setTelegramDaily(enabled: true, hour: task.hour, minute: task.minute)
        show()
    }

    @objc private func changeTelegramDigestTime() {
        guard TelegramBridge.chatID != nil, TelegramBridge.token != nil else {
            Monitor.shared.toast("Сначала подключите личный чат Telegram")
            return
        }
        guard Schedule.telegramDailyDestinationMatches else {
            Monitor.shared.toast("Сначала выберите «Использовать этот чат»")
            return
        }
        let alert = NSAlert()
        alert.messageText = "Время ежедневных итогов"
        alert.informativeText = "Укажите местное время в формате ЧЧ:ММ."
        let field = NSTextField(string: Schedule.telegramDailyTask?.timeTitle ?? "22:00")
        field.frame = NSRect(x: 0, y: 0, width: 180, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Сохранить")
        alert.addButton(withTitle: "Отмена")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let parts = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0...23).contains(hour), (0...59).contains(minute) else {
            Monitor.shared.toast("Введите время в формате ЧЧ:ММ")
            return
        }
        Schedule.setTelegramDaily(enabled: true, hour: hour, minute: minute)
        show()
    }

    @objc private func connectTelegram() {
        let token = telegramField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TelegramBridge.looksLikeToken(token) else {
            Monitor.shared.toast("Это не похоже на ключ бота. Ключ выглядит как 123456789:AA…")
            return
        }
        TelegramBridge.shared.connect(token: token) { [weak self] message in
            Monitor.shared.toast(message)
            self?.telegramField.stringValue = ""
            self?.show()
        }
    }

    @objc private func disconnectTelegram() {
        TelegramBridge.shared.disconnect()
        show()
    }

    @objc private func testTelegram() {
        TelegramBridge.shared.send("Проверка от Норы ♥") { ok in
            Monitor.shared.toast(ok ? "Отправила в Telegram" : "Не получилось отправить. Проверьте интернет и бота")
        }
    }

    @objc private func openBotFather() {
        NSWorkspace.shared.open(URL(string: "https://t.me/BotFather")!)
    }

    @objc private func openTelegram(_ sender: NSButton) {
        guard let name = sender.identifier?.rawValue, let url = URL(string: "https://t.me/\(name)") else { return }
        NSWorkspace.shared.open(url)
    }

    /// Справка: разделы меню и что в них.
    static let guide: [(String, String)] = [
        ("Меню слева", "Разделы Норы. Правым щелчком по разделу меняют значок, цвет меню или порядок. "
            + "Какие разделы показывать, выбирают в «Устройство» → «Разделы меню». Внизу ваш профиль, щелчок по нему открывает эти настройки."),
        ("Ассистент", "Разговор с Норой голосом или текстом. Она отвечает и выполняет просьбы на Mac: «открой ютуб», "
            + "«найди отчёт в Finder». Модель ИИ выбирается кнопкой рядом с микрофоном. Цвет сообщений меняется в настройках ассистента."),
        ("Музыка", "Плейлисты, ваши файлы и импорт из Яндекс Музыки, Spotify и SoundCloud. Треки Яндекса играют прямо в Норе "
            + "после входа («Музыка» в этих настройках). Правый щелчок по плейлисту меняет название и описание, по треку показывает дату выхода. "
            + "Плеер виден в Пункте управления."),
        ("Заметки, покупки, напоминания, дела, таймеры, будильник, календарь", "Обычные списки и записи. Их можно вести и голосом: "
            + "«Нора, купить молоко», «Нора, напомни через 10 минут», «Нора, таймер на 5 минут»."),
        ("Виджеты", "Плитки с погодой, музыкой и делами. «Изменить» переставляет, убирает и добавляет плитки. Размер меняется правым щелчком "
            + "по плитке или за уголок: от «Мини» до «Большого»."),
        ("Расширения и аватар", "Нора на рабочем столе: образ, ласка и настроение. Чем больше гладите, тем лучше настроение, а "
            + "в плохом настроении она может капризничать. Здесь же модули, дополнительные разделы, которые ставятся по желанию."),
        ("Память", "Что Нора знает о вас: запоминает сама из разговора или по просьбе «Нора, запомни…»."),
        ("Команды и сценарии", "Свои команды открывают программу или сайт одной фразой. Сценарии выполняют несколько шагов подряд."),
        ("Устройство", "Сведения о Mac, ресурсы, программы, API-ключи, обновления, синхронизация через iCloud и «Что нового», "
            + "история всех версий Норы."),
        ("Оформление", "Тема, цвет фона, иконка приложения и свои цвета. Цвет и значки меню меняются во вкладке «Оформление» здесь."),
        ("Имя пользователя", "@username это ваше имя в Норе, как в Telegram: латиница, цифры и «_», от 5 символов, "
            + "или короткое из 1–2 букв (таких всего два). Хранится на этом Mac: общего сервера у Норы нет, "
            + "поэтому имя видно только у вас."),
    ]

    private func row(_ views: [NSView]) -> NSView {
        let line = NSStackView.horizontal(spacing: 8)
        views.forEach { line.addArrangedSubview($0) }
        line.addArrangedSubview(NSView())
        return line
    }

    private static func allSubviews(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { allSubviews(of: $0) }
    }

    // MARK: Действия

    @objc private func writeFeedback(_ sender: NSButton) {
        let alert = NSAlert()
        alert.messageText = "Отзыв о Норе"
        alert.informativeText = "Напишите, что вам понравилось или что стоит улучшить."
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 340, height: 120))
        scroll.hasVerticalScroller = true
        scroll.borderType = .lineBorder
        let editor = NSTextView(frame: scroll.contentView.bounds)
        editor.isRichText = false
        editor.font = Theme.text(13)
        editor.textContainerInset = NSSize(width: 6, height: 6)
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.setAccessibilityLabel("Текст отзыва")
        scroll.documentView = editor
        alert.accessoryView = scroll
        alert.window.initialFirstResponder = editor
        alert.addButton(withTitle: "Поделиться…")
        alert.addButton(withTitle: "Отмена")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let feedback = editor.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !feedback.isEmpty else {
            Monitor.shared.toast("Напишите текст отзыва.")
            return
        }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        NSSharingServicePicker(items: ["Отзыв о Nora Desktop \(version)\n\n\(feedback)"])
            .show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
    }

    @objc private func openDeviceGuide() { DeviceScreen.open(.guide) }

    @objc private func openDeviceKeys() { DeviceScreen.open(.keys) }

    @objc private func changeActionConfirmation(_ sender: NSPopUpButton) {
        guard let mode = AgentConfirm(rawValue: sender.indexOfSelectedItem) else { return }
        Monitor.shared.agentConfirmMode = mode
    }

    private let crossfadeLabel = makeLabel("", font: Theme.text(12.5, .medium), color: Theme.textMuted)

    @objc private func downloadWhisperModel() {
        guard !WhisperSpeech.isReady else { return }
        whisperDownloadButton?.isEnabled = false
        whisperDownloadButton?.title = "Загрузка…"
        whisperProgressBar?.isHidden = false
        whisperStatusLabel?.stringValue = "Подключаюсь к серверу модели…"
        WhisperSpeech.downloadModel(progress: { [weak self] value in
            self?.whisperProgressBar?.doubleValue = value
            self?.whisperStatusLabel?.stringValue = "Загрузка модели · \(Int(value * 100))%"
        }, completion: { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                self.whisperProgressBar?.doubleValue = 1
                self.whisperStatusLabel?.stringValue = "Модель установлена и проверена"
                self.whisperDownloadButton?.title = "Модель установлена"
                self.whisperDownloadButton?.isEnabled = false
                Monitor.shared.toast("Локальный Whisper готов к работе")
            case .failure(let error):
                self.whisperStatusLabel?.stringValue = "Не удалось скачать: \(error.localizedDescription)"
                self.whisperDownloadButton?.title = "Повторить загрузку"
                self.whisperDownloadButton?.isEnabled = true
                Monitor.shared.toast("Не удалось загрузить модель Whisper")
            }
        })
    }

    static func crossfadeTitle(_ seconds: Double) -> String {
        seconds < 0.5 ? "выкл." : "\(Int(seconds.rounded())) с"
    }

    // MARK: GigaAM

    /// Сохраняет адрес и ключ и сразу проверяет, отвечает ли движок.
    @objc private func saveGigaAM() {
        NoraSTT.baseURL = gigaamURLField.stringValue
        NoraSTT.apiKey = gigaamKeyField.stringValue
        gigaamStatusLabel?.stringValue = "Сохранено. Проверяю движок…"
        testGigaAM()
    }

    @objc private func testGigaAM() {
        NoraSTT.baseURL = gigaamURLField.stringValue
        if !gigaamKeyField.stringValue.isEmpty { NoraSTT.apiKey = gigaamKeyField.stringValue }
        gigaamStatusLabel?.stringValue = "Проверяю движок…"
        NoraSTT.health(baseURL: gigaamURLField.stringValue) { [weak self] result in
            switch result {
            case .success(let text):
                self?.gigaamStatusLabel?.stringValue = "Движок на связи: " + text
            case .failure(let error):
                self?.gigaamStatusLabel?.stringValue = "Движок не отвечает: " + error.message
            }
        }
    }

    @objc private func crossfadeChanged(_ sender: NSSlider) {
        ServicePlayer.crossfade = sender.doubleValue.rounded()
        crossfadeLabel.stringValue = Self.crossfadeTitle(ServicePlayer.crossfade)
    }

    @objc private func lockTimeoutChanged(_ sender: NSPopUpButton) {
        let index = sender.indexOfSelectedItem
        guard AppLock.timeouts.indices.contains(index) else { return }
        AppLock.timeout = AppLock.timeouts[index].seconds
        Monitor.shared.toast(AppLock.timeout == 0 ? "Нора не будет блокироваться сама"
                                                  : "Нора заблокируется через \(AppLock.timeouts[index].title.lowercased()) без дела")
    }

    @objc private func hotkeyPicked(_ sender: NSPopUpButton) {
        guard Hotkeys.Action.allCases.indices.contains(sender.tag) else { return }
        let index = sender.indexOfSelectedItem - 1
        Hotkeys.set(index >= 0 ? index : nil, for: Hotkeys.Action.allCases[sender.tag])
        show()
    }

    @objc private func applyHotkeyDefaults() {
        Hotkeys.applyDefaults()
        Monitor.shared.toast("Сочетания ⌃⌥ включены")
        show()
    }

    @objc private func clipboardPictures(_ sender: NSButton) { ClipboardHistory.includeImages = sender.state == .on }

    @objc private func toggleOnlineLyrics(_ sender: NSButton) {
        Lyrics.online = sender.state == .on
    }

    @objc private func taskToggled(_ sender: NSSwitch) {
        var list = Schedule.tasks
        guard list.indices.contains(sender.tag) else { return }
        list[sender.tag].enabled = sender.state == .on
        Schedule.tasks = list
    }

    @objc private func runTask(_ sender: NSButton) {
        guard Schedule.tasks.indices.contains(sender.tag) else { return }
        Schedule.run(Schedule.tasks[sender.tag])
        Monitor.shared.toast("Выполняю: «\(Schedule.tasks[sender.tag].request)»")
    }

    @objc private func removeTask(_ sender: NSButton) {
        var list = Schedule.tasks
        guard list.indices.contains(sender.tag) else { return }
        list.remove(at: sender.tag)
        Schedule.tasks = list
        show()
    }

    @objc private func addPresetTask(_ sender: NSButton) {
        guard Schedule.presets.indices.contains(sender.tag) else { return }
        var task = Schedule.presets[sender.tag].task
        task.id = UUID().uuidString
        Schedule.tasks += [task]
        if TelegramBridge.chatID == nil { Monitor.shared.toast("Задача добавлена. Telegram не подключён, поэтому ответ придёт уведомлением") }
        show()
    }

    /// Своя задача: время, дни, просьба и куда отвечать — в одном окне.
    @objc private func addCustomTask() {
        let alert = NSAlert()
        alert.messageText = "Своя задача"
        alert.informativeText = "Что и когда попросить Нору. Например: «какая погода», «включи волну», «напомни выпить воды»."
        let time = NSTextField(string: "09:00")
        let days = NSPopUpButton(frame: .zero, pullsDown: false)
        days.addItems(withTitles: ["Каждый день", "По будням", "По выходным"])
        let request = NSTextField(string: "")
        request.placeholderString = "Просьба Норе"
        let telegram = NSButton(checkboxWithTitle: "Ответ в Telegram", target: nil, action: nil)
        telegram.state = TelegramBridge.chatID == nil ? .off : .on
        let aloud = NSButton(checkboxWithTitle: "Сказать вслух", target: nil, action: nil)
        aloud.state = TelegramBridge.chatID == nil ? .on : .off
        let stack = NSStackView.vertical(spacing: 8, alignment: .leading)
        for view in [time, days, request, telegram, aloud] as [NSView] { stack.addArrangedSubview(view) }
        stack.frame = NSRect(x: 0, y: 0, width: 300, height: 150)
        for field in [time, request] { field.widthAnchor.constraint(equalToConstant: 300).isActive = true }
        alert.accessoryView = stack
        alert.addButton(withTitle: "Добавить")
        alert.addButton(withTitle: "Отмена")
        alert.window.initialFirstResponder = request
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let parts = time.stringValue.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        let text = request.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let hour = parts.first, (0...23).contains(hour), !text.isEmpty else {
            Monitor.shared.toast("Нужно время вида 9:00 и текст просьбы")
            return
        }
        let minute = parts.count > 1 ? min(max(parts[1], 0), 59) : 0
        let weekdays = [[], [2, 3, 4, 5, 6], [1, 7]][max(0, days.indexOfSelectedItem)]
        Schedule.tasks += [ScheduledTask(hour: hour, minute: minute, weekdays: weekdays, request: text,
                                         toTelegram: telegram.state == .on, aloud: aloud.state == .on)]
        show()
    }

    @objc private func dailyOption(_ sender: NSButton) {
        guard let key = sender.identifier?.rawValue else { return }
        UserDefaults.standard.set(sender.state == .on, forKey: key)
    }
    @objc private func habitList() { DailyRoutine.showHabits() }
    @objc private func focus25() { FocusMode.start(minutes: 25); show() }
    @objc private func focus50() { FocusMode.start(minutes: 50); show() }
    @objc private func focusMusic() { FocusMode.start(minutes: 25, music: true); show() }
    @objc private func stopFocus() { FocusMode.stop(); show() }

    @objc private func pickBackgroundPhoto() {
        AvatarPicker.show(title: "Фото на фон", done: "Фото поставлено на фон") { [weak self] url in
            let ok = BackgroundPhoto.set(from: url)
            if ok { DispatchQueue.main.async { [weak self] in self?.show() } }
            return ok
        }
    }

    @objc private func clearBackgroundPhoto() {
        BackgroundPhoto.clear()
        show()
    }

    @objc private func backgroundDimChanged(_ sender: NSSlider) {
        BackgroundPhoto.dim = CGFloat(sender.doubleValue)
    }

    @objc private func buttonSizeChanged(_ sender: NSPopUpButton) {
        guard ButtonSize.options.indices.contains(sender.indexOfSelectedItem) else { return }
        ButtonSize.base = ButtonSize.options[sender.indexOfSelectedItem].scale
        applySizes()
    }

    /// Окно Норы и настройки собираются заново — с новыми размерами.
    private func applySizes() {
        Monitor.shared.onThemeChanged?()
        DispatchQueue.main.async { [weak self] in self?.show() }
    }

    @objc private func glassDensityChanged(_ sender: NSSlider) {
        let wasOff = Glass.level == .off
        Glass.density = sender.doubleValue
        sender.setAccessibilityValueDescription(Glass.level.title)
        // Стекло перекрашивается на лету. Пересобирать окна нужно, только когда стекло
        // включили или выключили совсем, — и только когда ползунок отпустили.
        let released = NSApp.currentEvent?.type == .leftMouseUp || NSApp.currentEvent?.type == .keyDown
        guard released, wasOff != (Glass.level == .off) || pendingGlassRebuild else {
            if wasOff != (Glass.level == .off) { pendingGlassRebuild = true }
            return
        }
        pendingGlassRebuild = false
        Monitor.shared.onThemeChanged?()
        DispatchQueue.main.async { [weak self] in self?.show() }
    }

    /// Во время перетаскивания стекло выключили или включили — окна пересоберутся при отпускании.
    private var pendingGlassRebuild = false

    @objc private func exportTheme() { ThemeShare.exportFile(from: window) }
    @objc private func copyTheme() { ThemeShare.copyText() }
    @objc private func importTheme() { ThemeShare.importFile(from: window) }
    @objc private func pasteTheme() { ThemeShare.pasteText() }

    private func refreshQuietMode() {
        guard let row = quietModeRow else { return }
        let preference = Monitor.shared.quietPreference
        row.toggle.state = preference.isActive(at: Date()) ? .on : .off
        if case let .until(deadline) = preference, row.toggle.state == .on {
            row.setSubtitle("Включён до \(Monitor.quietTimeLabel(deadline))")
        } else {
            row.setSubtitle("Отвечает, только если спросить")
        }
    }

    @objc private func quietDurationChosen(_ sender: NSMenuItem) {
        let monitor = Monitor.shared
        monitor.toast(monitor.setQuietMode(minutes: sender.tag))
    }

    @objc private func quickShortcutChanged(_ sender: NSPopUpButton) {
        let index = sender.indexOfSelectedItem
        QuickNora.shortcutID = QuickNora.shortcuts.indices.contains(index) ? QuickNora.shortcuts[index].id : "off"
        if QuickNora.shortcutID != "off", !QuickNora.isRegistered {
            Monitor.shared.toast("Это сочетание уже занято другой программой. Выберите другое")
        } else if let title = QuickNora.shortcut?.title {
            Monitor.shared.toast("Быстрый вызов Норы: \(title)")
        }
    }

    @objc private func resetCharacter() {
        let alert = NSAlert()
        alert.messageText = "Сбросить манеру общения?"
        alert.informativeText = "Нора забудет накопленные признаки и пожелания к стилю."
        alert.addButton(withTitle: "Сбросить")
        alert.addButton(withTitle: "Отмена")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        NoraCharacter.shared.reset()
        show()
    }

    @objc private func replyToneChanged(_ sender: NSPopUpButton) {
        guard NoraReplyTone.allCases.indices.contains(sender.indexOfSelectedItem) else { return }
        NoraReplyTone.current = NoraReplyTone.allCases[sender.indexOfSelectedItem]
    }

    @objc private func openSpeechDictionary() { SpeechDictionaryEditor.show() }

    @objc private func openVoiceGuideFromSettings() { ShortcutSheetWindow.show(.voice) }
    @objc private func openVoicePickerFromSettings() { VoicePickerWindow.show() }

    @objc private func volumeChanged(_ sender: NSSlider) {
        Monitor.shared.responseVolume = sender.doubleValue
        // Ползунок отпустили — короткая фраза на новой громкости.
        if NSApp.currentEvent?.type == .leftMouseUp { Monitor.shared.speak("Так меня слышно?") }
    }

    @objc private func pickModel(_ sender: NSPopUpButton) {
        let saved = AIProviders.saved
        guard let item = sender.selectedItem, saved.indices.contains(item.tag) else { return }
        AIProviders.select(saved[item.tag])
        show()
    }

    @objc private func checkAIConnection(_ sender: NSButton) {
        let provider = AIProviders.current
        let key = AIProviders.key(of: provider) ?? ""
        (sender as? PillButton)?.setLoading(true)
        sender.title = "Проверяю подключение…"
        Task { @MainActor [weak self, weak sender] in
            defer {
                (sender as? PillButton)?.setLoading(false)
                sender?.title = "Проверить подключение"
            }
            let start = ProcessInfo.processInfo.systemUptime
            let model = provider.effectiveModel
            var components = URLComponents(string: provider.baseURL)
            components?.user = nil
            components?.password = nil
            components?.query = nil
            components?.fragment = nil
            let address = components?.string ?? "Проверьте формат адреса"
            let verdict: ConnectionVerdict
            if key.isEmpty && (provider.preset?.needsKey ?? false) {
                verdict = .noKey
            } else {
                do {
                    _ = try await AITextStream.run(provider: provider, key: key, system: "", content: "ping", probe: true)
                    verdict = ConnectionVerdict.classify(status: 200, payload: Data("{}".utf8), claude: provider.isClaude)
                } catch let failure as AITextStream.Failure {
                    verdict = ConnectionVerdict.from(failure)
                } catch {
                    verdict = .noNetwork(detail: error.localizedDescription)
                }
            }
            let milliseconds = Int((ProcessInfo.processInfo.systemUptime - start) * 1_000)
            let result = verdict.withTiming(milliseconds: milliseconds, withoutKey: key.isEmpty)
            let alert = NSAlert()
            alert.messageText = result.title
            alert.informativeText = [result.advice, result.detail.map { "Ответ сервиса: " + $0 },
                                     "Адрес: " + address, "Модель: " + model,
                                     "Время: \(milliseconds) мс"].compactMap { $0 }.joined(separator: "\n")
            alert.alertStyle = result.isSuccess ? .informational : .warning
            alert.addButton(withTitle: "Готово")
            if let window = self?.window { alert.beginSheetModal(for: window, completionHandler: nil) }
        }
    }

    @objc private func addModel() { AIProviders.showSettings(adding: true) { [weak self] in self?.show() } }

    @objc private func editModel() { AIProviders.showSettings { [weak self] in self?.show() } }

    @objc private func removeModel() {
        let provider = AIProviders.current
        let alert = NSAlert()
        alert.messageText = "Убрать «\(AIProviders.listTitle(provider))»?"
        alert.informativeText = "Модель пропадёт из списка, её отдельный ключ удалится."
        alert.addButton(withTitle: "Убрать")
        alert.addButton(withTitle: "Отмена")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        AIProviders.remove(provider)
        show()
    }

    @objc private func pickLanguage(_ sender: NSPopUpButton) {
        guard let name = sender.selectedItem?.representedObject as? String ?? sender.titleOfSelectedItem else { return }
        Localizer.shared.language = name
        show()
    }

    @objc private func translateYourself() {
        Localizer.shared.startEditing()
        NSApp.mainWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func deleteLanguage() {
        let name = Localizer.shared.language
        let alert = NSAlert()
        alert.messageText = "Удалить язык «\(name)»?"
        alert.informativeText = "Нора вернётся к русскому. Файл языка удалится."
        alert.addButton(withTitle: "Удалить")
        alert.addButton(withTitle: "Отмена")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Localizer.shared.deleteCustom(name)
        show()
    }

    /// Картинка с этого Mac: обрезается до квадрата по центру.
    /// Своё окно выбора картинки: последние картинки, вставка из буфера и перетаскивание.
    @objc private func pickAvatar() {
        AvatarPicker.show()
    }

    @objc private func removeAvatar() {
        Profile.removeAvatar()
        show()
    }

    @objc private func lockNow() {
        guard AppLock.enabled else {
            Monitor.shared.toast("Сначала включите «Вход по паролю Apple»")
            return
        }
        AppLock.shared.lock()
    }

    @objc private func openClipboardHistory() {
        ClipboardHistoryWindowController.shared.showPanel()
    }

    @objc private func openTextTemplates() {
        TextTemplatesWindowController.show()
    }

    @objc private func openActiveDictation() {
        DictationOverlayController.shared.presentRecording()
    }

    @objc private func speechLanguageChanged(_ sender: NSPopUpButton) {
        let modes = SpeechLanguageMode.allCases
        let idx = sender.indexOfSelectedItem
        guard modes.indices.contains(idx) else { return }
        SpeechLanguageStore.shared.mode = modes[idx]
    }

    @objc private func cancelWhisperDownload() {
        WhisperSpeech.cancelDownload()
        Monitor.shared.toast("Загрузка модели Whisper отменена")
        show()
    }

    @objc private func configureSearchFolders() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Добавить в поиск"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            FolderSearchScopeStore.shared.addFolder(url)
        }
        Monitor.shared.toast("Папки поиска обновлены: \(FolderSearchScopeStore.shared.existingFolders().count)")
    }

    @objc private func memorySummaryThresholdChanged(_ sender: NSPopUpButton) {
        let choices = [10, 20, 30, 50]
        let idx = sender.indexOfSelectedItem
        guard choices.indices.contains(idx) else { return }
        var s = Monitor.shared.memorySummarySettings
        s.messageThreshold = choices[idx]
        Monitor.shared.memorySummarySettings = s
    }

    /// Имя для подписи в боковой панели.
    @objc private func editName() {
        let alert = NSAlert()
        alert.messageText = "Как вас подписывать?"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = Profile.name
        alert.accessoryView = field
        alert.addButton(withTitle: "Сохранить")
        alert.addButton(withTitle: "Отмена")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Profile.name = field.stringValue
        show()
    }

    /// Имя пользователя: поле с «@» и подсказкой под ним — свободно или что не так.
    @objc private func editUsername() {
        let alert = NSAlert()
        alert.messageText = "Имя пользователя"
        alert.informativeText = "Как в Telegram: латиница, цифры и «_», от 5 до 32 символов, начинается с буквы. "
            + "Короткие имена из 1–2 букв тоже можно, но таких всего два."
        let field = NSTextField(frame: NSRect(x: 0, y: 26, width: 300, height: 24))
        field.placeholderString = "@username"
        field.stringValue = Profile.handle
        let status = NSTextField(labelWithString: "")
        status.frame = NSRect(x: 0, y: 0, width: 300, height: 18)
        status.font = Theme.text(11.5)
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 52))
        box.addSubview(field)
        box.addSubview(status)
        alert.accessoryView = box
        alert.addButton(withTitle: "Сохранить")
        alert.addButton(withTitle: "Отмена")
        let checker = UsernameChecker(status: status)
        field.delegate = checker
        checker.check(field.stringValue)
        alert.window.initialFirstResponder = field
        while alert.runModal() == .alertFirstButtonReturn {
            guard let problem = Profile.setUsername(field.stringValue) else {
                show()
                return
            }
            status.stringValue = problem
            status.textColor = Theme.warn
        }
        withExtendedLifetime(checker) {}
    }

    @objc private func loginYandex() { ServicePlayer.shared.showLogin(.yandex) }

    @objc private func loginService(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let service = MusicService(rawValue: raw) else { return }
        ServicePlayer.shared.showLogin(service)
    }

    @objc private func openEqualizer() { NotificationCenter.default.post(name: .noraOpenEqualizer, object: nil) }

    @objc private func openAudioFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Monitor.shared.toast(Monitor.shared.playFile(at: url))
        }
    }

    @objc private func openAppleMusic() { NSWorkspace.shared.open(URL(string: "music://")!) }
    @objc private func openSpotifyApp() { NSWorkspace.shared.open(URL(string: "spotify://")!) }
    @objc private func openYandexApp() {
        if let url = URL(string: "yandexmusic://"), NSWorkspace.shared.open(url) { return }
        NSWorkspace.shared.open(URL(string: "https://music.yandex.ru/")!)
    }

    @objc private func openAppearance() {
        // «Оформление» — 19-й раздел (номер 18).
        NotificationCenter.default.post(name: .noraOpenScreen, object: 18)
    }
}

/// Проверяет имя пользователя на лету, пока его печатают.
private final class UsernameChecker: NSObject, NSTextFieldDelegate {
    let status: NSTextField

    init(status: NSTextField) {
        self.status = status
    }

    func controlTextDidChange(_ note: Notification) {
        guard let field = note.object as? NSTextField else { return }
        // «@» всегда впереди, как в Telegram.
        let bare = field.stringValue.replacingOccurrences(of: "@", with: "")
        if field.stringValue != "@" + bare, !bare.isEmpty { field.stringValue = "@" + bare }
        check(field.stringValue)
    }

    func check(_ text: String) {
        let name = text.replacingOccurrences(of: "@", with: "").lowercased()
        guard !name.isEmpty else { status.stringValue = ""; return }
        if let problem = Profile.usernameProblem(name) {
            status.stringValue = problem
            status.textColor = Theme.warn
        } else {
            status.stringValue = "@\(name) свободно ✓"
            status.textColor = Theme.good
        }
    }
}

final class SettingsScreen: ScreenView {
    init() {
        super.init(title: "Настройки", subtitle: "Параметры Норы", symbol: "gearshape", useScaffold: true)
        addRow(SettingsWindow.shared.makeEmbeddedContent())
    }

    override func refresh(_ monitor: Monitor) {
        SettingsWindow.shared.refreshActionConfirmation(monitor)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }
}

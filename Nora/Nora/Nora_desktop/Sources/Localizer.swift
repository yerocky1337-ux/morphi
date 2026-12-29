import AppKit

// MARK: - Языки интерфейса

/// Язык Норы: русский (как написан код), встроенный английский или свой — с названием,
/// сохранённый в ~/.nora/languages/<название>.json. Переводчик обходит окна Норы и меняет
/// подписи, кнопки, подсказки и меню по таблице «как было → как стало». Исходный текст
/// запоминается у каждого представления, поэтому вернуть русский можно в любой момент.
@MainActor
final class Localizer: NSObject {

    static let shared = Localizer()
    nonisolated static let russian = "Русский"
    nonisolated static let english = "English"

    private let defaultsKey = "nora_language"
    private static let catalog = try? LocalizationCatalog(bundle: .main)
    /// Текущая таблица перевода; пустая — русский.
    private(set) var table: [String: String] = [:]
    private var timer: Timer?
    /// Режим перевода: щелчок по тексту меняет его, а не нажимает.
    private(set) var editing = false
    private var draft: [String: String] = [:]
    private var monitor: Any?
    private var banner: NSPanel?

    /// Самотест и проверка раскладки сверяют русские подписи — для них перевод выключен.
    private var disabled: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["NORA_SELF_TEST"] != nil || env["NORA_LAYOUT_CHECK"] != nil
    }

    var language: String {
        get {
            if disabled { return Self.russian }
            // Служебно: NORA_LANGUAGE=English — снимки на другом языке, не трогая настройки.
            if let forced = ProcessInfo.processInfo.environment["NORA_LANGUAGE"] { return forced }
            return UserDefaults.standard.string(forKey: defaultsKey) ?? Self.russian
        }
        set {
            UserDefaults.standard.set(newValue, forKey: defaultsKey)
            load()
            applyEverywhere()
        }
    }

    /// Все языки для выбора: русский, английский и свои.
    var languages: [String] { [Self.russian, Self.english] + customLanguages }

    var customLanguages: [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.map { $0.deletingPathExtension().lastPathComponent }.sorted()
    }

    nonisolated static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".nora/languages")
    }

    private nonisolated static func file(_ name: String) -> URL {
        let safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return folder.appendingPathComponent(safe + ".json")
    }

    nonisolated static func table(for name: String) -> [String: String] {
        switch name {
        case russian: return [:]
        case english: return englishPack
        default:
            guard let data = try? Data(contentsOf: file(name)),
                  let stored = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
            return stored
        }
    }

    func start() {
        load()
        // Экраны строятся заново при переключении — подхватываем новые подписи раз в секунду.
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.table.isEmpty || self.editing else { return }
                self.applyEverywhere()
            }
        }
        // Контекстные меню собираются на лету — переводим в момент открытия.
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, let menu = note.object as? NSMenu else { return }
            MainActor.assumeIsolated { self.apply(to: menu) }
        }
        applyEverywhere()
    }

    private func load() {
        table = Self.table(for: language)
    }

    private func replaceDraft(_ value: String?, for key: String) {
        draft[key] = value
        if key == "Нора" { draft.removeValue(forKey: "Nora") }
    }

    func deleteCustom(_ name: String) {
        try? FileManager.default.removeItem(at: Self.file(name))
        if language == name { language = Self.russian }
    }

    // MARK: Перевод

    /// Перевод строки: точное совпадение; подписи разделов в верхнем регистре сверяются без регистра.
    func localized(_ key: String) -> String {
        let value = translate(key)
        guard value == key, !editing, !disabled, table[key] == nil,
              language == Self.english || language == Self.russian,
              let hit = Self.catalog?.localized(key, locale: language == Self.english ? "en" : "ru"),
              WorkspaceNavigation.allowsLocalizedTitle(hit, for: key, layout: .active, translations: table)
        else { return value }
        return hit
    }

    func localizedPlural(_ key: String, count: Int) -> String {
        if let template = (editing ? draft : table)[key] {
            return template.replacingOccurrences(of: "%lld", with: String(count))
        }
        return Self.catalog?.localizedPlural(key, count: count, locale: language == Self.english ? "en" : "ru") ?? key
    }

    func translate(_ original: String) -> String {
        let active = editing ? draft : table
        guard !active.isEmpty, !original.isEmpty else { return original }
        func lookup(_ key: String) -> String? {
            guard let hit = active[key],
                  WorkspaceNavigation.allowsLocalizedTitle(hit, for: key, layout: .active, translations: active)
            else { return nil }
            return hit
        }
        if original == "Nora", let hit = lookup("Нора") { return hit }
        if let hit = lookup(original) { return hit }
        if original == "Нора", let hit = lookup("Nora") { return hit }
        let trimmed = original.trimmingCharacters(in: .whitespaces)
        if trimmed != original, let hit = lookup(trimmed) { return original.replacingOccurrences(of: trimmed, with: hit) }
        if original == original.uppercased(), original != original.lowercased() {
            if let key = active.keys.first(where: { $0.uppercased() == original }), let hit = lookup(key) { return hit.uppercased() }
        }
        return original
    }

    /// Set a live label without showing the untranslated text between refreshes.
    func setText(_ original: String, on field: NSTextField) {
        let rendered = disabled ? original : translate(original)
        objc_setAssociatedObject(field, &Keys.text, [original, rendered], .OBJC_ASSOCIATION_RETAIN)
        if field.stringValue != rendered { field.stringValue = rendered }
    }

    /// По умолчанию текст уже русский. Когда человек вернулся с другого языка,
    /// нужно восстановить оригиналы даже у снятых с окна, кэшированных экранов.
    private let localizedScreens = NSHashTable<NSView>.weakObjects()

    func applyNavigation(screen: NSView, sidebar: NSView, heading: NSTextField?) {
        guard !disabled else { return }
        if !table.isEmpty || editing {
            apply(to: screen)
            apply(to: sidebar)
            if let heading { apply(to: heading) }
        } else if localizedScreens.contains(screen) {
            apply(to: screen)
        }
    }

    func applyEverywhere() {
        guard !disabled else { return }
        for window in NSApp.windows where window !== banner {
            if let content = window.contentView { apply(to: content) }
            if let title = translated(window, key: &Keys.windowTitle, current: window.title) { window.title = title }
        }
        if let menu = NSApp.mainMenu { apply(to: menu) }
    }

    func apply(to view: NSView) {
        if view is ScreenView {
            if table.isEmpty && !editing { localizedScreens.remove(view) }
            else { localizedScreens.add(view) }
        }
        if let tip = view.toolTip, let new = translated(view, key: &Keys.toolTip, current: tip) { view.toolTip = new }
        switch view {
        case let field as NSTextField:
            if let placeholder = field.placeholderString,
               let new = translated(field, key: &Keys.placeholder, current: placeholder) { field.placeholderString = new }
            if !field.isEditable {
                let current = field.attributedStringValue
                if let new = translated(field, key: &Keys.text, current: current.string) {
                    // Обычная подпись — просто текст: цвет и шрифт остаются у поля и меняются дальше
                    // (подсветка в меню). Раньше цвет «застывал» в тексте — часть подписей была белой, часть серой.
                    let styled = current.length > 0 && current.attribute(.kern, at: 0, effectiveRange: nil) != nil
                    if styled { field.attributedStringValue = restyled(current, with: new) } else { field.stringValue = new }
                }
            }
        case let popup as NSPopUpButton:
            if let menu = popup.menu { apply(to: menu) }
        case let button as NSButton:
            let current = button.attributedTitle
            if !current.string.isEmpty, let new = translated(button, key: &Keys.text, current: current.string) {
                if current.length > 0, !(current.attributes(at: 0, effectiveRange: nil).isEmpty) {
                    button.attributedTitle = restyled(current, with: new)
                } else {
                    button.title = new
                }
            }
        case let segments as NSSegmentedControl:
            for index in 0..<segments.segmentCount {
                guard let label = segments.label(forSegment: index) else { continue }
                var originals = objc_getAssociatedObject(segments, &Keys.segments) as? [Int: (String, String)] ?? [:]
                let known = originals[index]
                let original = (known != nil && known!.1 == label) ? known!.0 : label
                let new = translate(original)
                originals[index] = (original, new)
                objc_setAssociatedObject(segments, &Keys.segments, originals, .OBJC_ASSOCIATION_RETAIN)
                if new != label { segments.setLabel(new, forSegment: index) }
            }
        case let item as NSTabView:
            for tab in item.tabViewItems {
                if let title = translated(tab, key: &Keys.text, current: tab.label) { tab.label = title }
            }
        default:
            break
        }
        for sub in view.subviews { apply(to: sub) }
    }

    func apply(to menu: NSMenu) {
        if let new = translated(menu, key: &Keys.text, current: menu.title) { menu.title = new }
        for item in menu.items {
            if let new = translated(item, key: &Keys.text, current: item.title) { item.title = new }
            if let sub = item.submenu { apply(to: sub) }
        }
    }

    /// Новый текст для объекта или nil, если менять нечего. Исходник хранится при объекте:
    /// если текст поменял сам экран (счётчик, имя), новый текст становится исходником.
    private func translated(_ object: NSObject, key: UnsafeRawPointer, current: String) -> String? {
        let pair = objc_getAssociatedObject(object, key) as? [String]
        let original = (pair?.count == 2 && pair![1] == current) ? pair![0] : current
        let new = translate(original)
        if pair?.first != original || pair?.last != new {
            objc_setAssociatedObject(object, key, [original, new], .OBJC_ASSOCIATION_RETAIN)
        }
        return new == current ? nil : new
    }

    /// Исходный (русский) текст объекта — для режима перевода.
    func original(of object: NSObject, current: String) -> String {
        let pair = objc_getAssociatedObject(object, &Keys.text) as? [String]
        return (pair?.count == 2 && pair![1] == current) ? pair![0] : current
    }

    static func previewCheck() -> Bool {
        let localizer = Localizer()
        let label = NSTextField(labelWithString: "Nora")
        let popup = NSPopUpButton()
        popup.addItem(withTitle: "Профиль")
        let root = NSView()
        root.addSubview(label)
        root.addSubview(popup)
        localizer.table = ["Нора": "Искра", "Профиль": "Личная карточка"]
        localizer.apply(to: root)
        guard label.stringValue == "Искра", popup.item(at: 0)?.title == "Личная карточка" else { return false }
        localizer.table = [:]
        localizer.apply(to: root)
        return label.stringValue == "Nora" && popup.item(at: 0)?.title == "Профиль"
    }

    private func restyled(_ current: NSAttributedString, with text: String) -> NSAttributedString {
        guard current.length > 0 else { return NSAttributedString(string: text) }
        return NSAttributedString(string: text, attributes: current.attributes(at: 0, effectiveRange: nil))
    }

    @MainActor private enum Keys {
        static var text = 0
        static var placeholder = 0
        static var toolTip = 0
        static var windowTitle = 0
        static var segments = 0
    }

    // MARK: Режим перевода

    /// Щелчок по любой подписи или кнопке открывает поле: что написать вместо неё.
    /// Основа — текущий язык; «Сохранить как язык…» записывает всё под своим названием.
    func startEditing() {
        guard !editing else { return }
        draft = table
        editing = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            // Окна-вопросы (свои и системные) работают как обычно: щелчок по «Готово» не должен
            // открывать ещё одно окно перевода — иначе окна копились стопкой и Нора застревала.
            guard let self, self.editing, NSApp.modalWindow == nil, !self.editingOpen,
                  let window = event.window, window !== self.banner, !(window is NSPanel),
                  window.attachedSheet == nil, let content = window.contentView else { return event }
            let point = content.convert(event.locationInWindow, from: nil)
            if let segments = self.segmentTarget(content.hitTest(point)),
               let index = self.segmentIndex(in: segments, event: event),
               let label = segments.label(forSegment: index), !label.isEmpty {
                let known = self.originalSegmentLabel(segments, index: index, current: label)
                self.edit(original: known, current: label)
                return nil
            }
            guard let target = self.textTarget(content.hitTest(point)), !(target is NSPopUpButton) else { return event }
            self.edit(target)
            return nil
        }
        showBanner()
        applyEverywhere()
    }

    func stopEditing() {
        editing = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        banner?.orderOut(nil)
        banner = nil
        load()
        applyEverywhere()
    }

    /// Ближайшая к щелчку подпись или кнопка с текстом.
    private func textTarget(_ hit: NSView?) -> NSView? {
        var view = hit
        while let current = view {
            if let field = current as? NSTextField, !field.isEditable, !field.stringValue.isEmpty { return field }
            if let button = current as? NSButton, !button.title.isEmpty { return button }
            view = current.superview
        }
        return nil
    }

    private func segmentTarget(_ hit: NSView?) -> NSSegmentedControl? {
        var view = hit
        while let current = view {
            if let segments = current as? NSSegmentedControl, segments.segmentDistribution == .fillEqually { return segments }
            view = current.superview
        }
        return nil
    }

    private func segmentIndex(in control: NSSegmentedControl, event: NSEvent) -> Int? {
        let point = control.convert(event.locationInWindow, from: nil)
        guard control.segmentCount > 0, control.bounds.width > 0, control.bounds.contains(point) else { return nil }
        return min(control.segmentCount - 1, Int((point.x - control.bounds.minX) / control.bounds.width * CGFloat(control.segmentCount)))
    }

    private func originalSegmentLabel(_ control: NSSegmentedControl, index: Int, current: String) -> String {
        let labels = objc_getAssociatedObject(control, &Keys.segments) as? [Int: (String, String)]
        if let label = labels?[index], label.1 == current { return label.0 }
        return current
    }

    /// Окно «Как написать вместо этого?» уже открыто.
    private var editingOpen = false

    private func edit(_ target: NSView) {
        let current = (target as? NSTextField)?.stringValue ?? (target as? NSButton)?.title ?? ""
        let original = self.original(of: target, current: current)
        edit(original: original == "Nora" ? "Нора" : original, current: current)
    }

    @objc private func editAppName() { edit(original: "Нора", current: translate("Нора")) }

    private func edit(original: String, current: String) {
        editingOpen = true
        defer { editingOpen = false }
        let alert = NSAlert()
        alert.messageText = "Как написать вместо этого?"
        alert.informativeText = "Было: «\(original)»"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.stringValue = draft[original] ?? current
        alert.accessoryView = field
        alert.addButton(withTitle: "Готово")
        alert.addButton(withTitle: "Отмена")
        alert.addButton(withTitle: "Вернуть исходный")
        alert.window.initialFirstResponder = field
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            replaceDraft(text.isEmpty || text == original ? nil : text, for: original)
        case .alertThirdButtonReturn:
            replaceDraft(nil, for: original)
        default:
            return
        }
        applyEverywhere()
    }

    @objc private func saveDraft() {
        let alert = NSAlert()
        alert.messageText = "Название языка"
        alert.informativeText = "Под этим названием язык появится в настройках. Изменено строк: \(draft.count)."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        let current = language
        field.stringValue = (current == Self.russian || current == Self.english) ? "" : current
        field.placeholderString = "Например: Мой русский"
        alert.accessoryView = field
        alert.addButton(withTitle: "Сохранить и применить")
        alert.addButton(withTitle: "Отмена")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != Self.russian, name != Self.english else {
            Monitor.shared.toast("Нужно своё название — не «Русский» и не «English»")
            return
        }
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(draft), (try? data.write(to: Self.file(name), options: .atomic)) != nil else {
            Monitor.shared.toast("Не получилось сохранить язык")
            return
        }
        UserDefaults.standard.set(name, forKey: defaultsKey)
        stopEditing()
        Monitor.shared.toast("Язык «\(name)» сохранён и включён")
        NotificationCenter.default.post(name: .noraLanguageChanged, object: nil)
    }

    @objc private func cancelEditing() { stopEditing() }

    /// Полоска сверху: что происходит и как выйти.
    private func showBanner() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 48),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        let box = NSView()
        box.wantsLayer = true
        box.layer?.cornerRadius = 14
        box.layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.96).cgColor
        box.appearance = NSAppearance(named: .darkAqua)
        let label = makeLabel("Режим перевода — щёлкните по любому тексту в Норе", font: Theme.text(12.5, .medium), color: .white)
        let save = makePillButton("Сохранить как язык…", symbol: "square.and.arrow.down", style: .accent, height: 28,
                                  target: self, action: #selector(saveDraft))
        let quit = makePillButton("Выйти", height: 28, target: self, action: #selector(cancelEditing))
        let row = NSStackView.horizontal(spacing: 10)
        row.translatesAutoresizingMaskIntoConstraints = false
        let appName = makePillButton("Название Норы…", height: 28, target: self, action: #selector(editAppName))
        [label, appName, save, quit].forEach { row.addArrangedSubview($0) }
        box.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -10),
            row.centerYAnchor.constraint(equalTo: box.centerYAnchor),
        ])
        panel.contentView = box
        let width = max(560, row.fittingSize.width + 26)
        let anchor = NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible && $0.canBecomeMain }
        let frame = anchor?.frame ?? NSScreen.main?.visibleFrame ?? .zero
        panel.setFrame(NSRect(x: frame.midX - width / 2, y: frame.maxY - 48 - 44, width: width, height: 48), display: true)
        panel.orderFrontRegardless()
        banner = panel
    }
}

extension Notification.Name {
    /// Язык сменился или сохранён свой — настройки перерисовывают список.
    static let noraLanguageChanged = Notification.Name("noraLanguageChanged")
}

// MARK: - Английский

extension Localizer {
    nonisolated static let englishPack: [String: String] = [
        "Рабочее пространство": "Workspace",
        "Библиотека": "Library",
        "Нора и Mac": "Nora and Mac",
        "Вид интерфейса": "Interface layout",
        "Классический": "Classic",
        "Новый": "New",
        "Перезапустить Нору": "Restart Nora",
        "Выбранный интерфейс откроется после перезапуска.": "The selected layout opens after restart.",
        "Управление Mac": "Mac controls",
        "Музыка и звук": "Music and sound",
        "Приложения и сайты": "Apps and websites",
        "Голосовые команды не найдены": "No matching voice commands",
        "Поиск голосовых команд": "Search voice commands",
        "Голосовые команды": "Voice commands",
        "Еженедельно": "Weekly",
        "Остановить запись": "Stop recording",
        "Остановить озвучку": "Stop speaking",
        "Настройки голоса": "Voice settings",
        "Поиск горячих клавиш": "Search keyboard shortcuts",
        "Сочетания не найдены": "No matching shortcuts",
        "В меню пока нет сочетаний клавиш.": "The menu has no keyboard shortcuts.",
        "Действия чата": "Chat actions",
        "Настройки ассистента": "Assistant settings",
        "Экспорт разговора": "Export conversation",
        "Экспорт в Markdown…": "Export as Markdown…",
        "Экспорт в PDF…": "Export as PDF…",
        "Состояние Mac": "Mac status",
        "Управление модулями Норы": "Manage Nora modules",
        "Текстовый чат и действия на Mac": "Text chat and actions on Mac",
        // Разделы
        "Обзор": "Overview", "Ассистент": "Assistant", "Виджеты": "Widgets", "Музыка": "Music",
        "Заметки": "Notes", "Покупки": "Shopping", "Напоминания": "Reminders", "Таймеры": "Timers",
        "Будильник": "Alarm", "Дела": "Tasks", "Новости": "News", "Погода": "Weather", "Память": "Memory",
        "Оформление": "Appearance", "Устройство": "Device", "Календарь": "Calendar", "Расширения": "Extensions",
        "Приложения": "Apps",
        "Файлы": "Files",
        "Журнал действий": "Action history",
        "Поиск по журналу": "Search history",
        "Фильтр журнала": "History filter",
        "Недавние": "Recent",
        "Закреплённые": "Pinned",
        "Открепить": "Unpin",
        "Закрепить команду": "Pin command",
        "Это имя можно будет произнести после слов «Повтори команду».": "Use this name after saying «Повтори команду».",
        "Название команды": "Command name",
        "Закрепите действие, чтобы повторить его фразой «Повтори команду» и её названием.": "Pin an action to run it again by saying «Повтори команду» followed by its name.",
        "Закреплённых команд пока нет.": "No pinned commands yet.",
        "Новые действия появятся здесь.": "New actions will appear here.",
        "Совпадений нет.": "No matches.",
        "Открыть палитру": "Open search palette",
        "Поиск по Норе (⌘K)": "Search Nora (⌘K)",
        "Планирование": "Planning",
        "Медиа и утилиты": "Media and utilities",
        "Инструменты": "Tools",
        "Умный дом": "Home",
        "Сервер умного дома…": "Home server…",
        "Освещение и состояние комнат": "Lighting and room status",
        "Интерфейс, цвета, значок и аватар": "Interface, colors, icon, and avatar",
        "Цвет и фон": "Color and background",
        "Раздел оформления": "Appearance category",
        "Предпросмотр окна": "Window preview",
        "Значок в Доке": "Dock icon",
        "Активный интерфейс": "Active interface",
        "Открыть вкладку «Аватар»": "Open Avatar",
        "Быстрый переход к настройкам": "Jump to settings section",
        "Инструменты Норы…": "Nora Tools…",
        "Искать текст песни в интернете": "Find lyrics online",
        "Для поиска передаются только название, исполнитель, альбом и длительность. Если выключить, доступны только ваши файлы .lrc и .txt.": "Only the title, artist, album and duration are sent for lookup. Turn this off to use local .lrc and .txt files only.",
        "Не удалось загрузить текст": "Couldn’t load lyrics",
        "Для этого трека нет текста": "No lyrics for this track",
        "Текст без синхронизации": "Unsynced lyrics",
        "Инструментал": "Instrumental",
        "Найти текст онлайн": "Find lyrics online",
        "Импортировать .lrc": "Import .lrc",
        "Повторить поиск": "Retry search",
        "Активная строка": "Current line",
        "Ищу текст песни…": "Finding lyrics…",
        "Синхронно": "Synced",
        "Как показывать текст песни": "Lyrics display mode",
        "Для этого трека нет текста с временными метками.": "Timed lyrics are unavailable for this track.",
        "На Genius текст не найден.": "Lyrics are unavailable on Genius.",
        "Синхронизация · LRCLIB": "Synced lyrics · LRCLIB",
        "Кобальт": "Cobalt",
        "Малина": "Raspberry",
        "Нефрит": "Jade",
        "Фиолетовый": "Violet",
        "Фиолетовая": "Violet",
        "Размер кнопок": "Button size",
        "Добавьте шаги в редакторе сценария.": "Add steps in the scenario editor.",
        "Проверьте порядок шагов перед запуском.": "Check the order before you start.",
        "Исправьте недоступные шаги в редакторе сценария.": "Fix unavailable steps in the scenario editor.",
        "Шаги сценария": "Scenario steps",
        "Файл или папка не найдены.": "File or folder not found.",
        "Приложение не найдено.": "App not found.",
        "Проверьте адрес сайта.": "Check the website address.",
        "Проверьте адрес или приложение для его открытия.": "Check the address or the app that opens it.",
        "Введите команду.": "Enter a command.",
        "Для этой команды нужен подключённый ИИ.": "Connect an AI provider for this command.",
        "Откройте предпросмотр голосом": "Open a preview by voice",
        "Категории поиска": "Search categories",
        "Tab и Shift-Tab переключают категории": "Tab and Shift-Tab switch categories",
        "Введите запрос": "Enter a search term",
        "Ищем файлы…": "Searching files…",
        "Команды": "Commands", "Сценарии": "Scenarios", "Группы": "Groups", "Все сценарии": "All scenarios", "Разделы": "Sections", "Список": "List",
        "Поиск по разделам и карточкам…": "Search sections and cards…",
        "Изменить порядок разделов": "Reorder sections", "Закончить смену порядка разделов": "Finish reordering",
        "Свернуть панель до значков": "Collapse sidebar to icons",

        // Меню
        "О Nora Desktop": "About Nora Desktop", "Проверить обновления…": "Check for Updates…",
        "Проверить обновления": "Check for updates", "Правка": "Edit", "Отменить": "Undo", "Повторить": "Redo",
        "Вставить без форматирования": "Paste Without Formatting", "Найти в Норе": "Find in Nora",
        "Вид": "View", "Следующий раздел": "Next Section", "Предыдущий раздел": "Previous Section",
        "Показать/скрыть панель": "Show/Hide Sidebar", "Окно": "Window",

        // Общие кнопки
        "+ Добавить": "+ Add", "Добавить": "Add", "Изменить": "Edit", "Изменить…": "Edit…", "Удалить": "Delete",
        "Сохранить": "Save", "Отмена": "Cancel", "Готово": "Done", "Закрыть": "Close", "Открыть": "Open",
        "Назад": "Back", "Дальше": "Next", "Ещё": "More", "Больше": "More", "Меньше": "Less", "Все": "All",
        "Выбрать": "Choose", "Сбросить": "Reset", "Сброс": "Reset", "Очистить": "Clear", "Обновить": "Refresh",
        "Обновить всё": "Refresh all", "Копировать": "Copy", "Отправить": "Send", "Переименовать": "Rename",
        "Убрать": "Remove", "Запустить": "Run", "Проверить": "Check", "Поставить": "Set", "Заново": "Again",
        "Подробности": "Details", "Примеры": "Examples", "Предпросмотр": "Preview", "Показать в Finder": "Show in Finder",
        "Закрепить": "Pin", "Забыть": "Forget", "Запомнить": "Remember", "Поправить": "Fix", "Сменить…": "Change…",
        "Импорт…": "Import…", "Экспорт…": "Export…", "Восстановить…": "Restore…", "Перенести в…": "Move to…",
        "Найти в…": "Find in…", "Включить": "Turn on", "Выключить": "Turn off", "Стоп": "Stop", "Играть": "Play",
        "Слушать": "Listen", "Говорить": "Speak", "Читать": "Read", "Прочитать": "Read", "Перечитать": "Reread",
        "Перевести": "Translate", "Скриншот": "Screenshot", "Список пуст": "The list is empty",
        "Ничего не нашлось": "Nothing found", "Сегодня": "Today", "сейчас": "now", "или": "or", "минут": "minutes",
        "Каждый день": "Every day", "Название": "Name", "Имя": "Name", "Цвет": "Color", "Размер": "Size",
        "Иконка": "Icon", "Папка": "Folder", "Сайт": "Website", "Приложение": "App", "Команда": "Command",
        "Фраза": "Phrase", "Слово": "Word", "Модель": "Model", "Голос": "Voice", "Громкость": "Volume",
        "Микрофон": "Microphone", "Интернет": "Internet", "Диск": "Disk", "Часы": "Clock", "Курс": "Rate",
        "Мелодия": "Melody", "Виджет": "Widget", "Таймер": "Timer", "Нора": "Nora", "Свой": "Custom",
        "Открыть сайт": "Open website", "Открыть файл": "Open file", "Открыть на сайте": "Open on the website",

        // Настройки и аккаунт
        "Настройки": "Settings", "Настройки Норы": "Nora Settings", "Аккаунт": "Account", "Войти": "Sign in",
        "Выйти": "Sign out", "Войти в аккаунт": "Sign in to account", "Подтвердить почту": "Verify email",
        "Почта": "Email", "Пароль": "Password", "Показать пароль": "Show password", "Забыли пароль?": "Forgot password?",
        "Код подтверждения": "Verification code", "Жду ответа из браузера…": "Waiting for the browser…",
        "Отменить вход": "Cancel sign-in",
        "Вы не вошли — Нора работает, но без синхронизации и почты.": "You're not signed in — Nora works, but without sync.",
        "Нора на экране": "Nora on screen", "Ходит по экрану": "Walks around the screen",
        "Гуляет у краёв экрана": "Strolls along the screen edges", "Ходит за окнами": "Follows windows",
        "Переходит к окну, на которое вы переключились": "Moves to the window you switched to",
        "Болтает вслух": "Talks out loud", "Говорит реплики голосом, а не только в облачке": "Speaks lines aloud, not only in a bubble",
        "Комната за Норой": "Room behind Nora", "Нора стоит в своей комнате, а не прямо на столе": "Nora stands in her room, not right on the desktop",
        "Не беспокоить на время…": "Do not disturb for…",
        "Отвечает, только если спросить": "Responds when asked",
        "Не беспокоить": "Do not disturb", "Не болтает сама и отвечает, только если спросить": "Doesn't chat on her own, answers only when asked",
        "Войдите в Яндекс Музыку, и треки будут играть в Норе целиком, а не отрывком.": "Sign in to Yandex Music — tracks will play in full in Nora, not as a preview.",
        "Войти в Яндекс Музыку": "Sign in to Yandex Music", "Обновления": "Updates",
        "Проверять автоматически": "Check automatically", "Раз в час смотрит iCloud Drive → Nora → Обновления": "Looks in iCloud Drive → Nora → Updates once an hour",
        "Ставить обновления сама": "Install updates automatically", "Новая версия ставится, и Нора перезапускается": "The new version installs and Nora restarts",
        "Нора ставит новую версию и перезапускается. Настройки сохраняются": "The new version installs and Nora restarts — settings are kept",
        "Тема, цвета и иконка…": "Theme, colors and icon…", "Язык": "Language",
        "Синхронизировать через iCloud Drive": "Sync via iCloud Drive",

        // Музыка
        "Медиатека": "Library", "Плейлисты": "Playlists", "Плейлист": "Playlist", "Нравится": "Liked",
        "Ничего не играет": "Nothing is playing", "Добавить в плейлист": "Add to playlist", "Добавить треки": "Add tracks",
        "Создать плейлист": "Create playlist", "Удалить плейлист": "Delete playlist", "Сменить обложку": "Change cover",
        "Обложка: картинка или цвет": "Cover: image or color", "Описание (необязательно)": "Description (optional)",
        "Обновить из Яндекс Музыки": "Refresh from Yandex Music", "Источники музыки": "Music sources",
        "Импорт: Яндекс Музыка, Spotify, SoundCloud": "Import: Yandex Music, Spotify, SoundCloud",
        "Ссылка из Яндекс Музыки, Spotify или SoundCloud": "Link from Yandex Music, Spotify or SoundCloud",
        "Перемешивание": "Shuffle", "Предыдущий трек": "Previous track", "Следующий трек": "Next track",
        "Воспроизведение": "Playback", "Эквалайзер": "Equalizer", "Текст песни": "Lyrics", "Текста нет": "No lyrics",
        "Текст — Genius": "Lyrics — Genius", "Мой топ": "My top", "Мой топ · неделя": "My top · week",
        "Топ песен ": "Top songs ", "Топ исполнителей ": "Top artists ", "Исполнитель · ": "Artist · ",
        "Статистика прослушивания": "Listening stats", "Пока нечего считать": "Nothing to count yet",
        "Сколько и кого вы слушали за неделю, месяц, год и всё время": "How much and whom you listened to this week, month, year and all time",
        "Включите музыку в Норе, Music или Spotify, и Нора начнёт считать время по исполнителям.": "Play music in Nora, Music or Spotify — time per artist will be counted automatically.",
        "Медиатека, плейлисты и плеер. Треки из Яндекс Музыки, Spotify, Music и файлов на этом Mac": "Library, playlists and player · Music, Spotify, Yandex Music or files on this Mac",
        "Действует на треки, которые Нора играет сама (файлы). ": "Applies to tracks Nora plays herself (files). ",
        "Послушать": "Listen", "Обновлено ": "Updated ",

        // Заметки, списки, напоминания
        "Новая заметка": "New note", "Все заметки": "All notes", "Заметок пока нет": "No notes yet",
        "Первая строка становится заголовком. Всё сохраняется само": "First line is the title · everything saves automatically",
        "Голосом: «Нора, запиши…». Или кнопкой ниже.": "By voice: “Nora, write down…” — or with the button below.",
        "Новый товар, Enter добавит": "New item — Enter to add", "Убрать купленное": "Remove bought items",
        "Список с отметками. Купленное уходит вниз": "A checklist — bought items move down",
        "Голосом: «Нора, купить молоко». Или впишите в строку выше.": "By voice: “Nora, buy milk” — or in the field above.",
        "Новое напоминание, Enter добавит": "New reminder — Enter to add", "Напоминаний нет": "No reminders",
        "Нора напомнит в назначенное время, пока она открыта": "Nora will remind you at the right time while the app is open",
        "Голосом: «Нора, напомни через 10 минут…». Или впишите в строку выше.": "By voice: “Nora, remind me in 10 minutes…” — or in the field above.",
        "Новое дело": "New task", "Убрать выполненные": "Remove completed", "Дела со сроком и важностью": "Smart lists, priority and due dates",
        "Таймеров нет": "No timers", "Свой таймер": "Custom timer", "Обратный отсчёт. Таймеры идут, пока Нора открыта": "Countdown · runs while the app is open",
        "Нажмите плитку слева, и время пойдёт. Голосом: «Нора, таймер на 10 минут».": "Tap a tile on the left and it starts. By voice: “Nora, timer for 10 minutes”.",
        "Будильники": "Alarms", "Будильников нет": "No alarms", "Новый будильник": "New alarm",
        "Выберите время слева. Нора разбудит вас и плавно поднимет громкость.": "Pick a time on the left — Nora will wake you and raise the volume gently.",
        "Громкость растёт плавно: мелодия за 20 секунд, музыка за минуту": "The volume rises gently — like a real alarm clock",
        "Введите время (7:30, 0730 или 7.30) и нажмите Enter": "Enter a time: 7:30, 0730 or 7.30 — Enter to set",
        "ЧЧ:ММ": "HH:MM",

        // Календарь, новости, погода
        "Прошлый месяц": "Previous month", "Следующий месяц": "Next month", "Удалить событие": "Delete event",
        "События и отметки Норы на месяц": "Nora's events and marks for the month", "В этот день свободно": "Nothing on this day",
        "Новое событие на этот день, Enter добавит": "New event for this day — Enter to add",
        "Впишите событие в строку выше, и в календаре появится точка.": "Type an event above — a dot will appear in the calendar.",
        "Ближайшие": "Upcoming", "Главное за сегодня": "Today's highlights", "Издания": "Sources",
        "Издания сегодня": "Sources today", "Добавить издание": "Add source", "Убрать издание": "Remove source",
        "Ссылка на издание: lenta.ru": "Source link: lenta.ru", "Читать полностью →": "Read in full →",
        "Заголовки изданий за день и полные статьи без ключей и подписок": "Daily headlines and full articles — no keys or subscriptions",
        "Пока это Лента, Хабр и Google News": "For now — Lenta, Habr and Google News",
        "Города": "Cities", "Свой город, затем Enter": "Your city — Enter", "На три дня": "For three days",
        "Прогноз от wttr.in и Open-Meteo без ключей и регистрации": "wttr.in and Open-Meteo forecast — no keys or sign-up",

        "Единый шлюз Telegram": "Telegram gateway",
        "Настроить шлюз": "Set up gateway", "Свернуть настройки шлюза": "Hide gateway settings",
        "Подключить шлюз": "Connect gateway", "Сохранить комплект…": "Save kit…",
        "HTTPS-адрес шлюза": "Gateway HTTPS address", "Ключ приложения шлюза": "Gateway app key",
        "SHA-256 сертификата": "Certificate SHA-256", "Вернуться к прямому боту": "Switch to direct bot",
        "Для пробуждения Mac тем же ботом запустите шлюз на устройстве в той же сети. Токен BotFather вводится на шлюзе. После подключения привяжите чат кодом выше.": "To wake your Mac with the same bot, run the gateway on a device on the same network. Enter the BotFather token on the gateway. After connecting, pair your chat with the code above.",

        "Не играет": "Not playing", "Весь день": "All day",

        // Ассистент и память
        "Разговор": "Conversation", "Очистить разговор": "Clear conversation", "Скажите Норе": "Tell Nora",
        "Новый чат": "New chat", "История": "History", "История чатов": "Chat history", "Разговоров пока нет": "No conversations yet",
        "Спросите голосом или напишите сообщение": "Ask by voice or type a message",
        "Скажите что-нибудь Норе": "Say something to Nora", "Сказать голосом": "Say by voice", "Ответить Норе…": "Reply to Nora…",
        "Нора отвечает": "Nora replies", "Отвечать голосом": "Reply by voice", "Отвечать ещё и голосом": "Also reply by voice",
        "Нажмите микрофон слева или напишите ниже, и здесь появится разговор.": "Press the mic on the left or type below — the conversation will appear here.",
        "Нажмите микрофон внизу или напишите сообщение — разговор появится здесь.": "Press the mic below or type a message — the conversation will appear here.",
        "Скажите или напишите — Нора ответит и сделает": "Say it or type it — Nora will answer and do it",
        "Напишите Норе: «открой ютуб», «найди в Finder отчёт»…": "Write to Nora: “open YouTube”, “find the report in Finder”…",
        "Слушает, отвечает голосом и выполняет команды на этом Mac": "Listens, replies by voice and runs commands on this Mac",
        "Слушать «Нора»": "Listen for “Nora”", "Слушать / стоп": "Listen / stop", "Стоп после паузы": "Stop after a pause",
        "Если вы замолчали на полторы секунды, Нора отвечает сама": "After a second and a half of silence, Nora replies",
        "Нора слушает в фоне и выполняет фразы со своим именем: «Нора, открой ютуб».": "Nora listens in the background and acts on phrases with her name: “Nora, open YouTube”.",
        "Последняя команда": "Last command", "команд за сессию": "commands this session", "ИИ-помощник": "AI assistant",
        "Нора помнит": "Nora remembers", "Что Нора знает о вас. Она запоминает это сама, пока вы говорите": "What Nora knows about you — she remembers as you talk",
        "Что запомнить? Например: «я люблю горы»": "What to remember? For example: “I love mountains”",
        "Удалить запись": "Delete entry", "Изменить запись": "Edit entry",
        "Фразы Норы": "Nora's phrases", "Фразы Норы…": "Nora's phrases…", "Удалить фразу": "Delete phrase",
        "Придумать сейчас": "Generate now", "Придумывать новые фразы с ИИ": "Generate new phrases with AI",
        "База фраз Норы: что она говорит сама и что придумывает": "Nora's phrase base: what she says and makes up",
        "Голос Норы": "Nora's voice", "Голос Норы…": "Nora's voice…", "Голос…": "Voice…", "Голоса macOS…": "macOS voices…",
        "Темп речи": "Speech rate", "Озвучивать уведомления": "Read notifications aloud",
        "Нора проговаривает входящие вслух": "Nora reads incoming messages aloud",
        "Текст, который Нора прочитает вслух": "Text for Nora to read aloud",
        "Распознавание": "Speech recognition",
        "Уточнять фразы через GigaAM": "Refine phrases with GigaAM",
        "Локальный движок русской речи. Если он не запущен, Нора слушает Apple или Whisper.": "A local Russian speech engine. If it is not running, Nora listens through Apple or Whisper.",
        "Адрес движка": "Engine address",
        "Ключ GigaAM": "GigaAM key",
        "Ключ из консоли GigaAMGUI (gam_…)": "Key from the GigaAMGUI console (gam_…)",
        "Проверить движок": "Test engine",
        "Ключ печатается один раз при первом запуске GigaAMGUI. Без движка Нора слышит через Apple.": "The key is printed once on the first GigaAMGUI launch. Without the engine Nora hears through Apple.",
        "Установка: Tools/install-gigaam.sh, запуск: ~/GigaAMGUI/nora-start.sh. Движок работает только на этом Mac и звук никуда не отправляет.": "Install: Tools/install-gigaam.sh; run: ~/GigaAMGUI/nora-start.sh. The engine runs only on this Mac and never sends audio anywhere.",

        // Обзор, устройство, оформление
        "Дела на сегодня и состояние Mac": "Your day and your Mac at a glance",
        "Сведения о Mac, ресурсы и системные настройки": "Mac info, resources and system settings",
        "Время работы": "Uptime", "Активность": "Activity", "система в норме": "system is fine",
        "Очистить временные": "Clear temporary files", "временные файлы": "temporary files", "Сбросить кэш": "Clear cache",
        "Тема, иконка приложения, цвет фона и свои цвета для каждой зоны": "Theme, icon, background color and custom zone colors",
        "Так выглядит окно Норы с выбранными цветами. Меняется сразу, без перезапуска.": "This is how Nora's window looks with these colors. Changes apply instantly.",
        "Цвет по умолчанию": "Default color", "Выбрать цвет: ": "Choose color: ", "Цвет виджетов: ": "Widget color: ",
        "Кружок открывает палитру, стрелка возвращает цвет по умолчанию.": "Circle — pick a color, arrow — restore the default.",
        "Какие разделы показывать в боковом меню. Скрытые остаются на месте и возвращаются переключателем.": "Which sections to show in the sidebar. Hidden ones keep their place and come back with the switch.",
        "Белая": "White", "Чёрная": "Black", "Чёрный": "Black", "Графит": "Graphite", "Сланец": "Slate",
        "Лес": "Forest", "Ночной": "Night", "Зимний": "Winter", "Классика": "Classic", "Маленький": "Small",
        "Авторы": "Authors", "Аватар": "Avatar", "Показывать аватара на рабочем столе": "Show the avatar on the desktop",
        "Спрятать Нору": "Hide Nora", "Погладить": "Pet", "Покормить": "Feed", "Облачко": "Bubble",
        "Образ": "Look", "Свой образ…": "Custom look…", "Добавить свой образ…": "Add a custom look…",
        "Редактировать образ…": "Edit look…", "Удалить образ": "Delete look", "Удалить этот образ": "Delete this look",

        // Виджеты, расширения, команды, сценарии
        "Добавить виджет": "Add widget", "Убрать виджет": "Remove widget", "Размер виджета": "Widget size",
        "Все виджеты уже на этом столе.": "All widgets are already on this board.", "Удалить стол": "Delete board",
        "Плитки с погодой, музыкой, делами и другими сведениями": "Everything important as tiles — like on iPhone",
        "Стол": "Board", "Например, «Рабочее место»": "For example, “Workspace”",
        "Каталог": "Catalog", "Поиск в каталоге": "Search the catalog", "Встроенные": "Built-in", "Сервисы": "Services",
        "Подключения": "Connections", "Модули": "Modules", "Свои API": "Custom APIs", "Подключить API": "Connect API",
        "Образ Норы и модули. Удалённый модуль перестаёт занимать место": "Modules are optional and take space only while needed",
        "Библиотека, к которой можно добавить свои программы и сайты.": "A library you can add your own apps and websites to.",
        "Сервисы, которые открываются одним щелчком": "Quick access to services — click to open",
        "Программы, сайты и команды, которые запускаются одной кнопкой или голосом": "The apps, sites and commands you need — one click or by voice",
        "Приложения, сайты и папки, которые открываются щелчком или голосом": "Apps, sites and folders — in one click or by voice",
        "Найти приложение…": "Find app…", "программа, сайт, папка": "app, website, folder",
        "Команд пока нет": "No commands yet", "Запускать голосом: «Нора, <название>»": "Run by voice: “Nora, <name>”",
        "Голосом можно открыть любое приложение, даже без команды: «Нора, открой телеграм».": "You can open any app by voice even without a command: “Nora, open Telegram”.",
        "Новый сценарий": "New scenario", "Создать сценарий": "Create scenario", "Открыть редактор сценария": "Open scenario editor",
        "Шаги по порядку": "Steps in order", "Добавить шаг": "Add step", "Убрать шаг": "Remove step",
        "Добавьте шаги кнопками ниже.": "Add steps with the buttons below.", "Выполнить только этот шаг": "Run only this step",
        "Например: Тренировка": "For example: Workout",
        "Жесты": "Gestures", "Мои жесты": "My gestures", "Открыть жесты": "Open gestures", "Научить жест…": "Teach a gesture…",
        "Забыть жест": "Forget gesture", "Разрешить камеру": "Allow camera", "Покажите руку в кадре": "Show your hand to the camera",
        "Общаться с Норой жестами через камеру": "Talk to Nora with gestures via the camera",
        "Слова из жестов появятся здесь": "Words from gestures will appear here",
        "Конвертер": "Converter", "Курсы к рублю": "Rates to the ruble",
        "Валюты по текущему курсу и единицы измерения": "Currencies at current rates and units of measure",
        "Фокус-сессия": "Focus session", "Быстрый старт": "Quick start", "Впереди пусто": "Nothing ahead",
        "Идут сейчас": "Running now", "Здесь появятся ваши переводы": "Your translations will appear here",
        "Что перевести": "What to translate",

        // Обзор и новые настройки
        "Доброе утро": "Good morning", "Добрый день": "Good afternoon", "Добрый вечер": "Good evening",
        "Доброй ночи": "Good night", "Процессор": "CPU", "средняя загрузка": "average load", "Сеть": "Network",
        "Приём": "Download", "Отдача": "Upload", "Активность Норы": "Nora's activity", "микрофон выключен": "microphone off",
        "микрофон включён": "microphone on", "Обслуживание": "Maintenance", "Заблокировать": "Lock",
        "аккаунт Норы": "Nora account",
        "Вы не вошли — Нора работает, но без синхронизации.": "You're not signed in — Nora works, but without sync.",
        "Перевести под себя…": "Make your own translation…", "Удалить язык": "Delete language",
        "«Перевести под себя» — щёлкайте по любому тексту в Норе и пишите свой вариант, потом сохраните как язык со своим названием.":
            "“Make your own translation” — click any text in Nora, type your version, then save it as a language with your own name.",
        "Выбрать @имя…": "Choose @username…", "Сменить @имя…": "Change @username…",
        "Имя пользователя не выбрано": "No username yet", "выберите @имя": "choose a @username",
        "Режим перевода — щёлкните по любому тексту в Норе": "Translation mode — click any text in Nora",
        "Сохранить как язык…": "Save as language…",
        "Профиль": "Profile", "Имя…": "Name…", "Громкость голоса Норы": "Nora's voice volume",
        "Только голос Норы — системная громкость и музыка не меняются. Отпустите ползунок — Нора скажет, как слышно.":
            "Only Nora's voice — system volume and music stay the same. Release the slider and Nora will say how it sounds.",
        "Добавить модель…": "Add model…",
        "Можно добавить несколько моделей и ключей — даже два ключа одного сервиса — и переключаться между ними.":
            "You can add several models and keys — even two keys for one service — and switch between them.",
        "Капризничает в плохом настроении": "Gets moody when sad",
        "Грустная или сонная Нора может отказаться спеть или пошутить": "A sad or sleepy Nora may refuse to sing or joke",
        "Что нового": "What's new", "Отлично": "Great", "Все версии": "All versions", "Цвет сообщений": "Message color",
        "Мои сообщения": "My messages", "Сообщения Норы": "Nora's messages", "Свой цвет…": "Custom color…",
        "По умолчанию": "Default", "Защита": "Security", "Вход по паролю Apple": "Unlock with Apple password",
        "Заблокировать сейчас": "Lock now", "Нора заблокирована": "Nora is locked", "Разблокировать": "Unlock",
        "Переходы между треками": "Crossfade", "Аватар…": "Avatar…", "Убрать аватар": "Remove avatar",
        "Поговорить": "Talk", "Позвать": "Call over",
        "Мини": "Mini", "Мини широкий": "Mini wide", "Мини — широкий": "Mini — wide",
    ]
}

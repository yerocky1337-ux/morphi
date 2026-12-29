import AppKit

extension AppDelegate {
    @MainActor @objc private func tryPistachio(_ sender: NSMenuItem) { Pistachio.offerSwitch() }

    @MainActor @objc private func changeOverview(_ sender: NSMenuItem) {
        guard PistachioStyle.allCases.indices.contains(sender.tag) else { return }
        Pistachio.selectStyle(PistachioStyle.allCases[sender.tag])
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
    @MainActor @objc private func openStudio(_ sender: Any?) { NoraStudioWindow.show() }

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

    func buildMenu() {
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

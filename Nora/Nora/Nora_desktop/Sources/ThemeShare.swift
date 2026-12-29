import AppKit
import UniformTypeIdentifiers

// MARK: - Темы, которыми можно делиться

/// Оформление Норы одним файлом «.noratheme» или текстом для мессенджера:
/// тема, фон и свой цвет, цвета и значки меню, цвета сообщений, значок Норы в чате, иконка приложения.
/// Свои картинки (значки-файлы, аватар) не входят: тема — это только цвета и выбор из наборов.
enum ThemeShare {

    struct File: Codable {
        var format = "nora-theme"
        var version = 1
        var name: String
        var settings: [String: String]
    }

    /// Какие настройки входят в тему.
    static let keys = ["nora_theme", "nora_background", "nora_custom_bg", "nora_sidebar_color", "nora_sidebar_icons",
                       "nora_chat_color_mine", "nora_chat_color_nora", "nora_chat_badge", "nora_icon_design",
                       "nora_icon_palette", "nora_widget_color", "nora_glass_level", "nora_glass_density"]
    private static let globalKeys: Set<String> = ["nora_chat_badge", "nora_icon_design", "nora_icon_palette", "nora_widget_color"]

    private static func storageKey(_ key: String) -> String {
        if key == "nora_widget_color" { return Theme.widgetPreferenceKey }
        return globalKeys.contains(key) || !keys.contains(key) ? key : InterfaceLayout.active.appearanceKey(key)
    }

    static let prefixes = ["nora_icon_custom_"]

    static func current(name: String, defaults: UserDefaults = .standard) -> File {
        var settings: [String: String] = [:]
        let all = defaults.dictionaryRepresentation()
        let portableKeys = keys + all.keys.filter { key in prefixes.contains(where: key.hasPrefix) }
        for key in portableKeys {
            guard let value = all[storageKey(key)] else { continue }
            if let string = value as? String {
                settings[key] = string
            } else if let number = value as? NSNumber {
                settings[key] = "#num:" + number.stringValue
            } else if let data = try? JSONSerialization.data(withJSONObject: stripFileIcons(value)),
                      let json = String(data: data, encoding: .utf8) {
                settings[key] = "#json:" + json
            }
        }
        return File(name: name, settings: settings)
    }

    /// Значки-картинки с этого Mac («file:…») у другого человека не откроются — оставляем только значки из набора.
    private static func stripFileIcons(_ value: Any) -> Any {
        guard let map = value as? [String: String] else { return value }
        return map.filter { !$0.value.hasPrefix("file:") }
    }

    static func encode(_ file: File) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(file)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// Разобрать тему из файла или текста. Чужие ключи отбрасываются: тема не может поменять ничего,
    /// кроме оформления.
    static func decode(_ text: String) -> File? {
        guard text.utf8.count <= ImportLimits.theme, let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let data = String(text[start...end]).data(using: .utf8),
              var file = try? JSONDecoder().decode(File.self, from: data), file.format == "nora-theme" else { return nil }
        file.settings = file.settings.filter { key, _ in keys.contains(key) || prefixes.contains(where: key.hasPrefix) }
        return file.settings.isEmpty ? nil : file
    }

    static func apply(_ file: File, defaults: UserDefaults = .standard) {
        for (key, raw) in file.settings {
            let key = storageKey(key)
            if raw.hasPrefix("#num:") {
                let value = String(raw.dropFirst(5))
                if let int = Int(value) { defaults.set(int, forKey: key) } else if let double = Double(value) { defaults.set(double, forKey: key) }
            } else if raw.hasPrefix("#json:"), let data = String(raw.dropFirst(6)).data(using: .utf8),
                      let value = try? JSONSerialization.jsonObject(with: data) {
                guard PropertyListSerialization.propertyList(value, isValidFor: .binary) else { continue }
                defaults.set(value, forKey: key)
            } else {
                defaults.set(raw, forKey: key)
            }
        }
    }

    // MARK: Действия

    static func exportFile(from window: NSWindow?) {
        guard let name = askName() else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name + ".noratheme"
        panel.message = "Файл темы можно отправить другу, и он откроет его в Норе"
        let save = { (response: NSApplication.ModalResponse) in
            guard response == .OK, let url = panel.url else { return }
            do {
                try encode(current(name: name)).write(to: url, atomically: true, encoding: .utf8)
                Monitor.shared.toast("Тема «\(name)» сохранена")
            } catch {
                Monitor.shared.toast("Не получилось сохранить тему: \(error.localizedDescription)")
            }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: save) } else { save(panel.runModal()) }
    }

    static func copyText() {
        guard let name = askName() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(encode(current(name: name)), forType: .string)
        Monitor.shared.toast("Тема скопирована. Вставьте её в сообщение другу")
    }

    static func importFile(from window: NSWindow?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "noratheme") ?? .json, .json, .plainText]
        panel.message = "Выберите файл темы Норы (.noratheme)"
        let open = { (response: NSApplication.ModalResponse) in
            guard response == .OK, let url = panel.url else { return }
            openFile(url)
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: open) } else { open(panel.runModal()) }
    }

    static func openFile(_ url: URL) {
        guard !AppLock.shared.blocksExternalInput, url.isFileURL else { return }
        guard let data = ImportLimits.read(url, maxBytes: ImportLimits.theme),
              let text = String(data: data, encoding: .utf8), let file = decode(text) else {
            Monitor.shared.toast("Не удалось прочитать тему Норы (до 1 МиБ)")
            return
        }
        offer(file)
    }

    static func pasteText() {
        guard let text = NSPasteboard.general.string(forType: .string), let file = decode(text) else {
            Monitor.shared.toast("В буфере нет темы Норы. Скопируйте её из сообщения целиком")
            return
        }
        offer(file)
    }

    /// Спросить и применить: оформление читается при запуске, поэтому Нора перезапускается.
    private static func offer(_ file: File) {
        let alert = NSAlert()
        alert.messageText = "Поставить тему «\(file.name)»?"
        alert.informativeText = "Поменяются цвета, значки меню и иконка. Нора перезапустится. "
            + "Вернуть прежнее можно, сохранив свою тему заранее."
        alert.addButton(withTitle: "Поставить")
        alert.addButton(withTitle: "Сначала сохранить свою")
        alert.addButton(withTitle: "Отмена")
        let response = alert.runModal()
        guard !AppLock.shared.isLocked else { return }
        switch response {
        case .alertFirstButtonReturn:
            apply(file)
            SettingsSync.relaunch()
        case .alertSecondButtonReturn:
            exportFile(from: nil)
            offer(file)
        default:
            break
        }
    }

    private static func askName() -> String? {
        let alert = NSAlert()
        alert.messageText = "Название темы"
        alert.informativeText = "Так тему увидит тот, кому вы её отправите."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = Profile.name.isEmpty ? "Моя тема" : "Тема \(Profile.name)"
        alert.accessoryView = field
        alert.addButton(withTitle: "Дальше")
        alert.addButton(withTitle: "Отмена")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Моя тема" : String(name.prefix(40))
    }
}

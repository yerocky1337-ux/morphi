import AppKit

enum LaunchShortcutActions {
    static var entries: [LaunchShortcut] {
        guard !Monitor.isDemo else { return [] }
        return (try? LaunchShortcuts.read().entries) ?? []
    }

    private static func commandName(_ raw: String) -> (name: String, explicit: Bool)? {
        let normalized = VoiceCommands.normalize(raw)
        for prefix in ["открой ярлык ", "запусти ярлык "] where normalized.hasPrefix(prefix) {
            return (String(normalized.dropFirst(prefix.count)), true)
        }
        if case .openApp(let name)? = VoiceCommands.parse(raw) { return (name, false) }
        return nil
    }

    static func handles(_ raw: String) -> Bool {
        guard let command = commandName(raw) else { return false }
        return command.explicit || !matches(command.name, in: entries).isEmpty
    }

    static func answer(_ raw: String) -> String? {
        guard let command = commandName(raw) else { return nil }
        let matches = matches(command.name, in: entries)
        if matches.count > 1 { return "У нескольких ярлыков похожие названия. Выберите нужный в поиске Норы." }
        guard let shortcut = matches.first else {
            return command.explicit ? "Ярлык «\(command.name)» не найден." : nil
        }
        guard !RemoteContext.fromTelegram else { return "Этот ярлык можно открыть в Норе на Mac." }
        return open(shortcut.id)
    }

    private static func matches(_ name: String, in shortcuts: [LaunchShortcut]) -> [LaunchShortcut] {
        shortcuts.filter { VoiceCommands.normalize($0.name) == name }
    }

    static func commandCheck() -> Bool {
        guard let url = URL(string: "https://example.org"),
              let explicit = commandName("Нора, открой ярлык «Рабочий проект»!"),
              let implicit = commandName("Открой Рабочий проект") else { return false }
        let entry = LaunchShortcut(name: "Рабочий проект", target: .link(url))
        return explicit.explicit && !implicit.explicit
            && matches(explicit.name, in: [entry]) == [entry]
            && matches(implicit.name, in: [entry]) == [entry]
            && commandName("Закрой Рабочий проект") == nil
    }

    static func open(_ id: UUID) -> String {
        guard let entry = entries.first(where: { $0.id == id }) else { return "Ярлык не найден." }
        switch entry.target {
        case .link(let url):
            guard NSWorkspace.shared.open(url) else { return "Не удалось открыть ссылку." }
        case .file(let bookmark):
            guard let resolved = try? bookmark.resolve() else { return "Файл или папка недоступны. Обновите ярлык в «Командах»." }
            let url = resolved.url
            let access = bookmark.scoped && url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard FileManager.default.fileExists(atPath: url.path), NSWorkspace.shared.open(url) else {
                return "Файл или папка недоступны. Обновите ярлык в «Командах»."
            }
            if resolved.stale, let replacement = try? LaunchShortcut.Bookmark(file: url),
               var store = try? LaunchShortcuts.read(),
               let current = store.entries.first(where: { $0.id == id }), current == entry {
                try? store.save(id: id, name: current.name, target: .file(replacement))
                try? store.write()
            }
        }
        Monitor.shared.logCommand("Открыт ярлык: " + entry.name, title: entry.name, launch: .shortcut(id))
        return "Открыла «\(entry.name)»."
    }

    static func edit(_ entry: LaunchShortcut? = nil) {
        guard !Monitor.isDemo else { return }
        let alert = NSAlert()
        alert.messageText = entry == nil ? "Новый ярлык" : "Изменить ярлык"
        alert.informativeText = "Дайте ярлыку имя и укажите ссылку или выберите файл или папку."
        alert.addButton(withTitle: "Сохранить")
        alert.addButton(withTitle: "Выбрать файл или папку…")
        alert.addButton(withTitle: "Отмена").keyEquivalent = "\u{1b}"

        let name = NSTextField(string: entry?.name ?? "")
        name.placeholderString = "Название"
        name.setAccessibilityLabel("Название ярлыка")
        let address = NSTextField()
        address.placeholderString = "https://example.org"
        address.setAccessibilityLabel("Адрес ссылки")
        let selected = makeLabel("", font: Theme.text(12), color: Theme.textMuted)
        selected.lineBreakMode = .byTruncatingMiddle
        let fields = NSStackView.vertical(spacing: 10, alignment: .leading)
        for field in [name, address, selected] {
            field.translatesAutoresizingMaskIntoConstraints = false
            fields.addArrangedSubview(field)
            field.widthAnchor.constraint(equalToConstant: 330).isActive = true
        }
        fields.frame.size = fields.fittingSize
        alert.accessoryView = fields
        alert.window.initialFirstResponder = name

        var file: URL?
        if let entry {
            switch entry.target {
            case .link(let url): address.stringValue = url.absoluteString
            case .file(let bookmark):
                selected.stringValue = (try? bookmark.resolve().url.path) ?? "Сохранённый файл или папка"
            }
        }

        while true {
            switch alert.runModal() {
            case .alertSecondButtonReturn:
                let panel = NSOpenPanel()
                panel.canChooseFiles = true
                panel.canChooseDirectories = true
                if panel.runModal() == .OK, let url = panel.url {
                    file = url
                    address.stringValue = ""
                    selected.stringValue = url.path
                }
            case .alertFirstButtonReturn:
                do {
                    let target: LaunchShortcut.Target
                    if !address.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        target = .link(try LaunchShortcuts.link(address.stringValue))
                    } else if let file {
                        target = .file(try LaunchShortcut.Bookmark(file: file))
                    } else if case .file(let bookmark)? = entry?.target {
                        target = .file(bookmark)
                    } else {
                        throw LaunchShortcuts.Validation.invalidURL
                    }
                    var store = try LaunchShortcuts.read()
                    try store.save(id: entry?.id, name: name.stringValue, target: target)
                    try store.write()
                    NotificationCenter.default.post(name: .noraCatalogChanged, object: nil)
                    return
                } catch {
                    let notice = NSAlert()
                    notice.messageText = "Не удалось сохранить ярлык"
                    notice.informativeText = error.localizedDescription
                    notice.runModal()
                }
            default:
                return
            }
        }
    }

    static func remove(_ id: UUID) {
        guard !Monitor.isDemo else { return }
        do {
            var store = try LaunchShortcuts.read()
            store.remove(id)
            try store.write()
            NotificationCenter.default.post(name: .noraCatalogChanged, object: nil)
        } catch {
            Monitor.shared.toast("Не удалось удалить ярлык.")
        }
    }
}

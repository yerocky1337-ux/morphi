import AppKit
import CoreWLAN
import UniformTypeIdentifiers

@MainActor
final class DeskRules: NSObject {
    static let shared = DeskRules()
    private static let key = "nora_desk_rules"
    private var items: [DeskRule] = {
        guard !Monitor.isDemo, let bytes = UserDefaults.standard.data(forKey: DeskRules.key) else { return [] }
        return (try? JSONDecoder().decode([DeskRule].self, from: bytes)) ?? []
    }()
    private var previousSSID: String?
    private var checking = false
    private var listening = false
    private let mode = NSPopUpButton(frame: .zero, pullsDown: false)
    private let condition = NSTextField()
    private let message = NSTextField()

    func start() {
        guard !Monitor.isDemo else { return }
        let need = items.contains { $0.trigger == .application }
        if need != listening {
            let nc = NSWorkspace.shared.notificationCenter
            if need { nc.addObserver(self, selector: #selector(activate), name: NSWorkspace.didActivateApplicationNotification, object: nil) }
            else { nc.removeObserver(self) }
            listening = need
        }
    }

    private func persist() {
        if !Monitor.isDemo, let bytes = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(bytes, forKey: Self.key)
        }
        start()
    }

    @objc private func activate(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let name = app.localizedName else { return }
        deliver { $0.ready(at: Date(), application: name) }
    }

    func tick() {
        guard !items.isEmpty, !Monitor.isDemo, !AppLock.shared.isLocked, !Incognito.isOn else { return }
        let now = Date(), uptime = ProcessInfo.processInfo.systemUptime
        deliver { $0.ready(at: now, uptime: uptime) }
        guard !checking, items.contains(where: { $0.trigger == .wifi }) else { return }
        checking = true
        Task {
            let name = await Task.detached(priority: .utility) { CWWiFiClient.shared().interface()?.ssid() }.value
            checking = false
            guard name != previousSSID else { return }
            previousSSID = name
            if let name { deliver { $0.ready(at: Date(), wifi: name) } }
        }
    }

    private func deliver(_ ready: (DeskRule) -> Bool) {
        guard !AppLock.shared.isLocked, !Monitor.isDemo, !Incognito.isOn, !Monitor.shared.quietMode else { return }
        let due = items.filter(ready)
        guard !due.isEmpty else { return }
        var reminders: [String] = []
        for rule in due {
            guard let i = items.firstIndex(where: { $0.id == rule.id }) else { continue }
            if let id = rule.scenario {
                guard let scenario = ScenarioStore.all.first(where: { $0.id == id }) else {
                    items.remove(at: i)
                    continue
                }
                guard NSApp.modalWindow == nil, NSApp.mainWindow?.attachedSheet == nil else { continue }
                items[i].previous = Date()
                persist()
                ScenarioStore.preview(scenario)
                break
            } else {
                items.remove(at: i)
                reminders.append(rule.message)
            }
        }
        persist()
        if !reminders.isEmpty { Monitor.shared.toast(reminders.joined(separator: "\n")) }
    }

    func menu() -> NSMenu {
        let menu = NSMenu()
        let new = menu.addItem(withTitle: "Добавить напоминание…", action: #selector(newReminder), keyEquivalent: "")
        new.target = self
        if !items.isEmpty { menu.addItem(.separator()) }
        for item in items {
            let label = item.trigger.title + " · " + item.value + " → " + String(item.message.prefix(42))
            let row = menu.addItem(withTitle: label, action: #selector(remove(_:)), keyEquivalent: "")
            row.representedObject = item.id
            row.target = self
        }
        return menu
    }

    @objc private func newReminder() { edit(scenario: nil) }
    @objc private func remove(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, !AppLock.shared.isLocked,
              let item = items.first(where: { $0.id == id }) else { return }
        let dialog = NSAlert()
        dialog.messageText = "Удалить условие?"
        dialog.informativeText = item.trigger.title + " · " + item.value + "\n" + item.message
        dialog.addButton(withTitle: "Отмена")
        dialog.addButton(withTitle: "Удалить")
        if dialog.runModal() == .alertSecondButtonReturn { items.removeAll { $0.id == id }; persist() }
    }

    @objc private func updateHint() {
        let hint = DeskRule.Trigger(rawValue: mode.indexOfSelectedItem)?.hint ?? ""
        condition.placeholderString = hint
        condition.setAccessibilityLabel(hint)
    }

    func edit(scenario: Scenario?) {
        guard !AppLock.shared.isLocked, !Monitor.isDemo, items.count < 50 else { return }
        let dialog = NSAlert()
        dialog.messageText = scenario.map { "Предпросмотр «" + $0.name + "»" } ?? "Напоминание по условию"
        dialog.informativeText = (scenario == nil ? "Напоминание сработает один раз." : "Перед выполнением Нора покажет действия.")
            + " Нора должна быть запущена. Если macOS скрывает имя сети, условие Wi-Fi не сработает."
        let form = NSView(frame: NSRect(x: 0, y: 0, width: 350, height: 140))
        mode.removeAllItems()
        mode.addItems(withTitles: DeskRule.Trigger.allCases.map(\.title))
        mode.setAccessibilityLabel("Когда сработает")
        mode.frame = NSRect(x: 0, y: 96, width: 350, height: 38)
        mode.target = self
        mode.action = #selector(updateHint)
        form.addSubview(mode)
        condition.stringValue = ""
        condition.frame = NSRect(x: 0, y: 50, width: 350, height: 36)
        form.addSubview(condition)
        updateHint()
        message.stringValue = scenario?.name ?? ""
        message.frame = NSRect(x: 0, y: 4, width: 350, height: 36)
        message.placeholderString = "О чём напомнить"
        message.setAccessibilityLabel("Текст напоминания")
        message.isEditable = scenario == nil
        form.addSubview(message)
        dialog.accessoryView = form
        dialog.addButton(withTitle: "Сохранить")
        dialog.addButton(withTitle: "Отмена")
        guard dialog.runModal() == .alertFirstButtonReturn, !AppLock.shared.isLocked else { return }
        guard let kind = DeskRule.Trigger(rawValue: mode.indexOfSelectedItem),
              let item = DeskRule(kind, value: condition.stringValue, message: message.stringValue, scenario: scenario?.id) else {
            Monitor.shared.toast("Проверьте условие и текст напоминания.")
            return
        }
        items.append(item)
        persist()
        Monitor.shared.toast("Условие добавлено. Управление в меню Норы.")
    }

    func pick() {
        let options = ScenarioStore.all
        guard !AppLock.shared.isLocked, !options.isEmpty, !Monitor.isDemo else { return }
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 310, height: 36), pullsDown: false)
        for (index, item) in options.enumerated() { picker.addItem(withTitle: String(index+1) + ". " + item.name) }
        picker.setAccessibilityLabel("Сценарий")
        let dialog = NSAlert()
        dialog.messageText = "Выберите сценарий"
        dialog.accessoryView = picker
        dialog.addButton(withTitle: "Предпросмотр")
        dialog.addButton(withTitle: "Отмена")
        guard dialog.runModal() == .alertFirstButtonReturn, options.indices.contains(picker.indexOfSelectedItem) else { return }
        ScenarioStore.preview(options[picker.indexOfSelectedItem])
    }

    func export(_ scenario: Scenario) {
        guard !AppLock.shared.isLocked else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Nora-scenario.json"
        panel.message = "Файл содержит шаги, локальные пути, адреса и команды. Проверьте их перед передачей."
        guard panel.runModal() == .OK, let url = panel.url, !AppLock.shared.isLocked else { return }
        do { try JSONEncoder().encode(scenario).write(to: url, options: .atomic) }
        catch { Monitor.shared.toast("Не удалось сохранить сценарий.") }
    }
}

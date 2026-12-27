import AppKit

/// Store the origin and both tokens in a single record so a failed change
/// cannot pair the old credentials with a different server.
@MainActor
final class HomeSetup {
    static let shared = HomeSetup()
    static let changed = Notification.Name("NoraHomeConnectionChanged")
    private let store = KeychainStore(service: "Nora Desktop · mini_Nora")
    private let account = "home-connection"
    private var checking: Task<Void, Never>?
    private var lastResponse: Date?
    var hasRecentResponse: Bool {
        guard let lastResponse, !AppLock.shared.isLocked else { return false }
        return Date().timeIntervalSince(lastResponse) < 45
    }
    func recordResponse(connected: Bool) { lastResponse = connected && !Monitor.isDemo ? Date() : nil }

    var current: HomeConnection? {
        guard !Monitor.isDemo, !AppLock.shared.isLocked,
              let value = store.get(account) else { return nil }
        return try? JSONDecoder().decode(HomeConnection.self, from: Data(value.utf8))
    }

    func present() {
        guard !AppLock.shared.isLocked else { return }
        guard !Monitor.isDemo else {
            Monitor.shared.toast("В деморежиме сервер не подключается.")
            return
        }
        let existing = current
        let box = NSAlert()
        box.messageText = "Сервер умного дома"
        box.informativeText = "Укажите адрес mini_Nora. Для другого компьютера нужен HTTPS. Токен Home Assistant остаётся на сервере."
        let address = NSTextField(string: existing?.origin.absoluteString ?? "http://127.0.0.1:8100")
        let home = NSSecureTextField()
        let server = NSSecureTextField()
        let fields = NSStackView()
        fields.orientation = .vertical
        fields.alignment = .leading
        fields.spacing = 6
        let entries: [(String, NSTextField, String)] = [
            ("Адрес mini_Nora", address, "https://nora.local"),
            ("Токен дома", home, "NORA_HOME_TOKEN"),
            ("Токен mini_Nora", server, "Если включена защита сервера")
        ]
        for (label, field, placeholder) in entries {
            fields.addArrangedSubview(NSTextField(labelWithString: label))
            field.placeholderString = placeholder
            field.setAccessibilityLabel(label)
            fields.addArrangedSubview(field)
            field.widthAnchor.constraint(equalToConstant: 340).isActive = true
            field.heightAnchor.constraint(equalToConstant: 28).isActive = true
        }
        fields.frame = NSRect(origin: .zero, size: fields.fittingSize)
        box.accessoryView = fields
        box.window.initialFirstResponder = existing == nil ? address : home
        box.addButton(withTitle: existing == nil ? "Проверить и подключить" : "Проверить")
        box.addButton(withTitle: "Отмена")
        if existing != nil {
            box.addButton(withTitle: "Отключить")
            home.placeholderString = "Оставьте оба токена пустыми для проверки"
        }
        let response = box.runModal()
        guard !AppLock.shared.isLocked else { return }
        if response == .alertThirdButtonReturn {
            checking?.cancel()
            store.remove(account)
            if store.get(account) == nil {
                recordResponse(connected: false)
                NotificationCenter.default.post(name: Self.changed, object: nil)
                Monitor.shared.toast("Сервер дома отключён")
            }
            return
        }
        guard response == .alertFirstButtonReturn else { return }
        let target: HomeConnection
        if let existing, existing.origin == HomeConnection.validate(address.stringValue),
           home.stringValue.isEmpty, server.stringValue.isEmpty {
            target = existing
        } else {
            guard let next = HomeConnection(address: address.stringValue,
                                            home: home.stringValue, server: server.stringValue) else {
                Monitor.shared.toast("Проверьте адрес и токен дома. Нужно не меньше 24 символов.")
                return
            }
            target = next
        }
        checking?.cancel()
        Monitor.shared.toast("Проверяю связь с домом…")
        checking = Task {
            do {
                let snapshot = try await HomeClient(target).snapshot()
                guard !Task.isCancelled, !AppLock.shared.isLocked else { return }
                if target != existing {
                    let value = String(decoding: try JSONEncoder().encode(target), as: UTF8.self)
                    store.set(value, for: account)
                    guard current == target else { return }
                    NotificationCenter.default.post(name: Self.changed, object: nil)
                }
                recordResponse(connected: snapshot.relayReady)
                Monitor.shared.toast(snapshot.description + " · Устройств " + String(snapshot.devices.count))
            } catch {
                guard !Task.isCancelled, !AppLock.shared.isLocked else { return }
                if target == existing { recordResponse(connected: false) }
                Monitor.shared.toast(error.localizedDescription)
            }
        }
    }
}

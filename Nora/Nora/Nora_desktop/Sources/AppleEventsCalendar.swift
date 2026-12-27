import AppKit
import EventKit

/// An optional EventKit overlay, deliberately outside Nora's local history and exported notes.
/// EventKit objects never leave the worker queue.
final class AppleEventsCalendar {
    static let shared = AppleEventsCalendar()
    private let queue = DispatchQueue(label: "nora.events", qos: .userInitiated)
    private lazy var store = EKEventStore()
    private let key = "nora_apple_event_calendar"
    static let notification = Notification.Name("noraEventCalendarChanged")
    private var observing: NSObjectProtocol?
    private var generation = UUID()
    private var pending: DispatchWorkItem?
    private var currentMonth: Date?
    private(set) var rows: [Monitor.EventItem] = []
    private(set) var label: String?
    var selected: String? { Monitor.isDemo ? nil : UserDefaults.standard.string(forKey: key) }
    var enabled: Bool { selected != nil }

    private static var allowed: Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        if #available(macOS 14, *) { return status == .fullAccess }
        return status == .authorized
    }

    private func authorize(_ reply: @escaping (Bool) -> Void) {
        if Self.allowed { reply(true); return }
        guard EKEventStore.authorizationStatus(for: .event) == .notDetermined else { reply(false); return }
        if #available(macOS 14, *) { store.requestFullAccessToEvents { ok, _ in reply(ok) } }
        else { store.requestAccess(to: .event) { ok, _ in reply(ok) } }
    }

    func choose() {
        guard !Monitor.isDemo, !AppLock.shared.isLocked else { return }
        if enabled {
            let alert = NSAlert()
            alert.messageText = label ?? "Календарь Apple"
            alert.informativeText = "События видны в Норе. Отключение сохранит их в календаре Apple."
            alert.addButton(withTitle: "Выбрать другой…")
            alert.addButton(withTitle: "Закрыть")
            alert.addButton(withTitle: "Отключить")
            switch alert.runModal() {
            case .alertThirdButtonReturn: select(nil); return
            case .alertFirstButtonReturn: break
            default: return
            }
        }
        queue.async {
            self.authorize { granted in
                self.queue.async {
                    let choices: [(String,String)] = granted ? self.store.calendars(for: .event).map {
                        ($0.calendarIdentifier, $0.title + " · " + $0.source.title + ($0.allowsContentModifications ? "" : " · только чтение"))
                    } : []
                    DispatchQueue.main.async {
                        guard !AppLock.shared.isLocked else { return }
                        guard !choices.isEmpty else {
                            Monitor.shared.toast("Нет доступных календарей. Проверьте полный доступ к календарям в настройках macOS.")
                            return
                        }
                        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 360, height: 36), pullsDown: false)
                        picker.setAccessibilityLabel("Календарь Apple")
                        for (index, item) in choices.enumerated() {
                            picker.addItem(withTitle: "\(index+1). " + item.1)
                        }
                        let alert = NSAlert()
                        alert.messageText = "Показывать события в Норе"
                        alert.informativeText = "Выберите один календарь. Для записи каждой новой встречи потребуется подтверждение. Правки и удаление доступны в приложении «Календарь»."
                        alert.accessoryView = picker
                        alert.addButton(withTitle: "Подключить")
                        alert.addButton(withTitle: "Отмена")
                        if alert.runModal() == .alertFirstButtonReturn, choices.indices.contains(picker.indexOfSelectedItem), !AppLock.shared.isLocked {
                            self.select(choices[picker.indexOfSelectedItem].0)
                        }
                    }
                }
            }
        }
    }

    private func select(_ id: String?) {
        UserDefaults.standard.set(id, forKey: key)
        clear()
        NotificationCenter.default.post(name: Self.notification, object: nil)
    }

    private func clear() {
        generation = UUID()
        pending?.cancel()
        pending = nil
        currentMonth = nil
        label = nil
        rows = []
        if let observing { NotificationCenter.default.removeObserver(observing) }
        observing = nil
    }

    func refresh(month: Date) {
        guard let id = selected, !AppLock.shared.isLocked, Self.allowed else {
            if currentMonth != nil || !rows.isEmpty { clear() }
            return
        }
        let cal = Calendar.current
        guard let interval = cal.dateInterval(of: .month, for: month), currentMonth != interval.start else { return }
        currentMonth = interval.start
        if observing == nil {
            observing = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
                guard let self, let month = self.currentMonth else { return }
                self.currentMonth = nil
                self.refresh(month: month)
            }
        }
        let token = UUID()
        generation = token
        pending?.cancel()
        let task = DispatchWorkItem {
            guard Self.allowed, let calendar = self.store.calendar(withIdentifier: id) else {
                DispatchQueue.main.async {
                    if self.generation == token { self.rows = []; self.label = nil }
                }
                return
            }
            let start = cal.date(byAdding: .day, value: -7, to: interval.start) ?? interval.start
            let end = cal.date(byAdding: .day, value: 40, to: interval.end) ?? interval.end
            let filter = self.store.predicateForEvents(withStart: start, end: end, calendars: [calendar])
            let items = self.store.events(matching: filter).compactMap { event -> Monitor.EventItem? in
                guard let date = event.startDate, event.status != .canceled else { return nil }
                let key = "ek:" + event.calendarItemIdentifier + "/" + String(date.timeIntervalSince1970)
                return .init(id: key, title: event.title ?? "Событие", start: date, allDay: event.isAllDay)
            }
            let title = calendar.title
            DispatchQueue.main.async {
                guard self.generation == token, self.selected == id, !AppLock.shared.isLocked else { return }
                self.rows = items
                self.label = title
                self.pending = nil
                NotificationCenter.default.post(name: Self.notification, object: nil)
            }
        }
        pending = task
        queue.asyncAfter(deadline: .now()+0.18, execute: task)
    }

    func confirm(_ title: String, on start: Date, allDay: Bool, allowLocal: Bool = false,
                 restore: @escaping () -> Void = {}) -> Bool {
        guard let id = selected else { return false }
        guard Self.allowed, !AppLock.shared.isLocked else {
            restore()
            Monitor.shared.toast("Нет доступа к календарю Apple. Выберите другой или отключите интеграцию.")
            return true
        }
        let alert = NSAlert()
        alert.messageText = "Создать встречу в календаре Apple?"
        let date = start.formatted(date: .abbreviated, time: allDay ? .omitted : .shortened)
        alert.informativeText = [label ?? "Выбранный календарь", title, date + (allDay ? " · весь день" : " · 1 час")].joined(separator: "\n")
        alert.addButton(withTitle: "Создать в Apple")
        alert.addButton(withTitle: "Отмена")
        if allowLocal { alert.addButton(withTitle: "Только в Норе") }
        let result = alert.runModal()
        guard selected == id, !AppLock.shared.isLocked else { return true }
        if allowLocal && result == .alertThirdButtonReturn { return false }
        guard result == .alertFirstButtonReturn else { restore(); return true }
        queue.async {
            var ok = false
            if Self.allowed, let calendar = self.store.calendar(withIdentifier: id), calendar.allowsContentModifications,
               let end = Calendar.current.date(byAdding: allDay ? .day : .hour, value: 1, to: start) {
                let item = EKEvent(eventStore: self.store)
                item.calendar = calendar
                item.title = title
                item.isAllDay = allDay
                item.startDate = start
                item.endDate = end
                do { try self.store.save(item, span: .thisEvent); ok = true } catch {}
            }
            let saved = ok
            DispatchQueue.main.async {
                guard !AppLock.shared.isLocked else { return }
                if saved {
                    self.currentMonth = nil
                    NotificationCenter.default.post(name: Self.notification, object: nil)
                    Monitor.shared.toast("Событие сохранено в календаре Apple.")
                } else {
                    restore()
                    Monitor.shared.toast("Сохранить не удалось. Проверьте доступ на запись в этот календарь.")
                }
            }
        }
        return true
    }
}

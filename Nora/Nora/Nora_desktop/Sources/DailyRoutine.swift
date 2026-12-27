import AppKit

enum DailyRoutine {
    private static let key = "nora_daily_plan_v1"
    private static var plan: DailyPlan = {
        guard !Monitor.isDemo, let data = UserDefaults.standard.data(forKey: key) else { return DailyPlan() }
        return (try? JSONDecoder().decode(DailyPlan.self, from: data)) ?? DailyPlan()
    }()

    private static func save() {
        guard !Monitor.isDemo, let data = try? JSONEncoder().encode(plan) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    static func focusCompleted(minutes: Int) {
        guard !Incognito.isOn else { return }
        plan.finishFocus(minutes: minutes, date: Date(), calendar: .current)
        save()
    }

    static func done(_ id: String, completed: Bool) {
        guard !Incognito.isOn else { return }
        plan.finishTodo(id: id, date: completed ? Date() : nil)
        save()
    }

    static func hasData(_ day: Date) -> Bool {
        let start = Calendar.current.startOfDay(for: day)
        return plan.focus[start] != nil || plan.marks.values.contains { $0.contains(start) }
            || plan.completed.values.contains { Calendar.current.isDate(day, inSameDayAs: $0) }
    }

    static func summary(_ day: Date) -> String {
        let start = Calendar.current.startOfDay(for: day)
        let minutes = plan.focus[start] ?? 0
        let done = plan.completed.values.filter { Calendar.current.isDate($0, inSameDayAs: day) }.count
        let count = plan.marks.values.filter { $0.contains(start) }.count
        return "Фокус \(minutes) мин · Завершено дел \(done) · Отметок привычек \(count)"
    }

    static func showHabits() {
        guard !AppLock.shared.isLocked else { return }
        let dialog = NSAlert()
        dialog.messageText = "Привычки за семь дней"
        let report = plan.marks.keys.sorted().prefix(12).map { status($0) }.joined(separator: "\n")
        dialog.informativeText = (report.isEmpty ? "" : report + "\n\n")
            + "Введите название и отметьте привычку за сегодня. Голосом можно сказать «Отметь привычку зарядка»."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 350, height: 32))
        field.placeholderString = "Например, зарядка"
        field.setAccessibilityLabel("Название привычки")
        dialog.accessoryView = field
        dialog.addButton(withTitle: "Отметить")
        dialog.addButton(withTitle: "Закрыть")
        dialog.addButton(withTitle: "Удалить…")
        dialog.window.initialFirstResponder = field
        let result = dialog.runModal()
        let key = field.stringValue.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !AppLock.shared.isLocked else { return }
        if result == .alertFirstButtonReturn { Monitor.shared.toast(mark(key)) }
        if result == .alertThirdButtonReturn && plan.marks[key] != nil {
            let confirm = NSAlert()
            confirm.messageText = "Удалить «\(key)» со всеми отметками?"
            confirm.addButton(withTitle: "Отмена")
            confirm.addButton(withTitle: "Удалить")
            if confirm.runModal() == .alertSecondButtonReturn { plan.remove(key); save() }
        }
    }

    private static func status(_ name: String) -> String {
        let now = Date()
        return "\(name.capitalized) · \(plan.week(name, on: now, calendar: .current))/7 · серия \(plan.streak(name, on: now, calendar: .current)) дн."
    }

    static func mark(_ name: String) -> String {
        guard !Incognito.isOn else { return "Сейчас включён режим «Не записывай»." }
        let key = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard plan.record(key, date: Date(), calendar: .current) else {
            return plan.marks[key] == nil ? "Проверьте название привычки и количество записей." : "Уже отмечено. " + status(key)
        }
        save()
        return status(key)
    }

    static func habit(_ raw: String) -> String? {
        let name = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        for prefix in ["отметь привычку ", "сделал ", "сделала "] where name.hasPrefix(prefix) {
            let key = String(name.dropFirst(prefix.count))
            if !key.isEmpty && (prefix == "отметь привычку " || plan.marks[key] != nil) { return key }
        }
        return nil
    }

    static func handleMinute(_ m: Monitor) {
        guard !Monitor.isDemo, !AppLock.shared.isLocked, !Incognito.isOn,
              UserDefaults.standard.bool(forKey:"nora_daily_nudges") else { return }
        let now = Date()
        if let last = plan.lastNudge, !Calendar.current.isDate(last, inSameDayAs: now) { plan.nudges = 0 }
        guard DailyPlan.nudge(at: now, last: plan.lastNudge, count: plan.nudges, quiet: m.quietMode, calendar: .current) else { return }
        let today = Calendar.current.startOfDay(for: now)
        let text: String
        if let updated = m.weatherUpdated, now.timeIntervalSince(updated) < 7200,
           let hour = m.weatherReport?.upcomingHours.first(where: { $0.time > now && $0.time.timeIntervalSince(now) < 7200 && $0.rainChance >= 70 }) {
            text = "Возьмите зонт. К \(hour.time.formatted(date: .omitted, time: .shortened)) возможен дождь."
        } else if plan.nudges == 1, let habit = plan.marks.keys.sorted().first(where: { plan.marks[$0]?.contains(today) == false }) {
            text = "Время для привычки «\(habit)»."
        } else {
            text = plan.nudges == 0 ? "Можно выпить воды." : "Попробуйте размяться пару минут."
        }
        m.toast(text)
        plan.lastNudge = now
        plan.nudges += 1
        save()
    }
}

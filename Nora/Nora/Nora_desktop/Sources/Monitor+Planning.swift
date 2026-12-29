import AppKit
import AVFoundation
import Speech
import UniformTypeIdentifiers
import CoreServices

extension Monitor {
    // MARK: - Заметки

    var noteDocuments: [NoteDocument] { noteLibrary.documents }
    var noteFolders: [String] { noteLibrary.folders }
    private var noteLibraryURL: URL {
        NoteLibrary.storageURL
    }
    var notes: [String] {
        get { noteLibrary.active.map(\.text) }
        set { noteLibrary.replaceTexts(newValue) }
    }

    var smartFolders: [SmartNoteFolder] { noteLibrary.smart ?? [] }

    @discardableResult
    func changeNoteLibrary(_ mutate: (inout NoteLibrary) -> Bool) -> Bool {
        guard !notesReadOnly, !AppLock.shared.isLocked else { return false }
        var copy = noteLibrary
        guard mutate(&copy) else { return false }
        let previous = noteLibrary
        noteLibrary = copy
        saveNotes()
        guard noteSaveError == nil else { noteLibrary = previous; return false }
        notifyObservers()
        return true
    }

    func saveCapturedNote(_ text: String, inbox: Bool = false) -> Bool {
        guard !text.isEmpty else { return false }
        let saved = changeNoteLibrary {
            $0.documents.insert(NoteDocument(text: text, inbox: inbox ? true : nil), at: 0)
            return true
        }
        if saved && !Monitor.isDemo {
            NoraServer10Client.shared.pushNoteIfConnected(content: text)
        }
        return saved
    }

    func addNote(_ text: String) {
        guard !notesReadOnly else { return }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        noteLibrary.documents.insert(NoteDocument(text: value), at: 0)
        saveNotes()
        logCommand("Заметка: " + value)
        if !Monitor.isDemo {
            NoraServer10Client.shared.pushNoteIfConnected(content: value)
        }
    }

    /// Синхронизирует локальные заметки и память с многопользовательским сервером server10.
    func syncWithServer10(completion: ((Result<NoraServer10SyncReport, Error>) -> Void)? = nil) {
        guard !Monitor.isDemo else {
            completion?(.failure(NoraServer10Error.notConfigured))
            return
        }
        let localNotes = noteLibrary.active.map(\.text)
        let localMemory = memoryItems.map { NoraServer10MemoryFact(factKey: $0.id, factValue: $0.text) }
        NoraServer10Client.shared.syncNow(
            localNotes: localNotes,
            localMemory: localMemory,
            applyPulled: { [weak self] pulledNotes, pulledFacts in
                guard let self else { return }
                var notesChanged = false
                if !self.notesReadOnly {
                    for note in pulledNotes {
                        let text = note.content.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !text.isEmpty,
                              !self.noteLibrary.active.contains(where: { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) == text }) else { continue }
                        self.noteLibrary.documents.insert(NoteDocument(text: text), at: 0)
                        notesChanged = true
                    }
                    if notesChanged { self.saveNotes() }
                }
                var memoryChanged = false
                if !self.memoryStorageUnreadable {
                    for fact in pulledFacts {
                        let text = fact.factValue.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !text.isEmpty,
                              !self.memoryItems.contains(where: { $0.text.caseInsensitiveCompare(text) == .orderedSame }) else { continue }
                        self.memoryItems.insert(MemoryItem(id: fact.factKey, text: text,
                                                           category: MemoryCategory.guess(text).rawValue,
                                                           created: Date(), source: "сервер"), at: 0)
                        memoryChanged = true
                    }
                    if memoryChanged { self.saveMemoryItems() }
                }
                if notesChanged || memoryChanged { self.notifyObservers() }
            },
            completion: { result in
                completion?(result)
            }
        )
    }

    func removeNote(at index: Int) {
        guard !notesReadOnly else { return }
        guard noteLibrary.active.indices.contains(index) else { return }
        let document = noteLibrary.active[index]
        noteLibrary.trash(document.id)
        pushUndo(.note(id: document.id, index: index))
        saveNotes()
        logCommand("Заметка перемещена в корзину")
        toastWithUndo("Заметка в корзине")
    }

    func updateNote(at index: Int, text: String) {
        guard noteLibrary.active.indices.contains(index) else { return }
        updateNoteDocument(noteLibrary.active[index].id, text: text, richText: nil)
    }

    func updateNoteDocument(_ id: UUID, text: String, richText: Data?) {
        guard !notesReadOnly else { return }
        guard let index = noteLibrary.documents.firstIndex(where: { $0.id == id && $0.deleted == nil }) else { return }
        guard noteLibrary.documents[index].text != text || noteLibrary.documents[index].richText != richText else { return }
        noteLibrary.documents[index].text = text
        noteLibrary.documents[index].richText = richText
        noteLibrary.documents[index].modified = Date()
        saveNotes()
    }

    func setNoteFolder(_ id: UUID, folder: String?) {
        guard !notesReadOnly else { return }
        guard let index = noteLibrary.documents.firstIndex(where: { $0.id == id && $0.deleted == nil }),
              folder.map(noteLibrary.folders.contains) ?? true else { return }
        noteLibrary.documents[index].folder = folder
        saveNotes()
    }

    func setNotePinned(_ id: UUID, pinned: Bool) {
        guard !notesReadOnly else { return }
        guard let index = noteLibrary.documents.firstIndex(where: { $0.id == id && $0.deleted == nil }) else { return }
        noteLibrary.documents[index].pinned = pinned
        saveNotes()
    }

    func addNoteFolder(_ name: String) {
        guard !notesReadOnly else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 80, !noteLibrary.folders.contains(clean) else { return }
        noteLibrary.folders.append(clean)
        saveNotes()
    }

    func removeNoteFolder(_ name: String) { guard !notesReadOnly else { return }; noteLibrary.removeFolder(name); saveNotes() }
    func restoreNote(_ id: UUID) { guard !notesReadOnly else { return }; noteLibrary.restore(id); saveNotes() }
    func permanentlyDeleteNote(_ id: UUID) {
        guard !notesReadOnly else { return }
        noteLibrary.documents.removeAll { $0.id == id && $0.deleted != nil }
        saveNotes()
    }

    func discardEmptyNote(at index: Int) {
        guard !notesReadOnly else { return }
        guard noteLibrary.active.indices.contains(index) else { return }
        let document = noteLibrary.active[index]
        guard document.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, document.richText == nil else { return }
        noteLibrary.documents.removeAll { $0.id == document.id }
        saveNotes()
    }

    func addEmptyNote() {
        guard !notesReadOnly else { return }
        noteLibrary.documents.insert(NoteDocument(text: ""), at: 0)
        saveNotes()
    }

    @discardableResult
    func addNote(text: String) -> UUID? {
        guard !notesReadOnly else { return nil }
        let document = NoteDocument(text: text)
        noteLibrary.documents.insert(document, at: 0)
        saveNotes()
        return document.id
    }

    func openDailyNote(template: Bool) -> UUID? {
        guard !notesReadOnly else {
            toast("Не удалось открыть хранилище заметок.")
            return nil
        }
        let before = noteLibrary
        let result = noteLibrary.dailyNote(at: Date(), template: template)
        if result.changed {
            saveNotes()
            if noteSaveError != nil, !Monitor.isDemo {
                noteLibrary = before
                return nil
            }
        }
        return result.id
    }

    func dailyNoteReply(template: Bool) -> String {
        guard !RemoteContext.fromTelegram else { return "Заметку дня можно открыть в Норе на Mac." }
        guard let id = openDailyNote(template: template) else { return "Не удалось открыть заметку дня." }
        if !Self.isDemo {
            DispatchQueue.main.async {
                NSApp.activate(ignoringOtherApps: true)
                NotificationCenter.default.post(name: .noraOpenScreen, object: 2, userInfo: ["noteID": id])
            }
        }
        return "Открыла заметку дня."
    }

    func saveNotes() {
        if Monitor.isDemo { return }
        guard !notesReadOnly else {
            let message = "Хранилище заметок не удалось прочитать. Исходный файл сохранён без изменений."
            noteSaveError = message
            toast(message)
            return
        }
        do {
            try noteLibrary.write(to: noteLibraryURL)
            defaults.set(notes, forKey: "nora_notes")
            defaults.set(Date(), forKey: "nora_notes_modified")
            noteSaveError = nil
        } catch {
            noteSaveError = error.localizedDescription
            toast("Не удалось сохранить заметки: " + error.localizedDescription)
        }
    }
    func loadNotes() {
        if Monitor.isDemo {
            if InterfaceLayout.active == .pistachio {
                let samples = [
                    "Голос Норы\nКак звучит помощник\n\nКогда я занят, мне хватает короткого подтверждения.\nЕсли Нора не уверена, лучше задать один вопрос.\n\nПримеры ответов\n\n▎  «Выключила свет в гостиной».\n▎  «Тебе открыть макет для Mac или для телефона?»\n\nПроверить на этой неделе\n\n☑  Паузы между фразами\n☐  Громкость ответа вечером\n☐  Произношение названий приложений",
                    "Идеи для рабочего стола\nБыстрые команды и виджеты",
                    "Сценарии для дома\nСвет, музыка и температура", "Вопросы к встрече\nСроки и первый прототип",
                    "Книги на январь\nДизайн привычных вещей", "Что купить в студию\nМикрофон и наушники"
                ]
                noteLibrary.documents = samples.enumerated().map { i, sample in
                    NoteDocument(text: sample, pinned: i < 2, modified: Date().addingTimeInterval(-Double(i) * 60))
                }
                return
            }
            notes = ["Список дел на выходные\nЗабрать посылку, позвонить бабушке, полить цветы.",
                     "Идеи подарков\nМаме — шарф и книгу, папе — термокружку.",
                     "Пароль от Wi-Fi на даче — на холодильнике", "Фильмы посмотреть\nДюна, Интерстеллар."]
        } else if let saved = try? NoteLibrary.read(from: noteLibraryURL) {
            noteLibrary = saved
        } else {
            if FileManager.default.fileExists(atPath: noteLibraryURL.path) {
                notesReadOnly = true
                noteSaveError = "Не удалось прочитать хранилище. Исходный файл не изменён."
            }
            if let legacy = defaults.array(forKey: "nora_notes") as? [String] { notes = legacy }
        }
    }

    // MARK: - Покупки

    struct ShopItem: Codable { var name: String; var done: Bool = false }
    func addShopItem(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        shopping.append(ShopItem(name: value))
        saveShopping()
        logCommand("В список покупок: " + value)
        toast("Добавлено: " + value)
    }

    func toggleShopItem(_ index: Int, done: Bool) {
        guard shopping.indices.contains(index) else { return }
        shopping[index].done = done
        saveShopping()
    }

    func removeShopItem(_ index: Int) {
        guard shopping.indices.contains(index) else { return }
        let removed = shopping.remove(at: index)
        pushUndo(.shop(item: removed, index: index))
        saveShopping()
        toastWithUndo("Покупка удалена: " + removed.name)
    }

    func saveShopping() {
        if Monitor.isDemo { return }
        if let data = try? JSONEncoder().encode(shopping) { defaults.set(data, forKey: "nora_shopping") }
    }
    func loadShopping() {
        if Monitor.isDemo {
            shopping = [ShopItem(name: "Молоко"), ShopItem(name: "Хлеб"),
                        ShopItem(name: "Яблоки, 1 кг"), ShopItem(name: "Сыр", done: true),
                        ShopItem(name: "Кофе в зёрнах"), ShopItem(name: "Батарейки АА", done: true)]
            return
        }
        if let data = defaults.data(forKey: "nora_shopping"),
           let items = try? JSONDecoder().decode([ShopItem].self, from: data) {
            shopping = items
        }
    }

    // MARK: - Напоминания

    struct ReminderItem: Codable {
        var id: String
        var text: String
        var due: Date
        var done: Bool = false
        var weekly: ReminderSchedule.Weekly?
        // Старые и самостоятельные напоминания не связываем по совпадению текста.
        var todoID: String?
        var pausedByTodo: Bool?
    }
    func handleReminder(_ command: ReminderSchedule.Command, channel: ReminderChannel,
                                now: Date = Date(), calendar: Calendar = .current) -> String {
        switch command {
        case .draft(let body):
            reminderDrafts.removeValue(forKey: channel)
            guard !body.isEmpty else { return "Что напомнить? Например, «напомни завтра в 9 позвонить»." }
            let schedule: ReminderSchedule
            switch ReminderSchedule.parse(body, now: now, calendar: calendar) {
            case .scheduled(let parsed):
                schedule = parsed
            case .unspecified:
                schedule = .init(text: body, due: now.addingTimeInterval(300), weekly: nil)
            case .invalid:
                return "Уточните время и текст напоминания. Например, «напомни завтра в 9 позвонить»."
            }
            reminderDrafts[channel] = schedule
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "ru_RU")
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.dateFormat = "EEEE, d MMMM 'в' HH:mm"
            let repeatInfo = schedule.weekly == nil ? "" : " Повторять каждую неделю."
            return "Напоминание: \(schedule.text). Срок: \(formatter.string(from: schedule.due)).\(repeatInfo) Скажите или напишите «Сохрани напоминание» либо «Отмени напоминание»."
        case .save:
            guard let schedule = reminderDrafts.removeValue(forKey: channel) else {
                return "Нет напоминания для сохранения."
            }
            guard schedule.due > now else {
                return "Время напоминания прошло. Назовите новый срок."
            }
            addReminder(schedule.text, at: schedule.due, weekly: schedule.weekly)
            return "Напоминание сохранено: \(schedule.text)."
        case .cancel:
            return reminderDrafts.removeValue(forKey: channel) == nil
                ? "Нет напоминания для отмены." : "Напоминание отменено."
        }
    }

    func clearTelegramReminderDraft() {
        reminderDrafts.removeValue(forKey: .telegram)
    }

    func addReminder(_ text: String, in seconds: TimeInterval) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        let item = ReminderItem(id: UUID().uuidString, text: value, due: Date().addingTimeInterval(max(seconds, 5)))
        reminders.append(item)
        saveReminders()
        logCommand("Напоминание: " + value)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "HH:mm"
        toast("Напомню в \(formatter.string(from: item.due)): " + value)
    }

    func addReminder(_ text: String, at date: Date, weekly: ReminderSchedule.Weekly? = nil, todoID: String? = nil) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        let item = ReminderItem(id: UUID().uuidString, text: value, due: date, weekly: weekly, todoID: todoID)
        reminders.append(item)
        saveReminders()
        logCommand("Напоминание: " + value)
    }

    func removeReminder(_ index: Int) {
        guard reminders.indices.contains(index) else { return }
        let removed = reminders.remove(at: index)
        pushUndo(.reminder(item: removed, index: index))
        saveReminders()
        toastWithUndo("Удалено: " + removed.text)
    }

    /// Отметка кружком в списке: закрыть напоминание раньше срока или вернуть.
    /// Вернуть можно только то, у чего срок ещё впереди, — иначе оно сразу сработает.
    func setReminderDone(_ index: Int, _ done: Bool) {
        guard reminders.indices.contains(index) else { return }
        let now = Date()
        if !done, reminders[index].pausedByTodo == true {
            toast("Сначала откройте задачу и укажите срок")
            return
        }
        if !done && reminders[index].due <= now {
            guard let next = reminders[index].weekly?.next(after: now) else {
                toast("Срок уже прошёл. Создайте напоминание заново")
                return
            }
            reminders[index].due = next
        }
        reminders[index].done = done
        saveReminders()
    }

    func checkReminders(now: Date = Date(), calendar: Calendar = .current) {
        for index in reminders.indices where !reminders[index].done && reminders[index].due <= now {
            if let next = reminders[index].weekly?.next(after: now, calendar: calendar) {
                reminders[index].due = next
            } else {
                reminders[index].done = true
            }
            saveReminders()
            logCommand("Сработало: " + reminders[index].text)
            toast("🔔 " + reminders[index].text)
        }
    }

    func reminderScheduleTest() -> Bool {
        let before = reminders.count
        guard handleTypedLocalCommand("Напомни через десять минут написать письмо"),
              reminders.count == before, voiceHistory.last?.reply.contains("Сохрани напоминание") == true else { return false }
        guard answer(for: "Сохрани напоминание").contains("сохранено"),
              reminders.count == before + 1, reminders.last?.text == "написать письмо",
              let interval = reminders.last?.due.timeIntervalSinceNow, (595...600).contains(interval) else { return false }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = Date(timeIntervalSince1970: 1_761_566_400)
        let command = ReminderSchedule.Command.draft("каждый вторник в девять проверить список")
        _ = handleReminder(.draft("через десять минут Черновик"), channel: .desktop, now: now, calendar: calendar)
        guard handleReminder(.save, channel: .desktop, now: now.addingTimeInterval(601), calendar: calendar)
            .contains("прошло"), reminders.count == before + 1 else { return false }
        _ = handleReminder(.draft("через десять минут Черновик"), channel: .desktop, now: now, calendar: calendar)
        guard handleReminder(.cancel, channel: .desktop, now: now, calendar: calendar)
            .contains("отменено"), reminders.count == before + 1 else { return false }
        _ = handleReminder(command, channel: .telegram, now: now, calendar: calendar)
        clearTelegramReminderDraft()
        guard handleReminder(.save, channel: .telegram, now: now, calendar: calendar).hasPrefix("Нет напоминания") else { return false }
        _ = handleReminder(command, channel: .telegram, now: now, calendar: calendar)
        guard handleReminder(.save, channel: .desktop, now: now, calendar: calendar).hasPrefix("Нет напоминания"),
              reminders.count == before + 1 else { return false }
        _ = handleReminder(.save, channel: .telegram, now: now, calendar: calendar)
        guard reminders.count == before + 2, let item = reminders.last,
              let schedule = item.weekly, schedule.weekday == 3, schedule.hour == 9 else { return false }
        checkReminders(now: item.due, calendar: calendar)
        guard let next = reminders.last, !next.done,
              next.due == schedule.next(after: item.due, calendar: calendar) else { return false }

        let legacy = #"{"id":"old","text":"Встреча","due":0,"done":false}"#
        guard let old = try? JSONDecoder().decode(ReminderItem.self, from: Data(legacy.utf8)),
              old.weekly == nil,
              let encoded = try? JSONEncoder().encode(next),
              let restored = try? JSONDecoder().decode(ReminderItem.self, from: encoded),
              restored.weekly == schedule, restored.due == next.due else { return false }
        guard Self.isDemo else { return false }
        let count = reminders.count
        _ = savePlannedTask("завтра в 10 забрать заказ")
        guard reminders.count == count + 1, let id = reminders.last?.todoID else { return false }
        let due = Date().addingTimeInterval(7200)
        editTodo(id, text: "Заказ", due: due, priority: 1)
        guard reminders.last?.text == "Заказ", reminders.last?.due == due else { return false }
        addReminder("Заказ", at: due)
        func linked() -> ReminderItem? { reminders.first { $0.todoID == id } }
        for completed in [true, false] {
            guard let index = todos.firstIndex(where: { $0.id == id }) else { return false }
            toggleTodo(index, done: completed)
            guard linked()?.done == completed else { return false }
        }
        editTodo(id, text: "Заказ", due: nil, priority: 1)
        guard linked()?.done == true else { return false }
        editTodo(id, text: "Заказ", due: due, priority: 1)
        guard let index = todos.firstIndex(where: { $0.id == id }) else { return false }
        removeTodo(index)
        guard linked() == nil, reminders.last?.text == "Заказ", reminders.last?.done == false,
              undo() != nil, linked()?.done == false, linked()?.due == due else { return false }
        print("PASS: linked task reminder, edit, complete, reopen, clear date, delete and undo")
        print("PASS: reminder preview, local and Telegram drafts, weekly advance, old and new storage")
        return true
    }

    func saveReminders() {
        if Monitor.isDemo { return }
        if let data = try? JSONEncoder().encode(reminders) { defaults.set(data, forKey: "nora_reminders") }
    }
    func loadReminders() {
        if Monitor.isDemo {
            let now = Date()
            reminders = [
                ReminderItem(id: "d1", text: "Полить цветы", due: now.addingTimeInterval(900)),
                ReminderItem(id: "d2", text: "Созвон с командой", due: now.addingTimeInterval(3600)),
                ReminderItem(id: "d3", text: "Вынести мусор", due: now.addingTimeInterval(-1800), done: true),
                ReminderItem(id: "d4", text: "Записаться к врачу", due: now.addingTimeInterval(86400 * 2)),
            ]
            return
        }
        if let data = defaults.data(forKey: "nora_reminders"),
           let items = try? JSONDecoder().decode([ReminderItem].self, from: data) {
            reminders = items
        }
    }

    // MARK: - Таймеры

    struct TimerItem: Codable {
        var id: String
        var title: String
        var total: Double
        var remaining: Double
        var running: Bool
        var fired: Bool = false
    }

    func syncTimer(_ timer: TimerItem, now: Date = Date()) {
        if timer.running && !timer.fired {
            deadlines.start(timer.id, remaining: timer.remaining, now: now)
        } else {
            deadlines.stop(timer.id)
        }
    }

    func addTimer(title: String, seconds: Double) {
        guard seconds.isFinite, seconds < Double(Int.max) else { return }
        let value = max(seconds, 1)
        timers.append(TimerItem(id: UUID().uuidString, title: title,
                                total: value, remaining: value, running: true))
        if let item = timers.last { syncTimer(item) }
        saveTimers()
        logCommand("Таймер: " + title)
        toast("Запущен: " + title)
    }

    func toggleTimer(_ index: Int) {
        guard timers.indices.contains(index) else { return }
        if timers[index].running,
           let remaining = deadlines.remaining(timers[index].id, total: timers[index].total, now: Date()) {
            guard remaining > 0 else { return }
            timers[index].remaining = remaining
        }
        if timers[index].remaining <= 0 {
            timers[index].remaining = timers[index].total
            timers[index].fired = false
            timers[index].running = true
        } else {
            timers[index].running.toggle()
        }
        syncTimer(timers[index])
        saveTimers()
    }

    /// «Повторить» на плашке сработавшего таймера.
    func restartTimer(id: String) {
        guard let index = timers.firstIndex(where: { $0.id == id }) else { return }
        timers[index].remaining = timers[index].total
        timers[index].fired = false
        timers[index].running = true
        syncTimer(timers[index])
        saveTimers()
        toast("Таймер «\(timers[index].title)» запущен снова")
    }

    func resetTimer(_ index: Int) {
        guard timers.indices.contains(index) else { return }
        timers[index].remaining = timers[index].total
        timers[index].fired = false
        syncTimer(timers[index])
        saveTimers()
    }

    func removeTimer(_ index: Int) {
        guard timers.indices.contains(index) else { return }
        let removed = timers.remove(at: index)
        deadlines.stop(removed.id)
        pushUndo(.timer(item: removed, index: index))
        saveTimers()
        toastWithUndo("Таймер удалён: " + removed.title)
        notifyTimersChanged()
    }

    /// Сообщает экранам, что список таймеров изменился (добавлен/удалён).
    /// Раньше экран полагался на собственный счётчик изменений, и удалённый
    /// таймер иногда застревал на месте — подписки не хватало.
    private func notifyTimersChanged() {
        for observer in observers { observer(self) }
    }

    /// Тик обновляет экран. После сна или задержки главного потока проверяем реальный срок.
    @MainActor
    func checkTimers() {
        let now = Date()
        var finished: [TimerItem] = []
        for i in timers.indices where timers[i].running && !timers[i].fired {
            let item = timers[i]
            guard let left = deadlines.remaining(item.id, total: item.total, now: now) else {
                syncTimer(item, now: now)
                continue
            }
            timers[i].remaining = left
            guard left == 0 else { continue }
            timers[i].running = false
            timers[i].fired = true
            deadlines.stop(item.id)
            finished.append(timers[i])
        }
        guard !finished.isEmpty else { return }
        saveTimers()
        for item in finished {
            logCommand("Таймер сработал: " + item.title)
            TimerAlert.show(title: item.title, timerID: item.id)
        }
    }

    func saveTimers() {
        if Monitor.isDemo { return }
        if let data = try? JSONEncoder().encode(timers) { defaults.set(data, forKey: "nora_timers") }
        if let data = try? JSONEncoder().encode(deadlines) { defaults.set(data, forKey: "nora_timer_deadlines") }
    }
    func loadTimers() {
        if Monitor.isDemo {
            let preview = InterfaceLayout.active == .pistachio
            timers = [
                TimerItem(id: "demo-tea", title: "Чай", total: 300, remaining: 184, running: true),
                TimerItem(id: "demo-focus", title: preview ? "Фокус" : "Фокус-сессия", total: 1500, remaining: preview ? 1498 : 1500, running: preview),
                TimerItem(id: "demo-oven", title: "Духовка", total: 600, remaining: 0, running: false, fired: true),
            ]
            return
        }
        if let data = defaults.data(forKey: "nora_timers"),
           let items = try? JSONDecoder().decode([TimerItem].self, from: data) { timers = items }
        let stored = defaults.data(forKey: "nora_timer_deadlines").flatMap {
            try? JSONDecoder().decode(TimerDeadlines.self, from: $0)
        }
        let now = Date()
        deadlines = stored ?? TimerDeadlines()
        for i in timers.indices where timers[i].running && !timers[i].fired {
            let item = timers[i]
            if let left = deadlines.remaining(item.id, total: item.total, now: now) {
                timers[i].remaining = left
            } else {
                syncTimer(item, now: now)
            }
        }
        if !timers.isEmpty { saveTimers() }
    }

    // MARK: - Будильник с плавным подъёмом громкости

    struct AlarmItem: Codable {
        var id: String
        var time: Date
        var label: String
        var enabled: Bool = true
        /// За сколько секунд громкость плавно доходит до максимума.
        var fade: Double = 20
        var repeatDaily: Bool = true
        /// Будить музыкой: nil — мелодией, "wave" — «Волной», иначе id плейлиста.
        var music: String?
    }

    var isAlarmRinging: Bool { ringingAlarm != nil }

    func addAlarm(at date: Date, label: String, daily: Bool = true, music: String? = nil) {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        var item = AlarmItem(id: UUID().uuidString, time: date, label: name.isEmpty ? "Будильник" : name, repeatDaily: daily)
        item.music = music
        // Музыка разгоняется дольше мелодии — минута от тихого к громкому.
        if music != nil { item.fade = 60 }
        alarms.append(item)
        alarms.sort { $0.time < $1.time }
        saveAlarms()
        logCommand("Будильник: " + name)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "HH:mm"
        toast("Будильник на \(formatter.string(from: date))")
    }

    func removeAlarm(_ index: Int) {
        guard alarms.indices.contains(index) else { return }
        let removed = alarms.remove(at: index)
        pushUndo(.alarm(item: removed, index: index))
        saveAlarms()
        toastWithUndo("Удалено: " + removed.label)
    }

    func setAlarmMusic(_ index: Int, _ music: String?) {
        guard alarms.indices.contains(index) else { return }
        alarms[index].music = music
        alarms[index].fade = music == nil ? 20 : 60
        saveAlarms()
    }

    func setAlarmEnabled(_ index: Int, _ on: Bool) {
        guard alarms.indices.contains(index) else { return }
        let now = Date()
        if on, !alarms[index].enabled, alarms[index].time <= now {
            guard let next = AlarmSchedule.nextOccurrence(of: alarms[index].time, after: now) else { return }
            alarms[index].time = next
        }
        alarms[index].enabled = on
        saveAlarms()
    }

    @MainActor
    func checkAlarm() {
        if ringingAlarm != nil {
            rampVolume()
            return
        }
        let now = Date()
        guard let index = alarms.firstIndex(where: { $0.enabled && $0.time <= now }) else { return }
        let due = alarms[index]
        if due.repeatDaily, let next = AlarmSchedule.nextOccurrence(of: due.time, after: now) {
            alarms[index].time = next
        } else {
            alarms[index].enabled = false
        }
        saveAlarms()
        startRinging(due)
    }

    @MainActor
    private func startRinging(_ alarm: AlarmItem) {
        ringingAlarm = alarm.label
        alarmStart = Date()
        alarmFade = max(1, alarm.fade)
        volumeBeforeAlarm = volume
        logCommand("Будильник сработал: " + alarm.label)
        // Плашка сверху со своей мелодией: «Выключить» или «Через 9 мин».
        TimerAlert.show(title: alarm.label, timerID: alarm.id, kind: .alarm)
        ringingMusic = alarm.music
        // Будильник с музыкой: вместо мелодии — трек, громкость с тихой до обычной за минуту.
        if let music = alarm.music {
            Ringtones.stop()
            alarmRampFrom = 0.06
            alarmRampTo = max(0.35, min(0.8, volumeBeforeAlarm ?? 0.5))
            setVolume(alarmRampFrom ?? 0.06)
            if music == "wave" {
                _ = startWave()
            } else if let index = playlists.firstIndex(where: { $0.id == music }) {
                _ = playPlaylist(at: index, startingAt: shuffleEnabled ? Int.random(in: 0..<max(1, playlists[index].tracks.count)) : 0)
            } else {
                _ = startWave()
            }
        } else {
            alarmRampFrom = nil
            alarmRampTo = nil
        }
    }

    /// Плавный подъём: от той громкости, что была, до полной за `fade` секунд (с музыкой — от тихой до обычной).
    private func rampVolume() {
        guard let start = alarmStart else { return }
        let progress = min(1, Date().timeIntervalSince(start) / alarmFade)
        if let from = alarmRampFrom, let to = alarmRampTo {
            setVolume(from + (to - from) * progress)
            return
        }
        guard let from = volumeBeforeAlarm else { return }
        setVolume(from + (1 - from) * progress)
    }

    /// «Через 9 минут»: будильник замолкает и прозвонит снова.
    func snoozeAlarm() {
        let label = ringingAlarm ?? "Будильник"
        let music = ringingMusic
        // Будильник с музыкой: на девять минут музыка замолкает.
        if music != nil, isPlaying { togglePlay() }
        stopAlarm()
        addAlarm(at: Date().addingTimeInterval(9 * 60), label: label, daily: false, music: music)
    }

    func stopAlarm() {
        Ringtones.stop()
        ringingAlarm = nil
        alarmStart = nil
        // С музыкой громкость остаётся той, до которой разогналась, — музыка играет дальше.
        if alarmRampTo != nil {
            alarmRampFrom = nil
            alarmRampTo = nil
            volumeBeforeAlarm = nil
        } else if let before = volumeBeforeAlarm {
            setVolume(before)
            volumeBeforeAlarm = nil
        }
        logCommand("Будильник выключен")
        toast("Будильник выключен")
    }

    func saveAlarms() {
        if Monitor.isDemo { return }
        if let data = try? JSONEncoder().encode(alarms) { defaults.set(data, forKey: "nora_alarms") }
    }
    func loadAlarms() {
        if Monitor.isDemo {
            let cal = Calendar.current
            func at(_ hour: Int, _ minute: Int) -> Date {
                let today = cal.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
                return today > Date() ? today : (cal.date(byAdding: .day, value: 1, to: today) ?? today)
            }
            alarms = [
                AlarmItem(id: "demo-wake", time: at(7, 30), label: "Подъём"),
                AlarmItem(id: "demo-gym", time: at(18, 45), label: "Спортзал", repeatDaily: false),
                AlarmItem(id: "demo-weekend", time: at(10, 0), label: "Выходные", enabled: false),
            ].sorted { $0.time < $1.time }
            return
        }
        if let data = defaults.data(forKey: "nora_alarms"),
           let items = try? JSONDecoder().decode([AlarmItem].self, from: data) { alarms = items }
    }

    // MARK: - Дела (список задач)

    struct TodoItem: Codable, Equatable {
        var id: String
        var text: String
        var due: Date?
        /// 0 — низкий, 1 — обычный, 2 — важное
        var priority: Int = 1
        var done: Bool = false
        var completedAt: Date? = nil
        var repeatRule: TodoRepeatRule? = nil
        var project: String? = nil
    }

    var todoProjects: [String] {
        TodoProjectHelper.uniqueProjects(from: todos.map(\.project))
    }

    // MARK: - Календарь: события Норы

    struct EventItem: Codable, Equatable {
        var id: String
        var title: String
        /// Начало — какой день и время (для сравнения используется дата).
        var start: Date
        var allDay: Bool = true
    }

    /// События на конкретную дату, отсортированные по времени.
    func events(on day: Date) -> [EventItem] {
        let cal = Calendar.current
        let target = cal.startOfDay(for: day)
        return events
            .filter { cal.isDate($0.start, inSameDayAs: target) }
            .sorted { $0.start < $1.start }
    }

    func addEvent(_ title: String, on day: Date, allDay: Bool = true) {
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        events.append(EventItem(id: UUID().uuidString, title: value, start: day, allDay: allDay))
        saveEvents()
        toast("Добавлено: " + value)
    }

    func removeEvent(at index: Int) {
        guard events.indices.contains(index) else { return }
        let removed = events.remove(at: index)
        pushUndo(.event(item: removed, index: index))
        saveEvents()
        toastWithUndo("Удалено: " + removed.title)
    }

    func saveEvents() {
        if Monitor.isDemo { return }
        if let data = try? JSONEncoder().encode(events) { defaults.set(data, forKey: "nora_events") }
    }
    func loadEvents() {
        if Monitor.isDemo {
            let cal = Calendar.current
            func day(_ offset: Int, _ hour: Int = 0) -> Date {
                let base = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: Date())) ?? Date()
                return cal.date(byAdding: .hour, value: hour, to: base) ?? base
            }
            if InterfaceLayout.active == .pistachio {
                events = [
                    EventItem(id: "demo-e1", title: "Встреча с командой", start: day(0, 15), allDay: false),
                    EventItem(id: "demo-e2", title: "Тренировка", start: day(0, 17).addingTimeInterval(1800), allDay: false),
                    EventItem(id: "demo-e3", title: "Ужин с друзьями", start: day(0, 20), allDay: false)
                ]
                return
            }
            events = [
                EventItem(id: "demo-e1", title: "Созвон с командой", start: day(0, 11)),
                EventItem(id: "demo-e2", title: "Забрать посылку", start: day(0, 18)),
                EventItem(id: "demo-e3", title: "День рождения Ани", start: day(2)),
                EventItem(id: "demo-e4", title: "Стоматолог", start: day(5, 9)),
                EventItem(id: "demo-e5", title: "Поездка на дачу", start: day(9)),
            ]
            return
        }
        if let data = defaults.data(forKey: "nora_events"),
           let stored = try? JSONDecoder().decode([EventItem].self, from: data) {
            events = stored
        }
    }

    var openTodoCount: Int { todos.filter { !$0.done }.count }

    @discardableResult
    func savePlannedTask(_ raw: String) -> String {
        let important = raw.lowercased().hasPrefix("важно ") || raw.hasPrefix("! ")
        let text = important ? String(raw.dropFirst(raw.hasPrefix("! ") ? 2 : 6)) : raw
        switch ReminderSchedule.parse(text, now: Date(), calendar: .current) {
        case .scheduled(let event):
            guard !event.text.isEmpty else { return "Уточните название дела." }
            guard let id = addTodo(event.text, due: event.due, priority: important ? 2 : 1) else {
                return "Уточните название дела."
            }
            addReminder(event.text, at: event.due, weekly: event.weekly, todoID: id)
            return "Добавила «\(event.text)». Напомню \(event.due.formatted(date: .abbreviated, time: .shortened))"
                + (event.weekly == nil ? "." : " и затем каждую неделю.")
        case .invalid: return "Проверьте время, например «завтра в 10 позвонить маме»."
        case .unspecified:
            addTodo(text, due: nil, priority: important ? 2 : 1)
            return "Добавила в дела «\(text)»."
        }
    }

    @discardableResult
    func addTodo(_ text: String, due: Date?, priority: Int, repeatRule: TodoRepeatRule? = nil, project: String? = nil) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        let id = UUID().uuidString
        todos.append(TodoItem(id: id, text: value, due: due,
                              priority: min(max(priority, 0), 2),
                              repeatRule: repeatRule == TodoRepeatRule.none ? nil : repeatRule,
                              project: TodoProjectHelper.normalize(project)))
        sortTodos()
        saveTodos()
        logCommand("Дело: " + value)
        toast("Добавлено: " + value)
        return id
    }

    func editTodo(_ id: String, text: String, due: Date?, priority: Int, repeatRule: TodoRepeatRule? = nil, project: String? = nil) {
        let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let index = todos.firstIndex(where: { $0.id == id }) else { return }
        let previousDue = todos[index].due
        todos[index].text = title
        todos[index].due = due
        todos[index].priority = min(max(priority, 0), 2)
        if let repeatRule { todos[index].repeatRule = repeatRule == TodoRepeatRule.none ? nil : repeatRule }
        if let project { todos[index].project = TodoProjectHelper.normalize(project) }
        syncReminder(for: todos[index], rescheduled: due != previousDue)
        sortTodos()
        saveTodos()
        toast("Задача обновлена")
    }

    func toggleTodo(_ index: Int, done: Bool) {
        guard todos.indices.contains(index), todos[index].done != done else { return }
        todos[index].done = done
        todos[index].completedAt = done ? Date() : nil
        syncReminder(for: todos[index])
        DailyRoutine.done(todos[index].id, completed: done)
        if done, let nextDue = TodoRecurrencePlan.nextOccurrenceDue(
            currentDue: todos[index].due,
            completedAt: Date(),
            rule: todos[index].repeatRule
        ) {
            let current = todos[index]
            todos.append(TodoItem(
                id: UUID().uuidString,
                text: current.text,
                due: nextDue,
                priority: current.priority,
                done: false,
                completedAt: nil,
                repeatRule: current.repeatRule,
                project: current.project
            ))
        }
        sortTodos()
        saveTodos()
        if done, !Self.isDemo { NotificationCenter.default.post(name: .noraTodoCompleted, object: nil) }
    }

    func syncReminder(for task: TodoItem, rescheduled: Bool = false) {
        guard let i = reminders.firstIndex(where: { $0.todoID == task.id }) else { return }
        var reminder = reminders[i]
        reminder.text = task.text
        if rescheduled, let due = task.due {
            reminder.due = due
            if reminder.weekly != nil {
                let calendar = Calendar.current
                reminder.weekly = .init(weekday: calendar.component(.weekday, from: due),
                                        hour: calendar.component(.hour, from: due),
                                        minute: calendar.component(.minute, from: due))
            }
        }
        if task.done || task.due == nil {
            if !reminder.done || rescheduled { reminder.pausedByTodo = true }
            reminder.done = true
        } else if rescheduled || reminder.pausedByTodo == true {
            let now = Date()
            if reminder.due <= now, let next = reminder.weekly?.next(after: now) { reminder.due = next }
            reminder.done = reminder.due <= now
            reminder.pausedByTodo = nil
        }
        reminders[i] = reminder
        saveReminders()
    }

    func removeTodo(_ index: Int) {
        guard todos.indices.contains(index) else { return }
        let removed = todos.remove(at: index)
        let linked = reminders.firstIndex { $0.todoID == removed.id }.map { reminders.remove(at: $0) }
        if linked != nil { saveReminders() }
        pushUndo(.todo(item: removed, index: index, reminder: linked))
        saveTodos()
        toastWithUndo("Дело удалено: " + removed.text)
    }

    /// Незакрытые идут первыми, дальше — по важности, затем по сроку.
    func sortTodos() {
        todos.sort { a, b in
            if a.done != b.done { return !a.done }
            if a.priority != b.priority { return a.priority > b.priority }
            switch (a.due, b.due) {
            case let (x?, y?): return x < y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return false
            }
        }
    }

    func saveTodos() {
        if Monitor.isDemo { return }
        if let data = try? JSONEncoder().encode(todos) { defaults.set(data, forKey: "nora_todos") }
    }
    func loadTodos() {
        if Monitor.isDemo {
            let cal = Calendar.current
            let today = cal.date(bySettingHour: 18, minute: 0, second: 0, of: Date()) ?? Date()
            if InterfaceLayout.active == .pistachio {
                func clock(_ h: Int, _ m: Int) -> Date? { cal.date(bySettingHour: h, minute: m, second: 0, of: today) }
                todos = [
                    TodoItem(id: "t1", text: "Проверить макеты Nora Desktop", due: clock(15, 0)),
                    TodoItem(id: "t2", text: "Созвониться с командой", due: clock(16, 30)),
                    TodoItem(id: "t3", text: "Настроить свет в гостиной", due: clock(19, 0)),
                    TodoItem(id: "t4", text: "Подготовить заметки к встрече", due: clock(12, 20), done: true),
                    TodoItem(id: "t5", text: "Загрузить исходники логотипа", due: clock(13, 47), done: true)
                ]
                return
            }
            todos = [
                TodoItem(id: "t1", text: "Подготовить отчёт", due: today, priority: 2),
                TodoItem(id: "t2", text: "Оплатить интернет", due: cal.date(byAdding: .day, value: -1, to: today), priority: 1),
                TodoItem(id: "t3", text: "Купить билеты на поезд", due: cal.date(byAdding: .day, value: 3, to: today), priority: 1),
                TodoItem(id: "t4", text: "Разобрать почту", due: nil, priority: 0),
                TodoItem(id: "t5", text: "Обновить резюме", due: nil, priority: 1, done: true),
            ]
            sortTodos()
            return
        }
        if let data = defaults.data(forKey: "nora_todos"),
           let items = try? JSONDecoder().decode([TodoItem].self, from: data) { todos = items }
    }

}

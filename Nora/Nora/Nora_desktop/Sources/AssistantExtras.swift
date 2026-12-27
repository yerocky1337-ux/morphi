import AppKit
import Speech
import CryptoKit

// MARK: - Режим «Не записывай»

/// Разговор без следов: пока включено, Нора ничего не запоминает в память и не пишет в журнал.
/// Включается словами «не записывай», выключается «можешь записывать» или сам через час.
enum Incognito {
    private(set) static var isOn = false
    private static var timer: Timer?

    static func set(_ on: Bool) {
        isOn = on
        timer?.invalidate()
        timer = nil
        if on {
            timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: false) { _ in
                set(false)
                Monitor.shared.toast("Прошёл час, и режим «Не записывай» выключился сам")
            }
        }
        NotificationCenter.default.post(name: .noraIncognitoChanged, object: nil)
    }

    /// Фраза про режим → ответ Норы; nil — фраза не про него.
    static func command(_ text: String) -> String? {
        let on = ["не записывай", "не запоминай этот разговор", "режим инкогнито", "включи инкогнито", "инкогнито"]
        let off = ["можешь записывать", "можешь запоминать", "выключи инкогнито", "выйди из инкогнито"]
        if off.contains(where: text.contains) {
            set(false)
            return "Хорошо, снова запоминаю, что ты рассказываешь."
        }
        if on.contains(where: text.contains) {
            set(true)
            return "Не записываю. Пока режим включён, я ничего не запомню и не внесу в журнал. Скажи «можешь записывать», чтобы выключить."
        }
        return nil
    }
}

// MARK: - Режим «Фокус»

/// 25 или 50 минут без отвлечений: Нора молчит, аватар прячется, может играть музыка; в конце — «пора отдохнуть».
enum FocusMode {
    private(set) static var endsAt: Date?
    private static var length = 0
    private static var breakTimer: Timer?
    private(set) static var breakEndsAt: Date?
    private static var timer: Timer?

    static var isOn: Bool { endsAt != nil }

    static var left: String? {
        guard let endsAt else { return nil }
        return "\(max(1, Int((endsAt.timeIntervalSinceNow / 60).rounded(.up)))) мин"
    }

    static func start(minutes: Int, music: Bool = false) {
        breakTimer?.invalidate()
        breakEndsAt = nil
        length = minutes
        let monitor = Monitor.shared
        if !music && UserDefaults.standard.bool(forKey: "nora_focus_pause_music") && monitor.isPlaying
            && monitor.externalSource == nil && monitor.currentTrackPath != nil { monitor.togglePlay() }
        endsAt = Date().addingTimeInterval(Double(minutes) * 60)
        NotificationCenter.default.post(name: .noraQuietChanged, object: nil)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: Double(minutes) * 60, repeats: false) { _ in finish(early: false) }
        if music { _ = Monitor.shared.startWave() }
        Monitor.shared.logCommand("Фокус: \(minutes) мин")
        NotificationCenter.default.post(name: .noraFocusChanged, object: nil)
    }

    static func stop() {
        breakTimer?.invalidate()
        breakEndsAt = nil
        finish(early: true)
    }

    private static func finish(early: Bool) {
        guard isOn else { return }
        timer?.invalidate()
        timer = nil
        endsAt = nil
        NotificationCenter.default.post(name: .noraQuietChanged, object: nil)
        NotificationCenter.default.post(name: .noraFocusChanged, object: nil)
        if !early {
            DailyRoutine.focusCompleted(minutes: length)
            if !Monitor.shared.quietMode {
                NotificationCenter.default.post(name: .noraTodoCompleted, object: nil)
            }
            breakEndsAt = Date().addingTimeInterval(300)
            breakTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: false) { _ in
                breakEndsAt = nil
                guard !Monitor.shared.quietMode && !AppLock.shared.isLocked else { return }
                Monitor.shared.toast("Перерыв закончился. Можно начать следующий фокус.")
            }
        }
        let line = early ? "Фокус закончен." : "Фокус закончен, ты молодец! Отдохни пять минут: встань и попей воды."
        Monitor.shared.toast(line)
        if !Monitor.shared.quietMode { Monitor.shared.speak(line) }
        Monitor.shared.logCommand(early ? "Фокус остановлен" : "Фокус закончен")
    }

    static func command(_ text: String) -> String? {
        if (text.contains("фокус") || text.contains("помодоро")) && (text.contains("стоп") || text.contains("выключи") || text.contains("останови") || text.contains("хватит")) {
            guard isOn || breakEndsAt != nil else { return "Фокус и так выключен." }
            stop()
            return "Выключила фокус."
        }
        guard text.contains("фокус") || text.contains("помодоро") else { return nil }
        let minutes = Int(text.split(whereSeparator: { !$0.isNumber }).first ?? "") ?? (text.contains("час") ? 60 : 25)
        start(minutes: min(max(minutes, 5), 180), music: text.contains("музык") || text.contains("волн"))
        return "Фокус на \(min(max(minutes, 5), 180)) минут. Я помолчу и спрячусь, а потом скажу, когда пора отдыхать."
    }
}

// MARK: - Задачи по расписанию

/// «Каждое утро в 9:00 — сводка в Telegram»: просьба Норе в заданное время, ответ — в Telegram, вслух или оба.
struct ScheduledTask: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var hour: Int
    var minute: Int
    /// Дни недели по Calendar: 1 — воскресенье … 7 — суббота. Пусто — каждый день.
    var weekdays: [Int] = []
    var request: String
    var toTelegram = true
    var aloud = false
    var enabled = true
    var lastRun: Date?
    var telegramDailyDigest: Bool? = nil
    var digestChatID: Int64? = nil
    var digestBotHash: String? = nil
    var digestLastDay: Date? = nil

    var timeTitle: String { String(format: "%02d:%02d", hour, minute) }

    var daysTitle: String {
        if weekdays.isEmpty { return "каждый день" }
        if Set(weekdays) == [2, 3, 4, 5, 6] { return "по будням" }
        if Set(weekdays) == [1, 7] { return "по выходным" }
        let names = ["вс", "пн", "вт", "ср", "чт", "пт", "сб"]
        return weekdays.sorted { ($0 + 5) % 7 < ($1 + 5) % 7 }.map { names[$0 - 1] }.joined(separator: ", ")
    }

    /// Пора ли выполнить: наступило время сегодня, подходящий день и сегодня ещё не выполняли.
    func isDue(now: Date, calendar: Calendar = .current) -> Bool {
        guard let due = scheduledDate(now: now, calendar: calendar) else { return false }
        if telegramDailyDigest == true, let day = digestLastDay, calendar.isDate(day, inSameDayAs: due) { return false }
        return lastRun.map { $0 < due } ?? true
    }

    func scheduledDate(now: Date, calendar: Calendar = .current) -> Date? {
        guard enabled else { return nil }
        let days = telegramDailyDigest == true ? [0, -1] : [0]
        for offset in days {
            guard let day = calendar.date(byAdding: .day, value: offset, to: now),
                  weekdays.isEmpty || weekdays.contains(calendar.component(.weekday, from: day)),
                  let due = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day),
                  now >= due, now.timeIntervalSince(due) < 3 * 3600 else { continue }
            return due
        }
        return nil
    }
}

enum Schedule {
    private static let key = "nora_scheduled_tasks"
    private static let outboxKey = "nora_telegram_digest_outbox"
    private static var timer: Timer?
    private static var inFlight: Set<String> = []

    private static var outbox: ScheduledDigestOutbox {
        get { UserDefaults.standard.data(forKey: outboxKey).flatMap { try? JSONDecoder().decode(ScheduledDigestOutbox.self, from: $0) } ?? ScheduledDigestOutbox() }
        set { if let data = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(data, forKey: outboxKey) } }
    }

    private static func owner() -> (chat: Int64, hash: String)? {
        guard let chat = TelegramBridge.chatID, let token = TelegramBridge.token, !token.isEmpty else { return nil }
        let hash = SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
        return (chat, hash)
    }

    static var telegramDailyTask: ScheduledTask? { tasks.first { $0.telegramDailyDigest == true } }
    static var telegramDailyDestinationMatches: Bool {
        guard let task = telegramDailyTask, let target = owner() else { return false }
        return task.digestChatID == target.chat && task.digestBotHash == target.hash
    }
    static var telegramDailyWaiting: Bool {
        guard let task = telegramDailyTask, let target = owner() else { return false }
        return outbox.entries.contains { $0.taskID == task.id && !$0.delivered && $0.expires > Date()
            && $0.chatID == target.chat && $0.botHash == target.hash }
    }

    static func setTelegramDaily(enabled: Bool, hour: Int, minute: Int) {
        guard (0...23).contains(hour), (0...59).contains(minute) else { return }
        let target = owner()
        guard !enabled || target != nil else { return }
        var list = tasks
        let existing = list.firstIndex { $0.telegramDailyDigest == true }
            ?? list.firstIndex { $0.request.lowercased() == "история дня" && $0.toTelegram && $0.weekdays.isEmpty }
        if let index = existing {
            list[index].telegramDailyDigest = true
            list[index].enabled = enabled
            list[index].hour = hour
            list[index].minute = minute
            list[index].toTelegram = true
            if enabled {
                list[index].digestChatID = target?.chat
                list[index].digestBotHash = target?.hash
            }
            if !enabled {
                var queue = outbox
                queue.entries.removeAll { $0.taskID == list[index].id && !$0.delivered }
                outbox = queue
            }
        } else if enabled {
            var task = ScheduledTask(hour: hour, minute: minute, request: "история дня")
            task.telegramDailyDigest = true
            task.digestChatID = target?.chat
            task.digestBotHash = target?.hash
            list.append(task)
        }
        tasks = list
    }

    static var tasks: [ScheduledTask] {
        get {
            guard let data = UserDefaults.standard.data(forKey: key),
                  let list = try? JSONDecoder().decode([ScheduledTask].self, from: data) else { return [] }
            return list
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(data, forKey: key) }
        }
    }

    /// Готовые задачи — одним нажатием в настройках.
    static let presets: [(title: String, task: ScheduledTask)] = [
        ("Утренняя сводка в 9:00", ScheduledTask(hour: 9, minute: 0, request: "утренняя сводка")),
        ("Итоги дня в 22:00", ScheduledTask(hour: 22, minute: 0, request: "история дня")),
        ("Домашка по будням в 17:00", ScheduledTask(hour: 17, minute: 0, weekdays: [2, 3, 4, 5, 6], request: "напомни сделать домашку")),
    ]

    static func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in tick() }
        tick()
    }

    static func tick(now: Date = Date()) {
        var list = tasks
        var changed = false
        for index in list.indices where list[index].isDue(now: now) {
            if list[index].telegramDailyDigest == true {
                guard let target = owner(), list[index].digestChatID == target.chat,
                      list[index].digestBotHash == target.hash,
                      let scheduled = list[index].scheduledDate(now: now) else { continue }
                let day = Int(Calendar.current.startOfDay(for: scheduled).timeIntervalSince1970)
                let entry = ScheduledDigestOutbox.Entry(id: "\(list[index].id):\(day)", taskID: list[index].id,
                                                        chatID: target.chat, botHash: target.hash,
                                                        text: DayStory.story(for: scheduled).plain,
                                                        expires: scheduled.addingTimeInterval(3 * 3600), retryAt: now)
                var queue = outbox
                queue.prune(now: now, chatID: target.chat, botHash: target.hash)
                queue.enqueue(entry)
                outbox = queue
                list[index].lastRun = now
                list[index].digestLastDay = Calendar.current.startOfDay(for: scheduled)
                changed = true
                continue
            }
            list[index].lastRun = now
            changed = true
            run(list[index])
        }
        if changed { tasks = list }
        deliverPending(now: now)
    }

    private static func deliverPending(now: Date) {
        let target = owner()
        var queue = outbox
        queue.prune(now: now, chatID: target?.chat, botHash: target?.hash)
        let enabled = Set(tasks.filter { $0.enabled && $0.telegramDailyDigest == true && $0.toTelegram }.map(\.id))
        queue.entries.removeAll { !$0.delivered && !enabled.contains($0.taskID) }
        outbox = queue
        guard let target, let entry = queue.next(now: now, excluding: inFlight) else { return }
        inFlight.insert(entry.id)
        TelegramBridge.shared.send(entry.text) { ok in
            inFlight.remove(entry.id)
            guard let current = owner(), current.chat == target.chat, current.hash == target.hash else { return }
            var latest = outbox
            latest.complete(id: entry.id, success: ok, now: Date())
            outbox = latest
        }
    }

    /// Выполнить сейчас: «утренняя сводка» и «история дня» Нора собирает сама, остальное — обычная просьба.
    static func run(_ task: ScheduledTask) {
        let monitor = Monitor.shared
        monitor.logCommand("По расписанию: " + task.request)
        let lower = task.request.lowercased()
        if lower.contains("сводк") {
            deliver(DailyBrief.make(), task: task)
            return
        }
        if lower.contains("история дня") || lower.contains("итоги дня") {
            deliver(DayStory.story(for: Date()).plain, task: task)
            return
        }
        if lower.hasPrefix("напомни ") {
            deliver("Напоминаю: " + String(task.request.dropFirst("напомни ".count)), task: task)
            return
        }
        let before = monitor.voiceHistory.count
        _ = monitor.handleTranscript(task.request)
        waitForReply(after: before, task: task, started: Date())
    }

    private static func waitForReply(after count: Int, task: ScheduledTask, started: Date) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            let history = Monitor.shared.voiceHistory
            if history.count > count, let last = history.last, !last.pending {
                deliver(last.reply, task: task)
            } else if Date().timeIntervalSince(started) > 120 {
                deliver(Monitor.shared.spokenAnswer.isEmpty ? "Готово: \(task.request)" : Monitor.shared.spokenAnswer, task: task)
            } else {
                waitForReply(after: count, task: task, started: started)
            }
        }
    }

    private static func deliver(_ text: String, task: ScheduledTask) {
        if task.toTelegram, TelegramBridge.chatID != nil {
            TelegramBridge.shared.send(text) { ok in
                if !ok { Monitor.shared.toast("Не удалось отправить задачу в Telegram. Проверьте подключение бота.") }
            }
        }
        if task.aloud { Monitor.shared.speak(text) }
        if !task.toTelegram || TelegramBridge.chatID == nil { Monitor.shared.toast(String(text.prefix(140))) }
    }
}

/// Утренняя сводка: дата, погода, события, дела и напоминания на сегодня — из данных Норы, без ИИ.
enum DailyBrief {
    static func make(now: Date = Date()) -> String {
        let monitor = Monitor.shared
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "EEEE, d MMMM"
        var lines = ["Доброе утро" + (monitor.ownerName.map { ", \($0)" } ?? "") + "! Сегодня " + f.string(from: now) + "."]
        if !monitor.weatherText.isEmpty { lines.append("Погода: " + monitor.weatherText) }
        let t = DateFormatter()
        t.dateFormat = "HH:mm"
        let events = monitor.events(on: now)
        if !events.isEmpty { lines.append("События: " + events.map { t.string(from: $0.start) + " " + $0.title }.joined(separator: "; ")) }
        let calendar = Calendar.current
        let todos = monitor.todos.filter { !$0.done && ($0.due.map { calendar.isDate($0, inSameDayAs: now) || $0 < now } ?? false) }
        if !todos.isEmpty { lines.append("Дела: " + todos.map(\.text).joined(separator: "; ")) }
        let reminders = monitor.reminders.filter { !$0.done && calendar.isDate($0.due, inSameDayAs: now) }
        if !reminders.isEmpty { lines.append("Напоминания: " + reminders.map { t.string(from: $0.due) + " " + $0.text }.joined(separator: "; ")) }
        if lines.count == 1 { lines.append("Планов на сегодня нет. Хорошего дня!") }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Голосовые из Telegram

/// Голосовое из Telegram (.ogg) → текст: перевод в WAV системным afconvert и распознавание речи macOS.
enum VoiceMessage {
    static func transcribe(_ url: URL, completion: @escaping (String?) -> Void) {
        let wav = FileManager.default.temporaryDirectory.appendingPathComponent("nora-tg-voice-\(UUID().uuidString).wav")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
        process.arguments = ["-f", "WAVE", "-d", "LEI16@16000", "-c", "1", url.path, wav.path]
        process.terminationHandler = { finished in
            guard finished.terminationStatus == 0 else { DispatchQueue.main.async { completion(nil) }; return }
            recognize(wav, completion: completion)
        }
        do { try process.run() } catch { completion(nil) }
    }

    private static func recognize(_ wav: URL, completion: @escaping (String?) -> Void) {
        if WhisperSpeech.isReady,
           WhisperSpeech.transcribe(file: wav, completion: { text in
               try? FileManager.default.removeItem(at: wav)
               DispatchQueue.main.async { completion(text) }
           }) { return }
        let go = {
            guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ru-RU")), recognizer.isAvailable else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            // Голосовые из Telegram также распознаются только на устройстве.
            guard recognizer.supportsOnDeviceRecognition else {
                try? FileManager.default.removeItem(at: wav)
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let request = SFSpeechURLRecognitionRequest(url: wav)
            request.shouldReportPartialResults = false
            request.requiresOnDeviceRecognition = true
            recognizer.recognitionTask(with: request) { result, error in
                guard let result, result.isFinal || error != nil else {
                    if error != nil { DispatchQueue.main.async { completion(nil) } }
                    return
                }
                try? FileManager.default.removeItem(at: wav)
                let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                DispatchQueue.main.async { completion(text.isEmpty ? nil : text) }
            }
        }
        if SFSpeechRecognizer.authorizationStatus() == .authorized { go(); return }
        SFSpeechRecognizer.requestAuthorization { status in
            if status == .authorized { go() } else { DispatchQueue.main.async { completion(nil) } }
        }
    }
}

extension Notification.Name {
    static let noraIncognitoChanged = Notification.Name("noraIncognitoChanged")
    static let noraFocusChanged = Notification.Name("noraFocusChanged")
}

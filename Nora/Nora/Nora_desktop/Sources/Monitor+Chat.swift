import AppKit
import AVFoundation
import Speech
import UniformTypeIdentifiers
import CoreServices

extension Monitor {
    private func isPersonalAction(_ raw: String) -> Bool {
        guard !RemoteContext.fromTelegram else { return false }
        let text = LocalRequest.body(raw).lowercased()
        return text.hasPrefix("поставь встречу ") || DailyPlan.mood(text) != nil || DailyRoutine.habit(text) != nil
            || ["что я делал сегодня", "что я делала сегодня", "мои привычки", "сколько потратил сегодня",
                "сколько потратила сегодня", "сколько токенов сегодня", "статистика фокуса"].contains(text)
    }

    private func personalAction(_ raw: String) -> String? {
        guard isPersonalAction(raw), !AppLock.shared.isLocked else { return nil }
        let text = LocalRequest.body(raw).lowercased()
        if text.hasPrefix("поставь встречу ") {
            let phrase = String(LocalRequest.body(raw).dropFirst("поставь встречу ".count))
            guard case .scheduled(let event) = ReminderSchedule.parse(phrase, now: Date(), calendar: .current),
                  !event.text.isEmpty, event.weekly == nil else { return "Скажите, например, «поставь встречу завтра в 15 обсуждение проекта»." }
            DispatchQueue.main.async {
                guard !AppLock.shared.isLocked else { return }
                if !AppleEventsCalendar.shared.confirm(event.text, on: event.due, allDay: false, allowLocal: true) {
                    self.addEvent(event.text, on: event.due, allDay: false)
                }
            }
            return AppleEventsCalendar.shared.enabled ? "Проверьте встречу в окне подтверждения." : "Добавляю встречу в календарь Норы."
        }
        if let mood = DailyPlan.mood(text) {
            playMood(mood)
            return "Собираю подборку «\(mood.rawValue)» из медиатеки."
        }
        if let name = DailyRoutine.habit(text) { return DailyRoutine.mark(name) }
        switch text {
        case "мои привычки":
            DispatchQueue.main.async { DailyRoutine.showHabits() }
            return "Открываю привычки за неделю."
        case "что я делал сегодня", "что я делала сегодня":
            DispatchQueue.main.async { DayStory.show() }
            return DailyRoutine.summary(Date())
        case "статистика фокуса": return DailyRoutine.summary(Date())
        default:
            return deferredAnswer(said: raw, placeholder: "Считаю расход за сегодня…") {
                UsageBudget.summary(AIUsageReader.read(), now: Date())
            }
        }
    }

    @discardableResult
    func handleTypedLocalCommand(_ text: String) -> Bool {
        let direct = localRequest(text)
        let previousTimer = timers.last?.id
        let reply: String
        if let daily = personalAction(text) {
            reply = daily
        } else if let command = ReminderSchedule.command(text) {
            reply = handleReminder(command, channel: .desktop)
        } else if let template = DailyNoteCommand.parse(text) {
            reply = dailyNoteReply(template: template)
        } else if let request = direct {
            reply = performLocalRequest(request)
        } else if let section = requestedSection(text) {
            reply = openSection(section)
        } else if let quiet = quietCommand(text) {
            reply = quiet
        } else if let name = ActionJournal.repeatName(text) {
            reply = repeatCommand(named: name)
        } else if let response = LaunchShortcutActions.answer(text) ?? ScenarioStore.answer(text) {
            reply = response
        } else if let intent = chatIntent(text) {
            reply = perform(intent, commandInput: .text)
        } else {
            return false
        }
        spokenAnswer = reply
        let timer = previousTimer == timers.last?.id ? nil : timers.last?.id
        voiceHistory.append(VoiceExchange(said: text, reply: reply, date: Date(), timeQuestion: direct?.question, timerID: timer))
        voiceStatus = "ответила"
        notifyObservers()
        return true
    }

    /// Отвечать одним временем можно только на последнее уточнение в этом разговоре.
    /// Архив, ответы модели и команды извне не создают такого разрешения.
    func localRequest(_ raw: String, followUp: Bool = true) -> LocalRequest? {
        let now = Date()
        var question: LocalRequest.Question?
        if followUp, !RemoteContext.fromTelegram, let last = voiceHistory.last,
           (0..<120).contains(now.timeIntervalSince(last.date)) {
            question = last.timeQuestion
        }
        let request = LocalRequest.parse(raw, after: question, now: now)
        if RemoteContext.fromTelegram {
            // В удалённом канале сохраняем существующие команды без доступа к будильникам Mac.
            switch request {
            case .alarm, .alarmList, .clarify(.alarm), .clarify(.dailyAlarm): return nil
            default: break
            }
        }
        return request
    }

    func startQuickTimer(_ seconds: Int) {
        guard seconds > 0, !AppLock.shared.isLocked else { return }
        toast(performLocalRequest(.timer(seconds)))
    }

    func performLocalRequest(_ request: LocalRequest) -> String {
        switch request {
        case .clock: return clockReply()
        case .clarify(let question): return question.prompt
        case .invalid(_, let message): return message
        case .timer(let seconds):
            let parts = [(seconds / 3600, "ч"), (seconds / 60 % 60, "мин"), (seconds % 60, "с")]
            let length = parts.filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: " ")
            addTimer(title: "Таймер на \(length)", seconds: Double(seconds))
            return "Запустила таймер на \(length)."
        case .alarm(let date, let daily):
            let calendar = Calendar.current
            if let existing = alarms.first(where: { alarm in
                guard alarm.enabled else { return false }
                if calendar.isDate(alarm.time, equalTo: date, toGranularity: .minute) { return true }
                return alarm.repeatDaily && alarm.time < date &&
                    calendar.dateComponents([.hour, .minute], from: alarm.time) == calendar.dateComponents([.hour, .minute], from: date)
            }) {
                let when = alarmTime(existing.time, daily: existing.repeatDaily)
                let detail = daily && !existing.repeatDaily ? " Он разовый, повтор не меняла." : ""
                return "Будильник уже включён \(when).\(detail)"
            }
            addAlarm(at: date, label: "Будильник", daily: daily)
            return "Поставила будильник \(alarmTime(date, daily: daily))."
        case .alarmList:
            let active = alarms.filter(\.enabled).sorted { $0.time < $1.time }
            guard !active.isEmpty else { return "Включённых будильников нет." }
            return active.map { "\($0.label) — \(alarmTime($0.time, daily: $0.repeatDaily))" }.joined(separator: "\n")
        case .note(let text):
            guard !notesReadOnly else { return "Не удалось открыть хранилище заметок." }
            addNote(text)
            if let error = noteSaveError { return "Не удалось сохранить заметку. " + error }
            return "Записала в заметки «\(text)»."
        case .todo(let text):
            return savePlannedTask(text)
        case .shopping(let text):
            addShopItem(text)
            return "Добавила в покупки «\(text)»."
        }
    }

    private func alarmTime(_ date: Date, daily: Bool) -> String {
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = calendar.component(.second, from: date) == 0 ? "HH:mm" : "HH:mm:ss"
        let time = formatter.string(from: date)
        if daily { return "на \(time) каждый день" }
        if calendar.isDateInToday(date) { return "на сегодня в \(time)" }
        if calendar.isDateInTomorrow(date) { return "на завтра в \(time)" }
        formatter.dateFormat = "d MMMM"
        return "на \(formatter.string(from: date)) в \(time)"
    }

    /// «Открой вкладку Музыка» всегда ведёт в Нору. Для «открой музыку»
    /// по-прежнему действует выбор пользователя для текста и голоса.
    private func requestedSection(_ raw: String) -> NoraSection? {
        guard !RemoteContext.fromTelegram else { return nil }
        let source = LocalRequest.body(raw)
        guard !source.hasPrefix("«"), !source.hasPrefix("\"") else { return nil }
        let text = VoiceCommands.normalize(source)
        let prefixes = ["открой вкладку ", "открой раздел ", "перейди во вкладку ", "перейди в раздел ",
                        "покажи вкладку ", "открой в норе "]
        var target: String
        if let prefix = prefixes.first(where: text.hasPrefix) {
            target = String(text.dropFirst(prefix.count))
        } else if ["открой будильник", "открой будильники", "открой таймеры", "открой дела", "открой задачи", "открой покупки"].contains(text) {
            target = String(text.dropFirst("открой ".count))
        } else { return nil }
        let alias = ["музыку": "музыка", "погоду": "погода", "будильники": "будильник", "таймер": "таймеры",
                     "аватара": "аватар", "задачи": "дела", "чат": "ассистент"]
        target = alias[target] ?? target
        return WorkspaceNavigation.sections.first { $0.title.lowercased() == target }
    }

    private func openSection(_ section: NoraSection) -> String {
        let screen = section.screen == WorkspaceNavigation.avatar ? InterfaceLayout.active.avatarScreen : section.screen
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .noraOpenScreen, object: screen)
            NSApp.activate(ignoringOtherApps: true)
        }
        return "Открываю «\(section.title)»."
    }

    /// В обычной переписке «продолжи», «дальше», «найди ошибку» и вопросы
    /// адресованы собеседнику. Для действий выбираем только недвусмысленные фразы.
    func chatIntent(_ raw: String) -> VoiceIntent? {
        let source = LocalRequest.body(raw)
        guard !source.contains("\n"), !LocalRequest.isCompound(source),
              !source.hasPrefix("«"), !source.hasPrefix("\""), !source.hasPrefix("“"),
              let intent = VoiceCommands.parse(source) else { return nil }
        let text = VoiceCommands.normalize(source)
        switch intent {
        case .openMusic, .openFolder, .openBrowser, .openURL, .youtubeSearch,
             .setVolume, .volumeUp, .volumeDown, .mute:
            return intent
        case .openApp(let name):
            return Monitor.findApplication(name) == nil ? nil : intent
        case .finderSearch:
            return text.hasPrefix("найди ") || text.hasPrefix("поищи ") ? intent : nil
        case .webSearch:
            let starts = ["найди в интернете ", "поищи в интернете ", "найди в сети ", "поищи в сети ",
                          "загугли ", "погугли "]
            return starts.contains(where: text.hasPrefix) ? intent : nil
        case .musicPlay, .musicPause, .musicNext, .musicPrevious:
            return ["музык", "трек", "песн", "на паузу"].contains(where: text.contains) ? intent : nil
        case .quitApp, .screenshot: return nil
        }
    }

    private func clockReply() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "HH:mm"
        return "Сейчас \(formatter.string(from: Date()))."
    }

    /// Разговор за сессию: что сказали и что Нора ответила (для экрана «Ассистент»).
    struct VoiceExchange {
        let id = UUID()
        let said: String
        var reply: String
        let date: Date
        /// Ответ ещё готовится: просьбу выполняет ИИ-помощник.
        var pending = false
        /// Что помощник делал по ходу: «AppleScript: открываю Safari».
        var steps: [String] = []
        /// Прикреплённые файлы — видны в пузыре сообщения.
        var attachments: [URL] = []
        var chatError: String? = nil
        var canRetryChat = false
        var branch: ChatBranch?
        /// Только для следующей реплики в живом чате. Не записывается в архив.
        var timeQuestion: LocalRequest.Question? = nil
        // Search results are local UI state. Never include these paths in AI context or the archive.
        var fileResults: [PistachioFileResult] = []
        var timerID: String? = nil
    }

    /// Служебно: NORA_CHAT_DEMO_HISTORY=<n> — длинная демо-история для замера отрисовки ленты.
    static var demoVoiceHistory: [VoiceExchange] {
        guard isDemo else { return [] }
        if InterfaceLayout.active == .pistachio && ProcessInfo.processInfo.environment["NORA_CHAT_DEMO_HISTORY"] == nil {
            let now = Date()
            let folder = URL(fileURLWithPath: "/tmp/Документы/Nora", isDirectory: true)
            let files = [PistachioFileResult(url: folder.appendingPathComponent("Nora Desktop.fig"),
                                             modified: now.addingTimeInterval(-2700), folder: false),
                         PistachioFileResult(url: folder.appendingPathComponent("Nora Mobile.fig"),
                                             modified: now.addingTimeInterval(-86400), folder: false)]
            return [
                VoiceExchange(said: "Нора, найди последний макет в Finder", reply: "Нашла два файла. Последним ты менял макет для macOS.",
                              date: now.addingTimeInterval(-65), fileResults: files),
                VoiceExchange(said: "Открой первый и поставь таймер на 25 минут", reply: "Открыла Nora Desktop.fig и запустила таймер.",
                              date: now.addingTimeInterval(-2), timerID: "demo-focus")
            ]
        }
        let samples: [(String, String, [String])] = [
            ("Нора, открой ютуб", "Открываю youtube.com.", []),
            ("Найди в Finder отчёт", "Ищу «отчёт» в Finder.", []),
            ("Таймер на 10 минут", "Таймер на 10 минут пошёл.", []),
            ("Сколько места занимают Загрузки и что там самое большое?",
             "Загрузки занимают 12 гигабайт, больше всего — видео «Отпуск.mov» на 4 гигабайта.",
             ["Команда: считаю размер папки Загрузки", "Команда: ищу самые большие файлы"]),
        ]
        let count = ProcessInfo.processInfo.environment["NORA_CHAT_DEMO_HISTORY"].flatMap(Int.init)
            ?? samples.count
        return (0..<max(0, count)).map { index in
            let sample = samples[index % samples.count]
            return VoiceExchange(said: sample.0, reply: sample.1,
                                 date: Date().addingTimeInterval(-TimeInterval((count - index) * 20)),
                                 steps: sample.2)
        }
    }

    /// Служебно: дописать демо-реплику — замер дописывания в ленте.
    func appendDemoExchange() {
        voiceHistory.append(VoiceExchange(said: "Замер потока", reply: "Ответ на замер потока.", date: Date()))
    }

    /// Служебно: правит последний ответ — проверка правки пузыря на месте.
    func editLastDemoReply() {
        guard !voiceHistory.isEmpty else { return }
        voiceHistory[voiceHistory.count - 1].reply += " Проверка правки."
    }

    func replaceChatSuffix(at index: Int, with rows: [VoiceExchange]) {
        guard !agentRunning, voiceHistory.indices.contains(index),
              !voiceHistory.contains(where: \.pending) else { return }
        voiceHistory.replaceSubrange(index..., with: rows)
        notifyObservers()
    }

    func clearVoiceHistory() {
        voiceHistoryGeneration = UUID()
        activeFileSearch = nil
        textChatTask?.cancel()
        textChatTask = nil
        agent?.cancel()
        agent = nil
        agentRunning = false
        activeAgentRemote = false
        remark = nil
        voiceHistory.removeAll()
    }

    /// Загрузить разговор из архива сайдбара «Ассистента» обратно в ленту.
    func loadVoiceHistory(_ exchanges: [VoiceExchange]) {
        voiceHistoryGeneration = UUID()
        activeFileSearch = nil
        textChatTask?.cancel()
        textChatTask = nil
        agent?.cancel()
        agent = nil
        agentRunning = false
        activeAgentRemote = false
        remark = nil
        voiceHistory = exchanges.filter { !$0.pending }.map { exchange in
            var restored = exchange
            restored.timeQuestion = nil
            restored.fileResults = []
            restored.timerID = nil
            return restored
        }
    }

    // MARK: - ИИ-помощник (Claude)

    /// Сложные просьбы выполняет Claude: «найди самый большой файл в загрузках»,
    /// «создай на рабочем столе папку и положи туда скриншот».
    var agentEnabled: Bool {
        get { defaults.object(forKey: "nora_agent_enabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "nora_agent_enabled") }
    }

    var agentConfirmMode: AgentConfirm {
        get { AgentConfirm(rawValue: defaults.integer(forKey: "nora_agent_confirm")) ?? .risky }
        set { defaults.set(newValue.rawValue, forKey: "nora_agent_confirm") }
    }

    /// Помощник готов: есть ключ выбранного сервиса (или сервису ключ не нужен).
    var hasClaudeKey: Bool { AIProviders.ready }
    var agentAvailable: Bool { agentEnabled && hasClaudeKey && !Monitor.isDemo }
    /// Нужен ли для фразы помощник: простые команды Нора делает сама и мгновенно,
    /// а всё составное или незнакомое отдаёт Claude.
    func shouldUseAgent(_ raw: String) -> Bool {
        guard !isPersonalAction(raw), agentAvailable, localRequest(raw) == nil, requestedSection(raw) == nil,
              QuietModeCommand.parse(raw) == nil, ReminderSchedule.command(raw) == nil,
              DailyNoteCommand.parse(raw) == nil, ActionJournal.repeatName(raw) == nil, !LaunchShortcutActions.handles(raw) else { return false }
        // Уже умеет сама — ИИ не нужен, ответ мгновенный.
        if SkillBook.shared.match(raw) != nil || ScenarioStore.match(raw) != nil { return false }
        if case .openMusic? = VoiceCommands.parse(raw) { return false }
        let text = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let words = text.split(separator: " ").count
        let compound = [" и ", " потом ", " затем ", " после этого ", " а также ", ", "].contains { text.contains($0) }
        if compound || words > 8 { return true }
        return !handlesLocally(raw)
    }

    /// Поймёт ли фразу сама Нора — те же правила, что в answer(for:), но без действий.
    func handlesLocally(_ raw: String) -> Bool {
        if isPersonalAction(raw) || localRequest(raw) != nil || requestedSection(raw) != nil { return true }
        let text = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if QuietModeCommand.parse(raw) != nil || ReminderSchedule.command(raw) != nil || DailyNoteCommand.parse(raw) != nil { return true }
        if ActionJournal.repeatName(raw) != nil || LaunchShortcutActions.handles(raw) || folderSizeQuery(raw) != nil { return true }
        if let intent = VoiceCommands.parse(raw) {
            // «Открой первое видео из рекомендаций» — это не программа: такую просьбу делает ИИ-помощник.
            switch intent {
            case .openApp(let name), .quitApp(let name): return Monitor.findApplication(name) != nil
            default: return true
            }
        }
        if MemoryParser.intent(raw) != nil || ScenarioStore.match(raw) != nil || SkillBook.shared.match(raw) != nil { return true }
        let prefixes = ["добавь заметку ", "запиши заметку ", "запиши ", "купить ",
                        "в список покупок ", "добавь в покупки ", "добавь дело ", "дело ", "задача "]
        if prefixes.contains(where: { text.hasPrefix($0) }) { return true }
        // С подключённым ИИ приветствия и болтовню ведёт он — живо, как человек, а не заготовкой.
        let chat = ["привет", "здравствуй"]
        if chat.contains(where: { text.contains($0) }) { return !agentAvailable }
        let words = ["который час", "сколько времени", "погода", "что играет"]
        return text == "время" || words.contains { text.contains($0) }
    }

    func answerFromTelegram(_ raw: String, completion: @escaping (String) -> Void) {
        if !Monitor.isDemo { NoraCharacter.shared.learn(raw) }
        telegramLocalReply = completion
        telegramLocalDeferred = false
        let reply = answer(for: raw)
        let deferred = telegramLocalDeferred
        telegramLocalReply = nil
        telegramLocalDeferred = false
        if !deferred { completion(reply) }
    }

    /// Ответ, который считается в фоне: сразу «Считаю…», потом настоящий — в разговор и вслух.
    func deferredAnswer(said: String, placeholder: String, work: @escaping () -> String) -> String {
        if let reply = telegramLocalReply {
            telegramLocalDeferred = true
            DispatchQueue.global(qos: .userInitiated).async {
                let result = work()
                DispatchQueue.main.async { reply(result) }
            }
            return placeholder
        }
        let generation = voiceHistoryGeneration
        DispatchQueue.global(qos: .userInitiated).async {
            let reply = work()
            DispatchQueue.main.async {
                guard self.voiceHistoryGeneration == generation else { return }
                if let index = self.voiceHistory.lastIndex(where: { $0.said == said && $0.reply == placeholder }) {
                    self.voiceHistory[index].reply = reply
                }
                self.spokenAnswer = reply
                self.toast(reply)
                self.speak(reply)
                self.notifyObservers()
            }
        }
        return placeholder
    }

    /// Поручение из чата проходит с подтверждением каждого шага. Вложения и
    /// повтор отправки текстового ответа никогда не повышают права запроса.
    func startTextChat(_ request: String, attachments: [ChatAttachment] = [], retrying: UUID? = nil,
                       provider: AIProvider = AIProviders.current, effort: AITextStream.Effort = .automatic) {
        guard !agentRunning, AIProviders.isReady(provider) else { return }
        if agentEnabled, !Self.isDemo, !RemoteContext.fromTelegram, retrying == nil, attachments.isEmpty,
           LocalRequest.requestsTools(request) {
            startAgent(request, forceTools: true, provider: provider, fromChat: true)
            return
        }
        let key = AIProviders.key(of: provider) ?? ""
        let history = voiceHistory.filter { !$0.pending && $0.id != retrying && $0.chatError == nil && $0.branch?.needsAnswer != true }
        let context = ConversationContext.build(history.map { (said: $0.said, reply: $0.reply) })
        var exchange = VoiceExchange(said: request, reply: "", date: Date(), pending: true,
                                     attachments: attachments.map(\.url))
        if let index = voiceHistory.firstIndex(where: { $0.id == retrying }), index == voiceHistory.indices.last {
            exchange.branch = voiceHistory[index].branch
            exchange.branch?.needsAnswer = false
            voiceHistory[index] = exchange
        } else {
            voiceHistory.append(exchange)
        }
        let generation = voiceHistoryGeneration
        agentRunning = true
        activeAgentRemote = false
        voiceStatus = "Думаю…"

        textChatTask = Task { @MainActor [weak self] in
            func currentIndex() -> Int? {
                guard let self, self.voiceHistoryGeneration == generation else { return nil }
                return self.voiceHistory.firstIndex { $0.id == exchange.id && $0.pending }
            }

            let prompt = context.isEmpty ? request : "Недавний разговор:\n\(context)\n\nНовый запрос:\n\(request)"
            let input = await Task.detached(priority: .userInitiated) {
                let message = prompt + ChatAttachment.prompt(for: attachments)
                let images = attachments.compactMap(\.imageBlock)
                return images.isEmpty ? message as Any : [["type": "text", "text": message]] + images
            }.value

            do {
                let answer = try await AITextStream.run(
                    provider: provider, key: key,
                    system: "Ты Нора, помощница в режиме Чат. Отвечай текстом на языке пользователя. Если нужен код, приведи полный код с отступами. Не утверждай, что запускала команды или выполняла действия.",
                    content: input, effort: effort
                ) { partial in
                    guard let self, let index = currentIndex() else { return }
                    self.voiceHistory[index].reply = partial
                    self.voiceStatus = "Пишу ответ…"
                    self.notifyObservers()
                }
                guard let self, let index = currentIndex() else { return }
                self.voiceHistory[index].reply = answer.text
            } catch {
                guard let self, let index = currentIndex() else { return }
                if error is CancellationError {
                    if self.voiceHistory[index].reply.isEmpty { self.voiceHistory[index].reply = "Генерация остановлена." }
                } else {
                    self.voiceHistory[index].chatError = error.localizedDescription
                    switch error as? AITextStream.Failure {
                    case .address, .key, .forbidden, .model:
                        self.voiceHistory[index].canRetryChat = false
                    default:
                        self.voiceHistory[index].canRetryChat = true
                    }
                }
            }

            guard let self, let index = currentIndex() else { return }
            self.voiceHistory[index].pending = false
            self.textChatTask = nil
            self.agentRunning = false
            self.voiceStatus = "Готова слушать"
            self.notifyObservers()
        }
        notifyObservers()
    }

    /// Отдаёт просьбу помощнику. Ответ появится в разговоре и прозвучит, когда будет готов.
    func startAgent(_ request: String, attachments: [ChatAttachment] = [], forceTools: Bool = false,
                    provider: AIProvider = AIProviders.current, commandInput: VoiceCommands.CommandInput = .text,
                    fromChat: Bool = false) {
        if !Monitor.isDemo && attachments.isEmpty { NoraCharacter.shared.learn(request) }
        guard !agentRunning else {
            voiceHistory.append(VoiceExchange(said: request, reply: "Подождите, я ещё выполняю прошлую просьбу.",
                                              date: Date()))
            speak("Подождите, я ещё выполняю прошлую просьбу.")
            return
        }
        // В плохом настроении Нора может отказаться от необязательной просьбы.
        if let refusal = moodRefusal(for: request) {
            nextMood = .sad
            NotificationCenter.default.post(name: .noraMood, object: Mood.sad.rawValue)
            voiceHistory.append(VoiceExchange(said: request, reply: refusal, date: Date()))
            spokenAnswer = refusal
            logCommand("Нора не в настроении: " + request)
            toast(refusal)
            speak(refusal)
            notifyObservers()
            return
        }
        guard AIProviders.isReady(provider) else { return }
        let key = AIProviders.key(of: provider) ?? ""
        let answeredRemark = freshRemark
        let context = ConversationContext.build(
            voiceHistory.filter { !$0.pending && $0.branch?.needsAnswer != true }.map { (said: $0.said, reply: $0.reply) },
            remark: answeredRemark)
        if answeredRemark != nil { remark = nil }
        let generation = voiceHistoryGeneration
        activeAgentRemote = RemoteContext.fromTelegram
        var exchange = VoiceExchange(said: request, reply: "Думаю…", date: Date(), pending: true)
        exchange.attachments = attachments.map(\.url)
        voiceHistory.append(exchange)
        agentRunning = true
        voiceStatus = "выполняю просьбу"
        logCommand("Помощник: " + request)

        // Просто поговорить или спросить — один короткий запрос без инструментов: в разы быстрее.
        // «Да» на «Включить музыку?» — нужно действие, значит долгий путь с инструментами.
        // С вложениями — всегда помощник: он видит картинки и может работать с файлами.
        if !forceTools, attachments.isEmpty, !needsTools(request), !(answeredRemark.map(needsTools) ?? false) {
            let prompt = chatPrompt(request, context: context)
            AIProviders.complete(prompt, provider: provider) { [weak self] result in
                guard let self, self.voiceHistoryGeneration == generation,
                      self.voiceHistory.contains(where: { $0.id == exchange.id }) else { return }
                self.agentRunning = false
                self.activeAgentRemote = false
                let reply: String
                switch result {
                case .success(let raw):
                    let (mood, text) = Mood.split(raw)
                    self.nextMood = mood
                    if let mood { NotificationCenter.default.post(name: .noraMood, object: mood.rawValue) }
                    reply = text.isEmpty ? "Хм, задумалась… спроси ещё раз?" : text
                case .failure(let error):
                    reply = "Не получилось ответить: \(error.localizedDescription)"
                }
                if let index = self.voiceHistory.firstIndex(where: { $0.id == exchange.id }) {
                    self.voiceHistory[index].reply = reply
                    self.voiceHistory[index].pending = false
                }
                self.spokenAnswer = reply
                self.voiceStatus = "ответила"
                self.toast(reply)
                self.speak(reply)
                self.notifyObservers()
            }
            return
        }

        let remoteRequest = RemoteContext.fromTelegram
        let worker = NoraAgent(apiKey: key, confirmMode: fromChat ? .always : agentConfirmMode,
                               provider: provider, remote: remoteRequest)
        worker.onStep = { [weak self] step in
            DispatchQueue.main.async {
                guard let self, self.voiceHistoryGeneration == generation,
                      let index = self.voiceHistory.firstIndex(where: { $0.id == exchange.id }) else { return }
                self.voiceHistory[index].steps.append(step)
                self.voiceStatus = step
                self.notifyObservers()
            }
        }
        worker.localCommand = { [weak self] phrase in
            guard let self, self.voiceHistoryGeneration == generation else { return "Разговор изменился." }
            if let command = ReminderSchedule.command(phrase) {
                switch command {
                case .draft: break
                case .save, .cancel: return "Подтвердить или отменить напоминание может только пользователь."
                }
            }
            if remoteRequest, let scenario = ScenarioStore.match(phrase) {
                return TelegramControl.response(command: "/scenario \(scenario.id)") ?? "Сценарий недоступен."
            }
            let previousRemote = RemoteContext.fromTelegram
            RemoteContext.fromTelegram = remoteRequest
            defer { RemoteContext.fromTelegram = previousRemote }
            return self.answer(for: phrase, commandInput: remoteRequest ? nil : commandInput)
        }
        worker.memory = memorySummary() + "\nХарактер и манера общения: " + NoraCharacter.shared.instruction
            + "\n" + NoraReplyTone.current.instruction
        worker.mood = moodForPrompt
        worker.rememberFact = { [weak self] fact in
            guard let self, self.voiceHistoryGeneration == generation else { return "Разговор изменился." }
            return self.remember(fact, source: "помощник")
        }
        agent = worker
        worker.attachments = attachments
        worker.run(request: request, context: context) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.voiceHistoryGeneration == generation,
                      self.voiceHistory.contains(where: { $0.id == exchange.id }) else { return }
                self.agentRunning = false
                self.activeAgentRemote = false
                self.agent = nil
                var reply: String
                switch result {
                case .success(let raw):
                    // «[радость] Ура!» → настроение для голоса и анимации, текст без тега.
                    let (mood, text) = Mood.split(raw)
                    self.nextMood = mood
                    if let mood { NotificationCenter.default.post(name: .noraMood, object: mood.rawValue) }
                    reply = text
                    // Получилось без поиска и снимков — запоминаем как навык, в следующий раз без ИИ.
                    if !fromChat && !worker.lookedUp {
                        SkillBook.shared.learn(phrase: request, steps: worker.recipe, reply: text, monitor: self)
                    }
                case .failure(let error): reply = error.localizedDescription
                }
                if let index = self.voiceHistory.firstIndex(where: { $0.id == exchange.id }) {
                    self.voiceHistory[index].reply = reply
                    self.voiceHistory[index].pending = false
                }
                self.spokenAnswer = reply
                self.voiceStatus = "ответила"
                self.logCommand("Помощник ответил: " + String(reply.prefix(60)))
                if !fromChat {
                    self.toast(reply)
                    self.speak(reply)
                }
                self.notifyObservers()
            }
        }
    }

    func cancelTelegramAgent() {
        guard activeAgentRemote, agentRunning else { return }
        voiceHistoryGeneration = UUID()
        textChatTask?.cancel()
        textChatTask = nil
        agent?.cancel()
        agent = nil
        agentRunning = false
        activeAgentRemote = false
        for index in voiceHistory.indices where voiceHistory[index].pending {
            voiceHistory[index].pending = false
            voiceHistory[index].reply = "Запрос отменён: подключение Telegram изменилось."
        }
        voiceStatus = "запрос Telegram отменён"
        notifyObservers()
    }

    func cancelAgent() {
        textChatTask?.cancel()
        agent?.cancel()
    }

    /// Здесь Нора «обдумывает» сказанное и решает, что ответить.
    func answer(for raw: String, commandInput: VoiceCommands.CommandInput? = nil) -> String {
        let text = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "Я не расслышала." }

        if let daily = personalAction(raw) { return daily }
        if let name = ActionJournal.repeatName(raw) { return repeatCommand(named: name) }

        if let command = ReminderSchedule.command(raw) {
            return handleReminder(command, channel: RemoteContext.fromTelegram ? .telegram : .desktop)
        }
        if let template = DailyNoteCommand.parse(raw) { return dailyNoteReply(template: template) }
        if let request = localRequest(raw, followUp: false) { return performLocalRequest(request) }
        if let section = requestedSection(raw) { return openSection(section) }

        // «Не беспокой» / «можешь говорить» — тишина и Нора на Доке.
        if let reply = quietCommand(raw) { return reply }

        // Telegram: «напиши @user привет» — открыть чат с человеком; «отправь в телеграм …» — себе через бота.
        if let telegram = TelegramBridge.command(raw) {
            if let username = telegram.username {
                TelegramBridge.openChat(username: username, text: telegram.text)
                return telegram.text.isEmpty ? "Открываю чат с @\(username) в Telegram."
                    : "Открыла чат с @\(username) и вписала текст. Проверьте и отправьте."
            }
            guard TelegramBridge.chatID != nil else {
                return "Подключите своего бота: «Настройки Норы» → «Telegram»."
            }
            TelegramBridge.shared.send(telegram.text)
            return "Отправила в Telegram."
        }

        // «Не записывай» — разговор без памяти и журнала.
        if let reply = Incognito.command(text) { return reply }
        // «Фокус на 25 минут» — Нора молчит и прячется, потом зовёт отдохнуть.
        if let reply = FocusMode.command(text) { return reply }
        if text.contains("сводк") && (text.contains("утрен") || text.contains("дай") || text.contains("расскажи") || text == "сводка") {
            return DailyBrief.make()
        }

        // «Включи волну» — бесконечная подборка по тому, что играет.
        if text.contains("волн") && (text.contains("включи") || text.contains("запусти") || text == "волна" || text == "моя волна") {
            return text.contains("мо") ? startMyWave() : startWave()
        }
        if text.contains("итоги года") {
            DispatchQueue.main.async { YearWrap.show() }
            return "Открываю итоги года."
        }

        // «История дня» / «итоги дня» — что слушали и что сделали.
        if text.contains("история дня") || text.contains("итоги дня") || text.contains("истории дня") {
            let yesterday = text.contains("вчера")
            let day = yesterday ? Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date() : Date()
            DispatchQueue.main.async { DayStory.show(day: day) }
            let story = DayStory.story(for: day)
            return story.isEmpty ? "За этот день я ничего не записала." : (story.sections.compactMap { $0.lines.first }.joined(separator: ". ") + ".")
        }

        // «Сколько места занимают Загрузки?» — считает сама, без ИИ.
        if let folder = folderSizeQuery(raw) {
            return deferredAnswer(said: raw, placeholder: "Считаю, сколько занимают \(folder.title)…") {
                Monitor.folderReport(folder.url, title: folder.title)
            }
        }

        // Сценарий по названию: «рабочее место», «запусти стрим».
        if let reply = ScenarioStore.answer(raw) { return reply }

        // Навык, которому Нора научилась у ИИ, — выполняет сама, мгновенно.
        if let skill = SkillBook.shared.match(raw) { return SkillBook.shared.perform(skill, monitor: self) }

        // Память: «запомни, что…», «что ты обо мне знаешь», «меня зовут…».
        if let reply = answerFromMemory(raw) { return reply }

        if let reply = LaunchShortcutActions.answer(raw) { return reply }

        // Команды для компьютера: браузер, сайты, поиск, Finder, приложения, звук.
        // Фразы вида «напомни…» и «запиши…» сюда не попадают — у них свой глагол.
        if let intent = VoiceCommands.parse(raw) {
            return perform(intent, commandInput: commandInput)
        }

        func after(_ prefixes: [String]) -> String? {
            for prefix in prefixes where text.hasPrefix(prefix) {
                let rest = String(raw.dropFirst(prefix.count))
                let value = rest.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { return value }
            }
            return nil
        }

        if text.contains("привет") || text.contains("здравствуй") {
            return "Здравствуйте! Я слушаю."
        }
        if text.contains("который час") || text.contains("сколько времени") || text == "время" {
            return clockReply()
        }
        if let body = after(["добавь заметку ", "запиши заметку ", "запиши "]) {
            addNote(body)
            if let error = noteSaveError { return "Не удалось сохранить заметку. " + error }
            return "Записала: \(body)."
        }
        if let item = after(["купить ", "в список покупок ", "добавь в покупки "]) {
            addShopItem(item)
            return "Добавила в покупки: \(item)."
        }
        if let body = after(["добавь дело ", "дело ", "задача "]) {
            addTodo(body, due: nil, priority: 1)
            return "Записала дело: \(body)."
        }
        if text.contains("погода") {
            if weatherText.isEmpty { refreshWeather() }
            return weatherText.isEmpty ? "Смотрю погоду, отвечу через секунду." : "Погода: \(weatherText)"
        }
        if text.contains("что играет") || text.contains("музык") {
            if let source = externalSource {
                return "Играет «\(trackTitle)», исполнитель \(trackArtist), источник \(source)."
            }
            if let file = openedFileName {
                return "Играет файл «\(file)»."
            }
            return "Сейчас ничего не играет."
        }
        if text.contains("памят") || text.contains("состояни") || text.contains("загрузк") {
            return String(format: "Свободно памяти %.1f гигабайта, процессор загружен на %.0f процентов.",
                          snap.ram_free_gb, snap.cpu_load * 100)
        }
        return "Не поняла просьбу. Скажите, например: «открой ютуб», «найди в Finder отчёт» "
            + "или «таймер на десять минут»."
            + (hasClaudeKey ? "" : " А чтобы я выполняла любые просьбы, подключите ИИ в «Ассистенте».")
    }

}

// MARK: - Настроение ответа и «не беспокоить»

/// Настроение, которое ИИ ставит в начале ответа: по нему меняются интонация и анимация Норы.
enum Mood: String, CaseIterable {
    case joy = "радость", tender = "нежность", calm = "спокойствие", surprise = "удивление"
    case sad = "грусть", joke = "шутка", care = "забота", focus = "сосредоточенность"

    /// Высота и темп голоса Silero для настроения.
    var prosody: (pitch: String, rate: String) {
        switch self {
        case .joy: return ("high", "fast")
        case .joke: return ("high", "medium")
        case .surprise: return ("x-high", "medium")
        case .tender, .care: return ("medium", "slow")
        case .calm: return ("low", "slow")
        case .sad: return ("low", "x-slow")
        case .focus: return ("medium", "medium")
        }
    }

    /// «[радость] Ура!» → (.joy, «Ура!»). Без тега — (nil, текст как есть).
    static func split(_ raw: String) -> (Mood?, String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("["), let close = text.firstIndex(of: "]") else { return (nil, text) }
        let tag = text[text.index(after: text.startIndex)..<close].lowercased().trimmingCharacters(in: .whitespaces)
        let rest = text[text.index(after: close)...].trimmingCharacters(in: .whitespacesAndNewlines)
        return (Mood(rawValue: tag), rest.isEmpty ? text : rest)
    }
}

extension Notification.Name {
    /// Настроение ответа (object — rawValue Mood): аватар играет подходящую анимацию.
    static let noraMood = Notification.Name("noraMood")
    /// Нора замолчала или снова разговаривает (режим «не беспокоить»).
    static let noraQuietChanged = Notification.Name("noraQuietChanged")
}

extension Monitor {
    /// «Не беспокоить»: Нора не болтает сама, ничего не предлагает и сидит на Доке. Отвечает, только если спросить.
    /// Плохое настроение влияет на ответы: грустная или сонная Нора отказывается от необязательных просьб.
    var moodAffectsRequests: Bool {
        get { defaults.object(forKey: "nora_mood_requests") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "nora_mood_requests") }
    }

    var quietPreference: QuietModePreference { quietSettings.preference }

    var quietMode: Bool { quietPreference.isActive(at: Date()) || FocusMode.isOn }

    func setQuietMode(_ on: Bool) {
        quietSettings.set(on ? .indefinite : .off)
    }

    @discardableResult
    func setQuietMode(minutes: Int) -> String {
        guard (1...QuietModeCommand.maximumMinutes).contains(minutes) else { return QuietModeCommand.durationHelp }
        let deadline = Date().addingTimeInterval(Double(minutes) * 60)
        quietSettings.set(.until(deadline))
        return "Не буду беспокоить до \(Self.quietTimeLabel(deadline))."
    }

    static func quietTimeLabel(_ deadline: Date) -> String {
        DateFormatter.localizedString(from: deadline,
                                      dateStyle: Calendar.current.isDateInToday(deadline) ? .none : .short,
                                      timeStyle: .short)
    }

    func quietCommand(_ raw: String) -> String? {
        guard let command = QuietModeCommand.parse(raw) else { return nil }
        switch command {
        case .enable:
            setQuietMode(true)
            return "Хорошо, не буду мешать. Посижу тихонько."
        case .disable:
            setQuietMode(false)
            return FocusMode.isOn ? "Режим «Не беспокоить» выключен. Фокус ещё идёт." : "Я снова с тобой!"
        case let .timed(minutes):
            return setQuietMode(minutes: minutes)
        case .invalidDuration:
            return QuietModeCommand.durationHelp
        }
    }
}

// MARK: - Local results in the desktop chat

extension Monitor {
    /// A closed chat, restored history or locked workspace must never retain a live file reference.
    @MainActor
    func clearLocalFileResults() {
        if activeFileSearch != nil { textChatTask?.cancel() }
        var changed = false
        for index in voiceHistory.indices where !voiceHistory[index].fileResults.isEmpty {
            voiceHistory[index].fileResults.removeAll()
            changed = true
        }
        if changed { notifyObservers() }
    }

    @MainActor
    func handleFileConversation(_ text: String) -> Bool {
        guard InterfaceLayout.active == .pistachio, !RemoteContext.fromTelegram, !AppLock.shared.isLocked,
              !agentRunning, !isComposerDictating else { return false }
        if let message = voiceHistory.last,
           let request = PistachioFileRequest.choice(text, since: message.date, count: message.fileResults.count) {
            let item = message.fileResults[request.index]
            guard !Self.isDemo else {
                toast("В деморежиме файлы не открываются.")
                return true
            }
            let alert = NSAlert()
            alert.messageText = request.timer == nil ? "Открыть файл?" : "Открыть файл и запустить таймер?"
            alert.informativeText = item.url.path + (request.timer.map { "\nТаймер на \($0) с" } ?? "")
            alert.addButton(withTitle: "Открыть")
            alert.addButton(withTitle: "Отмена")
            let accepted = alert.runModal() == .alertFirstButtonReturn
            guard !AppLock.shared.isLocked, voiceHistory.last?.id == message.id,
                  voiceHistory.last?.fileResults == message.fileResults else { return true }
            let opened = accepted && PistachioFileSearch.reveal(item, open: true)
            var reply = !accepted ? "Отменила." : opened ? "Открыла файл." : "Не удалось открыть файл. Выберите его в Finder."
            var timer: String?
            if opened, let seconds = request.timer {
                reply += " " + performLocalRequest(.timer(seconds))
                timer = timers.last?.id
            }
            voiceHistory.append(VoiceExchange(said: text, reply: reply, date: Date(), timerID: timer))
            notifyObservers()
            return true
        }
        guard case let .finderSearch(raw) = chatIntent(text) else { return false }
        let query = PistachioFileRequest.query(raw)
        guard !query.isEmpty else { return false }
        if Self.isDemo {
            voiceHistory.append(VoiceExchange(said: text, reply: "В деморежиме поиск не обращается к файлам Mac.", date: Date()))
            notifyObservers()
            return true
        }
        let exchange = VoiceExchange(said: text, reply: "Ищу в файлах Mac…", date: Date(), pending: true)
        activeFileSearch = exchange.id
        let generation = voiceHistoryGeneration
        voiceHistory.append(exchange)
        agentRunning = true
        activeAgentRemote = false
        voiceStatus = "Ищу файлы…"
        let home = FileManager.default.homeDirectoryForCurrentUser
        textChatTask = Task { @MainActor [weak self] in
            let lookup = Task.detached(priority: .userInitiated) { PistachioFileSearch.results(for: query, in: home) }
            let hits = await withTaskCancellationHandler(operation: { await lookup.value }, onCancel: { lookup.cancel() })
            guard let self, generation == self.voiceHistoryGeneration, self.activeFileSearch == exchange.id else { return }
            self.activeFileSearch = nil
            self.agentRunning = false
            self.textChatTask = nil
            self.voiceStatus = "готова слушать"
            guard let i = self.voiceHistory.firstIndex(where: { $0.id == exchange.id }) else { return }
            let cancelled = Task.isCancelled || AppLock.shared.isLocked
            var result = self.voiceHistory[i]
            result.pending = false
            result.fileResults = cancelled ? [] : hits
            result.reply = cancelled ? "Поиск отменён." : hits.isEmpty
                ? "Среди доступных файлов совпадений нет. Попробуйте другое название."
                : (hits.count == 1 ? "Нашла одно совпадение." : "Самое свежее совпадение вверху списка.")
            self.voiceHistory[i] = result
            self.notifyObservers()
        }
        notifyObservers()
        return true
    }
}

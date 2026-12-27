import AppKit

// MARK: - Нора в Telegram

/// Связь с Telegram через вашего собственного бота (его создают в @BotFather, ключ вставляете вы).
/// Пишете боту — отвечает Нора: выполняет просьбы на Mac, смотрит присланные фото и файлы.
/// Напоминания и уведомления Норы приходят туда же. Нора слушает только ваш чат — тот,
/// который привязан кодом; чужие сообщения боту она не выполняет.
/// Плюс открыть чат с человеком в приложении Telegram: «напиши @username привет».
final class TelegramBridge {

    static let shared = TelegramBridge()
    private static let keychain = KeychainStore(service: "Nora Desktop · Telegram")

    private var polling = false
    private var pollingGeneration = 0
    private var connectionGeneration = 0
    private var offset = 0
    private enum PowerAction {
        case sleep, shutdown, restart
        var title: String { self == .sleep ? "сон" : (self == .restart ? "перезагрузку" : "выключение") }
        var script: String { self == .sleep ? "sleep" : (self == .restart ? "restart" : "shut down") }
    }
    private struct SessionContext { let token: String; let chat: Int64; let generation: Int }
    private var callbacks = TelegramCallbackStore()
    private var input = TelegramInput()
    private var pendingDelete: (command: String, fingerprint: String, nonce: String, expires: Date)?
    private var relaySession: URLSession?
    private var relaySessionKey = ""
    private var gatewayGeneration = ""
    private var lastMiniState = Date.distantPast
    private var pendingPower: (action: PowerAction, code: String, expires: Date)?
    private var powerGeneration = 0
    private let pairingAttemptsKey = "nora_telegram_pair_attempts"
    private let pairingBlockedUntilKey = "nora_telegram_pair_blocked_until"
    private var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 70
        return URLSession(configuration: config)
    }()
    var onChange: (() -> Void)?

    // MARK: Настройки

    static var token: String? {
        get { Monitor.isDemo ? nil : (TelegramRelaySettings.enabled ? TelegramRelaySettings.secret : keychain.get("bot")) }
        set {
            if let value = newValue?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                if !TelegramRelaySettings.enabled { keychain.set(value, for: "bot") }
            } else {
                keychain.remove("bot")
                TelegramRelaySettings.enabled = false
            }
        }
    }

    /// Ваш чат с ботом; nil — ещё не привязан (ждём /start).
    static var chatID: Int64? {
        get { (UserDefaults.standard.object(forKey: "nora_telegram_chat") as? NSNumber)?.int64Value }
        set { UserDefaults.standard.set(newValue.map { NSNumber(value: $0) }, forKey: "nora_telegram_chat") }
    }

    static var botName: String? {
        get { UserDefaults.standard.string(forKey: "nora_telegram_bot") }
        set { UserDefaults.standard.set(newValue, forKey: "nora_telegram_bot") }
    }

    /// Присылать напоминания и уведомления Норы в Telegram.
    static var forwardNotifications: Bool {
        get { UserDefaults.standard.object(forKey: "nora_telegram_notify") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "nora_telegram_notify") }
    }

    /// Ключ бота выглядит как «123456789:AA…».
    static func looksLikeToken(_ text: String) -> Bool {
        text.range(of: "^\\d{5,12}:[A-Za-z0-9_-]{30,}$", options: .regularExpression) != nil
    }

    var status: String {
        if TelegramRelaySettings.enabled && !polling { return "Шлюз настроен; соединение ещё не установлено" }
        guard Self.token != nil else { return "Бот не подключён" }
        let bot = Self.botName.map { "@\($0)" } ?? "бот"
        return Self.chatID == nil ? "\(bot) подключён. Отправьте ему код привязки" : "\(bot) подключён к вашему чату"
    }

    // MARK: Подключение

    /// Проверить ключ (getMe), запомнить имя бота и начать слушать.
    func connect(token: String, completion: @escaping (String) -> Void) {
        connectionGeneration += 1
        let generation = connectionGeneration
        call("getMe", token: token) { [weak self] result in
            guard let self, self.connectionGeneration == generation else { return }
            guard let me = result?["result"] as? [String: Any], let name = me["username"] as? String else {
                completion(TelegramRelaySettings.enabled ? "Не удалось подключиться к шлюзу. Проверьте адрес, ключ приложения и отпечаток." : "Ключ не подошёл. Проверьте, что скопировали его из @BotFather целиком")
                return
            }
            Monitor.shared.cancelTelegramAgent()
            Monitor.shared.clearTelegramReminderDraft()
            TelegramComputer.stopKeepAwake()
            Self.token = token
            Self.botName = name
            Self.chatID = nil
            self.polling = false
            self.pollingGeneration += 1
            self.offset = 0
            self.pendingPower = nil
            QuickNora.cancelTelegramWindowRequest()
            self.callbacks.clear()
            self.input.cancel()
            self.pendingDelete = nil
            self.powerGeneration += 1
            self.start()
            completion("Бот @\(name) подключён. Отправьте ему код привязки из настроек")
            self.onChange?()
        }
    }

    private func stopConnection() {
        Monitor.shared.cancelTelegramAgent()
        Monitor.shared.clearTelegramReminderDraft()
        TelegramComputer.stopKeepAwake()
        connectionGeneration += 1
        polling = false
        pendingPower = nil
        QuickNora.cancelTelegramWindowRequest()
        callbacks.clear()
        input.cancel()
        pendingDelete = nil
        relaySession?.invalidateAndCancel()
        relaySession = nil
        relaySessionKey = ""
        gatewayGeneration = ""
        lastMiniState = .distantPast
        powerGeneration += 1
        pollingGeneration += 1
        offset = 0
    }

    func prepareGatewayConnection() {
        if !TelegramRelaySettings.enabled {
            UserDefaults.standard.set(Self.chatID.map { NSNumber(value: $0) }, forKey: "nora_native_telegram_chat")
            UserDefaults.standard.set(Self.botName, forKey: "nora_native_telegram_name")
        }
        stopConnection()
    }

    func restoreDirectConnection() {
        stopConnection()
        TelegramRelaySettings.enabled = false
        Self.chatID = (UserDefaults.standard.object(forKey: "nora_native_telegram_chat") as? NSNumber)?.int64Value
        Self.botName = UserDefaults.standard.string(forKey: "nora_native_telegram_name")
        start()
        onChange?()
    }

    func disconnect() {
        stopConnection()
        Self.token = nil
        Self.chatID = nil
        Self.botName = nil
        UserDefaults.standard.removeObject(forKey: "nora_native_telegram_chat")
        UserDefaults.standard.removeObject(forKey: "nora_native_telegram_name")
        Self.resetPairingCode()
        clearPairingAttempts()
        onChange?()
    }

    /// Слушать сообщения боту (длинный опрос getUpdates).
    func start() {
        guard !polling, Self.token != nil else { return }
        polling = true
        pollingGeneration += 1
        if let token = Self.token {
            call("setMyCommands", token: token, params: ["commands": [
                ["command": "menu", "description": "Меню Норы"],
                ["command": "help", "description": "Помощь"],
                ["command": "status", "description": "Состояние Mac"],
                ["command": "day", "description": "Итоги дня"],
                ["command": "yesterday", "description": "Итоги вчера"],
                ["command": "brief", "description": "Сводка на сегодня"],
                ["command": "music", "description": "Управление музыкой"],
                ["command": "tasks", "description": "Дела и таймеры"],
                ["command": "scenarios", "description": "Сценарии"],
                ["command": "battery", "description": "Батарея ноутбука"],
                ["command": "network", "description": "Сеть Mac"],
                ["command": "apps", "description": "Открытые приложения"],
                ["command": "keepawake", "description": "Временно отложить автосон"],
                ["command": "computer", "description": "Поручение для окна с подтверждением на Mac"],
                ["command": "wake", "description": "Бот пробуждения"]
            ]]) { _ in }
        }
        poll(generation: pollingGeneration)
    }

    private func poll(generation: Int) {
        guard polling, generation == pollingGeneration, let token = Self.token else { return }
        var parameters: [String: Any] = ["timeout": 50, "offset": offset, "allowed_updates": ["message", "callback_query"]]
        if TelegramRelaySettings.enabled {
            parameters["gateway_session"] = gatewayGeneration
            if Self.chatID == nil { parameters["state"] = [String: Any]() }
            else if Date().timeIntervalSince(lastMiniState) >= 5 {
                parameters["state"] = TelegramMiniState.make()
                lastMiniState = Date()
            }
        }
        call("getUpdates", token: token, params: parameters) { [weak self] result in
            guard let self, self.polling, self.pollingGeneration == generation, Self.token == token else { return }
            if TelegramRelaySettings.enabled, let generation = result?["gateway_session"] as? String,
               generation != self.gatewayGeneration {
                self.gatewayGeneration = generation
                self.offset = 0
            }
            for update in result?["result"] as? [[String: Any]] ?? [] {
                if let id = update["update_id"] as? Int { self.offset = max(self.offset, id + 1) }
                if let message = update["message"] as? [String: Any] { self.handle(message) }
                if let callback = update["callback_query"] as? [String: Any] { self.handleCallback(callback, token: token) }
            }
            // Сеть пропала — повторим через 5 секунд.
            let failed = result?["ok"] as? Bool != true
            DispatchQueue.main.asyncAfter(deadline: .now() + (failed ? 5 : (TelegramRelaySettings.enabled ? 1.5 : 0.2))) { self.poll(generation: generation) }
        }
    }

    // MARK: Входящие

    private func context() -> SessionContext? {
        guard polling, let token = Self.token, let chat = Self.chatID else { return nil }
        return SessionContext(token: token, chat: chat, generation: pollingGeneration)
    }

    private func valid(_ context: SessionContext) -> Bool {
        polling && pollingGeneration == context.generation && Self.token == context.token && Self.chatID == context.chat
    }

    private func gatewaySession() -> URLSession {
        let key = (TelegramRelaySettings.baseURL?.absoluteString ?? "") + (TelegramRelaySettings.certificatePin ?? "")
        if let relaySession, relaySessionKey == key { return relaySession }
        relaySession?.invalidateAndCancel()
        let next = TelegramRelaySettings.makeSession()
        relaySession = next
        relaySessionKey = key
        return next
    }

    private func sendMenu(_ category: String, page: Int = 0, context: SessionContext) {
        input.cancel()
        pendingDelete = nil
        sendMenuContent(TelegramControl.menu(category: category, page: page), context: context)
    }

    private func sendMenuContent(_ menu: (text: String, rows: [[TelegramControl.Button]]), context: SessionContext) {
        guard valid(context) else { return }
        var rows = menu.rows.map { row in row.map { item -> [String: String] in
            if item.command == "/wake_link", let link = TelegramWakeSettings.link {
                return ["text": item.title, "url": link.absoluteString]
            }
            if TelegramRelaySettings.enabled && item.command == "/wake" {
                return ["text": "☀ Разбудить Mac", "callback_data": "nora:gateway:wake"]
            }
            return ["text": item.title, "callback_data": callbacks.issue(item.command, owner: context.chat)]
        } }
        if TelegramRelaySettings.enabled && !rows.joined().contains(where: { $0["callback_data"] == "nora:gateway:wake" }) {
            rows.append([["text": "☀ Разбудить Mac", "callback_data": "nora:gateway:wake"]])
        }
        call("sendMessage", token: context.token, params: ["chat_id": context.chat, "text": String(menu.text.prefix(3900)),
                                                           "reply_markup": ["inline_keyboard": rows]]) { _ in }
    }

    private func sendControlReply(_ reply: String, command: String, context: SessionContext) {
        guard valid(context) else { return }
        let name = command.split(whereSeparator: { $0.isWhitespace }).first.map { $0.lowercased() } ?? ""
        let category: String?
        if name.contains("note") { category = "notes" }
        else if name == "/buy" || name.hasPrefix("/shop_") { category = "shopping" }
        else if name.contains("remind") { category = "reminders" }
        else if name.contains("alarm") { category = "alarms" }
        else if name.contains("event") { category = "calendar" }
        else if name.contains("timer") { category = "timers" }
        else if name == "/todo" || name == "/done" { category = "todos" }
        else if ["/playlist", "/track", "/seek"].contains(name) { category = "music" }
        else { category = nil }
        var rows: [[TelegramControl.Button]] = []
        if let category { rows.append([("Обновить список", "/menu_" + category)]) }
        rows.append([("Главное меню", "/menu")])
        sendMenuContent((reply, rows), context: context)
    }

    private func handleCallback(_ query: [String: Any], token: String) {
        guard let callbackID = query["id"] as? String else { return }
        call("answerCallbackQuery", token: token, params: ["callback_query_id": callbackID]) { _ in }
        guard let context = context(), context.token == token,
              let message = query["message"] as? [String: Any],
              let chat = message["chat"] as? [String: Any],
              let chatID = (chat["id"] as? NSNumber)?.int64Value,
              let from = query["from"] as? [String: Any],
              TelegramSafety.privateSender(chatID: chatID, chatType: chat["type"] as? String,
                                           senderID: (from["id"] as? NSNumber)?.int64Value),
              chatID == context.chat else { return }
        guard let id = query["data"] as? String, let command = callbacks.consume(id, owner: chatID) else {
            send("Эта кнопка уже использована или устарела. Откройте /menu.")
            return
        }
        handle(["chat": chat, "from": from, "text": command, "date": Date().timeIntervalSince1970])
    }

    private func handle(_ message: [String: Any]) {
        guard let chat = (message["chat"] as? [String: Any])?["id"] as? NSNumber else { return }
        let id = chat.int64Value
        let text = (message["text"] as? String ?? message["caption"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        // Привязка — только по коду, который показан в Норе («Настройки → Telegram»), и только из личного чата.
        // Раньше чат привязывал первый, кто написал боту /start: чужой человек мог успеть первым и управлять Mac.
        let isPrivate = TelegramSafety.privateSender(
            chatID: id, chatType: (message["chat"] as? [String: Any])?["type"] as? String,
            senderID: ((message["from"] as? [String: Any])?["id"] as? NSNumber)?.int64Value)
        if Self.chatID == nil {
            guard isPrivate, text.hasPrefix("/start") || (!text.isEmpty && text.allSatisfy(\.isNumber)) else { return }
            guard TelegramSafety.fresh(timestamp: (message["date"] as? NSNumber)?.doubleValue) else { return }
            let defaults = UserDefaults.standard
            if let until = defaults.object(forKey: pairingBlockedUntilKey) as? Date {
                guard until <= Date() else { return }
                clearPairingAttempts()
            }
            let code = text.replacingOccurrences(of: "/start", with: "").trimmingCharacters(in: .whitespaces)
            guard !code.isEmpty, code == Self.pairingCode else {
                let attempts = defaults.integer(forKey: pairingAttemptsKey) + 1
                defaults.set(attempts, forKey: pairingAttemptsKey)
                if attempts >= 5 {
                    defaults.set(Date().addingTimeInterval(15 * 60), forKey: pairingBlockedUntilKey)
                    Self.resetPairingCode()
                    onChange?()
                }
                if let token = Self.token {
                    let message = attempts >= 5 ? "Слишком много попыток. Попробуйте через 15 минут с новым кодом из настроек Nora." : "Чтобы привязать чат, отправьте /start и код из настроек Nora."
                    call("sendMessage", token: token, params: ["chat_id": id, "text": message]) { _ in }
                }
                return
            }
            clearPairingAttempts()
            Self.resetPairingCode()
            Self.chatID = id
            send("Привет! Это Нора ♥ Пишите сюда просьбы, я выполню их на Mac и отвечу. Можно присылать фото, видео, голосовые и файлы.")
            if let current = context() { sendMenu("root", context: current) }
            onChange?()
            Monitor.shared.toast("Telegram: чат привязан")
            return
        }
        guard isPrivate, id == Self.chatID else { return }
        guard let current = context() else { return }
        let words = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let commandName = words.first?.lowercased() ?? ""
        if ["/menu", "/help", "/start"].contains(commandName) {
            sendMenu("root", context: current)
            return
        }
        if commandName.hasPrefix("/menu_") {
            let category = String(commandName.dropFirst("/menu_".count))
            let page = words.count == 2 ? Int(words[1]) : (words.count == 1 ? 0 : nil)
            if let page, ["music", "mac", "tasks", "scenarios", "todos", "timers", "notes", "shopping", "reminders", "alarms", "calendar", "playlists"].contains(category) {
                sendMenu(category, page: page, context: current)
            } else { send("Раздел или страница не найдены. Отправьте /menu.") }
            return
        }
        if ["/music", "/tasks", "/scenarios", "/todos", "/timers", "/notes", "/shopping", "/reminders", "/alarms", "/calendar", "/playlists"].contains(commandName) {
            let page = words.count == 2 ? Int(words[1]) : (words.count == 1 ? 0 : nil)
            if let page { sendMenu(String(commandName.dropFirst()), page: page, context: current) }
            else { send("Укажите номер страницы, например /notes 1, или откройте /menu.") }
            return
        }
        if commandName == "/tracks" {
            let page = words.count == 3 ? Int(words[2]) : (words.count == 2 ? 0 : nil)
            guard let page, let menu = TelegramMusic.tracks(playlistID: words[1], page: page) else {
                send("Выберите плейлист: /playlists")
                return
            }
            input.cancel()
            pendingDelete = nil
            sendMenuContent(menu, context: current)
            return
        }
        guard TelegramSafety.fresh(timestamp: (message["date"] as? NSNumber)?.doubleValue) else {
            send("Сообщение устарело. Отправьте просьбу заново.")
            return
        }
        if commandName == "/computer" {
            let argument = String(text.dropFirst(commandName.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if argument.lowercased() == "cancel" {
                QuickNora.cancelTelegramWindowRequest()
                send("Ожидающее поручение для окна отменено.")
                return
            }
            guard let request = TelegramWindowRequest(argument) else {
                send("Отправьте /computer и поручение для окна Mac длиной до 600 символов. Отмена: /computer cancel.")
                return
            }
            guard QuickNora.queueTelegramWindowRequest(request, isPaired: { [weak self] in
                self?.valid(current) == true
            }) else {
                send("Одно поручение уже ждёт подтверждения. Отмените его через /computer cancel или откройте быстрый вызов Норы на Mac.")
                return
            }
            let entry = QuickNora.shortcut?.title ?? "«Спросить Нору» в меню macOS"
            send("Поручение ждёт три минуты. На Mac откройте нужное окно, вызовите Нору через \(entry) и нажмите «Поручение из Telegram».")
            return
        }
        if commandName.hasPrefix("/input_") {
            guard words.count == 1, let kind = TelegramInput.Kind(rawValue: String(commandName.dropFirst("/input_".count))) else {
                send("Неизвестная форма ввода. Откройте /menu.")
                return
            }
            pendingDelete = nil
            pendingPower = nil
            powerGeneration += 1
            send(input.begin(kind, owner: current.chat, generation: current.generation))
            return
        }
        if commandName.hasPrefix("/delete_") {
            input.cancel()
            guard let preview = TelegramPersonal.deletionPreview(command: text) else {
                send("Запись не найдена или изменилась. Обновите список через /menu.")
                return
            }
            let nonce = UUID().uuidString
            pendingDelete = (text, preview.fingerprint, nonce, Date().addingTimeInterval(60))
            let confirm = callbacks.issue("/confirm_delete " + nonce, owner: current.chat, ttl: 60)
            let cancel = callbacks.issue("/cancel", owner: current.chat, ttl: 60)
            call("sendMessage", token: current.token, params: ["chat_id": current.chat,
                "text": "Удалить эту запись?\n" + preview.text + "\n\nПодтверждение доступно 60 секунд.",
                "reply_markup": ["inline_keyboard": [[["text": "Удалить", "callback_data": confirm], ["text": "Отмена", "callback_data": cancel]]]]]) { _ in }
            return
        }
        if commandName == "/confirm_delete" {
            guard words.count == 2, let pending = pendingDelete, pending.nonce == words[1], pending.expires > Date() else {
                send("Подтверждение устарело. Обновите список и выберите удаление заново.")
                return
            }
            pendingDelete = nil
            guard let preview = TelegramPersonal.deletionPreview(command: pending.command), preview.fingerprint == pending.fingerprint else {
                send("Запись изменилась. Удаление отменено; обновите список.")
                return
            }
            sendControlReply(TelegramPersonal.response(command: pending.command) ?? "Удаление недоступно.", command: pending.command, context: current)
            return
        }
        if !text.hasPrefix("/"), input.active {
            let hasFile = ["photo", "document", "video", "voice", "audio", "video_note"].contains { message[$0] != nil }
            if hasFile { send("Для этой формы нужен текст. Отправьте текст или /cancel."); return }
            switch input.submit(text, owner: current.chat, generation: current.generation) {
            case .command(let command):
                sendControlReply(TelegramControl.response(command: command) ?? "Не удалось сохранить запись.", command: command, context: current)
            case .invalid(let prompt): send(prompt + "\nОтмена: /cancel")
            case .expired: send("Время ввода истекло. Откройте /menu и начните заново.")
            case nil: break
            }
            return
        }
        if text.hasPrefix("/") { input.cancel() }
        if text == "/sleep" || text == "/shutdown" || text == "/restart" {
            guard TelegramSafety.fresh(timestamp: (message["date"] as? NSNumber)?.doubleValue) else { return }
            guard Monitor.shared.allowDangerous else {
                send("Сначала включите «Разрешить опасные действия» в Nora: Настройки → Устройство → Питание.")
                return
            }
            let action: PowerAction = text == "/sleep" ? .sleep : (text == "/restart" ? .restart : .shutdown)
            let code = String(format: "%06d", Int.random(in: 0...999_999))
            callbacks.clear()
            powerGeneration += 1
            pendingPower = (action, code, Date().addingTimeInterval(60))
            let confirm = callbacks.issue("/confirm \(code)", owner: id, ttl: 60)
            let cancel = callbacks.issue("/cancel", owner: id, ttl: 60)
            call("sendMessage", token: current.token, params: ["chat_id": id,
                "text": "Подтвердите \(action.title) Mac в течение 60 секунд: /confirm \(code)\nОтмена: /cancel.",
                "reply_markup": ["inline_keyboard": [[ ["text": "Подтвердить", "callback_data": confirm], ["text": "Отмена", "callback_data": cancel] ]]]]) { _ in }
            return
        }
        if text == "/cancel" {
            guard TelegramSafety.fresh(timestamp: (message["date"] as? NSNumber)?.doubleValue) else { return }
            pendingPower = nil
            callbacks.clear()
            powerGeneration += 1
            input.cancel()
            pendingDelete = nil
            send("Ввод и ожидающие действия отменены.")
            return
        }
        if text.hasPrefix("/confirm") {
            guard TelegramSafety.fresh(timestamp: (message["date"] as? NSNumber)?.doubleValue) else { return }
            let parts = text.split(whereSeparator: { $0.isWhitespace })
            guard parts.count == 2, parts[0] == "/confirm", let pending = pendingPower, String(parts[1]) == pending.code else {
                send("Нет ожидающего действия с таким кодом. Отправьте /sleep или /shutdown заново.")
                return
            }
            pendingPower = nil
            callbacks.clear()
            guard TelegramSafety.confirms(text, code: pending.code, expires: pending.expires,
                                          now: Date(), allowed: Monitor.shared.allowDangerous) else {
                send("Время подтверждения истекло или опасные действия отключены. Запросите действие заново.")
                return
            }
            let confirmedToken = Self.token
            let generation = powerGeneration
            send("Подтверждено: \(pending.action.title) Mac. Если macOS запросит разрешение, подтвердите его на Mac.") { ok in
                guard ok, self.valid(current), Self.chatID == id, Self.token == confirmedToken,
                      self.powerGeneration == generation, Monitor.shared.allowDangerous, pending.expires > Date() else { return }
                TelegramComputer.stopKeepAwake()
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", "tell application \"System Events\" to \(pending.action.script)"]
                process.terminationHandler = { process in
                    if process.terminationStatus != 0 {
                        DispatchQueue.main.async { if self.valid(current) { self.send("macOS не выполнила действие. Проверьте разрешение автоматизации для Nora.") } }
                    }
                }
                do { try process.run() }
                catch { self.send("Не удалось запустить системное действие на Mac.") }
            }
            return
        }
        if text == "/brief" { send(DailyBrief.make()); return }
        if text == "/day" || text == "/yesterday" {
            let day = text == "/yesterday" ? (Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()) : Date()
            let story = DayStory.story(for: day)
            send(story.isEmpty ? "\(story.title)\n\nЗа этот день Nora ничего не записала." : story.plain)
            return
        }
        if text.hasPrefix("/") {
            guard TelegramSafety.fresh(timestamp: (message["date"] as? NSNumber)?.doubleValue) else { return }
            if let reply = TelegramControl.response(command: text) {
                sendControlReply(reply, command: text, context: current)
            } else {
                send("Неизвестная команда. Откройте /menu.")
            }
            return
        }
        // Аватар на рабочем столе замечает новое сообщение.
        DispatchQueue.main.async { PetReaction.post(.message) }

        // Вложения: самое большое фото, документ, видео, голосовое, аудио.
        var files: [(id: String, name: String)] = []
        if let photos = message["photo"] as? [[String: Any]], let best = photos.last, let fileID = best["file_id"] as? String {
            files.append((fileID, "photo-\(Int(Date().timeIntervalSince1970)).jpg"))
        }
        for (key, fallback) in [("document", "file"), ("video", "video.mp4"), ("voice", "voice.ogg"), ("audio", "audio.mp3"),
                                ("video_note", "video-note.mp4")] {
            if let item = message[key] as? [String: Any], let fileID = item["file_id"] as? String {
                files.append((fileID, item["file_name"] as? String ?? fallback))
            }
        }
        if files.isEmpty {
            guard !text.isEmpty else { return }
            ask(text, attachments: [], context: current)
            return
        }
        // Голосовое без подписи — распознаём и выполняем как обычную просьбу.
        if text.isEmpty, files.count == 1, message["voice"] != nil {
            typing()
            download(files, context: current) { [weak self] urls in
                guard let self, self.valid(current) else { return }
                guard let url = urls.first else { self.send("Не получилось скачать голосовое."); return }
                VoiceMessage.transcribe(url) { heard in
                    DispatchQueue.main.async {
                        guard self.valid(current) else { return }
                        guard let heard else {
                            self.send("Не разобрала голосовое. Разрешите Норе распознавание речи: Системные настройки → "
                                      + "Конфиденциальность → Распознавание речи. Или напишите текстом.")
                            return
                        }
                        self.send("🎙 «\(heard)»")
                        self.ask(heard, attachments: [], context: current)
                    }
                }
            }
            return
        }
        download(files, context: current) { [weak self] urls in
            guard let self, self.valid(current) else { return }
            guard !urls.isEmpty else { self.send("Не получилось скачать вложение."); return }
            self.ask(text.isEmpty ? "Посмотри, что я прислал" : text, attachments: urls.map(ChatAttachment.init), context: current)
        }
    }

    private func clearPairingAttempts() {
        UserDefaults.standard.removeObject(forKey: pairingAttemptsKey)
        UserDefaults.standard.removeObject(forKey: pairingBlockedUntilKey)
    }

    /// Просьба Норе; когда ответ готов — отправить его в чат.
    private func ask(_ text: String, attachments: [ChatAttachment], context: SessionContext) {
        guard valid(context) else { return }
        let monitor = Monitor.shared
        guard !monitor.agentRunning else { send("Подождите, я ещё выполняю предыдущую просьбу."); return }
        if let scenario = ScenarioStore.match(text) {
            send(TelegramControl.response(command: "/scenario \(scenario.id)") ?? "Сценарий недоступен.")
            return
        }
        let previous = Set(monitor.voiceHistory.map(\.id))
        typing()
        // Просьба пришла не с этого Mac: опасные действия ИИ из неё не выполняются (см. RemoteContext).
        RemoteContext.fromTelegram = true
        defer { RemoteContext.fromTelegram = false }
        if attachments.isEmpty && !monitor.shouldUseAgent(text) {
            monitor.answerFromTelegram(text) { [weak self] reply in
                guard let self, self.valid(context) else { return }
                self.send(reply)
            }
            return
        } else {
            guard AIProviders.ready else { send("Чтобы смотреть файлы, подключите ИИ в Норе (кнопка модели в «Ассистенте»)."); return }
            monitor.startAgent(text, attachments: attachments)
        }
        guard let exchange = monitor.voiceHistory.first(where: { !previous.contains($0.id) }) else {
            send("Не получилось обработать просьбу.")
            return
        }
        waitForReply(id: exchange.id, context: context, started: Date())
    }

    private func waitForReply(id: UUID, context: SessionContext, started: Date) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, self.valid(context) else { return }
            let history = Monitor.shared.voiceHistory
            guard let exchange = history.first(where: { $0.id == id }) else {
                self.send("Разговор изменился. Отправьте просьбу ещё раз.")
                return
            }
            if !exchange.pending { self.send(exchange.reply); return }
            let waited = Date().timeIntervalSince(started)
            guard waited < 240 else { self.send("Долго думаю. Посмотрите ответ в Норе."); return }
            if Int(waited) % 4 == 0 { self.typing() }
            self.waitForReply(id: id, context: context, started: started)
        }
    }

    /// Скачать присланные файлы в «Загрузки/Нора из Telegram».
    private func download(_ files: [(id: String, name: String)], context: SessionContext, completion: @escaping ([URL]) -> Void) {
        guard valid(context) else { completion([]); return }
        let token = context.token
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads/Нора из Telegram")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var saved: [URL] = []
        let group = DispatchGroup()
        for file in files {
            group.enter()
            call("getFile", token: token, params: ["file_id": file.id]) { [weak self] result in
                guard let self, self.valid(context), let path = (result?["result"] as? [String: Any])?["file_path"] as? String else { group.leave(); return }
                let request: URLRequest
                let transport: URLSession
                if TelegramRelaySettings.enabled {
                    guard let made = TelegramRelaySettings.fileRequest(path: path, secret: token) else { group.leave(); return }
                    request = made
                    transport = self.gatewaySession()
                } else {
                    guard let url = URL(string: "https://api.telegram.org/file/bot\(token)/\(path)") else { group.leave(); return }
                    request = URLRequest(url: url)
                    transport = self.session
                }
                transport.downloadTask(with: request) { temp, response, error in
                    guard error == nil, let status = (response as? HTTPURLResponse)?.statusCode,
                          (200..<300).contains(status), let temp else { group.leave(); return }
                    let staging = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    guard (try? FileManager.default.moveItem(at: temp, to: staging)) != nil else { group.leave(); return }
                    DispatchQueue.main.async {
                    defer { try? FileManager.default.removeItem(at: staging); group.leave() }
                    guard self.valid(context) else { return }
                    // Имя файла пришло извне: только последняя часть, без «..», «/» и скрытых точек —
                    // иначе файл с именем «../../Library/…» лёг бы за пределы папки.
                    let name = TelegramBridge.safeFileName(file.name)
                    var target = folder.appendingPathComponent(name)
                    if FileManager.default.fileExists(atPath: target.path) {
                        target = folder.appendingPathComponent("\(Int(Date().timeIntervalSince1970))-\(name)")
                    }
                    guard target.standardizedFileURL.path.hasPrefix(folder.standardizedFileURL.path + "/") else { return }
                    if (try? FileManager.default.moveItem(at: staging, to: target)) != nil {
                        saved.append(target)
                    }
                    }
                }.resume()
            }
        }
        group.notify(queue: .main) { completion(saved) }
    }

    // MARK: Исходящие

    /// Сообщение в ваш чат.
    func send(_ text: String, completion: ((Bool) -> Void)? = nil) {
        guard let token = Self.token, let chat = Self.chatID else { completion?(false); return }
        call("sendMessage", token: token, params: ["chat_id": chat, "text": String(text.prefix(4000))]) { result in
            completion?(result?["ok"] as? Bool == true)
        }
    }

    /// Файл в ваш чат (документом).
    func sendFile(_ url: URL, caption: String = "") {
        if TelegramRelaySettings.enabled {
            guard let token = Self.token, let chat = Self.chatID,
                  let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let size = attributes[.size] as? NSNumber, size.intValue <= 8 * 1024 * 1024,
                  let data = try? Data(contentsOf: url) else { send("Через шлюз можно отправить файл размером до 8 МБ."); return }
            call("sendDocument", token: token, params: ["chat_id": chat, "filename": url.lastPathComponent, "data": data.base64EncodedString(), "caption": String(caption.prefix(1000))]) { [weak self] result in
                if result?["ok"] as? Bool != true { self?.send("Не удалось отправить файл через шлюз. Повторите попытку.") }
            }
            return
        }

        guard let token = Self.token, let chat = Self.chatID, let data = try? Data(contentsOf: url),
              let endpoint = URL(string: "https://api.telegram.org/bot\(token)/sendDocument") else { return }
        let boundary = "nora-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".data(using: .utf8)!)
        }
        field("chat_id", String(chat))
        if !caption.isEmpty { field("caption", caption) }
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"document\"; filename=\"\(url.lastPathComponent)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        session.dataTask(with: request).resume()
    }

    /// Уведомление Норы — в Telegram, если включено.
    func forward(title: String, body: String) {
        guard Self.forwardNotifications, Self.chatID != nil else { return }
        send("🔔 \(title)\n\(body)")
    }

    private func typing() {
        guard let token = Self.token, let chat = Self.chatID else { return }
        call("sendChatAction", token: token, params: ["chat_id": chat, "action": "typing"]) { _ in }
    }

    // MARK: Приложение Telegram

    /// Открыть чат с человеком в Telegram и подставить текст: «напиши @username привет».
    static func openChat(username: String, text: String = "") {
        let name = username.trimmingCharacters(in: CharacterSet(charactersIn: "@ "))
        var link = "tg://resolve?domain=\(name)"
        if !text.isEmpty, let encoded = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            link += "&text=\(encoded)"
        }
        let web = URL(string: "https://t.me/\(name)")!
        if let url = URL(string: link), NSWorkspace.shared.urlForApplication(toOpen: url) != nil {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.open(web)
        }
    }

    /// «напиши @user привет», «открой в телеграме @user», «отправь в телеграм купить хлеб» → что сделать.
    /// nil — фраза не про Telegram. Чистая функция — для самотеста.
    static func command(_ raw: String) -> (username: String?, text: String)? {
        let low = raw.lowercased()
        let mentionsTelegram = low.contains("телеграм") || low.contains("telegram") || low.contains("тг ")
        if let range = raw.range(of: "@[A-Za-z][A-Za-z0-9_]{1,31}", options: .regularExpression),
           low.hasPrefix("напиши") || low.hasPrefix("отправь") || mentionsTelegram {
            let username = String(raw[range].dropFirst())
            var text = String(raw[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            for prefix in ["в телеграм", "в телеграме", "в telegram", ":", ","] where text.lowercased().hasPrefix(prefix) {
                text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            }
            return (username, text)
        }
        // «отправь в телеграм …» — себе, в чат с ботом.
        for prefix in ["отправь в телеграм ", "отправь в telegram ", "пришли в телеграм ", "напиши в телеграм "]
            where low.hasPrefix(prefix) {
            return (nil, String(raw.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces))
        }
        return nil
    }

    // MARK: Запрос к Bot API

    private func call(_ method: String, token: String, params: [String: Any] = [:],
                      completion: @escaping ([String: Any]?) -> Void) {
        let request: URLRequest
        let transport: URLSession
        if TelegramRelaySettings.enabled {
            guard let made = TelegramRelaySettings.request(method: method, params: params, secret: token) else { completion(nil); return }
            request = made
            transport = gatewaySession()
        } else {
            guard let url = URL(string: "https://api.telegram.org/bot\(token)/\(method)") else { completion(nil); return }
            var made = URLRequest(url: url)
            made.httpMethod = "POST"
            made.setValue("application/json", forHTTPHeaderField: "Content-Type")
            made.httpBody = try? JSONSerialization.data(withJSONObject: params)
            request = made
            transport = session
        }
        transport.dataTask(with: request) { data, _, _ in
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            DispatchQueue.main.async { completion(json) }
        }.resume()
    }
}


extension TelegramBridge {
    /// Код привязки чата: шесть цифр, видны только в Норе. После привязки код меняется.
    static var pairingCode: String {
        if let code = UserDefaults.standard.string(forKey: "nora_telegram_pair_code"), code.count == 6 { return code }
        return resetPairingCode()
    }

    @discardableResult
    static func resetPairingCode() -> String {
        let code = String(format: "%06d", Int.random(in: 0...999_999))
        UserDefaults.standard.set(code, forKey: "nora_telegram_pair_code")
        return code
    }

    /// Безопасное имя присланного файла: последняя часть пути, без управляющих знаков и ведущих точек, до 120 знаков.
    static func safeFileName(_ raw: String) -> String {
        let last = (raw as NSString).lastPathComponent
        var clean = String(last.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && $0 != "/" && $0 != ":" })
        while clean.hasPrefix(".") { clean.removeFirst() }
        if clean.isEmpty || clean == ".." { clean = "file" }
        return String(clean.prefix(120))
    }
}

/// Откуда пришла просьба. Из Telegram — значит, человека может не быть у Mac, и подтвердить
/// опасное действие некому: такие действия ИИ и навыков не выполняются.
enum RemoteContext {
    static var fromTelegram = false
}

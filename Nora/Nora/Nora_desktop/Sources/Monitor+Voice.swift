import AppKit
import AVFoundation
import Speech
import UniformTypeIdentifiers
import CoreServices

extension Monitor {
    // MARK: - Голос: Нора слушает и отвечает

    // MARK: - Ответ на реплику Норы

    /// Реплика, на которую ещё можно ответить (сказана не дольше 10 минут назад).
    var freshRemark: String? {
        guard let remark, Date().timeIntervalSince(remark.date) < 600 else { return nil }
        return remark.text
    }

    /// Нора сказала что-то сама — запоминаем, чтобы ответ «да» или «нет» был понятен.
    func noteRemark(_ text: String) {
        remark = (text, Date())
    }

    /// Ответ человека на реплику Норы: кнопкой («Да», «Нет», «Спасибо») или своими словами.
    func replyToRemark(_ reply: String) {
        let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if freshRemark != nil {
            let now = Date()
            let key = "nora_pet_last_reply_reward"
            if now.timeIntervalSince(defaults.object(forKey: key) as? Date ?? .distantPast) >= 300 {
                defaults.set(now, forKey: key)
                petAffection = min(100, petAffection + 2)
                petLastTouched = now
                PetWindowController.syncAffectionVisibility()
            }
        }
        logCommand("Ответ на реплику: " + text)
        if handleTypedLocalCommand(text) {
            remark = nil
            speak(spokenAnswer)
            return
        }
        // С ИИ — он видит реплику в разговоре и понимает «да» как согласие на её предложение.
        if AIProviders.ready {
            startAgent(text)
            return
        }
        // Без ИИ: простые ответы — по-человечески, остальное — как обычная просьба.
        let low = text.lowercased()
        let quick: String?
        if ["да", "ага", "давай", "конечно", "хорошо"].contains(where: { low.hasPrefix($0) }) {
            quick = ["Отлично!", "Договорились!", "Хорошо!"].randomElement()
        } else if ["нет", "не надо", "не сейчас", "потом", "позже"].contains(where: { low.hasPrefix($0) }) {
            quick = ["Поняла, не буду.", "Хорошо, в другой раз.", "Ладно, не мешаю."].randomElement()
        } else if low.hasPrefix("спасибо") {
            quick = ["Пожалуйста!", "Всегда рада!"].randomElement()
        } else {
            quick = nil
        }
        remark = nil
        guard let quick else {
            handleTranscript(text)
            return
        }
        voiceHistory.append(VoiceExchange(said: text, reply: quick, date: Date()))
        spokenAnswer = quick
        speak(quick)
        notifyObservers()
    }

    /// Заканчивать слушание самой, когда человек замолчал. Кнопка «стоп» работает всегда.
    var voiceAutoStop: Bool {
        get { defaults.object(forKey: "nora_voice_autostop") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "nora_voice_autostop") }
    }

    /// Следит за паузой в речи, пока Нора слушает.
    private func startAutoStop() {
        // Пока человек говорит, модель голоса успеет загрузиться к ответу.
        if !isComposerDictating, voiceRoute == .silero { SileroSpeaker.shared.warmUp() }
        lastSpeechActivity = ProcessInfo.processInfo.systemUptime
        autoStopTimer?.invalidate()
        autoStopTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] timer in
            guard let self, self.isListening else {
                timer.invalidate()
                return
            }
            let micQuiet = ProcessInfo.processInfo.systemUptime - self.lastSpeechActivity >= Monitor.autoStopPause
            guard self.voiceAutoStop || self.wakeMode,
                  !self.heardText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  micQuiet else { return }
            timer.invalidate()
            self.autoStopTimer = nil
            self.finishListening()
            for observer in self.observers { observer(self) }
        }
    }
    /// Говорить ответы вслух. Громкость берётся из «громкости ответа».
    var voiceAnswers: Bool {
        get { defaults.object(forKey: "nora_voice_answers") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "nora_voice_answers") }
    }

    /// Свой выбранный голос для ответов. Пусто — берём лучший из установленных.
    var answerVoiceID: String {
        get { defaults.string(forKey: "nora_voice_id") ?? "" }
        set { defaults.set(newValue, forKey: "nora_voice_id") }
    }

    static func forgetVoices() { voicesCache = nil }

    static var russianVoices: [AVSpeechSynthesisVoice] {
        if let cache = voicesCache, Date().timeIntervalSince(cache.at) < 600 { return cache.list }
        let list = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("ru") }
            .sorted { left, right in
                let leftRank = qualityRank(left)
                let rightRank = qualityRank(right)
                if leftRank != rightRank { return leftRank > rightRank }
                return left.name < right.name
            }
        voicesCache = (Date(), list)
        return list
    }

    /// Русские голоса без повторов по имени: у одного имени бывает несколько записей
    /// (обычная, улучшенная, премиальная) — человеку показываем имя один раз.
    static var russianVoiceChoices: [AVSpeechSynthesisVoice] {
        var seen = Set<String>()
        return russianVoices.filter { seen.insert($0.name.lowercased()).inserted }
    }

    /// Премиальная запись лучше улучшенной, улучшенная — лучше обычной.
    /// Одного значения качества мало: на разных системах оно одно и то же,
    /// а различие видно по имени записи.
    private static func qualityRank(_ voice: AVSpeechSynthesisVoice) -> Int {
        var rank = voice.quality.rawValue
        let identifier = voice.identifier.lowercased()
        if identifier.contains("premium") { rank += 10 }
        if identifier.contains("enhanced") { rank += 5 }
        return rank
    }

    /// Голос, которым Нора отвечает.
    ///
    /// Важное про качество: у одного и того же имени бывает несколько записей —
    /// обычная, улучшенная и премиальная. Премиальная звучит заметно живее,
    /// поэтому при явном указании голоса берём именно её.
    var answerVoice: AVSpeechSynthesisVoice? {
        let chosen = answerVoiceID
        if !chosen.isEmpty {
            // Своё имя голоса ищем и среди точных записей, и среди записей с суффиксом качества.
            if let exact = AVSpeechSynthesisVoice(identifier: chosen) { return exact }
            let sameName = Monitor.russianVoices.first { voice in
                voice.name.caseInsensitiveCompare(chosen) == .orderedSame
                    || voice.identifier.contains(chosen)
            }
            if let sameName { return sameName }
        }
        if let best = Monitor.russianVoices.first { return best }
        return AVSpeechSynthesisVoice(language: "ru-RU")
    }

    // MARK: - Облачный голос (Yandex SpeechKit)

    /// Ключи лежат в ~/.nora/speechkit.json — вне проекта, рядом с ключом подписи.
    /// Так секрет не попадает ни в настройки приложения, ни в исходники, ни в переписку.
    static var speechkitPath: String {
        FileManager.default.homeDirectoryForCurrentUser.path + "/.nora/speechkit.json"
    }

    private func speechkitValues() -> [String: String] {
        if let speechkitCache { return speechkitCache }
        var values: [String: String] = [:]
        if let data = FileManager.default.contents(atPath: Monitor.speechkitPath),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
            values = json
        }
        speechkitCache = values
        return values
    }

    var speechkitKey: String { speechkitValues()["api_key"] ?? "" }
    var speechkitFolder: String { speechkitValues()["folder_id"] ?? "" }

    /// Отвечать облачным голосом.
    var cloudVoice: Bool {
        get { defaults.object(forKey: "nora_cloud_voice") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "nora_cloud_voice") }
    }

    /// Имя голоса SpeechKit.
    var cloudVoiceName: String {
        get { defaults.string(forKey: "nora_cloud_voice_name") ?? "dasha" }
        set { defaults.set(newValue, forKey: "nora_cloud_voice_name") }
    }

    /// Темп речи: 1.0 — как обычно. Чуть быстрее звучит моложе, чуть медленнее — спокойнее.
    var cloudVoiceSpeed: Double {
        get { defaults.object(forKey: "nora_cloud_voice_speed") as? Double ?? 1.0 }
        set { defaults.set(newValue, forKey: "nora_cloud_voice_speed") }
    }

    /// Готов ли облачный голос: нужны и ключ, и каталог.
    var cloudVoiceReady: Bool { !speechkitKey.isEmpty && !speechkitFolder.isEmpty }

    /// Сохраняет ключи SpeechKit в файл с правами только для владельца.
    func saveSpeechkitCredentials(apiKey: String, folder: String) -> String {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let folderID = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = Monitor.speechkitPath
        try? FileManager.default.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent,
            withIntermediateDirectories: true)
        let json: [String: String] = ["api_key": key, "folder_id": folderID]
        guard let data = try? JSONSerialization.data(withJSONObject: json,
                                                     options: [.prettyPrinted, .sortedKeys]) else {
            return "Не удалось сохранить ключи"
        }
        do {
            try data.write(to: URL(fileURLWithPath: path), options: [.atomic])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600],
                                                   ofItemAtPath: path)
        } catch {
            return "Не удалось сохранить: \(error.localizedDescription)"
        }
        speechkitCache = json
        return cloudVoiceReady ? "Ключи SpeechKit сохранены" : "Сохранено, но ключ или каталог пуст"
    }

    /// Просит SpeechKit озвучить текст. Возвращает звук и пояснение, если не вышло.
    /// Вызывать не из главного потока: ждём ответ сети.
    func synthesizeCloud(_ text: String, voice: String? = nil) -> (audio: Data, note: String) {
        guard cloudVoiceReady else { return (Data(), "не задан ключ или каталог") }
        guard let url = URL(string: "https://tts.api.cloud.yandex.net/tts/v3/utteranceSynthesis") else {
            return (Data(), "неверный адрес сервиса")
        }
        let body: [String: Any] = [
            "text": text,
            "outputAudioSpec": ["containerAudio": ["containerAudioType": "WAV"]],
            "hints": [["voice": voice ?? cloudVoiceName], ["speed": cloudVoiceSpeed]],
            "loudnessNormalizationType": "LUFS",
        ]
        guard let payload = try? JSONSerialization.data(withJSONObject: body) else {
            return (Data(), "не удалось собрать запрос")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Api-Key \(speechkitKey)", forHTTPHeaderField: "Authorization")
        request.setValue(speechkitFolder, forHTTPHeaderField: "x-folder-id")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = payload
        request.timeoutInterval = 20

        var audio = Data()
        var note = ""
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { data, response, error in
            defer { done.signal() }
            if let error {
                note = "нет связи с Yandex Cloud: \(error.localizedDescription)"
                return
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard let data else {
                note = "пустой ответ (код \(status))"
                return
            }
            guard status == 200 else {
                var message = "сервис ответил кодом \(status)"
                if let text = String(data: data, encoding: .utf8), !text.isEmpty {
                    message += ": " + text.prefix(160)
                }
                note = message
                return
            }
            audio = Monitor.audioChunks(from: data)
            if audio.isEmpty { note = "в ответе не нашлось звука" }
        }.resume()
        _ = done.wait(timeout: .now() + 25)
        return (audio, note)
    }

    /// Достаёт звук из ответа SpeechKit: ответ приходит несколькими сообщениями,
    /// в каждом — кусок аудио в base64. Склеиваем их по порядку.
    static func audioChunks(from response: Data) -> Data {
        guard let text = String(data: response, encoding: .utf8) else { return Data() }
        let pattern = "\"audioChunk\"\\s*:\\s*\\{[^{}]*\"data\"\\s*:\\s*\"([A-Za-z0-9+/=]+)\""
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return Data() }
        var audio = Data()
        let range = NSRange(location: 0, length: (text as NSString).length)
        regex.enumerateMatches(in: text, options: [], range: range) { match, _, _ in
            guard let match, match.numberOfRanges > 1 else { return }
            let base64 = (text as NSString).substring(with: match.range(at: 1))
            guard let chunk = Data(base64Encoded: base64) else { return }
            audio.append(chunk)
        }
        return audio
    }

    /// Облачный голос: запрос в SpeechKit в фоне, потом воспроизведение.
    private func speakCloud(_ text: String, voice: String? = nil) {
        voiceGeneration += 1
        let token = voiceGeneration
        let volume = Float(min(max(responseVolume, 0), 1))

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let (audio, note) = self.synthesizeCloud(SpeechRendering.withStress(text), voice: voice)
            guard audio.count > 1000 else {
                DispatchQueue.main.async {
                    guard token == self.voiceGeneration else { return }
                    self.fallBackFromCloud(text, note: note)
                }
                return
            }
            DispatchQueue.main.async {
                // Пока ответ шёл, мог прозвучать другой — тогда этот уже не нужен.
                guard token == self.voiceGeneration else { return }
                guard let player = try? AVAudioPlayer(data: audio) else {
                    self.fallBackFromCloud(text, note: "запись не читается")
                    return
                }
                player.volume = volume
                player.isMeteringEnabled = true
                self.neuralPlayer = player
                player.play()
                self.speechStarted()
            }
        }
    }

    /// Облако не справилось — отвечаем локальным голосом, а если и его нет, системным.
    private func fallBackFromCloud(_ text: String, note: String) {
        logCommand("Облачный голос: \(note). Отвечаю локальным")
        if neuralVoice, Monitor.neuralVoiceAvailable {
            speakNeural(text)
        } else {
            speakSystem(text)
        }
    }

    /// Прослушать выбранный голос. Это явное действие человека — играем всегда,
    /// даже если «Тихий режим» включён: иначе голос не выбрать.
    /// Возвращает, что сказать человеку (успех или причину отказа).
    @discardableResult
    func auditionCloudVoice() -> String {
        guard cloudVoiceReady else {
            return "Сначала впишите ключ SpeechKit в поля ниже"
        }
        say(SpeechRendering.sample, choice: "cloud")
        return "Играю образец облачным голосом"
    }

    /// Прослушать локальный нейроголос — на случай, если облака нет.
    @discardableResult
    func auditionNeuralVoice() -> String {
        guard Monitor.neuralVoiceAvailable else {
            return "Локальный движок не установлен"
        }
        say(SpeechRendering.sample, choice: "piper")
        return "Играю образец локальным голосом"
    }

    // MARK: - Нейроголос

    /// Где лежит нейродвижок и модель голоса. Всё вне проекта, рядом с ключом подписи:
    /// модель занимает 63 МБ, в папку с исходниками её класть незачем.
    static var neuralPaths: (piper: String, model: String) {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return (home + "/.nora/tts-venv/bin/piper",
                home + "/.nora/voices/ru_RU-irina-medium.onnx")
    }

    /// Установлен ли нейродвижок с моделью.
    static var neuralVoiceAvailable: Bool {
        let paths = neuralPaths
        return FileManager.default.isExecutableFile(atPath: paths.piper)
            && FileManager.default.fileExists(atPath: paths.model)
    }

    /// Отвечать нейроголосом. Если движка нет — отвечаем системным, честно сказав об этом.
    var neuralVoice: Bool {
        get { defaults.object(forKey: "nora_neural_voice") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "nora_neural_voice") }
    }

    /// Синтезирует речь в файл. Возвращает размер файла: 0 значит «не получилось».
    /// Работает медленно (доли секунды — секунды), поэтому вызывать не из главного потока.
    @discardableResult
    func synthesizeNeural(_ text: String, to path: String) -> Int {
        let paths = Monitor.neuralPaths
        let process = Process()
        process.executableURL = URL(fileURLWithPath: paths.piper)
        // length-scale больше единицы — речь чуть медленнее, звучит спокойнее.
        let scale = ["slow": "1.15", "fast": "0.9"][speechRate] ?? "1.02"
        process.arguments = ["-m", paths.model, "-f", path, "--length-scale", scale]
        let input = Pipe()
        process.standardInput = input
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return 0
        }
        input.fileHandleForWriting.write(Data(text.utf8))
        try? input.fileHandleForWriting.close()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return 0 }
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        return (attributes?[.size] as? Int) ?? 0
    }

    /// Каким голосом отвечать: облачным, локальным или системным.
    enum VoiceRoute { case silero, cloud, neural, system }

    // MARK: - Выбор голоса

    /// Голос в списке: «silero:xenia», «cloud:alena», «piper:irina», «system:<id>».
    struct VoiceOption {
        let id: String
        let title: String
        let engine: String
        let note: String
        let available: Bool
        let missing: String
    }

    /// Темп речи для всех голосов: slow, medium или fast.
    var speechRate: String {
        get { defaults.string(forKey: "nora_speech_rate") ?? "medium" }
        set { defaults.set(newValue, forKey: "nora_speech_rate") }
    }

    /// Выбранный голос. По умолчанию — Ксения: самый живой из тех, что работают без интернета.
    var voiceChoice: String {
        get { defaults.string(forKey: "nora_voice_choice") ?? "silero:xenia" }
        set {
            defaults.removeObject(forKey: "nora_soft_voice_id")
            defaults.set(newValue, forKey: "nora_voice_choice")
            let value = Monitor.voiceValue(newValue)
            switch Monitor.voiceEngine(newValue) {
            case "silero", "person":
                neuralVoice = true
                SileroSpeaker.shared.warmUp()
            case "piper": neuralVoice = true
            case "cloud":
                cloudVoice = true
                cloudVoiceName = value
            default:
                answerVoiceID = value
            }
        }
    }

    @discardableResult
    func applySoftFemaleVoice() -> String? {
        guard #available(macOS 13.0, *),
              let voice = Monitor.russianVoices.first(where: { $0.gender == .female }) else { return nil }
        voiceChoice = "system:" + voice.identifier
        speechRate = "medium"
        defaults.set(voice.identifier, forKey: "nora_soft_voice_id")
        return voice.name
    }

    static func voiceEngine(_ choice: String) -> String {
        String(choice.split(separator: ":", maxSplits: 1).first ?? "")
    }

    static func voiceValue(_ choice: String) -> String {
        let parts = choice.split(separator: ":", maxSplits: 1)
        return parts.count > 1 ? String(parts[1]) : ""
    }

    /// Все голоса для окна выбора — с пометкой, установлен ли движок.
    var voiceOptions: [VoiceOption] {
        let silero = SileroSpeaker.available
        var options = Monitor.sileroVoices.map {
            VoiceOption(id: "silero:\($0.id)", title: $0.title, engine: "Silero, живые голоса без интернета",
                        note: $0.note, available: silero, missing: "движок Silero не установлен")
        }
        // Голос человека из видео в папке «Нора — видео».
        let collected = PersonVoice.collected
        options.append(VoiceOption(
            id: PersonVoice.choice, title: "Голос из видео", engine: "Голос человека из ваших видео",
            note: "\(Int(collected.rounded())) с речи. Чем больше видео, тем похожее",
            available: PersonVoice.ready,
            missing: !PersonVoice.engineAvailable ? "движок переноса голоса не установлен"
                : (!silero ? "движок Silero не установлен"
                   : "мало речи: \(Int(collected)) из \(Int(PersonVoice.minimumSeconds)) с, нужно ещё видео")))
        options += Monitor.cloudVoices.map {
            VoiceOption(id: "cloud:\($0.name)", title: $0.title, engine: "Яндекс, облачные голоса",
                        note: "самый естественный, нужен интернет", available: cloudVoiceReady,
                        missing: "нужен ключ Яндекса")
        }
        options.append(VoiceOption(id: "piper:irina", title: "Ирина", engine: "Piper, лёгкий голос без интернета",
                                   note: "быстрый, но звучит синтетичнее",
                                   available: Monitor.neuralVoiceAvailable, missing: "движок Piper не установлен"))
        for voice in Monitor.russianVoiceChoices {
            let quality = voice.identifier.lowercased().contains("premium") ? "премиум"
                : (voice.identifier.lowercased().contains("enhanced") ? "улучшенный" : "обычный, звучит как робот")
            options.append(VoiceOption(id: "system:\(voice.identifier)", title: voice.name,
                                       engine: "Голоса macOS", note: quality, available: true, missing: ""))
        }
        return options
    }

    /// Каким путём звучит голос. Если выбранного движка нет — берём лучший из доступных:
    /// Silero → облако → Piper → системный.
    func route(for choice: String) -> VoiceRoute {
        switch Monitor.voiceEngine(choice) {
        // Выбранный голос — один на всё: ответы ассистента, болтовня Норы, напоминания.
        // Старые флажки движков его больше не перебивают.
        case "silero" where SileroSpeaker.available: return .silero
        case "person" where PersonVoice.ready: return .silero
        case "cloud" where cloudVoiceReady: return .cloud
        case "piper" where Monitor.neuralVoiceAvailable: return .neural
        case "system": return .system
        default: break
        }
        if SileroSpeaker.available { return .silero }
        if cloudVoiceReady { return .cloud }
        if Monitor.neuralVoiceAvailable { return .neural }
        return .system
    }

    var voiceRoute: VoiceRoute { route(for: voiceChoice) }

    func speak(_ text: String) { speak(text, onStart: nil) }

    /// Сказать и сообщить, когда звук действительно пошёл: облачко аватара появляется вместе с голосом,
    /// а не на несколько секунд раньше (нейроголосу нужно время на синтез). Без голоса — onStart сразу.
    func speak(_ text: String, onStart: (() -> Void)?) {
        guard voiceAnswers, !silentMode, !quietReplies else { onStart?(); return }
        say(text, choice: voiceChoice, onStart: onStart)
    }

    /// Звук начался — облачко можно показывать.
    private func speechStarted() {
        voiceSynthesisPending = false
        let handler = speechStartHandler
        speechStartHandler = nil
        handler?()
    }

    /// Прослушать голос из окна выбора: звучит всегда, даже в тихом режиме, —
    /// это явное действие человека.
    /// Сказать фразу вслух по просьбе человека (кнопка «Сказать фразу») — тем же голосом, что всегда.
    func previewLine(_ text: String) {
        say(text, choice: voiceChoice)
    }

    func previewVoice(_ choice: String) {
        say(SpeechRendering.sample, choice: choice)
    }

    private func say(_ text: String, choice: String, onStart: (() -> Void)? = nil) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { onStart?(); return }
        stopSpeaking()
        speechStartHandler = onStart
        // Пока Нора говорит, фоновое слушание выключено: иначе она услышит саму себя.
        if wakeMode, isListening {
            stopCapture()
            wakeMode = false
        }
        lastSpeakRequest = Date()
        sawSpeechSinceRequest = false
        voiceSynthesisPending = true
        let engine = Monitor.voiceEngine(choice)
        let value = Monitor.voiceValue(choice)
        switch route(for: choice) {
        case .silero:
            // Голос из видео: Silero произносит, а голос переносится на человека из видео.
            let person = engine == "person" && PersonVoice.consent
            speakSilero(clean, speaker: engine == "silero" ? value : "xenia",
                        voice: person ? PersonProfile.voiceFolder.path : nil)
        case .cloud: speakCloud(clean, voice: engine == "cloud" ? value : nil)
        case .neural: speakNeural(clean)
        case .system: speakSystem(clean, voiceID: engine == "system" ? value : nil)
        }
    }

    /// Silero: синтез в файл на постоянно запущенном движке, потом воспроизведение.
    private func speakSilero(_ text: String, speaker: String, voice: String? = nil, retried: Bool = false) {
        if !retried { voiceGeneration += 1 }
        let token = voiceGeneration
        let mood = nextMood
        if !retried { nextMood = nil }
        let path = NSTemporaryDirectory() + "nora-voice-silero-\(UUID().uuidString).wav"
        // Настроение меняет высоту и темп: радость — выше и бодрее, грусть — ниже и медленнее.
        SileroSpeaker.shared.synthesize(SpeechRendering.withStress(text), speaker: speaker, rate: mood?.prosody.rate ?? speechRate, to: path,
                                        voice: voice, pitch: mood?.prosody.pitch) { [weak self] ok in
            DispatchQueue.main.async {
                defer { try? FileManager.default.removeItem(atPath: path) }
                // Пока синтез шёл, мог прозвучать другой ответ — тогда этот уже не нужен.
                guard let self, token == self.voiceGeneration else { return }
                guard ok, let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                      let player = try? AVAudioPlayer(data: data) else {
                    // Ещё раз тем же голосом (движок перезапустится), и только потом — системным.
                    if !retried {
                        self.speakSilero(text, speaker: speaker, voice: voice, retried: true)
                        return
                    }
                    self.logCommand("Голос Silero не справился, отвечаю системным")
                    self.speakSystem(text, voiceID: nil)
                    return
                }
                player.volume = Float(min(max(self.responseVolume, 0), 1))
                player.isMeteringEnabled = true
                self.neuralPlayer = player
                player.play()
                self.speechStarted()
            }
        }
    }

    /// Нейроголос: сначала синтез в файл (в фоне), потом воспроизведение.
    private func speakNeural(_ text: String) {
        voiceGeneration += 1
        let token = voiceGeneration
        let path = NSTemporaryDirectory() + "nora-voice-\(UUID().uuidString).wav"
        let volume = Float(min(max(responseVolume, 0), 1))

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            defer { try? FileManager.default.removeItem(atPath: path) }
            let size = self.synthesizeNeural(text, to: path)
            guard size > 1000, let audio = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
                DispatchQueue.main.async {
                    guard token == self.voiceGeneration else { return }
                    self.logCommand("Нейроголос не справился, отвечаю системным голосом")
                    self.speakSystem(text)
                }
                return
            }
            DispatchQueue.main.async {
                // Пока синтез шёл, мог прозвучать другой ответ — тогда этот уже не нужен.
                guard token == self.voiceGeneration else { return }
                guard let player = try? AVAudioPlayer(data: audio) else {
                    self.speakSystem(text)
                    return
                }
                player.volume = volume
                player.isMeteringEnabled = true
                self.neuralPlayer = player
                player.play()
                self.speechStarted()
            }
        }
    }

    /// Системный голос — запасной путь.
    private func speakSystem(_ text: String, voiceID: String? = nil) {
        // Системный голос начинает почти сразу.
        let token = voiceGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, self.voiceGeneration == token else { return }
            self.speechStarted()
        }
        let voice = voiceID.flatMap { AVSpeechSynthesisVoice(identifier: $0) } ?? answerVoice
        for sentence in Monitor.sentences(of: text) {
            let utterance = AVSpeechUtterance(string: sentence)
            utterance.voice = voice
            utterance.volume = Float(min(max(responseVolume, 0), 1))
            // Спокойнее и чуть ниже обычного: так речь меньше похожа на синтезатор.
            let soft = voice.map { self.defaults.string(forKey: "nora_soft_voice_id") == $0.identifier } ?? false
            utterance.rate = ["slow": 0.40, "fast": 0.50][speechRate] ?? (soft ? 0.43 : 0.45)
            let prosody = SpeechRendering.systemProsody(for: sentence)
            utterance.pitchMultiplier = (soft ? 1.02 : 0.98) + prosody.pitch
            utterance.preUtteranceDelay = 0.03
            utterance.postUtteranceDelay = prosody.pause
            speaker.speak(utterance)
        }
    }

    /// Режет текст на предложения по знакам конца фразы.
    static func sentences(of text: String) -> [String] {
        SpeechRendering.phrases(text)
    }

    func stopSpeaking() {
        voiceGeneration += 1
        voiceSynthesisPending = false
        speechStartHandler = nil
        speaker.stopSpeaking(at: .immediate)
        neuralPlayer?.stop()
        neuralPlayer = nil
    }

    var canInterruptSpeech: Bool { voiceSynthesisPending || isSpeaking }

    @discardableResult
    func interruptSpeech() -> Bool {
        guard canInterruptSpeech else { return false }
        stopSpeaking()
        return true
    }

    /// Говорит ли Нора прямо сейчас — для проверок.
    var isSpeaking: Bool { speaker.isSpeaking || neuralPlayer?.isPlaying == true }

    /// Громкость речи прямо сейчас, 0…1 — по ней аватар двигает губами.
    /// У записанного голоса берём настоящий уровень звука, у системного — ритм слогов.
    var speechLevel: CGFloat {
        if let player = neuralPlayer, player.isPlaying {
            player.updateMeters()
            let power = CGFloat(player.averagePower(forChannel: 0))
            return max(0, min(1, (power + 42) / 34))
        }
        if speaker.isSpeaking {
            let t = Date().timeIntervalSinceReferenceDate
            return CGFloat(0.35 + 0.3 * sin(t * 13) + 0.2 * sin(t * 7.3)).clamped(to: 0...1)
        }
        return 0
    }

    // MARK: - Слушаю ваш голос

    var isSpeechAvailable: Bool { speechRecognizer?.isAvailable == true }

    /// Разрешения словами — чтобы на экране было видно, что именно мешает.
    var speechAccessText: String {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:   return "распознавание разрешено"
        case .denied:       return "распознавание запрещено"
        case .restricted:   return "распознавание ограничено системой"
        case .notDetermined: return "спросим разрешение на распознавание"
        @unknown default:   return "распознавание: неизвестное состояние"
        }
    }

    /// Имя микрофона, с которого слушаем: если выбран не тот вход,
    /// это видно прямо на экране, а не только по тишине в ответ.
    var micInputName: String {
        if let preferredInputDevice, let name = AudioInput.name(of: preferredInputDevice) {
            return name
        }
        return AudioInput.name(of: AudioInput.defaultDevice)
            ?? AVCaptureDevice.default(for: .audio)?.localizedName
            ?? "микрофон по умолчанию"
    }

    var micAccessText: String {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:   return "микрофон разрешён"
        case .denied:       return "микрофон запрещён"
        case .restricted:   return "микрофон ограничен системой"
        case .notDetermined: return "спросим доступ к микрофону"
        @unknown default:   return "микрофон: неизвестное состояние"
        }
    }

    var isComposerDictating: Bool { composerTranscript != nil }

    func startComposerDictation(_ receive: @escaping (String) -> Void) -> String {
        guard !isComposerDictating, !isFinalizingSpeech, !permissionRequestPending else {
            return "Подождите, пока закончится распознавание."
        }
        guard !isListening || wakeMode else { return "Сначала завершите голосовую запись." }
        if isListening {
            stopCapture()
            whisperRecorder?.discard()
        }
        wakeMode = false
        composerTranscript = receive
        if interruptSpeech() {
            sawSpeechSinceRequest = true
            let requestID = UUID()
            listeningRequestID = requestID
            permissionRequestPending = true
            voiceStatus = "готовлю микрофон…"
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, self.listeningRequestID == requestID else { return }
                self.permissionRequestPending = false
                _ = self.beginListening()
                self.notifyObservers()
            }
        } else {
            _ = beginListening()
        }
        return ""
    }

    func stopComposerDictation() {
        if isComposerDictating, isListening { finishListening() }
    }

    @discardableResult
    func cancelComposerDictation() -> Bool {
        guard isComposerDictating else { return false }
        stopCapture()
        invalidateComposerDictation()
        voiceStatus = "диктовка отменена"
        notifyObservers()
        return true
    }

    private func invalidateComposerDictation() {
        guard isComposerDictating else { return }
        composerTranscript = nil
        listeningRequestID = UUID()
        permissionRequestPending = false
        pendingCompletion = false
        pendingLegacyCompletion = false
        whisperRecorder?.discard()
        whisperRecorder = nil
    }

    func startListening() -> String {
        guard !isComposerDictating else { return "Идёт диктовка в поле ввода." }
        return beginListening()
    }

    private func beginListening() -> String {
        guard !isListening, !permissionRequestPending, !isFinalizingSpeech else { return "Распознавание ещё идёт." }
        let requestID = UUID()
        listeningRequestID = requestID

        pendingCompletion = false
        pendingLegacyCompletion = false
        heardText = ""
        committedHeard = ""
        spokenAnswer = ""
        inputLevel = 0
        lastSpeechActivity = ProcessInfo.processInfo.systemUptime
        restartCount = 0
        quietTicks = 0
        quietHintShown = false
        lastSpeechError = nil
        whisperRecorder = WhisperSpeech.Recorder()

        /* Порядок важен: `isAvailable` у SFSpeechRecognizer равен false,
           пока распознавание не разрешено. Раньше эта проверка стояла
           первой — приложение отказывалось слушать, так и не спросив
           разрешение, и микрофон «не слышал» ровно по этой причине. */
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            requestMicThenCapture(requestID: requestID)
            return "Слушаю…"
        case .notDetermined:
            voiceStatus = "прошу разрешение…"
            permissionRequestPending = true
            SFSpeechRecognizer.requestAuthorization { [weak self] status in
                DispatchQueue.main.async {
                    guard let self, self.listeningRequestID == requestID else { return }
                    self.permissionRequestPending = false
                    if status == .authorized {
                        self.requestMicThenCapture(requestID: requestID)
                    } else {
                        self.voiceStatus = "нет разрешения на распознавание"
                        self.invalidateComposerDictation()
                        self.notifyObservers()
                    }
                }
            }
            return "Спрашиваю разрешение на распознавание речи…"
        default:
            voiceStatus = "нет разрешения на распознавание"
            invalidateComposerDictation()
            toast("Разрешите распознавание речи: «Системные настройки» → "
                  + "«Конфиденциальность» → «Речь»")
            return "Нет разрешения на распознавание речи."
        }
    }

    /// Микрофон спрашиваем после распознавания: так человек видит один
    /// системный запрос за раз и понимает, на что отвечает.
    private func requestMicThenCapture(requestID: UUID) {
        guard listeningRequestID == requestID else { return }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            beginCapture()
        case .notDetermined:
            voiceStatus = "прошу доступ к микрофону…"
            permissionRequestPending = true
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self, self.listeningRequestID == requestID else { return }
                    self.permissionRequestPending = false
                    if granted {
                        self.beginCapture()
                    } else {
                        self.voiceStatus = "нет доступа к микрофону"
                        self.invalidateComposerDictation()
                        self.toast("Разрешите доступ к микрофону для Норы")
                    }
                }
            }
        default:
            voiceStatus = "нет доступа к микрофону"
            invalidateComposerDictation()
            toast("Разрешите доступ к микрофону: «Системные настройки» → "
                  + "«Конфиденциальность» → «Микрофон»")
        }
    }

    func toggleListening() -> String {
        guard !isComposerDictating else { return "Идёт диктовка в поле ввода." }
        if interruptSpeech() {
            sawSpeechSinceRequest = true
            let requestID = UUID()
            listeningRequestID = requestID
            permissionRequestPending = true
            voiceStatus = "готовлю микрофон…"
            // Дать затихнуть звуку из динамиков, прежде чем включать микрофон.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, self.listeningRequestID == requestID else { return }
                self.permissionRequestPending = false
                self.wakeMode = self.conversationMode
                _ = self.startListening()
                self.notifyObservers()
            }
            return "Слушаю после паузы…"
        }
        // Нажали микрофон, пока Нора слушает в фоне, — дальше слушает как обычно, без «Нора».
        if isListening, wakeMode, !conversationMode {
            wakeMode = false
            heardText = ""
            voiceStatus = "слушаю…"
            return "Слушаю…"
        }
        return isListening ? finishListening() : startListening()
    }

    // MARK: - Всегда слушать «Нора»

    /// Нора слушает в фоне и выполняет фразы со своим именем: «Нора, открой ютуб».
    var alwaysListening: Bool {
        get { defaults.bool(forKey: "nora_always_listen") }
        set {
            defaults.set(newValue, forKey: "nora_always_listen")
            if newValue { startWakeSupervisor() } else if !conversationMode { stopWakeListening() }
        }
    }

    func setConversationMode(_ enabled: Bool) {
        conversationMode = enabled
        if isComposerDictating {
            if enabled { startWakeSupervisor() }
            else if !alwaysListening { stopWakeListening() }
            notifyObservers()
            return
        }
        if enabled {
            if isListening { wakeMode = true }
            startWakeSupervisor()
            superviseWake()
        } else {
            listeningRequestID = UUID()
            permissionRequestPending = false
            pendingCompletion = false
            pendingLegacyCompletion = false
            if wakeMode { stopCapture() }
            whisperRecorder?.finish { _ in }
            whisperRecorder = nil
            wakeMode = false
            voiceStatus = "готова слушать"
            if !alwaysListening { stopWakeListening() }
        }
        notifyObservers()
    }

    /// Раз в секунду: если фоновое слушание включено, а Нора молчит и не слушает, —
    /// снова включаем микрофон. Пока Нора говорит, не слушаем: иначе услышит себя.
    func startWakeSupervisor() {
        guard (alwaysListening || conversationMode), !Monitor.isDemo, wakeSupervisor == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.superviseWake() }
        RunLoop.main.add(timer, forMode: .common)
        wakeSupervisor = timer
    }

    private func superviseWake() {
        guard alwaysListening || conversationMode, !permissionRequestPending, !isComposerDictating else { return }
        if isListening {
            // Долгая тишина — перезапускаем распознавание: старый движок обрывается через минуту.
            if wakeMode, heardText.isEmpty, Date().timeIntervalSince(wakeCaptureStarted) > 50 {
                stopCapture()
                wakeMode = false
            }
            return
        }
        if isSpeaking {
            sawSpeechSinceRequest = true
            return
        }
        // Не включаем микрофон, пока готовится звук: иначе поздний ответ попадёт в распознавание.
        if voiceSynthesisPending {
            if Date().timeIntervalSince(lastSpeakRequest) < 60 { return }
            stopSpeaking()
        }
        if !sawSpeechSinceRequest, Date().timeIntervalSince(lastSpeakRequest) < 1 { return }
        guard !agentRunning, !pendingCompletion, !pendingLegacyCompletion else { return }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized,
              AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            // Разрешения спросим один раз — по обычному пути слушания.
            if SFSpeechRecognizer.authorizationStatus() == .notDetermined
                || AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                wakeMode = true
                _ = startListening()
            }
            return
        }
        guard Date() > wakeBackoffUntil else { return }
        wakeMode = true
        wakeCaptureStarted = Date()
        _ = startListening()
        if isListening {
            if conversationMode { voiceStatus = "разговор: слушаю…" }
            else if Date() > awaitingCommandUntil { voiceStatus = "жду «Нора»" }
        } else if !permissionRequestPending {
            // Микрофон не поднялся — не дёргаем его каждую секунду, попробуем через полминуты.
            wakeMode = false
            wakeBackoffUntil = Date().addingTimeInterval(30)
        }
    }

    /// Где сейчас разговор — по этому аватар выбирает позу и мимику.
    enum Conversation { case idle, listening, thinking, speaking }

    var conversation: Conversation {
        if isSpeaking { return .speaking }
        if agentRunning || pendingCompletion || pendingLegacyCompletion { return .thinking }
        // В фоне Нора слушает всё время — «слушающей» её показываем, только когда к ней обратились
        // или когда что-то уже слышно.
        if isListening, conversationMode || !wakeMode || Date() < awaitingCommandUntil
            || (!heardText.isEmpty && WakeWord.command(in: heardText) != nil) { return .listening }
        return .idle
    }

    /// Сколько примерно продлится текущий ответ вслух (для печати текста по словам).
    var speechDuration: TimeInterval? { neuralPlayer.map { $0.duration } }
    func stopWakeListening() {
        wakeSupervisor?.invalidate()
        wakeSupervisor = nil
        guard !isComposerDictating else { return }
        listeningRequestID = UUID()
        permissionRequestPending = false
        pendingCompletion = false
        pendingLegacyCompletion = false
        whisperRecorder?.finish { _ in }
        whisperRecorder = nil
        if wakeMode, isListening { stopCapture() }
        wakeMode = false
        voiceStatus = "готова слушать"
    }

    private func beginCapture() {
        stopCapture()
        // Сначала пробуем новый движок: на macOS 26+ он распознаёт на устройстве.
        if #available(macOS 26, *), SpeechTranscriber.isAvailable, !modernSpeechBlocked {
            beginModernCapture()
            return
        }
        beginLegacyCapture()
    }

    /// Старый путь: SFSpeechRecognizer. Остаётся для систем до macOS 26
    /// и как запасной, если новый движок не поднялся.
    private func beginLegacyCapture() {
        defer {
            if !isListening { invalidateComposerDictation() }
        }
        guard let speechRecognizer else {
            voiceStatus = "распознавание недоступно"
            return
        }
        guard speechRecognizer.isAvailable else {
            voiceStatus = "распознавание недоступно"
            toast("Включите диктовку: «Клавиатура» → «Диктовка», и добавьте русский язык.")
            return
        }

        // Обычная запись тоже должна оставаться на Mac. SFSpeechRecognizer
        // иначе может незаметно отправить аудио на сервер Apple.
        guard speechRecognizer.supportsOnDeviceRecognition else {
            voiceStatus = "локальная модель речи недоступна"
            toast("На этом Mac нет локального распознавания русского. Аудио не отправляется в сеть.")
            return
        }

        let engine = AVAudioEngine()
        let request = makeRecognitionRequest(onDevice: true)

        // Если системный вход уже подводил, сразу берём встроенный микрофон:
        // смена устройства на работающем движке рвёт поток, поэтому до старта.
        if let preferred = preferredInputDevice {
            AudioInput.use(preferred, in: engine)
        }
        let input = engine.inputNode
        // Без проверки каналов тап роняет приложение, если микрофона нет.
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            voiceStatus = "микрофон не найден"
            toast("Не нашла микрофон. Проверьте, что он подключён и выбран в системе.")
            return
        }
        let speechInput = SpeechInput(sampleRate: format.sampleRate)
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self, weak engine] buffer, _ in
            let sample = speechInput.process(buffer)
            self?.recognitionRequest?.append(buffer)
            self?.whisperRecorder?.append(buffer, voiceDetected: sample?.hasVoice)
            if let sample {
                DispatchQueue.main.async { [weak self, weak engine] in
                    guard let self, let engine, self.audioEngine === engine else { return }
                    self.applyLevel(sample)
                }
            }
        }
        tapInstalled = true
        recognitionRequest = request
        engine.prepare()
        do {
            try engine.start()
        } catch {
            stopCapture()
            voiceStatus = "микрофон не запустился"
            toast("Микрофон не запустился: \(error.localizedDescription)")
            return
        }

        audioEngine = engine
        isListening = true
        voiceStatus = "слушаю…"
        startRecognitionTask(with: request)
        startAutoStop()

        /* Смена входа (наушники, гарнитура, переход на другой микрофон)
           меняет формат потока: без перезапуска распознавание молча
           умирает, а выглядит это как «Нора не слышит». */
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            guard let self, self.isListening else { return }
            self.restartCapture()
        }
    }

    /// Новый путь: SpeechAnalyzer + русский SpeechTranscriber (macOS 26+).
    @available(macOS 26, *)
    private func beginModernCapture() {
        guard let listener = ModernSpeechListener(recorder: whisperRecorder) else {
            beginLegacyCapture()
            return
        }
        modernSpeech = listener
        pendingCompletion = false
        inputLevel = 0
        isListening = true
        voiceStatus = "готовлю распознавание…"
        startAutoStop()

        listener.onText = { [weak self, weak listener] text in
            guard let self, let listener, self.modernSpeech as AnyObject? === listener else { return }
            // Финальный результат приходит уже после остановки — его тоже берём.
            guard self.isListening || self.pendingCompletion else { return }
            self.heardText = SpeechLexicon.join(self.committedHeard, text)
            for observer in self.observers { observer(self) }
        }
        listener.onLevel = { [weak self, weak listener] sample in
            guard let self, let listener, self.modernSpeech as AnyObject? === listener, self.isListening else { return }
            self.noteSpeechInput(sample)
            for observer in self.observers { observer(self) }
        }
        listener.onError = { [weak self, weak listener] message in
            guard let self, let listener, self.modernSpeech as AnyObject? === listener, self.isListening else { return }
            self.voiceStatus = message
        }

        Task { @MainActor [weak self, listener] in
            do {
                try await listener.prepare()
                guard self?.modernSpeech as AnyObject? === listener else { return }
                try await listener.start()
                guard let self, self.modernSpeech as AnyObject? === listener else {
                    listener.stop()
                    return
                }
                self.voiceStatus = "слушаю…"
            } catch {
                guard let self, self.isListening, self.modernSpeech as AnyObject? === listener else { return }
                // Если новый движок не распознаёт язык, используем прежний.
                self.modernSpeechBlocked = true
                self.stopCapture()
                self.voiceStatus = "распознавание: " + error.localizedDescription
                self.beginLegacyCapture()
            }
        }
    }

    private func noteSpeechInput(_ sample: SpeechInput.Sample) {
        inputLevel = sample.level
        if sample.hasVoice { lastSpeechActivity = ProcessInfo.processInfo.systemUptime }
    }

    /// Применяет уровень сигнала на главном потоке.
    private func applyLevel(_ sample: SpeechInput.Sample) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard isListening else { return }
        noteSpeechInput(sample)
        let newLevel = sample.level

        /* Если сигнала нет несколько секунд подряд — говорим об этом прямо.
           Иначе человек говорит, а Нора молча отвечает «не расслышала»,
           и непонятно, что дело в микрофоне, а не в распознавании. */
        if newLevel < 0.004 { quietTicks += 1 } else { quietTicks = 0 }
        if quietTicks == 100, heardText.isEmpty,
           !switchedToBuiltIn,
           let builtIn = AudioInput.builtInDevice,
           preferredInputDevice == nil,
           builtIn != AudioInput.defaultDevice {
            /* Системный вход выбран, но в нём тишина: обычно это виртуальное
               устройство записи экрана или агрегат из Audio MIDI Setup.
               Переходим на встроенный микрофон и говорим об этом прямо. */
            switchedToBuiltIn = true
            quietTicks = 0
            preferredInputDevice = builtIn
            voiceStatus = "слушаю встроенный микрофон"
            toast("Выбранный вход молчит, слушаю встроенный микрофон")
            restartCapture()
        } else if quietTicks == 190, !quietHintShown, heardText.isEmpty,
                  voiceStatus == "слушаю…" {
            quietHintShown = true
            voiceStatus = "микрофон молчит, проверьте выбранный вход"
            toast("Микрофон молчит: проверьте вход в «Звук» → «Вход»")
        }
        // Живо показываем уровень, не дожидаясь тика таймера (раз в секунду).
        if levelNotifyCounter % 3 == 0 {
            for observer in observers { observer(self) }
        }
        levelNotifyCounter += 1
    }

    var isFinalizingSpeech: Bool { pendingCompletion || pendingLegacyCompletion }

    private func makeRecognitionRequest(onDevice: Bool) -> SFSpeechAudioBufferRecognitionRequest {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if #available(macOS 13, *) { request.addsPunctuation = true }
        request.contextualStrings = SpeechLexicon.phrases
        // Фоновое слушание — только на устройстве: звук не уходит на серверы.
        request.requiresOnDeviceRecognition = onDevice
        request.taskHint = .dictation
        return request
    }

    private func startRecognitionTask(with request: SFSpeechAudioBufferRecognitionRequest) {
        guard let speechRecognizer else { return }
        let generation = recognitionGeneration
        recognitionTask = speechRecognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.recognitionGeneration == generation else { return }
                if let result {
                    self.acceptLegacyText(result.bestTranscription.formattedString, isFinal: result.isFinal)
                    if result.isFinal { return }
                }
                guard let error else { return }
                self.lastSpeechError = error.localizedDescription
                if self.pendingLegacyCompletion {
                    self.completeLegacyStop(for: self.listeningRequestID)
                    return
                }
                guard self.isListening else { return }
                /* Распознавание живёт ограниченное время и обрывается на
                   паузах. Пока человек не нажал «стоп», продолжаем слушать;
                   после трёх обрывов без результата честно останавливаемся,
                   чтобы не крутиться бесконечно. */
                if self.heardText.isEmpty {
                    self.restartCount += 1
                }
                guard self.restartCount < 4 else {
                    self.finishListening()
                    return
                }
                self.restartCapture()
            }
        }
    }

    private func acceptLegacyText(_ piece: String, isFinal: Bool) {
        if !isFinal {
            heardText = SpeechLexicon.join(committedHeard, piece)
            return
        }
        if !piece.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            committedHeard = SpeechLexicon.join(committedHeard, piece)
            heardText = committedHeard
        }
        if isListening {
            continueRecognition()
        } else {
            completeLegacyStop(for: listeningRequestID)
        }
    }

    private func completeLegacyStop(for requestID: UUID) {
        guard pendingLegacyCompletion, listeningRequestID == requestID else { return }
        pendingLegacyCompletion = false
        completeListening()
    }

    /// Старый движок закрывает фразу на короткой паузе. Задачу поднимаем снова
    /// на том же микрофоне, а уже сказанное остаётся в `committedHeard`.
    private func continueRecognition() {
        guard isListening, audioEngine != nil, speechRecognizer != nil else { return }
        let now = Date()
        // Пустой «конец фразы» сразу после старта не должен крутить задачи без паузы.
        if now.timeIntervalSince(lastTaskRestart) < 0.3, heardText.isEmpty { return }
        lastTaskRestart = now
        recognitionGeneration += 1
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest?.endAudio()
        let request = makeRecognitionRequest(onDevice: true)
        recognitionRequest = request
        startRecognitionTask(with: request)
    }

    /// Пересобирает поток и задачу распознавания, не теряя услышанное.
    private func restartCapture() {
        guard isListening else { return }
        if !heardText.isEmpty { committedHeard = heardText }
        stopCapture()
        beginCapture()
        if heardText.isEmpty { heardText = committedHeard }
    }

    /// Заканчивает слушание и отвечает на распознанное.
    @discardableResult
    func finishListening() -> String {
        guard !isFinalizingSpeech else { return "" }
        /* Новый движок отдаёт финальный текст не мгновенно: сначала просим
           его завершить разбор, и только потом отвечаем. Иначе последняя
           фраза терялась и Нора говорила «не расслышала». */
        if #available(macOS 26, *), let modern = modernSpeech as? ModernSpeechListener {
            /* Поток закрываем и ждём, пока движок допишет конец фразы.
               Раньше Нора отвечала через 0,6 с и теряла последнее слово. */
            isListening = false
            inputLevel = 0
            pendingCompletion = true
            voiceStatus = "разбираю услышанное…"
            let requestID = listeningRequestID
            Task { @MainActor [weak self] in
                let text = await modern.finish()
                guard let self, self.pendingCompletion, self.listeningRequestID == requestID else { return }
                if !text.isEmpty {
                    self.heardText = SpeechLexicon.join(self.committedHeard, text)
                }
                self.pendingCompletion = false
                self.modernSpeech = nil
                self.completeListening()
            }
            return ""
        }

        // Закрыть микрофон сразу и подождать финал даже при уже видимом промежуточном тексте.
        if isListening, recognitionRequest != nil {
            isListening = false
            pendingLegacyCompletion = true
            inputLevel = 0
            voiceStatus = "распознаю сказанное…"
            stopMicrophoneKeepingResult()
            let requestID = listeningRequestID
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                self?.completeLegacyStop(for: requestID)
            }
            return ""
        }
        return completeListening()
    }

    /// Выключает микрофон, но оставляет распознавание живым, чтобы дошёл
    /// финальный текст после нажатия «стоп».
    private func stopMicrophoneKeepingResult() {
        if tapInstalled {
            audioEngine?.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        audioEngine?.stop()
        audioEngine = nil
        recognitionRequest?.endAudio()
    }

    /// Ответ на услышанное: общий путь для обоих движков.
    @discardableResult
    func completeListening() -> String {
        if let recorder = whisperRecorder {
            whisperRecorder = nil
            if isComposerDictating { stopCapture() }
            let requestID = listeningRequestID
            pendingCompletion = true
            if WhisperSpeech.isReady { voiceStatus = "уточняю фразу локально…" }
            let prompt = isComposerDictating || !heardText.isEmpty ? SpeechLexicon.whisperPrompt : nil
            recorder.finish(prompt: prompt, requireVoice: heardText.isEmpty) { [weak self] transcript in
                DispatchQueue.main.async {
                    guard let self, self.pendingCompletion, self.listeningRequestID == requestID else { return }
                    self.pendingCompletion = false
                    self.heardText = SpeechLexicon.preferredTranscript(native: self.heardText, alternate: transcript)
                    _ = self.completeListening()
                }
            }
            return ""
        }
        if let receive = composerTranscript {
            let text = heardText.trimmingCharacters(in: .whitespacesAndNewlines)
            stopCapture()
            invalidateComposerDictation()
            voiceStatus = text.isEmpty ? "не расслышала" : "черновик готов к отправке"
            if text.isEmpty { toast("Ничего не расслышала. Попробуйте ещё раз.") }
            else { receive(text) }
            notifyObservers()
            return ""
        }
        if wakeMode && !conversationMode {
            let phrase = heardText.trimmingCharacters(in: .whitespacesAndNewlines)
            stopCapture()
            wakeMode = false
            let awaiting = Date() < awaitingCommandUntil
            guard let command = WakeWord.command(in: phrase) ?? (awaiting && !phrase.isEmpty ? phrase : nil) else {
                // Говорили не с Норой — молча слушаем дальше.
                heardText = ""
                voiceStatus = awaiting ? "слушаю просьбу…" : "жду «Нора»"
                return ""
            }
            awaitingCommandUntil = .distantPast
            guard !command.isEmpty else {
                // Позвали по имени — ждём просьбу следующей фразой.
                awaitingCommandUntil = Date().addingTimeInterval(12)
                heardText = ""
                voiceStatus = "слушаю просьбу…"
                speak("Да?")
                return "Да?"
            }
            heardText = command
        }
        let heard = heardText.trimmingCharacters(in: .whitespacesAndNewlines)
        stopCapture()
        wakeMode = false
        guard !heard.isEmpty else {
            if let lastSpeechError {
                voiceStatus = "распознавание: " + lastSpeechError
            } else {
                voiceStatus = "не расслышала"
            }
            return "Ничего не расслышала."
        }
        logCommand("Сказано: " + heard)
        if shouldUseAgent(heard) {
            startAgent(heard, commandInput: .voice)
            return "Думаю…"
        }
        if !Monitor.isDemo { NoraCharacter.shared.learn(heard) }
        let direct = localRequest(heard)
        let reply = direct.map(performLocalRequest) ?? answer(for: heard, commandInput: .voice)
        spokenAnswer = reply
        voiceHistory.append(VoiceExchange(said: heard, reply: reply, date: Date(), timeQuestion: direct?.question))
        if voiceHistory.count > 50 {
            let removable = voiceHistory.prefix(voiceHistory.count - 50).prefix { $0.branch == nil }
            voiceHistory.removeFirst(removable.count)
        }
        voiceStatus = "ответила"
        toast(reply)
        speak(reply)
        return reply
    }

    /// Обрабатывает распознанную фразу тем же путём, что и микрофон.
    /// Отделено от звука, чтобы этот путь можно было проверить.
    @discardableResult
    func handleTranscript(_ text: String) -> String {
        heardText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return finishListening()
    }

    func legacyStopCheck() -> Bool {
        precondition(Self.isDemo)
        var received: [String] = []
        func begin(_ text: String) -> UUID {
            setComposerDictationForTesting { received.append($0) }
            isListening = true
            committedHeard = ""
            heardText = text
            recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
            let id = UUID()
            listeningRequestID = id
            return id
        }
        _ = begin("Поставь таймер")
        finishListening()
        guard received.isEmpty, pendingLegacyCompletion else { return false }
        acceptLegacyText("Поставь таймер на сорок минут", isFinal: true)
        guard received == ["Поставь таймер на сорок минут"], !pendingLegacyCompletion else { return false }
        let cancelled = begin("Отмена")
        finishListening()
        guard cancelComposerDictation() else { return false }
        let current = begin("Следующая запись")
        finishListening()
        completeLegacyStop(for: cancelled)
        guard received.count == 1, pendingLegacyCompletion else { return false }
        completeLegacyStop(for: current)
        return received == ["Поставь таймер на сорок минут", "Следующая запись"] && !pendingLegacyCompletion
    }

    func setComposerDictationForTesting(_ receive: @escaping (String) -> Void) {
        precondition(Self.isDemo)
        composerTranscript = receive
    }

    private func stopCapture() {
        recognitionGeneration += 1
        isListening = false
        inputLevel = 0
        if #available(macOS 26, *), let modern = modernSpeech as? ModernSpeechListener {
            modern.stop()
            modernSpeech = nil
        }
        if let configObserver {
            NotificationCenter.default.removeObserver(configObserver)
            self.configObserver = nil
        }
        // Снимаем тап только если его ставили: иначе AVAudioEngine бросает исключение.
        if tapInstalled {
            audioEngine?.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        audioEngine?.stop()
        audioEngine = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
    }

}

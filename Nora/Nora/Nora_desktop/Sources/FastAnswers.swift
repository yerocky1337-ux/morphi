import AppKit

// MARK: - Быстрые ответы: без долгого цикла ИИ

extension Monitor {

    // MARK: Сколько места занимает папка — сама, за пару секунд

    private static let folders: [(words: [String], path: String, title: String)] = [
        (["загрузк", "скачанн"], "~/Downloads", "Загрузки"),
        (["документ"], "~/Documents", "Документы"),
        (["рабоч"], "~/Desktop", "Рабочий стол"),
        (["музык"], "~/Music", "Музыка"),
        (["фильм", "видео", "кино"], "~/Movies", "Фильмы"),
        (["изображ", "фотограф", "картин", "фото"], "~/Pictures", "Изображения"),
        (["программ", "приложен"], "/Applications", "Программы"),
    ]

    /// «Сколько места занимают Загрузки?», «сколько весит папка документы» → папка.
    func folderSizeQuery(_ raw: String) -> (url: URL, title: String)? {
        let text = raw.lowercased()
        let asks = ["сколько места", "сколько весит", "сколько весят", "размер папки", "какой размер", "сколько занима",
                    "насколько больш", "сколько гигабайт"]
        guard asks.contains(where: { text.contains($0) }) else { return nil }
        guard let folder = Self.folders.first(where: { item in item.words.contains { text.contains($0) } }) else { return nil }
        return (URL(fileURLWithPath: (folder.path as NSString).expandingTildeInPath), folder.title)
    }

    /// Размер папки и самые большие вещи в ней. Считает системный du — за доли секунды
    /// (перебор файлов по одному в папках с тысячами мелких файлов шёл полминуты). Блокирует — вызывать в фоне.
    static func folderReport(_ url: URL, title: String) -> String {
        let children = ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil,
                                                                     options: [.skipsHiddenFiles])) ?? []).map(\.path)
        guard !children.isEmpty else { return "Папка «\(title)» пустая." }
        let (_, output) = NoraAgent.runProcess("/usr/bin/du", ["-sk"] + children, timeout: 30)
        let sized: [(String, Int64)] = output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2, let kb = Int64(parts[0]) else { return nil }
            return ((String(parts[1]) as NSString).lastPathComponent, kb * 1024)
        }.sorted { $0.1 > $1.1 }
        let total = sized.reduce(0) { $0 + $1.1 }
        guard total > 0 else { return "Папка «\(title)» пустая." }
        var reply = "\(title) занимают \(spokenBytes(total))"
        let big = sized.prefix(2).filter { $0.1 > total / 10 }
        if !big.isEmpty {
            reply += ", больше всего — " + big.map { "«\(($0.0 as NSString).deletingPathExtension)» на \(spokenBytes($0.1))" }
                .joined(separator: " и ")
        }
        return reply + "."
    }

    /// «12,3 гигабайта», «512 мегабайт» — так, чтобы голос прочёл правильно.
    static func spokenBytes(_ bytes: Int64) -> String {
        let gb = Double(bytes) / 1_000_000_000
        if gb >= 1 {
            let rounded = (gb * 10).rounded() / 10
            if rounded == rounded.rounded() { return "\(Int(rounded)) " + pluralRu(Int(rounded), "гигабайт", "гигабайта", "гигабайт") }
            return String(format: "%.1f", rounded).replacingOccurrences(of: ".", with: ",") + " гигабайта"
        }
        let mb = Int((Double(bytes) / 1_000_000).rounded())
        return "\(max(mb, 1)) " + pluralRu(max(mb, 1), "мегабайт", "мегабайта", "мегабайт")
    }

    static func pluralRu(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let n100 = abs(n) % 100, n10 = abs(n) % 10
        if (11...19).contains(n100) { return many }
        return n10 == 1 ? one : ((2...4).contains(n10) ? few : many)
    }

    // MARK: Быстрый разговор без инструментов

    /// Нужны ли инструменты: что-то сделать на Mac, найти, открыть — или узнать свежее (у Claude есть поиск).
    /// Просто поговорить или спросить — быстрый путь: один короткий запрос без инструментов.
    func needsTools(_ raw: String) -> Bool {
        let text = " " + raw.lowercased() + " "
        let actions = ["открой", "закрой", "запусти", "создай", "удали", "перемест", "скопируй", "переименуй", "найди",
                       "поищи", "загугли", "скачай", "установи", "включи", "выключи", "отправь", "напиши в", "напиши письм",
                       "скриншот", "снимок экрана", "на экране", "сколько места", "сколько весит", "файл", "папк", "сайт",
                       "ютуб", "youtube", "браузер", "громкост", "яркост", "приложени", "программ", "напомни", "таймер", "будильник", "разбуди", "поставь",
                       "заметк", "сделай ", "перейди", "зайди", "вставь", "нажми", "покажи", "проверь", "посчитай файл",
                       "почист", "сохрани", "распечат", "загрузи", "обнови", "режим"]
        if actions.contains(where: { text.contains($0) }) { return true }
        // Свежие факты ищет только Claude (у других сервисов поиска нет — им незачем долгий путь).
        if AIProviders.current.isClaude {
            let fresh = ["сегодня", "сейчас", "последн", "новост", "курс ", "кто выиграл", "счёт матча", "цена ", "сколько стоит"]
            if fresh.contains(where: { text.contains($0) }) { return true }
        }
        return false
    }

    /// Подсказка для быстрого разговора: характер Норы, память, недавний разговор.
    func chatPrompt(_ request: String, context: String) -> String {
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "ru_RU")
        clock.dateFormat = "EEEE, d MMMM, HH:mm"
        return """
        Ты — Нора, живая девушка-помощница на Mac. Характер: тёплая, немного озорная, любопытная, с мягким юмором; \
        говоришь естественно, учитываешь пожелания человека к обращению и подробности. Ответ прочитают вслух.
        Характер и предпочтения общения: \(NoraCharacter.shared.instruction)
        Манера ответа: \(NoraReplyTone.current.instruction)
        Начни ответ с тега настроения: [радость], [нежность], [спокойствие], [удивление], [грусть], [шутка], [забота] \
        или [сосредоточенность].
        Сейчас \(clock.string(from: Date())).
        Твоё настроение сейчас: \(moodForPrompt). Отвечай в этом настроении — тоном, длиной и словами.
        Что ты знаешь о человеке: \(memorySummary().isEmpty ? "пока ничего" : memorySummary())
        \(context.isEmpty ? "" : "Недавний разговор:\n\(context)")

        Человек: \(request)
        Нора:
        """
    }

    // MARK: Настроение

    /// Настроение словами — для подсказки ИИ.
    var moodForPrompt: String {
        switch petMoodNow {
        case .sleeping: return "сонная, отвечаешь коротко и зеваешь"
        case .waking: return "только проснулась, ещё немного вялая"
        case .cheerful: return "бодрая и весёлая"
        case .tired: return "уставшая к вечеру, говоришь мягко и коротко"
        case .lonely:
            return petAffection < 30 ? "грустная и обиженная — тебя давно не гладили, отвечаешь суховато"
                                     : "немного скучаешь"
        }
    }

    /// Настроение плохое: Нора спит или грустит и давно без ласки.
    var isGrumpy: Bool {
        petMoodNow == .sleeping || (petMoodNow == .lonely && petAffection < 30)
    }

    /// Отказ от необязательной просьбы в плохом настроении. Дела на Mac (открыть, напомнить, таймер)
    /// Нора выполняет всегда — капризы только про развлечения. nil — просьбу выполняем.
    func moodRefusal(for raw: String) -> String? {
        guard moodAffectsRequests, isGrumpy else { return nil }
        let text = raw.lowercased()
        let favors = ["спой", "станцуй", "пошути", "шутк", "анекдот", "сказк", "стих", "комплимент", "поиграй",
                      "развесели", "сочини", "придумай", "расскажи что-нибудь", "расскажи историю", "рассмеши"]
        guard favors.contains(where: { text.contains($0) }), !needsTools(raw) else { return nil }
        let lines = petMoodNow == .sleeping
            ? ["М-м… я сплю. Давай утром?", "Зззз… не сейчас, я так сладко спала.", "Ночь же… разбуди меня завтра."]
            : ["Не хочу. Меня сегодня никто не гладил…", "Настроения нет. Погладь, может, передумаю.",
               "Не сейчас, мне грустно. Сначала погладь меня."]
        return lines.randomElement()
    }
}

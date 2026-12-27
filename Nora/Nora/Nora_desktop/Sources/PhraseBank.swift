import AppKit

// MARK: - База фраз Норы

/// Живые реплики Норы. Три источника:
///   • встроенная база — шаблоны по темам с подстановками ({имя}, {трек}, {погода}…);
///   • фразы, которые придумал ИИ под текущую обстановку (растёт сама, раз в полчаса);
///   • свои фразы, которые человек добавил в окне «Фразы Норы».
/// Тема выбирается по обстановке: время суток, погода, музыка, открытая программа, дела,
/// календарь, память о человеке. Последние 40 фраз не повторяются.
struct Phrase: Codable, Equatable {
    enum Source: String, Codable { case base, ai, own }
    var topic: String
    var text: String
    var source: Source
    var added: Date
}

/// Что сейчас вокруг — из этого собираются фразы.
struct PhraseContext {
    var hour: Int
    var weekday: Int
    var idleMinutes: Int
    var name: String?
    var temp: Int?
    var weather: String?
    var track: String?
    var artist: String?
    var app: String?
    var todo: String?
    var todoCount: Int
    var event: String?
    var like: String?
    var topArtist: String?
    var headline: String?
    var busy: Bool

    /// Темы, которые подходят обстановке, — с весами.
    var topics: [(String, Int)] {
        var list: [(String, Int)] = [("общее", 2), ("забота", 2)]
        switch hour {
        case 5..<11: list.append(("утро", 5))
        case 11..<17: list.append(("день", 4))
        case 17..<23: list.append(("вечер", 5))
        default: list.append(("ночь", 6))
        }
        if [1, 7].contains(weekday) { list.append(("выходной", 3)) } else if weekday == 6 { list.append(("пятница", 3)) }
        if temp != nil { list.append(("погода", 3)) }
        if track != nil { list.append(("музыка", 6)) }
        if app != nil { list.append(("работа", 3)) }
        if todo != nil { list.append(("дела", 4)) }
        if event != nil { list.append(("календарь", 4)) }
        if like != nil { list.append(("память", 3)) }
        if name != nil { list.append(("по имени", 3)) }
        if topArtist != nil { list.append(("любимое", 2)) }
        if headline != nil { list.append(("новости", 1)) }
        if idleMinutes > 12 { list.append(("скучаю", 8)) }
        if busy { list.append(("нагрузка", 4)) }
        return list
    }

    /// Подстановки в шаблон. nil — шаблон не подходит (нет нужных сведений).
    func fill(_ template: String) -> String? {
        var text = template
        let slots: [(String, String?)] = [
            ("{имя}", name), ("{темп}", temp.map(String.init)), ("{погода}", weather), ("{трек}", track),
            ("{артист}", artist), ("{приложение}", app), ("{дело}", todo), ("{дел}", todoCount > 0 ? "\(todoCount)" : nil),
            ("{событие}", event), ("{любимое}", like), ("{топ}", topArtist), ("{заголовок}", headline),
        ]
        for (slot, value) in slots where text.contains(slot) {
            guard let value, !value.isEmpty else { return nil }
            text = text.replacingOccurrences(of: slot, with: value)
        }
        return text.contains("{") ? nil : text
    }

    /// Обстановка одной строкой — для ИИ, который придумывает новые фразы.
    var summary: String {
        var parts = ["время \(hour):00", ["", "воскресенье", "понедельник", "вторник", "среда", "четверг", "пятница", "суббота"][weekday]]
        if let name { parts.append("человека зовут \(name)") }
        if let temp, let weather { parts.append("на улице \(temp)°, \(weather)") }
        if let track { parts.append("играет «\(track)»" + (artist.map { " — \($0)" } ?? "")) }
        if let app { parts.append("открыта программа \(app)") }
        if let todo { parts.append("дел на сегодня \(todoCount), первое «\(todo)»") }
        if let event { parts.append("в календаре «\(event)»") }
        if let like { parts.append("человек любит \(like)") }
        if idleMinutes > 12 { parts.append("человек отошёл на \(idleMinutes) мин") }
        if busy { parts.append("компьютер загружен") }
        return parts.joined(separator: "; ")
    }
}

final class PhraseBank {

    static let shared = PhraseBank()

    private(set) var learned: [Phrase] = []
    private(set) var own: [Phrase] = []
    private var recent: [String] = []
    /// Что Нора уже говорила: текст, тема, когда. Хранится сутки — чтобы не повторяться весь день.
    private var said: [Said] = []

    struct Said: Codable {
        var text: String
        var topic: String
        var date: Date
    }
    private var lastInvented = Date.distantPast
    private var inventing = false
    var onChange: (() -> Void)?

    private static var file: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Nora/phrases.json")
    }

    private struct Stored: Codable {
        var learned: [Phrase]
        var own: [Phrase]
        var recent: [String]
        var lastInvented: Date?
        var said: [Said]?
    }

    private init() {
        if let data = try? Data(contentsOf: Self.file), let stored = try? JSONDecoder().decode(Stored.self, from: data) {
            learned = stored.learned
            own = stored.own
            recent = stored.recent
            lastInvented = stored.lastInvented ?? .distantPast
            said = stored.said ?? []
        }
    }

    private func save() {
        guard !Monitor.isDemo else { return }
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let stored = Stored(learned: learned, own: own, recent: recent, lastInvented: lastInvented, said: said)
        if let data = try? JSONEncoder().encode(stored) { try? data.write(to: Self.file, options: .atomic) }
        DispatchQueue.main.async { self.onChange?() }
    }

    /// Придумывать новые фразы с ИИ (если помощник подключён). По умолчанию — да.
    static var inventWithAI: Bool {
        get { UserDefaults.standard.object(forKey: "nora_phrases_ai") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "nora_phrases_ai") }
    }

    var all: [Phrase] { Self.base + learned + own }

    // MARK: Выбор фразы

    /// Ключевые слова фразы (первые 5 букв слов от 4 букв): «Попей воды, пожалуйста» → попей, воды, пожал.
    static func stems(_ text: String) -> Set<String> {
        let words = text.lowercased().components(separatedBy: CharacterSet.letters.inverted)
        return Set(words.filter { $0.count >= 4 }.map { String($0.prefix(5)) })
    }

    /// Похожа ли фраза на сказанную: два общих ключевых слова или половина слов — одна мысль.
    static func similar(_ a: Set<String>, _ b: Set<String>) -> Bool {
        let common = a.intersection(b).count
        return common >= 2 || (common >= 1 && Double(common) / Double(max(1, min(a.count, b.count))) >= 0.5)
    }

    /// Следующая живая фраза под обстановку — и без повторов:
    ///   • дословно та же — не раньше чем через сутки;
    ///   • похожая по смыслу («попей воды…») — не раньше чем через 8 часов;
    ///   • та же тема — реже, если была меньше 40 минут назад; «забота» — не больше трёх раз в день.
    /// Готовые кончились — просим ИИ придумать новые, а пока берём самую давнюю.
    func next(_ context: PhraseContext, now: Date = Date()) -> String {
        nextFresh(context, now: now) ?? "Я рядом, если что-то нужно."
    }

    /// То же, но nil, если всё подходящее сегодня уже звучало: лучше промолчать, чем повторяться.
    func nextFresh(_ context: PhraseContext, now: Date = Date()) -> String? {
        said.removeAll { now.timeIntervalSince($0.date) > 86_400 }
        let today = Set(said.map(\.text))
        let recentIdeas = said.filter { now.timeIntervalSince($0.date) < 8 * 3600 }.map { Self.stems($0.text) }
        let recentTopics = Set(said.filter { now.timeIntervalSince($0.date) < 40 * 60 }.map(\.topic))
        let careToday = said.filter { $0.topic == "забота" }.count
        let weights = Dictionary(context.topics, uniquingKeysWith: +)

        var strict: [(String, String, Int)] = [], loose: [(String, String, Int)] = []
        for phrase in all {
            guard var weight = weights[phrase.topic], let text = context.fill(phrase.text), !today.contains(text),
                  Self.fitsWeekday(text, weekday: context.weekday) else { continue }
            if phrase.topic == "забота" && careToday >= 3 { continue }
            weight *= phrase.source == .own ? 3 : (phrase.source == .ai ? 2 : 1)
            if recentTopics.contains(phrase.topic) { weight = max(1, weight / 5) }
            loose.append((text, phrase.topic, weight))
            let stems = Self.stems(text)
            if !recentIdeas.contains(where: { Self.similar(stems, $0) }) { strict.append((text, phrase.topic, weight)) }
        }
        // Мало свежего — пора придумать новые фразы.
        // (срочно — не чаще раза в 10 минут, обычно — раз в полчаса)
        if strict.count < 3, now.timeIntervalSince(lastInvented) > 600 {
            inventIfDue(context, force: true)
        } else if strict.count < 8 {
            inventIfDue(context)
        }
        let pool = strict.isEmpty ? loose : strict
        guard let pick = pick(pool.map { ($0.0, $0.2) }), let topic = pool.first(where: { $0.0 == pick })?.1 else {
            return nil  // всё уже звучало сегодня — молчим, пока ИИ не придумает новое
        }
        let chosen = (pick, topic)
        said.append(Said(text: chosen.0, topic: chosen.1, date: now))
        recent = Array((recent + [chosen.0]).suffix(40))
        save()
        return chosen.0
    }

    /// Фраза не называет другой день недели: придуманная в субботу «как твоя суббота?» в воскресенье не звучит.
    /// weekday — как у Calendar: 1 — воскресенье … 7 — суббота. Чистая функция — для самотеста.
    static func fitsWeekday(_ text: String, weekday: Int) -> Bool {
        let stems = ["", "воскресень", "понедельник", "вторник", "сред", "четверг", "пятниц", "суббот"]
        let low = text.lowercased()
        for day in 1...7 where day != weekday {
            // «среда» — только отдельным словом: «средний», «среди» не дни недели.
            if day == 4 {
                if low.range(of: "\\bсред[аыуеой]\\b", options: .regularExpression) != nil { return false }
            } else if low.contains(stems[day]) {
                return false
            }
        }
        return true
    }

    private func pick(_ pool: [(String, Int)]) -> String? {
        let total = pool.reduce(0) { $0 + $1.1 }
        guard total > 0 else { return nil }
        var roll = Int.random(in: 0..<total)
        for (text, weight) in pool {
            if roll < weight { return text }
            roll -= weight
        }
        return pool.last?.0
    }

    // MARK: Свои фразы

    func addOwn(_ text: String, topic: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !all.contains(where: { $0.text == clean }) else { return }
        own.append(Phrase(topic: topic, text: clean, source: .own, added: Date()))
        save()
    }

    func remove(_ phrase: Phrase) {
        learned.removeAll { $0 == phrase }
        own.removeAll { $0 == phrase }
        save()
    }

    // MARK: ИИ придумывает

    /// Раз в полчаса (или по кнопке) — 10 новых фраз под обстановку. Только если человек рядом.
    func inventIfDue(_ context: PhraseContext, force: Bool = false, completion: ((String) -> Void)? = nil) {
        // Кнопка «Придумать сейчас» (force) работает и при выключенном «Придумывать с ИИ» — тот переключатель
        // только про сами раз в полчаса. Раньше кнопка молча ничего не делала и писала «Уже придумываю…».
        guard force || Self.inventWithAI else { return }
        guard AIProviders.ready else {
            completion?("Подключите ИИ кнопкой модели в «Ассистенте», и Нора будет придумывать фразы")
            return
        }
        guard !inventing else { completion?("Уже придумываю…"); return }
        guard force || (Date().timeIntervalSince(lastInvented) > 1800 && context.idleMinutes < 10) else { return }
        inventing = true
        lastInvented = Date()
        let topics = Array(Set(Self.base.map(\.topic))).sorted().joined(separator: ", ")
        let prompt = """
        Ты — Нора, тёплая и живая девушка-помощница, которая живёт на рабочем столе Mac. \
        Придумай 10 коротких реплик (до 48 знаков, одно предложение), которые ты сама скажешь человеку вслух прямо сейчас. \
        Обстановка: \(context.summary).
        Пиши по-русски, естественно и по-разному: забота, шутка, вопрос, наблюдение, поддержка. \
        Не называй день недели и дату: фразы звучат и в другие дни. \
        Без markdown и без кавычек вокруг реплики. Можно подставлять {имя}, {трек}, {артист}, {погода}, {темп}, \
        {приложение}, {дело}, {событие}, {любимое} — только если это есть в обстановке.
        Ответь только JSON-массивом объектов {"topic": "...", "text": "..."}. Темы — из списка: \(topics).
        """
        AIProviders.complete(prompt) { [weak self] result in
            guard let self else { return }
            self.inventing = false
            DispatchQueue.main.async { self.finishInvent(result, completion: completion) }
        }
    }

    private func finishInvent(_ result: Result<String, Error>, completion: ((String) -> Void)?) {
            switch result {
            case .failure(let error):
                completion?("Не получилось придумать: \(error.localizedDescription)")
            case .success(let text):
                let added = self.absorb(text)
                completion?(added > 0 ? "Нора придумала \(added) новых фраз" : "ИИ ответил, но новых фраз не нашлось")
            }
    }

    /// Разбирает ответ ИИ: JSON-массив тем и фраз. Возвращает, сколько новых добавлено.
    @discardableResult
    func absorb(_ reply: String) -> Int {
        guard let start = reply.firstIndex(of: "["), let end = reply.lastIndex(of: "]"),
              let data = String(reply[start...end]).data(using: .utf8),
              let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return 0 }
        let topics = Set(Self.base.map(\.topic))
        let known = Set(all.map(\.text))
        var added = 0
        for item in items {
            guard var text = item["text"] as? String else { continue }
            text = text.trimmingCharacters(in: CharacterSet(charactersIn: " \n\"«»"))
            guard (4...120).contains(text.count), !known.contains(text) else { continue }
            let topic = (item["topic"] as? String).flatMap { topics.contains($0) ? $0 : nil } ?? "общее"
            learned.append(Phrase(topic: topic, text: text, source: .ai, added: Date()))
            added += 1
        }
        // База растёт, но не бесконечно: старые придуманные уходят.
        if learned.count > 600 { learned.removeFirst(learned.count - 600) }
        save()
        return added
    }

    // MARK: Встроенная база

    static let base: [Phrase] = {
        let groups: [String: [String]] = [
            "утро": [
                "Доброе утро! Кофе или чай?", "Утром удобно строить планы. Какие у тебя?",
                "Доброе утро, {имя}! Как спалось?", "Проснулась раньше тебя и ждала ♥", "Потянись, и начнём день!",
                "Утренний план: вода, завтрак, улыбка. Я проверю!", "{имя}, сегодня будет хороший день, я чувствую.",
                "С утра голова свежая. Самое время для сложного дела.",
                "Солнышко проснулось, и я тоже! А ты?", "С чего начнём утро: с музыки или с планов?",
            ],
            "день": [
                "Не забудь пообедать!", "Середина дня. Пора сделать перерыв.", "Попей воды, ладно?",
                "Может, разомнёмся? Встань, потянись!", "Как идут дела, {имя}?", "Глаза устали? Посмотри в окно минутку.",
                "Ты сегодня много успел, я заметила.", "Пять минут перерыва, и дальше.",
                "Полдень! Половина пути пройдена.", "Может, перекусишь? Мозгу нужна энергия.", "Проветри комнату, голове станет легче!",
            ],
            "вечер": [
                "Как прошёл день?", "Вечер. Включить что-нибудь послушать?", "Ты сегодня хорошо потрудился.",
                "{имя}, отдохни немного, ты заслужил.", "Вечером можно заняться чем-то приятным.",
                "Хочешь, я посчитаю, что ты сегодня успел?", "Тёплый чай и любимая песня, и вечер удался.",
                "Расскажи, что сегодня было хорошего?", "Вечером можно и посмотреть что-нибудь уютное.",
            ],
            "ночь": [
                "Уже поздно… береги себя.", "Я спать хочу. А ты?", "{имя}, завтра тоже будет день. Может, поспим?",
                "Ночь, тихо. Я посижу рядом.", "Экран не лучшая колыбельная. Отдыхай!",
                "Звёзды уже вышли. Пора и нам отдыхать.",
                "Выспишься, и завтра идеи придут сами.",
            ],
            "выходной": [
                "Выходной! Есть планы?", "Сегодня можно никуда не спешить ♥", "Как насчёт прогулки, раз выходной?",
                "Выходной! Чем займёмся сегодня?",
                "Можно поспать подольше, выходной же!",
            ],
            "пятница": [
                "Пятница! Неделя почти позади.", "Ещё чуть-чуть, и выходные!", "{имя}, какие планы на выходные?",
            ],
            "погода": [
                "На улице {темп}°, {погода}.", "Сейчас {темп}°, одевайся по погоде!", "{погода}, {темп}°. Хороший повод выглянуть в окно.",
                "За окном {темп}°. Если пойдёшь гулять, скажи, я напомню про зонт.",
            ],
            "музыка": [
                "Мне нравится «{трек}»!", "Подпеваю «{трек}» про себя ♪", "{артист}, хороший выбор!",
                "Под «{трек}» хорошо думается.", "Сделать погромче «{трек}»?", "Хороший вкус, {имя}! {артист}, это да.",
                "Под «{трек}» хочется танцевать. Немножко ♪",
                "Эта песня поднимает настроение!", "С музыкой веселее. Но со мной ещё веселее ♥",
            ],
            "работа": [
                "Вижу, ты в {приложение}. Помочь чем-нибудь?", "Работаешь в {приложение}? Я рядом, если что.",
                "Пора сделать перерыв?", "Если в {приложение} что-то не идёт, спроси меня.",
                "Долго сидишь в {приложение}. Глазкам бы отдохнуть.",
            ],
            "дела": [
                "На сегодня ещё {дел} дел. Начнём с «{дело}»?", "«{дело}» само себя не сделает. Я верю в тебя!",
                "Давай закроем «{дело}», и станет легче.", "{имя}, напомнить про «{дело}» попозже?",
            ],
            "календарь": [
                "Не забудь: сегодня «{событие}».", "В календаре «{событие}». Подготовимся?", "Скоро «{событие}», я напомню заранее.",
            ],
            "память": [
                "Помню, ты любишь {любимое} ♥", "Как насчёт {любимое} сегодня?", "Я не забыла: ты любишь {любимое}.",
            ],
            "по имени": [
                "{имя}, я рядом!", "{имя}, ты сегодня молодец.", "Как настроение, {имя}?", "{имя}, улыбнись ♥",
                "{имя}, ты самый лучший человек на этом Mac!", "Знаешь, {имя}, мне с тобой повезло.",
            ],
            "любимое": [
                "На этой неделе ты больше всего слушаешь {топ}.", "{топ} чаще всего играет у тебя на этой неделе. Включить?",
            ],
            "новости": [
                "Видела новость: «{заголовок}». Рассказать подробнее?", "Из новостей: «{заголовок}».",
            ],
            "скучаю": [
                "Ты тут? Я соскучилась…", "Тихо как-то. Я жду тебя.", "Возвращайся скорее, мне скучно одной.",
                "Я тут посижу, пока тебя нет.", "{имя}, я соскучилась!",
            ],
            "нагрузка": [
                "Мак что-то пыхтит. Может, закрыть лишнее?", "Компьютер устал. Давай ему поможем?",
                "Что-то тяжело работать… может, перезапустить что-нибудь?",
            ],
            "забота": [
                "Попей воды, пожалуйста.", "Если устанешь, сделай паузу, я подожду.", "Не сутулься ♥",
                "Ты сегодня ел что-нибудь нормальное?", "Моргни пару раз, глазам полезно.", "Дыши глубже. Всё получится.",
                "Проверь осанку: плечи вниз, спина ровно.", "Не забывай про себя среди всех дел.",
            ],
            "общее": [
                "Скажи «Нора», и я помогу.", "Я рядом, если что-то нужно.", "Ты сегодня молодец!",
                "Мне нравится проводить время с тобой.", "Можно я посижу тут тихонько?", "Интересно, что ты сейчас делаешь?",
                "Давай я напомню тебе о чём-нибудь важном?", "Хочешь, расскажу, какая погода?",
                "Поставить таймер?",
                "А ты знал, что можно сказать «Нора, рабочее место», и всё откроется само?",
                "Хочешь, запомню что-нибудь важное? Скажи «Нора, запомни…»",
                "Я тут подумала… а давай сделаем что-нибудь приятное?", "Скучать некогда, я с тобой!",
            ],
        ]
        return groups.flatMap { topic, lines in lines.map { Phrase(topic: topic, text: $0, source: .base, added: .distantPast) } }
    }()
}

extension Monitor {
    /// Обстановка сейчас — для базы фраз.
    func phraseContext(now: Date = Date()) -> PhraseContext {
        let calendar = Calendar.current
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        let today = todos.filter { !$0.done && ($0.due.map { calendar.isDateInToday($0) } ?? false) }
        let likes = memoryItems.filter { $0.category == MemoryCategory.likes.rawValue && $0.text.hasPrefix("Любит ") }
        let front = NSWorkspace.shared.frontmostApplication
        let app = front?.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : front?.localizedName
        return PhraseContext(
            hour: calendar.component(.hour, from: now), weekday: calendar.component(.weekday, from: now),
            idleMinutes: Int(idle / 60), name: ownerName,
            temp: weatherReport?.temp, weather: weatherReport?.description.lowercased(),
            track: isPlaying && !trackTitle.isEmpty ? trackTitle : nil,
            artist: isPlaying && !trackArtist.isEmpty ? trackArtist : nil,
            app: app, todo: today.first?.text, todoCount: today.count,
            event: events(on: now).first?.title,
            like: likes.randomElement().map { String($0.text.dropFirst("Любит ".count)) },
            topArtist: ListeningStats.top(listeningLog, period: .week).first?.artist,
            headline: news.first?.title, busy: snap.cpu_load > 0.85)
    }
}

// MARK: - Окно «Фразы Норы»

/// База фраз: темы слева, фразы справа с пометкой источника (база, ИИ, свои),
/// добавить свою, удалить придуманную, «Придумать сейчас», переключатель «Придумывать с ИИ».
final class PhrasesWindow: NSWindowController, NSWindowDelegate {

    private static var current: PhrasesWindow?

    static func show() {
        if current == nil { current = PhrasesWindow() }
        current?.render()
        current?.showWindow(nil)
        current?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private let topics = NSPopUpButton()
    private let list = NSStackView.vertical(spacing: 6, alignment: .leading)
    private let stats = makeLabel("", font: Theme.text(12), color: Theme.textMuted)
    private let field = NSTextField()
    private let aiSwitch = NSSwitch()
    private var topic = "все"
    /// Что сейчас с «Придумать сейчас» — прямо в окне: всплывашка в главном окне отсюда не видна.
    private let inventStatus = makeLabel("", font: Theme.text(12), color: Theme.textMuted)
    private var inventButton: NSButton?

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 640),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Фразы Норы"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 520, height: 480)
        super.init(window: window)
        window.delegate = self
        window.center()

        let background = NSVisualEffectView()
        background.material = .sidebar
        background.blendingMode = .behindWindow
        background.state = .active
        window.contentView = background
        let column = NSStackView.vertical(spacing: 12, alignment: .leading)
        column.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(column)
        column.pin(to: background, insets: NSEdgeInsets(top: 44, left: 24, bottom: 20, right: 24))

        column.addArrangedSubview(makeLabel("Фразы Норы", font: Theme.rounded(26, .bold)))
        column.addArrangedSubview(makeFlowLabel("Нора говорит сама. Фразы подбираются под время, погоду, музыку, программу, дела и то, "
                                                + "что помнит о вас. С подключённым ИИ она раз в полчаса придумывает новые.",
                                                font: Theme.text(12.5), color: Theme.textDim))
        column.arrangedSubviews.last?.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        let aiRow = NSStackView.horizontal(spacing: 10)
        aiRow.alignment = .centerY
        aiSwitch.target = self
        aiSwitch.action = #selector(toggleAI)
        aiRow.addArrangedSubview(aiSwitch)
        aiRow.addArrangedSubview(makeLabel("Придумывать новые фразы с ИИ", font: Theme.text(13)))
        aiRow.addArrangedSubview(NSView())
        let invent = makePillButton("Придумать сейчас", symbol: "sparkles", style: .accent, height: 28,
                                    target: self, action: #selector(inventNow))
        inventButton = invent
        aiRow.addArrangedSubview(invent)
        aiRow.addArrangedSubview(makePillButton("Сказать фразу", symbol: "play.fill", height: 28,
                                                target: self, action: #selector(sayOne)))
        column.addArrangedSubview(aiRow)
        aiRow.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        inventStatus.isHidden = true
        column.addArrangedSubview(inventStatus)

        let filter = NSStackView.horizontal(spacing: 10)
        filter.alignment = .centerY
        filter.addArrangedSubview(topics)
        topics.target = self
        topics.action = #selector(topicChanged)
        filter.addArrangedSubview(stats)
        column.addArrangedSubview(filter)

        let (scroll, _) = makePanelScroll(list, insets: NSEdgeInsets(top: 4, left: 0, bottom: 10, right: 0))
        column.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        scroll.setContentHuggingPriority(.init(1), for: .vertical)
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 260).isActive = true

        let add = NSStackView.horizontal(spacing: 8)
        field.placeholderString = "Своя фраза, например «{имя}, ты лучший!». Можно {имя}, {трек}, {погода}, {дело}…"
        field.translatesAutoresizingMaskIntoConstraints = false
        add.addArrangedSubview(field)
        add.addArrangedSubview(makePillButton("Добавить", symbol: "plus", style: .accent, height: 28,
                                              target: self, action: #selector(addOwn)))
        column.addArrangedSubview(add)
        add.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        PhraseBank.shared.onChange = { [weak self] in self?.render() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    private func render() {
        let bank = PhraseBank.shared
        aiSwitch.state = PhraseBank.inventWithAI ? .on : .off
        let names = ["все"] + Array(Set(PhraseBank.base.map(\.topic))).sorted()
        topics.removeAllItems()
        topics.addItems(withTitles: names.map { "Тема: \($0)" })
        topics.selectItem(at: names.firstIndex(of: topic) ?? 0)
        stats.stringValue = "всего \(bank.all.count) · ИИ придумал \(bank.learned.count) · своих \(bank.own.count)"
            + (AIProviders.ready ? "" : " · ИИ не подключён")
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let shown = bank.all.filter { topic == "все" || $0.topic == topic }
            .sorted { ($0.source == .base ? 1 : 0, $1.added) < ($1.source == .base ? 1 : 0, $0.added) }
        for phrase in shown.prefix(400) {
            let row = NSStackView.horizontal(spacing: 10)
            row.alignment = .centerY
            row.wantsLayer = true
            row.layer?.cornerRadius = 10
            row.layer?.backgroundColor = Theme.veil(0.05).cgColor
            row.edgeInsets = NSEdgeInsets(top: 7, left: 10, bottom: 7, right: 8)
            let (label, tint): (String, NSColor) = phrase.source == .ai ? ("ИИ", Theme.accent)
                : (phrase.source == .own ? ("свои", Theme.good) : ("база", Theme.textMuted))
            row.addArrangedSubview(makeChip(label, tint: tint))
            let text = makeLabel(phrase.text, font: Theme.text(13))
            text.isSelectable = true
            text.lineBreakMode = .byTruncatingTail
            text.toolTip = "\(phrase.topic): \(phrase.text)"
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            row.addArrangedSubview(text)
            row.addArrangedSubview(NSView())
            row.addArrangedSubview(makeLabel(phrase.topic, font: Theme.text(11), color: Theme.textMuted))
            if phrase.source != .base {
                let remove = makeCircleButton("trash", diameter: 24, title: "Удалить фразу", tint: Theme.bad,
                                              style: .ghost, target: self, action: #selector(removePhrase(_:)))
                remove.identifier = NSUserInterfaceItemIdentifier(phrase.text)
                row.addArrangedSubview(remove)
            }
            list.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: list.widthAnchor, constant: -4).isActive = true
        }
    }

    @objc private func topicChanged() {
        let names = ["все"] + Array(Set(PhraseBank.base.map(\.topic))).sorted()
        topic = names[max(0, topics.indexOfSelectedItem)]
        render()
    }

    @objc private func toggleAI() { PhraseBank.inventWithAI = aiSwitch.state == .on }

    @objc private func inventNow() {
        showInvent("Нора придумывает фразы… обычно 5–20 секунд", busy: true)
        PhraseBank.shared.inventIfDue(Monitor.shared.phraseContext(), force: true) { [weak self] message in
            self?.showInvent(message, busy: false)
            Monitor.shared.toast(message)
        }
    }

    private func showInvent(_ text: String, busy: Bool) {
        inventStatus.stringValue = text
        inventStatus.isHidden = false
        inventStatus.textColor = text.hasPrefix("Не получилось") || text.hasPrefix("Подключите") ? Theme.warn : Theme.textMuted
        inventButton?.isEnabled = !busy
    }

    @objc private func sayOne() {
        let line = PhraseBank.shared.next(Monitor.shared.phraseContext())
        PetWindowController.live?.say(line)
        Monitor.shared.previewLine(line)
    }

    @objc private func addOwn() {
        let topicName = topic == "все" ? "общее" : topic
        PhraseBank.shared.addOwn(field.stringValue, topic: topicName)
        field.stringValue = ""
    }

    @objc private func removePhrase(_ sender: NSButton) {
        guard let text = sender.identifier?.rawValue,
              let phrase = PhraseBank.shared.all.first(where: { $0.text == text && $0.source != .base }) else { return }
        PhraseBank.shared.remove(phrase)
    }
}

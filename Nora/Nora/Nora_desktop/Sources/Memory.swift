import Foundation

// MARK: - Умная память

/// Что Нора помнит о человеке: одна запись — одна мысль своими словами.
struct MemoryItem: Codable, Identifiable, Equatable {
    var id: String
    var text: String
    var category: String
    var created: Date
    /// Откуда узнала: «голос», «вручную», «помощник».
    var source: String
    var pinned: Bool?

    var isPinned: Bool { pinned ?? false }
}

/// Разделы памяти.
enum MemoryCategory: String, CaseIterable {
    case person, likes, people, dates, facts, skills

    var title: String {
        switch self {
        case .person: return "О вас"
        case .likes: return "Что вы любите"
        case .people: return "Близкие"
        case .dates: return "Даты"
        case .facts: return "Разное"
        case .skills: return "Навыки"
        }
    }

    var symbol: String {
        switch self {
        case .person: return "person.fill"
        case .likes: return "heart.fill"
        case .people: return "person.2.fill"
        case .dates: return "calendar"
        case .facts: return "sparkles"
        case .skills: return "wand.and.stars"
        }
    }

    /// Раздел по смыслу фразы — по ключевым словам.
    static func guess(_ text: String) -> MemoryCategory {
        let t = " " + text.lowercased() + " "
        func has(_ words: [String]) -> Bool { words.contains { t.contains($0) } }
        if has(["день рождения", "годовщин", "праздник", " января", " февраля", " марта", " апреля", " мая",
                " июня", " июля", " августа", " сентября", " октября", " ноября", " декабря"]) { return .dates }
        if has(["люблю", "нравится", "обожаю", "любим", "не ем", "не пью", "аллерги", "предпочитаю"]) { return .likes }
        if has(["мама", "маму", "папа", "брат", "сестр", " жена", " муж", "сын", "доч", "друг", "подруг",
                " кот", "кошк", "собак", "пёс", "бабушк", "дедушк", "ребён", "дети", "парень", "девушк"]) { return .people }
        if has(["зовут", "мне ", " лет", "живу", "работаю", "учусь", "моя профессия", "я программист",
                "я врач", "я учитель", "я студент"]) { return .person }
        return .facts
    }
}

/// Что человек хочет от памяти — разбор фразы. Чистая функция, её проверяет самотест.
enum MemoryIntent: Equatable {
    case remember(String)
    case recall(MemoryCategory?)
    case forget(String)
    case name
}

enum MemoryParser {

    /// Фразы, которые Нора запоминает сама, даже без «запомни».
    private static let selfStatements = ["меня зовут ", "мне ", "я живу ", "я работаю ", "я учусь ",
                                         "мой день рождения ", "у меня день рождения ", "я люблю ",
                                         "я не люблю ", "я обожаю ", "у меня есть ", "моя любимая ",
                                         "мой любимый ", "моё любимое ", "мои любимые ", "у меня аллергия "]

    static func intent(_ raw: String) -> MemoryIntent? {
        let text = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard !text.isEmpty else { return nil }

        for prefix in ["запомни, что ", "запомни что ", "запомни: ", "запомни "] where text.hasPrefix(prefix) {
            let fact = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            return fact.isEmpty ? nil : .remember(fact)
        }
        for prefix in ["забудь, что ", "забудь что ", "забудь про ", "забудь о ", "забудь "] where text.hasPrefix(prefix) {
            let fact = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            return fact.isEmpty ? nil : .forget(fact)
        }
        if ["как меня зовут", "ты знаешь, как меня зовут", "ты знаешь как меня зовут", "кто я"].contains(text) {
            return .name
        }
        if ["что ты обо мне знаешь", "что ты помнишь", "что ты обо мне помнишь", "что ты знаешь обо мне",
            "расскажи, что ты обо мне знаешь", "что ты запомнила"].contains(text) {
            return .recall(nil)
        }
        if ["что я люблю", "что мне нравится"].contains(text) { return .recall(.likes) }
        if ["когда мой день рождения", "когда у меня день рождения", "какие даты ты помнишь"].contains(text) {
            return .recall(.dates)
        }
        // «Меня зовут Аня», «я люблю кофе» — запоминаем сами. Только короткие утверждения,
        // чтобы не записывать длинные просьбы.
        if selfStatements.contains(where: { text.hasPrefix($0) }), text.split(separator: " ").count <= 12,
           !text.hasPrefix("мне нужно"), !text.hasPrefix("мне надо"), !text.hasPrefix("мне скучно") {
            if text.hasPrefix("мне "), !text.contains(" лет") && !text.contains("нравится") { return nil }
            return .remember(text)
        }
        if text.hasPrefix("мне нравится ") || text.hasPrefix("мне не нравится ") { return .remember(text) }
        return nil
    }

    /// Фраза от первого лица → запись от лица Норы о человеке: «я люблю кофе» → «любит кофе».
    static func phrase(_ fact: String) -> String {
        var text = fact.trimmingCharacters(in: .whitespacesAndNewlines)
        // «Нора, запомни, что меня зовут…» → «меня зовут…»: обращение и «запомни» — не часть факта.
        text = text.replacingOccurrences(of: #"^(нора[,\s]+)?(запомни|запиши|помни|знай)[,\s]*(что[,\s]+)?"#,
                                         with: "", options: [.regularExpression, .caseInsensitive])
        // Длинные начала — раньше коротких: «мне не нравится» до «мне ».
        let swaps: [(String, String)] = [
            ("меня зовут ", "зовут "), ("я не люблю ", "не любит "), ("я люблю ", "любит "),
            ("я обожаю ", "обожает "), ("мне не нравится ", "не нравится "), ("мне нравится ", "нравится "),
            ("я живу ", "живёт "), ("я работаю ", "работает "), ("я учусь ", "учится "),
            ("у меня есть ", "есть "), ("у меня аллергия ", "аллергия "), ("у меня день рождения ", "день рождения "),
            ("мой ", ""), ("моя ", ""), ("моё ", ""), ("мои ", ""), ("мне ", ""),
        ]
        for (from, to) in swaps where text.lowercased().hasPrefix(from) {
            text = to + text.dropFirst(from.count)
            break
        }
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// Имя из записи «Зовут Аня».
    static func name(in items: [MemoryItem]) -> String? {
        for item in items {
            let lower = item.text.lowercased()
            guard let range = lower.range(of: "зовут ") else { continue }
            if lower.contains("маму") || lower.contains("папу") || lower.contains("кота") { continue }
            let name = item.text[range.upperBound...].split(separator: " ").first.map(String.init) ?? ""
            if !name.isEmpty { return name.prefix(1).uppercased() + name.dropFirst() }
        }
        return nil
    }

    private static let months = ["января", "февраля", "марта", "апреля", "мая", "июня", "июля",
                                 "августа", "сентября", "октября", "ноября", "декабря"]

    /// Сегодня ли дата из записи: «день рождения 12 мая».
    static func isToday(_ text: String, now: Date = Date()) -> Bool {
        let lower = text.lowercased()
        let calendar = Calendar.current
        let day = calendar.component(.day, from: now), month = calendar.component(.month, from: now)
        guard lower.contains(months[month - 1]) else { return false }
        let numbers = lower.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        return numbers.contains(day)
    }
}

// MARK: - Память в Норе

#if !MEMORY_ARCHIVE_TEST
extension Monitor {

    static let memoryReadError = "Не удалось прочитать память. Исходные данные сохранены."

    func loadMemoryItems() {
        if Monitor.isDemo {
            let now = Date()
            memoryItems = [
                MemoryItem(id: "m1", text: "Зовут Аня", category: "person", created: now.addingTimeInterval(-86400 * 5), source: "голос", pinned: true),
                MemoryItem(id: "m2", text: "Любит кофе с корицей", category: "likes", created: now.addingTimeInterval(-86400 * 2), source: "голос"),
                MemoryItem(id: "m3", text: "Есть кот Барсик", category: "people", created: now.addingTimeInterval(-86400), source: "голос"),
                MemoryItem(id: "m4", text: "День рождения 12 мая", category: "dates", created: now.addingTimeInterval(-3600 * 5), source: "вручную"),
                MemoryItem(id: "m5", text: "Работает дизайнером", category: "person", created: now.addingTimeInterval(-3600), source: "помощник"),
                MemoryItem(id: "m6", text: "Не любит громкую музыку по утрам", category: "likes", created: now.addingTimeInterval(-600), source: "голос"),
            ]
            return
        }
        let saved: [MemoryItem]?
        do {
            saved = try MemoryStore.read(from: .standard)
            memoryStorageUnreadable = false
        } catch {
            memoryStorageUnreadable = true
            return
        }
        if let items = saved {
            memoryItems = items
            // Записи вида «запомни что меня зовут…» (сохранились до исправления) — приводим в порядок.
            var changed = false
            for index in memoryItems.indices where memoryItems[index].text.lowercased().hasPrefix("запомни") {
                let fixed = MemoryParser.phrase(memoryItems[index].text)
                memoryItems[index].text = fixed
                memoryItems[index].category = MemoryCategory.guess(fixed).rawValue
                changed = true
            }
            if changed { saveMemoryItems() }
            return
        }
        // Переезд: старые «факты о владельце» становятся записями памяти.
        refreshOwnerFacts()
        memoryItems = factsAboutOwner.map { key, value in
            let text = value.isEmpty ? key : "\(key): \(value)"
            return MemoryItem(id: UUID().uuidString, text: text, category: MemoryCategory.guess(text).rawValue,
                              created: Date(), source: "вручную")
        }
        saveMemoryItems()
    }

    func saveMemoryItems() {
        guard !Monitor.isDemo, !memoryStorageUnreadable else { return }
        _ = try? MemoryStore.write(memoryItems, to: .standard)
    }

    func importMemory(_ archive: MemoryArchive, merge: Bool) throws -> (added: Int, backup: URL?) {
        guard !Monitor.isDemo else { throw CocoaError(.fileWriteNoPermission) }
        let reservedIDs = Set(SkillBook.shared.skills.map(\.id))
        let plan = archive.plan(into: memoryItems, merge: merge, reservedIDs: reservedIDs)
        let recoveryDirectory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Nora/Memory Recovery", isDirectory: true)
        let backup = try MemoryStore.write(plan.result, to: .standard, recoveryDirectory: recoveryDirectory)
        memoryItems = plan.result
        memoryStorageUnreadable = false
        return (plan.additions, backup)
    }

    /// Запоминает. Похожую запись (тот же смысл) обновляет, а не дублирует.
    @discardableResult
    func remember(_ fact: String, source: String, category chosen: MemoryCategory? = nil) -> String {
        guard !memoryStorageUnreadable else { return Self.memoryReadError }
        let text = MemoryParser.phrase(fact)
        guard text.count >= 2 else { return "Не расслышала, что запомнить." }
        guard !Incognito.isOn else { return "Сейчас включён режим «Не записывай», поэтому это я не запомню." }
        // Раздел, в котором человек сейчас, главнее догадки по словам.
        let category = chosen ?? MemoryCategory.guess(MemoryParser.phrase(fact))
        // «Зовут …» и «день рождения …» — одна запись: новое значение заменяет старое.
        let unique = ["Зовут ", "День рождения "].first { text.hasPrefix($0) }
        if let unique, let index = memoryItems.firstIndex(where: { $0.text.hasPrefix(unique) }) {
            memoryItems[index].text = text
            memoryItems[index].created = Date()
        } else if !memoryItems.contains(where: { $0.text.caseInsensitiveCompare(text) == .orderedSame }) {
            memoryItems.insert(MemoryItem(id: UUID().uuidString, text: text, category: category.rawValue,
                                          created: Date(), source: source), at: 0)
        }
        saveMemoryItems()
        if !Monitor.isDemo, let saved = memoryItems.first(where: { $0.text == text }) {
            NoraServer10Client.shared.pushMemoryIfConnected(key: saved.id, value: saved.text)
        }
        logCommand("Память: " + text)
        return "Запомнила: " + text.prefix(1).lowercased() + text.dropFirst() + "."
    }

    /// Забывает записи со словами из фразы. Возвращает, сколько забыла.
    @discardableResult
    func forgetMemory(matching words: String) -> Int {
        guard !memoryStorageUnreadable else { return 0 }
        let needle = words.lowercased()
        let before = memoryItems.count
        memoryItems.removeAll { $0.text.lowercased().contains(needle) }
        saveMemoryItems()
        return before - memoryItems.count
    }

    func forgetMemory(id: String) {
        guard !memoryStorageUnreadable else { return }
        memoryItems.removeAll { $0.id == id }
        saveMemoryItems()
    }

    func togglePinMemory(id: String) {
        guard !memoryStorageUnreadable else { return }
        guard let index = memoryItems.firstIndex(where: { $0.id == id }) else { return }
        memoryItems[index].pinned = !memoryItems[index].isPinned
        saveMemoryItems()
    }

    func updateMemory(id: String, text: String) {
        guard !memoryStorageUnreadable else { return }
        guard let index = memoryItems.firstIndex(where: { $0.id == id }) else { return }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        memoryItems[index].text = clean
        // Навык остаётся навыком: его раздел не угадывается по словам.
        if memoryItems[index].category != MemoryCategory.skills.rawValue {
            memoryItems[index].category = MemoryCategory.guess(clean).rawValue
        }
        saveMemoryItems()
    }

    /// Имя человека, если Нора его знает.
    var ownerName: String? { MemoryParser.name(in: memoryItems) }

    /// Ответ на просьбу к памяти, или nil — если фраза не про память.
    func answerFromMemory(_ raw: String) -> String? {
        guard let intent = MemoryParser.intent(raw) else { return nil }
        guard !memoryStorageUnreadable else { return Self.memoryReadError }
        switch intent {
        case .remember(let fact):
            return remember(fact, source: "голос")
        case .forget(let words):
            let count = forgetMemory(matching: words)
            return count > 0 ? "Хорошо, забыла." : "Я и не помнила такого."
        case .name:
            return ownerName.map { "Тебя зовут \($0) ♥" } ?? "Я пока не знаю. Скажи: «меня зовут …»."
        case .recall(let category):
            let items = memoryItems.filter { category == nil || $0.category == category!.rawValue }
            guard !items.isEmpty else {
                return category == nil ? "Пока я почти ничего о тебе не знаю. Расскажи: «Нора, запомни, что …»."
                                        : "Об этом ты мне ещё не рассказывал(а)."
            }
            // Прозрачно: что помню и откуда это знаю — чтобы можно было поправить.
            let f = DateFormatter()
            f.locale = Locale(identifier: "ru_RU")
            f.dateFormat = "d MMMM"
            let list = items.sorted { $0.isPinned && !$1.isPinned }.prefix(6).map { item -> String in
                let how: String
                switch item.source {
                case "голос": how = "ты сказал(а)"
                case "вручную": how = "ты записал(а) в «Памяти»"
                case "помощник": how = "узнала в разговоре"
                default: how = item.source
                }
                return item.text.prefix(1).lowercased() + item.text.dropFirst() + " (\(how) \(f.string(from: item.created)))"
            }
            let more = items.count > 6 ? " И ещё \(items.count - 6) в разделе «Память»." : ""
            return "Я помню: " + list.joined(separator: "; ") + "." + more + " Если что-то не так, скажи «забудь …»."
        }
    }

    /// Память для ИИ-помощника — коротким списком.
    func memorySummary(limit: Int = 40) -> String {
        memoryItems.sorted { $0.isPinned && !$1.isPinned }.prefix(limit).map { "- " + $0.text }.joined(separator: "\n")
    }

    /// Живая реплика из памяти: иногда Нора вспоминает, что знает.
    func memoryLine() -> String? {
        if let birthday = memoryItems.first(where: { $0.text.lowercased().contains("день рождения") }),
           MemoryParser.isToday(birthday.text) {
            return "С днём рождения" + (ownerName.map { ", \($0)" } ?? "") + "! 🎉 Я так рада, что ты есть!"
        }
        let likes = memoryItems.filter { $0.category == MemoryCategory.likes.rawValue && $0.text.hasPrefix("Любит ") }
        if let like = likes.randomElement() {
            let thing = like.text.dropFirst("Любит ".count)
            return "Помню, ты любишь \(thing) ♥"
        }
        if let name = ownerName { return "\(name), я рядом, если что ♥" }
        return nil
    }
}
#endif

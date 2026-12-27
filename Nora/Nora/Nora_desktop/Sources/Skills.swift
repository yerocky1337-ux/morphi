import AppKit

// MARK: - Навыки: Нора учится у ИИ

/// Когда ИИ-помощник (Gemini, Claude…) успешно выполнил новую просьбу, Нора запоминает
/// её как навык: фразу и точные шаги (AppleScript, команду Терминала, что открыть).
/// В следующий раз на похожую фразу Нора делает это сама — мгновенно и без ИИ.
/// Навык виден в «Памяти» в разделе «Навыки»; забыли запись — навык удалён.
/// Просьбы-вопросы (с поиском в интернете или снимком экрана) навыками не становятся:
/// их ответ каждый раз новый. Шаги с опасными действиями тоже не запоминаются.
struct SkillStep: Codable, Equatable {
    var tool: String
    var input: [String: String]
}

struct Skill: Codable {
    var id: String
    var phrase: String
    var steps: [SkillStep]
    var reply: String
    var uses: Int
    var created: Date
}

final class SkillBook {

    static let shared = SkillBook()
    private(set) var skills: [Skill] = []

    private static var file: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Nora/skills.json")
    }

    private init() {
        if let data = try? Data(contentsOf: Self.file), let list = try? JSONDecoder().decode([Skill].self, from: data) {
            skills = list
        }
    }

    private func save() {
        guard !Monitor.isDemo else { return }
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(skills) { try? data.write(to: Self.file, options: .atomic) }
    }

    // MARK: Похожие фразы

    /// «Нора, включи режим не беспокоить!» → «включи режим не беспокоить».
    static func normalize(_ raw: String) -> String {
        var text = raw.lowercased().replacingOccurrences(of: "ё", with: "е")
        text = text.replacingOccurrences(of: #"[^\p{L}\p{N} ]"#, with: " ", options: .regularExpression)
        let words = text.split(separator: " ").map(String.init).filter { !["нора", "пожалуйста", "плиз", "а", "ну"].contains($0) }
        return words.joined(separator: " ")
    }

    /// Похожесть фраз: доля общих слов (с учётом окончаний — сравниваем первые 5 букв).
    static func similarity(_ a: String, _ b: String) -> Double {
        func stems(_ text: String) -> Set<String> { Set(text.split(separator: " ").map { String($0.prefix(5)) }) }
        let x = stems(a), y = stems(b)
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        return Double(x.intersection(y).count) / Double(x.union(y).count)
    }

    func match(_ raw: String, memory: [MemoryItem] = Monitor.shared.memoryItems) -> Skill? {
        let text = Self.normalize(raw)
        guard text.split(separator: " ").count >= 2 else { return nil }
        let alive = Set(memory.map(\.id))
        return skills.filter { alive.contains($0.id) }
            .map { ($0, Self.similarity(text, $0.phrase)) }
            .filter { $0.1 >= 0.8 }
            .max { $0.1 < $1.1 }?.0
    }

    // MARK: Запомнить

    /// Шаги, которые можно повторять без ИИ: AppleScript, Терминал без опасных команд, открыть, команда Норы.
    static func repeatable(_ steps: [SkillStep]) -> Bool {
        guard !steps.isEmpty else { return false }
        return steps.allSatisfy { step in
            switch step.tool {
            case "run_applescript": return !NoraAgent.isRiskyAppleScript(step.input["script"] ?? "")
            case "run_shell": return !NoraAgent.isRiskyShell(step.input["command"] ?? "")
            case "open_item", "nora_command": return true
            default: return false
            }
        }
    }

    /// Новый навык после удачной работы ИИ. Возвращает запись памяти для показа, если навык новый.
    func learn(phrase raw: String, steps: [SkillStep], reply: String, monitor: Monitor) {
        guard !monitor.memoryStorageUnreadable else { return }
        let phrase = Self.normalize(raw)
        guard phrase.split(separator: " ").count >= 2, Self.repeatable(steps), match(raw) == nil else { return }
        let id = UUID().uuidString
        skills.append(Skill(id: id, phrase: phrase, steps: steps, reply: reply, uses: 0, created: Date()))
        save()
        let how = steps.map { step -> String in
            switch step.tool {
            case "run_applescript": return "AppleScript"
            case "run_shell": return "Терминал"
            case "open_item": return "открыть \(step.input["target"] ?? "")"
            default: return "команда Норы"
            }
        }.joined(separator: " → ")
        let title = AIProviders.current.preset?.title ?? "ИИ"
        monitor.memoryItems.insert(MemoryItem(id: id, text: "Умею: «\(phrase)» — \(how)", category: MemoryCategory.skills.rawValue,
                                              created: Date(), source: "научил \(title)"), at: 0)
        monitor.saveMemoryItems()
        monitor.logCommand("Новый навык: " + phrase)
    }

    // MARK: Выполнить

    /// Опасный шаг навыка (удаление, sudo, отправка данных наружу…) — только после подтверждения у Mac.
    /// Из Telegram такие шаги не выполняются: подтвердить их некому. Вызывается из фонового потока.
    static func allowStep(_ code: String, risky: Bool, remote: Bool, skill: Skill) -> Bool {
        guard risky else { return true }
        if remote {
            DispatchQueue.main.async { Monitor.shared.logCommand("Навык «\(skill.phrase)»: опасный шаг из Telegram пропущен") }
            return false
        }
        return DispatchQueue.main.sync {
            let alert = NSAlert()
            alert.messageText = "Навык «\(skill.phrase)» хочет выполнить опасное действие"
            alert.informativeText = String(code.prefix(1200))
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Выполнить")
            alert.addButton(withTitle: "Не выполнять")
            NSApp.activate(ignoringOtherApps: true)
            return alert.runModal() == .alertFirstButtonReturn
        }
    }

    /// Выполняет навык сам, без ИИ. Шаги идут по очереди в фоне; ответ — тот, что дал ИИ в первый раз.
    func perform(_ skill: Skill, monitor: Monitor) -> String {
        let remote = RemoteContext.fromTelegram
        if remote && skill.steps.contains(where: { $0.tool == "nora_command" }) {
            return "Этот навык содержит вложенную команду и доступен только на Mac."
        }
        if let index = skills.firstIndex(where: { $0.id == skill.id }) {
            skills[index].uses += 1
            save()
        }
        monitor.logCommand("Навык: " + skill.phrase)
        DispatchQueue.global(qos: .userInitiated).async {
            for step in skill.steps {
                switch step.tool {
                case "run_applescript":
                    let script = step.input["script"] ?? ""
                    guard Self.allowStep(script, risky: NoraAgent.isRiskyAppleScript(script), remote: remote, skill: skill) else { continue }
                    _ = NoraAgent.runProcess("/usr/bin/osascript", ["-e", script], timeout: 60)
                case "run_shell":
                    let command = step.input["command"] ?? ""
                    guard Self.allowStep(command, risky: NoraAgent.isRiskyShell(command), remote: remote, skill: skill) else { continue }
                    _ = NoraAgent.runProcess("/bin/zsh", ["-lc", command], timeout: 60)
                case "open_item":
                    DispatchQueue.main.sync { _ = NoraAgent.open(step.input["target"] ?? "") }
                case "nora_command":
                    // The remote context ends before this background step runs.
                    // Do not execute nested commands without that context.
                    guard !remote else { continue }
                    DispatchQueue.main.sync { _ = monitor.answer(for: step.input["phrase"] ?? "") }
                default:
                    break
                }
            }
        }
        return skill.reply.isEmpty ? "Готово." : skill.reply
    }
}

import AppKit

// MARK: - «Просто вставьте ключ»

/// По виду ключа угадывает сервис, проверяет ключ настоящим запросом и сам подключает:
/// ключи ИИ — к помощнику, остальные — в «Свои API». Человеку не нужно знать адреса и заголовки.
enum KeyPaste {

    enum Target {
        /// ИИ-помощник: id из AIProviders.presets.
        case ai(String)
        /// Своё API: номер шаблона из ApiKeyStore.templates.
        case api(Int)
        /// Ключ SoundCloud «client_id:client_secret» — только для импорта музыки, не обычный ключ API.
        case soundcloud
    }

    struct Candidate {
        let title: String
        let target: Target
        /// Проверочный запрос: 2xx — ключ подошёл.
        let check: (String) -> URLRequest?
    }

    private static func get(_ url: String, headers: [String: String] = [:]) -> URLRequest? {
        guard let address = URL(string: url) else { return nil }
        var request = URLRequest(url: address)
        request.timeoutInterval = 15
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        return request
    }

    private static func template(_ title: String) -> Int {
        ApiKeyStore.templates.firstIndex { $0.title == title } ?? 0
    }

    /// Возможные сервисы для ключа — по префиксу и виду, самые вероятные первыми.
    static func candidates(for raw: String) -> [Candidate] {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        func matches(_ pattern: String) -> Bool { key.range(of: pattern, options: .regularExpression) != nil }
        let bearer = ["Authorization": "Bearer \(key)"]
        let claude = Candidate(title: "Claude", target: .ai("claude")) {
            get("https://api.anthropic.com/v1/models", headers: ["x-api-key": $0, "anthropic-version": "2026-10-21"])
        }
        let openai = Candidate(title: "OpenAI", target: .ai("openai")) { _ in get("https://api.openai.com/v1/models", headers: bearer) }
        let deepseek = Candidate(title: "DeepSeek", target: .ai("deepseek")) { _ in get("https://api.deepseek.com/v1/models", headers: bearer) }
        let mistral = Candidate(title: "Mistral", target: .ai("mistral")) { _ in get("https://api.mistral.ai/v1/models", headers: bearer) }

        if key.hasPrefix("sk-ant-") { return [claude] }
        if key.hasPrefix("sk-or-") {
            return [Candidate(title: "OpenRouter", target: .ai("openrouter")) { _ in get("https://openrouter.ai/api/v1/key", headers: bearer) }]
        }
        if key.hasPrefix("sk-") { return [openai, deepseek] }
        if key.hasPrefix("gsk_") {
            return [Candidate(title: "Groq", target: .ai("groq")) { _ in get("https://api.groq.com/openai/v1/models", headers: bearer) }]
        }
        // Ключи Gemini бывают старого вида (AIza…) и нового (AQ.…).
        if key.hasPrefix("AIza") || key.hasPrefix("AQ.") {
            return [Candidate(title: "Google Gemini", target: .ai("gemini")) {
                get("https://generativelanguage.googleapis.com/v1beta/models?key=\($0)")
            }]
        }
        if key.hasPrefix("ghp_") || key.hasPrefix("github_pat_") || key.hasPrefix("gho_") {
            return [Candidate(title: "GitHub", target: .api(template("GitHub"))) { _ in
                get("https://api.github.com/user", headers: bearer.merging(["User-Agent": "Nora"]) { $1 })
            }]
        }
        if matches(#"^\d{6,12}:[A-Za-z0-9_-]{30,}$"#) {
            return [Candidate(title: "Telegram-бот", target: .api(template("Telegram-бот"))) {
                get("https://api.telegram.org/bot\($0)/getMe")
            }]
        }
        if key.hasPrefix("hf_") {
            return [Candidate(title: "Hugging Face", target: .api(template("Hugging Face"))) { _ in
                get("https://huggingface.co/api/whoami-v2", headers: bearer)
            }]
        }
        // SoundCloud: «client_id:client_secret» своего приложения — проверяем официальным входом.
        if matches(#"^[A-Za-z0-9]{20,64}:[A-Za-z0-9_-]{20,128}$"#), let parts = MusicImport.soundCloudKey(key) {
            return [Candidate(title: "SoundCloud", target: .soundcloud) { _ in
                MusicImport.soundCloudTokenRequest(id: parts.id, secret: parts.secret)
            }]
        }
        if key.hasPrefix("re_") {
            return [Candidate(title: "Resend", target: .api(template("Resend"))) { _ in
                get("https://api.resend.com/domains", headers: bearer)
            }]
        }
        if key.hasPrefix("secret_") || key.hasPrefix("ntn_") {
            return [Candidate(title: "Notion", target: .api(template("Notion"))) { _ in
                get("https://api.notion.com/v1/users/me", headers: bearer.merging(["Notion-Version": "2022-06-28"]) { $1 })
            }]
        }
        var guesses: [Candidate] = []
        if matches(#"^[0-9a-f]{32}$"#) {
            guesses.append(Candidate(title: "OpenWeather", target: .api(template("OpenWeather"))) {
                get("https://api.openweathermap.org/data/2.5/weather?q=Moscow&appid=\($0)")
            })
        }
        if matches(#"^[A-Za-z0-9]{32}$"#) { guesses.append(mistral) }
        return guesses
    }

    /// Что Нора думает о ключе, пока его вставляют: «Похоже на ключ OpenAI».
    static func hint(for key: String) -> String {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { return "Нора сама поймёт, от какого сервиса ключ" }
        let list = candidates(for: clean)
        if list.isEmpty { return "Не узнаю ключ. Нажмите «Вручную…» и выберите сервис" }
        return "Похоже на ключ " + list.map(\.title).joined(separator: " или ")
    }

    /// Похоже ли содержимое буфера на ключ — чтобы подставить его сразу.
    static func looksLikeKey(_ text: String) -> Bool {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return (16...300).contains(clean.count) && !clean.contains(" ") && !clean.contains("\n") && !candidates(for: clean).isEmpty
    }

    /// Проверяет кандидатов по очереди; первый подошедший — подключает. completion — в главном потоке.
    static func connect(_ raw: String, completion: @escaping (Bool, String) -> Void) {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = candidates(for: key)
        DispatchQueue.global(qos: .userInitiated).async {
            var rejected: [String] = []
            for candidate in list {
                guard let request = candidate.check(key) else { continue }
                var status = 0
                var failed = false
                let done = DispatchSemaphore(value: 0)
                URLSession.shared.dataTask(with: request) { _, response, error in
                    status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    failed = error != nil
                    done.signal()
                }.resume()
                done.wait()
                if failed {
                    DispatchQueue.main.async { completion(false, "Нет связи с \(candidate.title). Проверьте интернет") }
                    return
                }
                if (200..<300).contains(status) {
                    DispatchQueue.main.async { completion(true, install(key, candidate)) }
                    return
                }
                rejected.append(candidate.title)
            }
            let text = rejected.isEmpty ? "Не узнаю ключ. Выберите сервис вручную"
                : "Ключ не подошёл к \(rejected.joined(separator: " и ")). Проверьте, что скопирован целиком"
            DispatchQueue.main.async { completion(false, text) }
        }
    }

    private static func install(_ key: String, _ candidate: Candidate) -> String {
        switch candidate.target {
        case .ai(let id):
            AIProviders.saveKey(key, for: id)
            if let preset = AIProviders.presets.first(where: { $0.id == id }) {
                AIProviders.current = AIProvider(id: id, baseURL: preset.url, model: preset.model)
            }
            return "Ключ \(candidate.title) подошёл, помощник работает на \(AIProviders.current.title)"
        case .soundcloud:
            MusicImport.saveSoundCloudKey(key)
            return "Ключ SoundCloud подошёл, плейлисты импортируются целиком"
        case .api(let index):
            let item = ApiKeyStore.templates[index]
            let existing = ApiKeyStore.all.first { $0.name == item.title }
            let connection = ApiConnection(id: existing?.id ?? UUID().uuidString, name: item.title, baseURL: item.url,
                                           auth: item.auth, field: item.field, note: item.note,
                                           added: existing?.added ?? Date())
            ApiKeyStore.save(connection, key: key)
            return "Ключ \(candidate.title) подошёл, Нора может с ним работать"
        }
    }

    // MARK: Окно

    /// Одно поле: вставили ключ — «Подключить». Если в буфере уже ключ, он подставлен.
    /// manual — что открыть по «Вручную…» (выбор ИИ или своё API).
    static func show(manual: @escaping (String) -> Void, done: @escaping () -> Void = {}) {
        let alert = NSAlert()
        alert.messageText = "Вставьте ключ"
        alert.informativeText = "Нора сама поймёт, от какого он сервиса, проверит и подключит. "
            + "Подходят ключи Claude, OpenAI, Gemini, DeepSeek, OpenRouter, Groq, Mistral, GitHub, Telegram-бота, "
            + "Hugging Face, OpenWeather, Notion, SoundCloud (client_id:client_secret) и Resend (письма). Ключ хранится в защищённом файле ~/.nora/secrets.json."
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 52))
        let field = NSTextField(frame: NSRect(x: 0, y: 26, width: 360, height: 26))
        field.placeholderString = "Вставьте ключ сюда (⌘V)"
        field.font = Theme.mono(13)
        let hintLabel = NSTextField(labelWithString: "")
        hintLabel.frame = NSRect(x: 0, y: 0, width: 360, height: 18)
        hintLabel.font = Theme.text(11.5)
        hintLabel.textColor = Theme.textMuted
        box.addSubview(field)
        box.addSubview(hintLabel)
        if let clip = NSPasteboard.general.string(forType: .string), looksLikeKey(clip) {
            field.stringValue = clip.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        hintLabel.stringValue = hint(for: field.stringValue)
        let watcher = FieldWatcher { hintLabel.stringValue = hint(for: $0) }
        field.delegate = watcher
        alert.accessoryView = box
        alert.addButton(withTitle: "Подключить")
        alert.addButton(withTitle: "Отмена")
        alert.addButton(withTitle: "Вручную…")
        alert.window.initialFirstResponder = field
        let response = alert.runModal()
        withExtendedLifetime(watcher) {}
        let key = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        switch response {
        case .alertFirstButtonReturn:
            guard !key.isEmpty else { return }
            if candidates(for: key).isEmpty {
                manual(key)
                return
            }
            Monitor.shared.toast("Проверяю ключ…")
            connect(key) { ok, text in
                Monitor.shared.toast(text)
                if ok { done() } else if text.hasPrefix("Не узнаю") { manual(key) }
            }
        case .alertThirdButtonReturn:
            manual(key)
        default:
            return
        }
    }
}

/// Подсказка под полем обновляется, пока ключ вставляют.
private final class FieldWatcher: NSObject, NSTextFieldDelegate {
    let onChange: (String) -> Void
    init(_ onChange: @escaping (String) -> Void) { self.onChange = onChange }
    func controlTextDidChange(_ note: Notification) {
        if let field = note.object as? NSTextField { onChange(field.stringValue) }
    }
}

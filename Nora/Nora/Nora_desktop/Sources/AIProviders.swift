import AppKit

// MARK: - Мозг ИИ-помощника: Claude или любой OpenAI-совместимый сервис

/// Кто разбирает просьбы ИИ-помощника. Claude — через свой API, остальные — через
/// OpenAI-совместимый /chat/completions с вызовом функций (OpenAI, Gemini, DeepSeek,
/// OpenRouter, Groq, Mistral, YandexGPT, локальная модель в Ollama или любой свой адрес).
struct AIProvider: Codable, Equatable {
    var id: String
    var baseURL: String
    var model: String
    /// Своя запись в списке моделей: у каждой может быть свой ключ (несколько ключей одного сервиса).
    var slot: String? = nil
    var usesSharedKeyFallback: Bool? = nil

    var isClaude: Bool { id == "claude" }
    var preset: AIProviders.Preset? { AIProviders.presets.first { $0.id == id } }
    var effectiveModel: String {
        let configured = model.trimmingCharacters(in: .whitespacesAndNewlines)
        return isClaude && configured.isEmpty ? NoraAgent.model : configured
    }
    var modelDisplayName: String {
        if isClaude, effectiveModel == NoraAgent.model { return NoraAgent.modelTitle }
        return effectiveModel.isEmpty ? (preset?.title ?? "Своя модель") : effectiveModel
    }
    var title: String {
        if isClaude { return modelDisplayName }
        return "\(preset?.title ?? "Своя модель") · \(effectiveModel)"
    }
}

enum AIProviders {

    struct Preset {
        let id: String
        let title: String
        let url: String
        let model: String
        /// Заголовок ключа: «Bearer» (почти все) или «Api-Key» (Яндекс).
        let scheme: String
        let needsKey: Bool
        let keyHint: String
        let keysPage: String
    }

    static let presets: [Preset] = [
        Preset(id: "claude", title: "Claude (Anthropic)", url: "https://api.anthropic.com/v1", model: NoraAgent.model,
               scheme: "x-api-key", needsKey: true, keyHint: "sk-ant-…", keysPage: "https://platform.claude.com/settings/keys"),
        Preset(id: "openai", title: "OpenAI", url: "https://api.openai.com/v1", model: "gpt-5",
               scheme: "Bearer", needsKey: true, keyHint: "sk-…", keysPage: "https://platform.openai.com/api-keys"),
        Preset(id: "gemini", title: "Google Gemini", url: "https://generativelanguage.googleapis.com/v1beta/openai",
               model: "gemini-flash-latest", scheme: "Bearer", needsKey: true, keyHint: "AIza… или AQ.…",
               keysPage: "https://aistudio.google.com/apikey"),
        Preset(id: "deepseek", title: "DeepSeek", url: "https://api.deepseek.com/v1", model: "deepseek-chat",
               scheme: "Bearer", needsKey: true, keyHint: "sk-…", keysPage: "https://platform.deepseek.com/api_keys"),
        Preset(id: "openrouter", title: "OpenRouter (сотни моделей)", url: "https://openrouter.ai/api/v1",
               model: "openai/gpt-5", scheme: "Bearer", needsKey: true, keyHint: "sk-or-…",
               keysPage: "https://openrouter.ai/keys"),
        Preset(id: "groq", title: "Groq", url: "https://api.groq.com/openai/v1", model: "llama-3.3-70b-versatile",
               scheme: "Bearer", needsKey: true, keyHint: "gsk_…", keysPage: "https://console.groq.com/keys"),
        Preset(id: "mistral", title: "Mistral", url: "https://api.mistral.ai/v1", model: "mistral-large-latest",
               scheme: "Bearer", needsKey: true, keyHint: "ключ Mistral", keysPage: "https://console.mistral.ai/api-keys"),
        Preset(id: "yandex", title: "YandexGPT", url: "https://ai.api.cloud.yandex.net/v1",
               model: "gpt://<ID каталога>/yandexgpt/latest", scheme: "Api-Key", needsKey: true,
               keyHint: "API-ключ Yandex Cloud", keysPage: "https://console.yandex.cloud/"),
        Preset(id: "ollama", title: "Локальная модель (Ollama)", url: "http://localhost:11434/v1", model: "llama3.1",
               scheme: "Bearer", needsKey: false, keyHint: "ключ не нужен", keysPage: "https://ollama.com/download"),
        Preset(id: "custom", title: "Своё OpenAI-совместимое API", url: "https://", model: "",
               scheme: "Bearer", needsKey: false, keyHint: "ключ, если нужен", keysPage: ""),
    ]

    private static let storeKey = "nora_ai_provider"
    private static let keychain = KeychainStore(service: "Nora Desktop · ИИ")

    static var current: AIProvider {
        get {
            guard let data = UserDefaults.standard.data(forKey: storeKey),
                  let provider = try? JSONDecoder().decode(AIProvider.self, from: data) else {
                return AIProvider(id: "claude", baseURL: presets[0].url, model: NoraAgent.model)
            }
            return provider
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(data, forKey: storeKey) }
        }
    }

    /// Ключ записи: свой, если его вводили для этой записи, иначе общий ключ сервиса.
    static func key(of provider: AIProvider) -> String? {
        if let slot = provider.slot, !Monitor.isDemo, let own = keychain.get("slot." + slot) { return own }
        if provider.usesSharedKeyFallback == false { return nil }
        return key(for: provider.id)
    }

    // MARK: Несколько моделей и ключей

    private static let savedKey = "nora_ai_saved"

    /// Все добавленные модели — между ними можно переключаться в настройках.
    static var saved: [AIProvider] {
        get {
            let stored = UserDefaults.standard.data(forKey: savedKey)
                .flatMap { try? JSONDecoder().decode([AIProvider].self, from: $0) } ?? []
            if stored.isEmpty { return [current] }
            return stored
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(data, forKey: savedKey) }
        }
    }

    /// Подпись записи в списке: сервис и модель, а при нескольких ключах — хвост ключа.
    static func listTitle(_ provider: AIProvider) -> String {
        let tail = key(of: provider).map { " · ключ …" + String($0.suffix(4)) } ?? ""
        return provider.title + tail
    }

    /// Сделать запись текущей.
    static func select(_ provider: AIProvider) {
        current = provider
        Monitor.shared.toast(ready ? "Помощник: \(listTitle(provider))" : "Модель выбрана. Добавьте ключ, чтобы помощник заработал")
    }

    /// Убрать запись из списка (и её собственный ключ). Последнюю не убираем.
    static func remove(_ provider: AIProvider) {
        var list = saved
        guard list.count > 1 else { return }
        list.removeAll { $0 == provider }
        if let slot = provider.slot { keychain.remove("slot." + slot) }
        saved = list
        if current == provider, let first = list.first { current = first }
    }

    /// Добавить запись (adding) или заменить ту, что правили (old).
    private static func upsert(_ provider: AIProvider, replacing old: AIProvider?) {
        var list = saved
        if let old, let index = list.firstIndex(of: old) {
            list[index] = provider
        } else {
            list.append(provider)
        }
        saved = list
    }

    static func key(for id: String) -> String? {
        if id == "claude" { return ClaudeKey.load() }
        if Monitor.isDemo { return nil }
        return keychain.get(id)
    }

    static func saveKey(_ key: String, for id: String) {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if id == "claude" { ClaudeKey.save(clean) } else { keychain.set(clean, for: id) }
    }

    static func removeKey(for id: String) {
        if id == "claude" { ClaudeKey.remove() } else { keychain.remove(id) }
    }

    /// Помощник готов: ключ есть, или выбран сервис без ключа (локальная модель).
    static var ready: Bool { isReady(current) }

    static func isReady(_ provider: AIProvider) -> Bool {
        if key(of: provider) != nil { return true }
        let needs = provider.preset?.needsKey ?? false
        return !needs && !provider.baseURL.isEmpty && !provider.effectiveModel.isEmpty && !Monitor.isDemo
    }

    /// Меньше «размышлений» — быстрее ответ. Gemini и OpenAI по умолчанию долго думают даже над
    /// простым вопросом; низкий уровень отвечает в разы быстрее. Другим сервисам параметр не шлём:
    /// не все его понимают.
    static func quickEffort(_ provider: AIProvider) -> String? {
        if rejectsEffort.contains(provider.effectiveModel) { return nil }
        switch provider.id {
        case "gemini": return "none"   // без «размышлений» — самый быстрый ответ
        case "openai": return "low"
        default: return nil
        }
    }

    /// Модели, которые не приняли reasoning_effort: им параметр больше не шлём.
    static var rejectsEffort: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "nora_ai_no_effort") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "nora_ai_no_effort") }
    }

    // MARK: Окно выбора

    /// Сервис, модель, адрес и ключ. Ключ хранится в связке ключей macOS.
    @MainActor
    static func showSettings(adding: Bool = false, completion: @escaping () -> Void = {}) {
        let alert = NSAlert()
        alert.messageText = adding ? "Ещё одна модель ИИ" : "ИИ-помощник"
        alert.informativeText = "Выберите сервис и модель. Расходы учитываются в вашем аккаунте у сервиса."
        let popup = NSPopUpButton()
        popup.addItems(withTitles: presets.map(\.title))
        popup.setAccessibilityLabel("Сервис ИИ")
        let model = NSComboBox(frame: .zero)
        model.completes = true
        model.numberOfVisibleItems = 12
        configureFormInput(model, name: "Модель", placeholder: "Например, vendor/model")
        let url = NSTextField()
        configureFormInput(url, name: "Базовый адрес API", placeholder: "Например, https://api.example.com/v1")
        let keyField = NSSecureTextField()
        configureFormInput(keyField, name: "API-ключ")
        let folder = NSTextField()
        configureFormInput(folder, name: "ID каталога Яндекс Cloud", placeholder: "ID каталога Яндекс Cloud")
        let state = makeFlowLabel("", font: DesignSystem.Text.caption.font, color: Theme.textMuted)
        let form = NSStackView.vertical(spacing: DesignSystem.Spacing.small, alignment: .leading)
        let width: CGFloat = 360
        form.widthAnchor.constraint(equalToConstant: width).isActive = true

        let previous = current
        func reusableKey(for preset: Preset, address: String) -> String? {
            guard !Monitor.isDemo else { return nil }
            if previous.id == preset.id, AIModelDiscovery.sameOrigin(previous.baseURL, address) {
                return key(of: previous)
            }
            // A key for a saved gateway must not be sent to a different origin.
            guard AIModelDiscovery.sameOrigin(preset.url, address) else { return nil }
            return key(for: preset.id)
        }

        let loader = ModelListLoader(model: model, state: state) {
            guard !Monitor.isDemo, presets.indices.contains(popup.indexOfSelectedItem) else { return nil }
            let preset = presets[popup.indexOfSelectedItem]
            let address = url.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let typed = keyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let credential = typed.isEmpty ? (reusableKey(for: preset, address: address) ?? "") : typed
            return AIModelDiscovery.Connection(provider: preset.id, address: address, key: credential,
                                               scheme: preset.scheme, requiresKey: preset.needsKey, folder: folder.stringValue)
        }
        form.addArrangedSubview(popup)
        for control in [model, url, keyField, folder, loader.button, state] {
            form.addArrangedSubview(control)
            control.widthAnchor.constraint(equalTo: form.widthAnchor).isActive = true
        }
        url.delegate = loader
        keyField.delegate = loader
        folder.delegate = loader

        func fill(_ index: Int) {
            guard presets.indices.contains(index) else { return }
            loader.clear()
            let preset = presets[index]
            let same = preset.id == previous.id
            model.stringValue = same && !adding ? previous.effectiveModel : preset.model
            url.stringValue = preset.id == "claude" ? preset.url : (same ? previous.baseURL : preset.url)
            url.isEditable = preset.id != "claude"
            folder.isHidden = preset.id != "yandex"
            folder.stringValue = same ? (AIModelDiscovery.folderID(in: previous.effectiveModel) ?? "") : ""
            keyField.stringValue = ""
            let has = reusableKey(for: preset, address: url.stringValue) != nil
            keyField.placeholderString = has ? "Сохранённый ключ или новый API-ключ" : preset.keyHint
            state.stringValue = has ? "Для этого адреса есть сохранённый ключ." : (preset.needsKey ? "Введите API-ключ." : "Ключ необязателен.")
            form.setFrameSize(NSSize(width: width, height: form.fittingSize.height))
            alert.layout()
        }
        let index = presets.firstIndex { $0.id == previous.id } ?? 0
        popup.selectItem(at: index)
        fill(index)
        let watcher = PopupWatcher { fill($0) }
        popup.target = watcher
        popup.action = #selector(PopupWatcher.changed(_:))

        form.setFrameSize(NSSize(width: width, height: form.fittingSize.height))
        alert.accessoryView = form
        let save = alert.addButton(withTitle: "Сохранить")
        save.keyEquivalentModifierMask = .command
        alert.addButton(withTitle: "Отмена").keyEquivalent = "\u{1B}"
        alert.addButton(withTitle: "Где взять ключ")
        alert.addButton(withTitle: "Удалить ключ")
        alert.window.initialFirstResponder = keyField
        let response = alert.runModal()
        loader.clear()
        withExtendedLifetime(watcher) {}
        let preset = presets[max(0, popup.indexOfSelectedItem)]
        switch response {
        case .alertFirstButtonReturn:
            let address = url.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = model.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard URL(string: address)?.host != nil, !name.isEmpty else {
                Monitor.shared.toast("Нужны адрес API и название модели")
                return
            }
            let sameConnection = !adding && previous.id == preset.id && AIModelDiscovery.sameOrigin(previous.baseURL, address)
            let slot = (sameConnection ? previous.slot : nil) ?? UUID().uuidString
            let typed = keyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !Monitor.isDemo, let credential = typed.isEmpty ? reusableKey(for: preset, address: address) : typed {
                if !typed.isEmpty, AIModelDiscovery.sameOrigin(preset.url, address), key(for: preset.id) == nil {
                    saveKey(typed, for: preset.id)
                }
                keychain.set(credential, for: "slot." + slot)
            }
            let provider = AIProvider(id: preset.id, baseURL: preset.id == "claude" ? preset.url : address,
                                      model: name, slot: slot, usesSharedKeyFallback: false)
            upsert(provider, replacing: adding ? nil : previous)
            current = provider
            Monitor.shared.toast(ready ? "Помощник: \(current.title)" : "Сохранено. Добавьте ключ, чтобы помощник заработал")
        case .alertThirdButtonReturn:
            if let page = URL(string: preset.keysPage), !preset.keysPage.isEmpty { NSWorkspace.shared.open(page) }
        case NSApplication.ModalResponse(rawValue: NSApplication.ModalResponse.alertThirdButtonReturn.rawValue + 1):
            if !adding, previous.id == preset.id, let slot = previous.slot, keychain.get("slot." + slot) != nil {
                keychain.remove("slot." + slot)
                var cleared = previous
                cleared.usesSharedKeyFallback = false
                upsert(cleared, replacing: previous)
                current = cleared
            } else {
                removeKey(for: preset.id)
            }
            Monitor.shared.toast("Ключ «\(preset.title)» удалён")
        default:
            return
        }
        completion()
    }

    // MARK: OpenAI-совместимый запрос

    /// Переводит разговор из формата Claude (блоки text / tool_use / tool_result) в сообщения OpenAI.
    static func openAIMessages(system: String, messages: [[String: Any]]) -> [[String: Any]] {
        var out: [[String: Any]] = [["role": "system", "content": system]]
        for message in messages {
            let role = message["role"] as? String ?? "user"
            if let text = message["content"] as? String {
                out.append(["role": role, "content": text])
                continue
            }
            let blocks = message["content"] as? [[String: Any]] ?? []
            if role == "assistant" {
                let text = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
                let calls: [[String: Any]] = blocks.filter { $0["type"] as? String == "tool_use" }.map { block in
                    let input = block["input"] ?? [String: Any]()
                    let json = (try? JSONSerialization.data(withJSONObject: input)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                    return ["id": block["id"] as? String ?? "", "type": "function",
                            "function": ["name": block["name"] as? String ?? "", "arguments": json]]
                }
                var item: [String: Any] = ["role": "assistant", "content": text]
                if !calls.isEmpty { item["tool_calls"] = calls }
                out.append(item)
                continue
            }
            // Результаты инструментов: текст — в сообщение tool, снимок экрана — отдельным сообщением с картинкой.
            var images: [String] = []
            for block in blocks {
                guard block["type"] as? String == "tool_result" else {
                    if let text = block["text"] as? String { out.append(["role": "user", "content": text]) }
                    // Картинка из вложений — тем же сообщением с картинкой, что и снимок экрана.
                    if block["type"] as? String == "image", let source = block["source"] as? [String: Any],
                       let data = source["data"] as? String {
                        images.append("data:\(source["media_type"] as? String ?? "image/jpeg");base64,\(data)")
                    }
                    continue
                }
                var text = ""
                if let plain = block["content"] as? String {
                    text = plain
                } else if let parts = block["content"] as? [[String: Any]] {
                    for part in parts {
                        if let t = part["text"] as? String { text += t }
                        if let source = part["source"] as? [String: Any], let data = source["data"] as? String {
                            images.append("data:\(source["media_type"] as? String ?? "image/jpeg");base64,\(data)")
                        }
                    }
                }
                if block["is_error"] as? Bool == true { text = "Ошибка: " + text }
                out.append(["role": "tool", "tool_call_id": block["tool_use_id"] as? String ?? "", "content": text])
            }
            if !images.isEmpty {
                out.append(["role": "user", "content": [["type": "text", "text": "Картинки:"]]
                    + images.map { ["type": "image_url", "image_url": ["url": $0]] }])
            }
        }
        return out
    }

    /// Инструменты Claude → функции OpenAI. Серверный веб-поиск Claude у других сервисов недоступен.
    static func openAITools(_ tools: [[String: Any]]) -> [[String: Any]] {
        tools.compactMap { tool in
            guard let name = tool["name"] as? String, let schema = tool["input_schema"] else { return nil }
            return ["type": "function", "function": ["name": name, "description": tool["description"] as? String ?? "",
                                                     "parameters": schema]]
        }
    }

    /// Ответ OpenAI → ответ в формате Claude: блоки и stop_reason, — чтобы цикл помощника не менялся.
    static func claudeShaped(_ json: [String: Any]) -> [String: Any] {
        let choice = (json["choices"] as? [[String: Any]])?.first ?? [:]
        let message = choice["message"] as? [String: Any] ?? [:]
        var content: [[String: Any]] = []
        if let text = message["content"] as? String, !text.isEmpty { content.append(["type": "text", "text": text]) }
        for call in message["tool_calls"] as? [[String: Any]] ?? [] {
            let function = call["function"] as? [String: Any] ?? [:]
            let arguments = (function["arguments"] as? String).flatMap { $0.data(using: .utf8) }
                .flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? [String: Any]()
            content.append(["type": "tool_use", "id": call["id"] as? String ?? UUID().uuidString,
                            "name": function["name"] as? String ?? "", "input": arguments])
        }
        let finish = choice["finish_reason"] as? String ?? "stop"
        let stop = content.contains { $0["type"] as? String == "tool_use" } ? "tool_use"
            : (finish == "length" ? "max_tokens" : (finish == "content_filter" ? "refusal" : "end_turn"))
        return ["content": content, "stop_reason": stop]
    }
}

/// Смена пункта в окне выбора сервиса заполняет поля.
@MainActor private final class PopupWatcher: NSObject {
    let onChange: (Int) -> Void
    init(_ onChange: @escaping (Int) -> Void) { self.onChange = onChange }
    @objc func changed(_ sender: NSPopUpButton) { onChange(sender.indexOfSelectedItem) }
}

@MainActor
private final class ModelListLoader: NSObject, NSTextFieldDelegate {
    private let model: NSComboBox
    private let state: NSTextField
    private let connection: () -> AIModelDiscovery.Connection?
    private var generation = UUID()
    private var task: Task<Void, Never>?

    lazy var button: NSButton = makePillButton("Загрузить модели", symbol: "arrow.clockwise", height: 30,
                                              target: self, action: #selector(loadModels))

    init(model: NSComboBox, state: NSTextField, connection: @escaping () -> AIModelDiscovery.Connection?) {
        self.model = model
        self.state = state
        self.connection = connection
        super.init()
    }

    func clear() {
        generation = UUID()
        task?.cancel()
        task = nil
        let value = model.stringValue
        model.removeAllItems()
        model.stringValue = value
        button.isEnabled = !Monitor.isDemo
        button.title = "Загрузить модели"
    }

    func controlTextDidChange(_ notification: Notification) {
        clear()
        state.stringValue = ""
    }

    @objc private func loadModels() {
        guard let connection = connection() else { return }
        clear()
        button.isEnabled = false
        button.title = "Загружаю модели…"
        state.stringValue = "Запрашиваю список у сервиса…"
        let request = generation
        task = Task.detached { [weak self] in
            let result: Result<[String], Error>
            do {
                if !connection.key.isEmpty {
                    try AIProviders.validateKeyDestination(URL(string: connection.address),
                        provider: connection.provider, base: connection.address)
                    let endpoint = try AIModelDiscovery.endpoint(for: connection)
                    try AIProviders.validateKeyDestination(endpoint.url, provider: connection.provider, base: connection.address)
                }
                result = .success(try await AIModelDiscovery.models(for: connection))
            }
            catch { result = .failure(error) }
            guard !Task.isCancelled else { return }
            // NSAlert runs its own modal run loop while the list loads.
            RunLoop.main.perform(inModes: [.common, .modalPanel]) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.generation == request else { return }
                    self.task = nil
                    self.button.isEnabled = true
                    self.button.title = "Загрузить модели"
                    switch result {
                    case .success(let models):
                        let value = self.model.stringValue
                        self.model.addItems(withObjectValues: models)
                        self.model.stringValue = value
                        self.state.stringValue = "Выберите модель из списка или введите название."
                    case .failure(let error):
                        self.state.stringValue = error.localizedDescription
                    }
                }
            }
        }
    }
}

// MARK: - Короткий вопрос к ИИ без инструментов

private final class ProviderRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let origin = task.originalRequest?.url, let next = request.url,
              AIModelDiscovery.sameOrigin(origin.absoluteString, next.absoluteString) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

extension AIProviders {
    private static let keyedSession = URLSession(configuration: .ephemeral, delegate: ProviderRedirectPolicy(), delegateQueue: nil)

    fileprivate static func validateKeyDestination(_ url: URL?, provider: String, base: String) throws {
        guard let url, AIModelDiscovery.sameOrigin(base, url.absoluteString),
              ApiKeyHostGuard.isAllowed(url: url, forProvider: provider, customBaseURL: URL(string: base)) else {
            throw AgentError(message: "Ключ не отправлен. Проверьте адрес сервиса и HTTPS. HTTP допустим только на этом компьютере.")
        }
    }

    /// Один запрос — один текстовый ответ (для придумывания фраз). completion — в главном потоке.
    static func complete(_ prompt: String, provider: AIProvider = current,
                         completion: @escaping (Result<String, Error>) -> Void) {
        let key = key(of: provider) ?? ""
        let base = provider.baseURL.hasSuffix("/") ? String(provider.baseURL.dropLast()) : provider.baseURL
        let address = provider.isClaude ? "https://api.anthropic.com/v1/messages" : base + "/chat/completions"
        var request: URLRequest
        do {
            guard let url = URL(string: address) else { throw AgentError(message: "адрес ИИ непонятен") }
            if !key.isEmpty {
                try validateKeyDestination(url, provider: provider.id, base: provider.baseURL)
            }
            request = URLRequest(url: url)
        } catch {
            DispatchQueue.main.async { completion(.failure(error)) }
            return
        }
        let body: [String: Any]
        if provider.isClaude {
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
            var message: [String: Any] = ["model": provider.effectiveModel, "max_tokens": 2000,
                                          "messages": [["role": "user", "content": prompt]]]
            if provider.effectiveModel == NoraAgent.model { message["output_config"] = ["effort": "low"] }
            body = message
        } else {
            if !key.isEmpty { request.setValue("\(provider.preset?.scheme ?? "Bearer") \(key)", forHTTPHeaderField: "Authorization") }
            var plain: [String: Any] = ["model": provider.effectiveModel, "messages": [["role": "user", "content": prompt]]]
            if let effort = quickEffort(provider) { plain["reasoning_effort"] = effort }
            body = plain
        }
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        let session = key.isEmpty ? URLSession.shared : keyedSession
        session.dataTask(with: request) { data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            if error == nil, status == 200, !json.isEmpty, json["error"] == nil {
                var meter = AIUsageMeter()
                meter.capture(json, claude: provider.isClaude)
                meter.record(requestedModel: provider.effectiveModel, service: provider.id)
            }
            let result: Result<String, Error>
            if let error {
                result = .failure(error)
            } else if (300..<400).contains(status), !key.isEmpty {
                result = .failure(AgentError(message: "Сервис перенаправил запрос на другой адрес. Ключ туда не отправлен."))
            } else if status != 200 {
                if status == 400, !provider.isClaude, quickEffort(provider) != nil { rejectsEffort.insert(provider.effectiveModel) }
                let detail = (json["error"] as? [String: Any])?["message"] as? String ?? "код \(status)"
                result = .failure(AgentError(message: detail))
            } else if provider.isClaude {
                let text = (json["content"] as? [[String: Any]] ?? [])
                    .compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined()
                result = .success(text)
            } else {
                let choice = (json["choices"] as? [[String: Any]])?.first
                result = .success((choice?["message"] as? [String: Any])?["content"] as? String ?? "")
            }
            DispatchQueue.main.async { completion(result) }
        }.resume()
    }
}

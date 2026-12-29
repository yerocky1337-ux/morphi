import AppKit
import LocalAuthentication
import Security

// MARK: - Свои API-ключи

/// Подключённое API: адрес, способ передачи ключа и заметка для Норы, что оно умеет.
/// Сам ключ лежит в связке ключей macOS. ИИ-помощник видит только название API,
/// а ключ Нора подставляет сама и только в запросы на адрес этого API.
struct ApiConnection: Codable, Identifiable {
    enum Auth: String, Codable, CaseIterable {
        /// Authorization: Bearer <ключ>
        case bearer
        /// Свой заголовок: X-API-Key: <ключ>
        case header
        /// Параметр в адресе: ?appid=<ключ>
        case query
        /// Ключ внутри адреса: https://api.telegram.org/bot{key}/
        case path

        var title: String {
            switch self {
            case .bearer: return "Заголовок Authorization: Bearer"
            case .header: return "Свой заголовок"
            case .query: return "Параметр в адресе"
            case .path: return "Внутри адреса ({key})"
            }
        }
    }

    var id: String
    var name: String
    var baseURL: String
    var auth: Auth
    /// Имя заголовка или параметра (для .header и .query).
    var field: String
    /// Что умеет API — для помощника: «погода по городу: /weather?q=Москва».
    var note: String
    var added: Date
}

enum ApiKeyStore {
    private static let listKey = "nora_api_connections"
    private static let service = "Nora Desktop · API"

    static var all: [ApiConnection] {
        get {
            guard let data = UserDefaults.standard.data(forKey: listKey),
                  let list = try? JSONDecoder().decode([ApiConnection].self, from: data) else { return [] }
            return list
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(data, forKey: listKey) }
        }
    }

    /// Шаблоны: подставляют адрес и способ передачи ключа.
    static let templates: [(title: String, url: String, auth: ApiConnection.Auth, field: String, note: String)] = [
        ("Своё API", "https://", .bearer, "", ""),
        ("OpenAI-совместимое", "https://api.openai.com/v1", .bearer, "",
         "Чат-модели: POST /chat/completions"),
        ("GitHub", "https://api.github.com", .bearer, "", "Репозитории, задачи: GET /user/repos, /repos/{владелец}/{репо}/issues"),
        ("Telegram-бот", "https://api.telegram.org/bot{key}", .path, "",
         "Сообщения бота: POST /sendMessage (chat_id, text), GET /getUpdates"),
        ("OpenWeather", "https://api.openweathermap.org/data/2.5", .query, "appid",
         "Погода: GET /weather?q=Москва&units=metric&lang=ru"),
        ("Hugging Face", "https://api-inference.huggingface.co", .bearer, "", "Модели: POST /models/{модель}"),
        ("Notion", "https://api.notion.com/v1", .bearer, "", "Страницы и базы: POST /search (нужен заголовок Notion-Version)"),
        ("Resend", "https://api.resend.com", .bearer, "", "Письма: POST /emails (from, to, subject, text)"),
    ]

    // MARK: Ключи в связке

    static func secret(_ id: String) -> String? { KeychainStore(service: service).get(id) }

    static func save(_ connection: ApiConnection, key: String?) {
        if let key, !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            KeychainStore(service: service).set(key.trimmingCharacters(in: .whitespacesAndNewlines), for: connection.id)
        }
        var list = all
        if let index = list.firstIndex(where: { $0.id == connection.id }) { list[index] = connection } else { list.append(connection) }
        all = list
    }

    static func remove(_ id: String) {
        KeychainStore(service: service).remove(id)
        all = all.filter { $0.id != id }
    }

    static func find(_ name: String) -> ApiConnection? {
        let wanted = name.lowercased().trimmingCharacters(in: .whitespaces)
        return all.first { $0.name.lowercased() == wanted }
    }

    /// «••••a1b2» — видно, какой ключ, но не сам ключ.
    static func masked(_ id: String) -> String {
        guard let key = secret(id), key.count > 4 else { return "ключ не задан" }
        return "••••" + key.suffix(4)
    }

    // MARK: Запрос

    struct Response {
        let status: Int
        let body: String
    }

    /// Готовит запрос: адрес API + путь, ключ подставлен по способу подключения.
    /// Путь не может увести на другой сайт — ключ уходит только туда, куда его подключили.
    static func makeRequest(_ connection: ApiConnection, key: String, method: String, path: String,
                            query: [String: String] = [:], body: String? = nil,
                            headers: [String: String] = [:]) throws -> URLRequest {
        var base = connection.baseURL.trimmingCharacters(in: .whitespaces)
        if connection.auth == .path {
            let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
            base = base.replacingOccurrences(of: "{key}", with: key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key)
        }
        guard let baseURL = URL(string: base), let host = baseURL.host else {
            throw AgentError(message: "Адрес API непонятен: \(connection.baseURL)")
        }
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        if trimmed.contains("://") || trimmed.hasPrefix("//") {
            throw AgentError(message: "Нужен путь внутри API (например /weather), а не полный адрес")
        }
        var text = base.hasSuffix("/") ? String(base.dropLast()) : base
        if !trimmed.isEmpty { text += trimmed.hasPrefix("/") ? trimmed : "/" + trimmed }
        guard var parts = URLComponents(string: text) else { throw AgentError(message: "Путь непонятен: \(path)") }
        var items = parts.queryItems ?? []
        items += query.map { URLQueryItem(name: $0.key, value: $0.value) }
        if connection.auth == .query { items.append(URLQueryItem(name: connection.field.isEmpty ? "api_key" : connection.field, value: key)) }
        parts.queryItems = items.isEmpty ? nil : items
        guard let url = parts.url, url.host == host, url.scheme == "https" || url.scheme == "http" else {
            throw AgentError(message: "Запрос уходит не на адрес API, поэтому я его не отправляю")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method.uppercased()
        request.timeoutInterval = 30
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        switch connection.auth {
        case .bearer: request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        case .header: request.setValue(key, forHTTPHeaderField: connection.field.isEmpty ? "X-API-Key" : connection.field)
        case .query, .path: break
        }
        if let body, !body.isEmpty {
            request.httpBody = body.data(using: .utf8)
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                request.setValue(body.hasPrefix("{") || body.hasPrefix("[") ? "application/json" : "application/x-www-form-urlencoded",
                                 forHTTPHeaderField: "Content-Type")
            }
        }
        return request
    }

    /// Блокирует — вызывать в фоне. Ответ — до 20 000 знаков, ключ из него вырезается.
    static func call(_ connection: ApiConnection, method: String = "GET", path: String = "", query: [String: String] = [:],
                     body: String? = nil, headers: [String: String] = [:]) throws -> Response {
        guard let key = secret(connection.id) else { throw AgentError(message: "Для «\(connection.name)» не задан ключ") }
        let request = try makeRequest(connection, key: key, method: method, path: path, query: query, body: body, headers: headers)
        var result: (Data?, URLResponse?, Error?)
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { result = ($0, $1, $2); done.signal() }.resume()
        done.wait()
        if let error = result.2 { throw AgentError(message: "Нет связи с API: \(error.localizedDescription)") }
        let status = (result.1 as? HTTPURLResponse)?.statusCode ?? 0
        var text = result.0.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        text = text.replacingOccurrences(of: key, with: "••••")
        if text.count > 20_000 { text = String(text.prefix(20_000)) + "\n…(обрезано)" }
        return Response(status: status, body: text)
    }

    /// Проверка ключа: запрос к адресу API. 2xx/3xx — подключено, 401/403 — ключ не подошёл.
    static func test(_ connection: ApiConnection, completion: @escaping (String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let text: String
            do {
                let response = try call(connection)
                switch response.status {
                case 200..<400: text = "«\(connection.name)»: подключено (код \(response.status))"
                case 401, 403: text = "«\(connection.name)»: ключ не подошёл (код \(response.status))"
                case 404: text = "«\(connection.name)»: сервер отвечает, ключ принят (по корневому адресу ничего нет)"
                default: text = "«\(connection.name)»: сервер ответил кодом \(response.status)"
                }
            } catch {
                text = "«\(connection.name)»: \(error.localizedDescription)"
            }
            DispatchQueue.main.async { completion(text) }
        }
    }
}

/// Старые записи переносим по одной после проверки чтения из Keychain.
struct KeychainStore {
    let service: String

    private static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".nora/secrets.json")
    }
    private static let lock = NSLock()

    // Called with the storage lock held. Chat and settings can read repeatedly.
    private static var lastReadNotice = Date.distantPast

    private static func reportStorageFailure(_ error: Error, writing: Bool) {
        if !writing {
            let now = Date()
            guard now.timeIntervalSince(lastReadNotice) >= 60 else { return }
            lastReadNotice = now
        }
        let message: String
        if error is DecodingError {
            message = "Файл ключей повреждён. Восстановите его из резервной копии."
        } else if writing {
            message = "Проверьте доступ к связке ключей и файлу переноса."
        } else {
            message = "Проверьте доступ к связке ключей и файлу переноса."
        }
        DispatchQueue.main.async {
            guard let app = NSApp else { return }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = writing ? "Ошибка сохранения ключей" : "Не удалось прочитать ключи"
            alert.informativeText = message
            alert.addButton(withTitle: "Закрыть")
            if let window = app.keyWindow, window.attachedSheet == nil, !window.isSheet {
                alert.beginSheetModal(for: window, completionHandler: nil)
            } else {
                alert.runModal()
            }
        }
    }

    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    private func check(_ status: OSStatus) throws {
        if status != errSecSuccess {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    private func readKey(_ account: String) throws -> Data? {
        var request = query(account)
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = item as? Data else { throw CocoaError(.fileReadCorruptFile) }
        return data
    }

    // Called under lock. Never discard an old entry before a byte-for-byte readback.
    private func store(_ value: String, account: String, legacy: String?, migrating: Bool = false) throws {
        let data = Data(value.utf8)
        var item = query(account)
        let changes = [kSecValueData as String: data]
        // Migration must never replace a newer credential, even across processes.
        let status = migrating ? errSecItemNotFound : SecItemUpdate(item as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            try check(SecItemAdd(item as CFDictionary, nil))
        } else {
            try check(status)
        }
        guard try readKey(account) == data else { throw CocoaError(.fileWriteUnknown) }
        if let legacy {
            try PrivateSecretsFile.update(at: Self.url) { records in
                if records[service]?[account] == legacy { records[service]?[account] = nil }
            }
        }
    }

    func set(_ value: String, for account: String) {
        guard !DeveloperPreview.isEnabled else { return }
        Self.lock.lock(); defer { Self.lock.unlock() }
        do {
            let legacy = try PrivateSecretsFile.read(at: Self.url)[service]?[account]
            try store(value, account: account, legacy: legacy)
        } catch { Self.reportStorageFailure(error, writing: true) }
    }

    func get(_ account: String) -> String? {
        guard !DeveloperPreview.isEnabled else { return nil }
        Self.lock.lock(); defer { Self.lock.unlock() }
        do {
            if let legacy = try PrivateSecretsFile.read(at: Self.url)[service]?[account] {
                if let current = try readKey(account) {
                    return String(data: current, encoding: .utf8)
                }
                try store(legacy, account: account, legacy: legacy, migrating: true)
                return legacy
            }
            return try readKey(account).flatMap { String(data: $0, encoding: .utf8) }
        } catch {
            Self.reportStorageFailure(error, writing: false)
            return nil
        }
    }

    func remove(_ account: String) {
        guard !DeveloperPreview.isEnabled else { return }
        Self.lock.lock(); defer { Self.lock.unlock() }
        do {
            let status = SecItemDelete(query(account) as CFDictionary)
            if status != errSecItemNotFound { try check(status) }
            if try PrivateSecretsFile.read(at: Self.url)[service]?[account] != nil {
                try PrivateSecretsFile.update(at: Self.url) { $0[service]?[account] = nil }
            }
        } catch { Self.reportStorageFailure(error, writing: true) }
    }
}

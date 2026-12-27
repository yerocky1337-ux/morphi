import Foundation

/// Связь с GigaAM — локальным движком распознавания русской речи.
///
/// GigaAM ставится отдельно (GigaAMGUI, `python api.py`) и отвечает по
/// контракту OpenAI Audio API: POST /v1/audio/transcriptions. Нора шлёт
/// записанную фразу (WAV 16 кГц моно) и получает текст. Это второй проход:
/// Apple слушает и даёт черновик, GigaAM перечитывает фразу целиком и точнее
/// разбирает имена, термины и шум. Если сервера нет — тихо остаётся Apple.
enum NoraSTT {

    static let defaultBaseURL = "http://127.0.0.1:8000/v1"

    /// Ключ движка лежит в ~/.nora/secrets.json, рядом с остальными ключами Норы.
    private static var store: KeychainStore { KeychainStore(service: "Nora Desktop · Речь") }
    private static let keyAccount = "gigaam"

    /// Ошибка связи с движком — текст для человека.
    struct Failure: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    struct Answer {
        let text: String
        let seconds: Double?
    }

    // MARK: - Настройки

    /// Применять GigaAM к услышанным фразам. По умолчанию да: движка может
    /// не быть, и тогда это просто не работает, ничего не ломая.
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "nora_stt_gigaam") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "nora_stt_gigaam") }
    }

    static var baseURL: String {
        get { UserDefaults.standard.string(forKey: "nora_stt_url").flatMap { $0.isEmpty ? nil : $0 } ?? defaultBaseURL }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "nora_stt_url") }
    }

    static var apiKey: String {
        get { store.get(keyAccount) ?? "" }
        set {
            let value = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty { store.remove(keyAccount) } else { store.set(value, for: keyAccount) }
        }
    }

    /// Адрес всегда с /v1: так его ждёт OpenAI-совместимый API GigaAMGUI.
    static var normalizedBaseURL: String {
        var text = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        if !text.lowercased().contains("/v1") { text += "/v1" }
        return text
    }

    /// Готов ли движок на этом Mac (для подписей в настройках).
    static var isConfigured: Bool {
        enabled && !apiKey.isEmpty && URL(string: normalizedBaseURL) != nil
    }

    // MARK: - Проверка связи

    /// GET /health — сервер отвечает без ключа.
    static func health(baseURL: String? = nil, completion: @escaping (Result<String, Failure>) -> Void) {
        let raw = baseURL ?? self.baseURL
        var base = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        if !base.lowercased().contains("/v1") { base += "/v1" }
        URLSession.shared.dataTask(with: URLRequest(url: rootURL(base).appendingPathComponent("health"), timeoutInterval: 4)) { data, response, error in
            let answer: Result<String, Failure>
            if let error {
                answer = .failure(Failure(error.localizedDescription))
            } else {
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                answer = (200..<300).contains(status)
                    ? .success(describeHealth(text))
                    : .failure(Failure("сервер ответил кодом \(status)"))
            }
            mainSync { completion(answer) }
        }.resume()
    }

    /// На главный поток — только если уже не на нём. Синхронный возврат
    /// здесь смертельно опасен: проверка ждёт главный поток.
    private static func mainSync(_ work: @escaping () -> Void) {
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    /// «v3.0.2, модель v3_e2e_rnnt загружена» — по JSON /health.
    private static func describeHealth(_ json: String) -> String {
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return "сервер отвечает"
        }
        var parts: [String] = []
        if let version = root["version"] as? String, !version.isEmpty { parts.append("версия \(version)") }
        let asr = root["asr"] as? [String: Any]
        let model = (asr?["model"] as? String) ?? (root["model"] as? String) ?? ""
        if !model.isEmpty { parts.append("модель \(model)") }
        if let loaded = root["model_loaded"] as? Bool {
            parts.append(loaded ? "модель загружена" : "модель ещё не загружена — первая расшифровка будет дольше")
        }
        return parts.isEmpty ? "сервер отвечает" : parts.joined(separator: ", ")
    }

    private static func rootURL(_ base: String) -> URL {
        var text = base
        if let range = text.range(of: "/v1", options: .backwards) { text = String(text[..<range.lowerBound]) }
        if text.hasSuffix("/") { text.removeLast() }
        return URL(string: text) ?? URL(string: "http://127.0.0.1:8000")!
    }

    // MARK: - Расшифровка файла

    /// POST /v1/audio/transcriptions, json. Блокирует — вызывать в фоне.
    static func transcribe(file: URL, completion: @escaping (Result<Answer, Failure>) -> Void) {
        guard let key = apiKey.nilIfEmpty else {
            mainSync { completion(.failure(Failure("не задан ключ GigaAM"))) }
            return
        }
        let base = normalizedBaseURL
        guard let endpoint = URL(string: base + "/audio/transcriptions") else {
            mainSync { completion(.failure(Failure("адрес движка непонятен: \(base)"))) }
            return
        }
        let boundary = "nora-" + UUID().uuidString
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".data(using: .utf8) ?? Data())
        }
        field("model", "whisper-1")           // псевдоним: движок берёт свою модель по умолчанию
        field("response_format", "json")
        field("language", "ru")
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(file.lastPathComponent)\"\r\nContent-Type: audio/wav\r\n\r\n".data(using: .utf8) ?? Data())
        guard let audio = try? Data(contentsOf: file) else {
            mainSync { completion(.failure(Failure("не прочитать запись"))) }
            return
        }
        body.append(audio)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8) ?? Data())

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        URLSession.shared.dataTask(with: request) { data, response, error in
            let answer: Result<Answer, Failure>
            if let error {
                answer = .failure(Failure(error.localizedDescription))
            } else {
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                if (200..<300).contains(status), let parsed = parse(text) {
                    answer = .success(parsed)
                } else {
                    answer = .failure(Failure(errorText(status: status, body: text)))
                }
            }
            mainSync { completion(answer) }
        }.resume()
    }

    private static func parse(_ json: String) -> Answer? {
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = root["text"] as? String else { return nil }
        let seconds = (root["usage"] as? [String: Any])?["seconds"] as? Double
        return Answer(text: text.trimmingCharacters(in: .whitespacesAndNewlines), seconds: seconds)
    }

    /// Текст ошибки движка — конверт OpenAI: {"error": {"message": ...}}.
    private static func errorText(status: Int, body: String) -> String {
        if let data = body.data(using: .utf8),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let error = root["error"] as? [String: Any],
           let message = error["message"] as? String {
            return message + " (код \(status))"
        }
        return "движок ответил кодом \(status)"
    }
}

extension String {
    var nilIfEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

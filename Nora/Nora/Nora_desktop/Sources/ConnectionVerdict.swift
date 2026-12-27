import Foundation

/// Понятный человеку итог проверки подключения: что случилось и что делать.
/// Текст ошибки от сервиса показывается как есть, но рядом — короткий совет.
enum ConnectionVerdict: Equatable {
    case works(milliseconds: Int, withoutKey: Bool)
    case noKey
    case badKey(detail: String?)
    case noAccess(detail: String?)
    case modelMissing(detail: String?)
    case quota(detail: String?)
    case noNetwork(detail: String?)
    case serviceError(detail: String?)
    case badAddress(detail: String?)
    case badAnswer(detail: String?)

    var title: String {
        switch self {
        case .works: return "Подключение работает"
        case .noKey: return "Ключ не введён"
        case .badKey: return "Ключ не принят"
        case .noAccess: return "Нет доступа к сервису"
        case .modelMissing: return "Модель недоступна"
        case .quota: return "Закончилась квота"
        case .noNetwork: return "Нет связи с сервисом"
        case .serviceError: return "Сервис ответил ошибкой"
        case .badAddress: return "Неверный адрес"
        case .badAnswer: return "Ответ не разобрать"
        }
    }

    var advice: String {
        switch self {
        case .works(let milliseconds, let withoutKey):
            let speed = milliseconds < 600 ? "отвечает быстро" : (milliseconds < 2_000 ? "отвечает" : "отвечает медленно")
            return withoutKey ? "Сервис работает без ключа и \(speed)." : "Ключ принят, сервис \(speed)."
        case .noKey:
            return "Вставьте ключ на вкладке «Ключи и модели» или выберите модель без ключа."
        case .badKey:
            return "Проверьте, что скопировали ключ целиком и он относится к этому сервису."
        case .noAccess:
            return "Ключ верный, но у него нет доступа к этой модели или нужен включённый биллинг."
        case .modelMissing:
            return "Такой модели нет в каталоге сервиса — выберите другую из списка."
        case .quota:
            return "Подождите или пополните баланс у провайдера."
        case .noNetwork:
            return "Проверьте интернет, адрес сервиса и фильтр сети — запрос не дошёл."
        case .serviceError:
            return "Это сбой на стороне сервиса; попробуйте позже."
        case .badAddress:
            return "Адрес должен начинаться с https:// и заканчиваться /v1 (или путём к /chat/completions)."
        case .badAnswer:
            return "Сервис ответил не по формату OpenAI; проверьте адрес и модель."
        }
    }

    var isSuccess: Bool {
        if case .works = self { return true }
        return false
    }

    var detail: String? {
        switch self {
        case .works, .noKey: return nil
        case .badKey(let detail), .noAccess(let detail), .modelMissing(let detail),
             .quota(let detail), .noNetwork(let detail), .serviceError(let detail),
             .badAddress(let detail), .badAnswer(let detail):
            let trimmed = (detail ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    /// Классифицирует HTTP-ответ и разобранное тело.
    /// - Parameters:
    ///   - status: HTTP-код, если ответ получен (nil — сеть не ответила).
    ///   - payload: тело ответа.
    ///   - claude: провайдер говорит на языке Claude.
    ///   - transport: текст ошибки сети ниже HTTP-уровня.
    static func classify(status: Int?, payload: Data, claude: Bool, transport: String? = nil) -> ConnectionVerdict {
        if let transport {
            let text = transport.lowercased()
            let addressProblem = text.contains("unsupported url") || text.contains("bad url")
                || text.contains("invalid url") || text.contains("url unsupported")
            if addressProblem { return .badAddress(detail: transport) }
            return .noNetwork(detail: transport)
        }
        guard let status else { return .noNetwork(detail: nil) }
        let message = serverMessage(payload)
        switch status {
        case 200..<300:
            switch AIConnectionProbe.validate(payload, claude: claude) {
            case .valid: return .works(milliseconds: 0, withoutKey: false)
            case .empty: return .badAnswer(detail: message ?? "Пустой ответ")
            case .malformed: return .badAnswer(detail: structuredMessage(payload))
            }
        case 401, 403:
            return looksLikeQuota(status: status, message: message) ? .quota(detail: message) : .badKey(detail: message)
        case 402:
            return .quota(detail: message)
        case 404:
            return .modelMissing(detail: message ?? "404")
        case 400, 422:
            return mentionsModel(message) ? .modelMissing(detail: message) : .serviceError(detail: message ?? "400")
        case 429:
            return looksLikeModel(message) ? .modelMissing(detail: message) : .quota(detail: message)
        case 500..<600:
            return .serviceError(detail: message ?? "\(status)")
        default:
            return mentionsModel(message) ? .modelMissing(detail: message) : .serviceError(detail: message ?? "\(status)")
        }
    }

    /// Переводит сетевую ошибку Nora в понятный итог, не теряя текст сервиса.
    static func from(_ failure: AITextStream.Failure) -> ConnectionVerdict {
        switch failure {
        case .address: return .badAddress(detail: nil)
        case .key: return .badKey(detail: nil)
        case .forbidden: return .noAccess(detail: nil)
        case let .model(name): return .modelMissing(detail: name)
        case let .rateLimit(delay):
            return .quota(detail: delay.map { "Повторить через \(Int(ceil(min($0, 86_400)))) с" })
        case let .server(status): return .serviceError(detail: "HTTP \(status)")
        case let .http(status):
            return .serviceError(detail: "HTTP \(status)")
        case let .timeout(receiving: receiving): return .noNetwork(detail: receiving ? "Ответ оборвался" : "Нет ответа за 30 с")
        case let .network(code): return .noNetwork(detail: "Код сети \(code)")
        case .invalid: return .badAnswer(detail: nil)
        case .empty: return .badAnswer(detail: "Пустой ответ")
        case .interrupted: return .badAnswer(detail: "Ответ оборвался")
        }
    }

    /// Дополнительно помечает успешный ответ временем и тем, был ли ключ.
    func withTiming(milliseconds: Int, withoutKey: Bool) -> ConnectionVerdict {
        guard case .works = self else { return self }
        return .works(milliseconds: milliseconds, withoutKey: withoutKey)
    }

    /// Текст ответа сервиса с ошибкой, человеческим языком: строка, если она есть.
    /// Текст сервиса, только если тело разобралось как JSON: сырой обрывок тела
    /// повторять в подсказке бессмысленно, он уже показан рядом.
    static func structuredMessage(_ payload: Data) -> String? {
        guard (try? JSONSerialization.jsonObject(with: payload)) != nil else { return nil }
        return serverMessage(payload)
    }

    static func serverMessage(_ payload: Data) -> String? {
        guard let json = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any] else {
            let text = String(data: payload.prefix(400), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return text.isEmpty || text.hasPrefix("<") ? nil : text
        }
        if let error = json["error"] {
            if let dictionary = error as? [String: Any] {
                if let message = (dictionary["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !message.isEmpty { return message }
                if let code = dictionary["code"] { return "\(code)" }
            }
            if let text = (error as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty { return text }
        }
        if let message = (json["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !message.isEmpty {
            return message
        }
        return nil
    }

    private static func mentionsModel(_ message: String?) -> Bool {
        guard let message = message?.lowercased() else { return false }
        return message.contains("model") || message.contains("модел")
    }

    private static func looksLikeModel(_ message: String?) -> Bool {
        guard let message = message?.lowercased() else { return false }
        return message.contains("model") || message.contains("not found") || message.contains("unsupported")
    }

    private static func looksLikeQuota(status: Int, message: String?) -> Bool {
        if status == 402 { return true }
        guard let message = message?.lowercased() else { return false }
        return message.contains("quota") || message.contains("billing") || message.contains("insufficient")
            || message.contains("credit") || message.contains("payment") || message.contains("balance")
            || message.contains("лимит") || message.contains("баланс")
    }

    /// Полная строка для строки состояния в настройках: заголовок или причина и совет.
    var summary: String {
        if let detail { return "\(title): \(detail)" }
        return isSuccess ? advice : title
    }
}

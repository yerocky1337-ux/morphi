import Foundation
import os

enum AITextStream {
    private static let log = Logger(subsystem: "ru.nora.desktop", category: "AITransport")
    private static let idleLimit: TimeInterval = 30
    private static let totalLimit: TimeInterval = 240

    enum Effort: String, CaseIterable {
        case automatic, low, medium, high

        var title: String {
            switch self {
            case .automatic: return "Авто"
            case .low: return "Низкая"
            case .medium: return "Средняя"
            case .high: return "Высокая"
            }
        }

        static func supports(_ provider: AIProvider) -> Bool {
            let model = provider.effectiveModel
            return !AIProviders.rejectsEffort.contains(model) && ["claude", "openai", "gemini"].contains(provider.id)
        }
    }

    enum Failure: LocalizedError {
        case address, key, forbidden, model(String), rateLimit(TimeInterval?), server(Int), http(Int)
        case timeout(receiving: Bool), network(Int), invalid, empty, interrupted

        var errorDescription: String? {
            switch self {
            case .address: return "Проверьте базовый адрес API в настройках ИИ. Для API с ключом нужен HTTPS."
            case .key: return "Сервис отклонил API-ключ. Проверьте ключ в настройках ИИ."
            case .forbidden: return "Сервис запретил доступ. Проверьте права ключа и доступ к модели."
            case let .model(name): return "Модель или API не найдены. Проверьте имя «\(name)» и базовый адрес в настройках ИИ."
            case let .rateLimit(delay):
                if let delay { return "Сервис ограничил запросы. Повторите через \(Int(ceil(min(delay, 86_400)))) с." }
                return "Сервис ограничил запросы. Подождите немного и повторите."
            case let .server(status): return "Сервис ИИ временно недоступен (HTTP \(status)). Повторите запрос позже."
            case let .http(status): return "Сервис отклонил запрос (HTTP \(status)). Проверьте адрес и модель в настройках ИИ."
            case let .timeout(receiving):
                return receiving
                    ? "Передача ответа остановилась или истёк общий лимит. Можно повторить запрос."
                    : "Сервер не прислал первые данные за 30 с. Проверьте соединение или повторите запрос."
            case .network: return "Не удалось связаться с сервисом. Проверьте сеть и базовый адрес API."
            case .invalid: return "Сервис вернул неожиданный формат ответа. Проверьте базовый адрес и модель."
            case .empty: return "Модель вернула пустой ответ. Повторите запрос или выберите другую модель."
            case .interrupted: return "Поток ответа прервался. Полученная часть сохранена."
            }
        }

        var retryDelay: TimeInterval? {
            switch self {
            case let .rateLimit(delay): return max(2, delay ?? 2)
            case .server, .timeout: return 2
            case let .network(code):
                let transient = [NSURLErrorTimedOut, NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost,
                                 NSURLErrorNetworkConnectionLost, NSURLErrorDNSLookupFailed, NSURLErrorNotConnectedToInternet]
                return transient.contains(code) ? 2 : nil
            default: return nil
            }
        }

        var code: String {
            switch self {
            case .address: return "invalid_endpoint"
            case .key: return "http_401"
            case .forbidden: return "http_403"
            case .model: return "http_404"
            case .rateLimit: return "http_429"
            case let .server(status), let .http(status): return "http_\(status)"
            case let .timeout(receiving): return receiving ? "idle_or_total_timeout" : "first_byte_timeout"
            case let .network(code): return "network_\(code)"
            case .invalid: return "invalid_response"
            case .empty: return "empty_response"
            case .interrupted: return "incomplete_stream"
            }
        }
    }

    struct Result {
        let text: String
        let seconds: TimeInterval
    }

    struct Events {
        let claude: Bool
        private(set) var done = false
        private var data: [String] = []
        private(set) var meter = AIUsageMeter()
        private(set) var receivedResponse = false

        init(claude: Bool) { self.claude = claude }

        mutating func read(_ line: String) throws -> String? {
            if line.hasPrefix("data:") {
                let payload = line.dropFirst(5)
                data.append(String(payload.first == " " ? payload.dropFirst() : payload))
                return nil
            }
            guard line.isEmpty, !data.isEmpty else { return nil }
            let payload = data.joined(separator: "\n")
            data.removeAll(keepingCapacity: true)
            if payload == "[DONE]" { done = true; return nil }
            guard let event = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any] else {
                throw Failure.invalid
            }
            if event["error"] != nil || event["type"] as? String == "error" { throw Failure.interrupted }
            if claude {
                switch event["type"] as? String {
                case "message_start":
                    receivedResponse = true
                    if let message = event["message"] as? [String: Any] { meter.capture(message, claude: true) }
                case "message_delta":
                    receivedResponse = true
                    meter.capture(event, claude: true)
                case "message_stop":
                    done = true
                default:
                    break
                }
                let delta = event["delta"] as? [String: Any]
                if delta?["type"] as? String == "text_delta" { return delta?["text"] as? String }
                return nil
            }
            let choice = (event["choices"] as? [[String: Any]])?.first
            if choice != nil || event["usage"] is [String: Any] {
                receivedResponse = true
                meter.capture(event, claude: false)
            }
            if choice?["finish_reason"] is String { done = true }
            return (choice?["delta"] as? [String: Any])?["content"] as? String
        }
    }

    static func endpoint(provider: AIProvider, key: String) throws -> URL {
        let raw = provider.isClaude ? "https://api.anthropic.com/v1/messages" : provider.baseURL
        guard var parts = URLComponents(string: raw), let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.fragment == nil, parts.query == nil else {
            throw Failure.address
        }
        let local = ["localhost", "127.0.0.1", "[::1]"].contains(host.lowercased())
        guard parts.scheme == "https" || (parts.scheme == "http" && (key.isEmpty || local)) else {
            throw Failure.address
        }
        if !provider.isClaude {
            let path = parts.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            parts.percentEncodedPath = (path.isEmpty ? "" : "/" + path) + "/chat/completions"
        }
        guard let url = parts.url else { throw Failure.address }
        return url
    }

    static func request(provider: AIProvider, key: String, system: String, content: Any,
                        probe: Bool = false, effort: Effort = .automatic) throws -> URLRequest {
        let model = provider.effectiveModel
        guard !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure.model(model) }
        let url = try endpoint(provider: provider, key: key)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = idleLimit
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(probe ? "application/json" : "text/event-stream", forHTTPHeaderField: "Accept")
        var body: [String: Any] = ["model": model, "stream": !probe]
        if provider.isClaude {
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            body["system"] = system
            body["messages"] = [["role": "user", "content": content]]
            body["max_tokens"] = probe ? 5 : 8_192
            if !probe, effort != .automatic, Effort.supports(provider) {
                body["output_config"] = ["effort": effort.rawValue]
            }
        } else {
            if !key.isEmpty {
                request.setValue("\(provider.preset?.scheme ?? "Bearer") \(key)", forHTTPHeaderField: "Authorization")
            }
            body["messages"] = AIProviders.openAIMessages(system: system, messages: [["role": "user", "content": content]])
            body[provider.id == "openai" ? "max_completion_tokens" : "max_tokens"] = probe ? 5 : 8_192
            let explicit = !probe && effort != .automatic && Effort.supports(provider) ? effort.rawValue : nil
            if let value = explicit ?? AIProviders.quickEffort(provider) { body["reasoning_effort"] = value }
            if !probe, provider.id == "openai", url.host?.lowercased() == "api.openai.com" {
                body["stream_options"] = ["include_usage": true]
            }
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    static func run(provider: AIProvider, key: String, system: String, content: Any,
                    probe: Bool = false, effort: Effort = .automatic, onText: @MainActor (String) -> Void = { _ in }) async throws -> Result {
        var request: URLRequest
        do {
            request = try Self.request(provider: provider, key: key, system: system, content: content, probe: probe, effort: effort)
        } catch let failure as Failure {
            log.info("request_rejected reason=\(failure.code, privacy: .public)")
            throw failure
        }
        let start = ProcessInfo.processInfo.systemUptime
        for attempt in 1...2 {
            try Task.checkCancellation()
            let remaining = totalLimit - (ProcessInfo.processInfo.systemUptime - start)
            guard remaining > 0 else { throw Failure.timeout(receiving: true) }
            var delivered = false
            do {
                let text = try await receive(request, provider: provider, probe: probe, attempt: attempt, budget: remaining) { partial in
                    delivered = true
                    await onText(partial)
                }
                return Result(text: text, seconds: ProcessInfo.processInfo.systemUptime - start)
            } catch let failure as Failure {
                if case .http(400) = failure, !probe, attempt == 1, !delivered,
                   AIProviders.quickEffort(provider) != nil || effort != .automatic && Effort.supports(provider) {
                    AIProviders.rejectsEffort.insert(provider.effectiveModel)
                    request = try Self.request(provider: provider, key: key, system: system, content: content)
                    continue
                }
                guard !probe, !delivered, attempt == 1, let delay = failure.retryDelay, delay < remaining, delay <= 30 else { throw failure }
                log.info("retry attempt=2 delay_s=\(delay, privacy: .public) reason=\(failure.code, privacy: .public)")
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
        }
        throw Failure.invalid
    }

    private static func receive(_ request: URLRequest, provider: AIProvider, probe: Bool, attempt: Int,
                                budget: TimeInterval, onText: (String) async -> Void) async throws -> String {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = idleLimit
        config.timeoutIntervalForResource = budget
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let start = ProcessInfo.processInfo.systemUptime
        var firstByte: TimeInterval?
        var status = 0
        var size = 0
        var outcome = "ok"
        var events = Events(claude: provider.isClaude)
        var completedResponse: AIUsageMeter?
        log.info("send stream=\(!probe, privacy: .public) attempt=\(attempt, privacy: .public)")
        defer {
            if !probe, (200..<300).contains(status) {
                let model = provider.effectiveModel
                if let completedResponse {
                    completedResponse.record(requestedModel: model, service: provider.id)
                } else if events.receivedResponse {
                    events.meter.record(requestedModel: model, service: provider.id, complete: events.done)
                }
            }
            let elapsed = Int((ProcessInfo.processInfo.systemUptime - start) * 1_000)
            log.info("finish status=\(status, privacy: .public) bytes=\(size, privacy: .public) elapsed_ms=\(elapsed, privacy: .public) reason=\(outcome, privacy: .public)")
        }
        var text = ""
        var deliveredBytes = 0
        do {
            let (bytes, reply) = try await session.bytes(for: request)
            guard let response = reply as? HTTPURLResponse else { throw Failure.invalid }
            status = response.statusCode
            guard (200..<300).contains(status) else { throw httpFailure(response, model: provider.effectiveModel) }
            let streamed = !probe && response.mimeType == "text/event-stream"
            var payload = Data()
            var line = Data()
            var lastDelivery = start
            for try await byte in bytes {
                if firstByte == nil {
                    firstByte = ProcessInfo.processInfo.systemUptime
                    let delay = Int(((firstByte ?? start) - start) * 1_000)
                    log.info("first_byte status=\(status, privacy: .public) elapsed_ms=\(delay, privacy: .public)")
                }
                size += 1
                guard size <= 8 * 1024 * 1024 else { throw Failure.invalid }
                if !streamed { payload.append(byte); continue }
                if byte != 10 { line.append(byte); continue }
                if line.last == 13 { line.removeLast() }
                let value = String(decoding: line, as: UTF8.self)
                line.removeAll(keepingCapacity: true)
                if let delta = try events.read(value), !delta.isEmpty {
                    let first = text.isEmpty
                    text += delta
                    let now = ProcessInfo.processInfo.systemUptime
                    if first || now - lastDelivery >= 0.20 {
                        await onText(text)
                        deliveredBytes = text.utf8.count
                        lastDelivery = now
                    }
                }
                if events.done && provider.isClaude { break }
                if value == "data: [DONE]" {
                    _ = try events.read("")
                    break
                }
            }
            if streamed {
                if !line.isEmpty, let delta = try events.read(String(decoding: line, as: UTF8.self)) { text += delta }
                if let delta = try events.read("") { text += delta }
                if text.utf8.count > deliveredBytes {
                    await onText(text)
                    deliveredBytes = text.utf8.count
                }
                guard events.done else { throw Failure.interrupted }
            } else {
                if probe {
                    switch AIConnectionProbe.validate(payload, claude: provider.isClaude) {
                    case .valid: return ""
                    case .empty: throw Failure.empty
                    case .malformed: throw Failure.invalid
                    }
                }
                guard let json = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any],
                      json["error"] == nil else { throw Failure.invalid }
                var meter = AIUsageMeter()
                meter.capture(json, claude: provider.isClaude)
                completedResponse = meter
                text = ((provider.isClaude ? json : AIProviders.claudeShaped(json))["content"] as? [[String: Any]] ?? [])
                    .filter { $0["type"] as? String == "text" }
                    .compactMap { $0["text"] as? String }.joined()
            }
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure.empty }
            return text
        } catch {
            if text.utf8.count > deliveredBytes { await onText(text) }
            if Task.isCancelled || (error as? URLError)?.code == .cancelled {
                outcome = "cancelled"
                throw CancellationError()
            }
            let failure = (error as? Failure) ?? ((error as? URLError)?.code == .timedOut
                ? .timeout(receiving: firstByte != nil)
                : .network((error as NSError).code))
            outcome = failure.code
            throw failure
        }
    }

    static func httpFailure(_ response: HTTPURLResponse, model: String) -> Failure {
        switch response.statusCode {
        case 401: return .key
        case 403: return .forbidden
        case 404: return .model(model)
        case 429:
            let value = response.value(forHTTPHeaderField: "Retry-After")
            var seconds = value.flatMap(Double.init).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            if seconds == nil, let value {
                let date = DateFormatter()
                date.locale = Locale(identifier: "en_US_POSIX")
                date.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
                seconds = date.date(from: value).map { max(0, $0.timeIntervalSinceNow) }
            }
            return .rateLimit(seconds)
        case 500...599: return .server(response.statusCode)
        default: return .http(response.statusCode)
        }
    }

    final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}

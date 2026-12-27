import Foundation

enum AIModelDiscovery {
    struct Connection: Sendable {
        let provider: String
        let address: String
        let key: String
        let scheme: String
        let requiresKey: Bool
        var folder = ""
    }

    enum Failure: LocalizedError {
        case address, key, folder, authorization, unsupported, network, invalidResponse, empty, status(Int)

        var errorDescription: String? {
            switch self {
            case .address: return "Проверьте базовый адрес API. Для удалённого API с ключом нужен HTTPS."
            case .key: return "Для списка моделей нужен API-ключ."
            case .folder: return "Введите ID каталога Яндекс Cloud."
            case .authorization: return "API отклонил ключ или у ключа нет доступа к списку моделей."
            case .unsupported: return "API не предоставил список. Укажите модель вручную."
            case .network: return "Сервис не ответил. Проверьте адрес и соединение."
            case .invalidResponse: return "Сервис вернул неожиданный формат. Укажите модель вручную."
            case .empty: return "Сервис не вернул модели для чата. Укажите модель вручную."
            case .status(let code): return "Не удалось загрузить список моделей (HTTP \(code))."
            }
        }
    }

    struct Page: Decodable, Sendable {
        struct Model: Decodable, Sendable {
            struct Capabilities: Decodable, Sendable {
                let completion_chat: Bool?
            }
            struct Architecture: Decodable, Sendable {
                let output_modalities: [String]?
            }

            let id: String
            let capabilities: Capabilities?
            let architecture: Architecture?
            let output_modalities: [String]?
            let archived: Bool?
            let lifecycle: String?
        }

        let data: [Model]
        let has_more: Bool?
        let last_id: String?
        let total: Int?
    }

    struct Endpoint: Sendable {
        enum Paging: Sendable { case singlePage, cursor, offset }
        static let pageSize = 100

        let url: URL
        let headers: [String: String]
        let provider: String
        let paging: Paging

        func request(after cursor: String? = nil, offset: Int = 0) -> URLRequest {
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) ?? URLComponents()
            switch paging {
            case .singlePage:
                break
            case .cursor:
                var query = [URLQueryItem(name: "limit", value: String(Self.pageSize))]
                if let cursor { query.append(URLQueryItem(name: "after_id", value: cursor)) }
                parts.queryItems = query
            case .offset:
                parts.queryItems = [URLQueryItem(name: "output_modalities", value: "text"),
                                    URLQueryItem(name: "limit", value: String(Self.pageSize)),
                                    URLQueryItem(name: "offset", value: String(offset))]
            }
            var request = URLRequest(url: parts.scheme == nil ? url : (parts.url ?? url), timeoutInterval: 12)
            request.httpMethod = "GET"
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
            return request
        }
    }

    private static let loopback = ["localhost", "127.0.0.1", "::1", "[::1]"]

    private static func baseComponents(_ address: String) -> URLComponents? {
        let clean = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: clean), let scheme = parts.scheme?.lowercased(),
              let host = parts.host, !host.isEmpty, ["https", "http"].contains(scheme),
              parts.user == nil, parts.password == nil, parts.fragment == nil, parts.query == nil else { return nil }
        return parts
    }

    static func sameOrigin(_ first: String, _ second: String) -> Bool {
        guard let lhs = baseComponents(first), let rhs = baseComponents(second),
              let scheme = lhs.scheme?.lowercased(), scheme == rhs.scheme?.lowercased() else { return false }
        let defaultPort = scheme == "https" ? 443 : 80
        return lhs.host?.lowercased() == rhs.host?.lowercased() && (lhs.port ?? defaultPort) == (rhs.port ?? defaultPort)
    }

    static func folderID(in model: String) -> String? {
        guard let uri = URLComponents(string: model), uri.scheme == "gpt", let host = uri.host,
              !host.isEmpty, host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return nil }
        return host
    }

    static func endpoint(for connection: Connection) throws -> Endpoint {
        guard var parts = baseComponents(connection.address), let host = parts.host?.lowercased(),
              let scheme = parts.scheme?.lowercased() else { throw Failure.address }
        let key = connection.key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.contains(where: { $0.isNewline }), !connection.requiresKey || !key.isEmpty else { throw Failure.key }
        guard scheme == "https" || key.isEmpty || loopback.contains(host) else { throw Failure.address }
        let path = parts.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let base = path.isEmpty ? "" : "/" + path
        parts.percentEncodedPath = base + "/models"
        var paging = Endpoint.Paging.singlePage
        var headers = key.isEmpty ? [:] : ["Authorization": connection.scheme + " " + key]

        switch connection.provider {
        case "claude":
            guard sameOrigin(connection.address, "https://api.anthropic.com/v1") else { throw Failure.address }
            parts.percentEncodedPath = "/v1/models"
            headers = ["x-api-key": key, "anthropic-version": "2026-10-21"]
            paging = .cursor
        case "deepseek" where host == "api.deepseek.com" && (base.isEmpty || base == "/v1"):
            parts.percentEncodedPath = "/models"
        case "openrouter" where ["openrouter.ai", "eu.openrouter.ai"].contains(host) && base == "/api/v1":
            parts.percentEncodedPath = base + "/models/user"
            paging = .offset
        case "yandex" where ["ai.api.cloud.yandex.net", "llm.api.cloud.yandex.net"].contains(host) && base == "/v1":
            let folder = connection.folder.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !folder.isEmpty, folder.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else {
                throw Failure.folder
            }
            guard scheme == "https", parts.port == nil || parts.port == 443 else { throw Failure.address }
            parts.host = "ai.api.cloud.yandex.net"
            headers["x-project"] = folder
        default:
            break
        }

        guard let url = parts.url else { throw Failure.address }
        return Endpoint(url: url, headers: headers, provider: connection.provider, paging: paging)
    }

    static func page(from payload: Data, status: Int) throws -> Page {
        switch status {
        case 200...299:
            guard let page = try? JSONDecoder().decode(Page.self, from: payload) else { throw Failure.invalidResponse }
            return page
        case 401, 403: throw Failure.authorization
        case 404, 405, 501: throw Failure.unsupported
        default: throw Failure.status(status)
        }
    }

    static func chatModelIDs(in page: Page, provider: String) -> [String] {
        page.data.compactMap { model in
            guard model.archived != true, model.lifecycle != "retired", model.capabilities?.completion_chat != false else { return nil }
            let outputs = model.output_modalities ?? model.architecture?.output_modalities
            if let outputs, !outputs.isEmpty, !outputs.contains("text") { return nil }
            var id = model.id.trimmingCharacters(in: .whitespacesAndNewlines)
            if provider == "gemini", id.hasPrefix("models/") { id.removeFirst("models/".count) }
            guard !id.isEmpty, id.utf8.count <= 512, id.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
            if provider == "yandex", !id.hasPrefix("gpt://") { return nil }
            let name = id.lowercased().split(separator: "/").last.map(String.init) ?? id.lowercased()
            let prefixes = ["text-embedding-", "text-moderation-", "omni-moderation-", "dall-e-", "gpt-image-",
                            "tts-", "whisper", "imagen-", "veo-", "voxtral-", "nomic-embed-", "mxbai-embed-"]
            let fragments = ["-realtime", "-transcribe", "-tts", "prompt-guard-"]
            if prefixes.contains(where: name.hasPrefix) || fragments.contains(where: { name.contains($0) }) { return nil }
            return id
        }
    }

    static func models(for connection: Connection) async throws -> [String] {
        let endpoint = try endpoint(for: connection)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 35
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var cursor: String?
        var offset = 0
        var seen = Set<String>()
        var modelIDs: [String] = []
        // Limit pagination when an API ignores a cursor or keeps adding more results.
        for _ in 0..<20 {
            try Task.checkCancellation()
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: endpoint.request(after: cursor, offset: offset))
            } catch {
                try Task.checkCancellation()
                throw Failure.network
            }
            guard let http = response as? HTTPURLResponse else { throw Failure.invalidResponse }
            let page = try page(from: data, status: http.statusCode)
            let firstNewModel = modelIDs.count
            for model in chatModelIDs(in: page, provider: endpoint.provider) where seen.insert(model).inserted {
                modelIDs.append(model)
            }
            switch endpoint.paging {
            case .cursor:
                if page.has_more == true, let next = page.last_id, next != cursor {
                    cursor = next
                    continue
                }
            case .offset:
                offset += page.data.count
                if modelIDs.count > firstNewModel, page.data.count >= Endpoint.pageSize, offset < (page.total ?? Int.max) {
                    continue
                }
            case .singlePage:
                break
            }
            break
        }
        guard !modelIDs.isEmpty else { throw Failure.empty }
        return modelIDs
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}

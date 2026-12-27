import Foundation

/// Desktop only talks to mini_Nora. The HA token and the access tier stay on the server.
struct HomeConnection: Codable, Equatable, Sendable {
    let origin: URL
    private let homeToken: String
    private let serverToken: String

    static func validate(_ raw: String) -> URL? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.contains("\\"),
              let components = URLComponents(string: value),
              let host = components.host?.lowercased(), !host.isEmpty,
              let scheme = components.scheme?.lowercased(),
              components.user == nil, components.password == nil, components.fragment == nil,
              components.query == nil, ["", "/"].contains(components.percentEncodedPath),
              (1...65535).contains(components.port ?? 443),
              scheme == "https" || (scheme == "http" && ["127.0.0.1", "localhost", "[::1]", "::1"].contains(host))
        else { return nil }
        return components.url
    }

    init?(address: String, home: String, server: String) {
        func ascii(_ text: String) -> Bool { text.utf8.count <= 512 && text.utf8.allSatisfy { (33...126).contains($0) } }
        guard let origin = Self.validate(address), ascii(home), home.count >= 24, ascii(server) else { return nil }
        self.origin = origin
        homeToken = home
        serverToken = server
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard let connection = HomeConnection(address: try values.decode(String.self, forKey: .origin),
                                              home: try values.decode(String.self, forKey: .homeToken),
                                              server: try values.decode(String.self, forKey: .serverToken)) else {
            throw HomeIssue("home_configuration")
        }
        self = connection
    }

    func request(_ route: HomeRequest) throws -> URLRequest {
        let resource = try route.resource()
        let url = origin.appendingPathComponent("home").appendingPathComponent(resource.path)
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw HomeIssue("home_configuration") }
        if !resource.query.isEmpty { parts.queryItems = resource.query }
        guard let endpoint = parts.url else { throw HomeIssue("home_configuration") }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue(homeToken, forHTTPHeaderField: "X-Nora-Home")
        if !serverToken.isEmpty { request.setValue(serverToken, forHTTPHeaderField: "X-Nora-Token") }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let data = resource.body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = data
        }
        return request
    }
}

struct HomeLight: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let name: String
    let state: String
    let brightness: Int?
    let dimmable: Bool
    let writable: Bool
    var room: String?

    static func valid(_ value: String) -> Bool {
        value.range(of: #"^light\.[a-z0-9_]{1,100}\z"#, options: .regularExpression) != nil
    }
    var available: Bool { state == "on" || state == "off" }

    var valid: Bool {
        Self.valid(id) && name.count <= 90 && (room.map(HomeRoom.validName) ?? true)
    }
}

struct HomeRoom: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let name: String
    let pi: String?
    let speaker: String?
    let online: Bool
    let listening: Bool

    enum Presence { case unconfigured, unknown, offline, online, heardVoice }

    func presence(mqtt: String) -> Presence {
        guard pi != nil else { return .unconfigured }
        guard mqtt == "online" else { return .unknown }
        guard online else { return .offline }
        return listening ? .heardVoice : .online
    }

    static func validName(_ value: String) -> Bool {
        value.unicodeScalars.count <= 64 && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && value.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
    }

    var valid: Bool {
        id.range(of: #"^[a-z0-9_-]{1,48}\z"#, options: .regularExpression) != nil
            && Self.validName(name) && (!online || pi != nil) && (!listening || online)
            && (speaker.map(HomeSpeaker.validID) ?? true)
            && (pi.map { $0.range(of: #"^[A-Za-z0-9._:-]{1,96}\z"#, options: .regularExpression) != nil } ?? true)
    }
}

struct HomeSnapshot: Codable, Equatable, Sendable {
    let devices: [HomeLight]
    let mqtt: String
    // Older mini_Nora versions only assign names on individual lamps.
    var rooms: [HomeRoom]?
    var snapcast: Bool?
    var relayReady: Bool { mqtt == "disabled" || mqtt == "online" }

    var pollInterval: TimeInterval {
        // A voice event lasts 15 seconds on the relay.
        mqtt == "online" && rooms?.contains(where: { $0.pi != nil }) == true ? 5 : 15
    }

    func replacing(_ light: HomeLight) -> HomeSnapshot {
        HomeSnapshot(devices: devices.map { $0.id == light.id ? light : $0 }, mqtt: mqtt, rooms: rooms, snapcast: snapcast)
    }

    var description: String {
        switch mqtt {
        case "online": return "Сервер подключён · MQTT в сети"
        case "disabled": return "Сервер подключён · MQTT выключен"
        case "offline": return "MQTT недоступен · Только просмотр"
        default: return "Проверьте настройки MQTT на сервере"
        }
    }
}

struct HomeIssue: LocalizedError, Sendable {
    let code: String
    init(_ code: String) { self.code = code }

    var errorDescription: String? {
        switch code {
        case "home_auth", "unauthorized": return "Проверьте оба токена доступа к серверу Норы."
        case "home_configuration", "home_disabled": return "Проверьте адрес сервера и настройки дома в mini_Nora."
        case "audio_disabled": return "Для звука по комнатам задайте NORA_SNAPCAST_URL на сервере mini_Nora."
        case "audio_configuration": return "Проверьте адрес Snapcast и список потоков на сервере."
        case "audio_credentials": return "Сервер Snapcast отклонил запрос. Проверьте доступ mini_Nora."
        case "unknown_speaker", "speaker_offline": return "Колонка недоступна. Обновите список комнат."
        case "audio_group_changed": return "Состав группы или поток изменился. Обновите список комнат."
        case "audio_busy": return "Сервер выполняет другую команду. Обновите состояние перед повтором."
        case "audio_timeout", "audio_unconfirmed": return "Snapcast не подтвердил изменение. Проверьте состояние колонки."
        case "invalid_audio", "audio_response": return "Проверьте ответ Snapcast и список колонок на сервере."
        case "audio_offline": return "Сервер Норы не смог связаться со Snapcast."
        case "ha_credentials": return "Home Assistant отклонил токен сервера."
        case "rooms_configuration": return "Проверьте data/rooms.json на сервере. Названия комнат, лампы, Pi и колонки не должны повторяться."
        case "rooms_response": return "Сервер прислал неверные данные комнат. Проверьте настройки комнат и версию mini_Nora."
        case "home_read_only": return "Сервер разрешает только просмотр."
        case "unknown_light", "ha_not_found": return "Лампа не найдена. Обновите список устройств."
        case "invalid_action", "invalid_brightness": return "Проверьте устройство и яркость."
        case "ha_offline": return "Сервер Норы не смог связаться с Home Assistant."
        case "ha_timeout": return "Home Assistant не ответил вовремя. Проверьте состояние устройства."
        case "mqtt_offline", "mqtt_configuration", "mqtt_busy": return "Проверьте подключение MQTT на сервере."
        case "network": return "Нет связи с mini_Nora. Проверьте адрес и сеть."
        case "timeout": return "Ответ не пришёл вовремя. Обновите состояние перед повторной командой."
        case "certificate": return "Не удалось проверить сертификат сервера Норы."
        default: return "Неожиданный ответ сервера Норы. Проверьте версию mini_Nora."
        }
    }
}

enum HomeRequest: Sendable {
    case devices
    case audio
    case changeAudio(AudioChange)
    case state(String)
    case setLight(String, on: Bool, brightness: Int?)

    func resource() throws -> (path: String, query: [URLQueryItem], body: Data?) {
        switch self {
        case .devices: return ("devices", [], nil)
        case .audio: return ("audio", [], nil)
        case .changeAudio(let command): return ("audio", [], try command.data())
        case .state(let id):
            guard HomeLight.valid(id) else { throw HomeIssue("unknown_light") }
            return ("state", [URLQueryItem(name: "id", value: id)], nil)
        case .setLight(let id, let on, let brightness):
            guard HomeLight.valid(id) else { throw HomeIssue("unknown_light") }
            var body: [String: Any] = ["id": id, "action": on ? "turn_on" : "turn_off"]
            if let level = brightness {
                guard on, (1...255).contains(level) else { throw HomeIssue("invalid_brightness") }
                body["brightness"] = level
            }
            return ("action", [], try JSONSerialization.data(withJSONObject: body))
        }
    }
}

private final class HomeNoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct HomeClient: Sendable {
    let connection: HomeConnection
    private let session: URLSession
    private static let sharedSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = 12
        configuration.httpMaximumConnectionsPerHost = 3
        return URLSession(configuration: configuration, delegate: HomeNoRedirect(), delegateQueue: nil)
    }()

    init(_ connection: HomeConnection, session: URLSession? = nil) {
        self.connection = connection
        self.session = session ?? Self.sharedSession
    }

    func send<T: Decodable>(_ route: HomeRequest, as type: T.Type) async throws -> T {
        let request = try connection.request(route)
        do {
            try Task.checkCancellation()
            let (bytes, response) = try await session.bytes(for: request)
            let limit = 512 * 1024
            guard let http = response as? HTTPURLResponse, http.url == request.url,
                  http.expectedContentLength <= limit else { throw HomeIssue("response") }
            var data = Data()
            for try await byte in bytes {
                guard data.count < limit else { bytes.task.cancel(); throw HomeIssue("response") }
                data.append(byte)
            }
            try Task.checkCancellation()
            guard http.statusCode == 200 else {
                if http.statusCode == 401 { throw HomeIssue("unauthorized") }
                let message = try? JSONDecoder().decode([String:String].self, from: data)
                throw HomeIssue(message?["error"] ?? "response")
            }
            guard let decoded = try? JSONDecoder().decode(type, from: data) else { throw HomeIssue("response") }
            return decoded
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .timedOut: throw HomeIssue("timeout")
            case .serverCertificateUntrusted, .secureConnectionFailed, .serverCertificateHasBadDate,
                 .serverCertificateHasUnknownRoot: throw HomeIssue("certificate")
            default: throw HomeIssue("network")
            }
        }
    }

    func snapshot() async throws -> HomeSnapshot {
        let home = try await send(.devices, as: HomeSnapshot.self)
        guard home.devices.count <= 128, Set(home.devices.map(\.id)).count == home.devices.count,
              home.devices.allSatisfy(\.valid) else { throw HomeIssue("response") }
        if let rooms = home.rooms {
            let pis = rooms.compactMap(\.pi)
            let speakers = rooms.compactMap(\.speaker)
            guard rooms.count <= 64, rooms.allSatisfy(\.valid),
                  Set(rooms.map(\.id)).count == rooms.count, Set(rooms.map(\.name)).count == rooms.count,
                  Set(pis).count == pis.count, Set(speakers).count == speakers.count
            else { throw HomeIssue("rooms_response") }
        }
        return home
    }

    func state(_ id: String) async throws -> HomeLight {
        struct State: Decodable { let device: HomeLight }
        let result = try await send(.state(id), as: State.self)
        guard result.device.id == id, result.device.valid else { throw HomeIssue("response") }
        return result.device
    }

    func setLight(_ id: String, on: Bool, brightness: Int? = nil) async throws {
        struct Receipt: Decodable { let id: String; let accepted: Bool }
        let result = try await send(.setLight(id, on: on, brightness: brightness), as: Receipt.self)
        guard result.id == id, result.accepted else { throw HomeIssue("response") }
    }
}

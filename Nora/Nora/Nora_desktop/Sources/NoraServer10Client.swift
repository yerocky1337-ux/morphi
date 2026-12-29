import Foundation

// MARK: - Nora server10 (multiuser Colab / local HTTPS backend) client

struct NoraServer10Health: Codable, Equatable {
    let status: String
    let db: String
    let uptimeSec: Double
    let serverId: String?
    let serverEpoch: String?

    enum CodingKeys: String, CodingKey {
        case status, db
        case uptimeSec = "uptime_sec"
        case serverId = "server_id"
        case serverEpoch = "server_epoch"
    }

    init(status: String, db: String, uptimeSec: Double, serverId: String? = nil, serverEpoch: String? = nil) {
        self.status = status
        self.db = db
        self.uptimeSec = uptimeSec
        self.serverId = serverId
        self.serverEpoch = serverEpoch
    }
}

struct NoraServer10User: Codable, Equatable {
    let id: String
    let username: String
    let displayName: String
    let role: String

    enum CodingKeys: String, CodingKey {
        case id, username, role
        case displayName = "display_name"
    }
}

struct NoraServer10Note: Codable, Equatable {
    let id: String
    let title: String
    let content: String
    let category: String
}

struct NoraServer10MemoryFact: Codable, Equatable {
    let factKey: String
    let factValue: String

    enum CodingKeys: String, CodingKey {
        case factKey = "fact_key"
        case factValue = "fact_value"
    }
}

struct NoraServer10Invite: Codable, Equatable {
    let id: String
    let inviteCode: String
    let role: String
    let maxUses: Int

    enum CodingKeys: String, CodingKey {
        case id, role
        case inviteCode = "invite_code"
        case maxUses = "max_uses"
    }
}

struct NoraServer10CommandResult: Codable, Equatable {
    let intent: String
    let response: String
}

struct NoraServer10SyncReport: Equatable {
    let pushedNotes: Int
    let pulledNotes: Int
    let pushedMemory: Int
    let pulledMemory: Int
}

struct NoraServer10MergePlan: Equatable {
    let notesToPush: [String]
    let notesToPull: [NoraServer10Note]
    let memoryToPush: [NoraServer10MemoryFact]
    let memoryToPull: [NoraServer10MemoryFact]
}

enum NoraServer10Error: LocalizedError, Equatable {
    case invalidURL(String)
    case insecureScheme
    case notConfigured
    case notAuthenticated
    case serverMismatch
    case httpError(Int, String)
    case decodingError

    var errorDescription: String? {
        switch self {
        case .invalidURL(let raw):
            return "Некорректный адрес сервера: \(raw)"
        case .insecureScheme:
            return "Для внешнего сервера требуется HTTPS (HTTP разрешён только для localhost / 127.0.0.1)"
        case .notConfigured:
            return "Адрес сервера не указан"
        case .notAuthenticated:
            return "Сначала войдите в аккаунт сервера"
        case .serverMismatch:
            return "Адрес или идентификатор сервера изменился. Войдите заново, чтобы не отправить токены на другой сервер"
        case .httpError(let code, let detail):
            return "Ошибка сервера (\(code)): \(detail)"
        case .decodingError:
            return "Не удалось разобрать ответ сервера"
        }
    }
}

protocol NoraServer10TokenStore {
    func get(_ key: String) -> String?
    func set(_ value: String, for key: String)
    func remove(_ key: String)
}

#if !SERVER10_CLIENT_TEST
struct KeychainServer10TokenStore: NoraServer10TokenStore {
    private let store = KeychainStore(service: "Nora Desktop · Server10")
    func get(_ key: String) -> String? { store.get(key) }
    func set(_ value: String, for key: String) { store.set(value, for: key) }
    func remove(_ key: String) { store.remove(key) }
}
#endif

final class InMemoryServer10TokenStore: NoraServer10TokenStore {
    private var values: [String: String] = [:]
    private let lock = NSLock()

    func get(_ key: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return values[key]
    }

    func set(_ value: String, for key: String) {
        lock.lock(); defer { lock.unlock() }
        values[key] = value
    }

    func remove(_ key: String) {
        lock.lock(); defer { lock.unlock() }
        values.removeValue(forKey: key)
    }
}

final class NoraServer10Client {
    typealias Transport = (URLRequest, @escaping (Result<(Data, HTTPURLResponse), Error>) -> Void) -> Void

    static let urlKey = "nora_server10_url"
    static let boundOriginKey = "nora_server10_bound_origin"
    static let serverIdKey = "nora_server10_server_id"
    static let serverEpochKey = "nora_server10_server_epoch"
    static let userIdKey = "nora_server10_user_id"
    static let usernameKey = "nora_server10_username"
    static let displayNameKey = "nora_server10_display_name"
    static let roleKey = "nora_server10_role"
    static let autoSyncKey = "nora_server10_auto_sync"
    static let lastSyncKey = "nora_server10_last_sync"
    static let accessTokenKey = "access_token"
    static let refreshTokenKey = "refresh_token"

    #if !SERVER10_CLIENT_TEST
    static let shared = NoraServer10Client()
    #endif

    private let defaults: UserDefaults
    private let tokens: NoraServer10TokenStore
    private let transport: Transport
    private let stateLock = NSLock()
    private var isRefreshing = false
    private var pendingRefresh: [(Result<Void, Error>) -> Void] = []
    private var sessionGeneration: UInt64 = 0

    #if !SERVER10_CLIENT_TEST
    convenience init() {
        self.init(defaults: .standard, tokens: KeychainServer10TokenStore(), transport: Self.urlSessionTransport)
    }
    #endif

    init(defaults: UserDefaults, tokens: NoraServer10TokenStore, transport: @escaping Transport = NoraServer10Client.urlSessionTransport) {
        self.defaults = defaults
        self.tokens = tokens
        self.transport = transport
    }

    static func urlSessionTransport(_ request: URLRequest, completion: @escaping (Result<(Data, HTTPURLResponse), Error>) -> Void) {
        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            if let error {
                completion(.failure(error))
                return
            }
            guard let http = response as? HTTPURLResponse else {
                completion(.failure(NoraServer10Error.decodingError))
                return
            }
            completion(.success((data ?? Data(), http)))
        }
        task.resume()
    }

    // MARK: URL Validation

    static func normalizeBaseURL(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(),
              !host.isEmpty else {
            throw NoraServer10Error.invalidURL(raw)
        }
        guard scheme == "https" || scheme == "http" else {
            throw NoraServer10Error.invalidURL(raw)
        }
        let isLoopback = host == "127.0.0.1" || host == "localhost" || host == "::1" || host == "[::1]"
        if scheme == "http" && !isLoopback {
            throw NoraServer10Error.insecureScheme
        }
        var clean = components
        clean.query = nil
        clean.fragment = nil
        while clean.path.hasSuffix("/") {
            clean.path.removeLast()
        }
        guard let url = clean.url else {
            throw NoraServer10Error.invalidURL(raw)
        }
        return url
    }

    // MARK: Stored State

    var baseURLString: String {
        get { defaults.string(forKey: Self.urlKey) ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.urlKey) }
    }

    var userId: String? { defaults.string(forKey: Self.userIdKey) }
    var serverId: String? { defaults.string(forKey: Self.serverIdKey) }
    var serverEpoch: String? { defaults.string(forKey: Self.serverEpochKey) }
    var boundOrigin: String? { defaults.string(forKey: Self.boundOriginKey) }
    var username: String? { defaults.string(forKey: Self.usernameKey) }
    var displayName: String? { defaults.string(forKey: Self.displayNameKey) }
    var role: String? { defaults.string(forKey: Self.roleKey) }
    var isAdmin: Bool { role == "owner" || role == "admin" }

    /// Stable local cache namespace isolated by server and user UUID to prevent cross-account leaks.
    var cacheNamespace: String? {
        guard let uid = userId, !uid.isEmpty else { return nil }
        let rawScope = (serverId?.isEmpty == false ? serverId! : (boundOrigin ?? baseURLString))
        let safeScope = rawScope
            .lowercased()
            .map { ($0.isASCII && ($0.isLetter || $0.isNumber)) ? $0 : "_" }
        let scopeStr = String(safeScope).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        guard !scopeStr.isEmpty else { return nil }
        return "\(scopeStr)__\(uid)"
    }

    var isAutoSyncEnabled: Bool {
        get { defaults.bool(forKey: Self.autoSyncKey) }
        set { defaults.set(newValue, forKey: Self.autoSyncKey) }
    }

    var lastSyncDate: Date? {
        let ts = defaults.double(forKey: Self.lastSyncKey)
        return ts > 0 ? Date(timeIntervalSince1970: ts) : nil
    }

    var isAuthenticated: Bool {
        guard let tok = tokens.get(Self.accessTokenKey), !tok.isEmpty else { return false }
        return !baseURLString.isEmpty
    }

    private func configuredBaseURL(requireBoundOrigin: Bool = false) throws -> URL {
        guard !baseURLString.isEmpty else { throw NoraServer10Error.notConfigured }
        let url = try Self.normalizeBaseURL(baseURLString)
        if requireBoundOrigin, let bound = boundOrigin, !bound.isEmpty, bound != url.absoluteString {
            throw NoraServer10Error.serverMismatch
        }
        return url
    }

    private func currentSessionGeneration() -> UInt64 {
        stateLock.lock(); defer { stateLock.unlock() }
        return sessionGeneration
    }

    private func bumpSessionGeneration() {
        stateLock.lock()
        sessionGeneration &+= 1
        stateLock.unlock()
    }

    private func storeAuth(url: URL, user: NoraServer10User, accessToken: String, refreshToken: String) {
        bumpSessionGeneration()
        if let prevOrigin = boundOrigin, !prevOrigin.isEmpty, prevOrigin != url.absoluteString {
            defaults.removeObject(forKey: Self.serverIdKey)
            defaults.removeObject(forKey: Self.serverEpochKey)
        }
        defaults.set(url.absoluteString, forKey: Self.urlKey)
        defaults.set(url.absoluteString, forKey: Self.boundOriginKey)
        defaults.set(user.id, forKey: Self.userIdKey)
        defaults.set(user.username, forKey: Self.usernameKey)
        defaults.set(user.displayName, forKey: Self.displayNameKey)
        defaults.set(user.role, forKey: Self.roleKey)
        tokens.set(accessToken, for: Self.accessTokenKey)
        tokens.set(refreshToken, for: Self.refreshTokenKey)
    }

    private func clearSession(onlyIfGeneration expected: UInt64? = nil) {
        stateLock.lock()
        if let expected, expected != sessionGeneration {
            stateLock.unlock()
            return
        }
        sessionGeneration &+= 1
        stateLock.unlock()
        tokens.remove(Self.accessTokenKey)
        tokens.remove(Self.refreshTokenKey)
        defaults.removeObject(forKey: Self.boundOriginKey)
        defaults.removeObject(forKey: Self.serverIdKey)
        defaults.removeObject(forKey: Self.serverEpochKey)
        defaults.removeObject(forKey: Self.userIdKey)
        defaults.removeObject(forKey: Self.usernameKey)
        defaults.removeObject(forKey: Self.displayNameKey)
        defaults.removeObject(forKey: Self.roleKey)
    }

    private static func isTerminalAuthFailure(_ error: Error) -> Bool {
        if case NoraServer10Error.httpError(let code, _) = error {
            return code == 401 || code == 403
        }
        return false
    }

    // MARK: HTTP Helpers

    private func makeRequest(baseURL: URL, path: String, method: String, body: [String: Any]? = nil, bearer: String? = nil) throws -> URLRequest {
        guard let url = URL(string: baseURL.absoluteString + path) else {
            throw NoraServer10Error.invalidURL(baseURL.absoluteString + path)
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 25
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearer {
            request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private static func errorDetail(from data: Data, status: Int) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let detail = obj["detail"] as? String, !detail.isEmpty {
            return detail
        }
        return HTTPURLResponse.localizedString(forStatusCode: status)
    }

    private func sendJSON<T: Decodable>(
        _ request: URLRequest,
        as type: T.Type,
        completion: @escaping (Result<T, Error>) -> Void
    ) {
        transport(request) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let (data, response)):
                guard (200...299).contains(response.statusCode) else {
                    completion(.failure(NoraServer10Error.httpError(response.statusCode, Self.errorDetail(from: data, status: response.statusCode))))
                    return
                }
                do {
                    let decoded = try JSONDecoder().decode(T.self, from: data)
                    completion(.success(decoded))
                } catch {
                    completion(.failure(NoraServer10Error.decodingError))
                }
            }
        }
    }

    private func sendAuthenticated<T: Decodable>(
        path: String,
        method: String = "GET",
        body: [String: Any]? = nil,
        as type: T.Type,
        allowRetry: Bool = true,
        completion: @escaping (Result<T, Error>) -> Void
    ) {
        let baseURL: URL
        do {
            baseURL = try configuredBaseURL(requireBoundOrigin: true)
        } catch {
            completion(.failure(error))
            return
        }
        guard let access = tokens.get(Self.accessTokenKey), !access.isEmpty else {
            completion(.failure(NoraServer10Error.notAuthenticated))
            return
        }
        let req: URLRequest
        do {
            req = try makeRequest(baseURL: baseURL, path: path, method: method, body: body, bearer: access)
        } catch {
            completion(.failure(error))
            return
        }
        transport(req) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let (data, response)):
                if response.statusCode == 401 && allowRetry {
                    self.refreshSession { refreshResult in
                        switch refreshResult {
                        case .success:
                            self.sendAuthenticated(path: path, method: method, body: body, as: type, allowRetry: false, completion: completion)
                        case .failure(let refreshError):
                            completion(.failure(refreshError))
                        }
                    }
                    return
                }
                guard (200...299).contains(response.statusCode) else {
                    completion(.failure(NoraServer10Error.httpError(response.statusCode, Self.errorDetail(from: data, status: response.statusCode))))
                    return
                }
                do {
                    let decoded = try JSONDecoder().decode(T.self, from: data)
                    completion(.success(decoded))
                } catch {
                    completion(.failure(NoraServer10Error.decodingError))
                }
            }
        }
    }

    // MARK: Auth & Health

    private struct AuthEnvelope: Decodable {
        let user: NoraServer10User
        let accessToken: String
        let refreshToken: String

        enum CodingKeys: String, CodingKey {
            case user
            case accessToken = "access_token"
            case refreshToken = "refresh_token"
        }
    }

    private struct RefreshEnvelope: Decodable {
        let accessToken: String
        let refreshToken: String

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case refreshToken = "refresh_token"
        }
    }

    private struct ItemsEnvelope<Item: Decodable>: Decodable {
        let items: [Item]
    }

    private struct StatusAck: Decodable {
        let status: String?
    }

    func checkHealth(baseURL rawURL: String? = nil, completion: @escaping (Result<NoraServer10Health, Error>) -> Void) {
        let target: URL
        do {
            target = try Self.normalizeBaseURL(rawURL ?? baseURLString)
        } catch {
            completion(.failure(error))
            return
        }
        guard let req = try? makeRequest(baseURL: target, path: "/healthz", method: "GET") else {
            completion(.failure(NoraServer10Error.invalidURL(target.absoluteString)))
            return
        }
        sendJSON(req, as: NoraServer10Health.self) { [weak self] result in
            if case .success(let health) = result, let self {
                // Only record server identity if checking the currently bound/configured origin.
                let activeOrigin = self.boundOrigin ?? (try? Self.normalizeBaseURL(self.baseURLString).absoluteString)
                if activeOrigin == target.absoluteString {
                    if let sid = health.serverId, !sid.isEmpty {
                        if let existing = self.serverId, !existing.isEmpty, existing != sid, self.isAuthenticated {
                            completion(.failure(NoraServer10Error.serverMismatch))
                            return
                        }
                        self.defaults.set(sid, forKey: Self.serverIdKey)
                    }
                    if let epoch = health.serverEpoch, !epoch.isEmpty {
                        self.defaults.set(epoch, forKey: Self.serverEpochKey)
                    }
                }
            }
            completion(result)
        }
    }

    func login(baseURL rawURL: String, username: String, password: String, completion: @escaping (Result<NoraServer10User, Error>) -> Void) {
        let url: URL
        do {
            url = try Self.normalizeBaseURL(rawURL)
        } catch {
            completion(.failure(error))
            return
        }
        let body: [String: Any] = ["username": username.trimmingCharacters(in: .whitespacesAndNewlines), "password": password]
        guard let req = try? makeRequest(baseURL: url, path: "/api/v1/auth/login", method: "POST", body: body) else {
            completion(.failure(NoraServer10Error.invalidURL(rawURL)))
            return
        }
        sendJSON(req, as: AuthEnvelope.self) { [weak self] result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let env):
                self?.storeAuth(url: url, user: env.user, accessToken: env.accessToken, refreshToken: env.refreshToken)
                completion(.success(env.user))
            }
        }
    }

    func register(
        baseURL rawURL: String,
        inviteCode: String,
        username: String,
        password: String,
        displayName: String = "",
        completion: @escaping (Result<NoraServer10User, Error>) -> Void
    ) {
        let url: URL
        do {
            url = try Self.normalizeBaseURL(rawURL)
        } catch {
            completion(.failure(error))
            return
        }
        let body: [String: Any] = [
            "invite_code": inviteCode.trimmingCharacters(in: .whitespacesAndNewlines),
            "username": username.trimmingCharacters(in: .whitespacesAndNewlines),
            "password": password,
            "display_name": displayName.trimmingCharacters(in: .whitespacesAndNewlines),
        ]
        guard let req = try? makeRequest(baseURL: url, path: "/api/v1/auth/register", method: "POST", body: body) else {
            completion(.failure(NoraServer10Error.invalidURL(rawURL)))
            return
        }
        sendJSON(req, as: AuthEnvelope.self) { [weak self] result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let env):
                self?.storeAuth(url: url, user: env.user, accessToken: env.accessToken, refreshToken: env.refreshToken)
                completion(.success(env.user))
            }
        }
    }

    func refreshSession(completion: @escaping (Result<Void, Error>) -> Void) {
        stateLock.lock()
        if isRefreshing {
            pendingRefresh.append(completion)
            stateLock.unlock()
            return
        }
        isRefreshing = true
        let capturedGeneration = sessionGeneration
        stateLock.unlock()

        func finish(_ result: Result<Void, Error>) {
            stateLock.lock()
            let waiters = pendingRefresh
            pendingRefresh.removeAll()
            isRefreshing = false
            stateLock.unlock()
            completion(result)
            waiters.forEach { $0(result) }
        }

        let baseURL: URL
        do {
            baseURL = try configuredBaseURL(requireBoundOrigin: true)
        } catch {
            finish(.failure(error))
            return
        }
        guard let refreshTok = tokens.get(Self.refreshTokenKey), !refreshTok.isEmpty,
              let req = try? makeRequest(baseURL: baseURL, path: "/api/v1/auth/refresh", method: "POST", body: ["refresh_token": refreshTok]) else {
            clearSession(onlyIfGeneration: capturedGeneration)
            finish(.failure(NoraServer10Error.notAuthenticated))
            return
        }
        sendJSON(req, as: RefreshEnvelope.self) { [weak self] result in
            guard let self else {
                finish(result.map { _ in () })
                return
            }
            if self.currentSessionGeneration() != capturedGeneration {
                // Session changed (login/logout) while refresh was in flight: ignore stale response.
                finish(.failure(NoraServer10Error.notAuthenticated))
                return
            }
            switch result {
            case .failure(let error):
                // Only drop local session on explicit auth rejection (401/403), not on transient tunnel/network outages.
                if Self.isTerminalAuthFailure(error) {
                    self.clearSession(onlyIfGeneration: capturedGeneration)
                }
                finish(.failure(error))
            case .success(let env):
                self.tokens.set(env.accessToken, for: Self.accessTokenKey)
                self.tokens.set(env.refreshToken, for: Self.refreshTokenKey)
                finish(.success(()))
            }
        }
    }

    func logout(completion: @escaping () -> Void = {}) {
        let capturedGeneration = currentSessionGeneration()
        let baseURL = try? configuredBaseURL(requireBoundOrigin: true)
        let access = tokens.get(Self.accessTokenKey)
        // Immediately clear local session so a subsequent login cannot race with logout network I/O.
        clearSession(onlyIfGeneration: capturedGeneration)
        guard let baseURL, let access, !access.isEmpty,
              let req = try? makeRequest(baseURL: baseURL, path: "/api/v1/auth/logout", method: "POST", bearer: access) else {
            completion()
            return
        }
        transport(req) { _ in
            completion()
        }
    }

    // MARK: Admin & User API

    func createInvite(role: String = "user", maxUses: Int = 1, expiresInHours: Int = 24,
                      completion: @escaping (Result<NoraServer10Invite, Error>) -> Void) {
        sendAuthenticated(
            path: "/api/v1/admin/invites",
            method: "POST",
            body: ["role": role, "max_uses": maxUses, "expires_in_hours": expiresInHours],
            as: NoraServer10Invite.self,
            completion: completion
        )
    }

    func fetchNotes(completion: @escaping (Result<[NoraServer10Note], Error>) -> Void) {
        sendAuthenticated(path: "/api/v1/notes", method: "GET", as: ItemsEnvelope<NoraServer10Note>.self) { result in
            completion(result.map(\.items))
        }
    }

    func createNote(title: String = "", content: String, category: String = "general",
                    completion: @escaping (Result<NoraServer10Note, Error>) -> Void) {
        sendAuthenticated(
            path: "/api/v1/notes",
            method: "POST",
            body: ["title": title, "content": content, "category": category],
            as: NoraServer10Note.self,
            completion: completion
        )
    }

    func fetchMemory(completion: @escaping (Result<[NoraServer10MemoryFact], Error>) -> Void) {
        sendAuthenticated(path: "/api/v1/memory", method: "GET", as: ItemsEnvelope<NoraServer10MemoryFact>.self) { result in
            completion(result.map(\.items))
        }
    }

    func upsertMemory(key: String, value: String, completion: @escaping (Result<NoraServer10MemoryFact, Error>) -> Void) {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        let encoded = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
        sendAuthenticated(
            path: "/api/v1/memory/\(encoded)",
            method: "PUT",
            body: ["value": value],
            as: NoraServer10MemoryFact.self,
            completion: completion
        )
    }

    func sendCommand(_ text: String, completion: @escaping (Result<NoraServer10CommandResult, Error>) -> Void) {
        sendAuthenticated(
            path: "/api/v1/nora/command",
            method: "POST",
            body: ["text": text],
            as: NoraServer10CommandResult.self,
            completion: completion
        )
    }

    // Fire-and-forget helpers for offline-safe auto-sync
    func pushNoteIfConnected(content: String) {
        guard isAuthenticated, isAutoSyncEnabled else { return }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        createNote(content: trimmed) { _ in }
    }

    func pushMemoryIfConnected(key: String, value: String) {
        guard isAuthenticated, isAutoSyncEnabled else { return }
        let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanVal = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKey.isEmpty, !cleanVal.isEmpty else { return }
        upsertMemory(key: cleanKey, value: cleanVal) { _ in }
    }

    // MARK: Merge & Sync

    static func mergePlan(
        localNotes: [String],
        remoteNotes: [NoraServer10Note],
        localMemory: [NoraServer10MemoryFact],
        remoteMemory: [NoraServer10MemoryFact]
    ) -> NoraServer10MergePlan {
        let localNoteSet = Set(localNotes.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        let remoteNoteSet = Set(remoteNotes.map { $0.content.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })

        var seenPushNotes = Set<String>()
        var notesToPush: [String] = []
        for note in localNotes {
            let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !remoteNoteSet.contains(trimmed), seenPushNotes.insert(trimmed).inserted else { continue }
            notesToPush.append(trimmed)
        }
        let notesToPull = remoteNotes.filter {
            let trimmed = $0.content.trimmingCharacters(in: .whitespacesAndNewlines)
            return !trimmed.isEmpty && !localNoteSet.contains(trimmed)
        }

        let localMemValues = Set(localMemory.map { $0.factValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        let remoteMemKeys = Set(remoteMemory.map(\.factKey))
        let remoteMemValues = Set(remoteMemory.map { $0.factValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })

        let memoryToPush = localMemory.filter {
            let val = $0.factValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return !val.isEmpty && !remoteMemKeys.contains($0.factKey) && !remoteMemValues.contains(val)
        }
        let memoryToPull = remoteMemory.filter {
            let val = $0.factValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return !val.isEmpty && !localMemValues.contains(val)
        }

        return NoraServer10MergePlan(
            notesToPush: notesToPush,
            notesToPull: notesToPull,
            memoryToPush: memoryToPush,
            memoryToPull: memoryToPull
        )
    }

    func syncNow(
        localNotes: [String],
        localMemory: [NoraServer10MemoryFact],
        applyPulled: @escaping ([NoraServer10Note], [NoraServer10MemoryFact]) -> Void,
        completion: @escaping (Result<NoraServer10SyncReport, Error>) -> Void
    ) {
        fetchNotes { [weak self] notesResult in
            guard let self else { return }
            switch notesResult {
            case .failure(let error):
                completion(.failure(error))
            case .success(let remoteNotes):
                self.fetchMemory { memResult in
                    switch memResult {
                    case .failure(let error):
                        completion(.failure(error))
                    case .success(let remoteMemory):
                        let plan = Self.mergePlan(
                            localNotes: localNotes,
                            remoteNotes: remoteNotes,
                            localMemory: localMemory,
                            remoteMemory: remoteMemory
                        )
                        let group = DispatchGroup()
                        var pushedNotes = 0
                        var pushedMemory = 0
                        let lock = NSLock()

                        for text in plan.notesToPush {
                            group.enter()
                            self.createNote(content: text) { res in
                                if case .success = res {
                                    lock.lock(); pushedNotes += 1; lock.unlock()
                                }
                                group.leave()
                            }
                        }
                        for fact in plan.memoryToPush {
                            group.enter()
                            self.upsertMemory(key: fact.factKey, value: fact.factValue) { res in
                                if case .success = res {
                                    lock.lock(); pushedMemory += 1; lock.unlock()
                                }
                                group.leave()
                            }
                        }

                        group.notify(queue: .main) {
                            applyPulled(plan.notesToPull, plan.memoryToPull)
                            self.defaults.set(Date().timeIntervalSince1970, forKey: Self.lastSyncKey)
                            completion(.success(NoraServer10SyncReport(
                                pushedNotes: pushedNotes,
                                pulledNotes: plan.notesToPull.count,
                                pushedMemory: pushedMemory,
                                pulledMemory: plan.memoryToPull.count
                            )))
                        }
                    }
                }
            }
        }
    }
}

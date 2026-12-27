import Foundation
import Security
import CryptoKit

enum TelegramRelaySettings {
    private static let store = KeychainStore(service: "NoraDesktop TelegramGateway")
    private static let enabledKey = "nora_gateway_enabled"
    private static let urlKey = "nora_gateway_url"
    private static let pinKey = "nora_gateway_pin"
    static var defaults: UserDefaults = .standard

    static var enabled: Bool {
        get { defaults.bool(forKey: enabledKey) }
        set { defaults.set(newValue && isConfigured, forKey: enabledKey) }
    }
    static var baseURL: URL? { defaults.string(forKey: urlKey).flatMap(validatedOrigin) }
    static var secret: String? { store.get("secret").flatMap { validSecret($0) ? $0 : nil } }
    static var certificatePin: String? { defaults.string(forKey: pinKey).flatMap { validPin($0) ? $0.lowercased() : nil } }
    static var isConfigured: Bool { baseURL != nil && secret != nil && certificatePin != nil }

    static func validatedOrigin(_ raw: String) -> URL? {
        guard raw == raw.trimmingCharacters(in: .whitespacesAndNewlines),
              let parts = URLComponents(string: raw), parts.scheme?.lowercased() == "https",
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              (parts.percentEncodedPath.isEmpty || parts.percentEncodedPath == "/"),
              let host = parts.host, let port = parts.port, (1...65535).contains(port) else { return nil }
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4 else { return nil }
        var numbers: [Int] = []
        for octet in octets {
            guard !octet.isEmpty, octet.utf8.count <= 3,
                  octet.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
                  !(octet.count > 1 && octet.first == "0"),
                  let number = Int(octet), number <= 255 else { return nil }
            numbers.append(number)
        }
        guard numbers[0] == 10 || numbers[0] == 127
                || (numbers[0] == 172 && (16...31).contains(numbers[1]))
                || (numbers[0] == 192 && numbers[1] == 168) else { return nil }
        return URL(string: "https://\(host):\(port)")
    }

    static func validSecret(_ value: String) -> Bool {
        (32...128).contains(value.utf8.count) && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }

    static func validPin(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }
    }

    @discardableResult
    static func configure(url: String, secret: String, pin: String) -> Bool {
        guard let origin = validatedOrigin(url), validSecret(secret), validPin(pin) else { return false }
        store.set(secret, for: "secret")
        guard store.get("secret") == secret else { return false }
        defaults.set(origin.absoluteString, forKey: urlKey)
        defaults.set(pin.lowercased(), forKey: pinKey)
        defaults.set(true, forKey: enabledKey)
        return true
    }

    static func disable() {
        defaults.set(false, forKey: enabledKey)
        store.remove("secret")
    }

    private static let methods: Set<String> = ["getMe", "getUpdates", "sendMessage", "sendChatAction",
                                                "setMyCommands", "answerCallbackQuery", "getFile", "sendDocument"]
    static func apiURL(method: String) -> URL? {
        guard methods.contains(method), let baseURL else { return nil }
        return baseURL.appendingPathComponent("api").appendingPathComponent(method)
    }

    static func fileURL(path: String) -> URL? {
        guard let baseURL, !path.isEmpty, path.utf8.count <= 1024,
              path.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                  || $0 == 45 || $0 == 95 || $0 == 46 || $0 == 47 }) else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        return parts.reduce(baseURL.appendingPathComponent("file")) { $0.appendingPathComponent(String($1)) }
    }

    static func request(method: String, params: [String: Any], secret: String) -> URLRequest? {
        guard validSecret(secret), let url = apiURL(method: method),
              let body = try? JSONSerialization.data(withJSONObject: params) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        request.timeoutInterval = 65
        return request
    }

    static func fileRequest(path: String, secret: String) -> URLRequest? {
        guard validSecret(secret), let url = fileURL(path: path) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 65
        return request
    }

    static func makeSession() -> URLSession {
        let delegate = TelegramRelayTLSDelegate(host: baseURL?.host, port: baseURL?.port, pin: certificatePin)
        return URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
    }
}

private final class TelegramRelayTLSDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    private let host: String?
    private let port: Int?
    private let pin: String?
    init(host: String?, port: Int?, pin: String?) {
        self.host = host
        self.port = port
        self.pin = pin
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let host, let port, let pin, space.host == host, space.port == port,
              let trust = space.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        let der = SecCertificateCopyData(leaf) as Data
        let actual = SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
        guard actual == pin else { completionHandler(.cancelAuthenticationChallenge, nil); return }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

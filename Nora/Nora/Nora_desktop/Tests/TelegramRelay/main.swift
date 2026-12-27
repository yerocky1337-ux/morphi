import Foundation

struct KeychainStore {
    let service: String
    private static var values: [String: String] = [:]
    func set(_ value: String, for account: String) { Self.values[service + account] = value }
    func get(_ account: String) -> String? { Self.values[service + account] }
    func remove(_ account: String) { Self.values.removeValue(forKey: service + account) }
}
func check(_ value: @autoclosure () -> Bool, _ name: String) {
    if !value() { fatalError(name) }
}
let suite = "NoraRelayTest-" + UUID().uuidString
let defaults = UserDefaults(suiteName: suite)!
TelegramRelaySettings.defaults = defaults
defer { defaults.removePersistentDomain(forName: suite) }
let token = String(repeating: "A", count: 32)
let pin = String(repeating: "ab", count: 32)
for url in ["https://10.1.2.3:8443", "https://172.16.0.1:1", "https://172.31.255.255:65535/", "https://192.168.1.3:8443", "https://127.0.0.1:8443"] {
    check(TelegramRelaySettings.validatedOrigin(url) != nil, "allowed origin: \(url)")
}
for url in ["http://10.0.0.1:123", "https://localhost:123", "https://8.8.8.8:123", "https://172.32.0.1:123", "https://10.0.0.1", "https://10.0.0.1:0", "https://10.0.0.1:65536", "https://10.0.0.1:123/path", "https://x@10.0.0.1:123", "https://10.0.0.1:123/?q=1", "https://10.0.0.1:123/#a", "https://010.0.0.1:123", "https://[::1]:123"] {
    check(TelegramRelaySettings.validatedOrigin(url) == nil, "rejected origin: \(url)")
}
check(!TelegramRelaySettings.validSecret(String(repeating: "a", count: 31)), "short secret")
check(TelegramRelaySettings.validSecret(String(repeating: "a", count: 128)), "max secret")
check(!TelegramRelaySettings.validSecret(String(repeating: "a", count: 129)), "long secret")
check(!TelegramRelaySettings.validSecret(token + "+"), "bad secret")
check(TelegramRelaySettings.validPin(pin.uppercased()) && !TelegramRelaySettings.validPin(String(repeating: "g", count: 64)), "pin")
check(TelegramRelaySettings.configure(url: "https://10.1.2.3:8443", secret: token, pin: pin.uppercased()), "configure")
check(TelegramRelaySettings.enabled && TelegramRelaySettings.isConfigured, "configured state")
check(!TelegramRelaySettings.configure(url: "https://8.8.8.8:8443", secret: token, pin: pin), "invalid configure")
check(TelegramRelaySettings.baseURL?.host == "10.1.2.3", "invalid update must preserve origin")
let request = TelegramRelaySettings.request(method: "sendMessage", params: ["chat_id": 2], secret: token)!
check(request.url?.absoluteString == "https://10.1.2.3:8443/api/sendMessage", "api url")
check(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + token, "auth header")
check(request.url?.absoluteString.contains(token) == false, "secret excluded from URL")
check(TelegramRelaySettings.request(method: "sendMessage/../getMe", params: [:], secret: token) == nil, "method allowlist")
check(TelegramRelaySettings.fileURL(path: "photos/file_1.jpg")?.path == "/file/photos/file_1.jpg", "valid path")
for path in ["", "/x", "x/", "x//y", "x/../y", "x/./y", "x/%2e%2e/y", "x?y", "x#y", "x\\y"] {
    check(TelegramRelaySettings.fileURL(path: path) == nil, "bad path: \(path)")
}
let file = TelegramRelaySettings.fileRequest(path: "photos/file_1.jpg", secret: token)!
check(file.httpMethod == "GET" && file.value(forHTTPHeaderField: "Authorization") == "Bearer " + token, "file auth")
TelegramRelaySettings.disable()
check(!TelegramRelaySettings.enabled && TelegramRelaySettings.secret == nil, "disable clears secret")
TelegramRelaySettings.enabled = true
check(!TelegramRelaySettings.enabled, "cannot enable without secret")
print("TelegramRelay checks passed")

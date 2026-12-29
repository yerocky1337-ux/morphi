import Foundation

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

func httpResp(_ url: URL, _ code: Int) -> HTTPURLResponse {
    HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: nil)!
}

// 1. URL validation
expect((try? NoraServer10Client.normalizeBaseURL("https://demo.trycloudflare.com/"))?.absoluteString == "https://demo.trycloudflare.com", "https trimmed")
expect((try? NoraServer10Client.normalizeBaseURL("http://127.0.0.1:8780/"))?.absoluteString == "http://127.0.0.1:8780", "loopback http allowed")
expect((try? NoraServer10Client.normalizeBaseURL("http://localhost:8780"))?.absoluteString == "http://localhost:8780", "localhost http allowed")
do {
    _ = try NoraServer10Client.normalizeBaseURL("http://evil.example.com")
    expect(false, "non-loopback http must fail")
} catch let err as NoraServer10Error {
    expect(err == .insecureScheme, "expected insecureScheme")
}
do {
    _ = try NoraServer10Client.normalizeBaseURL("ftp://demo.trycloudflare.com")
    expect(false, "ftp must fail")
} catch {}

// 2. Auth, 401 refresh + retry, invite creation, logout
let suiteName = "nora.server10.test.\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suiteName)!
defer { defaults.removePersistentDomain(forName: suiteName) }
let tokenStore = InMemoryServer10TokenStore()

var notesCallCount = 0
var refreshCallCount = 0
var seenHeaders: [String] = []

let client = NoraServer10Client(defaults: defaults, tokens: tokenStore) { req, done in
    let path = req.url?.path ?? ""
    if let auth = req.value(forHTTPHeaderField: "Authorization") {
        seenHeaders.append("\(path):\(auth)")
    }
    switch path {
    case "/healthz":
        done(.success((Data(#"{"status":"ok","db":"ok","uptime_sec":12.3,"server_id":"srv-uuid-1","server_epoch":"ep-1"}"#.utf8), httpResp(req.url!, 200))))
    case "/api/v1/auth/login":
        let body = #"{"user":{"id":"u1","username":"owner","display_name":"Owner","role":"owner"},"access_token":"tok1","refresh_token":"ref1"}"#
        done(.success((Data(body.utf8), httpResp(req.url!, 200))))
    case "/api/v1/notes":
        notesCallCount += 1
        if notesCallCount == 1 {
            // Simulate expired access token -> triggers refresh + retry
            done(.success((Data(#"{"detail":"Token expired"}"#.utf8), httpResp(req.url!, 401))))
        } else {
            let body = #"{"items":[{"id":"n1","title":"","content":"remote note","category":"general"}]}"#
            done(.success((Data(body.utf8), httpResp(req.url!, 200))))
        }
    case "/api/v1/auth/refresh":
        refreshCallCount += 1
        let body = #"{"access_token":"tok2","refresh_token":"ref2"}"#
        done(.success((Data(body.utf8), httpResp(req.url!, 200))))
    case "/api/v1/admin/invites":
        let body = #"{"id":"inv1","invite_code":"INV-TEST-123456","role":"user","max_uses":1}"#
        done(.success((Data(body.utf8), httpResp(req.url!, 201))))
    case "/api/v1/auth/logout":
        done(.success((Data(#"{"status":"logged_out"}"#.utf8), httpResp(req.url!, 200))))
    default:
        done(.success((Data(#"{"detail":"not found"}"#.utf8), httpResp(req.url!, 404))))
    }
}

let sem1 = DispatchSemaphore(value: 0)
client.checkHealth(baseURL: "https://demo.trycloudflare.com") { res in
    if case .success(let h) = res {
        expect(h.status == "ok" && h.db == "ok", "health ok")
    } else {
        expect(false, "health should succeed")
    }
    sem1.signal()
}
sem1.wait()

let sem2 = DispatchSemaphore(value: 0)
client.login(baseURL: "https://demo.trycloudflare.com", username: "owner", password: "StrongPassword!123") { res in
    if case .success(let u) = res {
        expect(u.username == "owner" && u.role == "owner", "login user ok")
        expect(client.userId == "u1", "userId stored")
        expect(client.cacheNamespace?.hasSuffix("__u1") == true, "cacheNamespace isolated by userId")
        expect(client.isAuthenticated && client.isAdmin, "authenticated admin")
        expect(tokenStore.get(NoraServer10Client.accessTokenKey) == "tok1", "access stored in token store")
        expect(defaults.string(forKey: NoraServer10Client.accessTokenKey) == nil, "tokens never in UserDefaults")
    } else {
        expect(false, "login should succeed")
    }
    sem2.signal()
}
sem2.wait()

let sem3 = DispatchSemaphore(value: 0)
client.fetchNotes { res in
    if case .success(let notes) = res {
        expect(notes.count == 1 && notes[0].content == "remote note", "retried notes ok")
        expect(refreshCallCount == 1, "refresh called exactly once")
        expect(tokenStore.get(NoraServer10Client.accessTokenKey) == "tok2", "access rotated")
        expect(seenHeaders.contains("/api/v1/notes:Bearer tok2"), "retried with rotated token")
    } else {
        expect(false, "fetchNotes should succeed after refresh")
    }
    sem3.signal()
}
sem3.wait()

let sem4 = DispatchSemaphore(value: 0)
client.createInvite { res in
    if case .success(let inv) = res {
        expect(inv.inviteCode == "INV-TEST-123456", "invite created")
    } else {
        expect(false, "createInvite should succeed")
    }
    sem4.signal()
}
sem4.wait()

let sem5 = DispatchSemaphore(value: 0)
client.logout {
    expect(!client.isAuthenticated, "logged out")
    expect(tokenStore.get(NoraServer10Client.accessTokenKey) == nil, "access cleared")
    expect(tokenStore.get(NoraServer10Client.refreshTokenKey) == nil, "refresh cleared")
    sem5.signal()
}
sem5.wait()

// 3. Merge plan deduplication
let plan = NoraServer10Client.mergePlan(
    localNotes: ["shared", "local only", "local only"],
    remoteNotes: [
        NoraServer10Note(id: "1", title: "", content: "shared", category: "general"),
        NoraServer10Note(id: "2", title: "", content: "remote only", category: "general"),
    ],
    localMemory: [
        NoraServer10MemoryFact(factKey: "k1", factValue: "Likes coffee"),
        NoraServer10MemoryFact(factKey: "k2", factValue: "Lives in Almaty"),
    ],
    remoteMemory: [
        NoraServer10MemoryFact(factKey: "k1", factValue: "likes coffee"),
        NoraServer10MemoryFact(factKey: "k3", factValue: "Birthday May 12"),
    ]
)
expect(plan.notesToPush == ["local only"], "deduped notes push")
expect(plan.notesToPull.map(\.content) == ["remote only"], "notes pull")
expect(plan.memoryToPush.map(\.factKey) == ["k2"], "memory push")
expect(plan.memoryToPull.map(\.factKey) == ["k3"], "memory pull")

// 4. S0 Foundation: transient refresh failure preserves session, 401 clears it, URL change blocks token leak
let suiteS0 = "nora.server10.s0.\(UUID().uuidString)"
let defaultsS0 = UserDefaults(suiteName: suiteS0)!
defer { defaultsS0.removePersistentDomain(forName: suiteS0) }
let tokenStoreS0 = InMemoryServer10TokenStore()
var refreshMode = "network_error"
var leakedToWrongHost = false

let clientS0 = NoraServer10Client(defaults: defaultsS0, tokens: tokenStoreS0) { req, done in
    if req.url?.host == "other.trycloudflare.com" && req.value(forHTTPHeaderField: "Authorization") != nil {
        leakedToWrongHost = true
    }
    switch req.url?.path ?? "" {
    case "/api/v1/auth/login":
        let body = #"{"user":{"id":"u-s0","username":"rocky","display_name":"Rocky","role":"user"},"access_token":"a1","refresh_token":"r1"}"#
        done(.success((Data(body.utf8), httpResp(req.url!, 200))))
    case "/healthz":
        let body = #"{"status":"ok","db":"ok","uptime_sec":5.0,"server_id":"srv-s0","server_epoch":"ep-s0"}"#
        done(.success((Data(body.utf8), httpResp(req.url!, 200))))
    case "/api/v1/auth/refresh":
        if refreshMode == "network_error" {
            done(.failure(URLError(.timedOut)))
        } else if refreshMode == "http_503" {
            done(.success((Data(#"{"detail":"Tunnel offline"}"#.utf8), httpResp(req.url!, 503))))
        } else {
            done(.success((Data(#"{"detail":"Refresh revoked"}"#.utf8), httpResp(req.url!, 401))))
        }
    default:
        done(.success((Data(#"{"detail":"not found"}"#.utf8), httpResp(req.url!, 404))))
    }
}

let s0Login = DispatchSemaphore(value: 0)
clientS0.login(baseURL: "https://server-a.trycloudflare.com", username: "rocky", password: "StrongPassword!123") { res in
    if case .failure = res { expect(false, "s0 login failed") }
    s0Login.signal()
}
s0Login.wait()

let s0Health = DispatchSemaphore(value: 0)
clientS0.checkHealth { res in
    if case .success(let h) = res {
        expect(h.serverId == "srv-s0" && h.serverEpoch == "ep-s0", "s0 health serverId/serverEpoch parsed")
        expect(clientS0.serverId == "srv-s0", "s0 serverId stored")
        expect(clientS0.cacheNamespace == "srv_s0__u-s0", "s0 cacheNamespace uses serverId + userId")
    } else {
        expect(false, "s0 health failed")
    }
    s0Health.signal()
}
s0Health.wait()

// Changing baseURLString without re-login must refuse sending tokens to the new host.
clientS0.baseURLString = "https://other.trycloudflare.com"
let s0Mismatch = DispatchSemaphore(value: 0)
clientS0.fetchNotes { res in
    if case .failure(let err as NoraServer10Error) = res {
        expect(err == .serverMismatch, "expected serverMismatch on changed URL")
    } else {
        expect(false, "fetchNotes must fail with serverMismatch")
    }
    s0Mismatch.signal()
}
s0Mismatch.wait()
expect(!leakedToWrongHost, "tokens must never be sent to mismatched host")

// Restore original URL and verify transient refresh failures preserve tokens.
clientS0.baseURLString = "https://server-a.trycloudflare.com"
for mode in ["network_error", "http_503"] {
    refreshMode = mode
    let sem = DispatchSemaphore(value: 0)
    clientS0.refreshSession { res in
        if case .success = res { expect(false, "refresh should fail for \(mode)") }
        expect(clientS0.isAuthenticated, "session preserved after transient \(mode)")
        expect(tokenStoreS0.get(NoraServer10Client.refreshTokenKey) == "r1", "refresh token preserved")
        sem.signal()
    }
    sem.wait()
}

// Explicit 401 on refresh MUST clear session.
refreshMode = "http_401"
let s0Revoked = DispatchSemaphore(value: 0)
clientS0.refreshSession { res in
    if case .success = res { expect(false, "refresh should fail for 401") }
    expect(!clientS0.isAuthenticated, "session cleared on 401")
    expect(tokenStoreS0.get(NoraServer10Client.accessTokenKey) == nil, "access cleared on 401")
    expect(clientS0.userId == nil, "userId cleared on 401")
    expect(clientS0.serverId == nil, "serverId cleared on 401")
    expect(clientS0.serverEpoch == nil, "serverEpoch cleared on 401")
    s0Revoked.signal()
}
s0Revoked.wait()

print("NoraServer10Client tests: ALL PASSED")

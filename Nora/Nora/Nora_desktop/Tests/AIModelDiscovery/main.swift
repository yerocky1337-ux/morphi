import Foundation

func connection(_ provider: String, _ address: String, key: String = "test-key", scheme: String = "Bearer",
                required: Bool = true, folder: String = "") -> AIModelDiscovery.Connection {
    AIModelDiscovery.Connection(provider: provider, address: address, key: key, scheme: scheme,
                                requiresKey: required, folder: folder)
}

func request(_ connection: AIModelDiscovery.Connection) throws -> URLRequest {
    try AIModelDiscovery.endpoint(for: connection).request()
}

for (provider, address, expected) in [
    ("openai", "https://api.openai.com/v1", "https://api.openai.com/v1/models"),
    ("gemini", "https://generativelanguage.googleapis.com/v1beta/openai/", "https://generativelanguage.googleapis.com/v1beta/openai/models"),
    ("deepseek", "https://api.deepseek.com/v1", "https://api.deepseek.com/models"),
    ("groq", "https://api.groq.com/openai/v1", "https://api.groq.com/openai/v1/models"),
    ("mistral", "https://api.mistral.ai/v1", "https://api.mistral.ai/v1/models"),
    ("custom", "https://gateway.invalid/apps/keyless/v2/", "https://gateway.invalid/apps/keyless/v2/models"),
] {
    let built = try request(connection(provider, address))
    precondition(built.httpMethod == "GET" && built.url?.absoluteString == expected)
    precondition(built.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
    precondition(built.url?.absoluteString.contains("test-key") == false)
}

let claude = try AIModelDiscovery.endpoint(for: connection("claude", "https://api.anthropic.com/v1"))
let claudePage = claude.request(after: "newest")
precondition(claudePage.url?.path == "/v1/models")
precondition(claudePage.value(forHTTPHeaderField: "x-api-key") == "test-key" && claudePage.value(forHTTPHeaderField: "Authorization") == nil)
precondition(claudePage.value(forHTTPHeaderField: "anthropic-version") != nil)
precondition(URLComponents(url: claudePage.url!, resolvingAgainstBaseURL: false)?.queryItems?.contains(URLQueryItem(name: "after_id", value: "newest")) == true)

let router = try AIModelDiscovery.endpoint(for: connection("openrouter", "https://openrouter.ai/api/v1"))
let routerPage = router.request(offset: 200)
precondition(routerPage.url?.path == "/api/v1/models/user")
precondition(URLComponents(url: routerPage.url!, resolvingAgainstBaseURL: false)?.queryItems?.contains(URLQueryItem(name: "offset", value: "200")) == true)

let yandex = try request(connection("yandex", "https://llm.api.cloud.yandex.net/v1", scheme: "Api-Key", folder: "catalog42"))
precondition(yandex.url?.absoluteString == "https://ai.api.cloud.yandex.net/v1/models")
precondition(yandex.value(forHTTPHeaderField: "Authorization") == "Api-Key test-key")
precondition(yandex.value(forHTTPHeaderField: "x-project") == "catalog42")
precondition(AIModelDiscovery.folderID(in: "gpt://catalog42/yandexgpt/latest") == "catalog42")

let ollama = try request(connection("ollama", "http://localhost:11434/v1", key: "", required: false))
precondition(ollama.url?.absoluteString == "http://localhost:11434/v1/models" && ollama.value(forHTTPHeaderField: "Authorization") == nil)
precondition(AIModelDiscovery.sameOrigin("https://example.invalid:443/v1/", "https://example.invalid/v2"))
precondition(!AIModelDiscovery.sameOrigin("https://example.invalid/v1", "https://example.invalid.other/v1"))
precondition(!AIModelDiscovery.sameOrigin("https://example.invalid/v1", "http://example.invalid/v1"))
for address in ["http://remote.invalid/v1", "https://user:test@remote.invalid/v1", "https://remote.invalid/v1?key=x", "https://remote.invalid/v1#part", "file:///home"] {
    precondition((try? request(connection("custom", address))) == nil, address)
}
precondition((try? request(connection("claude", "https://api.anthropic.com.attacker.invalid/v1"))) == nil)
print("PASS: provider endpoints, account pagination, headers and secure credential routing")

let example = Data(#"{"data":[{"id":"models/gemini-pro"},{"id":"text-embedding-3-large"},{"id":"voice","architecture":{"output_modalities":["audio"]}},{"id":"image-only","output_modalities":["image"]},{"id":"fill-only","capabilities":{"completion_chat":false}},{"id":"mistral-latest","capabilities":{"completion_chat":true}},{"id":"archived","archived":true},{"id":"retired","lifecycle":"retired"},{"id":""}],"has_more":true,"last_id":"next"}"#.utf8)
let page = try AIModelDiscovery.page(from: example, status: 200)
precondition(AIModelDiscovery.chatModelIDs(in: page, provider: "gemini") == ["gemini-pro", "mistral-latest"])
precondition(page.has_more == true && page.last_id == "next")
let yandexPage = try AIModelDiscovery.page(from: Data(#"{"data":[{"id":"emb://catalog/model/latest"},{"id":"gpt://catalog/yandexgpt/latest"}]}"#.utf8), status: 200)
precondition(AIModelDiscovery.chatModelIDs(in: yandexPage, provider: "yandex") == ["gpt://catalog/yandexgpt/latest"])
for (status, expected) in [(401, AIModelDiscovery.Failure.authorization), (403, .authorization), (404, .unsupported), (200, .invalidResponse)] {
    do {
        _ = try AIModelDiscovery.page(from: Data("unexpected".utf8), status: status)
        fatalError("An invalid response was accepted")
    } catch { precondition(error.localizedDescription == expected.localizedDescription) }
}
print("PASS: response decoding, chat capability filtering and useful API failures")

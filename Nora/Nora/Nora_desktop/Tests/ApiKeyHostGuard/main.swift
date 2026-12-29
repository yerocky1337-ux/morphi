import Foundation

func check(_ condition: Bool, _ message: String) {
    precondition(condition, "FAIL: \(message)")
}

// 1. Canonical provider hosts pass over HTTPS.
check(ApiKeyHostGuard.isAllowed(url: URL(string: "https://api.openai.com/v1/chat/completions")!, forProvider: "openai"), "OpenAI HTTPS must pass")
check(ApiKeyHostGuard.isAllowed(url: URL(string: "https://api.anthropic.com/v1/messages")!, forProvider: "claude"), "Claude HTTPS must pass")
check(ApiKeyHostGuard.isAllowed(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models")!, forProvider: "gemini"), "Gemini HTTPS must pass")

// 2. Reject mismatched hosts and HTTP downgrade.
check(!ApiKeyHostGuard.isAllowed(url: URL(string: "https://evil.example.com/v1/chat/completions")!, forProvider: "openai"), "Foreign host must be blocked")
check(!ApiKeyHostGuard.isAllowed(url: URL(string: "http://api.openai.com/v1/chat/completions")!, forProvider: "openai"), "HTTP downgrade must be blocked")

// 3. Loopback HTTP allowed for Ollama.
check(ApiKeyHostGuard.isAllowed(url: URL(string: "http://127.0.0.1:11434/api/chat")!, forProvider: "ollama"), "Ollama loopback HTTP must pass")
check(!ApiKeyHostGuard.isAllowed(url: URL(string: "https://api.openai.com/v1/chat")!, forProvider: "ollama"), "Ollama must not send to OpenAI")

// 4. Custom provider pinned to configured host only.
let customBase = URL(string: "https://llm.my-company.internal/v1")!
check(ApiKeyHostGuard.isAllowed(url: URL(string: "https://llm.my-company.internal/v1/chat/completions")!, forProvider: "custom", customBaseURL: customBase), "Matching custom host must pass")
check(!ApiKeyHostGuard.isAllowed(url: URL(string: "https://other.my-company.internal/v1/chat/completions")!, forProvider: "custom", customBaseURL: customBase), "Mismatched custom host must fail")

// 5. Cross-host redirect blocked.
check(!ApiKeyHostGuard.shouldAllowRedirect(
    from: URL(string: "https://api.openai.com/v1/chat")!,
    to: URL(string: "https://attacker.example/steal")!,
    forProvider: "openai"
), "Cross-host redirect must be blocked")

print("PASS: ApiKeyHostGuard tests passed")

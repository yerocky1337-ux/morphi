import Foundation

// MARK: - S9: Strict API Key Host Allowlist Guard

enum ApiKeyHostGuard {
    static let providerHosts: [String: Set<String>] = [
        "openai": ["api.openai.com"],
        "anthropic": ["api.anthropic.com"],
        "claude": ["api.anthropic.com"],
        "gemini": ["generativelanguage.googleapis.com"],
        "deepseek": ["api.deepseek.com"],
        "groq": ["api.groq.com"],
        "openrouter": ["openrouter.ai"],
        "mistral": ["api.mistral.ai"],
        "yandex": ["llm.api.cloud.yandex.net", "ai.api.cloud.yandex.net"],
        "yandexgpt": ["llm.api.cloud.yandex.net", "ai.api.cloud.yandex.net"],
        "elevenlabs": ["api.elevenlabs.io"],
        "speechkit": ["tts.api.cloud.yandex.net", "stt.api.cloud.yandex.net"],
        "ollama": ["127.0.0.1", "localhost", "::1"]
    ]

    static func isLoopbackHost(_ host: String) -> Bool {
        let lower = host.lowercased()
        return lower == "localhost" || lower == "127.0.0.1" || lower == "::1"
    }

    /// Returns true only when the URL uses HTTPS (or HTTP solely for loopback) and matches the provider's allowlist.
    static func isAllowed(url: URL, forProvider provider: String, customBaseURL: URL? = nil) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              let rawHost = url.host?.lowercased(),
              !rawHost.isEmpty else {
            return false
        }

        let isLocal = isLoopbackHost(rawHost)
        if scheme == "http" {
            guard isLocal else { return false }
        } else if scheme != "https" {
            return false
        }

        let key = provider.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if key == "custom" || key == "openai_compatible" {
            guard let customBaseURL,
                  let customHost = customBaseURL.host?.lowercased() else {
                return false
            }
            return rawHost == customHost
        }

        guard let allowed = providerHosts[key] else {
            return false
        }
        return allowed.contains(rawHost)
    }

    /// Rejects cross-host HTTP redirects when Authorization / API key headers are attached.
    static func shouldAllowRedirect(from originalURL: URL, to redirectURL: URL, forProvider provider: String, customBaseURL: URL? = nil) -> Bool {
        guard let origHost = originalURL.host?.lowercased(),
              let nextHost = redirectURL.host?.lowercased(),
              origHost == nextHost else {
            return false
        }
        return isAllowed(url: redirectURL, forProvider: provider, customBaseURL: customBaseURL)
    }
}

import Foundation

enum AvatarVisionProtocol {
    static func supportsKimi(model: String, baseURL: String) -> Bool {
        let name = model.lowercased().split(separator: "/").last.map(String.init) ?? ""
        guard ["kimi-k3.1-pro", "kimi-k3.1-pro-highspeed"].contains(name),
              let parts = URLComponents(string: baseURL), parts.scheme?.lowercased() == "https",
              parts.host != nil, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil else { return false }
        return true
    }

    static func endpoint(baseURL: String) -> URL? {
        guard var parts = URLComponents(string: baseURL), parts.scheme?.lowercased() == "https",
              parts.host != nil, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil else { return nil }
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        parts.path += "/chat/completions"
        return parts.url
    }

    static func request(baseURL: String, model: String, key: String, content: [[String: Any]]) throws -> URLRequest? {
        guard !key.isEmpty, let url = endpoint(baseURL: baseURL) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["model": model, "messages": [["role": "user", "content": content]], "max_tokens": 1024])
        return request
    }

    static func recommendation(_ text: String, count: Int) -> (index: Int, exposure: Double)? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "```json", with: "").replacingOccurrences(of: "```", with: "")
        guard count > 0, let data = cleaned.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let index = json["frame"] as? Int, (1...count).contains(index),
              let exposure = json["exposure"] as? Double, exposure.isFinite,
              (-0.3...0.3).contains(exposure) else { return nil }
        return (index - 1, exposure)
    }
}

enum GeminiVideoProtocol {
    static func request(video: Data, key: String) throws -> URLRequest {
        let content: [[String: Any]] = [
            ["type": "video", "mime_type": "video/mp4", "data": video.base64EncodedString()],
            ["type": "text", "text": "Improve this avatar source video while preserving the same person, clothing, framing and background. Single continuous shot, stationary camera. For the first three seconds the person rests with a closed mouth, natural breathing and blinking. Then the person speaks naturally, with visible mouth movement and subtle facial and body motion. Keep the person clearly visible and facing the camera. No scene cuts."]
        ]
        let body: [String: Any] = ["model": "gemini-omni-1.1-flash", "input": [["type": "user_input", "content": content]], "response_format": ["type": "video", "resolution": "360p", "delivery": "inline"], "store": false]
        var request = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/interactions")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 600
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    static func output(from data: Data) -> Data? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              root["status"] as? String == "completed",
              let steps = root["steps"] as? [[String: Any]] else { return nil }
        for item in steps.filter({ ($0["type"] as? String) == "model_output" })
            .flatMap({ $0["content"] as? [[String: Any]] ?? [] }) {
            guard item["type"] as? String == "video",
                  item["mime_type"] == nil || item["mime_type"] as? String == "video/mp4",
                  let encoded = item["data"] as? String,
                  let video = Data(base64Encoded: encoded), !video.isEmpty else { continue }
            return video
        }
        return nil
    }
}

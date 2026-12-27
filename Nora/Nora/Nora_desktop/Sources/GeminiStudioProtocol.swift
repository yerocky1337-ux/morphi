import Foundation

enum GeminiStudioProtocol {
    enum Kind { case image, video }
    enum Output { case data(Data, String), file(String) }
    struct Model {
        let id: String
        let title: String
        let kind: Kind
    }
    static let models: [Model] = [
        Model(id: "gemini-nano-banana-2.1", title: "Nano Banana 2.1", kind: .image),
        Model(id: "gemini-3.1-flash-lite-image", title: "Nano Banana 2 Lite", kind: .image),
        Model(id: "gemini-3-pro-image", title: "Nano Banana Pro", kind: .image),
        Model(id: "gemini-omni-1.2-flash", title: "Gemini Omni 1.2 Flash", kind: .video)
    ]
    static let imageModel = "gemini-nano-banana-2.1"
    static let videoModel = "gemini-omni-1.2-flash"
    static let maxReference = 10 * 1024 * 1024
    static let maxResponse = 32 * 1024 * 1024
    static let host = "generativelanguage.googleapis.com"

    static func request(kind: Kind, prompt: String, reference: Data?, mime: String?, key: String, model: String? = nil) -> URLRequest? {
        let clean = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.utf8.count <= 20_000, !key.isEmpty else { return nil }
        let selected = model ?? (kind == .image ? imageModel : videoModel)
        guard models.contains(where: { $0.id == selected && $0.kind == kind }) else { return nil }
        var input: [[String: Any]] = [["type": "text", "text": clean]]
        if let reference {
            guard !reference.isEmpty, reference.count <= maxReference,
                  let mime, ["image/jpeg", "image/png", "image/webp", "video/mp4"].contains(mime) else { return nil }
            input.append(["type": mime.hasPrefix("image/") ? "image" : "video", "mime_type": mime,
                          "data": reference.base64EncodedString()])
        }
        let body: [String: Any] = ["model": selected,
                                   "input": input,
                                   "response_format": kind == .image ? ["type": "image", "mime_type": "image/png"] : ["type": "video", "delivery": "uri"]]
        guard let payload = try? JSONSerialization.data(withJSONObject: body),
              let url = URL(string: "https://\(host)/v1beta/interactions") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("2026-05-20", forHTTPHeaderField: "Api-Revision")
        request.httpBody = payload
        request.timeoutInterval = 300
        return request
    }

    static func modelListRequest(key: String, pageToken: String? = nil) -> URLRequest? {
        guard !key.isEmpty, (pageToken?.utf8.count ?? 0) <= 4096 else { return nil }
        var components = URLComponents(string: "https://\(host)/v1beta/models")!
        components.queryItems = [URLQueryItem(name: "pageSize", value: "1000")]
        if let pageToken { components.queryItems?.append(URLQueryItem(name: "pageToken", value: pageToken)) }
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.timeoutInterval = 30
        return request
    }

    static func modelPage(_ data: Data) -> (ids: Set<String>, next: String?)? {
        guard data.count <= 4 * 1024 * 1024,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = json["models"] as? [[String: Any]] else { return nil }
        let known = Set(models.map(\.id))
        let ids = Set(entries.compactMap { item -> String? in
            guard let name = item["name"] as? String, name.hasPrefix("models/") else { return nil }
            let id = String(name.dropFirst("models/".count))
            return known.contains(id) ? id : nil
        })
        let next = json["nextPageToken"] as? String
        guard (next?.utf8.count ?? 0) <= 4096 else { return nil }
        return (ids, next?.isEmpty == false ? next : nil)
    }

    static func fileID(_ raw: String) -> String? {
        // The REST guide also shows resource names such as "files/abc-123".
        // Reconstruct requests from the ID; never send credentials to the supplied URI.
        if raw.hasPrefix("files/") {
            let name = String(raw.dropFirst("files/".count))
            return validFileID(name) ? name : nil
        }
        guard let components = URLComponents(string: raw), components.scheme == "https", components.host == host,
              components.port == nil, components.user == nil, components.password == nil, components.fragment == nil else { return nil }
        let path = components.path
        guard path.hasPrefix("/v1beta/files/") else { return nil }
        var name = String(path.dropFirst("/v1beta/files/".count))
        if name.hasSuffix(":download") { name = String(name.dropLast(":download".count)) }
        guard validFileID(name) else { return nil }
        guard components.query == nil || components.query == "alt=media" else { return nil }
        return name
    }

    private static func validFileID(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 128 &&
            name.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }
    }

    static func output(_ data: Data, kind: Kind) -> Output? {
        guard data.count <= maxResponse,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["status"] as? String == "completed",
              let steps = json["steps"] as? [[String: Any]] else { return nil }
        for step in steps.reversed() where step["type"] as? String == "model_output" {
            for item in ((step["content"] as? [[String: Any]]) ?? []).reversed() {
                let type = kind == .image ? "image" : "video"
                guard item["type"] as? String == type, let mime = item["mime_type"] as? String,
                      (kind == .image ? ["image/png", "image/jpeg"].contains(mime) : mime == "video/mp4") else { continue }
                if let raw = item["data"] as? String, raw.utf8.count <= maxResponse,
                   let decoded = Data(base64Encoded: raw), !decoded.isEmpty, decoded.count <= maxResponse { return .data(decoded, mime) }
                if kind == .video, let raw = item["uri"] as? String, let id = fileID(raw) { return .file(id) }
            }
        }
        return nil
    }

    static func fileRequest(id: String, download: Bool, key: String) -> URLRequest? {
        let suffix = download ? ":download?alt=media" : ""
        guard fileID("https://\(host)/v1beta/files/\(id)") == id,
              let url = URL(string: "https://\(host)/v1beta/files/\(id)\(suffix)"), !key.isEmpty else { return nil }
        var request = URLRequest(url: url)
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.timeoutInterval = 65
        return request
    }
}

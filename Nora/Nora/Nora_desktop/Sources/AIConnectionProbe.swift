import Foundation

enum AIConnectionProbe {
    enum Validation {
        case valid
        case empty
        case malformed
    }

    static func validate(_ payload: Data, claude: Bool) -> Validation {
        guard let json = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any],
              json["error"] == nil,
              let entries = json[claude ? "content" : "choices"] as? [[String: Any]] else {
            return .malformed
        }
        for entry in entries {
            let text: String?
            if claude {
                text = entry["type"] as? String == "text" ? entry["text"] as? String : nil
            } else {
                text = (entry["message"] as? [String: Any])?["content"] as? String
            }
            if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return .valid
            }
        }
        return .empty
    }
}

import Foundation

enum TelegramWakeSettings {
    private static let key = "nora_telegram_wake_bot"

    private static func normalized(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("@") ? String(trimmed.dropFirst()) : trimmed
    }

    static func isValidBotName(_ raw: String) -> Bool {
        let name = normalized(raw)
        if name.isEmpty { return raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let bytes = Array(name.utf8)
        guard (5...32).contains(bytes.count), bytes.count == name.count,
              let first = bytes.first, (65...90).contains(first) || (97...122).contains(first),
              name.lowercased().hasSuffix("bot") else { return false }
        return bytes.allSatisfy { (65...90).contains($0) || (97...122).contains($0)
            || (48...57).contains($0) || $0 == 95 }
    }

    static var botName: String? {
        guard let raw = UserDefaults.standard.string(forKey: key), isValidBotName(raw) else { return nil }
        let name = normalized(raw)
        return name.isEmpty ? nil : name
    }

    static var link: URL? {
        guard let name = botName else { return nil }
        return URL(string: "https://t.me/\(name)?start=wake")
    }

    @discardableResult
    static func saveBotName(_ raw: String) -> Bool {
        guard isValidBotName(raw) else { return false }
        let name = normalized(raw)
        if name.isEmpty { UserDefaults.standard.removeObject(forKey: key) }
        else { UserDefaults.standard.set(name, forKey: key) }
        return true
    }
}

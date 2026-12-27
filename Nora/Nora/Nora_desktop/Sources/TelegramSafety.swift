import Foundation

enum TelegramSafety {
    static func privateSender(chatID: Int64, chatType: String?, senderID: Int64?) -> Bool {
        chatType == "private" && senderID == chatID
    }

    static func fresh(timestamp: TimeInterval?, now: Date = Date()) -> Bool {
        guard let timestamp else { return false }
        let age = now.timeIntervalSince1970 - timestamp
        return age >= -10 && age <= 60
    }

    static func confirms(_ text: String, code: String, expires: Date, now: Date, allowed: Bool) -> Bool {
        let parts = text.split(whereSeparator: { $0.isWhitespace })
        return parts.count == 2 && parts[0] == "/confirm" && parts[1] == code && expires > now && allowed
    }
}

/// A paired chat can leave one request for someone at the Mac to review.
struct TelegramWindowRequest {
    let id = UUID()
    let text: String
    private let expires: Date

    init?(_ text: String, now: Date = Date()) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.utf16.count <= 600,
              !cleaned.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0)
              }) else { return nil }
        self.text = cleaned
        expires = now.addingTimeInterval(180)
    }

    func isFresh(at now: Date = Date()) -> Bool { now < expires }
}

struct TelegramCallbackStore {
    private struct Entry { let command: String; let owner: Int64; let expires: Date }
    private var entries: [String: Entry] = [:]
    private let limit = 128

    mutating func issue(_ command: String, owner: Int64, now: Date = Date(), ttl: TimeInterval = 600) -> String {
        entries = entries.filter { $0.value.expires > now }
        if entries.count >= limit, let oldest = entries.min(by: { $0.value.expires < $1.value.expires })?.key {
            entries.removeValue(forKey: oldest)
        }
        let id = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        entries[id] = Entry(command: command, owner: owner, expires: now.addingTimeInterval(min(600, max(0, ttl))))
        return id
    }

    mutating func consume(_ id: String, owner: Int64, now: Date = Date()) -> String? {
        guard let entry = entries[id], entry.owner == owner, entry.expires > now else { return nil }
        entries.removeValue(forKey: id)
        return entry.command
    }

    mutating func clear() { entries.removeAll() }
}

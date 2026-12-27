import Foundation

struct ScheduledDigestOutbox: Codable {
    struct Entry: Codable {
        var id: String
        var taskID: String
        var chatID: Int64
        var botHash: String
        var text: String
        var expires: Date
        var retryAt: Date
        var attempts = 0
        var delivered = false
    }

    var entries: [Entry] = []

    mutating func enqueue(_ entry: Entry) {
        guard !entries.contains(where: { $0.id == entry.id }) else { return }
        entries.append(entry)
    }

    mutating func prune(now: Date, chatID: Int64?, botHash: String?) {
        entries.removeAll { entry in
            if entry.expires <= now { return true }
            guard let chatID, let botHash else { return false }
            return entry.chatID != chatID || entry.botHash != botHash
        }
    }

    func next(now: Date, excluding: Set<String>) -> Entry? {
        entries.first { !$0.delivered && $0.retryAt <= now && $0.expires > now && !excluding.contains($0.id) }
    }

    mutating func complete(id: String, success: Bool, now: Date) {
        guard let index = entries.firstIndex(where: { $0.id == id }), !entries[index].delivered else { return }
        if success {
            entries[index].delivered = true
            entries[index].text = ""
        } else {
            entries[index].attempts += 1
            let delay = min(900.0, 30.0 * pow(2.0, Double(min(entries[index].attempts - 1, 5))))
            entries[index].retryAt = now.addingTimeInterval(delay)
        }
    }
}

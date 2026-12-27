import Foundation

enum ConversationContext {
    static let maxBytes = 16_384
    static let maxExchanges = 24
    private static let maxMessageBytes = 2_048

    private static func clipped(_ text: String, bytes: Int) -> String {
        guard text.utf8.count > bytes else { return text }
        var result = ""
        var used = 0
        for character in text {
            let width = String(character).utf8.count
            guard used + width <= bytes else { break }
            result.append(character)
            used += width
        }
        return result
    }

    static func build(_ exchanges: [(said: String, reply: String)], remark: String? = nil) -> String {
        let note = remark.map { "Нора (сама, только что): " + clipped($0, bytes: 512) }
        var parts: [String] = []
        var used = note.map { $0.utf8.count } ?? 0
        for exchange in exchanges.suffix(maxExchanges).reversed() {
            let part = "Пользователь: " + clipped(exchange.said, bytes: maxMessageBytes)
                + "\nНора: " + clipped(exchange.reply, bytes: maxMessageBytes)
            let separator = (parts.isEmpty && note == nil) ? 0 : 1
            guard used + separator + part.utf8.count <= maxBytes else { break }
            parts.append(part)
            used += separator + part.utf8.count
        }
        parts.reverse()
        if let note { parts.append(note) }
        return parts.joined(separator: "\n")
    }
}

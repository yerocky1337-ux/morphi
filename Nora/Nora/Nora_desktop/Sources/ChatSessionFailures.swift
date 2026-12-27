import Foundation

struct ChatSessionFailures {
    struct Failure {
        let date: Date
        let message: String
        let hadReply: Bool
        let canRetry: Bool
    }

    private var byConversation: [String: [Int: Failure]] = [:]

    mutating func replace(_ failures: [Int: Failure], for conversation: String) {
        byConversation[conversation] = failures.isEmpty ? nil : failures
    }

    func failure(in conversation: String, at index: Int, date: Date) -> Failure? {
        guard let failure = byConversation[conversation]?[index], failure.date == date else { return nil }
        return failure
    }
}

import Foundation

struct ChatStreamStamp {
    let revision: Int
    let count: Int
    let exchangeID: UUID
    let steps: [String]

    func canUpdate(with next: ChatStreamStamp) -> Bool {
        revision + 1 == next.revision && count == next.count
            && exchangeID == next.exchangeID && steps == next.steps
    }
}

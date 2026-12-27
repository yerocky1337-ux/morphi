import Foundation

let exchange = UUID()
let previous = ChatStreamStamp(revision: 10, count: 10000, exchangeID: exchange, steps: [])
precondition(previous.canUpdate(with: .init(revision: 11, count: 10000, exchangeID: exchange, steps: [])))
precondition(!previous.canUpdate(with: .init(revision: 12, count: 10000, exchangeID: exchange, steps: [])))
precondition(!previous.canUpdate(with: .init(revision: 11, count: 1, exchangeID: exchange, steps: [])))
precondition(!previous.canUpdate(with: .init(revision: 11, count: 10000, exchangeID: UUID(), steps: [])))
precondition(!previous.canUpdate(with: .init(revision: 11, count: 10000, exchangeID: exchange, steps: ["fixture"])))
print("PASS: only consecutive chunks of the same conversation row are reused")

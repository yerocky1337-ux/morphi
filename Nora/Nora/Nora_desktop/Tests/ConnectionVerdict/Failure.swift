import Foundation

enum AITextStream {
    enum Failure: Error {
        case address, key, forbidden, model(String), rateLimit(TimeInterval?), server(Int), http(Int)
        case timeout(receiving: Bool), network(Int), invalid, empty, interrupted
    }
}

import Foundation

struct SectionHistory {
    struct Destination: Equatable {
        let screen: Int
        let settingsTab: String?
    }

    private(set) var current: Destination?
    private var previous: [Destination] = []
    var canGoBack: Bool { !previous.isEmpty }

    mutating func visit(_ destination: Destination) {
        guard current != destination else { return }
        if let current { previous.append(current) }
        if previous.count > 100 { previous.removeFirst() }
        current = destination
    }

    mutating func goBack() -> Destination? {
        guard let destination = previous.popLast() else { return nil }
        current = destination
        return destination
    }
}

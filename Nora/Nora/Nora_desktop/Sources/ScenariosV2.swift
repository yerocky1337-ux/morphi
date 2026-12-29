import Foundation

struct ScenarioVariable: Codable {
    let name: String
    let value: Int
}

struct ScenarioCondition: Codable {
    enum Comparison: String, Codable { case equal, less, greater }
    let variable: String
    let comparison: Comparison
    let value: Int

    func evaluate(_ variables: [String: Int]) throws -> Bool {
        guard let current = variables[variable] else { throw ScenarioV2.Failure.invalid }
        switch comparison {
        case .equal: return current == value
        case .less: return current < value
        case .greater: return current > value
        }
    }
}

struct ScenarioSchedule: Codable {
    let hour: Int
    let minute: Int

    func next(after date: Date, calendar: Calendar = .current) -> Date? {
        calendar.nextDate(after: date, matching: DateComponents(hour: hour, minute: minute),
                          matchingPolicy: .nextTime)
    }
}

struct ScenarioV2Node: Codable {
    enum Operation: Codable {
        case assign(ScenarioVariable, next: String?)
        case add(ScenarioVariable, next: String?)
        case branch(ScenarioCondition, yes: String, no: String)
        case emit(String, next: String?)
    }
    let id: String
    let operation: Operation
}

struct ScenarioV2: Codable {
    enum Failure: Error { case invalid, exhausted, overflow }
    let start: String
    let variables: [ScenarioVariable]
    let nodes: [ScenarioV2Node]
    let schedule: ScenarioSchedule?

    private func validate() throws {
        if let s = schedule {
            guard (0..<24).contains(s.hour), (0..<60).contains(s.minute) else { throw Failure.invalid }
        }
        let ids = Set(nodes.map { $0.id })
        let names = Set(variables.map { $0.name })
        guard ids.count == nodes.count, ids.contains(start), !ids.contains(""),
              names.count == variables.count, !names.contains("") else { throw Failure.invalid }
        for node in nodes {
            let targets: [String?]
            switch node.operation {
            case let .assign(v, next), let .add(v, next):
                guard names.contains(v.name) else { throw Failure.invalid }
                targets = [next]
            case let .branch(condition, yes, no):
                guard names.contains(condition.variable) else { throw Failure.invalid }
                targets = [yes, no]
            case let .emit(_, next): targets = [next]
            }
            guard targets.compactMap({ $0 }).allSatisfy(ids.contains) else { throw Failure.invalid }
        }
    }

    func exportJSON() throws -> Data {
        try validate()
        return try JSONEncoder().encode(self)
    }

    static func importJSON(_ data: Data) throws -> Self {
        let graph = try JSONDecoder().decode(Self.self, from: data)
        try graph.validate()
        return graph
    }

    struct Engine {
        private let operations: [String: ScenarioV2Node.Operation]
        private var remaining: Int
        private(set) var variables: [String: Int]
        private(set) var current: String?

        init(_ graph: ScenarioV2, limit: Int = 1000) throws {
            try graph.validate()
            remaining = limit
            current = graph.start
            variables = Dictionary(uniqueKeysWithValues: graph.variables.map { ($0.name, $0.value) })
            operations = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0.operation) })
        }

        // Output is plain text. A nil current node indicates completion.
        @discardableResult
        mutating func step() throws -> String? {
            guard let id = current, let operation = operations[id] else { return nil }
            guard remaining > 0 else { throw Failure.exhausted }
            remaining -= 1
            switch operation {
            case let .assign(v, next):
                variables[v.name] = v.value
                current = next
            case let .add(v, next):
                let result = variables[v.name, default: 0].addingReportingOverflow(v.value)
                guard !result.overflow else { throw Failure.overflow }
                variables[v.name] = result.partialValue
                current = next
            case let .branch(condition, yes, no):
                current = try condition.evaluate(variables) ? yes : no
            case let .emit(text, next):
                current = next
                return text
            }
            return nil
        }
    }
}

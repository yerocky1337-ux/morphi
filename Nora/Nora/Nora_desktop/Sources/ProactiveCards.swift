import Foundation

enum ProactiveCardKind: String, CaseIterable, Codable, Sendable {
    case morning, evening, deadline, weather
}

struct ProactiveCard: Sendable {
    let kind: ProactiveCardKind
    let id: String // Unique per occurrence, e.g. a morning date or deadline ID.
    let text: String
    fileprivate var key: String { kind.rawValue + ":" + id }
}

struct ProactiveCardPolicy: Codable, Sendable {
    var quietMode = false
    var quietStart = 22
    var quietEnd = 8
    var cooldown: TimeInterval = 1800
    var dailyLimit = 4
    var enabled = Set(ProactiveCardKind.allCases)

    func quiet(at hour: Int) -> Bool {
        quietMode || (quietStart <= quietEnd
            ? hour >= quietStart && hour < quietEnd
            : hour >= quietStart || hour < quietEnd)
    }
}

final class ProactiveCardEngine {
    private struct State: Codable {
        var policy = ProactiveCardPolicy()
        var last: Date?
        var count = 0
        var snoozed = [String: Date]()
        var dismissed = Set<String>()
    }

    private let file: URL
    private let calendar: Calendar
    private var state: State
    var policy: ProactiveCardPolicy { state.policy }

    init(file: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Nora/cards.json"),
         calendar: Calendar = .current) throws {
        self.file = file
        self.calendar = calendar
        do { state = try JSONDecoder().decode(State.self, from: Data(contentsOf: file)) }
        catch CocoaError.fileReadNoSuchFile { state = State() }
    }

    private func update(_ body: (inout State) -> Void) throws {
        var next = state
        body(&next)
        try PrivateSecretsFile.replace(JSONEncoder().encode(next), at: file)
        state = next
    }

    func configure(_ policy: ProactiveCardPolicy) throws {
        try update { $0.policy = policy }
    }

    func snooze(_ card: ProactiveCard, until date: Date) throws {
        try update { $0.snoozed[card.key] = date }
    }

    func dismiss(_ card: ProactiveCard) throws {
        try update {
            $0.snoozed[card.key] = nil
            $0.dismissed.insert(card.key)
        }
    }

    func present(_ card: ProactiveCard, now: Date = Date()) throws -> Bool {
        guard policy.enabled.contains(card.kind), !policy.quiet(at: calendar.component(.hour, from: now)),
              !state.dismissed.contains(card.key), (state.snoozed[card.key] ?? .distantPast) <= now
        else { return false }
        var count = 0
        if let last = state.last {
            guard now.timeIntervalSince(last) >= max(0, policy.cooldown) else { return false }
            if calendar.isDate(now, inSameDayAs: last) { count = state.count }
        }
        guard count < policy.dailyLimit else { return false }
        try update {
            $0.last = now
            $0.count = count + 1
            $0.snoozed[card.key] = nil
        }
        return true
    }
}

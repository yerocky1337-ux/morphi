import Foundation

/// Независимые от частоты тиков сроки. Старые TimerItem остаются читаемыми.
struct TimerDeadlines: Codable {
    private var deadlines: [String: Date] = [:]

    mutating func start(_ id: String, remaining: Double, now: Date) {
        guard remaining.isFinite, remaining > 0 else { stop(id); return }
        deadlines[id] = now.addingTimeInterval(remaining)
    }

    mutating func stop(_ id: String) { deadlines[id] = nil }

    func remaining(_ id: String, total: Double, now: Date) -> Double? {
        guard let date = deadlines[id] else { return nil }
        return max(0, min(total, ceil(date.timeIntervalSince(now))))
    }
}

import Foundation

let suite = "nora-pistachio-" + UUID().uuidString
let storage = UserDefaults(suiteName: suite)!
defer { storage.removePersistentDomain(forName: suite) }
precondition(PistachioStyle.allCases.count == 6)
storage.set("unknown", forKey: PistachioStyle.key)
precondition(PistachioStyle.preferred(in: storage) == .pistachio)
for style in PistachioStyle.allCases {
    style.choose(in: storage)
    precondition(PistachioStyle.preferred(in: storage) == style)
    precondition(style.hasLandscape == (style == .glass || style == .spatial))
    precondition(style.hasRail == (style == .organic || style == .spatial))
}
precondition(NoraFlowState.allCases.map(\.title) == ["Ожидание", "Слушаю", "Думаю", "Отвечаю"])
precondition(NoraFlowState.allCases.allSatisfy { $0.period.isFinite && $0.period > 0 })
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
let start = calendar.date(from: DateComponents(year: 2026, month: 3, day: 29))!
let now = start.addingTimeInterval(3600)
let nextDay = calendar.date(byAdding: .day, value: 1, to: start)!
func check(_ filter: PistachioTaskFilter, _ due: Date?, _ done: Bool = false, _ priority: Int = 1) -> Bool {
    filter.includes(due: due, priority: priority, done: done, now: now, calendar: calendar)
}
precondition(check(.today, nil) && check(.today, start, true))
precondition(check(.today, nextDay.addingTimeInterval(-1)) && !check(.today, nextDay))
precondition(!check(.today, nil, true) && check(.completed, nil, true))
precondition(PistachioTaskFilter.today.includes(due: nil, priority: 1, done: true, completedAt: start, now: now, calendar: calendar))
precondition(!PistachioTaskFilter.today.includes(due: nil, priority: 1, done: true, completedAt: start, now: nextDay, calendar: calendar))
precondition(check(.overdue, start.addingTimeInterval(-1)) && !check(.overdue, start.addingTimeInterval(-1), true))
precondition(check(.upcoming, nextDay) && !check(.upcoming, start))
precondition(check(.important, nil, false, 2) && !check(.important, nil, false, 1))
precondition(check(.completed, nil, true) && !check(.completed, nil))
precondition(check(.all, nil) && check(.all, nextDay, true))
print("PASS: six overview styles, voice states, task dates across daylight saving and filters")

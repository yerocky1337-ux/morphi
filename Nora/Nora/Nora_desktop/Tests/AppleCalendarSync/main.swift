import Foundation

let engine = AppleCalendarSyncEngine(selectedCalendarIDs: ["a", "b"])
func event(_ calendar: String) -> CalendarSyncEvent {
    .init(mapping: .init(calendarID: calendar, externalID: "1"), title: "Meet",
          start: .distantPast, end: .distantFuture)
}
let a = event("a"), b = event("b")
let first = try engine.diff(local: [b], apple: [a, a, event("c")])
precondition(first.changes.count == 2 && first.changes.map(\.destination) == [.local, .apple])
let same = try engine.diff(local: [a], apple: [event("a")])
precondition(same.changes.isEmpty && same.conflicts.isEmpty)
var l = a, r = a
l.title = "Local"
r.title = "Apple"
let modified = try engine.diff(local: [l], apple: [a], baseline: [a])
precondition(modified.changes.first?.event == l)
let conflict = try engine.diff(local: [l], apple: [r], baseline: [a]).conflicts[0]
precondition(conflict.local == l && conflict.apple == r)
precondition(conflict.resolve(.apple).event == r && conflict.resolve(.local).destination == .apple)
let deleted = try engine.diff(local: [], apple: [a], baseline: [a])
precondition(deleted.changes.count == 1 && deleted.changes[0].event == nil)
let removal = try engine.diff(local: [], apple: [r], baseline: [a])
precondition(removal.conflicts.count == 1 && removal.changes.isEmpty)
do {
    _ = try engine.diff(local: [l, a], apple: [])
    fatalError("Ambiguous duplicate accepted")
} catch AppleCalendarSyncEngine.SyncError.duplicateVersion {}

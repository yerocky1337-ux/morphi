import Foundation

func check(_ condition: Bool, _ message: String) {
    precondition(condition, "FAIL: \(message)")
}

var quiet = false
var delivered: [NoraNotificationItem] = []
var handledActions: [(String, NoraNotificationAction)] = []

let center = UnifiedNotificationCenter(
    quietModeProvider: { quiet },
    deliverySink: { delivered.append($0) },
    actionHandler: { item, action in handledActions.append((item.canonicalKey, action)) }
)

let base = Date(timeIntervalSince1970: 1_767_000_000)

// 1. Strict deduplication by canonicalKey.
let r1 = NoraNotificationItem(canonicalKey: "rem:1", kind: .reminder, title: "Вода", body: "Выпить стакан воды", createdAt: base)
check(center.post(r1, now: base) == .delivered, "First post must deliver")
check(center.post(r1, now: base.addingTimeInterval(5)) == .suppressedDuplicate, "Duplicate post must be suppressed")
check(delivered.count == 1, "Sink should only receive 1 notification")

// 2. Quiet mode suppresses regular notifications but lets alarms through.
quiet = true
let d1 = NoraNotificationItem(canonicalKey: "digest:morning", kind: .digest, title: "Дайджест", body: "Утро", createdAt: base)
let a1 = NoraNotificationItem(canonicalKey: "alarm:7am", kind: .alarm, title: "Будильник", body: "07:00", createdAt: base)
check(center.post(d1, now: base) == .suppressedQuietMode, "Digest must be suppressed in quiet mode")
check(center.post(a1, now: base) == .delivered, "Alarm must bypass quiet mode")

// 3. Snooze & Done actions.
quiet = false
check(center.handleAction(.snooze(minutes: 15), forCanonicalKey: "rem:1", now: base), "Snooze should succeed")
check(center.post(r1, now: base.addingTimeInterval(60)) == .suppressedDuplicate, "Snoozed item must not re-fire early")
check(center.handleAction(.done, forCanonicalKey: "rem:1", now: base), "Done should succeed")
check(handledActions.count == 2, "Expected 2 action callbacks")
check(!center.activeItems().contains(where: { $0.canonicalKey == "rem:1" }), "Completed item must leave active list")

print("PASS: UnifiedNotificationCenter tests passed")

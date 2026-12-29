import Foundation

struct CalendarSyncMapping: Codable, Hashable, Sendable {
    let calendarID: String
    let externalID: String
    let localID: String

    init(calendarID: String, externalID: String, localID: String? = nil) {
        self.calendarID = calendarID
        self.externalID = externalID
        self.localID = localID ?? "apple:\(calendarID.utf8.count):\(calendarID):\(externalID)"
    }

    // Temporary external key until the calendar adapter returns its assigned ID.
    static func pending(calendarID: String, localID: String) -> Self {
        Self(calendarID: calendarID, externalID: "pending:" + localID, localID: localID)
    }
}

struct CalendarSyncEvent: Codable, Equatable, Sendable {
    let mapping: CalendarSyncMapping
    var title: String
    var start: Date
    var end: Date
    var notes: String = ""
}

enum CalendarConflictResolution: Sendable { case local, apple }

struct CalendarSyncConflict: Sendable {
    let mapping: CalendarSyncMapping
    let local: CalendarSyncEvent?
    let apple: CalendarSyncEvent?

    func resolve(_ choice: CalendarConflictResolution) -> AppleCalendarSyncEngine.Change {
        switch choice {
        case .local: return .init(destination: .apple, mapping: mapping, event: local)
        case .apple: return .init(destination: .local, mapping: mapping, event: apple)
        }
    }
}

struct AppleCalendarSyncEngine: Sendable {
    struct Change: Sendable {
        enum Destination: Sendable { case local, apple }
        let destination: Destination
        let mapping: CalendarSyncMapping
        let event: CalendarSyncEvent? // nil means deletion
    }

    struct Diff: Sendable {
        var changes = [Change]()
        var conflicts = [CalendarSyncConflict]()
    }

    enum SyncError: Error { case inconsistentMapping, duplicateVersion }
    let selectedCalendarIDs: Set<String>

    // Complete snapshots only. Supply the same confirmed mapping on both sides.
    // Advance baseline only after the adapter acknowledges the changes.
    func diff(local: [CalendarSyncEvent], apple: [CalendarSyncEvent],
              baseline: [CalendarSyncEvent] = []) throws -> Diff {
        var byLocal = [String: CalendarSyncMapping]()
        var byExternal = [String: CalendarSyncMapping]()
        func index(_ events: [CalendarSyncEvent]) throws -> [String: CalendarSyncEvent] {
            var result = [String: CalendarSyncEvent]()
            for event in events where selectedCalendarIDs.contains(event.mapping.calendarID) {
                let key = event.mapping
                let external = CalendarSyncMapping(calendarID: key.calendarID, externalID: key.externalID).localID
                guard byLocal[key.localID, default: key] == key,
                      byExternal[external, default: key] == key else { throw SyncError.inconsistentMapping }
                byLocal[key.localID] = key
                byExternal[external] = key
                if let old = result.updateValue(event, forKey: key.localID), old != event {
                    throw SyncError.duplicateVersion
                }
            }
            return result
        }
        let l = try index(local)
        let a = try index(apple)
        let b = try index(baseline)
        var plan = Diff()
        for id in byLocal.keys.sorted() where l[id] != a[id] {
            guard let mapping = byLocal[id] else { continue }
            let pair = CalendarSyncConflict(mapping: mapping, local: l[id], apple: a[id])
            if l[id] == b[id] { plan.changes.append(pair.resolve(.apple)) }
            else if a[id] == b[id] { plan.changes.append(pair.resolve(.local)) }
            else { plan.conflicts.append(pair) }
        }
        return plan
    }
}

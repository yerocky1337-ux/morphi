import Foundation

// MARK: - L12: Shared Calendar Desktop Sync Client

enum SharedCalendarRole: String, Codable, Sendable {
    case owner
    case editor
    case viewer
}

struct SharedCalendarEntry: Codable, Equatable, Identifiable, Sendable {
    let id: String
    var title: String
    var startDate: Date
    var endDate: Date
    var updatedBy: String
    var revision: Int
}

final class SharedCalendarClient {
    let accountID: String
    private(set) var role: SharedCalendarRole?
    private(set) var events: [String: SharedCalendarEntry] = [:]

    init(accountID: String, role: SharedCalendarRole?) {
        self.accountID = accountID
        self.role = role
    }

    func applyRemoteEvents(_ remote: [SharedCalendarEntry]) {
        guard role != nil else {
            events.removeAll()
            return
        }
        for item in remote {
            if let existing = events[item.id], existing.revision > item.revision {
                continue
            }
            events[item.id] = item
        }
    }

    func canEdit() -> Bool {
        role == .owner || role == .editor
    }

    func revokeAccess() {
        role = nil
        events.removeAll()
    }
}

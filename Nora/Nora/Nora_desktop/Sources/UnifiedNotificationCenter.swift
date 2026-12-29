import Foundation
#if canImport(UserNotifications) && !UNIFIED_NOTIFICATIONS_TEST
import UserNotifications
#endif

// MARK: - F33: Unified Notification Center

enum NoraNotificationKind: String, Codable, CaseIterable, Sendable {
    case reminder
    case alarm
    case digest
    case proactive
    case weatherAlert
}

enum NoraNotificationAction: Equatable, Sendable {
    case snooze(minutes: Int)
    case done
}

struct NoraNotificationItem: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let canonicalKey: String
    let kind: NoraNotificationKind
    let title: String
    let body: String
    let createdAt: Date
    let bypassesQuietMode: Bool
    var snoozedUntil: Date?
    var completedAt: Date?

    init(
        id: String = UUID().uuidString,
        canonicalKey: String,
        kind: NoraNotificationKind,
        title: String,
        body: String,
        createdAt: Date = Date(),
        bypassesQuietMode: Bool? = nil,
        snoozedUntil: Date? = nil,
        completedAt: Date? = nil
    ) {
        self.id = id
        self.canonicalKey = canonicalKey
        self.kind = kind
        self.title = title
        self.body = body
        self.createdAt = createdAt
        self.bypassesQuietMode = bypassesQuietMode ?? (kind == .alarm)
        self.snoozedUntil = snoozedUntil
        self.completedAt = completedAt
    }
}

enum NoraNotificationPostResult: Equatable, Sendable {
    case delivered
    case suppressedDuplicate
    case suppressedQuietMode
}

/// Единый центр уведомлений с дедупликацией по canonicalKey, тихим режимом и действиями «Отложить» / «Готово».
final class UnifiedNotificationCenter {
    static let shared = UnifiedNotificationCenter()
    typealias DeliverySink = (NoraNotificationItem) -> Void
    typealias ActionHandler = (NoraNotificationItem, NoraNotificationAction) -> Void

    private let lock = NSLock()
    private var itemsByKey: [String: NoraNotificationItem] = [:]
    private var quietModeProvider: () -> Bool
    private var deliverySink: DeliverySink?
    private var actionHandler: ActionHandler?

    init(
        quietModeProvider: @escaping () -> Bool = { false },
        deliverySink: DeliverySink? = nil,
        actionHandler: ActionHandler? = nil
    ) {
        self.quietModeProvider = quietModeProvider
        self.deliverySink = deliverySink
        self.actionHandler = actionHandler
    }

    func configure(
        quietModeProvider: @escaping () -> Bool,
        deliverySink: DeliverySink? = nil,
        actionHandler: ActionHandler? = nil
    ) {
        lock.lock()
        self.quietModeProvider = quietModeProvider
        if let deliverySink { self.deliverySink = deliverySink }
        if let actionHandler { self.actionHandler = actionHandler }
        lock.unlock()
    }

    @discardableResult
    func post(_ item: NoraNotificationItem, now: Date = Date()) -> NoraNotificationPostResult {
        lock.lock()
        let isQuiet = quietModeProvider()
        if let existing = itemsByKey[item.canonicalKey] {
            // Duplicate while still active (not completed and snooze elapsed or still pending)
            if existing.completedAt == nil {
                if let until = existing.snoozedUntil, now < until {
                    lock.unlock()
                    return .suppressedDuplicate
                }
                if existing.snoozedUntil == nil {
                    lock.unlock()
                    return .suppressedDuplicate
                }
            }
        }
        if isQuiet && !item.bypassesQuietMode {
            itemsByKey[item.canonicalKey] = item
            lock.unlock()
            return .suppressedQuietMode
        }
        itemsByKey[item.canonicalKey] = item
        let sink = deliverySink
        lock.unlock()

        if let sink {
            sink(item)
        } else {
            deliverSystemNotificationIfAvailable(item)
        }
        return .delivered
    }

    @discardableResult
    func handleAction(_ action: NoraNotificationAction, forCanonicalKey key: String, now: Date = Date()) -> Bool {
        lock.lock()
        guard var item = itemsByKey[key] else {
            lock.unlock()
            return false
        }
        switch action {
        case .snooze(let minutes):
            item.snoozedUntil = now.addingTimeInterval(Double(max(1, minutes)) * 60.0)
        case .done:
            item.completedAt = now
            item.snoozedUntil = nil
        }
        itemsByKey[key] = item
        let handler = actionHandler
        lock.unlock()

        handler?(item, action)
        return true
    }

    func activeItems() -> [NoraNotificationItem] {
        lock.lock()
        defer { lock.unlock() }
        return itemsByKey.values
            .filter { $0.completedAt == nil }
            .sorted { $0.createdAt > $1.createdAt }
    }

    func clearAll() {
        lock.lock()
        itemsByKey.removeAll()
        lock.unlock()
    }

    private func deliverSystemNotificationIfAvailable(_ item: NoraNotificationItem) {
        #if canImport(UserNotifications) && !UNIFIED_NOTIFICATIONS_TEST
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let content = UNMutableNotificationContent()
        content.title = item.title
        content.body = item.body
        content.sound = item.kind == .alarm ? .defaultCritical : .default
        content.userInfo = ["canonicalKey": item.canonicalKey, "kind": item.kind.rawValue]
        content.categoryIdentifier = "nora.unified.actions"
        let request = UNNotificationRequest(identifier: item.canonicalKey, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
        #endif
    }
}

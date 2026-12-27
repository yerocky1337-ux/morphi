import Foundation

let center = NotificationCenter()
let event = Notification.Name("fixture")
let sender = NSObject()
final class Counter: @unchecked Sendable {
    var count = 0
}
let counter = Counter()
for cycle in 1...20 {
    var subscriptions: NotificationSubscriptions? = NotificationSubscriptions(center: center)
    subscriptions?.observe(event, object: sender) { counter.count += 1 }
    center.post(name: event, object: sender)
    precondition(counter.count == cycle)
    subscriptions = nil
    center.post(name: event, object: sender)
    precondition(counter.count == cycle, "A retired window still receives events")
}
print("PASS: window observers are removed after every rebuild")

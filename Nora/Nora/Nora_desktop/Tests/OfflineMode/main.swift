import Foundation

enum DeliveryError: Error { case unavailable }
var mode = OfflineModeManager(networkAvailable: true)
precondition(mode.route(.chat("hello")) == .online)
mode.update(networkAvailable: false) { _ in fatalError() }
precondition(mode.route(.chat("hello")) == .ollama)
precondition(mode.route(.search("key")) == .localIndexAndNotes)
precondition(mode.route(.notes("note")) == .localNotes)
guard case .rejected(let reason) = mode.route(.cloudOnly("skip")), !reason.isEmpty else { fatalError() }
for value in ["a", "b", "c"] {
    guard case .queued = mode.route(.cloudOnly(value), policy: .queue) else { fatalError() }
}
mode.update(manualOffline: true) { _ in fatalError() }
mode.update(networkAvailable: true) { _ in fatalError() }
precondition(mode.isOffline && mode.pending.count == 3)
let original = mode.pending
var sent: [OfflineModeManager.Pending] = []
do {
    try mode.update(manualOffline: false) { item in
        if item.payload == "b" { throw DeliveryError.unavailable }
        sent.append(item)
    }
    fatalError()
} catch DeliveryError.unavailable {}
precondition(mode.pending.count == 2)
mode.update(networkAvailable: false) { _ in fatalError() }
mode.update(networkAvailable: true) { sent.append($0) }
mode.update(networkAvailable: true) { _ in fatalError() }
precondition(sent == original && mode.pending.isEmpty && !mode.isOffline)
print("OfflineMode OK")

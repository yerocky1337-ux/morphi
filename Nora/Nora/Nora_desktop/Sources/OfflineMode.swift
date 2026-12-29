import Foundation

struct OfflineModeManager {
    enum Request: Equatable {
        case chat(String), search(String), notes(String), cloudOnly(String)
    }

    enum Route: Equatable {
        case online, ollama, localIndexAndNotes, localNotes
        case queued(UUID, String)
        case rejected(String)
    }

    struct Pending: Equatable {
        let id: UUID
        let payload: String
    }

    enum Policy { case queue, reject }
    private(set) var manualOffline = false
    private(set) var networkAvailable: Bool
    private(set) var pending: [Pending] = []
    var isOffline: Bool { manualOffline || !networkAvailable }

    init(networkAvailable: Bool) {
        self.networkAvailable = networkAvailable
    }

    mutating func route(_ request: Request, policy: Policy = .reject) -> Route {
        if case .notes = request { return .localNotes }
        guard isOffline else { return .online }
        switch request {
        case .chat: return .ollama
        case .search: return .localIndexAndNotes
        case .notes: return .localNotes
        case .cloudOnly(let payload):
            guard policy == .queue else {
                return .rejected("В офлайн-режиме облачный запрос недоступен. Запрос не отправлен.")
            }
            guard pending.count < 100 else {
                return .rejected("Очередь заполнена. Повторите запрос после подключения.")
            }
            let item = Pending(id: UUID(), payload: payload)
            pending.append(item)
            return .queued(item.id, "Запрос в очереди до выхода из офлайн-режима. Закрытие приложения очистит очередь.")
        }
    }

    // The host supplies reachability events and acknowledges delivery by returning normally.
    mutating func update(networkAvailable: Bool? = nil, manualOffline: Bool? = nil,
                         send: (Pending) throws -> Void) rethrows {
        if let networkAvailable { self.networkAvailable = networkAvailable }
        if let manualOffline { self.manualOffline = manualOffline }
        guard !isOffline else { return }
        while let item = pending.first {
            try send(item)
            pending.removeFirst()
        }
    }
}

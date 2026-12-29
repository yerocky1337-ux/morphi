import Foundation

// MARK: - L7: Home Server Shared Memory & Presence Sync Client

struct HomeSyncFact: Codable, Equatable, Sendable {
    let factID: String
    let userID: String
    var key: String
    var value: String
    var updatedAt: Date
    var sourceDevice: String
    var metadata: [String: String]

    init(factID: String = UUID().uuidString.lowercased(), userID: String, key: String, value: String, updatedAt: Date = Date(), sourceDevice: String = "mac", metadata: [String: String] = [:]) {
        self.factID = factID
        self.userID = userID
        self.key = key
        self.value = value
        self.updatedAt = updatedAt
        self.sourceDevice = sourceDevice
        var meta = metadata
        meta["user_id"] = userID
        self.metadata = meta
    }
}

struct HomeSyncPresence: Codable, Equatable, Sendable {
    let userID: String
    let deviceID: String
    var room: String
    var status: String
    var updatedAt: Date
}

enum HomeMemorySyncError: Error, Equatable {
    case invalidUserID
    case crossUserIsolationViolation
}

/// Двусторонний клиент синхронизации фактов памяти и присутствия с жёсткой изоляцией по UUIDv4 `userID`.
final class HomeMemorySyncClient {
    let userID: String
    let deviceID: String
    private var localFacts: [String: HomeSyncFact] = [:] // key -> fact

    init(userID: String, deviceID: String = "mac") throws {
        guard let parsed = UUID(uuidString: userID), parsed.uuidString.lowercased() == userID.lowercased() else {
            throw HomeMemorySyncError.invalidUserID
        }
        // Check UUIDv4 version nibble
        let parts = userID.split(separator: "-")
        guard parts.count == 5, parts[2].hasPrefix("4") else {
            throw HomeMemorySyncError.invalidUserID
        }
        self.userID = userID.lowercased()
        self.deviceID = deviceID
    }

    var collectionName: String { "memory_\(userID)" }

    func upsertLocalFact(key: String, value: String, updatedAt: Date = Date()) {
        if var existing = localFacts[key] {
            existing.value = value
            existing.updatedAt = updatedAt
            existing.sourceDevice = deviceID
            existing.metadata["user_id"] = userID
            localFacts[key] = existing
        } else {
            localFacts[key] = HomeSyncFact(
                userID: userID,
                key: key,
                value: value,
                updatedAt: updatedAt,
                sourceDevice: deviceID
            )
        }
    }

    func mergeRemoteFacts(_ remoteFacts: [HomeSyncFact]) throws -> Int {
        var applied = 0
        for fact in remoteFacts {
            guard fact.userID.lowercased() == userID,
                  fact.metadata["user_id"]?.lowercased() == userID else {
                throw HomeMemorySyncError.crossUserIsolationViolation
            }
            if let existing = localFacts[fact.key], existing.updatedAt >= fact.updatedAt {
                continue
            }
            localFacts[fact.key] = fact
            applied += 1
        }
        return applied
    }

    func allFacts() -> [HomeSyncFact] {
        localFacts.values.sorted { $0.key < $1.key }
    }
}

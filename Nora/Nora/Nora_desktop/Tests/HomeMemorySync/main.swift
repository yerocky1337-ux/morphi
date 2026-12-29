import Foundation

func check(_ condition: Bool, _ message: String) {
    precondition(condition, "FAIL: \(message)")
}

let userA = "11111111-1111-4111-8111-111111111111"
let userB = "22222222-2222-4222-8222-222222222222"

let client = try HomeMemorySyncClient(userID: userA, deviceID: "mac-studio")
check(client.collectionName == "memory_\(userA)", "Unexpected collection name")

let t1 = Date(timeIntervalSince1970: 1000)
let t2 = Date(timeIntervalSince1970: 2000)
client.upsertLocalFact(key: "city", value: "Москва", updatedAt: t1)
client.upsertLocalFact(key: "city", value: "Санкт-Петербург", updatedAt: t1)
check(client.allFacts().count == 1 && client.allFacts()[0].value == "Санкт-Петербург", "update_fact must not duplicate key")

// Newer remote fact for same user merges cleanly.
let applied = try client.mergeRemoteFacts([
    HomeSyncFact(userID: userA, key: "city", value: "Казань", updatedAt: t2, sourceDevice: "server")
])
check(applied == 1 && client.allFacts()[0].value == "Казань", "Remote newer fact should apply")

// Cross-user fact must be rejected immediately.
var rejected = false
do {
    _ = try client.mergeRemoteFacts([HomeSyncFact(userID: userB, key: "secret", value: "leak", updatedAt: t2)])
} catch HomeMemorySyncError.crossUserIsolationViolation {
    rejected = true
}
check(rejected, "Cross-user fact must throw isolation violation")

print("PASS: HomeMemorySync tests passed")

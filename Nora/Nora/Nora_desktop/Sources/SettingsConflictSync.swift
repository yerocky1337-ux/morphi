import Foundation

struct SettingsConflictSync {
    struct Entry: Codable, Equatable {
        // nil is a deletion, retained so an older copy cannot resurrect it.
        let value: String?
        let timestamp: Date
        let deviceID: String
        let revisions: [String: UInt64]

        fileprivate func dominates(_ other: Entry) -> Bool {
            revisions != other.revisions && other.revisions.allSatisfy {
                revisions[$0.key, default: 0] >= $0.value
            }
        }
    }

    struct Conflict: Equatable {
        let key: String
        let local: Entry
        let remote: Entry
    }

    enum Resolution { case keepLocal, keepRemote, merge(String) }
    enum Failure: Error { case invalid, unresolved }
    let deviceID: String
    private(set) var entries: [String: Entry] = [:]
    private(set) var preMergeSnapshot: Data?

    init(deviceID: String) throws {
        guard !deviceID.isEmpty else { throw Failure.invalid }
        self.deviceID = deviceID
    }

    private func updated(_ value: String?, at date: Date, from revisions: [String: UInt64]) throws -> Entry {
        var clock = revisions
        guard clock[deviceID] != UInt64.max else { throw Failure.invalid }
        clock[deviceID, default: 0] += 1
        return Entry(value: value, timestamp: date, deviceID: deviceID, revisions: clock)
    }

    mutating func set(_ key: String, value: String?, at date: Date = Date()) throws {
        guard !key.isEmpty else { throw Failure.invalid }
        entries[key] = try updated(value, at: date, from: entries[key]?.revisions ?? [:])
    }

    func export(passphrase: String) throws -> Data {
        try EncryptedBackup.seal(JSONEncoder().encode(entries), passphrase: passphrase)
    }

    private func decode(_ data: Data, _ passphrase: String) throws -> [String: Entry] {
        let plain = try EncryptedBackup.open(data, passphrase: passphrase)
        let result = try JSONDecoder().decode([String: Entry].self, from: plain)
        for (key, entry) in result {
            guard !key.isEmpty, entry.revisions[entry.deviceID] != nil,
                  entry.revisions.allSatisfy({ !$0.key.isEmpty && $0.value > 0 })
            else { throw Failure.invalid }
        }
        return result
    }

    private func conflicts(with remote: [String: Entry]) -> [Conflict] {
        remote.compactMap { key, incoming in
            guard let local = entries[key], local.value != incoming.value,
                  !local.dominates(incoming), !incoming.dominates(local) else { return nil }
            return Conflict(key: key, local: local, remote: incoming)
        }.sorted { $0.key < $1.key }
    }

    func conflicts(with data: Data, passphrase: String) throws -> [Conflict] {
        try conflicts(with: decode(data, passphrase))
    }

    // Resolve against the actual pair being applied. Throwing cancels the entire import.
    mutating func apply(_ data: Data, passphrase: String, at date: Date = Date(),
                        resolve: (Conflict) throws -> Resolution = { _ in throw Failure.unresolved }) throws {
        let remote = try decode(data, passphrase)
        var candidate = entries
        for conflict in conflicts(with: remote) {
            let value: String?
            switch try resolve(conflict) {
            case .keepLocal: value = conflict.local.value
            case .keepRemote: value = conflict.remote.value
            case .merge(let combined): value = combined
            }
            let clock = conflict.local.revisions.merging(conflict.remote.revisions, uniquingKeysWith: max)
            candidate[conflict.key] = try updated(value, at: date, from: clock)
        }
        for (key, incoming) in remote {
            guard let local = entries[key] else {
                candidate[key] = incoming
                continue
            }
            if incoming.dominates(local) {
                candidate[key] = incoming
            } else if local.value == incoming.value && !local.dominates(incoming) {
                let latest = (local.timestamp, local.deviceID) >= (incoming.timestamp, incoming.deviceID)
                    ? local : incoming
                candidate[key] = Entry(value: latest.value, timestamp: latest.timestamp, deviceID: latest.deviceID,
                                       revisions: local.revisions.merging(incoming.revisions, uniquingKeysWith: max))
            }
        }
        guard candidate != entries else { return }
        preMergeSnapshot = try export(passphrase: passphrase)
        entries = candidate
    }

    mutating func rollback(passphrase: String) throws {
        guard let snapshot = preMergeSnapshot else { throw Failure.invalid }
        entries = try decode(snapshot, passphrase)
        preMergeSnapshot = nil
    }
}

import Foundation

enum DangerousActionCategory: String, Codable, CaseIterable {
    case fileDelete, fileWriteOutsideWorkspace, telegramRemote, terminalCommand, systemPower
}

struct DangerousActionRecord: Codable {
    enum Decision: String, Codable { case approved, denied, blocked }
    let timestamp: Date
    let category: DangerousActionCategory
    let target: String
    let decision: Decision
}

struct DangerousActionGuard {
    private static let lock = NSLock()
    let journal: URL
    let confirm: (DangerousActionCategory, String) -> Bool

    @discardableResult
    func perform(_ category: DangerousActionCategory, target: String, allowed: Bool = true,
                 action: () throws -> Void) throws -> DangerousActionRecord.Decision {
        let decision: DangerousActionRecord.Decision
        if !allowed || target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            decision = .blocked
        } else {
            decision = confirm(category, target) ? .approved : .denied
        }
        try Self.lock.withLock {
            var bytes: Data
            do { bytes = try Data(contentsOf: journal) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile { bytes = Data() }
            guard bytes.isEmpty || bytes.last == 10 else { throw CocoaError(.fileReadCorruptFile) }
            let record = DangerousActionRecord(timestamp: Date(), category: category,
                                               target: target, decision: decision)
            bytes.append(try JSONEncoder().encode(record))
            bytes.append(10)
            try PrivateSecretsFile.replace(bytes, at: journal)
        }
        if decision == .approved { try action() }
        return decision
    }
}

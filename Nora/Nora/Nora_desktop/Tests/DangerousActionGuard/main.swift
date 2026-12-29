import Foundation

func run() throws {
    func check(_ ok: Bool) { precondition(ok) }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("state")
    var calls = 0
    var runs = 0
    var approve = false
    let gate = DangerousActionGuard(journal: file) { _, _ in
        calls += 1
        return approve
    }
    for category in DangerousActionCategory.allCases {
        let target = "a\nb"
        try check(gate.perform(category, target: target, allowed: false) { runs += 1 } == .blocked)
        approve = false
        try check(gate.perform(category, target: target) { runs += 1 } == .denied)
        let prefix = try Data(contentsOf: file)
        approve = true
        try check(gate.perform(category, target: target) { runs += 1 } == .approved)
        try check(Data(contentsOf: file).starts(with: prefix))
    }
    precondition(calls == 10 && runs == 5)
    let records = try Data(contentsOf: file).split(separator: 10).map {
        try JSONDecoder().decode(DangerousActionRecord.self, from: Data($0))
    }
    precondition(records.count == 15 && records.allSatisfy { $0.target == "a\nb" })
    precondition(records.prefix(3).map(\.decision) == [.blocked, .denied, .approved])
    try PrivateSecretsFile.replace(Data("partial".utf8), at: file)
    precondition((try? gate.perform(.fileDelete, target: "x") { runs += 1 }) == nil && runs == 5)
    let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
    precondition((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
}

try run()
print("DangerousActionGuard PASS")

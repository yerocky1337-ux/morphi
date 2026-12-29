import Foundation

func check(_ value: Bool) { precondition(value) }
let password = "test-passphrase"
var a = try SettingsConflictSync(deviceID: "a")
var b = try SettingsConflictSync(deviceID: "b")
try a.set("old", value: "delete")
try b.apply(a.export(passphrase: password), passphrase: password)
try b.set("old", value: nil, at: .distantPast)
for key in ["one", "two", "three"] {
    try a.set(key, value: "local")
    try b.set(key, value: "remote")
}
let before = a.entries
let data = try b.export(passphrase: password)
precondition(EncryptedBackup.isEncrypted(data))
try check(a.conflicts(with: data, passphrase: password).map { $0.key } == ["one", "three", "two"])
do { try a.apply(data, passphrase: password); fatalError() } catch SettingsConflictSync.Failure.unresolved {}
do { try a.apply(data, passphrase: "incorrect"); fatalError() } catch {}
precondition(a.entries == before && a.preMergeSnapshot == nil)
try a.apply(data, passphrase: password) { conflict in
    switch conflict.key {
    case "one": return .keepLocal
    case "two": return .keepRemote
    default: return .merge("both")
    }
}
precondition(a.entries["one"]?.value == "local" && a.entries["two"]?.value == "remote")
precondition(a.entries["three"]?.value == "both" && a.entries["old"]!.value == nil)
precondition(EncryptedBackup.isEncrypted(a.preMergeSnapshot!))
try check(a.conflicts(with: data, passphrase: password).isEmpty)
try b.apply(a.export(passphrase: password), passphrase: password)
precondition(a.entries == b.entries)
try a.rollback(passphrase: password)
precondition(a.entries == before)
print("SettingsConflictSync OK")

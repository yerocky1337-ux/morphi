import Foundation

func check(_ condition: Bool, _ message: String) {
    precondition(condition, "FAIL: \(message)")
}

let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent("nora-rollback-test-\(UUID().uuidString)", isDirectory: true)
defer { try? fm.removeItem(at: root) }

let appURL = root.appendingPathComponent("Nora Desktop.app", isDirectory: true)
let execURL = appURL.appendingPathComponent("Contents/MacOS/NoraDesktop")
let userDataURL = root.appendingPathComponent("UserData/notes.json")

try fm.createDirectory(at: execURL.deletingLastPathComponent(), withIntermediateDirectories: true)
try fm.createDirectory(at: userDataURL.deletingLastPathComponent(), withIntermediateDirectories: true)
try Data("v0.9.6-binary".utf8).write(to: execURL)
try Data(#"{"note":"keep me"}"#.utf8).write(to: userDataURL)

let manager = UpdateRollbackManager(rollbackRootURL: root.appendingPathComponent("Rollback", isDirectory: true))
let snap = try manager.createSnapshot(of: appURL, version: "0.9.6")
check(snap.version == "0.9.6", "Snapshot version mismatch")
check(manager.latestSnapshot() != nil, "Latest snapshot should exist")

// Simulate broken update replacing binary.
try Data("v0.9.7-broken".utf8).write(to: execURL)

// Rollback must restore v0.9.6 binary and leave user data untouched.
let restored = try manager.rollback()
check(restored.version == "0.9.6", "Restored version mismatch")
let restoredBinary = try Data(contentsOf: execURL)
check(String(data: restoredBinary, encoding: .utf8) == "v0.9.6-binary", "Binary was not rolled back")
let userData = try Data(contentsOf: userDataURL)
check(String(data: userData, encoding: .utf8) == #"{"note":"keep me"}"#, "User data must remain intact")

print("PASS: UpdateRollback tests passed")

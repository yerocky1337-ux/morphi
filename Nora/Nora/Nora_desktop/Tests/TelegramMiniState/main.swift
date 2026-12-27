import Foundation
import CryptoKit

func check(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}
let m = Monitor.shared
let fullNote = String(repeating: "я", count: 650)
m.notes = [fullNote]
m.shopping = [.init(name: "Молоко", done: false)]
m.todos = (0..<60).map { .init(text: "Дело \($0)") }
m.snap.cpu_load = .nan
m.trackDuration = .infinity
let state = TelegramMiniState.make()
check(JSONSerialization.isValidJSONObject(state), "snapshot must be JSON safe")
let notes = state["notes"] as! [[String: String]]
let digest = SHA256.hash(data: Data(fullNote.utf8)).map { String(format: "%02x", $0) }.joined()
check(notes[0]["target"] == "0:" + digest, "target hashes full note")
check(notes[0]["text"]?.count == 500, "note preview is bounded")
check((state["todos"] as! [[String: Any]]).count == 50, "bounded list")
check((state["meta_counts"] as! [String: Int])["todos"] == 60, "original list count")
let oldTarget = (state["shopping"] as! [[String: Any]])[0]["target"] as! String
m.shopping[0].done = true
let newTarget = (TelegramMiniState.make()["shopping"] as! [[String: Any]])[0]["target"] as! String
check(oldTarget != newTarget, "shopping state changes target")
let device = state["device"] as! [String: Any]
check(device["cpu"] as? Double == 0, "nonfinite number")
print("TelegramMiniState checks passed")

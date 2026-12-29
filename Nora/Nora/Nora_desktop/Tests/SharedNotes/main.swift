import Foundation

func check(_ condition: Bool, _ message: String) {
    precondition(condition, "FAIL: \(message)")
}

let clean = SharedNoteMerger.merge(
    base: "a\nb\nc",
    local: "a-local\nb\nc",
    remote: "a\nb\nc-remote"
)
check(!clean.hasConflict, "Non-overlapping edits must merge cleanly")
check(clean.text == "a-local\nb\nc-remote", "Unexpected clean merge: \(clean.text)")

let conflicted = SharedNoteMerger.merge(
    base: "a\nb",
    local: "a-1\nb",
    remote: "a-2\nb"
)
check(conflicted.hasConflict, "Overlapping edits must flag conflict")
check(conflicted.text.contains("a-1") && conflicted.text.contains("a-2"), "Both sides must be preserved")

print("PASS: SharedNotes tests passed")

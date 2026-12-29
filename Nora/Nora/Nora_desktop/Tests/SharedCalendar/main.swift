import Foundation

func check(_ condition: Bool, _ message: String) {
    precondition(condition, "FAIL: \(message)")
}

let editor = SharedCalendarClient(accountID: "bob", role: .editor)
check(editor.canEdit(), "Editor should be allowed to edit")

let ev1 = SharedCalendarEntry(id: "e1", title: "Встреча", startDate: Date(timeIntervalSince1970: 100), endDate: Date(timeIntervalSince1970: 200), updatedBy: "alice", revision: 1)
let ev2 = SharedCalendarEntry(id: "e1", title: "Встреча (обновлено)", startDate: Date(timeIntervalSince1970: 100), endDate: Date(timeIntervalSince1970: 200), updatedBy: "bob", revision: 2)
editor.applyRemoteEvents([ev1])
editor.applyRemoteEvents([ev2, ev1])
check(editor.events["e1"]?.title == "Встреча (обновлено)", "Higher revision must win")

editor.revokeAccess()
check(!editor.canEdit() && editor.events.isEmpty, "Revoke must clear role and cached events")

print("PASS: SharedCalendar tests passed")

import Foundation

func check(_ name: String, _ value: @autoclosure () -> Bool) {
    guard value() else { fatalError("FAIL: " + name) }
    print("PASS: " + name)
}
var library = NoteLibrary()
library.replaceTexts(["Первая", "Вторая", "Первая"])
check("legacy notes migrated without merging duplicates", library.active.count == 3 && Set(library.active.map(\.id)).count == 3)
let id = library.documents[0].id
let attachment = Data([0, 1, 2, 3, 255])
library.documents[0].richText = attachment
library.documents[0].pinned = true
library.documents[0].folder = "Работа"
library.folders = ["Работа"]
library.trash(id)
check("trash preserves formatting and attachments", library.active.count == 2 && library.documents.first { $0.id == id }?.richText == attachment)
library.restore(id, at: 1)
check("undo keeps identity and position", library.active[1].id == id && library.active[1].pinned)
library.removeFolder("Работа")
check("removing folder preserves notes", library.documents.count == 3 && library.documents.allSatisfy { $0.folder == nil })
let oldIDs = Set(library.documents.map(\.id))
library.replaceTexts(["Новая"] + library.active.map(\.text))
check("legacy projection preserves existing IDs", oldIDs.isSubset(of: Set(library.documents.map(\.id))))
let location = FileManager.default.temporaryDirectory.appendingPathComponent("Nora-NoteLibrary-" + UUID().uuidString).appendingPathComponent("library.json")
defer { try? FileManager.default.removeItem(at: location.deletingLastPathComponent()) }
try library.write(to: location)
let restored = try NoteLibrary.read(from: location)
check("disk roundtrip preserves documents and binary attachments", restored.documents == library.documents)
let encoded = try JSONEncoder().encode(library)
let backup = try JSONDecoder().decode(NoteLibrary.self, from: encoded)
check("backup retains identity and metadata", backup.documents == library.documents)
print("NoteLibrary checks passed")

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Europe/Moscow")!
let midnight = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30))!
let secondDay = calendar.date(byAdding: .day, value: 1, to: midnight)!
let beforeMidnight = midnight.addingTimeInterval(-60)
let previous = library.dailyNote(at: beforeMidnight, calendar: calendar, template: false)
let today = library.dailyNote(at: midnight, calendar: calendar, template: true)
check("daily note follows local midnight", previous.id != today.id
      && library.documents.first?.dailyKey == "2026-11-30")
let initial = library.documents.first!
check("daily template applies at creation", today.changed && initial.text.contains("Главное на сегодня"))
library.documents[0].text = "Переименовано\nМой текст"
library.documents[0].richText = attachment
let reopen = library.dailyNote(at: midnight.addingTimeInterval(60), calendar: calendar, template: true)
check("template and title edits persist without duplication", reopen.id == today.id && !reopen.changed
      && library.documents[0].text == "Переименовано\nМой текст" && library.documents[0].richText == attachment)
let tomorrow = library.dailyNote(at: secondDay, calendar: calendar, template: false)
check("next day starts a separate note", tomorrow.id != today.id)
library.trash(today.id)
let restoredToday = library.dailyNote(at: midnight, calendar: calendar, template: false)
check("opening a trashed daily note restores the same ID", restoredToday.id == today.id
      && restoredToday.changed && library.active.contains { $0.id == today.id })
try library.write(to: location)
var afterRestart = try NoteLibrary.read(from: location)
check("daily identity survives rereading the library",
      afterRestart.dailyNote(at: midnight, calendar: calendar, template: true).id == today.id)
check("exact daily commands recognize optional wake word and template",
      DailyNoteCommand.parse("Нора, открой заметку дня!") == false
      && DailyNoteCommand.parse("Заметка дня по шаблону.") == true
      && DailyNoteCommand.parse("Что значит заметка дня?") == nil)

let legacyBytes = Data(#"{"documents":[],"folders":["Старые"]}"#.utf8)
var incoming = try JSONDecoder().decode(NoteLibrary.self, from: legacyBytes)
let project = SmartNoteFolder(" #Проект ")!
let draftNote = NoteDocument(text: "Моя заметка\n#проект, документ", richText: attachment, folder: "Старые", inbox: true)
incoming.documents.append(draftNote)
check("legacy library accepts a virtual folder without changing old folders",
      incoming.smart == nil && incoming.addSmart(project) && !incoming.addSmart(SmartNoteFolder("#проект")!))
check("tag boundaries and phrases", project.matches(draftNote) && !project.matches(NoteDocument(text: "#проектный"))
      && SmartNoteFolder("МОЯ заметка")!.matches(draftNote) && SmartNoteFolder("#а б") == nil)
let roundTrip = try JSONDecoder().decode(NoteLibrary.self, from: JSONEncoder().encode(incoming))
check("inbox and rule survive restart", roundTrip.smart == [project] && roundTrip.documents == [draftNote])
incoming.trash(draftNote.id)
check("trash excluded", !project.matches(incoming.documents[0]) && !incoming.setInbox(draftNote.id, false))
incoming.restore(draftNote.id)
incoming.removeSmart(project.id)
check("filing and removing rules preserve attachments and folder", incoming.setInbox(draftNote.id, false)
      && incoming.documents[0].inbox == nil && incoming.documents[0].folder == "Старые"
      && incoming.documents[0].richText == attachment && incoming.smart?.isEmpty == true)

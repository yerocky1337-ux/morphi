import Foundation

func require(_ condition: Bool, _ message: String) {
    guard condition else { fatalError(message) }
}

let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
defer { try? FileManager.default.removeItem(at: folder) }
let file = folder.appendingPathComponent("drafts.json")
let book = ChatDrafts(file: file, chatIDs: ["first", "second"])
let newID = book.newID
let image = folder.appendingPathComponent("test.png")
let reference = folder.appendingPathComponent("reference.txt")
let model = ChatDrafts.Model(provider: "test", name: "model", slot: "slot")
book.update("first", flushImmediately: false) { $0.text = "Первый черновик" }
book.update("first") { $0.model = model }
book.update(newID) { $0.text = "Новый разговор" }
require(book.attach([image], to: newID, screenshot: image, model: model), "Screenshot belongs to the blank conversation")
book.archiveNewChat()
require(book.newID != newID && book[book.newID].isEmpty, "A fresh composer has its own ID after first send")
require(book.attach([reference], to: newID), "Late file selection follows the archived chat")
require(book["second"].isEmpty, "An unrelated composer receives no content")
let loaded = ChatDrafts(file: file, chatIDs: ["first", "second", newID])
require(loaded[newID].attachments == [image, reference], "Paths survive restart")
require(loaded[newID].model == model, "An attachment-only draft remembers its model")
require(loaded[newID].screenshots == [image], "Ownership of screenshots survives restart")
require(loaded["first"].model == model && loaded["first"].text == "Первый черновик", "Text and model survive restart")
let limit = (0..<20).map { folder.appendingPathComponent("\($0).txt") }
require(loaded.attach(limit, to: "second") && loaded["second"].attachments.count == 10, "Attachment cap is per chat")
require(!loaded.attach([reference], to: "second"), "Full composer refuses further files")
loaded.delete(newID)
require(!loaded.attach([reference], to: newID), "Deleted conversations reject late attachments")
require(ChatDrafts(file: file, chatIDs: ["first", "second"])[newID].isEmpty, "Deleted draft is absent on restart")
let permissions = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
require(permissions?.intValue == 0o600, "Personal drafts are owner-readable only")

let corrupt = Data([0xa2, 0xff])
try corrupt.write(to: file)
let damaged = ChatDrafts(file: file, chatIDs: ["first"])
var warningCount = 0
damaged.onWriteFailure = { warningCount += 1 }
damaged.update("first") { $0.text = "Текст в памяти" }
damaged.flush()
require(damaged["first"].text == "Текст в памяти" && warningCount == 1, "Write failure preserves the current draft and warns once")
require(try Data(contentsOf: file) == corrupt, "Unreadable storage stays intact")
print("PASS: drafts survive restart, late attachments follow their chat, deletion isolates pending work")

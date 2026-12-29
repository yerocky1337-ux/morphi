import Foundation

let decoder = JSONDecoder()
let legacy = try decoder.decode(ChatRecord.self, from: Data(#"{"said":"A","reply":"B","date":0}"#.utf8))
precondition(legacy.branch == nil && legacy.steps.isEmpty && legacy.attachments.isEmpty)
let later = ChatRecord(said: "C", reply: "D", date: Date())
var state = ChatBranch(questionPinned: true, answerPinned: true)
state.fork([legacy, later], editing: false)
var alternative = legacy
alternative.reply = "B2"
alternative.branch = state
let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: file) }
try JSONEncoder().encode([alternative]).write(to: file)
let loaded = try decoder.decode([ChatRecord].self, from: Data(contentsOf: file))
precondition(loaded[0].branch?.questionPinned == true && loaded[0].branch?.answerPinned == false)
let original = loaded[0].branch!.switching(loaded, to: 0)!
precondition(original.map(\.reply) == ["B", "D"] && original[0].branch?.answerPinned == true)
var edit = original[0].branch!
edit.fork(original, editing: true)
var edited = ChatRecord(said: "A2", reply: "", date: Date())
edited.branch = edit
let second = edit.switching([edited], to: 1)!
precondition(second[0].reply == "B2")
let first = second[0].branch!.switching(second, to: 0)!
precondition(first.map(\.said) == ["A", "C"])
let third = first[0].branch!.switching(first, to: 2)!
precondition(third[0].said == "A2" && third[0].branch?.needsAnswer == true)
print("ChatBranch PASS")

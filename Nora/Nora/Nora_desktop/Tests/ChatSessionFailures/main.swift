import Foundation

var session = ChatSessionFailures()
let date = Date(timeIntervalSince1970: 10)
let failure = ChatSessionFailures.Failure(date: date, message: "fixture", hadReply: true, canRetry: true)
session.replace([5: failure], for: "first")
precondition(session.failure(in: "first", at: 5, date: date)?.hadReply == true)
precondition(session.failure(in: "first", at: 5, date: date)?.canRetry == true)
precondition(session.failure(in: "second", at: 5, date: date) == nil)
precondition(session.failure(in: "first", at: 5, date: date.addingTimeInterval(1)) == nil)
session.replace([:], for: "first")
precondition(session.failure(in: "first", at: 5, date: date) == nil)
print("PASS: interrupted reply status stays scoped to its original exchange and session")

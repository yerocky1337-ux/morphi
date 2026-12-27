import Foundation

var cal = Calendar(identifier:.gregorian)
cal.timeZone = TimeZone(identifier:"America/New_York")!
let date = cal.date(from:DateComponents(year:2026,month:3,day:9,hour:11))!
func back(_ i: Int) -> Date { cal.date(byAdding:.day,value:-i,to:date)! }
var h = DailyPlan()
precondition(h.record("Зарядка", date: back(2), calendar:cal))
precondition(h.record("зарядка", date: back(1), calendar:cal))
precondition(!h.record("Зарядка", date: back(1), calendar:cal))
precondition(h.streak("зарядка", on:date, calendar:cal) == 2)
precondition(h.record("зарядка", date:date, calendar:cal))
precondition(h.streak("зарядка", on:date, calendar:cal) == 3)
precondition(h.week("зарядка", on:date, calendar:cal) == 3)
precondition(!h.record("", date:date, calendar:cal))
precondition(h.streak("йога", on:date, calendar:cal) == 0)
precondition(DailyPlan.nudge(at:date, last:nil, count:0, quiet:true, calendar:cal) == false)
precondition(!DailyPlan.nudge(at:date, last:date.addingTimeInterval(-5500), count:1, quiet:false, calendar:cal))
precondition(DailyPlan.nudge(at:date, last:back(1), count:0, quiet:false, calendar:cal))
precondition(!DailyPlan.nudge(at:date, last:back(1), count:3, quiet:false, calendar:cal))
precondition(DailyPlan.mood("включи что-нибудь бодрое") == .energy)
precondition(DailyPlan.mood("не включай бодрое") == nil)
precondition(DailyPlan.mood("сохрани заметку включи бодрое") == nil)
precondition(DailyPlan.Mood.energy.score("dance", liked:false, heard:0) > DailyPlan.Mood.energy.score("sleep", liked:true, heard:1000))
precondition(DailyPlan.alert(79, cap: 100) == 0 && DailyPlan.alert(80, cap: 100) == 80)
precondition(DailyPlan.alert(105, cap: 100) == 100 && DailyPlan.alert(10, cap: 0) == 0)
print("PASS: calendar streak through DST, weekly summary, quiet hours, reminders, mood, budgets")

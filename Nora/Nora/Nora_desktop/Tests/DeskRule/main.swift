import Foundation
var cal = Calendar(identifier: .gregorian)
cal.timeZone = TimeZone(secondsFromGMT: 0)!
let now = Date(timeIntervalSince1970: 86400 + 34200)
var clock = DeskRule(.clock, value: "09:30", message: "Тест")!
precondition(clock.ready(at: now, uptime: 120, calendar: cal))
clock.previous = now
precondition(!clock.ready(at: now.addingTimeInterval(30), uptime: 150, calendar: cal))
precondition(clock.ready(at: now.addingTimeInterval(86400), uptime: 87000, calendar: cal))
precondition(DeskRule(.clock, value:"25:61", message:"Тест") == nil)
var boot = DeskRule(.boot, value: "30", message: "Тест", scenario: "1")!
precondition(!boot.ready(at: now, uptime: 1799))
precondition(boot.ready(at: now, uptime: 1800))
boot.previous = now
precondition(!boot.ready(at: now.addingTimeInterval(8000), uptime: 9800))
precondition(boot.ready(at: now.addingTimeInterval(8000), uptime: 2000))
let app = DeskRule(.application, value: "Safari", message: "Тест")!
let wifi = DeskRule(.wifi, value: "Home", message: "Тест")!
precondition(app.ready(at: now, application: "SAFARI") && !app.ready(at: now, application: "Safari Preview"))
precondition(wifi.ready(at: now, wifi: "Home") && !wifi.ready(at: now, wifi: "home"))
let stored = try JSONDecoder().decode(DeskRule.self, from: JSONEncoder().encode(boot))
precondition(stored == boot)
print("PASS: app, Wi-Fi, day, uptime and repeated trigger boundaries")

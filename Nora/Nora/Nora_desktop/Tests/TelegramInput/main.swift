import Foundation
func check(_ value: @autoclosure () -> Bool, _ message: String) { if !value() { fatalError(message) } }
var input = TelegramInput()
let now = Date(timeIntervalSince1970: 1000)
_ = input.begin(.note, owner: 1, generation: 3, now: now)
if case .invalid? = input.submit("", owner: 1, generation: 3, now: now) {} else { fatalError("empty note") }
check(input.active, "invalid preserves form")
if case .command(let command)? = input.submit("Текст", owner: 1, generation: 3, now: now) { check(command == "/note Текст", "correct command") } else { fatalError("valid note") }
check(!input.active, "submission is one shot")
_ = input.begin(.timer, owner: 1, generation: 3, now: now)
if case .invalid? = input.submit("0", owner: 1, generation: 3, now: now) {} else { fatalError("duration bounds") }
if case .expired? = input.submit("10", owner: 2, generation: 3, now: now) {} else { fatalError("owner") }
_ = input.begin(.alarm, owner: 1, generation: 3, now: now)
if case .invalid? = input.submit("25:00 test", owner: 1, generation: 3, now: now) {} else { fatalError("clock validation") }
_ = input.begin(.event, owner: 1, generation: 3, now: now)
if case .invalid? = input.submit("2026-02-31 test", owner: 1, generation: 3, now: now) {} else { fatalError("date validation") }
if case .command? = input.submit("2026-03-29 test", owner: 1, generation: 3, now: now) {} else { fatalError("valid date") }
_ = input.begin(.buy, owner: 1, generation: 3, now: now)
if case .expired? = input.submit("milk", owner: 1, generation: 4, now: now) {} else { fatalError("generation") }
_ = input.begin(.todo, owner: 1, generation: 3, now: now)
if case .expired? = input.submit("test", owner: 1, generation: 3, now: now.addingTimeInterval(300)) {} else { fatalError("expiry") }
input.cancel()
check(!input.active, "cancel")
print("Telegram input checks passed")

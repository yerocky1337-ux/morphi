import Foundation

let home = "nora-quiet-tests-" + UUID().uuidString
let defaults = UserDefaults(suiteName: home)!
defer { defaults.removePersistentDomain(forName: home) }

let now = Date(timeIntervalSince1970: 1_700_000_000)
let deadline = now.addingTimeInterval(30 * 60)
precondition(QuietModePreference.load(from: defaults) == .off)
defaults.set(true, forKey: "nora_quiet_mode")
precondition(QuietModePreference.load(from: defaults) == .indefinite)
QuietModePreference.until(deadline).store(in: defaults)
let reopened = UserDefaults(suiteName: home)!
let temporary = QuietModePreference.load(from: reopened)
precondition(temporary == .until(deadline))
precondition(temporary.isActive(at: now))
precondition(!temporary.isActive(at: deadline))
precondition(!temporary.isActive(at: deadline.addingTimeInterval(600)))
QuietModePreference.off.store(in: reopened)
precondition(QuietModePreference.load(from: defaults) == .off)
QuietModePreference.until(deadline).store(in: defaults)
QuietModePreference.indefinite.store(in: defaults)
precondition(QuietModePreference.load(from: reopened) == .indefinite)

let commands: [(String, QuietModeCommand?)] = [
    ("Нора, не беспокой меня полчаса!", .timed(30)),
    ("Не беспокой меня", .enable),
    ("Оставь меня в покое", .enable),
    ("Не беспокой меня в покое", .enable),
    ("Не беспокой меня, я работаю", .enable),
    ("Тишина до утра", .enable),
    ("Помолчи немного", .enable),
    ("Помолчи 0 минут", .invalidDuration),
    ("Не беспокой меня на", .invalidDuration),
    ("Не мешай на тридцать пять минут", .timed(35)),
    ("Помолчи на 15 мин", .timed(15)),
    ("Включи режим не беспокоить на час", .timed(60)),
    ("Включи тихий режим на 2 часа", .timed(120)),
    ("Оставь меня на полтора часа", .timed(90)),
    ("Не отвлекай меня на 24 часа", .timed(1440)),
    ("Можешь говорить, пожалуйста", .disable),
    ("Беспокой меня", .disable),
    ("Выключи тихий режим", .disable),
    ("Тихий режим на 0 минут", .invalidDuration),
    ("Тихий режим на -10 минут", .invalidDuration),
    ("Тихий режим на 30 часов", .invalidDuration),
    ("Тихий режим на 99999999999999999 часов", .invalidDuration),
    ("Помолчи на 1,5 часа", .invalidDuration),
    ("Помолчи на долго", .invalidDuration),
    ("Новости про тихий режим", nil),
    ("Таймер на полчаса", nil),
]
for (phrase, expected) in commands {
    precondition(QuietModeCommand.parse(phrase) == expected, phrase)
}
var notifications = 0
let settings = QuietModeSettings(defaults: defaults) { notifications += 1 }
let soon = Date().addingTimeInterval(0.05)
QuietModePreference.until(soon).store(in: defaults)
settings.restore()
RunLoop.main.run(until: Date().addingTimeInterval(0.2))
precondition(settings.preference == .off && notifications == 1)
settings.set(.until(Date().addingTimeInterval(0.05)))
settings.set(.indefinite)
RunLoop.main.run(until: Date().addingTimeInterval(0.2))
precondition(settings.preference == .indefinite && notifications == 3)

print("PASS: timed quiet preferences, expiry, manual override, and spoken durations")

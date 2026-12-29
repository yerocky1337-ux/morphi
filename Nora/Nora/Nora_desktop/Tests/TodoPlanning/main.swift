import Foundation

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(secondsFromGMT: 0)!

func makeDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 9, _ minute: Int = 30) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

// 1. TodoRepeatRule labels & nextDue
assert(TodoRepeatRule.none.rawValue == "Без повтора")
assert(TodoRepeatRule.daily.rawValue == "Каждый день")
assert(TodoRepeatRule.weekdays.rawValue == "По будням")
assert(TodoRepeatRule.weekly.rawValue == "Каждую неделю")
assert(TodoRepeatRule.monthly.rawValue == "Каждый месяц")

assert(TodoRepeatRule.none.shortLabel == nil)
assert(TodoRepeatRule.daily.shortLabel == "Ежедневно")
assert(TodoRepeatRule.weekdays.shortLabel == "Будни")
assert(TodoRepeatRule.weekly.shortLabel == "Еженедельно")
assert(TodoRepeatRule.monthly.shortLabel == "Ежемесячно")

let thu = makeDate(2026, 12, 31, 10, 15) // Thursday
let fri = makeDate(2027, 1, 1, 10, 15)   // Friday
let sat = makeDate(2027, 1, 2, 10, 15)   // Saturday
let sun = makeDate(2027, 1, 3, 10, 15)   // Sunday
let mon = makeDate(2027, 1, 4, 10, 15)   // Monday

assert(TodoRepeatRule.none.nextDue(after: thu, calendar: calendar) == nil)
assert(TodoRepeatRule.daily.nextDue(after: thu, calendar: calendar) == fri)
assert(TodoRepeatRule.weekdays.nextDue(after: thu, calendar: calendar) == fri)
assert(TodoRepeatRule.weekdays.nextDue(after: fri, calendar: calendar) == mon)
assert(TodoRepeatRule.weekdays.nextDue(after: sat, calendar: calendar) == mon)
assert(TodoRepeatRule.weekdays.nextDue(after: sun, calendar: calendar) == mon)
assert(TodoRepeatRule.weekly.nextDue(after: thu, calendar: calendar) == makeDate(2027, 1, 7, 10, 15))

// 2. Monthly end-of-month (Jan 31 -> Feb 28 / Feb 29)
let jan31NonLeap = makeDate(2026, 1, 31, 14, 0)
assert(TodoRepeatRule.monthly.nextDue(after: jan31NonLeap, calendar: calendar) == makeDate(2026, 2, 28, 14, 0))
let jan31Leap = makeDate(2024, 1, 31, 14, 0)
assert(TodoRepeatRule.monthly.nextDue(after: jan31Leap, calendar: calendar) == makeDate(2024, 2, 29, 14, 0))

// 3. Overdue rollover steps into future keeping time-of-day
let overdueDue = makeDate(2026, 12, 20, 8, 45)
let completedAt = makeDate(2026, 12, 29, 12, 0)
let rolledDaily = TodoRecurrencePlan.nextOccurrenceDue(
    currentDue: overdueDue,
    completedAt: completedAt,
    rule: .daily,
    calendar: calendar
)
assert(rolledDaily == makeDate(2026, 12, 30, 8, 45))

let rolledWeekly = TodoRecurrencePlan.nextOccurrenceDue(
    currentDue: overdueDue,
    completedAt: completedAt,
    rule: .weekly,
    calendar: calendar
)
assert(rolledWeekly == makeDate(2027, 1, 3, 8, 45))

let rolledNone = TodoRecurrencePlan.nextOccurrenceDue(
    currentDue: overdueDue,
    completedAt: completedAt,
    rule: TodoRepeatRule.none,
    calendar: calendar
)
assert(rolledNone == nil)

let rolledNoDue = TodoRecurrencePlan.nextOccurrenceDue(
    currentDue: nil,
    completedAt: completedAt,
    rule: .daily,
    calendar: calendar
)
assert(rolledNoDue == makeDate(2026, 12, 30, 12, 0))

// 4. Project normalization & deduplication
assert(TodoProjectHelper.normalize(nil) == nil)
assert(TodoProjectHelper.normalize("   \n\t ") == nil)
assert(TodoProjectHelper.normalize("  Дом  ") == "Дом")
let longProject = String(repeating: "А", count: 60)
assert(TodoProjectHelper.normalize(longProject)?.count == 48)

let unique = TodoProjectHelper.uniqueProjects(from: [
    "  Работа ",
    nil,
    "работа",
    "Дом",
    "   ",
    "РАБОТА",
    "дом",
    "Авто"
])
assert(unique == ["Авто", "Дом", "Работа"])

// 5. Badge formatting
assert(TodoBadgeFormatter.format(priority: 1, repeatRule: TodoRepeatRule.none, project: nil) == nil)
assert(TodoBadgeFormatter.format(priority: 1, repeatRule: nil, project: nil) == nil)
assert(TodoBadgeFormatter.format(priority: 2, repeatRule: .weekdays, project: "  Работа ") == "важное · Будни · #Работа")
assert(TodoBadgeFormatter.format(priority: 0, repeatRule: .monthly, project: "#Дом") == "низкий · Ежемесячно · #Дом")
assert(TodoBadgeFormatter.format(priority: 1, repeatRule: .daily, project: nil, includeNormalPriority: true) == "обычный · Ежедневно")

// 6. Codable backward compatibility
struct LegacyCompatibleTodo: Codable, Equatable {
    var id: String
    var text: String
    var priority: Int = 1
    var done: Bool = false
    var repeatRule: TodoRepeatRule? = nil
    var project: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, text, priority, done, repeatRule, project
    }

    init(id: String, text: String, priority: Int = 1, done: Bool = false, repeatRule: TodoRepeatRule? = nil, project: String? = nil) {
        self.id = id
        self.text = text
        self.priority = priority
        self.done = done
        self.repeatRule = repeatRule
        self.project = project
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        text = try c.decode(String.self, forKey: .text)
        priority = try c.decodeIfPresent(Int.self, forKey: .priority) ?? 1
        done = try c.decodeIfPresent(Bool.self, forKey: .done) ?? false
        repeatRule = try c.decodeIfPresent(TodoRepeatRule.self, forKey: .repeatRule)
        project = try c.decodeIfPresent(String.self, forKey: .project)
    }
}

let legacyJSON = #"{"id":"t1","text":"Старое дело","priority":2,"done":false}"#.data(using: .utf8)!
let decodedLegacy = try JSONDecoder().decode(LegacyCompatibleTodo.self, from: legacyJSON)
assert(decodedLegacy.repeatRule == nil)
assert(decodedLegacy.project == nil)
assert(decodedLegacy.priority == 2)

let modern = LegacyCompatibleTodo(id: "t2", text: "Отчёт", priority: 2, done: false, repeatRule: .weekly, project: "Работа")
let encodedModern = try JSONEncoder().encode(modern)
let decodedModern = try JSONDecoder().decode(LegacyCompatibleTodo.self, from: encodedModern)
assert(decodedModern == modern)

print("PASS: TodoRepeatRule, TodoProjectHelper, TodoRecurrencePlan, TodoBadgeFormatter, and Codable compatibility")

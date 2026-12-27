import Foundation

let now = Date(timeIntervalSince1970: 1_800_000_000)
func parse(_ input: String, _ count: Int = 2, _ age: Double = 60) -> PistachioFileRequest? {
    PistachioFileRequest.choice(input, since: now.addingTimeInterval(-age), count: count, now: now)
}
precondition(PistachioFileRequest.query("последний макет") == "макет")
precondition(PistachioFileRequest.query("«проект для Норы»") == "проект для Норы")
precondition(parse("Открой первый и поставь таймер на 25 минут") == .init(index: 0, timer: 1500))
precondition(parse("Нора, открой второй файл.") == .init(index: 1, timer: nil))
precondition(parse("Открой второй", 1) == nil)
precondition(parse("Открой первый", 2, 120) == nil && parse("Открой первый", 1, -1) == nil)
for input in ["Как открыть первый?", "Не открой первый", "Открой первый?", "«Открой первый»",
              "Открой первый и запусти скрипт", "Открой первый и поставь таймер",
              "Открой первый\nи поставь таймер на 25 минут", "Открой первый и удали второй"] {
    precondition(parse(input) == nil, input)
}
print("PASS: references only to recent search results, ordinal bounds and explicit timer intent")

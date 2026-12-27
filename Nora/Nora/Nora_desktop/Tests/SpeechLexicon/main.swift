import Foundation

func check(_ condition: Bool) { precondition(condition) }

let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
defer { try? FileManager.default.removeItem(at: temp) }
let file = temp.appendingPathComponent("lexicon.json")
check(try SpeechLexicon.load(from: file).isEmpty)
try SpeechLexicon.save("Нора\n Сириус \nсириус\nКосмический   проект\nвсё\nвсе", to: file)
check(try SpeechLexicon.load(from: file) == ["Сириус", "Космический проект", "всё", "все"])
check((try? SpeechLexicon.save(String(repeating: "я", count: SpeechLexicon.maximumTermLength + 1), to: file)) == nil)
let extraTerms = (0...SpeechLexicon.maximumTerms).map { "термин \($0)" }
check((try? SpeechLexicon.save(extraTerms.joined(separator: "\n"), to: file)) == nil)
check(try SpeechLexicon.load(from: file).first == "Сириус")
try SpeechLexicon.save("", to: file)
check(try SpeechLexicon.load(from: file).isEmpty)
let damaged = Data([0xff])
try damaged.write(to: file)
check((try? SpeechLexicon.save("новое имя", to: file)) == nil)
check(try Data(contentsOf: file) == damaged)
print("PASS: speech lexicon normalizes terms, validates edits and preserves unreadable storage")

let preferred = SpeechLexicon.preferredTranscript
check(preferred("Нора, включи таймер на пять минут.", "нора включи таймер на пять") ==
      "Нора, включи таймер на пять минут.")
check(preferred("Нора, включи музыку.", "включи музыку") == "Нора, включи музыку.")
check(preferred("Включи музыку.", "Включи музыку в Яндекс Музыке.") == "Включи музыку в Яндекс Музыке.")
check(preferred("Включи таймер на три минуты.", "Включи таймер на пять минут.") == "Включи таймер на пять минут.")
check(preferred("Прочитай всё.", "Прочитай все.") == "Прочитай все.")
check(preferred("Который час", "Который час?") == "Который час?")
check(preferred("Который час", "...") == "Который час")
check(preferred("Который час", nil) == "Который час")
check(preferred("  ", "Покажи погоду.") == "Покажи погоду.")
print("PASS: alternate transcript preserves recognized Russian boundaries and can correct or extend speech")

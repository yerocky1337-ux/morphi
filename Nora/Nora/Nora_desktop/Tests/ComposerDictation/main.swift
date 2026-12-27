import Foundation

func require(_ result: Bool, _ message: String) {
    if !result { fatalError(message) }
}

var draft = ComposerDictation()
require(draft.apply("  Доброе утро ", to: "") == "Доброе утро", "First recording fills an empty draft")
require(draft.apply("Новая запись", to: "Ручная правка распознанного") == "Новая запись", "Re-record replaces the previous transcription")
require(draft.apply("  ", to: "Новая запись") == "Новая запись", "No speech preserves the draft")
draft.reset()
require(draft.apply("Голос", to: "Введено рукой") == "Введено рукой\nГолос", "Typed text stays intact")
require(draft.apply("Снова", to: "Введено рукой\nГолос с правкой") == "Введено рукой\nСнова", "Re-record replaces only the spoken part")
draft.reset()
require(!draft.hasTranscript && draft.apply("Другой чат", to: "  ввод ") == "  ввод Другой чат", "Reset clears the previous conversation")
print("PASS: transcript editing, re-recording and preservation of typed text")

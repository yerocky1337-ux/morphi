import Foundation

let text = "Нора позвонит. КАТАЛОГ, договоры и жалюзи. У крота нора."
precondition(SpeechRendering.withStress(text) == "Н+ора позвон+ит. КАТАЛ+ОГ, догов+оры и жалюз+и. У крота нора.")
let homographs = "Дверной замок, старинный замок, сто́ит и ст+оит."
precondition(SpeechRendering.withStress(homographs) == "Дверной замок, старинный замок, ст+оит и ст+оит.")
let marked = SpeechRendering.withStress(text)
precondition(SpeechRendering.withStress(marked) == marked)

let phrases = SpeechRendering.phrases("Встреча в 10:30. Версия 3.14. «Готово?!»\n\nПродолжим… Да")
precondition(phrases == ["Встреча в 10:30.", "Версия 3.14.", "«Готово?!»", "Продолжим…", "Да"])
precondition(SpeechRendering.systemProsody(for: "Всё готово?").pitch > SpeechRendering.systemProsody(for: "Всё готово.").pitch)
precondition(SpeechRendering.systemProsody(for: "Подожди…").pause > SpeechRendering.systemProsody(for: "Готово.").pause)
print("PASS: Russian stress, explicit stress marks, intact numbers and punctuation, speech prosody")

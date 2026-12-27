import Foundation
import CoreGraphics

let window = CGRect(x: -1250, y: 120, width: 1000, height: 600)
let a = CGRect(x: -1100, y: 130, width: 82, height: 32)
let b = CGRect(x: -900, y: 220, width: 92, height: 36)
func control(_ title: String, _ frame: CGRect = a, _ role: String = "AXButton",
             secure: Bool = false, enabled: Bool = true) -> WindowGuide.Control {
    .init(labels: [title], role: role, secure: secure, enabled: enabled, frame: frame)
}
precondition(WindowGuide.request("Нора, покажи, где кнопка «Сохранить»?") == "сохранить")
precondition(WindowGuide.request("Покажи кнопку Поиск") == "поиск")
precondition(WindowGuide.request("Где здесь поле поиска?") == "поиска")
precondition(WindowGuide.request("Point to the Save button") == "save")
precondition(WindowGuide.request("покажи будильники") == nil)
precondition(WindowGuide.request("нажми удалить") == nil)
precondition(WindowGuide.request("покажи где") == "")
precondition(WindowGuide.match("сохранить", [control("Сохранить как", b), control("Сохранить…")], in: window) == .found(a))
precondition(WindowGuide.match("поиска", [control("Search", b, "AXTextField")], in: window) == .found(b))
precondition(WindowGuide.match("файл", [control("Профайл")], in: window) == .missing)
precondition(WindowGuide.match("OK", [control("OK"),control("OK",b)], in: window) == .ambiguous)
precondition(WindowGuide.match("OK", [control("OK"),control("OK")], in: window) == .found(a))
precondition(WindowGuide.match("OK", [control("OK",secure:true), control("OK",enabled:false),
                                      control("OK",.zero),control("OK",window),control("OK",b,"AXTextArea")], in: window) == .missing)
precondition(WindowGuide.match("OK", [control("OK",CGRect(x:5,y:5,width:75,height:35))], in:window) == .missing)
precondition(WindowGuide.panelRect(a, mainMaxY: 900).midY == 900 - a.midY)
precondition(WindowGuide.panelRect(b, mainMaxY: 900).midX == b.midX)
print("PASS: guide routing, bilingual labels, ranking, duplicate, ambiguous, secure, disabled, offscreen and second display")

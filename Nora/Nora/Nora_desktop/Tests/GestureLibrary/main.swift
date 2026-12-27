import Foundation
func check(_ value: @autoclosure () -> Bool, _ why: String) { if !value() { fatalError(why) } }
let path = CommandLine.arguments[1]
let catalog = try String(contentsOfFile: path, encoding: .utf8)
let labels = GestureLibrary.parse(catalog)
check(labels.count == 1599, "complete catalog")
check(labels[0] == "1" && labels[15] == "а", "tab-separated labels")
check(GestureLibrary.search("  СПАСИБО  ", labels: labels).contains("спасибо"), "case-insensitive search")
check(GestureLibrary.search("", labels: labels).isEmpty, "empty query")
check(GestureLibrary.search("о", labels: labels, limit: 8).count == 8, "limit")
check(GestureLibrary.parse("not a row\n3\tтест\n4\t\n") == ["тест"], "invalid rows")
print("GestureLibrary checks passed")

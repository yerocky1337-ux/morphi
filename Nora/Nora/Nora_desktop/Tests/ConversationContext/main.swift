import Foundation

func expect(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

let turns = (0..<30).map { (said: "Вопрос \($0)", reply: "Ответ \($0)") }
let context = ConversationContext.build(turns)
expect(!context.contains("Вопрос 5\n"), "old exchanges must be excluded")
expect(context.contains("Вопрос 6\n") && context.contains("Ответ 29"), "recent exchanges must be retained")
expect(context.range(of: "Вопрос 6")!.lowerBound < context.range(of: "Вопрос 29")!.lowerBound, "order must be chronological")
expect(ConversationContext.build([]).isEmpty, "new chat must have no prior context")

let longText = String(repeating: "Ж👩🏽‍💻", count: 10_000)
let bounded = ConversationContext.build(Array(repeating: (said: longText, reply: longText), count: 24), remark: longText)
expect(bounded.utf8.count <= ConversationContext.maxBytes, "context exceeded byte budget")
expect(bounded.contains("Пользователь: ") && bounded.contains("\nНора: "), "latest pair must remain complete")
expect(bounded.contains("Нора (сама, только что): "), "remark must be retained")
expect(String(data: Data(bounded.utf8), encoding: .utf8) == bounded, "clipping must preserve Unicode")
expect(ConversationContext.build([(said: "а", reply: "б")], remark: "продолжим").hasSuffix("Нора (сама, только что): продолжим"), "remark order")
print("ConversationContext checks passed")
